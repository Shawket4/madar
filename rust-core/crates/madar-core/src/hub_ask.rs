//! Asking the shop's main device for something, so that nothing it says yes to
//! is ever lost (phase A3).
//!
//! The main device writes its yes in the shop's log and this device queues the
//! act afterwards. Between the two the answer can be lost, or the app killed.
//! So, for every act that is asked for:
//!
//! 1. everything that can fail here is checked first, and the whole act is
//!    built ([`Asked`]);
//! 2. it is written on this disk, under a key that is the same for the same
//!    thing asked again ([`madar_hub_run::intent`]);
//! 3. then the main device is asked;
//! 4. the act is queued, and the note is taken off the disk, in one write.
//!
//! What stops in between is finished at the next tick, or the next start
//! ([`MadarCore::hub_finish_due`]).
//!
//! **Where the branch has no hub**, 2 and 3 do not exist and 4 is the write it
//! always was.

use std::collections::BTreeMap;
use std::sync::{Mutex, MutexGuard, PoisonError};

use madar_hub::{AskAct, PersonId, Refusal};
use madar_hub_run::intent::{Going, Intent};
use madar_hub_run::said::Facts;
use madar_hub_run::{sqlite, Shared};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::approvals::ApprovalView;
use crate::error::{CoreError, CoreResult};
use crate::hub_run::{store_error, HubUnfinishedView, K_FACTS};
use crate::store::{enqueue_on, NewOutboxOp};
use crate::{changes, ledger, till, MadarCore};

/// An act, whole: what queues it needs nothing else.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub(crate) struct Asked {
    pub op: NewOutboxOp,
    /// What the till knows beside it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub facts: Option<Facts>,
    pub what: What,
}

/// What is written with the queued row.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "is", rename_all = "snake_case")]
pub(crate) enum What {
    OpenTill {
        till_id: String,
        teller_id: String,
        record: Value,
    },
    ForceCloseTill {
        till_id: String,
    },
    VoidSale {
        order_id: String,
        okey: String,
        at: String,
        reason: String,
        note: Option<String>,
        /// The money came from another drawer than the sale's: what that does
        /// to the two of them.
        #[serde(default)]
        moved: Vec<Value>,
    },
    Refund {
        row: Value,
    },
    /// Items voided on a paid sale, or a refund, by any ways of paying: every row
    /// of it, `(type, row)`.
    GiveBack {
        rows: Vec<(String, Value)>,
    },
    /// Money of a second payment of one bill, given back: no refund of the
    /// sale. `row`: what left the drawer, when it was cash.
    PaymentBack {
        order_id: String,
        row: Option<Value>,
    },
    VoidBill {
        ticket_id: String,
    },
    VoidLine {
        ticket_id: String,
        item_id: String,
    },
    /// A payment a manager marked by hand.
    MarkedPayment,
}

/// How the key of an asked opening begins; the person follows.
pub(crate) const OPEN_TILL_KEY: &str = "open-till:";

/// What an earlier press of the same thing came to.
pub(crate) enum Before {
    /// There was none, or it is over.
    Nothing,
    /// Asked, and never answered: the same ids again.
    Asked(AskAct),
    /// Allowed, and queued since. Whoever pressed never heard of it.
    Done,
}

/// A question that outlived the hub, by the intent's key: a refund or a void
/// was allowed, the answer was lost, and the hub was switched off.
pub(crate) const K_ASKING: &str = "hub:asking:";

#[derive(Clone, Debug, Serialize, Deserialize)]
struct StillAsked {
    intent: Intent,
    amount: i64,
    /// Whoever said that the money never went back. The shop's log hears it
    /// when it runs again.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    not_given_by: Option<String>,
}

/// What to do with an act now.
pub(crate) enum Gate {
    /// Queue it ([`MadarCore::hub_commit`]).
    Go(Option<Going>),
    /// It is queued already.
    Done,
}

/// What is remembered around the asks.
#[derive(Default)]
pub(crate) struct Asking {
    /// One at a time: setting out for something, and finishing what was left.
    one: Mutex<()>,
    /// Asked here with no answer the person could read, by its key, and when it
    /// was queued since.
    unheard: Mutex<BTreeMap<String, Option<i64>>>,
}

/// How long a press of the same thing is still the one that was not answered.
/// Later it is a new one: the person saw what became of the first.
const SAME_PRESS_MS: i64 = 60_000;

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The log never heard of the thing: it is older than the hub.
fn unknown(said: &Result<(), Refusal>) -> bool {
    matches!(
        said,
        Err(Refusal::NoSuchTill
            | Refusal::NoSuchBill
            | Refusal::NoSuchSale
            | Refusal::NoSuchPayment
            | Refusal::NoSuchLine)
    )
}

