//! One bill is one card and one payment, whatever happened to the answers.
//!
//! A bill has two ids: this till's own, which it is sent under, and the
//! server's. The answer to the send ties them. Lost on its way back, the feed
//! brings the server's copy while this till's still waits: one bill, two cards.
//! They are one only where the ids say so, never because they look alike.
//!
//! And money is never dropped: a payment answered with a sale that ANOTHER
//! payment made was taken from the guest all the same. It stays in the drawer's
//! figures and in the list of what needs a person until somebody says what
//! became of it. Told apart only by what is certain; the rest is a question.
//! Nothing here runs where the branch has a hub, which answers for its bills.

use madar_authz::{can_approve, Cap, Kinds, RoleKind};
use rusqlite::params;
use serde_json::{json, Value};

use crate::error::{CoreError, CoreResult};
use crate::refused_bill::sent_bill;
use crate::refused_sale::FROM_BILL;
use crate::store::OutboxItem;
use crate::{changes, i18n, kds, ledger, sync_pull, till, MadarCore};

/// Who may say what became of a second payment (owner, 2026-12-30: branch
/// managers too): whoever may count the drawer. The one place to change it.
pub(crate) const SECOND_CAP: &str = "till.cash_spot_check";
/// The right it took before goes on working for whoever was given it.
const SECOND_CAPS: [&str; 2] = [SECOND_CAP, crate::DISCARD_CAP];
/// As [`madar_hub::Act::ResolvePayment`] in `hub_run::RIGHTS`.
const WORD_CAPS: [&str; 1] = ["till.force_close"];

/// How long Charge waits for the server to say whether it has the bill.
const K_SURE_WAIT: std::time::Duration = std::time::Duration::from_secs(6);
/// kv, per bill sent without an answer: the server has been read since, so its
/// copy may be on the list already.
const K_MAYBE: &str = "bill_maybe_there:";
/// kv, per refused bill: the server's bills it was sent again for.
const K_ASKED: &str = "bill_asked_of:";
/// kv, per payment (its outbox id): what its answer turned out to be.
const K_TWICE: &str = "paid_twice:";
/// kv, per payment: the server refused it once, so the guest may have paid
/// again since, and it is not certain that this one was money of its own.
const K_REFUSED: &str = "payment_refused:";

/// A payment whose answer was another payment's sale, or may have been.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PaidTwiceView {
    /// Its row in the list of what needs a person.
    pub id: String,
    pub till_id: String,
    /// `true`: taken twice, `amount_minor` goes back to the guest. `false`: the
    /// sale only reads differently from what was taken here, to be looked at.
    pub certain: bool,
    /// What the guest handed over with it, the tip included.
    pub amount_minor: i64,
    /// The part of it that is in the drawer.
    pub cash_minor: i64,
    /// What to say, in the till's language.
    pub words: String,
    /// The same in a few words, for the close of the till.
    pub short: String,
    /// Who can clear it, in the till's language; empty when the person signed
    /// in can.
    #[serde(default)]
    pub who: String,
}

/// What a payment's answer says of it.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum Answer {
    /// The sale it made, or nothing says otherwise.
    Its,
    /// Another payment's sale, for certain.
    Another,
    /// Its sale reads differently.
    Differs,
}

fn text<'a>(v: &'a Value, k: &str) -> &'a str {
    v[k].as_str().unwrap_or_default()
}

fn whole(v: &Value, k: &str) -> i64 {
    v[k].as_i64().unwrap_or(0)
}

/// The legs of a payment, as sent: `(method, amount)`.
fn legs(request: &Value) -> Vec<(String, i64)> {
    let split = request["payment_splits"]
        .as_array()
        .filter(|l| !l.is_empty());
    match split {
        Some(l) => l
            .iter()
            .map(|l| (text(l, "method").to_string(), whole(l, "amount")))
            .collect(),
        None => vec![(
            text(request, "payment_method").to_string(),
            whole(request, "total_amount"),
        )],
    }
}

fn instant(v: &Value) -> Option<madar_time::OffsetDateTime> {
    v.as_str().and_then(crate::time_compat::api_instant)
}

