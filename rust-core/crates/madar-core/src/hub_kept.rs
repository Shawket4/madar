//! Money the server keeps for the owner to look at, and may book by itself: it
//! stands here until somebody says it never happened, or the server has it.

use std::time::Duration;

use madar_hub::{OpId, Refusal};
use madar_hub_run::post::booked_already;
use serde_json::Value;

use crate::approvals::ApprovalView;
use crate::error::CoreError;
use crate::hub_run::K_BRANCH;
use crate::hub_send::{K_ANSWERED, K_OWNER_HAS, OWNER_DEALT};
use crate::ledger::{self, T_ORDER, T_TILL};
use crate::store::{self, OutboxItem};
use crate::{changes, discard_amount, i18n, MadarCore, SendOutcome};

/// How long a person waits for the server's word before the till goes on
/// without it.
const ASK_WAIT: Duration = Duration::from_secs(6);

/// An act the server keeps that a person threw away ([`Run::never_happened`]),
/// by its key, until the shop's log has heard it.
///
/// [`Run::never_happened`]: madar_hub_run::Run::never_happened
pub(crate) const K_NEVER: &str = "hub:never:";

#[derive(serde::Serialize, serde::Deserialize)]
struct Never {
    by: String,
    /// The server had booked it already: it did happen.
    booked: bool,
    /// A manager's word on a payment: he takes that back with it.
    #[serde(default)]
    word: bool,
}

/// A card payment of another till, written down by a manager's hand
/// ([`MadarCore::hub_resolve_payment`]).
pub(crate) fn is_by_hand(row: &OutboxItem) -> bool {
    row.op_type == "settle_open_ticket"
        && serde_json::from_str::<Value>(&row.payload)
            .is_ok_and(|said| !said["card_reference"].is_null())
}

impl MadarCore {
    /// [`Self::discard_outbox_item`], of a row a person points at. One the server
    /// keeps is asked for first: booked meanwhile, nothing is thrown away and the
    /// person hears what is in the books, so nobody records it twice. With no
    /// answer it goes as it does offline, and the owner is told of both.
    pub async fn discard_asked(
        &self,
        id: String,
        approval: Option<ApprovalView>,
    ) -> Result<bool, CoreError> {
        self.stop_if_booked(&id, approval.as_ref()).await?;
        self.discard_outbox_item(id, approval)
    }

    /// What a person is asked before row `id` is thrown away.
    pub fn discard_question(&self, id: String) -> String {
        let kept = self.owner_has(&id).unwrap_or(false);
        let key = if self.is_a_word(&id) {
            "sync.discard_word_body"
        } else if kept {
            "sync.discard_kept_body"
        } else {
            "sync.discard_body"
        };
        i18n::tr(&self.current_locale(), key)
    }

    /// Row `id` is a payment a manager said another till's card machine took.
    /// Throwing it away takes his word back, which is for whoever may give it.
    pub(crate) fn is_a_word(&self, id: &str) -> bool {
        let rows = self.store.list_active().unwrap_or_default();
        rows.iter().any(|r| r.id == id && is_by_hand(r))
    }

    pub(crate) async fn stop_if_booked(
        &self,
        id: &str,
        approval: Option<&ApprovalView>,
    ) -> Result<(), CoreError> {
        // Refused ones too: what the shop's log has of it goes by its own road.
        let rows = self.store.list_active()?;
        let Some(dead) = rows.into_iter().find(|r| r.id == id && r.status == "dead") else {
            return Ok(());
        };
        if !self.owner_has(id)? && !self.hub_log_has(&dead) {
            return Ok(());
        }
        let approved = self.may_discard(&dead.id, approval)?;
        let record = self.discard_record(&dead, approved)?;
        let mut said: Value = serde_json::from_str(&record.payload)?;
        said["request"]["ask"] = true.into();
        let asked = OutboxItem {
            id: record.id,
            op_type: record.op_type,
            idempotency_key: record.idempotency_key,
            payload: said.to_string(),
            event_at: record.event_at,
            user_id: record.user_id,
            clock_offset_ms: record.clock_offset_ms,
            entity_type: None,
            entity_id: None,
            ..dead.clone()
        };
        let mut body = None;
        let mut rest = (None, None);
        let sent = self.send_outbox_item_body(&asked, &mut body, &mut rest.0, &mut rest.1);
        let sent = tokio::time::timeout(ASK_WAIT, sent).await;
        if !matches!(sent, Ok(SendOutcome::Acked(_))) {
            return Ok(());
        }
        let body = body.unwrap_or_default();
        let booked = &body["already_booked"];
        if !body["already_reviewed"].is_null() {
            return self.owner_dealt_with(&dead);
        }
        if booked.is_null() {
            return Ok(());
        }
        self.is_booked(&dead, false)?;
        self.pull_soon().await;
        let amount = booked["amount_minor"]
            .as_i64()
            .or_else(|| discard_amount(&dead.op_type, &dead.payload));
        Err(CoreError::Validation {
            field: "already_booked".into(),
            // A void or a refund by another till reads as its own: it is booked.
            detail: match booked["by_another"] == true && dead.op_type == "settle_open_ticket" {
                true => self.booked_elsewhere_words(amount),
                false => self.already_booked_words(&dead.op_type, amount),
            },
        })
    }