impl Asking {
    pub(crate) fn clear(&self) {
        lock(&self.unheard).clear();
    }
}

impl MadarCore {
    /// The running hub; `None` where the branch has none. A branch that has
    /// one, on a device that does not run it (its disk refused, or it has not
    /// heard enough from the server yet), is "not ready" and never "no hub":
    /// another till may be charging the very bill.
    pub(crate) fn hub_or_wait(&self) -> Result<Option<Shared>, CoreError> {
        match self.hub_running() {
            Some(hub) => Ok(Some(hub)),
            None if self.hub_on() => Err(self.hub_not_running()),
            None => Ok(None),
        }
    }

    /// "Not ready", and why it will not be by waiting.
    pub(crate) fn hub_not_running(&self) -> CoreError {
        self.hub_error("NOT_READY", "hub.not_running", "")
    }

    /// What an earlier press under `key` came to, before anything is built.
    pub(crate) fn hub_before(&self, key: &str) -> Before {
        let Some(hub) = self.hub_running() else {
            return Before::Nothing;
        };
        self.hub_finish_due();
        let mut unheard = lock(&self.hub.running.asking.unheard);
        if let Some(&Some(at)) = unheard.get(key) {
            unheard.remove(key);
            let now = self.corrected_now_ms();
            let just = now >= at && now - at < SAME_PRESS_MS;
            // A till that was opened and closed since is over: this is the next.
            let still = !key.starts_with(OPEN_TILL_KEY)
                || matches!(till::current(&self.store), Ok(Some(t)) if t.is_open);
            if just && still {
                return Before::Done;
            }
        }
        drop(unheard);
        match hub.with(|r| r.intended(key).map(|i| i.act.clone())) {
            Some(act) => Before::Asked(act),
            None => Before::Nothing,
        }
    }

    /// Ask for `asked` as `act`: on disk first, under `key`. `if_known`: the
    /// thing may be older than the hub, and goes to the server as it always did
    /// when the shop's log never heard of it.
    pub(crate) async fn hub_ask_first(
        &self,
        key: &str,
        act: AskAct,
        if_known: bool,
        asked: &Asked,
        approval: Option<&ApprovalView>,
    ) -> Result<Gate, CoreError> {
        let Some(hub) = self.hub_or_wait()? else {
            return Ok(Gate::Go(None));
        };
        if matches!(self.hub_before(key), Before::Done) {
            return Ok(Gate::Done);
        }
        let intent = Intent {
            key: key.to_string(),
            act: act.clone(),
            keep: serde_json::to_value(asked)?,
            at_ms: 0,
            unanswered: 0,
        };
        let going = {
            let _one = lock(&self.hub.running.asking.one);
            hub.set_out(intent).map_err(|why| self.hub_no(&why))?
        };
        let said = match self.hub_ask_as(&hub, act, approval).await {
            Ok(said) => said,
            // Never asked: a wrong PIN, or nobody signed in.
            Err(e) => {
                going.answered(&Err(Refusal::SignedOut));
                return Err(e);
            }
        };
        going.answered(&said);
        let mut unheard = lock(&self.hub.running.asking.unheard);
        match said {
            Ok(()) => {}
            said if if_known && unknown(&said) => {}
            Err(why) => {
                if hub.with(|r| r.intended(key).is_some()) {
                    unheard.insert(key.to_string(), None);
                }
                return Err(self.hub_no(&why));
            }
        }
        unheard.remove(key);
        Ok(Gate::Go(Some(going)))
    }

    /// Queue `asked`. The note of it goes in the same write.
    pub(crate) fn hub_commit(&self, asked: &Asked, going: Option<Going>) -> CoreResult<()> {
        // A yes that cannot be queued now is queued at the next tick, and
        // whoever pressed again meanwhile finds it done.
        if let Err(e) = self.hub_write(asked, going.as_ref().map(Going::key)) {
            if let Some(going) = &going {
                lock(&self.hub.running.asking.unheard).insert(going.key().to_string(), None);
            }
            return Err(self.act_in_words(e));
        }
        if let Some(going) = going {
            going.done();
        }
        Ok(())
    }