/// The moment one payment was made, as the till wrote it and as it came back.
/// The server keeps microseconds; a till whose clock is put right between two
/// sends moves the moment by whole seconds. What is left names the payment.
fn same_moment(a: &Value, b: &Value) -> bool {
    let (Some(a), Some(b)) = (instant(a), instant(b)) else {
        return false;
    };
    let micros = (a.unix_timestamp_nanos() / 1_000) - (b.unix_timestamp_nanos() / 1_000);
    let off = micros.rem_euclid(1_000_000);
    micros.abs() < 86_400_000_000 && (off <= 1 || off == 999_999)
}

/// What else is known of a payment when its answer comes.
#[derive(Clone, Default)]
pub(crate) struct Known {
    /// This sale answered another payment of this till before.
    pub(crate) answered_another: bool,
    /// This till holds another payment of the same bill, made at that moment.
    pub(crate) beside: Option<Value>,
    /// The server refused this payment before.
    pub(crate) refused: bool,
    /// The moment it was sent with cannot name it: an older version wrote none,
    /// or the till's clock was minutes off, where the server puts its own time.
    pub(crate) no_moment: bool,
}

/// From how far off a till's clock the server may put its own time in place of
/// a payment's (`MadarRust::clock`, five minutes, and room for the sending).
const K_CLOCK_OFF_SECS: i64 = 240;

/// Can the server's sale be asked for the moment this payment was made at?
/// `queued` is what the till wrote down, `sent` how it went out.
fn has_no_moment(queued: &Value, sent: &Value) -> bool {
    match (instant(queued), instant(sent)) {
        (Some(q), Some(s)) => (q.unix_timestamp() - s.unix_timestamp()).abs() > K_CLOCK_OFF_SECS,
        _ => true,
    }
}

/// Is `sale` the one this payment made? `sent` is the request as it went out.
pub(crate) fn judge(sent: &Value, sale: &Value, known: Known) -> Answer {
    // Refused before, the guest may have paid again instead of twice.
    let another = if known.refused {
        Answer::Differs
    } else {
        Answer::Another
    };
    let other_till = match (sale["till_id"].as_str(), sent["till_id"].as_str()) {
        (Some(theirs), Some(ours)) => !theirs.eq_ignore_ascii_case(ours),
        _ => false,
    };
    if known.answered_another || other_till {
        return another;
    }
    // The server keeps when a bill was paid as the till said it: the same
    // instant is this payment, whatever was worked out differently in it.
    if same_moment(&sent["settled_at"], &sale["created_at"]) {
        return Answer::Its;
    }
    if let Some(other) = &known.beside {
        // The other one's sale; or it can't be told whose it is.
        return if same_moment(other, &sale["created_at"]) {
            another
        } else {
            Answer::Differs
        };
    }
    // Made at another moment: another payment, though the till and the money are
    // the same. Nobody here knows of it, so it is a question and no more.
    if !known.no_moment && instant(&sale["created_at"]).is_some() {
        return Answer::Differs;
    }
    let one_method = sent["payment_splits"].as_array().is_none_or(Vec::is_empty)
        && sale["payment_legs"].as_array().is_none_or(|l| l.len() < 2);
    let method = one_method
        && !text(sale, "payment_method").is_empty()
        && text(sale, "payment_method") != text(sent, "payment_method");
    let tendered = matches!(
        (sale["amount_tendered"].as_i64(), sent["amount_tendered"].as_i64()),
        (Some(a), Some(b)) if a != b
    );
    if method || tendered {
        Answer::Differs
    } else {
        Answer::Its
    }
}

impl MadarCore {
    // ── One card ────────────────────────────────────────────────────────────

    /// This till's bills that went out and were never answered.
    fn unanswered_bills(&self) -> CoreResult<Vec<OutboxItem>> {
        if self.hub_on() {
            return Ok(Vec::new());
        }
        let mut rows = self.store.list_active_of_types(&["open_ticket"])?;
        rows.retain(|r| {
            r.status != "dead" && !self.not_there(&r.id) && self.server_ticket_id(&r.id) == r.id
        });
        Ok(rows)
    }

    /// The unanswered bills a read that goes out now can say something of.
    pub(crate) fn bills_out(&self) -> Vec<String> {
        let rows = self.unanswered_bills().unwrap_or_default();
        rows.into_iter().map(|r| r.id).collect()
    }

