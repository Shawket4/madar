//! A bill the server refused, or a round of one. Its send is over (`dead` in
//! the outbox) but the guests are still at the table, so the bill stays on the
//! floor with the server's reason, is sent again under the same keys, and no
//! money is taken for it before the cashier has read why. What becomes of the
//! money of a guest who pays all the same is in `refused_sale.rs`.
//!
//! Only what the server CERTAINLY does not have: a send whose answer was lost
//! may have landed, and its bill comes back with the next read. That one stays
//! where it always was, in the list of unsent work. What the server said is kept
//! per send, so it holds after a restart. Nothing here runs where the branch has
//! a hub: refusals there are the shop's own business (`hub_send.rs`).

use rusqlite::OptionalExtension;
use serde_json::Value;

use crate::error::CoreError;
use crate::store::OutboxItem;
use crate::refused_sale::Anyway;
use crate::{changes, i18n, tickets, MadarCore};

/// How long a person's "Send again" waits for the server's answer.
const K_AGAIN_WAIT: std::time::Duration = std::time::Duration::from_secs(6);
/// kv, per send: it is not at the server. Gone while it is being sent, and for
/// good once a send of it went unanswered, until the server looks for it.
const K_NOT_THERE: &str = "bill_not_there:";
const SENDS: [&str; 3] = ["open_ticket", "ticket_add_round", "lan_mirror"];
/// kv, per bill: the server refused it from here before. Gone at its ack.
const K_WAS_REFUSED: &str = "bill_was_refused:";
/// On the shop's network: the server has this bill by now.
pub(crate) const LANDED: &str = "ticket.landed";
/// On the shop's network: this refused bill was thrown away.
pub(crate) const REFUSED_GONE: &str = "ticket.refused_gone";

/// Why a refused bill is still here.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct RefusedBillView {
    /// The server's reason, in the till's language.
    pub reason: String,
    /// The bill itself was refused; `false`: only a round of it was, and the
    /// server has the rest.
    pub whole: bool,
    /// The guest has paid already and the payment waits for this bill.
    pub paid: bool,
}

/// One refused send: a bill's fire, or a round. This device's own, or the copy
/// it keeps of a peer's: the waiter's refused bill is on every till that heard
/// it, and any of them can send it again or charge it.
pub(crate) struct Refused {
    pub(crate) row: OutboxItem,
    /// The bill, by the id it had when this was queued.
    pub(crate) bill: String,
    /// The bill itself, not a round of it.
    pub(crate) whole: bool,
}

impl Refused {
    pub(crate) fn whole(&self) -> bool {
        self.whole
    }
}

/// The bill a send is for, and whether it opens it. `None`: no such send.
pub(crate) fn sent_bill(row: &OutboxItem) -> Option<(String, bool)> {
    match row.op_type.as_str() {
        "open_ticket" => Some((row.id.clone(), true)),
        "ticket_add_round" => Some((edited_bill(row)?, false)),
        "lan_mirror" => {
            let said: Value = serde_json::from_str(&row.payload).ok()?;
            let (at, whole) = match said["op"].as_str()? {
                "fire_open_ticket" => (&said["request"]["idempotency_key"], true),
                "add_ticket_round" => (&said["ticket_id"], false),
                _ => return None,
            };
            Some((at.as_str()?.to_string(), whole))
        }
        _ => None,
    }
}

/// The bill an edit is on (a round, a void, its customer).
pub(crate) fn edited_bill(row: &OutboxItem) -> Option<String> {
    if !matches!(
        row.op_type.as_str(),
        "ticket_add_round" | "void_ticket" | "void_ticket_line" | "set_ticket_customer"
    ) {
        return None;
    }
    let said: Value = serde_json::from_str(&row.payload).ok()?;
    said["ticket_id"].as_str().map(String::from)
}

/// Did the server look for this send by its key before it said no? It does so
/// for every bill and round it can read from a sender it accepts, and one it has
/// is answered with a yes. What it says before that tells nothing.
fn looked_for(status: u16, body: &str) -> bool {
    matches!(status, 400 | 404 | 409 | 422)
        && !body.contains("Json deserialize error")
        && !body.contains("ACT_PERSON_MISMATCH")
        && serde_json::from_str::<Value>(body).is_ok_and(|v| v.get("error").is_some())
}

