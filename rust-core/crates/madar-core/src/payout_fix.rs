//! Fix or cancel a pay-out from the till (owner, 2026-12-22): it is cash, so
//! it is never deleted. A wrong amount is reversed exactly and entered again
//! by the server in one step, a wrong type, item or note is changed, one that
//! never happened is cancelled with a reason; the history stays.
//!
//! **Who may** is the server's answer, never this device's guess: the
//! `can_fix_amount` / `can_fix_labels` it sends on each pay-out, in a till's
//! list of cash movements and in its report, for the person signed in. The answer is kept beside the ledger, so the list still
//! reads from this device alone. An older server says nothing about it, and
//! then no Fix is offered anywhere.
//!
//! **Online only.** The server has no replay for a fix, so nothing here goes
//! near the outbox: with no connection it is offered but off, and a pay-out
//! still waiting to be sent has nothing on the server to fix yet.
//!
//! These two calls and the report's new fields are read as JSON rather than
//! through the generated client, which is built from the released server.

use std::collections::HashMap;

use rusqlite::params;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::error::{CoreError, CoreResult};
use crate::giveback::MoneyLeg;
use crate::ledger::{self, b, i, s, Origin, T_CASH};
use crate::store::Store;
use crate::{attempts, i18n, till, MadarCore};

/// What the server last said about each till's pay-outs ([`Kept`]).
const K_KEPT: &str = "payout_fix:kept";
/// The `client_ref` of every act sent but not yet answered ([`attempts`]).
const K_ATTEMPTS: &str = "payout_fix:attempts";
/// How many tills' answers are kept.
const KEEP_TILLS: usize = 8;
/// The two server reads whose rows say who may fix them (`/tills/{id}/…`).
const LIST: &str = "cash-movements";
const REPORT: &str = "report";
/// The detail of the `Offline` a fix is refused with when it can't reach the
/// server as the person signed in; the hosts word it (`cash.fix.offline`).
pub(crate) const NEEDS_CONNECTION: &str = "fixing a pay-out needs a connection";

/// What a person can change on a pay-out.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PayoutFields {
    /// All that was paid out: positive.
    pub amount_minor: i64,
    pub payout_type: Option<String>,
    pub payout_item_id: Option<String>,
    pub payout_item_name: Option<String>,
    pub note: String,
    /// The ways it went, when it was not cash alone; empty when it was.
    pub legs: Vec<MoneyLeg>,
}

/// A listed pay-out as it stands: struck through or not, and whether this
/// person may fix it here and now.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct PayoutStateView {
    pub till_id: String,
    /// The server's id for it; empty while it waits to be sent.
    pub movement_id: String,
    pub fields: PayoutFields,
    /// Fixed (a newer one stands for it) or cancelled: listed, struck through.
    pub struck: bool,
    /// Why it is struck through, worded.
    pub status: Option<String>,
    /// It has a history to show.
    pub edited: bool,
    /// `ready` | `offline` (it could be fixed with a connection) | `unsent`
    /// (it can be fixed once it is sent) | `none` (no Fix at all).
    pub offer: String,
    pub can_fix_amount: bool,
    pub can_fix_labels: bool,
    /// Why the amount can't change while the rest can, worded.
    pub amount_lock: Option<String>,
}

/// How a fix or cancel ended. A refusal that means the list on screen is old
/// (someone fixed it first, the till closed) is not `done` and carries the
/// words; the list has already been asked for again. Anything the person can
/// put right or try again is an error instead.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayoutFixOutcome {
    pub done: bool,
    pub message: String,
}

/// One line of the history: who, when, and what changed.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayoutEditView {
    pub id: String,
    pub edited_by_name: String,
    pub edited_at: String,
    /// `Cancelled: <reason>`, when it was cancelled.
    pub cancelled: Option<String>,
    pub changes: Vec<PayoutChangeView>,
}

/// One thing a fix changed, worded and formatted.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayoutChangeView {
    pub label: String,
    pub from: String,
    pub to: String,
}

/// The server's word on one pay-out (the list's row, or the report's).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
struct Said {
    #[serde(default)]
    can_fix_amount: bool,
    #[serde(default)]
    can_fix_labels: bool,
    #[serde(default)]
    replaced: bool,
    #[serde(default)]
    cancelled: bool,
    #[serde(default)]
    cancel_reason: Option<String>,
    #[serde(default)]
    edited: bool,
    /// Reversed by a correction, whatever made it.
    #[serde(default)]
    corrected: bool,
    /// The row as the server had it, for a till whose rows this device does
    /// not hold.
    #[serde(default)]
    row: Value,
}

/// One till's answer, for the person who asked.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
struct KeptTill {
    till_id: String,
    user_id: String,
    rows: HashMap<String, Said>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
struct Kept {
    /// The server knows how to fix a pay-out. `None` until one said.
    supported: Option<bool>,
    /// Oldest answer first.
    tills: Vec<KeptTill>,
}

impl Kept {
    fn load(store: &Store) -> Kept {
        store
            .kv_get(K_KEPT)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
            .unwrap_or_default()
    }

    fn save(&self, store: &Store) -> CoreResult<()> {
        store.kv_put(K_KEPT, &serde_json::to_string(self)?)
    }

    fn till(&self, till_id: &str) -> Option<&KeptTill> {
        self.tills.iter().find(|t| t.till_id == till_id)
    }

