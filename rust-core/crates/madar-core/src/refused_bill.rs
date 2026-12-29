//! A bill the server refused, or a round of one. Its send is over (`dead` in
//! the outbox) but the guests are still at the table, so the bill stays on the
//! floor with the server's reason, is sent again under the same keys, and,
//! when the server says no for good, its payment is booked as a sale of its
//! own: a path the server has always taken from a till.
//!
//! Read from the outbox itself, so it holds after a restart and for rows that
//! were stuck before this existed. Nothing here runs where the branch has a
//! hub: refusals there are the shop's own business (`hub_send.rs`).

use madar_time::ext::*;
use rusqlite::OptionalExtension;
use serde_json::{json, Value};

use crate::error::CoreError;
use crate::ledger::{self, T_ORDER};
use crate::store::{self, NewOutboxOp, OutboxItem};
use crate::{changes, checkout, i18n, kds, tickets, MadarCore};

/// How long a person's "Send again" waits for the server's answer.
const K_AGAIN_WAIT: std::time::Duration = std::time::Duration::from_secs(6);
/// A peer's refused bill this device only backs up is shown this long: its own
/// till may have thrown it away while this one was not listening.
const K_PEER_REFUSAL_MS: i64 = 24 * 3600 * 1000;
/// kv: what the server has said to a bill's own send so far.
const K_SAID: &str = "refused_bill:said:";
/// Every try was answered with a no, or there was none: the server cannot have it.
const CLEAN: &str = "clean";
/// The server looked for the bill by its key and refused it: it does not have it.
const NOT_THERE: &str = "not_there";
/// kv: a person said to take the payment of this refused bill anyway.
const K_ANYWAY: &str = "refused_bill:anyway:";

/// Why a refused bill is still here, and what may be done about it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct RefusedBillView {
    /// The server's reason, in the till's language.
    pub reason: String,
    /// The bill itself was refused; `false`: only a round of it was, and the
    /// server has the rest.
    pub whole: bool,
    /// The server certainly does not have it, so its payment may be taken as a
    /// sale of its own.
    pub sure: bool,
    /// The guest has paid already and the payment waits for this bill.
    pub paid: bool,
}

/// One refused send: a bill's fire, or a round.
pub(crate) struct Refused {
    pub(crate) row: OutboxItem,
    pub(crate) fire: bool,
    /// The bill, by the id the device that fired it gave it (a round: as it
    /// was queued).
    pub(crate) bill: String,
}

/// What charging a bill the server refused comes to.
pub(crate) enum Anyway {
    /// Nothing special: a bill as any other.
    No,
    /// The server does not have the bill: its payment is a sale of its own.
    AsASale(Box<Refused>),
    /// The server has the bill and refused these rounds: they go with the
    /// payment, each with the owner's record of it.
    WithoutRounds(Vec<(String, NewOutboxOp)>),
}

fn payload(row: &OutboxItem) -> Value {
    serde_json::from_str(&row.payload).unwrap_or_default()
}

fn text(v: &Value, at: &str) -> Option<String> {
    v.pointer(at).and_then(Value::as_str).map(String::from)
}

/// The op a row is, a peer's by what it carries.
fn op_of(row: &OutboxItem) -> String {
    match row.op_type.as_str() {
        "lan_mirror" => text(&payload(row), "/op").unwrap_or_default(),
        own => own.to_string(),
    }
}

/// The bill a fire opens, by its own key.
fn fired_bill(row: &OutboxItem) -> Option<String> {
    match op_of(row).as_str() {
        "open_ticket" => Some(row.id.clone()),
        "fire_open_ticket" => text(&payload(row), "/request/idempotency_key"),
        _ => None,
    }
}

/// The bill an edit is on (a round, a void, its customer).
fn edited_bill(row: &OutboxItem) -> Option<String> {
    matches!(
        op_of(row).as_str(),
        "ticket_add_round"
            | "add_ticket_round"
            | "void_ticket"
            | "void_open_ticket"
            | "void_ticket_line"
            | "set_ticket_customer"
    )
    .then(|| text(&payload(row), "/ticket_id"))
    .flatten()
}