/// Take rows out of the outbox (never one that is being sent).
pub(crate) fn drop_rows<'a>(
    tx: &rusqlite::Connection,
    ids: impl IntoIterator<Item = &'a String>,
) -> Result<(), CoreError> {
    for id in ids {
        tx.execute(
            "DELETE FROM outbox WHERE id=?1 AND status IN ('pending','dead')",
            [id],
        )?;
    }
    Ok(())
}

/// Two settles say the same of what the guest handed over.
pub(crate) fn same_money(one: &Value, two: &Value) -> bool {
    [
        "payment_method",
        "amount_tendered",
        "tip_amount",
        "tip_payment_method",
        "payment_splits",
    ]
    .iter()
    .all(|k| one[k] == two[k])
}

impl MadarCore {
    /// A bill or a round was queued just now: nobody else has it.
    pub(crate) fn not_sent_yet(&self, id: &str) -> Result<(), CoreError> {
        self.store.kv_put(&format!("{K_NOT_THERE}{id}"), "1")
    }

    pub(crate) fn not_there(&self, id: &str) -> bool {
        let said = self.store.kv_get(&format!("{K_NOT_THERE}{id}"));
        said.ok().flatten().is_some()
    }

    /// It is about to be sent: until the server answers, nobody can say it does
    /// not have it (the app may die in between). Answers what was known.
    pub(crate) fn goes_out(&self, item: &OutboxItem) -> bool {
        let known = sent_bill(item).is_some() && self.not_there(&item.id);
        if known {
            let _ = self.store.kv_delete(&format!("{K_NOT_THERE}{}", item.id));
        }
        known
    }

    /// The server's no to it, if that is what came back.
    pub(crate) fn answered(&self, item: &OutboxItem, known: bool, refusal: Option<&(u16, String)>) {
        let Some((status, body)) = refusal.filter(|_| sent_bill(item).is_some()) else {
            return;
        };
        // Any no leaves it where it was before this send.
        let still = known && (400..500).contains(status) && *status != 408;
        if still || looked_for(*status, body) {
            let _ = self.not_sent_yet(&item.id);
            self.no_doubt(&item.id);
            if let Some((bill, true)) = sent_bill(item) {
                let _ = self.store.kv_put(&format!("{K_WAS_REFUSED}{bill}"), "1");
            }
        }
    }

    /// Every bill and round here the server refused for certain, oldest first.
    pub(crate) fn refused_rows(&self) -> Result<Vec<Refused>, CoreError> {
        if self.hub_on() {
            return Ok(Vec::new());
        }
        Ok(self
            .store
            .list_active_of_types(&SENDS)?
            .into_iter()
            .filter(|r| r.status == "dead" && self.not_there(&r.id))
            .filter_map(|row| {
                let (bill, whole) = sent_bill(&row)?;
                // Another device's copy of it landed: the bill is there.
                if whole && self.server_ticket_id(&bill) != bill {
                    return None;
                }
                Some(Refused { row, bill, whole })
            })
            .collect())
    }

    /// The refused sends of one bill, by either of its ids.
    pub(crate) fn refused_of(&self, ticket_id: &str) -> Result<Vec<Refused>, CoreError> {
        let landed = self.server_ticket_id(ticket_id);
        Ok(self
            .refused_rows()?
            .into_iter()
            .filter(|r| r.bill == ticket_id || self.server_ticket_id(&r.bill) == landed)
            .collect())
    }

