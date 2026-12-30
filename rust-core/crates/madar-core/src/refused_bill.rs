//! A bill the server refused, or a round of one. Its send is over (`dead` in
//! the outbox) but the guests are still at the table, so the bill stays on the
//! floor with the server's reason, is sent again under the same keys, and no
//! money is taken for it before the cashier has read why.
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
use crate::{changes, i18n, tickets, MadarCore};

/// How long a person's "Send again" waits for the server's answer.
const K_AGAIN_WAIT: std::time::Duration = std::time::Duration::from_secs(6);
/// kv, per send: it is not at the server. Gone while it is being sent, and for
/// good once a send of it went unanswered, until the server looks for it.
const K_NOT_THERE: &str = "bill_not_there:";
const SENDS: [&str; 2] = ["open_ticket", "ticket_add_round"];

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

/// One refused send: a bill's fire, or a round.
pub(crate) struct Refused {
    pub(crate) row: OutboxItem,
    /// The bill, by the id it had when this was queued.
    pub(crate) bill: String,
}

impl Refused {
    /// The bill itself, not a round of it.
    pub(crate) fn whole(&self) -> bool {
        self.row.op_type == "open_ticket"
    }
}

/// The bill an edit is on (a round, a void, its customer).
fn edited_bill(row: &OutboxItem) -> Option<String> {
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
        let known = SENDS.contains(&item.op_type.as_str()) && self.not_there(&item.id);
        if known {
            let _ = self.store.kv_delete(&format!("{K_NOT_THERE}{}", item.id));
        }
        known
    }

    /// The server's no to it, if that is what came back.
    pub(crate) fn answered(&self, item: &OutboxItem, known: bool, refusal: Option<&(u16, String)>) {
        let Some((status, body)) = refusal.filter(|_| SENDS.contains(&item.op_type.as_str()))
        else {
            return;
        };
        // Any no leaves it where it was before this send.
        let still = known && (400..500).contains(status) && *status != 408;
        if still || looked_for(*status, body) {
            let _ = self.not_sent_yet(&item.id);
            self.no_doubt(&item.id);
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
                let bill = match row.op_type.as_str() {
                    // Another device's copy of it landed: the bill is there.
                    "open_ticket" if self.server_ticket_id(&row.id) != row.id => return None,
                    "open_ticket" => row.id.clone(),
                    _ => edited_bill(&row)?,
                };
                Some(Refused { row, bill })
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

    /// The payment this till took for a bill: waiting, on its way, given up on
    /// without an answer, or sent. One the server refused is none: the bill is
    /// charged again. A bill has one payment, its parts are legs of it.
    fn payment_of(&self, bill: &str) -> Result<Option<(String, Value)>, CoreError> {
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
        Ok(None)
    }

    fn is_paid(&self, bill: &str) -> Result<bool, CoreError> {
        Ok(self.payment_of(bill)?.is_some())
    }

    /// The words for a bill this till has the money of, as a key.
    fn paid_key(&self, bill: &str) -> Result<Option<&'static str>, CoreError> {
        Ok(self.payment_of(bill)?.map(|(status, _)| match &*status {
            "acked" => "bill.already_paid",
            _ => "bill.already_paid_waits",
        }))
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
        // What the guest handed over. The bill's own figures are not compared:
        // a paid bill is off the board, and has no price here any more.
        let same = [
            "payment_method",
            "amount_tendered",
            "tip_amount",
            "tip_payment_method",
            "payment_splits",
        ]
        .iter()
        .all(|k| asked[k] == first["request"][k]);
        if same {
            return Ok(());
        }
        let key = self.paid_key(bill)?.unwrap_or("bill.already_paid");
        Err(CoreError::Validation {
            field: "bill_paid".into(),
            detail: i18n::tr(&self.current_locale(), key),
        })
    }

    fn reason_of(&self, row: &OutboxItem) -> String {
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
            t.refused = Some(RefusedBillView {
                reason: self.reason_of(&r.row),
                whole: r.whole(),
                paid: r.whole() && self.is_paid(&r.bill)?,
            });
        }
        Ok(())
    }

    /// Charging a bill: one the server refused is sent again first. Refused once
    /// more, the cashier hears why before any money is taken.
    pub(crate) async fn resend_before_charge(&self, ticket_id: &str) -> Result<(), CoreError> {
        // Sent and never answered: is it on the list already? (`one_bill.rs`)
        self.sure_before_charge(ticket_id).await?;
        if self.refused_of(ticket_id)?.is_empty() {
            return Ok(());
        }
        self.send_refused(ticket_id).await?;
        let left = self.refused_of(ticket_id)?;
        let Some(first) = left.iter().find(|r| r.whole()).or(left.first()) else {
            return Ok(());
        };
        let because = if first.whole() {
            "bill.refused_because"
        } else {
            "bill.refused_round_because"
        };
        Err(CoreError::Validation {
            field: "bill_refused".into(),
            detail: i18n::tr(&self.current_locale(), because)
                .replace("{reason}", &self.reason_of(&first.row)),
        })
    }

    /// Put a bill's refused sends back in the queue, as they are, and wait a
    /// moment for the pump to send them.
    async fn send_refused(&self, ticket_id: &str) -> Result<(), CoreError> {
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
        if !refused.iter().any(|r| r.whole() && r.row.id == dead.id) {
            return Ok((Vec::new(), false));
        }
        let mut with_it = self.store.list_active()?;
        with_it.retain(|i| edited_bill(i).as_ref() == Some(&dead.id));
        Ok((with_it, self.is_paid(&dead.id)?))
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
            i.id == ticket_id || edited_bill(i).is_some_and(|b| b == ticket_id || b == landed)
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