    /// The server was read: which of the bills it never answered does it have?
    /// The kitchen's copy of a round is named after the key this till sent it
    /// under and names the server's bill. The rest is asked again now, once per
    /// read, through the pump and under the same key: the read got through, so
    /// the answer may too. Until then such a bill MAY be on the list twice, if it
    /// was `out` before the read was.
    ///
    /// The same for a bill the server refused HERE: another till keeps a copy of
    /// it, and may have got it in since. Then this one is sent once more, to be
    /// answered with that very bill, instead of standing beside it.
    pub(crate) fn match_unanswered_bills(&self, out: &[String]) {
        let Ok(mut rows) = self.unanswered_bills() else {
            return;
        };
        let refused = self.refused_rows().unwrap_or_default();
        rows.extend(refused.into_iter().filter(|r| r.whole()).map(|r| r.row));
        if rows.is_empty() {
            return;
        }
        let bills = self.bill_source();
        let kitchen = self
            .sync_branch()
            .map(|b| sync_pull::rows_of_type(&self.store, &b, "kitchen_ticket"))
            .unwrap_or_default();
        let mut again = false;
        let mut refused_again = Vec::new();
        for r in rows {
            let Some((bill, _)) = sent_bill(&r) else {
                continue;
            };
            let sent: Value = serde_json::from_str(&r.payload).unwrap_or_default();
            // The server says the bill's own key where it is asked to.
            let named = bills
                .iter()
                .find(|b| {
                    b.client_key
                        .flatten()
                        .is_some_and(|k| k.to_string() == bill)
                })
                .map(|b| b.id.to_string());
            let round =
                kds::derive_kitchen_ticket_id(text(&sent["request"], "round_idempotency_key"));
            let theirs = round.and_then(|id| {
                kitchen
                    .iter()
                    .find(|k| text(k, "id") == id && text(k, "source_type") == "open_ticket")
                    .map(|k| text(k, "source_id").to_string())
            });
            let theirs = named.or(theirs.filter(|t| !t.is_empty()));
            if r.status == "dead" {
                if theirs.is_some() || self.may_be_in(&bill, &sent, &bills) {
                    refused_again.push(r.id.clone());
                }
                if theirs.is_none() {
                    continue;
                }
            }
            match theirs {
                Some(theirs) => {
                    let _ = self.store.id_map_put("open_ticket", &bill, &theirs);
                    self.rekey_ticket_customer(&bill, &theirs, None);
                }
                None if out.contains(&r.id) => {
                    let _ = self.store.kv_put(&format!("{K_MAYBE}{}", r.id), "1");
                }
                None => {}
            }
            // Only a send that met no server waits here with no attempt
            // counted; one the server failed on keeps its own wait.
            again |= r.status == "pending" && r.attempts == 0;
        }
        if !refused_again.is_empty() {
            again |= self
                .store
                .requeue_dead_ids(&refused_again)
                .is_ok_and(|n| n > 0);
        }
        if again {
            let _ = self.store.clear_network_backoff();
            self.send_in_background(Vec::new());
        }
        self.store
            .emit_changes(changes::tables_for_op("open_ticket"));
    }

    /// Could this bill of the server's be the one this till sent? Never an
    /// answer: only a reason to ask the server, or a person.
    fn could_be(&self, sent: &Value, theirs: &madar_api::models::OpenTicketView) -> bool {
        let table = theirs.table_id.flatten().map(|t| t.to_string());
        let items = sent["request"]["items"].as_array().map_or(0, Vec::len);
        // One whose own key is known is another bill, or tied already.
        theirs.client_key.flatten().is_none()
            && theirs.items.len() >= items
            && table.unwrap_or_default() == text(&sent["request"], "table_id")
            && !matches!(
                self.store
                    .id_map_client("open_ticket", &theirs.id.to_string()),
                Ok(Some(_))
            )
    }

    /// The bills of a read that may be one this till has the money of: charged
    /// though the server had not answered for it, its copy asks as well.
    pub(crate) fn may_be_paid(
        &self,
        server: &[madar_api::models::OpenTicketView],
    ) -> CoreResult<Vec<String>> {
        let mut paid = Vec::new();
        for r in self.unanswered_bills()? {
            if self.asked_since(&r.id) && self.is_paid(&r.id)? {
                paid.push(serde_json::from_str::<Value>(&r.payload)?);
            }
        }
        Ok(server
            .iter()
            .filter(|b| paid.iter().any(|sent| self.could_be(sent, b)))
            .map(|b| b.id.to_string())
            .collect())
    }