    /// The payment this till took for a bill: waiting, on its way, given up on
    /// without an answer, or sent. One the server refused is none: the bill is
    /// charged again. A bill has one payment, its parts are legs of it.
    pub(crate) fn payment_of(&self, bill: &str) -> Result<Option<(String, Value)>, CoreError> {
        let mut ids = vec![bill.to_string(), self.server_ticket_id(bill)];
        ids.extend(self.store.id_map_client("open_ticket", bill)?);
        for id in ids {
            let row = self.store.with_conn(|c| {
                Ok(c.query_row(
                    "SELECT status, payload FROM outbox WHERE id=?1
                     AND (status<>'dead' OR failing_since IS NOT NULL)",
                    [format!("{id}:settle")],
                    |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
                )
                .optional()?)
            })?;
            if let Some((status, said)) = row {
                return Ok(Some((status, serde_json::from_str(&said)?)));
            }
        }
        // Booked as a sale of its own, here or on another till: its row in the
        // queue says what was handed over, while this device still has it.
        let Some(sale) = self.sold_as(bill)? else {
            return Ok(None);
        };
        self.store.with_conn(|c| {
            let row = c
                .query_row(
                    "SELECT status, payload FROM outbox WHERE id=?1 AND op_type='create_order'",
                    [&sale],
                    |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
                )
                .optional()?;
            Ok(Some(match row {
                Some((status, said)) => (status, serde_json::from_str(&said)?),
                None => ("acked".into(), Value::Null),
            }))
        })
    }

    pub(crate) fn is_paid(&self, bill: &str) -> Result<bool, CoreError> {
        Ok(self.payment_of(bill)?.is_some())
    }