    fn put(&mut self, t: KeptTill) {
        self.tills.retain(|x| x.till_id != t.till_id);
        self.tills.push(t);
        let over = self.tills.len().saturating_sub(KEEP_TILLS);
        self.tills.drain(..over);
    }
}

/// Only what the person changed, against what they saw. `None` when nothing
/// did, or when what they typed can't be sent (no amount, an emptied note).
fn changes(seen: &PayoutFields, want: &PayoutFields, cash: &str) -> Option<Value> {
    let (was, note) = (seen.note.trim(), want.note.trim());
    if !can_be_sent(seen, want, cash) {
        return None;
    }
    let mut out = serde_json::Map::new();
    if seen.legs.is_empty() && want.legs.is_empty() {
        if want.amount_minor != seen.amount_minor {
            out.insert("amount".into(), json!(want.amount_minor));
        }
    } else {
        // The amount and the ways it went are changed together.
        if ways(want, cash) != ways(seen, cash) {
            out.insert("legs".into(), legs_json(want, cash));
        }
    }
    if want.payout_type != seen.payout_type {
        out.insert("payout_type".into(), json!(want.payout_type));
    }
    // Changing the type away from a stock purchase clears the item by itself.
    if want.payout_type.as_deref() == Some("stock_purchase")
        && want.payout_item_id != seen.payout_item_id
    {
        out.insert("payout_item_id".into(), json!(want.payout_item_id));
    }
    if note != was {
        out.insert("note".into(), json!(note));
    }
    (!out.is_empty()).then_some(Value::Object(out))
}

/// An amount, ways that add up to it, and a note that was not emptied.
fn can_be_sent(seen: &PayoutFields, want: &PayoutFields, cash: &str) -> bool {
    let legs = ways(want, cash);
    want.amount_minor > 0
        && !(want.note.trim().is_empty() && !seen.note.trim().is_empty())
        && legs.iter().all(|l| l.1 > 0)
        && legs.iter().map(|l| l.1).sum::<i64>() == want.amount_minor
}

fn legs_json(f: &PayoutFields, cash: &str) -> Value {
    let legs = ways(f, cash);
    legs.iter()
        .map(|(m, a)| json!({ "method": m, "amount": a }))
        .collect()
}

/// All of it as it is on the screen, for when what the books say is not known:
/// an earlier Save may have been booked and its answer lost, so what the sheet
/// opened with is no longer what there is to change. `by_ways`: a fix that said
/// the ways may be among those.
fn whole(seen: &PayoutFields, want: &PayoutFields, cash: &str, by_ways: bool) -> Option<Value> {
    if !can_be_sent(seen, want, cash) {
        return None;
    }
    let mut out = json!({ "payout_type": want.payout_type });
    if by_ways || !seen.legs.is_empty() || !want.legs.is_empty() {
        out["legs"] = legs_json(want, cash);
    } else {
        out["amount"] = json!(want.amount_minor);
    }
    if want.payout_type.as_deref() == Some("stock_purchase") {
        out["payout_item_id"] = json!(want.payout_item_id);
    }
    if !want.note.trim().is_empty() {
        out["note"] = json!(want.note.trim());
    }
    Some(out)
}

/// What a Save asked for, to hold the answer against.
struct Asked {
    want: PayoutFields,
    /// Everything on the screen was sent ([`whole`]).
    whole: bool,
}

/// The pay-out an answer says stands now; `None` when it does not say.
fn stands(answer: &Value, cash: &str) -> Option<PayoutFields> {
    let now = answer.get("movement").unwrap_or(answer);
    let amount_minor = now.get("amount")?.as_i64()?.abs();
    let legs = now.get("legs").and_then(Value::as_array);
    let legs: Vec<MoneyLeg> = legs
        .into_iter()
        .flatten()
        .map(|l| MoneyLeg {
            // The drawer is one, whatever its name.
            method: if l["is_cash"] == true { cash } else { s(l, "method").unwrap_or("") }.into(),
            amount_minor: i(l, "amount"),
        })
        .collect();
    Some(PayoutFields {
        amount_minor,
        payout_type: s(now, "payout_type").map(str::to_string),
        payout_item_id: s(now, "payout_item_id").map(str::to_string),
        payout_item_name: None,
        note: s(now, "note").unwrap_or("").to_string(),
        legs,
    })
}

/// The ways a pay-out went, in one order.
fn ways(f: &PayoutFields, cash: &str) -> Vec<(String, i64)> {
    if f.legs.is_empty() {
        return vec![(cash.to_string(), f.amount_minor)];
    }
    let mut out: Vec<_> = f
        .legs
        .iter()
        .map(|l| (l.method.clone(), l.amount_minor))
        .collect();
    out.sort();
    out
}

/// A refusal that means what is on screen is old.
fn is_stale(code: &str) -> bool {
    matches!(
        code,
        "CASH_ALREADY_CORRECTED"
            | "PAYOUT_TILL_CLOSED"
            | "PAYOUT_NOT_YOURS"
            | "PAYOUT_FROM_SUPPLIER_PAYMENT"
    )
}

/// The ledger's copy of a till's drawer movements, by either of their ids.
struct Rows {
    /// `(key, server id, raw)`
    rows: Vec<(String, Option<String>, Value)>,
    corrected: std::collections::HashSet<String>,
    /// Sent and taken by the server, whose own row is not here yet: nothing
    /// "waits to be sent" of these.
    taken: std::collections::HashSet<String>,
    open: bool,
}

impl Rows {
    fn load(store: &Store, till_id: &str) -> CoreResult<Rows> {
        store.with_conn(|c| {
            // Its cash first, then what went by other ways.
            let rows = c
                .prepare(
                    "SELECT ckey, server_id, raw, acked FROM ledger_cash WHERE till_id=?1
                     UNION ALL
                     SELECT pkey, server_id, raw, acked FROM ledger_method_payouts WHERE till_id=?1",
                )?
                .query_map([till_id], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, Option<String>>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, i64>(3)? != 0,
                    ))
                })?
                .collect::<Result<Vec<_>, _>>()?;
            let taken = rows
                .iter()
                .filter(|(_, sid, _, acked)| *acked && sid.is_none())
                .map(|(k, ..)| k.clone())
                .collect();
            let rows = rows
                .into_iter()
                .map(|(k, sid, raw, _)| (k, sid, serde_json::from_str(&raw).unwrap_or(Value::Null)))
                .collect::<Vec<_>>();
            let corrected = rows
                .iter()
                .filter_map(|(_, _, v)| s(v, "corrects_id").map(str::to_string))
                .collect();
            let open = c
                .prepare("SELECT 1 FROM ledger_tills WHERE id=?1 AND status='open'")?
                .exists([till_id])?;
            Ok(Rows {
                rows,
                corrected,
                taken,
                open,
            })
        })
    }

    fn find(&self, id: &str) -> Option<&(String, Option<String>, Value)> {
        self.rows
            .iter()
            .find(|(k, sid, _)| k == id || sid.as_deref() == Some(id))
    }
}