    fn hub_write(&self, asked: &Asked, intent: Option<&str>) -> CoreResult<()> {
        let op = &asked.op;
        self.store.with_tx_touch(|tx, touched| {
            match &asked.what {
                What::OpenTill {
                    till_id,
                    teller_id,
                    record,
                } => {
                    // The till's row, the person's device slot and the queued
                    // open commit together: the till cannot exist without its
                    // open, nor the reverse.
                    ledger::local::commit_open_till(tx, op, record)?;
                    if !teller_id.is_empty() {
                        tx.execute(
                            "INSERT INTO kv(k, v, updated_at) VALUES(?1, ?2, ?3)
                             ON CONFLICT(k) DO UPDATE SET v=excluded.v, updated_at=excluded.updated_at",
                            rusqlite::params![
                                till::device_till_key(teller_id),
                                till_id,
                                madar_time::wire::rfc3339(madar_time::OffsetDateTime::now_utc())
                            ],
                        )?;
                    }
                }
                What::VoidSale {
                    at,
                    reason,
                    note,
                    moved,
                    ..
                } => {
                    ledger::local::commit_void(tx, op, at, reason, note.as_deref())?;
                    ledger::local::write_moves(tx, moved)?;
                }
                What::Refund { row } => {
                    ledger::local::commit_refund(tx, op, row)?;
                }
                What::GiveBack { rows } => {
                    ledger::local::commit_act(tx, op, rows)?;
                }
                What::PaymentBack { row, .. } => match row {
                    Some(row) => {
                        ledger::local::commit_cash(tx, op, row)?;
                    }
                    None => {
                        enqueue_on(tx, op)?;
                    }
                },
                What::ForceCloseTill { .. }
                | What::VoidBill { .. }
                | What::VoidLine { .. }
                | What::MarkedPayment => {
                    enqueue_on(tx, op)?;
                }
            }
            if let Some(facts) = &asked.facts {
                crate::sync_pull::put_kv(
                    tx,
                    &format!("{K_FACTS}{}", op.id),
                    &serde_json::to_string(facts)?,
                )?;
            }
            if let Some(key) = intent {
                sqlite::drop_intent(tx, key).map_err(store_error)?;
                tx.execute("DELETE FROM kv WHERE k = ?1", [format!("{K_ASKING}{key}")])?;
            }
            touched.extend(changes::tables_for_op(&op.op_type));
            Ok(())
        })
    }

    /// Queue what the shop's log says yes to and this device never queued: the
    /// answer was lost, or the app was killed.
    pub(crate) fn hub_finish_due(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        let _one = lock(&self.hub.running.asking.one);
        if let Err(e) = self.hub_queue_let_in() {
            self.push_diag("warn", format!("hub: let in, not queued yet: {e}"));
        }
        for intent in hub.with(|r| r.due()) {
            let Ok(asked) = serde_json::from_value::<Asked>(intent.keep.clone()) else {
                self.push_diag("error", format!("hub: {} cannot be finished", intent.key));
                hub.with(|r| r.drop_intent(&intent.key));
                continue;
            };
            // The bill as it stood: once its void is queued it reads as gone.
            let bill = match &asked.what {
                What::VoidBill { ticket_id } | What::VoidLine { ticket_id, .. } => {
                    self.cached_ticket(ticket_id).map(|(_, bill)| bill)
                }
                _ => None,
            };
            // The disk is full: the next tick tries again.
            if self.hub_write(&asked, Some(&intent.key)).is_err() {
                continue;
            }
            hub.with(|r| r.intent_done(&intent.key));
            if let Some(done) = lock(&self.hub.running.asking.unheard).get_mut(&intent.key) {
                *done = Some(self.corrected_now_ms());
            }
            if let Err(e) = self.hub_finished(&asked, bill.as_ref()) {
                self.push_diag("warn", format!("hub: {} after it: {e}", intent.key));
            }
        }
        // Opened by nobody's leave but the shop's, and closed since from another
        // device: the server hears of the opening, and no till is open here.
        for intent in hub.with(|r| r.closed_since()) {
            let queued = serde_json::from_value::<Asked>(intent.keep.clone()).map(|asked| {
                self.store.with_tx_touch(|tx, touched| {
                    enqueue_on(tx, &asked.op)?;
                    sqlite::drop_intent(tx, &intent.key).map_err(store_error)?;
                    touched.extend(changes::tables_for_op(&asked.op.op_type));
                    Ok(())
                })
            });
            match queued {
                Ok(Ok(())) => hub.with(|r| r.intent_done(&intent.key)),
                Ok(Err(_)) => {}
                Err(_) => hub.with(|r| r.drop_intent(&intent.key)),
            }
        }
    }