    /// The owner dealt with this kept row, and may have entered it by hand: the
    /// person hears that once, before it is thrown away here and recorded again.
    fn owner_dealt_with(&self, dead: &OutboxItem) -> Result<(), CoreError> {
        let key = format!("{K_OWNER_HAS}{}", dead.id);
        let told = format!("{}{OWNER_DEALT}", dead.seq);
        if self.store.kv_get(&key)?.as_ref() == Some(&told) {
            return Ok(());
        }
        self.store.kv_put(&key, &told)?;
        Err(CoreError::Validation {
            field: "already_reviewed".into(),
            detail: i18n::tr(&self.current_locale(), "sync.owner_dealt"),
        })
    }

    /// What the shop's log must hear once row `gone` is thrown away, and its key:
    /// kept in the same write, until the log has it. Nothing where the branch
    /// never had a hub.
    pub(crate) fn hub_never(&self, gone: &OutboxItem) -> Option<(String, String)> {
        self.store.kv_get(K_BRANCH).ok()??;
        let act = self.hub_act_of(gone)?;
        let last = self.store.kv_get(&format!("{K_ANSWERED}{act}")).ok()?;
        let by = self.session_parts().ok()?.user_id.to_lowercase();
        let never = Never {
            by,
            booked: false,
            word: is_by_hand(gone),
        };
        let key = format!("{K_NEVER}{}", last.unwrap_or(act));
        Some((key, serde_json::to_string(&never).ok()?))
    }

    /// Tell the shop's log what was thrown away here: it counts for nothing, so
    /// the bill is charged, or its money given back, as it did happen, on every
    /// device. `false`: it could not be written down, and is said again.
    pub(crate) fn hub_tell_never(&self) -> bool {
        let Some(hub) = self.hub_running() else {
            return false;
        };
        let Ok(all) = self.store.kv_list_prefix(K_NEVER) else {
            return false;
        };
        all.into_iter().all(|(key, said)| {
            let act = key.trim_start_matches(K_NEVER);
            let never = serde_json::from_str::<Never>(&said);
            let told = never.map(|n| {
                hub.with(|r| {
                    // `false`: the log does not have the server's answer yet, and
                    // takes nothing back without one. It is said again later.
                    let written = match n.word {
                        true => r.take_back(act, &n.by.into())?,
                        false => r.never_happened(act, &n.by.into())?,
                    };
                    if n.booked {
                        r.happened_after_all(&[OpId::new(format!("note:act:{act}"))])?;
                    }
                    Ok::<_, Refusal>(written || n.booked)
                })
            });
            match told {
                Ok(Ok(false)) => true,
                Ok(Err(_)) => false,
                // One nobody can read says nothing.
                Ok(Ok(true)) | Err(_) => self.store.kv_delete(&key).is_ok(),
            }
        })
    }

    /// The server took a discard sent from here, and had booked what it threw
    /// away: that did happen.
    pub(crate) fn hub_booked_after_all(&self, row: &OutboxItem, answer: Option<&Value>) {
        let (Some(answer), "record_discard") = (answer, row.op_type.as_str()) else {
            return;
        };
        let Ok(mut said) = serde_json::from_str::<Value>(&row.payload) else {
            return;
        };
        said["op"] = "record_discard".into();
        let by = row.user_id.clone().unwrap_or_default().to_lowercase();
        let Ok(never) = serde_json::to_string(&Never {
            by,
            booked: true,
            word: false,
        }) else {
            return;
        };
        if let Some(act) = booked_already(&said, answer) {
            let act = act.as_str().trim_start_matches("note:act:");
            let _ = self.store.kv_put(&format!("{K_NEVER}{act}"), &never);
        }
        self.hub_tell_never();
    }