fn kind_of(row: &Value) -> String {
    crate::till_views::movement_kind(s(row, "kind"), i(row, "amount"))
}

/// Everything the views of one till's pay-outs are judged by.
pub(crate) struct Lens {
    till_id: String,
    locale: String,
    rows: Rows,
    supported: bool,
    reachable: bool,
    /// The answer on this till, and whether it was given to who is signed in.
    said: HashMap<String, Said>,
    mine: bool,
    /// What the shop calls its cash.
    cash: String,
    user_id: Option<String>,
    /// May close another's till: whoever may, may fix another's pay-out.
    manager: bool,
}

/// Written at one moment of one pay-out: the parts of it that stand together.
fn is_part(a: &Value, b: &Value) -> bool {
    s(a, "act_id").is_some()
        && ["act_id", "kind", "created_at"]
            .iter()
            .all(|k| a.get(*k) == b.get(*k))
}

impl Lens {
    /// The row of `id`, and every part of the pay-out it is of.
    fn parts(&self, id: &str) -> Vec<&Value> {
        let said = self.said.get(id).map(|x| &x.row);
        let Some(row) = self.rows.find(id).map(|(_, _, v)| v).or(said) else {
            return Vec::new();
        };
        let mut out = vec![row];
        let held = self.rows.rows.iter().map(|(_, _, v)| v);
        let said = self.said.values().map(|x| &x.row);
        let others: Vec<&Value> = if self.rows.rows.is_empty() {
            said.collect()
        } else {
            held.collect()
        };
        out.extend(
            others
                .into_iter()
                .filter(|v| !std::ptr::eq(*v, row) && is_part(v, row)),
        );
        out
    }

    /// The ways the pay-out of `id` went; empty when it was cash alone.
    fn legs(&self, parts: &[&Value]) -> Vec<MoneyLeg> {
        if parts.iter().all(|v| s(v, "method").is_none()) {
            return Vec::new();
        }
        parts
            .iter()
            .map(|v| MoneyLeg {
                method: s(v, "method").unwrap_or(&self.cash).to_string(),
                amount_minor: i(v, "amount").abs(),
            })
            .collect()
    }

    /// The state of the movement `id` (its key or its server id); `None` for
    /// one that is not a pay-out, or that nothing is known of.
    pub(crate) fn state(&self, store: &Store, id: &str) -> Option<PayoutStateView> {
        let held = self.rows.find(id);
        let server_id = match held {
            Some((_, sid, _)) => sid.clone(),
            None => Some(id.to_string()),
        };
        let said = server_id.as_deref().and_then(|sid| self.said.get(sid));
        let row = held.map(|(_, _, v)| v).or(said.map(|x| &x.row))?;
        if kind_of(row) != "pay_out" {
            return None;
        }
        let tr = |k: &str| i18n::tr(&self.locale, k);
        let is = |f: fn(&Said) -> bool| said.is_some_and(f);
        let struck = is(|x| x.replaced || x.cancelled || x.corrected)
            || self.rows.corrected.contains(id)
            || server_id
                .as_deref()
                .is_some_and(|x| self.rows.corrected.contains(x));
        let status = struck.then(|| match said {
            Some(x) if x.cancelled => {
                cancelled_words(&self.locale, x.cancel_reason.as_deref().unwrap_or(""))
            }
            Some(x) if x.replaced => tr("cash.fix.was_replaced"),
            _ => tr("cash.fix.was_corrected"),
        });
        let parts = self.parts(id);
        let legs = self.legs(&parts);
        // The list of cash movements says nothing of a pay-out that was not cash
        // alone, so this till goes by the server's own rule.
        let own = self.rows.open && self.user_id.as_deref() == s(row, "moved_by");
        let by_rule = (!legs.is_empty()).then_some(own || self.manager);
        let answered = said.filter(|_| self.mine);
        let may_labels =
            !struck && by_rule.unwrap_or_else(|| answered.is_some_and(|x| x.can_fix_labels));
        let may_amount = !struck
            && self.rows.open
            && by_rule.unwrap_or_else(|| answered.is_some_and(|x| x.can_fix_amount));
        let offer = if struck || !(self.supported || by_rule.is_some()) {
            "none"
        } else if server_id.is_none() {
            let taken = held.is_some_and(|(k, ..)| self.rows.taken.contains(k));
            if taken {
                "none"
            } else {
                "unsent"
            }
        } else if may_labels || may_amount {
            if self.reachable {
                "ready"
            } else {
                "offline"
            }
        } else if by_rule.is_none() && answered.is_none() && !self.reachable && self.rows.open {
            // Not asked about yet, and it can't be now.
            "offline"
        } else {
            "none"
        };
        let (payout_type, payout_item_name) = store
            .with_conn(|c| Ok(crate::pay_out::current_label(c, row)))
            .unwrap_or_default();
        Some(PayoutStateView {
            till_id: self.till_id.clone(),
            movement_id: server_id.unwrap_or_default(),
            fields: PayoutFields {
                amount_minor: parts.iter().map(|v| i(v, "amount").abs()).sum(),
                legs,
                payout_item_id: s(row, "payout_item_id").map(str::to_string),
                payout_type,
                payout_item_name,
                note: s(row, "note").unwrap_or("").to_string(),
            },
            struck,
            status,
            edited: is(|x| x.edited),
            offer: offer.into(),
            can_fix_amount: may_amount,
            can_fix_labels: may_labels,
            amount_lock: (may_labels && !may_amount).then(|| {
                tr(if self.rows.open {
                    "cash.fix.amount_supplier"
                } else {
                    "cash.fix.amount_locked"
                })
            }),
        })
    }
}