    /// Money the main device allowed to go back and nobody here heard of: only
    /// the person knows whether they gave it.
    pub(crate) fn hub_questions(&self) -> Vec<HubUnfinishedView> {
        let still = self.hub_still_asked().into_iter();
        let still = still.filter(|s| s.not_given_by.is_none());
        let mut left: Vec<(i64, Intent)> = still.map(|s| (s.amount, s.intent)).collect();
        for now in self.hub_unfinished_now() {
            // One that could be written down beside one that could not: once.
            if left.iter().all(|(_, i)| i.key != now.1.key) {
                left.push(now);
            }
        }
        left.into_iter()
            .filter_map(|(amount, intent)| {
                let asked: Asked = serde_json::from_value(intent.keep).ok()?;
                let (order_id, words) = match &asked.what {
                    What::Refund { row } => {
                        (row["order_id"].as_str()?.to_string(), "hub.refund_given")
                    }
                    What::GiveBack { rows } => {
                        let row = &rows.first()?.1;
                        let words = if row["kind"] == "void" {
                            "hub.void_given"
                        } else {
                            "hub.refund_given"
                        };
                        (row["order_id"].as_str()?.to_string(), words)
                    }
                    What::PaymentBack { order_id, .. } => (order_id.clone(), "hub.refund_given"),
                    What::VoidSale { order_id, .. } => (order_id.clone(), "hub.void_given"),
                    _ => return None,
                };
                Some(HubUnfinishedView {
                    key: intent.key,
                    order_id,
                    amount_minor: amount,
                    words: self.hub_words(words, ""),
                })
            })
            .collect()
    }

    /// The running hub's own, with the money of each.
    fn hub_unfinished_now(&self) -> Vec<(i64, Intent)> {
        let Some(hub) = self.hub_running() else {
            return Vec::new();
        };
        hub.with(|r| {
            let state = r.node().state();
            let total = |i: &Intent| match &i.act {
                AskAct::Refund { amount, .. }
                | AskAct::RefundSale { amount, .. }
                | AskAct::VoidLines { amount, .. } => *amount,
                AskAct::VoidSale { sale, .. } => {
                    state.kitchen.sales.get(sale).map_or(0, |s| s.total)
                }
                _ => 0,
            };
            let all = r.unfinished();
            all.into_iter().map(|i| (total(&i), i)).collect()
        })
    }

    fn hub_still_asked(&self) -> Vec<StillAsked> {
        let rows = self.store.kv_list_prefix(K_ASKING).unwrap_or_default();
        // Of the branch this device was in before: a yes would book it here.
        if !rows.is_empty() && self.hub_left_its_branch() {
            for (key, _) in rows {
                let _ = self.store.kv_delete(&key);
            }
            return Vec::new();
        }
        let read = |(_, v): (String, String)| serde_json::from_str(&v).ok();
        rows.into_iter().filter_map(read).collect()
    }

    /// The hub is being switched off: its open questions go on being asked.
    /// `false`: one could not be written down.
    pub(crate) fn hub_keep_questions(&self) -> bool {
        self.hub_unfinished_now()
            .into_iter()
            .all(|(amount, intent)| {
                self.hub_write_question(&StillAsked {
                    intent,
                    amount,
                    not_given_by: None,
                })
                .is_ok()
            })
    }

    fn hub_write_question(&self, still: &StillAsked) -> CoreResult<()> {
        let key = format!("{K_ASKING}{}", still.intent.key);
        self.store.kv_put(&key, &serde_json::to_string(still)?)
    }

    /// The hub runs again: its log hears which money never went back while it
    /// was off.
    pub(crate) fn hub_tell_not_given(&self) {
        let Some(hub) = self.hub_running() else {
            return;
        };
        for still in self.hub_still_asked() {
            let Some(by) = still.not_given_by else {
                continue;
            };
            let key = still.intent.key.clone();
            let told = hub.with(|r| {
                r.intend(still.intent)?;
                r.intent_left(&key);
                r.not_done(&key, &PersonId::new(by))
            });
            if told.is_ok() {
                let _ = self.store.kv_delete(&format!("{K_ASKING}{key}"));
            }
        }
    }