    /// The words for a bill this till has the money of, as a key.
    fn paid_key(&self, bill: &str) -> Result<Option<&'static str>, CoreError> {
        let Some((status, _)) = self.payment_of(bill)? else {
            return Ok(None);
        };
        if status == "dead" && self.owner_has_payment(bill)? {
            return Ok(Some("sync.err_kept_money"));
        }
        Ok(Some(match &*status {
            "acked" => "bill.already_paid",
            _ => "bill.already_paid_waits",
        }))
    }

    /// The server keeps this bill's payment for the owner, and may still book it.
    fn owner_has_payment(&self, bill: &str) -> Result<bool, CoreError> {
        let mut ids = vec![bill.to_string(), self.server_ticket_id(bill)];
        ids.extend(self.store.id_map_client("open_ticket", bill)?);
        let mut rows: Vec<String> = ids.iter().map(|id| format!("{id}:settle")).collect();
        rows.extend(self.sold_as(bill)?);
        for row in rows {
            if self.owner_has(&row)? {
                return Ok(true);
            }
        }
        Ok(false)
    }

    /// Before a payment is written: a bill paid here is not paid a second time.
    /// The same payment pressed again is no second one (the row takes it).
    pub(crate) fn refuse_second_payment(
        &self,
        bill: &str,
        asked: &madar_api::models::SettleOpenTicketRequest,
    ) -> Result<(), CoreError> {
        let Some((_, first)) = self.payment_of(bill)? else {
            return Ok(());
        };
        let asked = serde_json::to_value(asked)?;
        // The bill's own figures are not compared: a paid bill is off the board,
        // and has no price here any more.
        if same_money(&asked, &first["request"]) {
            return Ok(());
        }
        let key = self.paid_key(bill)?.unwrap_or("bill.already_paid");
        Err(CoreError::Validation {
            field: "bill_paid".into(),
            detail: i18n::tr(&self.current_locale(), key),
        })
    }

    pub(crate) fn reason_of(&self, row: &OutboxItem) -> String {
        row.last_error
            .clone()
            .filter(|e| !e.trim().is_empty())
            .unwrap_or_else(|| i18n::tr(&self.current_locale(), "sync.refused"))
    }

    /// Say on each bill of a read what the server refused of it.
    pub(crate) fn mark_refused(
        &self,
        refused: &[Refused],
        out: &mut [tickets::TicketView],
    ) -> Result<(), CoreError> {
        for r in refused {
            let landed = self.server_ticket_id(&r.bill);
            let Some(t) = out.iter_mut().find(|t| t.id == r.bill || t.id == landed) else {
                continue;
            };
            // The bill's own refusal says it all; the first round's otherwise.
            if t.refused.as_ref().is_some_and(|s| s.whole || !r.whole()) {
                continue;
            }
            let paid = r.whole() && self.is_paid(&r.bill)?;
            t.already_paid |= paid;
            t.refused = Some(RefusedBillView {
                reason: self.reason_of(&r.row),
                whole: r.whole(),
                paid,
            });
        }
        Ok(())
    }

    /// Charging a bill: one the server refused is sent again first. Refused once
    /// more, the cashier hears why before any money is taken, and it is taken
    /// only on their word ([`Self::take_refused_anyway`]). No answer: it is a
    /// bill on its way, and its payment waits for it as any other does.
    pub(crate) async fn resend_before_charge(&self, ticket_id: &str) -> Result<Anyway, CoreError> {
        // Sent and never answered: is it on the list already? (`one_bill.rs`)
        self.sure_before_charge(ticket_id).await?;
        if self.refused_of(ticket_id)?.is_empty() {
            return Ok(Anyway::No);
        }
        self.send_refused(ticket_id).await?;
        let mut left = self.refused_of(ticket_id)?;
        let Some(first) = left.iter().find(|r| r.whole()).or(left.first()) else {
            return Ok(Anyway::No);
        };
        if !self.refused_word_given(ticket_id) {
            let because = if first.whole() {
                "bill.refused_because"
            } else {
                "bill.refused_round_because"
            };
            return Err(CoreError::Validation {
                field: "bill_refused".into(),
                detail: i18n::tr(&self.current_locale(), because)
                    .replace("{reason}", &self.reason_of(&first.row)),
            });
        }
        if let Some(at) = left.iter().position(Refused::whole) {
            return Ok(Anyway::AsASale(Box::new(left.swap_remove(at))));
        }
        left.into_iter()
            .map(|r| {
                let told = self.told_the_owner(&r.row, None, None)?;
                Ok((r.row, told))
            })
            .collect::<Result<Vec<_>, CoreError>>()
            .map(Anyway::WithoutRounds)
    }

    /// Put a bill's refused sends back in the queue, as they are, and wait a
    /// moment for the pump to send them.
    pub(crate) async fn send_refused(&self, ticket_id: &str) -> Result<(), CoreError> {
        let of = self.refused_of(ticket_id)?;
        let ids: Vec<String> = of.into_iter().map(|r| r.row.id).collect();
        self.unpark_if_token_accepted().await;
        self.store.requeue_dead_ids(&ids)?;
        let _ = tokio::time::timeout(K_AGAIN_WAIT, self.drain_outbox()).await;
        self.send_in_background(Vec::new());
        self.store
            .emit_changes(changes::tables_for_op("open_ticket"));
        Ok(())
    }

    /// What is thrown away with a refused bill: its rounds and the edits that
    /// wait for it. And whether its guest has paid, which makes it money.
    pub(crate) fn goes_with_the_bill(
        &self,
        dead: &OutboxItem,
    ) -> Result<(Vec<OutboxItem>, bool), CoreError> {
        let refused = self.refused_rows()?;
        let Some(r) = refused.iter().find(|r| r.whole() && r.row.id == dead.id) else {
            return Ok((Vec::new(), false));
        };
        Ok((self.edits_of(&r.bill)?, self.is_paid(&r.bill)?))
    }

    /// Everything here that waits for a bill, a peer's rounds of it included.
    pub(crate) fn edits_of(&self, bill: &str) -> Result<Vec<OutboxItem>, CoreError> {
        let mut rows = self.store.list_active()?;
        rows.retain(|i| {
            edited_bill(i).or_else(|| sent_bill(i).filter(|s| !s.1).map(|s| s.0)).as_deref()
                == Some(bill)
        });
        Ok(rows)
    }

    /// The server took a bill. A device it was refused from may still show it as
    /// refused, paid or not by now: told, that one asks the server again.
    pub(crate) fn say_landed(&self, item: &OutboxItem) {
        let Some((bill, true)) = sent_bill(item).filter(|_| !self.hub_on()) else {
            return;
        };
        let kv = format!("{K_WAS_REFUSED}{bill}");
        let was = self.store.kv_get(&kv).ok().flatten().is_some();
        let _ = self.store.kv_delete(&kv);
        if was || item.op_type == "lan_mirror" {
            self.tell_kitchens(
                format!("bill_landed:{bill}"),
                LANDED,
                serde_json::json!({ "bill": bill }),
            );
        }
    }

    /// Heard from a peer: the server has that bill. Sent again under its own
    /// key, it is answered with it: the peer's word alone decides nothing.
    pub(crate) fn hear_landed(&self, data: &str) -> Result<(), CoreError> {
        let said: Value = serde_json::from_str(data).unwrap_or_default();
        let of = self.refused_of(said["bill"].as_str().unwrap_or_default())?;
        let ids: Vec<String> = of.into_iter().map(|r| r.row.id).collect();
        if !ids.is_empty() && self.store.requeue_dead_ids(&ids)? > 0 {
            self.send_in_background(Vec::new());
        }
        Ok(())
    }

    /// A refused bill was thrown away here: the tills that keep a copy of it do
    /// not go on showing it.
    pub(crate) fn say_refused_gone(&self, dead: &OutboxItem) {
        if let Some((bill, true)) = sent_bill(dead).filter(|_| !self.hub_on()) {
            self.tell_kitchens(
                format!("refused_gone:{bill}"),
                REFUSED_GONE,
                serde_json::json!({ "bill": bill }),
            );
        }
    }

    /// Heard from a peer: that bill was thrown away. Only a copy the server
    /// refused goes; money taken here for it stays, with its bill.
    pub(crate) fn hear_refused_gone(&self, data: &str) -> Result<(), CoreError> {
        let said: Value = serde_json::from_str(data).unwrap_or_default();
        let Some(bill) = said["bill"].as_str() else {
            return Ok(());
        };
        if self.is_paid(bill)? {
            return Ok(());
        }
        for r in self.refused_of(bill)? {
            if !r.whole() || r.row.op_type != "lan_mirror" {
                continue;
            }
            let with_it = self.edits_of(&r.bill)?;
            self.store.with_tx_touch(|tx, touched| {
                drop_rows(tx, std::iter::once(&r.row.id).chain(with_it.iter().map(|i| &i.id)))?;
                touched.extend(changes::tables_for_op("open_ticket"));
                Ok(())
            })?;
            self.goes_out(&r.row); // nothing is known of a send that is no more
        }
        Ok(())
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Asked before Charge opens for a bill: has this till taken its payment
    /// already? The key of the words that say so, empty when it has not. Where
    /// the shop has a main device, that one answers for the bill instead.
    pub fn bill_paid_key(&self, ticket_id: String) -> String {
        if self.hub_on() {
            return String::new();
        }
        let key = self.paid_key(&ticket_id).ok().flatten();
        key.unwrap_or_default().to_string()
    }

    /// Send a bill the server refused again, or its refused rounds, under the
    /// same keys. `refused` in the answer: still not taken, and the bill's own
    /// `refused` says why. `queued_offline`: no answer yet, it goes by itself.
    pub async fn send_bill_again(
        &self,
        ticket_id: String,
    ) -> Result<tickets::TicketFiredView, CoreError> {
        self.send_refused(&ticket_id).await?;
        let refused = !self.refused_of(&ticket_id)?.is_empty();
        let landed = self.server_ticket_id(&ticket_id);
        let waits = |i: &OutboxItem| {
            sent_bill(i)
                .map(|s| s.0)
                .or_else(|| edited_bill(i))
                .is_some_and(|b| b == ticket_id || b == landed)
        };
        let queued_offline = refused || self.store.pending()?.iter().any(waits);
        Ok(tickets::TicketFiredView {
            ticket_id: landed,
            ticket_ref: None,
            queued_offline,
            refused,
        })
    }

    /// Give a refused bill another table, or none, and send it again under the
    /// same key.
    pub async fn refused_bill_table(
        &self,
        ticket_id: String,
        table_id: Option<String>,
    ) -> Result<tickets::TicketFiredView, CoreError> {
        for r in self.refused_of(&ticket_id)?.iter().filter(|r| r.whole()) {
            let mut said: Value = serde_json::from_str(&r.row.payload)?;
            said["request"]["table_id"] = serde_json::json!(table_id);
            self.store.set_payload(r.row.seq, &said.to_string())?;
        }
        self.send_bill_again(ticket_id).await
    }
}