/// Someone else cancelled it while it was being fixed here.
fn cancelled_meanwhile(locale: &str, reason: &str) -> String {
    let reason = reason.trim();
    if reason.is_empty() {
        i18n::tr(locale, "cash.fix.cancelled_meanwhile")
    } else {
        i18n::tr(locale, "cash.fix.cancelled_meanwhile_why").replace("{reason}", reason)
    }
}

fn cancelled_words(locale: &str, reason: &str) -> String {
    let reason = reason.trim();
    if reason.is_empty() {
        i18n::tr(locale, "cash.fix.was_cancelled_plain")
    } else {
        i18n::tr(locale, "cash.fix.was_cancelled").replace("{reason}", reason)
    }
}

impl MadarCore {
    /// The server can be reached AS the person signed in. A bearer borrowed
    /// from whoever was here before (`borrowed_token`) would put their name on
    /// the fix.
    pub(crate) fn fixes_reachable(&self) -> bool {
        self.online()
            && self.api.has_bearer()
            && !self
                .borrowed_token
                .load(std::sync::atomic::Ordering::Relaxed)
    }

    fn signed_in_id(&self) -> Option<String> {
        self.current_session().map(|s| s.user_id)
    }

    /// What this till's pay-outs are judged by, read once per list.
    pub(crate) fn payout_lens(&self, till_id: &str) -> CoreResult<Lens> {
        let kept = Kept::load(&self.store);
        let answer = kept.till(till_id);
        Ok(Lens {
            till_id: till_id.to_string(),
            locale: self.current_locale(),
            rows: Rows::load(&self.store, till_id)?,
            supported: kept.supported == Some(true),
            reachable: self.fixes_reachable(),
            mine: answer.is_some_and(|a| Some(&a.user_id) == self.signed_in_id().as_ref()),
            said: answer.map(|a| a.rows.clone()).unwrap_or_default(),
            cash: crate::giveback::cash_name(&self.store),
            user_id: self.signed_in_id(),
            manager: self.can("till.force_close".into()),
        })
    }

    /// Asks the server what the person signed in may fix on this till, and
    /// keeps the answer. The host calls it when a person opens a list of
    /// pay-outs (`opened`), and again after the list changed: then it asks only
    /// when a sent pay-out has no answer yet, and never of a server that does
    /// not know how. True when the list should be read again; a failure keeps
    /// what is on screen and is never an error (the list does not depend on it).
    pub async fn refresh_payout_fixes(&self, till_id: String, opened: bool) -> bool {
        self.ask_payout_fixes(&till_id, opened)
            .await
            .unwrap_or(false)
    }