    /// Is there a bill of the server's nobody here knows that could be this
    /// refused one? Only a reason to ask about it, once for each such bill: the
    /// answer goes by the key, never by the looks.
    fn may_be_in(
        &self,
        id: &str,
        sent: &Value,
        bills: &[madar_api::models::OpenTicketView],
    ) -> bool {
        let kv = format!("{K_ASKED}{id}");
        let asked = self.store.kv_get(&kv).ok().flatten().unwrap_or_default();
        let new: Vec<String> = bills
            .iter()
            .filter(|b| self.could_be(sent, b))
            .map(|b| b.id.to_string())
            .filter(|b| !asked.contains(b.as_str()))
            .collect();
        !new.is_empty()
            && self
                .store
                .kv_put(&kv, &format!("{asked} {}", new.join(" ")))
                .is_ok()
    }

    /// A bill sent without an answer while the server was read since: its copy
    /// may be on the list. Not while it is on its way: that is a blink.
    pub(crate) fn maybe_there(&self, bill: &OutboxItem) -> bool {
        bill.status == "pending" && !self.not_there(&bill.id) && self.asked_since(&bill.id)
    }

    fn asked_since(&self, id: &str) -> bool {
        let said = self.store.kv_get(&format!("{K_MAYBE}{id}"));
        !self.hub_on() && said.ok().flatten().is_some()
    }

    /// The server says it does not have it: no copy of it is on the list,
    /// though a read came in while it was out.
    pub(crate) fn no_doubt(&self, bill: &str) {
        let _ = self.store.kv_delete(&format!("{K_MAYBE}{bill}"));
    }