fn is_round(row: &OutboxItem) -> bool {
    matches!(op_of(row).as_str(), "ticket_add_round" | "add_ticket_round")
}

/// Did the server look the bill up by its key before it said this? It does so
/// for every fire it can read and whose sender it accepts; what it says before
/// that (a sender, a body it cannot read) tells nothing about the bill.
fn looked_up(status: u16, body: &str) -> bool {
    (400..500).contains(&status)
        && !matches!(status, 401 | 403 | 407 | 408 | 425 | 429)
        && !body.contains("Json deserialize error")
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

/// The rows here of the bill whose first round has this key.
fn rows_of_round(
    conn: &rusqlite::Connection,
    is: impl Fn(&str) -> bool,
    dead_peers_only: bool,
) -> Result<Vec<String>, CoreError> {
    let mut stmt = conn.prepare(&format!(
        "SELECT {} FROM outbox WHERE status IN ('pending','dead') \
           AND op_type IN ('open_ticket','ticket_add_round','lan_mirror')",
        store::OUTBOX_COLS
    ))?;
    let rows = stmt
        .query_map([], store::map_outbox_item)?
        .collect::<Result<Vec<OutboxItem>, _>>()?;
    let Some((fire, bill)) = rows
        .iter()
        .filter(|r| !dead_peers_only || (r.op_type == "lan_mirror" && r.status == "dead"))
        .find_map(|r| {
            let bill = fired_bill(r)?;
            is(&text(&payload(r), "/request/round_idempotency_key")?).then_some((r, bill))
        })
    else {
        return Ok(Vec::new());
    };
    Ok(std::iter::once(fire.id.clone())
        .chain(
            rows.iter()
                .filter(|r| is_round(r) && edited_bill(r).as_ref() == Some(&bill))
                .map(|r| r.id.clone()),
        )
        .collect())
}

/// A peer took the payment of a refused bill as a sale, under its first round's
/// key: this device's copies of the bill go, so none of them opens it at the
/// server after its guests have paid.
pub(crate) fn sold_apart(
    tx: &rusqlite::Connection,
    sale: &str,
    touched: &mut Vec<&'static str>,
) -> Result<(), CoreError> {
    let rows = rows_of_round(tx, |key| key == sale, false)?;
    if !rows.is_empty() {
        drop_rows(tx, &rows)?;
        touched.extend(changes::tables_for_op("open_ticket"));
    }
    Ok(())
}

/// The other order: a copy of the bill heard after the sale.
pub(crate) fn is_sold_apart(tx: &rusqlite::Connection, fire: &Value) -> Result<bool, CoreError> {
    let Some(key) = text(fire, "/round_idempotency_key") else {
        return Ok(false);
    };
    Ok(tx
        .query_row("SELECT 1 FROM ledger_orders WHERE okey=?1", [key], |_| {
            Ok(())
        })
        .optional()?
        .is_some())
}

/// The device that fired a refused bill threw it away: so does this one, if the
/// server refused its copy too.
pub(crate) fn thrown_away(store: &store::Store, kitchen_ticket: &str) {
    let _ = store.with_tx_touch(|tx, touched| {
        let is = |key: &str| kds::derive_kitchen_ticket_id(key).as_deref() == Some(kitchen_ticket);
        let rows = rows_of_round(tx, is, true)?;
        if !rows.is_empty() {
            drop_rows(tx, &rows)?;
            touched.extend(changes::tables_for_op("open_ticket"));
        }
        Ok(())
    });
}

/// What the server said, kept across restarts.
impl MadarCore {
    pub(crate) fn bill_not_sent_yet(&self, bill: &str) -> Result<(), CoreError> {
        self.store.kv_put(&format!("{K_SAID}{bill}"), CLEAN)
    }

    /// A bill is about to be sent: from here until the server answers, nobody
    /// can say it does not have it (the app may die in between). Answers what
    /// was known.
    pub(crate) fn bill_goes_out(&self, item: &OutboxItem) -> bool {
        let Some(bill) = fired_bill(item) else {
            return false;
        };
        let key = format!("{K_SAID}{bill}");
        let known = self.store.kv_get(&key).ok().flatten().is_some();
        if known {
            let _ = self.store.kv_delete(&key);
        }
        known
    }

    /// The server's answer to it: a no leaves the bill where it was before.
    pub(crate) fn bill_answered(
        &self,
        item: &OutboxItem,
        known: bool,
        refusal: Option<&(u16, String)>,
    ) {
        let (Some(bill), Some((status, body))) = (fired_bill(item), refusal) else {
            return;
        };
        let answered = (400..500).contains(status) && *status != 408;
        let said = match (looked_up(*status, body), known && answered) {
            (true, _) => NOT_THERE,
            (_, true) => CLEAN,
            _ => return,
        };
        let _ = self.store.kv_put(&format!("{K_SAID}{bill}"), said);
    }

    /// The server certainly does not have this bill.
    fn not_at_the_server(&self, bill: &str) -> bool {
        self.store
            .kv_get(&format!("{K_SAID}{bill}"))
            .ok()
            .flatten()
            .is_some()
    }

    /// Every bill and round here the server refused, oldest first.
    pub(crate) fn refused_rows(&self) -> Result<Vec<Refused>, CoreError> {
        if self.hub_on() {
            return Ok(Vec::new());
        }
        let peers_since = self.corrected_now_ms() - K_PEER_REFUSAL_MS;
        Ok(self
            .store
            .list_active_of_types(&["open_ticket", "ticket_add_round", "lan_mirror"])?
            .into_iter()
            .filter(|r| r.status == "dead")
            .filter(|r| {
                r.op_type != "lan_mirror"
                    || madar_time::wire::parse_rfc3339(&r.event_at)
                        .is_some_and(|t| t.unix_millis() >= peers_since)
            })
            .filter_map(|row| {
                let (fire, bill) = match fired_bill(&row) {
                    // Another copy of it landed: the bill is there.
                    Some(bill) if self.server_ticket_id(&bill) != bill => return None,
                    Some(bill) => (true, bill),
                    None if is_round(&row) => (false, edited_bill(&row)?),
                    None => return None,
                };
                Some(Refused { row, fire, bill })
            })
            .collect())
    }

    /// The refused sends of one bill, by either of its ids.
    fn refused_of(&self, ticket_id: &str) -> Result<Vec<Refused>, CoreError> {
        let landed = self.server_ticket_id(ticket_id);
        Ok(self
            .refused_rows()?
            .into_iter()
            .filter(|r| r.bill == ticket_id || self.server_ticket_id(&r.bill) == landed)
            .collect())
    }

    /// The payment that waits for a bill, or was never answered.
    fn payment_of(&self, bill: &str) -> Result<Option<OutboxItem>, CoreError> {
        Ok(self
            .store
            .list_active_of_types(&["settle_open_ticket"])?
            .into_iter()
            .find(|i| i.id == format!("{bill}:settle")))
    }

    fn reason_of(&self, row: &OutboxItem) -> Result<String, CoreError> {
        let locale = self.current_locale();
        if self.store.dead_unanswered()?.iter().any(|i| i.id == row.id) {
            return Ok(i18n::tr(&locale, "bill.no_answer"));
        }
        Ok(row
            .last_error
            .clone()
            .filter(|e| !e.trim().is_empty())
            .unwrap_or_else(|| i18n::tr(&locale, "sync.refused")))
    }

    /// Say on each bill of a read what the server refused of it.
    pub(crate) fn mark_refused(&self, refused: &[Refused], out: &mut [tickets::TicketView]) {
        for r in refused {
            let landed = self.server_ticket_id(&r.bill);
            let Some(t) = out.iter_mut().find(|t| t.id == r.bill || t.id == landed) else {
                continue;
            };
            // The bill's own refusal says it all; the first round's otherwise.
            if t.refused.as_ref().is_some_and(|s| s.whole || !r.fire) {
                continue;
            }
            t.refused = Some(RefusedBillView {
                reason: self.reason_of(&r.row).unwrap_or_default(),
                whole: r.fire,
                sure: !r.fire || self.not_at_the_server(&r.bill),
                paid: r.fire && self.payment_of(&r.bill).ok().flatten().is_some(),
            });
        }
    }

    /// Charging a bill: one the server refused is sent again first, so the
    /// money is only ever taken for a bill the server has, one still on its
    /// way, or a sale of its own the cashier asked for.
    pub(crate) async fn charge_past_refusal(&self, ticket_id: &str) -> Result<Anyway, CoreError> {
        if self.refused_of(ticket_id)?.is_empty() {
            return Ok(Anyway::No);
        }
        self.send_refused(ticket_id).await?;
        let mut left = self.refused_of(ticket_id)?;
        let Some(first) = left.iter().find(|r| r.fire).or(left.first()) else {
            return Ok(Anyway::No);
        };
        let reason = self.reason_of(&first.row)?;
        let anyway = self
            .store
            .kv_get(&format!("{K_ANYWAY}{}", first.bill))?
            .is_some();
        let sure = !first.fire || self.not_at_the_server(&first.bill);
        // The server may have it after all: the payment waits for the bill, as
        // it does for one still on its way, and is never a second sale. A
        // peer's copy holds no payment back, so that one is not taken yet.
        if first.fire && !sure && first.row.op_type != "lan_mirror" {
            return Ok(Anyway::No);
        }
        if !anyway || !sure {
            return Err(CoreError::Validation {
                field: "bill_refused".into(),
                detail: i18n::tr(&self.current_locale(), "bill.refused_because")
                    .replace("{reason}", &reason),
            });
        }
        if let Some(i) = left.iter().position(|r| r.fire) {
            return Ok(Anyway::AsASale(Box::new(left.swap_remove(i))));
        }
        left.iter()
            .map(|r| Ok((r.row.id.clone(), self.told_the_owner(&r.row, None, None)?)))
            .collect::<Result<Vec<_>, CoreError>>()
            .map(Anyway::WithoutRounds)
    }

    /// Put a bill's refused sends back in the queue, as they are, and wait a
    /// moment for the pump to send them.
    async fn send_refused(&self, ticket_id: &str) -> Result<(), CoreError> {
        let ids: Vec<String> = self
            .refused_of(ticket_id)?
            .into_iter()
            .map(|r| r.row.id)
            .collect();
        self.unpark_if_token_accepted().await;
        self.store.requeue_dead_ids(&ids)?;
        let _ = tokio::time::timeout(K_AGAIN_WAIT, self.drain_outbox()).await;
        self.send_in_background(Vec::new());
        self.store
            .emit_changes(changes::tables_for_op("open_ticket"));
        Ok(())
    }

    /// The owner's record of a refused send that is not sent any more: what it
    /// was, why, who let it go, and the sale its money became.
    fn told_the_owner(
        &self,
        row: &OutboxItem,
        sale: Option<&str>,
        amount: Option<i64>,
    ) -> Result<NewOutboxOp, CoreError> {
        let mut told = self.discard_record(row, None)?;
        let mut cmd: Value = serde_json::from_str(&told.payload)?;
        let reason = self.reason_of(row)?;
        cmd["request"]["op_type"] = json!(op_of(row));
        cmd["request"]["last_error"] =
            json!(i18n::tr(&self.current_locale(), "bill.charged_anyway")
                .replace("{reason}", &reason));
        if let Some(sale) = sale {
            cmd["request"]["subject_id"] = json!(sale);
        }
        if amount.is_some() {
            cmd["request"]["amount_minor"] = json!(amount);
        }
        told.payload = cmd.to_string();
        Ok(told)
    }

    /// Book the payment of a refused bill as a sale of its own. The sale and its
    /// row come in and the bill, its rounds and a payment waiting for it go out
    /// in one transaction. Its key is the first round's, which is what names
    /// the bill's kitchen ticket: the sale's is the same one. Answers the
    /// sale's key.
    pub(crate) fn take_as_a_sale(
        &self,
        bill: &Refused,
        paid: &tickets::SettleTicketCommand,
        mut row: Value,
    ) -> Result<String, CoreError> {
        let env = payload(&bill.row);
        let fire: madar_api::models::CreateOpenTicketRequest =
            serde_json::from_value(env["request"].clone())?;
        // A fire always carries its round's key; without one there is no key
        // that makes the two one kitchen ticket.
        let key = fire
            .round_idempotency_key
            .flatten()
            .ok_or_else(|| CoreError::Validation {
                field: "bill_refused".into(),
                detail: i18n::tr(&self.current_locale(), "sync.refused"),
            })?;
        let okey = key.to_string();
        let rounds: Vec<OutboxItem> = self
            .store
            .list_active()?
            .into_iter()
            .filter(|i| edited_bill(i).as_ref() == Some(&bill.bill))
            .collect();

        let mut items = fire.items.clone();
        let mut for_kitchen = fire.kitchen_notes.clone().unwrap_or_default();
        for_kitchen.resize(items.len(), String::new());
        let mut notes: Vec<String> = fire.notes.clone().flatten().into_iter().collect();
        for (_, _, round, _) in crate::feed_reads::pending_rounds(&rounds) {
            items.extend(round.items);
            for_kitchen.extend(round.kitchen_notes.unwrap_or_default());
            for_kitchen.resize(items.len(), String::new());
            notes.extend(round.notes.flatten());
        }
        if let Some(card) = &paid.card_reference {
            notes.push(card.clone());
        }

        let s = &paid.request;
        let at = s
            .settled_at
            .clone()
            .flatten()
            .unwrap_or_else(|| crate::time_compat::serde_text(self.corrected_now()));
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let till_id = s.till_id.to_string();
        let mut sale = madar_api::models::CreateOrderRequest::new(
            fire.branch_id,
            items,
            s.payment_method.clone(),
            s.till_id,
        );
        sale.idempotency_key = Some(Some(key));
        sale.service_mode = Some(Some("dine_in".into()));
        sale.kitchen_notes = for_kitchen
            .iter()
            .any(|n| !n.trim().is_empty())
            .then_some(for_kitchen);
        sale.notes = (!notes.is_empty()).then(|| Some(notes.join(" · ")));
        sale.created_at = Some(Some(at.clone()));
        sale.amount_tendered = s.amount_tendered;
        sale.change_given = s.change_given;
        sale.tip_amount = s.tip_amount;
        sale.tip_payment_method = s.tip_payment_method.clone();
        sale.payment_splits = s.payment_splits.clone();
        sale.sold_by = s.sold_by;
        sale.serve_at_handover = s.serve_at_handover;
        // What the drawer took, and no tax line: a counter sale has no service
        // charge, so the server books the till's total and flags the gap where
        // the bill had one, and refuses nothing (`till_policy::booked_at`).
        sale.total_amount = s
            .total_amount
            .flatten()
            .or_else(|| row["total_amount"].as_i64())
            .map(Some);
        sale.discount_id = s.discount_id.or(fire.discount_id);
        sale.discount_type = s.discount_type.clone().or(fire.discount_type.clone());
        sale.discount_value = s.discount_value.or(fire.discount_value);
        if sale.discount_type.clone().flatten().as_deref() == Some("none") {
            (sale.discount_id, sale.discount_type, sale.discount_value) = (None, None, None);
        } else {
            sale.discount_amount = s
                .discount_amount
                .or_else(|| row["discount_amount"].as_i64().filter(|d| *d > 0).map(Some));
            sale.discount_applied_by = s.discount_applied_by;
            sale.discount_approval_id = s.discount_approval_id;
            sale.discount_kind = s.discount_kind.clone();
            sale.discount_percent_bps = s.discount_percent_bps;
        }
        // Whoever the bill is for by now, this till's own choice included.
        let view = self.cached_ticket(&bill.bill).map(|(_, v)| v);
        sale.customer_id = s.customer_id.or_else(|| {
            let c = view.as_ref()?.customer_id.as_deref()?;
            uuid::Uuid::parse_str(c).ok().map(Some)
        });
        sale.loyalty_customer_id = s.loyalty_customer_id;
        sale.customer_name = view
            .and_then(|v| v.customer_name)
            .or(fire.customer_name.clone().flatten())
            .map(Some);

        let mint = checkout::mint_order_ref(&self.store, &till_id, &self.corrected_now().rfc3339());
        let code = checkout::device_code_or_default(&self.store);
        let device = mint.map(|(number, order_ref)| {
            sale.order_ref = Some(Some(order_ref));
            sale.order_number = i32::try_from(number).ok().map(Some);
            checkout::OrderDeviceStamp {
                device_id: self.lan_device_id(),
                device_code: code.clone(),
                order_number: number,
                verification: "unverified".into(),
            }
        });

        // The row the drawer and History read: the settle's, as a sale.
        row["id"] = json!(okey);
        row["idempotency_key"] = json!(okey);
        row["order_ref"] = json!(sale.order_ref);
        row["customer_id"] = json!(sale.customer_id);
        row[ledger::local::LOCAL_ITEMS] = serde_json::to_value(&sale.items)?;
        if let Some(d) = &device {
            row["order_number"] = json!(d.order_number);
            row["device_code"] = json!(d.device_code);
            row["display_number"] = json!(checkout::display_number(&d.device_code, d.order_number));
        }
        if let Some(o) = row.as_object_mut() {
            o.remove("open_ticket_id");
            // Named by the bill's lines, which the sale does not have.
            o.remove("serve_basis");
        }
        let total = sale.total_amount.flatten();
        let cmd = checkout::CheckoutCommand {
            request: sale,
            device,
            started_by: None,
            approval: paid.approval.clone(),
        };
        let op = NewOutboxOp {
            id: okey.clone(),
            op_type: "create_order".into(),
            idempotency_key: okey.clone(),
            payload: serde_json::to_string(&cmd)?,
            event_at: at,
            depends_on_seq: self.store.live_seq_of(&till_id)?,
            user_id,
            clock_offset_ms,
            till_id: Some(till_id),
            entity_type: Some(T_ORDER.into()),
            entity_id: Some(okey.clone()),
            ..Default::default()
        };
        let told = self.told_the_owner(&bill.row, Some(&okey), total)?;
        self.store.with_tx_touch(|tx, touched| {
            let still: Option<String> = tx
                .query_row(
                    "DELETE FROM outbox WHERE id=?1 AND status='dead' RETURNING id",
                    [&bill.row.id],
                    |r| r.get(0),
                )
                .optional()?;
            // Sent again from somewhere else meanwhile: read it again.
            if still.is_none() {
                return Err(CoreError::Validation {
                    field: "bill_changed".into(),
                    detail: i18n::tr(&self.current_locale(), "checkout.bill_changed"),
                });
            }
            drop_rows(tx, rounds.iter().map(|i| &i.id))?;
            drop_rows(tx, [&format!("{}:settle", bill.bill)])?;
            ledger::local::discard(tx, T_ORDER, &bill.bill)?;
            ledger::local::commit_order(tx, &op, &row)?;
            store::enqueue_on(tx, &told)?;
            touched.extend(changes::tables_for_op("create_order"));
            touched.extend(changes::tables_for_op("open_ticket"));
            Ok(())
        })?;
        for r in rounds.iter().filter(|r| is_round(r)) {
            // In the sale's own kitchen ticket now.
            self.retract_kitchen_projection(r);
        }
        self.forget_refusal(&bill.bill);
        Ok(okey)
    }

    fn forget_refusal(&self, bill: &str) {
        let _ = self.store.kv_delete(&format!("{K_SAID}{bill}"));
        let _ = self.store.kv_delete(&format!("{K_ANYWAY}{bill}"));
    }

    /// What is thrown away with a refused bill: its rounds and the edits that
    /// wait for it. A bill that was paid is not thrown away: its payment is
    /// recorded first.
    pub(crate) fn goes_with_the_bill(
        &self,
        dead: &OutboxItem,
    ) -> Result<Vec<OutboxItem>, CoreError> {
        let Some(bill) = fired_bill(dead).filter(|_| !self.hub_on()) else {
            return Ok(Vec::new());
        };
        if self.server_ticket_id(&bill) != bill {
            return Ok(Vec::new()); // another copy landed: only this row goes
        }
        if self.payment_of(&bill)?.is_some_and(|p| p.status != "dead") {
            return Err(CoreError::Validation {
                field: "bill_paid".into(),
                detail: i18n::tr(&self.current_locale(), "bill.paid_first"),
            });
        }
        Ok(self
            .store
            .list_active()?
            .into_iter()
            .filter(|i| edited_bill(i).as_ref() == Some(&bill))
            .collect())
    }

    /// A refused bill was thrown away here: the devices that back it up do the
    /// same.
    pub(crate) fn refused_bill_gone(&self, dead: &OutboxItem) {
        if self.hub_on() {
            return;
        }
        let Some(bill) = fired_bill(dead) else { return };
        self.forget_refusal(&bill);
        if let Some(kt) = text(&payload(dead), "/request/round_idempotency_key")
            .and_then(|k| kds::derive_kitchen_ticket_id(&k))
        {
            self.tell_kitchens(
                format!("refused_bill:{kt}"),
                "kitchen.retracted",
                json!({ "kitchen_ticket_id": kt, "voided": true }),
            );
        }
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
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
        let waits = refused
            || self.store.pending()?.iter().any(|i| {
                fired_bill(i).as_ref() == Some(&ticket_id)
                    || (is_round(i)
                        && edited_bill(i).is_some_and(|b| b == ticket_id || b == landed))
            });
        Ok(tickets::TicketFiredView {
            ticket_id: landed,
            ticket_ref: None,
            queued_offline: waits,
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
        for r in self.refused_of(&ticket_id)?.iter().filter(|r| r.fire) {
            let mut said = payload(&r.row);
            said["request"]["table_id"] = json!(table_id);
            self.store.set_payload(r.row.seq, &said.to_string())?;
        }
        self.send_bill_again(ticket_id).await
    }

    /// The guest pays though the server refused the bill: its next settle is
    /// booked as a sale of its own. Refused unless the server certainly does
    /// not have the bill.
    pub fn take_refused_bill_anyway(&self, ticket_id: String) -> Result<(), CoreError> {
        let refused = self.refused_of(&ticket_id)?;
        let Some(first) = refused.iter().find(|r| r.fire).or(refused.first()) else {
            return Ok(()); // it went meanwhile: charged as any bill
        };
        if first.fire && !self.not_at_the_server(&first.bill) {
            return Err(self.not_sure());
        }
        self.store.kv_put(&format!("{K_ANYWAY}{}", first.bill), "1")
    }

    /// Book the payment that waits for a bill the server refused, as a sale of
    /// its own. The bill is sent once more first: taken this time, its payment
    /// follows it as it would have. Answers the order once the server has it.
    pub async fn record_refused_payment(
        &self,
        ticket_id: String,
    ) -> Result<Option<String>, CoreError> {
        self.refuse_sale_while_signed_out()?;
        self.send_refused(&ticket_id).await?;
        let refused = self.refused_of(&ticket_id)?;
        let (Some(bill), Some(payment)) = (
            refused.iter().find(|r| r.fire),
            self.payment_of(&ticket_id)?,
        ) else {
            return self.settled_order_id(format!("{ticket_id}:settle"));
        };
        if !self.not_at_the_server(&bill.bill) {
            return Err(self.not_sure());
        }
        let cmd: tickets::SettleTicketCommand = serde_json::from_str(&payment.payload)?;
        let row = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, &bill.bill))?
            .unwrap_or_else(|| json!({}));
        let sale = self.take_as_a_sale(bill, &cmd, row)?;
        self.send_soon(vec![sale.clone()]).await;
        self.store.id_map_get("order", &sale)
    }
}

impl MadarCore {
    fn not_sure(&self) -> CoreError {
        CoreError::Validation {
            field: "bill_refused".into(),
            detail: i18n::tr(&self.current_locale(), "bill.not_sure"),
        }
    }
}