    async fn ask_payout_fixes(&self, till_id: &str, opened: bool) -> CoreResult<bool> {
        let Some(user_id) = self.signed_in_id().filter(|_| self.fixes_reachable()) else {
            return Ok(false);
        };
        let before = Kept::load(&self.store);
        if !opened {
            let answer = before.till(till_id).filter(|t| t.user_id == user_id);
            let waiting = Rows::load(&self.store, till_id)?
                .rows
                .iter()
                // One that was not cash is not in the list this asks for.
                .filter(|(_, _, v)| kind_of(v) == "pay_out" && s(v, "method").is_none())
                .filter_map(|(_, sid, _)| sid.as_ref())
                .any(|sid| answer.is_none_or(|a| !a.rows.contains_key(sid)));
            if before.supported == Some(false) || !waiting {
                return Ok(false);
            }
        }
        // A till this device does not hold is shown from the server's report,
        // which says it on its own rows. Any other is asked by its list of
        // cash movements: an open till's report is kept from a cashier who may
        // not see its figures, and they fix their own pay-outs all the same.
        let held = crate::ledger::views::till_complete(&self.store, till_id);
        let mut answer = self
            .ask_rows(till_id, if held { LIST } else { REPORT })
            .await?;
        if !held && matches!(answer, Err((_, Some((403, _))))) {
            answer = self.ask_rows(till_id, LIST).await?;
        }
        // Whoever asked may have signed out while the server answered.
        if self.signed_in_id().as_deref() != Some(&user_id) {
            return Ok(false);
        }
        let mut kept = Kept::load(&self.store);
        let mut rows = HashMap::new();
        match answer {
            Ok(text) => {
                let answer: Value = serde_json::from_str(&text)?;
                // The list is the rows themselves; the report holds them.
                let rows_of = answer.as_array();
                let is_report = rows_of.is_none();
                let mut list: Vec<Value> = rows_of
                    .or_else(|| answer["cash_movements"].as_array())
                    .cloned()
                    .unwrap_or_default();
                let others = answer.get("method_payouts").and_then(Value::as_array);
                list.extend(others.into_iter().flatten().cloned());
                let corrected: std::collections::HashSet<&str> =
                    list.iter().filter_map(|m| s(m, "corrects_id")).collect();
                let mut said_so = None;
                for m in list.iter().filter(|m| kind_of(m) == "pay_out") {
                    let Some(id) = s(m, "id") else { continue };
                    *said_so.get_or_insert(false) |= b(m, "can_fix_labels").is_some();
                    let yes = |k: &str| b(m, k).unwrap_or(false);
                    let said = Said {
                        can_fix_amount: yes("can_fix_amount"),
                        can_fix_labels: yes("can_fix_labels"),
                        replaced: yes("replaced"),
                        cancelled: yes("cancelled"),
                        cancel_reason: s(m, "cancel_reason").map(str::to_string),
                        edited: yes("edited"),
                        corrected: corrected.contains(id),
                        row: m.clone(),
                    };
                    rows.insert(id.to_string(), said);
                }
                // Only a pay-out can tell an older server from a newer one.
                kept.supported = said_so.or(kept.supported);
                if is_report {
                    // The till is shown from the server's report here, so the
                    // newest one is what the list shows.
                    if let Ok(r) = serde_json::from_value(answer) {
                        crate::ledger::views::put_till_report(&self.store, till_id, &r)?;
                    }
                }
            }
            // The server would not say: answered, with nothing to offer, so it
            // is not asked again for every movement.
            Err((_, Some((403, _)))) => {
                for (_, sid, _) in Rows::load(&self.store, till_id)?.rows {
                    rows.extend(sid.map(|sid| (sid, Said::default())));
                }
            }
            Err((e, _)) => return Err(e),
        }
        kept.put(KeptTill {
            till_id: till_id.to_string(),
            user_id,
            rows,
        });
        if kept == before {
            return Ok(false);
        }
        kept.save(&self.store)?;
        self.store.emit_changes([crate::changes::CASH_MOVEMENTS]);
        Ok(true)
    }

    /// One read of a till's rows, as the server sent it or refused it. An error
    /// is no answer at all.
    async fn ask_rows(
        &self,
        till_id: &str,
        what: &str,
    ) -> CoreResult<Result<String, (CoreError, Option<(u16, String)>)>> {
        let path = format!("/tills/{till_id}/{what}");
        let ask = self.api.send_json_raw(reqwest::Method::GET, &path, None);
        tokio::time::timeout(crate::ledger_ops::FETCH_TIMEOUT, ask)
            .await
            .map_err(|_| CoreError::Transient {
                detail: "the server did not answer in time".into(),
            })
    }

    /// Whether Save has something to send.
    /// What the sheet opened with is something to send too, once an earlier
    /// Save went unanswered.
    pub fn payout_fix_ready(
        &self,
        movement_id: String,
        seen: PayoutFields,
        want: PayoutFields,
    ) -> bool {
        self.payout_fix_body(&movement_id, &seen, &want).is_some()
    }

    /// What Save sends, and whether it is everything on the screen.
    fn payout_fix_body(
        &self,
        movement_id: &str,
        seen: &PayoutFields,
        want: &PayoutFields,
    ) -> Option<(Value, bool)> {
        let cash = crate::giveback::cash_name(&self.store);
        let diff = changes(seen, want, &cash);
        let sent = attempts::unanswered(&self.store, K_ATTEMPTS, movement_id);
        // Nothing open, or the very same Save again.
        let again = |d: &Value| sent.is_empty() || sent == [d.to_string()];
        if sent.is_empty() || diff.as_ref().is_some_and(again) {
            return diff.map(|d| (d, false));
        }
        let by_ways = sent.iter().any(|a| {
            serde_json::from_str::<Value>(a).is_ok_and(|a| a.get("legs").is_some())
        });
        whole(seen, want, &cash, by_ways).map(|b| (b, true))
    }

    /// Whether the books hold what is on the screen, by an answer's own words.
    fn as_asked(&self, want: &PayoutFields, now: &PayoutFields) -> bool {
        let cash = crate::giveback::cash_name(&self.store);
        let methods = ledger::views::payment_method_rows(&self.store);
        // The drawer is one, whatever its name.
        let by_way = |f: &PayoutFields| {
            let mut sums = std::collections::BTreeMap::<String, i64>::new();
            for (m, a) in ways(f, &cash) {
                let drawer = m == cash || ledger::local::is_cash_of(&methods, &m);
                *sums.entry(if drawer { String::new() } else { m }).or_default() += a;
            }
            sums
        };
        by_way(want) == by_way(now)
            && want.payout_type == now.payout_type
            && (want.payout_type.as_deref() != Some("stock_purchase")
                || want.payout_item_id == now.payout_item_id)
            && want.note.trim() == now.note.trim()
    }