    /// The payment is on the books by another till's word: nothing to charge.
    fn booked_elsewhere_words(&self, amount: Option<i64>) -> String {
        let locale = self.current_locale();
        let session = self.current_session();
        let currency = session.map(|s| s.currency_code).unwrap_or_default();
        let amount = amount.map(|minor| self.format_money(minor, currency, false));
        i18n::tr(&locale, "sync.booked_elsewhere").replace("{amount}", &amount.unwrap_or_default())
    }

    fn already_booked_words(&self, op: &str, amount: Option<i64>) -> String {
        let locale = self.current_locale();
        let session = self.current_session();
        let currency = session.map(|s| s.currency_code).unwrap_or_default();
        let first = match amount {
            Some(minor) => i18n::tr(&locale, "sync.booked_at")
                .replace("{amount}", &self.format_money(minor, currency, false)),
            None => i18n::tr(&locale, "sync.booked"),
        };
        let then = match op {
            "settle_open_ticket" | "create_order" => "sync.booked_sale",
            "cash_movement" | "pay_out" => "sync.booked_cash",
            _ => "sync.booked_back",
        };
        format!("{first} {}", i18n::tr(&locale, then))
    }

    /// The server has this kept row's act: it leaves the queue as any row the
    /// server took. `pulled`: the server's own row is here already.
    fn is_booked(&self, row: &OutboxItem, pulled: bool) -> Result<(), CoreError> {
        self.store.with_tx_touch(|tx, touched| {
            store::mark_acked_on(tx, row.seq, None)?;
            if let (true, Some(ty), Some(key)) = (pulled, &row.entity_type, &row.entity_id) {
                if ledger::is_ledger_type(ty) {
                    ledger::local::discard(tx, ty, key)?;
                }
            }
            touched.extend(changes::tables_for_op(&row.op_type));
            Ok(())
        })?;
        self.store.kv_delete(&format!("{K_OWNER_HAS}{}", row.id))?;
        Ok(())
    }

    /// After a pull: the kept rows the server has booked are nobody's to look at
    /// any more.
    pub(crate) fn clear_booked(&self) -> Result<(), CoreError> {
        if self.store.kv_list_prefix(K_OWNER_HAS)?.is_empty() {
            return Ok(());
        }
        for row in self.store.dead_unanswered()? {
            if self.owner_has(&row.id)? && self.server_shows(&row)? {
                self.is_booked(&row, true)?;
            }
        }
        Ok(())
    }

    /// Whether what the server sent down holds this very act. Unsure is no.
    fn server_shows(&self, row: &OutboxItem) -> Result<bool, CoreError> {
        let (Some(ty), Some(key)) = (&row.entity_type, &row.entity_id) else {
            return Ok(false);
        };
        if !ledger::is_ledger_type(ty) || ty == T_TILL {
            return Ok(false);
        }
        let said: Value = serde_json::from_str(&row.payload)?;
        let request = &said["request"];
        self.store.with_conn(|c| {
            if ty != T_ORDER {
                return ledger::server_has(c, ty, key);
            }
            let Some(kept) = ledger::stored(c, ty, key)? else {
                return Ok(false);
            };
            let Some(theirs) = kept.srv_raw.filter(|_| kept.srv_seq > 0) else {
                return Ok(false);
            };
            Ok(match row.op_type.as_str() {
                "create_order" => true,
                // Another payment of the bill, or somebody else's void, is not it.
                "settle_open_ticket" => {
                    theirs["till_id"] == request["till_id"]
                        && theirs["total_amount"] == request["total_amount"]
                }
                "void_order" => {
                    let at = |v: &Value| {
                        let at = v["voided_at"].as_str();
                        at.and_then(madar_time::wire::parse_rfc3339)
                            .map(madar_time::OffsetDateTime::unix_timestamp)
                    };
                    theirs["status"] == "voided"
                        && at(&theirs).is_some()
                        && at(&theirs) == at(request)
                }
                _ => false,
            })
        })
    }
}