    /// The bills a person charges anyway, while their Charge is open.
    fn anyway(&self) -> std::sync::MutexGuard<'_, std::collections::HashSet<String>> {
        self.charged_anyway
            .lock()
            .unwrap_or_else(|e| e.into_inner())
    }

    /// A person's word that a refused bill is charged all the same: this Charge
    /// only. Another word than the one of a bill nobody answered for.
    pub(crate) fn refused_word(&self, bill: &str, said: bool) {
        let word = format!("refused:{bill}");
        if said {
            self.anyway().insert(word);
        } else {
            self.anyway().remove(&word);
        }
    }

    pub(crate) fn refused_word_given(&self, bill: &str) -> bool {
        self.anyway().contains(&format!("refused:{bill}"))
    }

    fn still_unsure(&self, bill: &str) -> CoreResult<bool> {
        Ok(self.asked_since(bill) && self.unanswered_bills()?.iter().any(|r| r.id == bill))
    }

    /// The key of the words that stop a payment of this bill, if any: this till
    /// has its money, the server says it is closed, or nobody can say yet.
    async fn why_not_charge(&self, bill: &str) -> Result<Option<&'static str>, CoreError> {
        let asked = self.asked_since(bill);
        let anyway = self.anyway().contains(bill);
        // What is not known of it: whether it is on the list, or whether it is
        // the one that was charged here.
        let unsure = self.still_unsure(bill)?
            || self
                .may_be_paid(&self.bill_source())?
                .iter()
                .any(|b| b == bill);
        if unsure {
            let _ = self.store.clear_network_backoff();
            // Whoever charges it anyway has waited once already.
            if !anyway {
                let _ = tokio::time::timeout(K_SURE_WAIT, self.drain_outbox()).await;
            }
            self.send_in_background(Vec::new());
        }
        if let Some(paid) = Some(self.bill_paid_key(bill.to_string())).filter(|k| !k.is_empty()) {
            return Ok(Some(if paid == "bill.already_paid" {
                "bill.already_paid"
            } else {
                "bill.already_paid_waits"
            }));
        }
        if self.still_unsure(bill)? {
            return Ok((!anyway).then_some("bill.unsure"));
        }
        if !anyway
            && self
                .may_be_paid(&self.bill_source())?
                .iter()
                .any(|b| b == bill)
        {
            return Ok(Some("bill.unsure_paid"));
        }
        // It had to be asked, and the server's bill is not open any more:
        // somebody else took the money, or tore it up.
        let landed = self.server_ticket_id(bill);
        let open = || {
            self.bill_source()
                .iter()
                .any(|b| b.id.to_string() == landed)
        };
        Ok((asked && landed != bill && !open()).then_some("bill.closed_elsewhere"))
    }

    /// The same, asked by the payment itself: no money is written before.
    pub(crate) async fn sure_before_charge(&self, bill: &str) -> Result<(), CoreError> {
        if !self.asked_since(bill)
            && (self.hub_on()
                || !self
                    .may_be_paid(&self.bill_source())?
                    .iter()
                    .any(|b| b == bill))
        {
            return Ok(());
        }
        match self.why_not_charge(bill).await? {
            // `refuse_second_payment` lets the same payment through again.
            None | Some("bill.already_paid" | "bill.already_paid_waits") => Ok(()),
            Some(key) => Err(CoreError::Validation {
                field: key.replace('.', "_"),
                detail: i18n::tr(&self.current_locale(), key),
            }),
        }
    }

    // ── One payment ─────────────────────────────────────────────────────────

    pub(crate) fn payment_was_refused(&self, item: &OutboxItem) {
        if item.op_type == "settle_open_ticket" {
            let _ = self.store.kv_put(&format!("{K_REFUSED}{}", item.id), "1");
        }
    }

    /// The sale this answer names, already the answer to another payment here.
    fn answered_another(&self, item: &OutboxItem, sale: &str) -> CoreResult<bool> {
        self.store.with_conn(|c| {
            Ok(c.query_row(
                "SELECT EXISTS(SELECT 1 FROM id_map WHERE entity_type='order' AND server_id=?1
                               AND client_temp_id<>?2 AND client_temp_id LIKE '%:settle')",
                params![sale, item.id],
                |r| r.get(0),
            )?)
        })
    }

    fn refused_once(&self, payment: &str) -> CoreResult<bool> {
        Ok(self
            .store
            .kv_get(&format!("{K_REFUSED}{payment}"))?
            .is_some())
    }

    /// The moment of another payment of the same bill on this till, by either of
    /// the bill's ids. Not one that was refused, nor one already set aside.
    fn paid_beside(&self, item: &OutboxItem) -> CoreResult<Option<Value>> {
        let Some(bill) = item.id.strip_suffix(":settle") else {
            return Ok(None);
        };
        let ids: Vec<String> = [
            Some(bill.to_string()),
            Some(self.server_ticket_id(bill)),
            self.store.id_map_client("open_ticket", bill)?,
        ]
        .into_iter()
        .flatten()
        .filter(|id| id != bill)
        .map(|id| format!("{id}:settle"))
        .collect();
        for other in self.store.list_active_of_types(&["settle_open_ticket"])? {
            if !ids.contains(&other.id)
                || self
                    .store
                    .kv_get(&format!("{K_TWICE}{}", other.id))?
                    .is_some()
                || self.refused_once(&other.id)?
            {
                continue;
            }
            let sent: Value = serde_json::from_str(&other.payload)?;
            let at = &sent["request"]["settled_at"];
            return Ok(Some(if at.is_string() {
                at.clone()
            } else {
                json!(other.event_at)
            }));
        }
        Ok(None)
    }

    /// A payment came back with a sale. `true`: it is not that sale's payment,
    /// or may not be, and it now waits for a person.
    pub(crate) fn keep_second_payment(
        &self,
        item: &OutboxItem,
        sale: Option<&Value>,
    ) -> CoreResult<bool> {
        let Some(sale) = sale.filter(|s| {
            matches!(&*item.op_type, "settle_open_ticket" | "create_order")
                && !self.hub_on()
                && s["id"].is_string()
        }) else {
            return Ok(false);
        };
        let queued: Value = serde_json::from_str(&item.payload)?;
        // A counter sale has a key of its own; one made of a refused bill has
        // the bill's, and another till may have sold the same bill.
        let from_bill = queued.get(FROM_BILL).is_some();
        if item.op_type == "create_order" && !from_bill {
            return Ok(false);
        }
        // A payment that went through a hub is told apart by its own id.
        if queued.get("payment_id").is_some() {
            return Ok(false);
        }
        let mut sent = queued["request"].clone();
        let at = if from_bill {
            "created_at"
        } else {
            "settled_at"
        };
        // As it went out, the till's clock put right (`goes with the send`).
        if let Ok((env, _)) = self.replay_envelope(item) {
            sent["settled_at"] = env["request"][at].clone();
        }
        let known = Known {
            no_moment: has_no_moment(&queued["request"][at], &sent["settled_at"]),
            answered_another: self.answered_another(item, text(sale, "id"))?,
            beside: self.paid_beside(item)?,
            refused: self.refused_once(&item.id)?,
        };
        let certain = match judge(&sent, sale, known) {
            Answer::Its => return Ok(false),
            Answer::Another => true,
            Answer::Differs => false,
        };
        let methods = ledger::views::payment_method_rows(&self.store);
        let is_cash = |name: &str| {
            methods
                .iter()
                .find(|m| m.name == name)
                .map_or(name.eq_ignore_ascii_case("cash"), |m| m.is_cash)
        };
        let taken = legs(&sent);
        let tip = whole(&sent, "tip_amount");
        let tip_by = Some(text(&sent, "tip_payment_method"))
            .filter(|m| !m.is_empty())
            .unwrap_or(text(&sent, "payment_method"));
        let cash = taken
            .iter()
            .filter(|(m, _)| is_cash(m))
            .map(|l| l.1)
            .sum::<i64>()
            + if is_cash(tip_by) { tip } else { 0 };
        let amount = taken.iter().map(|l| l.1).sum::<i64>() + tip;
        // What to name in the words: what was taken, or what was booked.
        let told = if certain {
            taken.clone()
        } else {
            legs(&json!({
                "payment_method": sale["payment_method"],
                "total_amount": sale["total_amount"],
                "payment_splits": sale["payment_legs"].as_array().filter(|l| l.len() > 1),
            }))
        };
        let of = if certain {
            amount
        } else {
            whole(sale, "total_amount")
        };
        let (words, short) = self.twice_words(certain, of, cash, &told);
        let view = PaidTwiceView {
            id: item.id.clone(),
            till_id: item.till_id.clone().unwrap_or_default(),
            certain,
            amount_minor: amount,
            cash_minor: cash,
            words: words.clone(),
            short,
            who: String::new(),
        };
        // With what the words are made of, for a language chosen later.
        let mut kept = json!(view);
        kept["told"] = json!([of, told]);
        self.store.with_tx_touch(|tx, touched| {
            // Its own row in the books of this till: the answer is the other
            // payment's, and the two would be read as one sale.
            let old = item.entity_id.clone().unwrap_or_default();
            let own = format!("{}:again", item.id);
            if old != own {
                let mine = ledger::stored(tx, ledger::T_ORDER, &old)?;
                tx.execute(
                    "UPDATE outbox SET entity_id=?2 WHERE seq=?1",
                    params![item.seq, certain.then_some(&own)],
                )?;
                if let (true, Some(mine)) = (certain, &mine) {
                    let mut row = mine.raw.clone();
                    for k in [
                        "order_number",
                        "order_ref",
                        "open_ticket_id",
                        "display_number",
                    ] {
                        row[k] = Value::Null;
                    }
                    row["id"] = json!(own);
                    row["idempotency_key"] = json!(own);
                    row["status"] = json!("completed");
                    row["till_id"] = sent["till_id"].clone();
                    row["shift_id"] = sent["till_id"].clone();
                    row["created_at"] = sent["settled_at"].clone();
                    row["payment_method"] = sent["payment_method"].clone();
                    row["total_amount"] = json!(amount - tip);
                    row["amount_tendered"] = sent["amount_tendered"].clone();
                    row["tip_amount"] = json!(tip);
                    row["tip_payment_method"] = sent["tip_payment_method"].clone();
                    row["tip_is_cash"] = json!((tip > 0).then(|| is_cash(tip_by)));
                    row["payment_legs"] = taken
                        .iter()
                        .map(|(m, a)| json!({ "method": m, "amount": a, "is_cash": is_cash(m) }))
                        .collect();
                    ledger::write_row(
                        tx,
                        ledger::T_ORDER,
                        &own,
                        &row,
                        ledger::Origin::Local,
                        None,
                    )?;
                }
                if mine.is_some_and(|m| m.origin == "local" && m.srv_raw.is_none())
                    && !ledger::is_protected(tx, ledger::T_ORDER, &old)?
                {
                    ledger::delete_row(tx, ledger::T_ORDER, &old)?;
                }
            }
            // The sale itself, as the server has it.
            let key = text(sale, "idempotency_key").to_string();
            let answered = OutboxItem {
                entity_id: Some(key).filter(|k| !k.is_empty()),
                ..item.clone()
            };
            touched.extend(ledger::fold::fold(tx, &answered, Some(sale), &methods)?);
            // It made no sale: nothing prints from it.
            tx.execute(
                "DELETE FROM id_map WHERE entity_type='order' AND client_temp_id=?1",
                [&item.id],
            )?;
            tx.execute(
                "UPDATE outbox SET failing_since=NULL WHERE seq=?1",
                [item.seq],
            )?;
            sync_pull::put_kv(tx, &format!("{K_TWICE}{}", item.id), &kept.to_string())?;
            Ok(())
        })?;
        self.store.mark_dead(item.seq, &words)?;
        self.store
            .emit_changes(changes::tables_for_op(&item.op_type));
        self.push_diag("error", format!("{} answered with another sale", item.id));
        Ok(true)
    }

    /// The dead rows "Retry" sends again, of one till or of all. Not a second
    /// payment: its answer is known, and only a person can clear it. Sent again
    /// it would be out of sight until the server is back.
    pub(crate) fn retry_dead(&self, till: Option<&str>) -> CoreResult<u32> {
        let mut ids = Vec::new();
        for r in self.store.list_active()? {
            if r.status == "dead"
                && till.is_none_or(|t| r.till_id.as_deref() == Some(t))
                && self.store.kv_get(&format!("{K_TWICE}{}", r.id))?.is_none()
            {
                ids.push(r.id);
            }
        }
        self.store.requeue_dead_ids(&ids)
    }

    /// The rights that throwing the dead row `id` away takes: any one of them.
    /// A manager's word on a payment is taken back by whoever may give it.
    pub(crate) fn discard_caps(&self, id: &str) -> &'static [&'static str] {
        if self.is_a_word(id) {
            return &WORD_CAPS;
        }
        match self.store.kv_get(&format!("{K_TWICE}{id}")) {
            Ok(Some(_)) => &SECOND_CAPS,
            _ => &SECOND_CAPS[1..],
        }
    }

    /// Whose PIN clears a second payment here, so that nobody tries theirs in
    /// vain. By the rights this branch's people hold; by the right's own
    /// defaults while none of them is known.
    fn who_clears(&self) -> String {
        if self.holds_any(&SECOND_CAPS) {
            return String::new();
        }
        let branch = self.sync_branch().unwrap_or_default();
        let caps = || SECOND_CAPS.iter().filter_map(|c| Cap::from_key(c));
        let asks: Vec<_> = caps()
            .map(|c| crate::approvals::request(c, None, None, None))
            .collect();
        let holders: Vec<Kinds> = sync_pull::rows_of_type(&self.store, &branch, "teller")
            .iter()
            .filter_map(|p| {
                let who = text(p, "id");
                let grants = self.grants_at(&branch, who)?;
                asks.iter()
                    .any(|ask| can_approve(&grants, who, "", ask).is_ok())
                    .then_some(())?;
                Some(grants.kinds)
            })
            .collect();
        let manager = if holders.is_empty() {
            caps().any(|c| c.meta().defaults.contains(RoleKind::BranchManager))
        } else {
            holders.iter().any(|k| !k.contains(RoleKind::OrgAdmin))
        };
        let key = if manager {
            "bill.manager_clears"
        } else {
            "bill.owner_clears"
        };
        i18n::tr(&self.current_locale(), key)
    }

    /// The entry `id` is thrown away with its row.
    pub(crate) fn forget_second_payment(&self, id: &str) {
        let _ = self.store.kv_delete(&format!("{K_TWICE}{id}"));
        let _ = self.store.kv_delete(&format!("{K_REFUSED}{id}"));
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Asked before Charge opens for a bill marked as possibly on the list
    /// already. Sends it once more and waits a moment. The key of the words
    /// that stop the payment, `bill.unsure` when a person must decide, empty
    /// when it can be charged.
    pub async fn before_charge_key(&self, ticket_id: String) -> Result<String, CoreError> {
        // Another Charge: what was said at the last one does not count.
        self.charge_over(ticket_id.clone());
        let key = self.why_not_charge(&ticket_id).await?;
        Ok(key.unwrap_or_default().to_string())
    }

    /// A person looked at the list and charges this bill all the same: this
    /// once, until [`Self::charge_over`].
    pub fn charge_anyway(&self, ticket_id: String) -> Result<(), CoreError> {
        let by = self.outbox_meta().0.unwrap_or_default();
        self.anyway().insert(ticket_id.clone());
        self.push_diag(
            "warn",
            format!("bill {ticket_id} charged without the server's answer, by {by}"),
        );
        Ok(())
    }

    /// Charge was put away, paid or not: the next one asks again.
    pub fn charge_over(&self, ticket_id: String) {
        self.anyway().remove(&ticket_id);
        self.refused_word(&ticket_id, false);
    }

    /// What to say of a second payment, and the same for the close of the till,
    /// in the till's language of now.
    fn twice_words(
        &self,
        certain: bool,
        amount: i64,
        cash: i64,
        legs: &[(String, i64)],
    ) -> (String, String) {
        let locale = self.current_locale();
        let money = |m: i64| self.money_words(m);
        let name = |m: &str| self.payment_method_label(m.to_string());
        let by = match legs {
            [(m, _)] => name(m),
            many => many
                .iter()
                .map(|(m, a)| format!("{} {}", name(m), money(*a)))
                .collect::<Vec<_>>()
                .join(", "),
        };
        let key = if certain {
            "bill.paid_twice"
        } else {
            "bill.check_payment"
        };
        let words = i18n::tr(&locale, key)
            .replace("{amount}", &money(amount))
            .replace("{method}", &by);
        let short = if certain {
            i18n::tr(&locale, "bill.paid_twice_close").replace("{amount}", &money(cash))
        } else {
            words.clone()
        };
        (words, short)
    }

    /// The payments that need a person: taken a second time, or booked by the
    /// server differently. Oldest first, and kept over a restart.
    pub fn paid_twice(&self) -> Result<Vec<PaidTwiceView>, CoreError> {
        let rows = self
            .store
            .list_active_of_types(&["settle_open_ticket", "create_order"])?;
        let mut open: Vec<PaidTwiceView> = rows
            .into_iter()
            .filter(|r| r.status == "dead")
            .filter_map(|r| self.store.kv_get(&format!("{K_TWICE}{}", r.id)).ok()?)
            .filter_map(|v| {
                let v: Value = serde_json::from_str(&v).ok()?;
                let told = serde_json::from_value::<(i64, Vec<(String, i64)>)>(v["told"].clone());
                let mut p: PaidTwiceView = serde_json::from_value(v).ok()?;
                if let Ok((of, legs)) = told {
                    (p.words, p.short) = self.twice_words(p.certain, of, p.cash_minor, &legs);
                }
                Some(p)
            })
            .collect();
        if !open.is_empty() {
            let who = self.who_clears();
            open.iter_mut().for_each(|p| p.who.clone_from(&who));
        }
        Ok(open)
    }

    /// The PIN of somebody who may say what became of the second payment `id`.
    /// The server is asked about this very bill: without one it does not look
    /// at the PIN, and an owner this till has never seen would be a stranger.
    pub fn approve_second_payment(
        &self,
        id: String,
        approver_pin: String,
    ) -> Result<crate::approvals::ApprovalView, CoreError> {
        self.approve_discard(id, approver_pin)
    }

    /// A manager says what became of a second payment. Given back: it leaves
    /// the drawer's figures. The guest has left (`in_drawer`): the money stays
    /// in them, as a pay-in with its reason. The owner gets a record of both.
    pub async fn close_second_payment(
        &self,
        id: String,
        in_drawer: bool,
        approval: Option<crate::approvals::ApprovalView>,
    ) -> Result<bool, CoreError> {
        let Some(it) = self.paid_twice()?.into_iter().find(|p| p.id == id) else {
            return Ok(false);
        };
        let what = if in_drawer {
            "bill.second_kept"
        } else {
            "bill.second_returned"
        };
        let what = i18n::tr(&self.current_locale(), what);
        let same_till =
            till::current(&self.store)?.is_some_and(|t| t.is_open && t.id == it.till_id);
        // The owner reads this on the record.
        let said = format!("{} {what}", it.words);
        // A closed drawer was counted with the money in it already.
        let kept = (in_drawer && it.certain && it.cash_minor > 0 && same_till)
            .then(|| {
                self.cash_movement_op(
                    it.cash_minor,
                    said.clone(),
                    Some("pay_in".into()),
                    None,
                    None,
                    till::PayOutLabel::default(),
                )
            })
            .transpose()?;
        self.stop_if_booked(&id, approval.as_ref()).await?;
        // The gate is the discard's own: a manager, or a manager's PIN. The
        // pay-in is written with it, or neither is.
        self.discard_with(id, approval, Some(said), kept)
    }
}