    /// The pay-out in words: its amount, the ways it went, its note.
    fn payout_words(&self, f: &PayoutFields) -> String {
        let currency = self.current_session().map(|x| x.currency_code);
        let currency = currency.unwrap_or_default();
        let money = |m: i64| self.format_money(m, currency.clone(), false);
        let mut out = money(f.amount_minor);
        if !f.legs.is_empty() {
            let legs = f.legs.iter().map(|l| {
                let name = self.payment_method_label(l.method.clone());
                format!("{name} {}", money(l.amount_minor))
            });
            out = format!("{out} ({})", legs.collect::<Vec<_>>().join(" · "));
        }
        if !f.note.trim().is_empty() {
            out = format!("{out} · {}", f.note.trim());
        }
        out
    }

    /// Fix a pay-out: only what changed from what the person `seen` is sent,
    /// or all of it while an earlier Save went unanswered.
    pub async fn fix_payout(
        &self,
        till_id: String,
        movement_id: String,
        seen: PayoutFields,
        want: PayoutFields,
    ) -> Result<PayoutFixOutcome, CoreError> {
        let Some((body, whole)) = self.payout_fix_body(&movement_id, &seen, &want) else {
            return Err(CoreError::Validation {
                field: String::new(),
                detail: i18n::tr(&self.current_locale(), "cash.fix.nothing"),
            });
        };
        if let Some(amount) = body.get("amount").and_then(Value::as_i64) {
            crate::cash_i32(amount, "amount")?;
        }
        if body.get("legs").is_some() {
            crate::cash_i32(want.amount_minor, "amount")?;
        }
        let asked = Asked { want, whole };
        self.send_payout_act(&till_id, &movement_id, body, Some(asked))
            .await
    }

    /// Cancel a pay-out that never happened, saying why.
    pub async fn cancel_payout(
        &self,
        till_id: String,
        movement_id: String,
        reason: String,
    ) -> Result<PayoutFixOutcome, CoreError> {
        let reason = reason.trim();
        if reason.is_empty() {
            return Err(CoreError::Validation {
                field: String::new(),
                detail: i18n::tr(&self.current_locale(), "cash.fix.reason_required"),
            });
        }
        let body = json!({ "cancel_reason": reason });
        self.send_payout_act(&till_id, &movement_id, body, None)
            .await
    }

    /// The act a pay-out goes by when it is more than cash, now (`legs`) or
    /// since it was made; `None` for one that was always cash.
    fn act_of(&self, till_id: &str, movement_id: &str, legs: bool) -> CoreResult<Option<String>> {
        let lens = self.payout_lens(till_id)?;
        let row = lens.parts(movement_id).first().map(|v| (*v).clone());
        let row = row.unwrap_or(Value::Null);
        Ok((legs || s(&row, "act_id").is_some())
            .then(|| crate::giveback::act_of_row(&row, movement_id).to_string()))
    }

    /// The pay-out of `movement_id` as the rows here have it standing.
    fn standing_here(&self, till_id: &str, movement_id: &str) -> Option<PayoutFields> {
        let lens = self.payout_lens(till_id).ok()?;
        let act = |id: &str| {
            let parts = lens.parts(id);
            Some(crate::giveback::act_of_row(parts.first()?, id).to_string())
        };
        let of = act(movement_id)?;
        let ids = lens.rows.rows.iter().map(|(k, sid, _)| sid.as_ref().unwrap_or(k));
        let of_it = ids.filter(|id| act(id.as_str()).as_ref() == Some(&of));
        let now = of_it.filter_map(|id| lens.state(&self.store, id));
        now.filter(|p| !p.struck).map(|p| p.fields).next()
    }