    /// Another refund or void of a sale waits for the answer about the first.
    pub(crate) fn hub_question_first(&self, okey: &str) -> Result<(), CoreError> {
        let still = self.hub_still_asked().into_iter();
        let still = still.filter(|s| s.not_given_by.is_none());
        let mut all: Vec<Intent> = still.map(|s| s.intent).collect();
        if let Some(hub) = self.hub_running() {
            all.extend(hub.with(|r| r.unfinished()));
        }
        if all.is_empty() {
            return Ok(());
        }
        let sale = okey.to_lowercase();
        let bill = self.hub_bill_of_sale(okey);
        let waits = all.iter().any(|i| match &i.act {
            AskAct::Refund { bill: of, .. } => *of == bill,
            AskAct::RefundSale { sale: of, .. }
            | AskAct::VoidSale { sale: of, .. }
            | AskAct::VoidLines { sale: of, .. } => of.as_str() == sale,
            _ => false,
        });
        if waits {
            return Err(self.hub_error("FINISH_FIRST", "hub.finish_first", ""));
        }
        Ok(())
    }

    /// See [`MadarCore::hub_finish`]. Answered already: nothing.
    pub(crate) fn hub_answer_question(&self, key: &str, gave: bool) -> Result<(), CoreError> {
        let mut still = self.hub_still_asked().into_iter();
        if let Some(still) = still.find(|s| s.intent.key == key) {
            return self.hub_answer_still(still, gave);
        }
        let Some(hub) = self.hub_or_wait()? else {
            // Asked while the hub ran, and there was no room to write that down
            // when it was switched off: what was asked is still on the disk.
            // A shop that never had a hub has no such table.
            let kept = self.store.with_conn(|c| {
                if c.table_exists(None, "hub_intent")? {
                    sqlite::intents(c).map_err(store_error)
                } else {
                    Ok(Vec::new())
                }
            })?;
            return match kept.into_iter().find(|i| i.key == key) {
                Some(intent) => {
                    let still = StillAsked {
                        intent,
                        amount: 0,
                        not_given_by: None,
                    };
                    self.hub_answer_still(still, gave)
                }
                None => Ok(()),
            };
        };
        let _one = lock(&self.hub.running.asking.one);
        let all = hub.with(|r| r.unfinished());
        let Some(intent) = all.into_iter().find(|i| i.key == key) else {
            return Ok(());
        };
        if !gave {
            let by = PersonId::new(self.session_parts()?.user_id.to_lowercase());
            hub.with(|r| r.not_done(key, &by))
                .map_err(|why| self.hub_no(&why))?;
            self.store.emit_changes([changes::ORDERS, changes::REFUNDS]);
            return Ok(());
        }
        let asked: Asked = serde_json::from_value(intent.keep)?;
        self.hub_write(&asked, Some(key))?;
        hub.with(|r| r.intent_done(key));
        self.hub_finished(&asked, None)
    }

    /// The answer to a question that outlived the hub. What was given is queued
    /// as any refund or void is, hub or none.
    fn hub_answer_still(&self, still: StillAsked, gave: bool) -> Result<(), CoreError> {
        let _one = lock(&self.hub.running.asking.one);
        if still.not_given_by.is_some() {
            return Ok(());
        }
        if !gave {
            self.hub_write_question(&StillAsked {
                not_given_by: Some(self.session_parts()?.user_id.to_lowercase()),
                ..still
            })?;
            self.hub_tell_not_given();
            self.store.emit_changes([changes::ORDERS, changes::REFUNDS]);
            return Ok(());
        }
        let key = still.intent.key;
        let asked: Asked = serde_json::from_value(still.intent.keep)?;
        self.hub_write(&asked, Some(&key))?;
        if let Some(hub) = self.hub_running() {
            hub.with(|r| r.intent_done(&key));
        }
        self.hub_finished(&asked, None)
    }

    /// What the screens and the kitchen do after an act, when nobody was
    /// waiting for it any more.
    fn hub_finished(
        &self,
        asked: &Asked,
        bill: Option<&crate::tickets::TicketView>,
    ) -> CoreResult<()> {
        match &asked.what {
            What::OpenTill { .. } => self.lan_sync_open_tills(),
            What::ForceCloseTill { till_id } => self.force_closed_here(till_id)?,
            What::VoidSale { order_id, okey, .. } => self.sale_voided_here(order_id, okey),
            What::VoidBill { ticket_id } => self.bill_voided_here(ticket_id, bill)?,
            What::VoidLine { ticket_id, item_id } => {
                self.line_voided_here(ticket_id, item_id, bill);
            }
            What::Refund { .. }
            | What::GiveBack { .. }
            | What::PaymentBack { .. }
            | What::MarkedPayment => {}
        }
        self.wake_pump();
        Ok(())
    }
}