    /// Cancels it, or fixes it as `asked`.
    async fn send_payout_act(
        &self,
        till_id: &str,
        movement_id: &str,
        mut body: Value,
        asked: Option<Asked>,
    ) -> Result<PayoutFixOutcome, CoreError> {
        if !self.fixes_reachable() {
            return Err(CoreError::Offline {
                detail: NEEDS_CONNECTION.into(),
            });
        }
        let act = body.to_string();
        let open = !attempts::unanswered(&self.store, K_ATTEMPTS, movement_id).is_empty();
        let cref = if asked.is_some() {
            attempts::last_ref(&self.store, K_ATTEMPTS, movement_id, &act)?
        } else {
            attempts::act_ref(&self.store, K_ATTEMPTS, movement_id, &act)?.0
        };
        body["client_ref"] = json!(cref);
        let done_key = if asked.is_some() {
            "cash.fix.saved"
        } else {
            "cash.fix.cancelled"
        };
        let done = || PayoutFixOutcome {
            done: true,
            message: i18n::tr(&self.current_locale(), done_key),
        };
        let act = self.act_of(till_id, movement_id, body.get("legs").is_some())?;
        let path = match &act {
            Some(act) => format!("/tills/{till_id}/pay-outs/{act}/fix"),
            None => format!("/tills/{till_id}/cash-movements/{movement_id}/fix"),
        };
        let sent = self
            .api
            .send_json_raw(reqwest::Method::POST, &path, Some(&body))
            .await;
        let text = match sent {
            Ok(t) => t,
            Err((e, refusal)) => {
                let code = refusal
                    .as_ref()
                    .and_then(|(_, b)| crate::net::extract_error_code(b));
                let status = refusal.as_ref().map(|(st, _)| *st);
                // All of it was sent and nothing of it is news: an earlier try
                // was booked, or never was, and the books say what the screen
                // does. An older server has no code for it; the rows say it.
                if let (Some(a), Some(400)) = (asked.as_ref().filter(|a| a.whole), status) {
                    let mut same = code.as_deref() == Some("PAYOUT_NOTHING_TO_CHANGE");
                    if same || code.is_none() {
                        self.pull_soon().await;
                    }
                    if code.is_none() {
                        let now = self.standing_here(till_id, movement_id);
                        same = now.is_some_and(|now| self.as_asked(&a.want, &now));
                    }
                    if same {
                        attempts::settle(&self.store, K_ATTEMPTS, movement_id);
                        return Ok(done());
                    }
                }
                // Refused, and nothing before it is open: nothing was booked.
                if !open && matches!(status, Some(400 | 403 | 404 | 409 | 422)) {
                    attempts::settle(&self.store, K_ATTEMPTS, movement_id);
                }
                let words = code
                    .as_deref()
                    .and_then(|c| crate::api_raw::core_code_words(&self.current_locale(), c));
                return match (code, words) {
                    (Some(code), Some(message)) if is_stale(&code) => {
                        attempts::settle(&self.store, K_ATTEMPTS, movement_id);
                        self.refresh_payout_fixes(till_id.to_string(), true).await;
                        Ok(PayoutFixOutcome {
                            done: false,
                            message,
                        })
                    }
                    // Whether it arrived is not known: Save again sends the
                    // same act.
                    _ if matches!(e, CoreError::Offline { .. }) => Err(CoreError::Transient {
                        detail: "no answer to the fix".into(),
                    }),
                    // Any other refusal says why in the till's language, as the
                    // Sync list words it.
                    _ => match refusal {
                        Some((status @ (400 | 403 | 404 | 409 | 422), body)) => {
                            let locale = self.current_locale();
                            let op = "cash_movement";
                            Err(CoreError::Validation {
                                field: String::new(),
                                detail: crate::outbox_words::refusal(&locale, op, status, &body),
                            })
                        }
                        _ => Err(e),
                    },
                };
            }
        };
        let answer: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
        // Not the server's answer (a page of the network's, a body cut short):
        // whether it was booked is not known, as with no answer at all.
        if !answer["movement"].is_object() && !answer["id"].is_string() {
            return Err(CoreError::Transient {
                detail: "the answer to the fix could not be read".into(),
            });
        }
        attempts::settle(&self.store, K_ATTEMPTS, movement_id);
        // Asked about its cash, and part or all of it has gone another way
        // since: the answer cannot show the whole.
        let (now, edit) = (&answer["movement"], &answer["edit"]);
        let cancelled = answer["cancelled"] == true || edit["action"] == "cancel";
        let moved = act.is_none()
            && asked.is_some()
            && !cancelled
            && (s(now, "act_id").is_some() || now["cancelled"] == true);
        if act.is_some() || moved {
            // Its rows are the server's to write: read them now.
            self.pull_soon().await;
            self.store
                .emit_changes(crate::changes::tables_for_op(crate::giveback::PAY_OUT));
        }
        // It is done on the server whatever happens here: a device that can't
        // fold the answer reads it from the feed.
        else {
            let _ = self.fold_payout_fix(till_id, movement_id, &answer);
        }
        if moved || !crate::ledger::views::till_complete(&self.store, till_id) {
            self.refresh_payout_fixes(till_id.to_string(), true).await;
        }
        if moved {
            return Ok(PayoutFixOutcome {
                done: false,
                message: i18n::tr(&self.current_locale(), "cash.fix.changed_meanwhile"),
            });
        }
        // "Fixed" is for a pay-out that stands as it is on the screen: the
        // answer to an act asked again says how it stands now, whoever has
        // worked on it since.
        if let Some(now) = asked.as_ref().and_then(|_| {
            stands(&answer, &crate::giveback::cash_name(&self.store))
        }) {
            let locale = self.current_locale();
            let other = if cancelled {
                let reason = s(&answer, "cancel_reason").or(s(edit, "reason"));
                Some(cancelled_meanwhile(&locale, reason.unwrap_or("")))
            } else if asked.is_some_and(|a| !self.as_asked(&a.want, &now)) {
                let words = self.payout_words(&now);
                Some(i18n::tr(&locale, "cash.fix.stands").replace("{pay_out}", &words))
            } else {
                None
            };
            if let Some(message) = other {
                return Ok(PayoutFixOutcome {
                    done: false,
                    message,
                });
            }
        }
        Ok(done())
    }

    /// The server's answer as ledger rows, so the list and the drawer's
    /// expected cash follow at once; the feed confirms them later.
    fn fold_payout_fix(&self, till_id: &str, asked: &str, answer: &Value) -> CoreResult<()> {
        let (movement, reversal) = (&answer["movement"], &answer["reversal"]);
        let cancelled = answer["edit"]["action"] == json!("cancel");
        if Rows::load(&self.store, till_id)?.find(asked).is_some() {
            self.store.with_tx(|tx| {
                // Cancelled, the pay-out itself did not change.
                let changed = (!cancelled).then_some(movement);
                for row in changed.into_iter().chain(Some(reversal)) {
                    if let Some(key) = ledger::key_of(T_CASH, row) {
                        ledger::write_row(tx, T_CASH, &key, row, Origin::Ack, None)?;
                    }
                }
                // A complete till counts from its rows; the server's report
                // kept for it was made before this.
                tx.execute(
                    "DELETE FROM till_reports WHERE till_id=?1
                       AND EXISTS(SELECT 1 FROM ledger_tills WHERE id=?1 AND complete<>0)",
                    params![till_id],
                )?;
                Ok(())
            })?;
        }
        let mut kept = Kept::load(&self.store);
        if let Some(t) = kept.tills.iter_mut().find(|t| t.till_id == till_id) {
            let was = t.rows.get(asked).cloned().unwrap_or_default();
            let standing = s(movement, "id").unwrap_or(asked).to_string();
            if cancelled || standing != asked {
                let old = Said {
                    can_fix_amount: false,
                    can_fix_labels: false,
                    replaced: !cancelled,
                    cancelled,
                    cancel_reason: s(&answer["edit"], "reason").map(str::to_string),
                    edited: true,
                    corrected: true,
                    row: was.row.clone(),
                };
                t.rows.insert(asked.to_string(), old);
            }
            if !cancelled {
                // The same person, on the same till: they may fix it again.
                let now = Said {
                    edited: true,
                    row: movement.clone(),
                    ..was
                };
                t.rows.insert(standing, now);
            }
            kept.save(&self.store)?;
        }
        self.store
            .emit_changes(crate::changes::tables_for_op("cash_movement"));
        Ok(())
    }

    /// Every fix and cancel of a pay-out, oldest first. Read when a person
    /// opens one that has a history; it is the server's, so it needs a
    /// connection.
    pub async fn payout_history(
        &self,
        till_id: String,
        movement_id: String,
    ) -> Result<Vec<PayoutEditView>, CoreError> {
        if !self.online() {
            return Err(CoreError::Offline {
                detail: NEEDS_CONNECTION.into(),
            });
        }
        let path = match self.act_of(&till_id, &movement_id, false)? {
            Some(act) => format!("/tills/{till_id}/pay-outs/{act}/history"),
            None => format!("/tills/{till_id}/cash-movements/{movement_id}/history"),
        };
        let text = match self.api.send_json(reqwest::Method::GET, &path, None).await {
            Ok(t) => t,
            // The hosts word a bare `Offline` as a refused offline sign-in.
            Err(CoreError::Offline { .. }) => {
                return Err(CoreError::Transient {
                    detail: "no answer to the history".into(),
                })
            }
            Err(e) => return Err(e),
        };
        let edits: Vec<Value> = serde_json::from_str(&text)?;
        Ok(edits.iter().map(|e| self.edit_view(e)).collect())
    }

    fn edit_view(&self, e: &Value) -> PayoutEditView {
        let locale = self.current_locale();
        let tr = |k: &str| i18n::tr(&locale, k);
        let text = |k: &str| s(e, k).unwrap_or("").to_string();
        let currency = self
            .current_session()
            .map(|x| x.currency_code)
            .unwrap_or_default();
        let money = |k: &str| self.format_money(i(e, k), currency.clone(), false);
        let kind = |k: &str| tr(&crate::pay_out::payout_type_key(s(e, k)));
        let item = |k: &str| match s(e, k) {
            Some(n) => n.to_string(),
            None => tr("cash.payout_item_none"),
        };
        let cancelled = e["action"] == json!("cancel");
        // An act by several ways says them all; cash alone reads as it did.
        let went = |k: &str, amount: &str| {
            let Some(legs) = e.get(k).and_then(Value::as_array) else {
                return money(amount);
            };
            let paid = |l: &Value| self.format_money(i(l, "amount"), currency.clone(), false);
            let named = |l: &Value| {
                let method = s(l, "method").unwrap_or("").to_string();
                format!("{} {}", self.payment_method_label(method), paid(l))
            };
            match legs.as_slice() {
                [one] if b(one, "is_cash") == Some(true) => paid(one),
                many => many.iter().map(named).collect::<Vec<_>>().join(" + "),
            }
        };
        let pairs = [
            (
                "cash.amount",
                went("old_legs", "old_amount"),
                went("new_legs", "new_amount"),
            ),
            (
                "cash.fix.type",
                kind("old_payout_type"),
                kind("new_payout_type"),
            ),
            (
                "cash.payout_item",
                item("old_payout_item_name"),
                item("new_payout_item_name"),
            ),
            ("cash.note", text("old_note"), text("new_note")),
        ];
        PayoutEditView {
            id: text("id"),
            edited_by_name: text("edited_by_name"),
            edited_at: text("edited_at"),
            cancelled: cancelled.then(|| cancelled_words(&locale, &text("reason"))),
            changes: pairs
                .into_iter()
                .filter(|(_, from, to)| !cancelled && from != to)
                .map(|(label, from, to)| PayoutChangeView {
                    label: tr(label),
                    from,
                    to,
                })
                .collect(),
        }
    }

    /// Says on each of a till's movements how the pay-out stands.
    pub(crate) fn mark_payouts(
        &self,
        till_id: &str,
        rows: &mut [till::CashMovementView],
    ) -> CoreResult<()> {
        let lens = self.payout_lens(till_id)?;
        for r in rows {
            r.payout = lens.state(&self.store, &r.id);
        }
        Ok(())
    }

    /// The same on the lines of a till's report.
    pub(crate) fn mark_report_payouts(
        &self,
        till_id: &str,
        report: &mut till::TillReportView,
    ) -> CoreResult<()> {
        if report.cash_movements.is_empty() {
            return Ok(());
        }
        let lens = self.payout_lens(till_id)?;
        for r in &mut report.cash_movements {
            r.payout = lens.state(&self.store, &r.id);
        }
        Ok(())
    }
}

#[cfg(test)]
#[path = "payout_fix_tests.rs"]
mod tests;
