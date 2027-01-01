//! Money going back, and out, by any ways of paying: items voided on a paid
//! sale, a refund, a pay-out (owner, 2026-12-30).
//!
//! What picked items are worth and the way the guest paid are madar-shared's
//! (`madar_money::giveback`), one copy with the server. This module reads the
//! sale into that rule and writes the acts:
//!
//! - **Void by line** (`void_lines`): the items never happened. One row beside
//!   the refunds per way of paying; the sale's own lines, total and tenders
//!   never change. A whole sale that goes back exactly the way it came, out of
//!   its own drawer, stays today's `void_order`.
//! - **Refund** (`refund_split`) and **pay-out** (`pay_out`) only where there
//!   is more than today's op can say: several ways, or one that is not cash.
//!
//! The three are ops of their own, so that a server that predates them refuses
//! them whole. They wait among the refused with the reason in words, hold
//! nothing behind them, and are sent again by themselves ([`K_OLD_SERVER`]).

use std::collections::HashMap;

use madar_money::giveback::{self, Due, GivebackError, LegsFault, LineState, Pick, SaleMoney};
use madar_money::Minor;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::approvals::{approval_wire, ApprovalView};
use crate::ledger::{self, i, s, T_CASH, T_ORDER, T_PAYOUT, T_REFUND};
use crate::orders::RefundLinePick;
use crate::store::Store;
use crate::time_compat::OwnOffset;
use crate::{hub_ask, i18n, store, till, CoreError, MadarCore};

pub(crate) const VOID_LINES: &str = "void_lines";
pub(crate) const REFUND_SPLIT: &str = "refund_split";
pub(crate) const PAY_OUT: &str = "pay_out";
/// The acts a server released before them refuses.
pub(crate) const NEW_ACTS: [&str; 3] = [VOID_LINES, REFUND_SPLIT, PAY_OUT];

/// kv: when an act was last refused by a server that does not know it.
const K_OLD_SERVER: &str = "giveback:old_server:";
/// How long before such an act is tried again.
const OLD_SERVER_MS: i64 = 30 * 60 * 1000;

/// One way of paying and what goes by it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct MoneyLeg {
    pub method: String,
    pub amount_minor: i64,
}

/// A line of a paid sale on the void sheet. A combo is one line.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VoidableLineView {
    pub order_item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub sold_qty: i32,
    /// Units still on the sale: neither refunded nor voided.
    pub left_qty: i32,
}

/// What the void sheet opens with.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VoidSheetView {
    /// Every line, the gone ones too (`left_qty` 0). Empty when only the whole
    /// sale can be voided here ([`Self::whole_only`]).
    pub lines: Vec<VoidableLineView>,
    /// Why items cannot be picked, in the till's language.
    pub whole_only: Option<String>,
    /// Something went back on this sale already.
    pub touched: bool,
    /// Nothing is left on it to void.
    pub nothing_left: bool,
}

/// What the picked items give back.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VoidDueView {
    /// Of the sale's total.
    pub amount_minor: i64,
    /// The guest's tip going back with it.
    pub tip_minor: i64,
    /// All that is handed over.
    pub handed_minor: i64,
    /// Nothing is left on the sale after it.
    pub whole: bool,
    /// The way the guest paid: what the sheet starts with.
    pub legs: Vec<MoneyLeg>,
}

/// The sale as the shared rule reads it.
struct SaleState {
    order_id: String,
    okey: String,
    branch_id: String,
    /// The drawer its money went into.
    till_id: String,
    status: String,
    /// The server says nothing is left on it, every row of it a void.
    all_voided: bool,
    method: String,
    tip_method: String,
    money: SaleMoney,
    paid: Vec<giveback::Leg>,
    back: Vec<giveback::Leg>,
    /// Rows that gave money back before.
    rows: usize,
    was_cash: HashMap<String, bool>,
    lines: Vec<(LineState, VoidableLineView)>,
    /// Its lines cannot be named here yet.
    whole_only: bool,
    /// The server does not have it yet: its lines go by the names derived here.
    queued: bool,
}

/// How a void by line goes.
struct Way {
    /// Its name.
    act: String,
    /// What it is asked of the main device under. `None`: that device allowed
    /// it already, to whoever gave the money.
    hub_key: Option<String>,
    /// The drawer the money leaves.
    till: String,
    legs: Vec<MoneyLeg>,
    /// What the owner hears beside it.
    past: Option<Value>,
}

impl SaleState {
    fn states(&self) -> Vec<LineState> {
        self.lines.iter().map(|(l, _)| l.clone()).collect()
    }

    fn picks(&self, asked: Option<&[RefundLinePick]>) -> Vec<Pick> {
        match asked {
            None => giveback::all_left(&self.states()),
            Some(asked) => asked
                .iter()
                .filter(|p| p.qty != 0)
                .map(|p| Pick {
                    id: p.order_item_id.clone(),
                    quantity: i64::from(p.qty),
                })
                .collect(),
        }
    }

    /// All the money back is not the end of a void: a free item can still be on
    /// the sale, and the tip goes with the last of them.
    fn is_done(&self) -> bool {
        self.status == "voided"
            || self.all_voided
            || (self.money.refunded && self.money.given_back >= self.money.total)
            || (!self.lines.is_empty() && self.lines.iter().all(|(l, _)| l.gone >= l.quantity))
    }

    fn due(&self, asked: Option<&[RefundLinePick]>) -> Result<Due, GivebackError> {
        if self.is_done() {
            return Err(GivebackError::NothingLeft);
        }
        if self.whole_only && asked.is_none() {
            // Its lines are not known here: all that is left of its money.
            let left = self.money.total.saturating_sub(self.money.given_back);
            return Ok(Due {
                amount: left.max(Minor::ZERO),
                tip: if self.money.refunded {
                    Minor::ZERO
                } else {
                    self.money.tip
                },
                whole: true,
                lines: Vec::new(),
            });
        }
        giveback::void_due(&self.money, &self.states(), &self.picks(asked))
    }

    fn own_way(&self, amount: Minor) -> Vec<giveback::Leg> {
        giveback::own_way(&self.paid, &self.back, amount, &self.method)
    }
}

fn views(legs: Vec<giveback::Leg>) -> Vec<MoneyLeg> {
    legs.into_iter()
        .map(|l| MoneyLeg {
            method: l.method,
            amount_minor: l.amount.get(),
        })
        .collect()
}

fn shared(legs: &[MoneyLeg]) -> Vec<giveback::Leg> {
    legs.iter()
        .map(|l| giveback::Leg::new(l.method.clone(), Minor::new(l.amount_minor)))
        .collect()
}

fn wire(legs: &[MoneyLeg]) -> Value {
    legs.iter()
        .map(|l| json!({ "method": l.method, "amount": l.amount_minor }))
        .collect()
}

/// The request's legs, as the wire has them.
fn legs_of(request: &Value) -> Vec<MoneyLeg> {
    let legs = request.get("legs").and_then(Value::as_array);
    legs.map(Vec::as_slice)
        .unwrap_or(&[])
        .iter()
        .filter_map(|l| {
            Some(MoneyLeg {
                method: s(l, "method")?.to_string(),
                amount_minor: i(l, "amount"),
            })
        })
        .collect()
}

/// What an act by several ways is, whatever its rows share.
pub(crate) struct ActRow<'a> {
    /// The keys every row has.
    pub base: Value,
    pub act: &'a str,
    pub legs: &'a [MoneyLeg],
    /// The tip's part of the legs, and the method it was given by.
    pub tip: (i64, &'a str),
    /// The items, on the first row.
    pub lines: Value,
}

/// The rows of a void or a refund: one per way, the first under the act's own
/// name with the items on it. An act worth nothing is one row of nothing.
pub(crate) fn act_rows(a: &ActRow<'_>, is_cash: &dyn Fn(&str) -> bool, own: &str) -> Vec<Value> {
    let nothing = [MoneyLeg {
        method: own.to_string(),
        amount_minor: 0,
    }];
    let legs = if a.legs.is_empty() {
        &nothing[..]
    } else {
        a.legs
    };
    let tips = giveback::tip_on(&shared(legs), Minor::new(a.tip.0), a.tip.1);
    legs.iter()
        .zip(tips)
        .enumerate()
        .map(|(n, (leg, tip))| {
            let mut row = a.base.clone();
            row["act_id"] = a.act.into();
            row["amount"] = leg.amount_minor.into();
            row["method"] = leg.method.as_str().into();
            row["is_cash"] = is_cash(&leg.method).into();
            if tip.is_positive() {
                row["tip_amount"] = tip.get().into();
            }
            if n == 0 {
                row["id"] = a.act.into();
                row["client_ref"] = a.act.into();
                row["lines"] = a.lines.clone();
            }
            row
        })
        .collect()
}

/// The rows of a pay-out: its cash as one drawer movement, each other way of
/// its own. `(type, row)`.
pub(crate) fn pay_out_rows(
    base: &Value,
    act: &str,
    legs: &[MoneyLeg],
    is_cash: &dyn Fn(&str) -> bool,
) -> Vec<(String, Value)> {
    let mut out = Vec::new();
    let cash: i64 = legs
        .iter()
        .filter(|l| is_cash(&l.method))
        .map(|l| l.amount_minor)
        .sum();
    let row = |amount: i64| {
        let mut row = base.clone();
        row["act_id"] = act.into();
        row["amount"] = (-amount).into();
        row["kind"] = "pay_out".into();
        row
    };
    if cash > 0 {
        out.push((T_CASH.to_string(), row(cash)));
    }
    for l in legs.iter().filter(|l| !is_cash(&l.method)) {
        let mut row = row(l.amount_minor);
        row["method"] = l.method.as_str().into();
        row["is_cash"] = false.into();
        out.push((T_PAYOUT.to_string(), row));
    }
    out
}

/// What the shop calls its cash, as the server does (MadarRust
/// `tills::payouts::parts`): a way in use before one switched off, then the
/// oldest. A fix that names one switched off is refused.
pub(crate) fn cash_name(store: &Store) -> String {
    let raw = store.kv_get(crate::menu::K_PAYMENT_METHODS).ok().flatten();
    serde_json::from_str::<Vec<Value>>(&raw.unwrap_or_default())
        .unwrap_or_default()
        .iter()
        .filter(|m| m["is_cash"] == true)
        .min_by_key(|m| {
            let word = |k: &str| s(m, k).unwrap_or("").to_string();
            (m["is_active"] == false, word("created_at"), word("name"))
        })
        .and_then(|m| s(m, "name"))
        .unwrap_or("cash")
        .to_string()
}

/// A listed movement: all of it, its cash, and the ways it went when it was not
/// cash alone.
pub(crate) trait Movement {
    fn money(&mut self) -> (&mut i64, &mut i64, &mut Vec<MoneyLeg>);
}

impl Movement for till::CashMovementView {
    fn money(&mut self) -> (&mut i64, &mut i64, &mut Vec<MoneyLeg>) {
        (&mut self.amount_minor, &mut self.cash_minor, &mut self.legs)
    }
}

impl Movement for till::TillReportCashLine {
    fn money(&mut self) -> (&mut i64, &mut i64, &mut Vec<MoneyLeg>) {
        (&mut self.amount_minor, &mut self.cash_minor, &mut self.legs)
    }
}

/// The parts of one pay-out as one line. `rows`: each row and its line, a
/// pay-out's cash before its other ways. What a fix reversed and what it wrote
/// instead are of one act, and were written at two moments.
pub(crate) fn together<M: Movement>(rows: Vec<(Value, M)>, cash: &str) -> Vec<M> {
    let mut at: HashMap<[String; 3], usize> = HashMap::new();
    let mut out: Vec<M> = Vec::with_capacity(rows.len());
    for (row, mut line) in rows {
        let method = s(&row, "method");
        if let Some(m) = method {
            *line.money().2 = vec![MoneyLeg {
                method: m.to_string(),
                amount_minor: i(&row, "amount").abs(),
            }];
        }
        let Some(act) = s(&row, "act_id") else {
            out.push(line);
            continue;
        };
        let of = [
            act,
            s(&row, "kind").unwrap_or(""),
            s(&row, "created_at").unwrap_or(""),
        ];
        let of = of.map(str::to_string);
        let Some(first) = at.get(&of).and_then(|n| out.get_mut(*n)) else {
            at.insert(of, out.len());
            out.push(line);
            continue;
        };
        let (more, more_cash, ways) = line.money();
        let (all, all_cash, legs) = first.money();
        if legs.is_empty() {
            legs.push(MoneyLeg {
                method: cash.to_string(),
                amount_minor: all_cash.abs(),
            });
        }
        *all += *more;
        *all_cash += *more_cash;
        legs.append(ways);
    }
    out
}

/// The act a pay-out's row is of; its own id, for one from before.
pub(crate) fn act_of_row<'a>(row: &'a Value, id: &'a str) -> &'a str {
    s(row, "act_id").or(s(row, "fixes_id")).unwrap_or(id)
}

/// The key a row of an act has on this device.
pub(crate) fn row_key(ty: &str, act: &str, row: &Value) -> String {
    s(row, "client_ref").map_or_else(
        || ledger::act_key(ty, act, s(row, "method").unwrap_or("")),
        str::to_string,
    )
}

/// All that changed hands in a queued act.
pub(crate) fn handed_of(payload: &Value) -> Option<i64> {
    let request = payload.get("request")?;
    request.get("legs")?.as_array()?;
    Some(legs_of(request).iter().map(|l| l.amount_minor).sum())
}

/// The part of it that went by the ways `of` picks.
pub(crate) fn handed_by(payload: &Value, of: impl Fn(&str) -> bool) -> i64 {
    let request = payload.get("request").cloned().unwrap_or_default();
    legs_of(&request)
        .iter()
        .filter(|l| of(&l.method))
        .map(|l| l.amount_minor)
        .sum()
}

/// The op a relayed envelope carries.
pub(crate) fn op_of(payload: &str) -> String {
    serde_json::from_str::<Value>(payload)
        .ok()
        .and_then(|v| s(&v, "op").map(str::to_string))
        .unwrap_or_default()
}

/// A refusal that only says the server is older than the act.
pub(crate) fn from_before(op_type: &str, said: &str) -> bool {
    (op_type == "lan_mirror" || NEW_ACTS.contains(&op_type))
        && NEW_ACTS
            .iter()
            .any(|op| said.contains(&format!("unknown variant `{op}`")))
}

/// Rows of an act, `(type, row)`.
type Rows = Vec<(String, Value)>;

/// What another till did, out of the envelope it sent: `(rows, till)`.
pub(crate) fn heard(
    tx: &rusqlite::Connection,
    env: &Value,
    by: &str,
    event_at: &str,
    methods: &[ledger::report::Method],
    item_name: Option<String>,
) -> crate::error::CoreResult<Option<(Rows, String)>> {
    let request = env.get("request").cloned().unwrap_or_default();
    let op = s(env, "op").unwrap_or("");
    let act = if op == REFUND_SPLIT {
        s(&request, "client_ref")
    } else {
        s(&request, "id")
    };
    let Some(act) = act else { return Ok(None) };
    let legs = legs_of(&request);
    let cash = |name: &str| ledger::local::is_cash_of(methods, name);
    if op == PAY_OUT {
        let till = s(env, "till_id").unwrap_or("").to_string();
        let base = json!({
            "till_id": till,
            "note": request["note"],
            "moved_by_name": by,
            "created_at": s(&request, "created_at").unwrap_or(event_at),
            "device_id": env["device_id"],
            "payout_type": request["payout_type"],
            "payout_item_id": request["payout_item_id"],
            "payout_item_name": item_name,
        });
        return Ok(Some((pay_out_rows(&base, act, &legs, &cash), till)));
    }
    let void = op == VOID_LINES;
    let order_id = if void {
        s(env, "order_id")
    } else {
        s(&request, "order_id")
    }
    .unwrap_or("");
    let sale = match ledger::order_key_for(tx, order_id)? {
        Some(okey) => ledger::local::stored_raw(tx, T_ORDER, &okey)?,
        None => None,
    }
    .unwrap_or_default();
    let at = s(&request, if void { "voided_at" } else { "issued_at" }).unwrap_or(event_at);
    let till = s(&request, "till_id").unwrap_or("").to_string();
    let mut base = json!({
        "order_id": order_id, "till_id": till,
        "reason": request["reason"], "note": request["note"], "issued_by_name": by,
        "issued_at": at, "created_at": at, "lines": [],
    });
    if void {
        base["kind"] = "void".into();
        base["whole"] = request["whole"].clone();
    }
    let own = s(&sale, "payment_method").unwrap_or("");
    let rows = act_rows(
        &ActRow {
            base,
            act,
            legs: &legs,
            tip: (
                i(&request, "tip_amount"),
                s(&sale, "tip_payment_method").unwrap_or(own),
            ),
            lines: request.get("lines").cloned().unwrap_or_else(|| json!([])),
        },
        &cash,
        own,
    );
    Ok(Some((of_sale(rows), till)))
}

/// A void's or a refund's rows, as they are written.
pub(crate) fn of_sale(rows: Vec<Value>) -> Vec<(String, Value)> {
    rows.into_iter()
        .map(|r| (T_REFUND.to_string(), r))
        .collect()
}

/// What `(type, key)` the queued act holds.
pub(crate) fn held_by(act: &str, rows: &[(String, Value)]) -> Option<(String, String)> {
    let (ty, row) = rows.first()?;
    Some((ty.clone(), row_key(ty, act, row)))
}

/// A line this device named before the server had the sale, as `(id, quantity,
/// weight, name)`: enough to know it again.
pub(crate) type Named = (String, i64, i64, String);

pub(crate) fn names_of(sale: &[(LineState, VoidableLineView)]) -> Vec<Named> {
    sale.iter()
        .map(|(l, v)| (l.id.clone(), l.quantity, l.weight.get(), v.name.clone()))
        .collect()
}

/// The sale `id` of `request`, its lines `named` before the server had it, as
/// the server knows them now.
pub(crate) fn servers_lines(store: &Store, id: &str, request: &mut Value, named: &[Named]) {
    if named.is_empty() {
        return;
    }
    if let Ok(Some(full)) = ledger::views::order_full(store, id) {
        let sale = crate::orders::giveback_lines(&full, "en");
        by_servers_names(request, named, &sale);
    }
}

/// Another till's void or refund, kept here for it: it names a sale that was
/// not sent yet by its key, and the server knows it by its own id.
pub(crate) fn servers_sale(env: &mut Value, order_id: impl Fn(&str) -> Option<String>) {
    let at = match s(env, "op") {
        Some("void_order" | VOID_LINES) => env.get_mut("order_id"),
        Some("refund_order" | REFUND_SPLIT) => env["request"].get_mut("order_id"),
        _ => None,
    };
    if let Some(named) = at {
        if let Some(id) = named.as_str().and_then(order_id) {
            *named = id.into();
        }
    }
}

/// The server's own ids in place of the ones derived here, where it booked the
/// sale under others: a server that does not derive them, or an id taken.
/// Two lines alike in all of it are worth the same, so either will do.
fn by_servers_names(request: &mut Value, named: &[Named], sale: &[(LineState, VoidableLineView)]) {
    let mut free: Vec<&(LineState, VoidableLineView)> = sale
        .iter()
        .filter(|(l, _)| named.iter().all(|n| n.0 != l.id))
        .collect();
    let mut to: HashMap<&str, &str> = HashMap::new();
    for (id, quantity, weight, name) in named {
        if sale.iter().any(|(l, _)| l.id == *id) {
            continue;
        }
        let alike = |by_name: bool, (l, v): &(LineState, VoidableLineView)| {
            l.quantity == *quantity && l.weight.get() == *weight && (!by_name || v.name == *name)
        };
        let at = free
            .iter()
            .position(|l| alike(true, l))
            .or_else(|| free.iter().position(|l| alike(false, l)));
        if let Some(at) = at {
            to.insert(id, &free.remove(at).0.id);
        }
    }
    for l in request
        .get_mut("lines")
        .and_then(Value::as_array_mut)
        .into_iter()
        .flatten()
    {
        if let Some(new) = s(l, "order_item_id").and_then(|id| to.get(id)) {
            l["order_item_id"] = (*new).into();
        }
    }
}

/// The replay envelope of a queued act, the stamps re-based by `rebase`.
pub(crate) fn envelope(
    store: &Store,
    op: &str,
    payload: &str,
    teller_id: &str,
    device_id: &str,
    order_id: impl Fn(&str) -> Option<String>,
    rebase: impl Fn(&str) -> Option<String>,
) -> Result<Value, String> {
    let mut cmd: Value = serde_json::from_str(payload).map_err(|e| format!("payload: {e}"))?;
    let mut request = cmd["request"].take();
    for k in ["voided_at", "issued_at", "created_at"] {
        if let Some(at) = s(&request, k).and_then(&rebase) {
            request[k] = at.into();
        }
    }
    let mut env = json!({ "op": op, "teller_id": teller_id });
    let named_before: Vec<Named> = cmd
        .get_mut("named")
        .and_then(|n| serde_json::from_value(n.take()).ok())
        .unwrap_or_default();
    match op {
        PAY_OUT => {
            env["till_id"] = cmd["till_id"].take();
            env["device_id"] = device_id.into();
        }
        VOID_LINES => {
            let named = s(&cmd, "order_id").unwrap_or("").to_string();
            let id = order_id(&named).unwrap_or(named);
            servers_lines(store, &id, &mut request, &named_before);
            env["order_id"] = id.into();
            env["device_id"] = device_id.into();
        }
        _ => {
            if let Some(id) = s(&request, "order_id").and_then(&order_id) {
                request["order_id"] = id.into();
            }
            let id = s(&request, "order_id").unwrap_or("").to_string();
            servers_lines(store, &id, &mut request, &named_before);
            if request["device_id"].is_null() {
                request["device_id"] = device_id.into();
            }
        }
    }
    env["request"] = request;
    if let Some(a) = cmd.get("approval").filter(|a| a.is_object()) {
        env["approval"] = a.clone();
    }
    Ok(env)
}

/// A line of a queued counter sale: its id is known before the server has it
/// (`madar_sync::sale_lines`).
fn queued_lines(row: &Value, org: &str) -> Option<Vec<(LineState, VoidableLineView)>> {
    let org = uuid::Uuid::parse_str(org).ok()?;
    let key = uuid::Uuid::parse_str(s(row, "idempotency_key")?).ok()?;
    let rung = row.get(ledger::local::LOCAL_ITEMS)?.as_array()?;
    let receipt: crate::checkout::ReceiptView =
        serde_json::from_value(row.get(ledger::local::LOCAL_RECEIPT)?.clone()).ok()?;
    // The paper's lines are the sale's, one for one, or this is not known.
    if rung.is_empty() || rung.len() != receipt.lines.len() {
        return None;
    }
    let mut out = Vec::with_capacity(rung.len());
    for (at, (sold, l)) in rung.iter().zip(&receipt.lines).enumerate() {
        // What a reward covers is the server's figure.
        if l.reward_label.is_some() || i(sold, "quantity") != l.qty || l.qty <= 0 {
            return None;
        }
        let at = u32::try_from(at).ok()?;
        let id = madar_sync::sale_lines::sale_line_id(org, key, at).to_string();
        let weight = l.line_total_minor - l.deal_minor - l.staff_comp_minor;
        out.push((
            LineState {
                id: id.clone(),
                quantity: l.qty,
                gone: 0,
                weight: Minor::new(weight.max(0)),
            },
            VoidableLineView {
                order_item_id: id,
                name: l.name.clone(),
                size_label: crate::cart::real_size(l.size_label.clone()),
                sold_qty: crate::till::saturating_i32(l.qty),
                left_qty: crate::till::saturating_i32(l.qty),
            },
        ));
    }
    Some(out)
}

fn given_back(op: store::NewOutboxOp, rows: Vec<Value>) -> hub_ask::Asked {
    hub_ask::Asked {
        op,
        facts: None,
        what: hub_ask::What::GiveBack {
            rows: of_sale(rows),
        },
    }
}

impl MadarCore {
    fn words(&self, key: &str) -> String {
        i18n::tr(&self.current_locale(), key)
    }

    pub(crate) fn refused(&self, field: &str, key: &str) -> CoreError {
        CoreError::Validation {
            field: field.into(),
            detail: self.words(key),
        }
    }

    fn why_not(&self, e: &GivebackError) -> CoreError {
        match e {
            GivebackError::NothingPicked => self.refused("lines", "giveback.pick_items"),
            GivebackError::UnknownLine { .. } => self.refused("lines", "giveback.line_unknown"),
            GivebackError::LineGone { left, .. } => CoreError::Validation {
                field: "lines".into(),
                detail: self
                    .words("giveback.line_gone")
                    .replace("{left}", &left.to_string()),
            },
            GivebackError::NothingLeft => self.refused("order_id", "giveback.nothing_left"),
        }
    }

    /// A sale the server does not have yet, as this device rang it: its row and
    /// its lines, by the ids the server will give them. No lines where they are
    /// not known (a table's bill, a reward on one).
    #[allow(clippy::type_complexity)]
    pub(crate) fn waiting_sale(
        &self,
        order_id: &str,
    ) -> Result<Option<(Value, Vec<(LineState, VoidableLineView)>)>, CoreError> {
        if ledger::views::order_full(&self.store, order_id)?.is_some() {
            return Ok(None);
        }
        let okey = self.sale_key(order_id);
        let (row, unsent) = self.store.with_conn(|c| {
            let row = ledger::local::stored_raw(c, T_ORDER, &okey)?;
            Ok((row, ledger::views::is_unsent(c, &okey)?))
        })?;
        let Some(row) = row.filter(|_| unsent) else {
            return Ok(None);
        };
        let org = self.current_session().and_then(|x| x.org_id);
        let lines = org.and_then(|org| queued_lines(&row, &org));
        Ok(Some((row, lines.unwrap_or_default())))
    }

    /// The money a void of all of a sale hands back, without the tip. Nothing of
    /// it went back that is known here.
    pub(crate) fn whole_void_amount(&self, okey: &str) -> Result<Option<i64>, CoreError> {
        let row = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, okey))?;
        if let Some(total) = row.and_then(|r| r["total_amount"].as_i64()) {
            return Ok(Some(total));
        }
        Ok(ledger::views::order_full(&self.store, okey)?.map(|o| o.total_amount))
    }

    /// A void or a refund that names a sale's lines as this device derived them
    /// goes out once the server's own are known here: a server that does not
    /// derive them (v1.54.0) calls them otherwise. The link failing is told, for
    /// the act to wait; anything else leaves it to the server to say.
    pub(crate) async fn learn_servers_lines(&self, op_type: &str, payload: &str) -> bool {
        if !matches!(op_type, VOID_LINES | REFUND_SPLIT | "refund_order") {
            return true;
        }
        let Ok(cmd) = serde_json::from_str::<Value>(payload) else {
            return true;
        };
        if cmd["named"].as_array().is_none_or(Vec::is_empty) {
            return true;
        }
        let of = s(&cmd, "order_id").or_else(|| s(&cmd["request"], "order_id"));
        let Some(id) = of.and_then(|okey| self.server_order_id(okey)) else {
            return true;
        };
        !matches!(
            self.order_full_for(&id).await,
            Err(CoreError::Offline { .. } | CoreError::Transient { .. })
        )
    }

    /// Everything the rule needs of a sale: its record, and what went back.
    async fn sale_state(&self, order_id: &str) -> Result<SaleState, CoreError> {
        let okey = self.sale_key(order_id);
        let row = self
            .store
            .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, &okey))?;
        let held = ledger::views::order_full(&self.store, order_id)?;
        // A sale still waiting to be sent is told by its own row.
        let queued = held.is_none()
            && row
                .as_ref()
                .is_some_and(|r| r.get(ledger::local::LOCAL_ITEMS).is_some());
        let settling = held.is_none()
            && self
                .store
                .with_conn(|c| ledger::views::is_unsent(c, &okey))?;
        let full = match (held, queued || settling) {
            (Some(f), _) => Some(f),
            (None, true) => None,
            (None, false) => Some(self.order_full_for(order_id).await?),
        };
        // Its refunds and voids: the rows here, else what the server answers.
        let refunds = self.list_order_refunds(order_id.to_string()).await?;
        let of = match (&row, &full) {
            (Some(r), _) if r["total_amount"].is_i64() => r.clone(),
            (_, Some(f)) => serde_json::to_value(f)?,
            _ => {
                return Err(self.refused("order_id", "giveback.nothing_left"));
            }
        };

        let method = s(&of, "payment_method").unwrap_or("").to_string();
        let tip_method = s(&of, "tip_payment_method").unwrap_or(&method).to_string();
        let methods = ledger::views::payment_method_rows(&self.store);
        let mut was_cash = HashMap::new();
        let mut paid = Vec::new();
        for l in of
            .get("payment_legs")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or(&[])
        {
            let name = s(l, "method").unwrap_or("").to_string();
            if let Some(cash) = l.get("is_cash").and_then(Value::as_bool) {
                was_cash.insert(name.clone(), cash);
            }
            paid.push(giveback::Leg::new(name, Minor::new(i(l, "amount"))));
        }
        let (total, tip) = (i(&of, "total_amount"), i(&of, "tip_amount"));
        if paid.is_empty() && total > 0 {
            paid.push(giveback::Leg::new(method.clone(), Minor::new(total)));
        }
        if tip > 0 {
            let cash = of.get("tip_is_cash").and_then(Value::as_bool);
            was_cash.entry(tip_method.clone()).or_insert_with(|| {
                cash.unwrap_or_else(|| ledger::local::is_cash_of(&methods, &tip_method))
            });
            paid.push(giveback::Leg::new(tip_method.clone(), Minor::new(tip)));
        }
        let back: Vec<giveback::Leg> = refunds
            .refunds
            .iter()
            .map(|r| giveback::Leg::new(r.method.clone(), Minor::new(r.amount_minor)))
            .collect();
        let given: i64 = refunds
            .refunds
            .iter()
            .map(|r| r.amount_minor - r.tip_minor)
            .sum();

        let mut lines = match (&full, &row) {
            (Some(f), _) => crate::orders::giveback_lines(f, &self.current_locale()),
            (None, Some(r)) => {
                let org = self.current_session().and_then(|x| x.org_id);
                org.and_then(|org| queued_lines(r, &org))
                    .unwrap_or_default()
            }
            _ => Vec::new(),
        };
        for (state, view) in &mut lines {
            state.gone = refunds
                .refunds
                .iter()
                .flat_map(|r| &r.lines)
                .filter(|l| l.order_item_id == state.id)
                .map(|l| i64::from(l.qty))
                .sum();
            view.left_qty = crate::till::saturating_i32((state.quantity - state.gone).max(0));
        }
        Ok(SaleState {
            order_id: order_id.to_string(),
            okey,
            branch_id: s(&of, "branch_id").unwrap_or("").to_string(),
            till_id: s(&of, "till_id")
                .or_else(|| s(&of, "shift_id"))
                .unwrap_or("")
                .to_string(),
            status: s(&of, "status").unwrap_or("completed").to_string(),
            all_voided: s(&of, "all_voided_at").is_some(),
            method,
            tip_method,
            money: SaleMoney {
                total: Minor::new(total),
                delivery_fee: Minor::new(i(&of, "delivery_fee")),
                tip: Minor::new(tip),
                given_back: Minor::new(given),
                refunded: refunds.refunds.iter().any(|r| r.kind != "void"),
            },
            paid: giveback::merged(&paid),
            back: giveback::merged(&back),
            rows: refunds.refunds.len(),
            was_cash,
            whole_only: lines.is_empty(),
            queued: full.is_none(),
            lines,
        })
    }

    /// No item is left on it.
    pub(crate) async fn nothing_left_on(&self, order_id: &str) -> bool {
        self.sale_state(order_id).await.is_ok_and(|s| s.is_done())
    }

    /// The void sheet of a paid sale: its lines and what is left of each.
    pub async fn void_sheet(&self, order_id: String) -> Result<VoidSheetView, CoreError> {
        let sale = self.sale_state(&order_id).await?;
        Ok(VoidSheetView {
            whole_only: sale.whole_only.then(|| self.words("giveback.whole_only")),
            touched: sale.rows > 0,
            nothing_left: sale.is_done(),
            lines: sale.lines.into_iter().map(|(_, v)| v).collect(),
        })
    }

    /// What voiding `lines` gives back now, `None` = everything still on the
    /// sale.
    pub async fn void_due(
        &self,
        order_id: String,
        lines: Option<Vec<RefundLinePick>>,
    ) -> Result<VoidDueView, CoreError> {
        let sale = self.sale_state(&order_id).await?;
        let due = sale.due(lines.as_deref()).map_err(|e| self.why_not(&e))?;
        Ok(VoidDueView {
            amount_minor: due.amount.get(),
            tip_minor: due.tip.get(),
            handed_minor: due.handed().get(),
            whole: due.whole,
            legs: views(sale.own_way(due.handed())),
        })
    }

    /// The way the guest paid, for a refund of `amount_minor`.
    pub async fn refund_way(
        &self,
        order_id: String,
        amount_minor: i64,
    ) -> Result<Vec<MoneyLeg>, CoreError> {
        let sale = self.sale_state(&order_id).await?;
        Ok(views(sale.own_way(Minor::new(amount_minor))))
    }

    pub(crate) fn check_legs(&self, legs: &[MoneyLeg], amount: i64) -> Result<(), CoreError> {
        giveback::check_legs(&shared(legs), Minor::new(amount)).map_err(|e| match e {
            LegsFault::NotAbove { .. } => self.refused("legs", "giveback.leg_not_above"),
            LegsFault::Twice { .. } => self.refused("legs", "giveback.leg_twice"),
            LegsFault::Sum { .. } => self.refused("legs", "giveback.legs_sum"),
        })
    }

    /// Whether `method` was cash on the sale, else is by the shop's list.
    fn cash_by(&self, was: HashMap<String, bool>) -> impl Fn(&str) -> bool {
        let methods = ledger::views::payment_method_rows(&self.store);
        move |name: &str| {
            if methods.iter().any(|m| m.name == name) {
                return ledger::local::is_cash_of(&methods, name);
            }
            was.get(name).copied().unwrap_or(name == "cash")
        }
    }

    /// Was this press done already? `legs`: what it gives back now. The same name
    /// with other money is another act, which would be lost behind the first:
    /// the person hears so before anything is handed over.
    pub(crate) fn is_queued_act(&self, act: &str, legs: &[MoneyLeg]) -> Result<bool, CoreError> {
        use rusqlite::OptionalExtension;
        let kept: Option<String> = self.store.with_conn(|c| {
            Ok(c.query_row(
                "SELECT payload FROM outbox WHERE idempotency_key=?1
                    AND op_type IN (?2,?3,?4,'refund_order','cash_movement') LIMIT 1",
                rusqlite::params![act, VOID_LINES, REFUND_SPLIT, PAY_OUT],
                |r| r.get(0),
            )
            .optional()?)
        })?;
        let Some(kept) = kept else {
            return Ok(false);
        };
        let kept: Value = serde_json::from_str(&kept).unwrap_or(Value::Null);
        let request = &kept["request"];
        let ways = |of: &[MoneyLeg]| {
            let mut all: Vec<(String, i64)> = Vec::new();
            for l in of {
                match all.iter_mut().find(|(m, _)| *m == l.method) {
                    Some((_, sum)) => *sum += l.amount_minor,
                    None => all.push((l.method.clone(), l.amount_minor)),
                }
            }
            all.sort();
            all
        };
        let same = if request["legs"].is_array() {
            ways(&legs_of(request)) == ways(legs)
        } else {
            // By one way; a pay-out in cash does not name it.
            let total: i64 = legs.iter().map(|l| l.amount_minor).sum();
            i(request, "amount").abs() == total
                && s(request, "method").is_none_or(|m| legs.iter().all(|l| l.method == m))
        };
        if same {
            Ok(true)
        } else {
            Err(self.refused(ledger::local::ACT_DIFFERS, "giveback.done_otherwise"))
        }
    }

    /// The queue's refusal of an act it would have lost, in the person's words.
    pub(crate) fn act_in_words(&self, e: CoreError) -> CoreError {
        match e {
            CoreError::Validation { field, .. } if field == ledger::local::ACT_DIFFERS => {
                self.refused(&field, "giveback.done_otherwise")
            }
            e => e,
        }
    }

    /// Void `lines` of a paid sale (`None`: everything still on it), the money
    /// going back by `legs`. `act` is the sheet's name for this one press
    /// ([`Self::new_act`]): pressed twice, it is done once.
    #[allow(clippy::too_many_arguments)]
    pub async fn void_lines(
        &self,
        act: String,
        order_id: String,
        lines: Option<Vec<RefundLinePick>>,
        legs: Vec<MoneyLeg>,
        reason: String,
        note: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        if !self.is_authenticated() {
            return Err(CoreError::Unauthenticated {
                detail: "not signed in".into(),
            });
        }
        let picked = lines.iter().flatten().map(|l| l.order_item_id.clone());
        let picked: Vec<String> = picked.collect();
        // The guest had the money from another device: its void is booked.
        if let Some(theirs) = self.hub_theirs(&self.sale_key(&order_id), &picked) {
            return match theirs.items {
                Some(_) => {
                    self.book_their_items(order_id, lines, reason, note, approval)
                        .await
                }
                None => {
                    self.void_order_approved(order_id, reason, note, true, approval)
                        .await
                }
            };
        }
        let act = parse_act(&act)?;
        if self.is_queued_act(&act, &legs)? {
            return Ok(());
        }
        let sale = self.sale_state(&order_id).await?;
        let due = sale.due(lines.as_deref()).map_err(|e| self.why_not(&e))?;
        let handed = due.handed().get();
        if legs.iter().map(|l| l.amount_minor).sum::<i64>() != handed {
            // Another till took units, or gave money back, while this was up.
            return Err(self.refused("amount", "giveback.amount_changed"));
        }
        self.check_legs(&legs, handed)?;

        let open = till::current(&self.store)?.filter(|t| t.is_open);
        let own_drawer = open
            .as_ref()
            .is_none_or(|t| t.id.eq_ignore_ascii_case(&sale.till_id));
        if giveback::is_plain_void(&due, sale.rows == 0, &sale.paid, &shared(&legs), own_drawer) {
            return self
                .void_order_approved(order_id, reason, note, true, approval)
                .await;
        }
        // The money leaves a drawer: this person's, open now.
        let Some(open) = open else {
            return Err(self.refused("till", "giveback.open_till_first"));
        };
        if sale.whole_only && lines.is_some() {
            return Err(self.refused("lines", "giveback.whole_only"));
        }
        // The very act an earlier press asked the shop's main device for, with
        // no answer: the same one again, never a second.
        let mut of: Vec<String> = due
            .lines
            .iter()
            .map(|l| format!("{}x{}", l.id, l.quantity))
            .collect();
        of.sort();
        let ways: Vec<String> = legs
            .iter()
            .map(|l| format!("{}={}", l.method, l.amount_minor))
            .collect();
        let hub_key = format!(
            "void-lines:{}:{}:{}",
            sale.okey,
            of.join(","),
            ways.join(",")
        );
        let act = if self.hub_on() {
            match self.hub_refund_id(&hub_key) {
                Ok(earlier) => earlier.map_or(act, |id| id.to_string()),
                Err(()) => return Ok(()),
            }
        } else {
            act
        };

        let past = self.hub_lines_overruled(&sale.okey);
        let way = Way {
            act,
            hub_key: Some(hub_key),
            till: open.id,
            legs,
            past,
        };
        self.void_items(&sale, &due, way, reason, note, approval)
            .await
    }

    /// The void of some items another device was allowed, never confirmed, and
    /// the guest has the money of: booked as that device's own act, out of its
    /// drawer, the way the sale was paid. What this press asks for beyond it is
    /// still to be done, and the person hears so.
    pub(crate) async fn book_their_items(
        &self,
        order_id: String,
        lines: Option<Vec<RefundLinePick>>,
        reason: String,
        note: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        let picked = lines.iter().flatten().map(|l| l.order_item_id.clone());
        let picked: Vec<String> = picked.collect();
        let okey = self.sale_key(&order_id);
        let theirs = self.hub_theirs(&okey, &picked);
        let Some((theirs, (units, _))) = theirs.and_then(|t| Some((t.clone(), t.items?))) else {
            return Err(self.refused("amount", "giveback.amount_changed"));
        };
        let sale = self.sale_state(&order_id).await?;
        // Of a sale whose items it could not name either.
        let all = units.iter().any(|u| u.line.as_str() == "all");
        let gave: Vec<RefundLinePick> = units
            .iter()
            .map(|u| {
                let mut known = sale.lines.iter().map(|(l, _)| &l.id);
                let id = known.find(|id| id.eq_ignore_ascii_case(u.line.as_str()));
                RefundLinePick {
                    order_item_id: id.map_or_else(|| u.line.to_string(), String::clone),
                    qty: i32::try_from(u.quantity).unwrap_or(i32::MAX),
                }
            })
            .collect();
        let due = sale
            .due((!all).then_some(&gave[..]))
            .map_err(|e| self.why_not(&e))?;
        let more = match &lines {
            None => !due.whole,
            Some(asked) => asked.iter().any(|p| {
                let had = gave.iter().find(|g| g.order_item_id == p.order_item_id);
                !all && p.qty > had.map_or(0, |g| g.qty)
            }),
        };
        let act = parse_act(&theirs.void)?;
        let legs = views(sale.own_way(due.handed()));
        if !self.is_queued_act(&act, &legs)? {
            let way = Way {
                hub_key: None,
                act,
                till: theirs
                    .till
                    .as_ref()
                    .map_or_else(|| sale.till_id.clone(), |t| t.to_string()),
                legs,
                past: Some(self.hub_theirs_past(&theirs)),
            };
            self.void_items(&sale, &due, way, reason, note, approval)
                .await?;
        }
        self.hub_theirs_done(&okey);
        if more {
            let by = self.hub_device_name(&theirs.by);
            return Err(CoreError::Validation {
                field: "lines".into(),
                detail: self.hub_words("hub.void_theirs_booked", &by),
            });
        }
        Ok(())
    }

    /// Void `due` of `sale`: asked of the shop's main device where there is one,
    /// and queued.
    async fn void_items(
        &self,
        sale: &SaleState,
        due: &Due,
        way: Way,
        reason: String,
        note: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), CoreError> {
        let Way {
            act,
            hub_key,
            till,
            legs,
            past,
        } = way;
        let mapped = crate::map_void_reason(&reason);
        let note = crate::note_for_reason(
            &reason,
            mapped == madar_api::models::VoidReason::Other,
            note,
        )?;

        let at = self.corrected_now();
        let mut request = json!({
            "id": act,
            "till_id": till,
            "legs": wire(&legs),
            "tip_amount": due.tip.get(),
            "reason": mapped.to_string(),
            "note": note,
            "voided_at": at.rfc3339_own(),
        });
        if due.whole {
            // For the kitchen screens and the other tills: the sale is off.
            request["whole"] = true.into();
        }
        let names: HashMap<&str, &str> = sale
            .lines
            .iter()
            .map(|(l, v)| (l.id.as_str(), v.name.as_str()))
            .collect();
        let gone: Vec<Value> = due
            .lines
            .iter()
            .map(|l| {
                json!({
                    "order_item_id": l.id, "item_name": names.get(l.id.as_str()),
                    "quantity": l.quantity, "amount": l.amount.get(), "restock": true,
                })
            })
            .collect();
        // Named one by one, so that another till that hears of it knows what is
        // gone; what each is worth and is called is for that till only.
        if !sale.whole_only {
            request["lines"] = gone.clone().into();
        }
        let base = json!({
            "kind": "void",
            "order_id": sale.order_id,
            "branch_id": sale.branch_id,
            "till_id": till,
            "reason": mapped.to_string(),
            "note": note,
            "issued_by_name": self.current_session().map(|x| x.display_name).unwrap_or_default(),
            "issued_at": at.rfc3339_own(),
            "created_at": at.rfc3339_own(),
            "whole": due.whole,
            "lines": [],
        });
        let rows = act_rows(
            &ActRow {
                base,
                act: &act,
                legs: &legs,
                tip: (due.tip.get(), &sale.tip_method),
                lines: gone.clone().into(),
            },
            &self.cash_by(sale.was_cash.clone()),
            &sale.method,
        );
        let mut payload = json!({
            "order_id": sale.order_id,
            "request": request,
            "approval": approval.as_ref().map(approval_wire),
        });
        if sale.queued {
            payload["named"] = json!(names_of(&sale.lines));
        }
        let mut op = self.act_op(
            VOID_LINES,
            &act,
            payload,
            at,
            &till,
            self.sale_unsent(&sale.okey)?,
            (T_REFUND, act.clone()),
        )?;
        // Beside a void another till was allowed and never confirmed: the owner
        // hears what the guest said.
        op.payload = crate::hub_run::with_past_hub(op.payload, past);
        let units = crate::hub_run::sale_units(&gone, |id| {
            let mut all = sale.lines.iter();
            all.find(|(l, _)| l.id == id).map(|(l, _)| l.quantity)
        });
        let asked = given_back(op, rows);
        let gate = match &hub_key {
            None => hub_ask::Gate::Go(None),
            Some(hub_key) => {
                let what = (&*act, &*till, due.amount.get());
                self.hub_ask_void_lines(hub_key, &sale.okey, what, units, &asked, approval.as_ref())
                    .await?
            }
        };
        self.give_back(&asked, gate)?;
        let gone_whole = due.whole;
        if gone_whole {
            self.sale_voided_here(&sale.order_id, &sale.okey);
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn act_op(
        &self,
        op_type: &str,
        act: &str,
        payload: Value,
        at: madar_time::OffsetDateTime,
        till: &str,
        depends_on_seq: Option<i64>,
        (ty, key): (&str, String),
    ) -> Result<store::NewOutboxOp, CoreError> {
        let (user_id, clock_offset_ms) = self.outbox_meta();
        Ok(store::NewOutboxOp {
            id: format!("{act}:{op_type}"),
            op_type: op_type.into(),
            idempotency_key: act.to_string(),
            payload: serde_json::to_string(&payload)?,
            event_at: at.rfc3339_own(),
            depends_on_seq,
            user_id,
            clock_offset_ms,
            till_id: Some(till.to_string()),
            device_id: Some(self.lan_device_id()),
            entity_type: Some(ty.into()),
            entity_id: Some(key),
        })
    }

    /// Queue the act and its rows in one write, as the shop's main device
    /// allowed it where there is one, and send.
    fn give_back(&self, asked: &hub_ask::Asked, gate: hub_ask::Gate) -> Result<(), CoreError> {
        let hub_ask::Gate::Go(going) = gate else {
            return Ok(());
        };
        self.hub_commit(asked, going)?;
        self.send_in_background(vec![asked.op.id.clone()]);
        Ok(())
    }

    /// The queued send of a sale that has not landed yet, a counter sale's or a
    /// settled bill's.
    pub(crate) fn sale_unsent(&self, okey: &str) -> Result<Option<i64>, CoreError> {
        Ok(match self.store.live_seq_of(okey)? {
            Some(seq) => Some(seq),
            None => self.store.live_seq_of(&format!("{okey}:settle"))?,
        })
    }

    /// Money back by several ways of paying ([`MadarCore::refund_by`] does the
    /// rest). `request`: the refund as it always was, its method the first of
    /// `legs`; `row`: the same of its row.
    #[allow(clippy::too_many_arguments)]
    pub(crate) async fn refund_split(
        &self,
        mut request: Value,
        row: Value,
        legs: &[MoneyLeg],
        at: madar_time::OffsetDateTime,
        till: &str,
        okey: &str,
        hub_key: &str,
        back: Option<&crate::hub_run::PaymentBack>,
        approval: Option<ApprovalView>,
        named: Option<Vec<Named>>,
    ) -> Result<(), CoreError> {
        let act = s(&row, "client_ref").unwrap_or("").to_string();
        let amount = i(&row, "amount");
        let (rest, tip) = (row["rest"] == true, i(&row, "tip_amount"));
        request["legs"] = wire(legs);
        let mut base = row;
        let lines = base["lines"].take();
        if let Value::Object(m) = &mut base {
            for k in ["id", "client_ref", "tip_amount"] {
                m.remove(k);
            }
        }
        let rows = act_rows(
            &ActRow {
                base,
                act: &act,
                legs,
                tip: (tip, ""),
                lines,
            },
            &self.cash_by(HashMap::new()),
            "",
        );
        let mut payload = json!({
            "request": request,
            "approval": approval.as_ref().map(approval_wire),
        });
        if let Some(named) = named {
            payload["named"] = json!(named);
        }
        if let Some(b) = back {
            payload["payment_id"] = b.payment.as_str().into();
        }
        let op = self.act_op(
            REFUND_SPLIT,
            &act,
            payload,
            at,
            till,
            self.sale_unsent(okey)?,
            (T_REFUND, act.clone()),
        )?;
        let asked = given_back(op, rows);
        if rest {
            return self.give_back(&asked, hub_ask::Gate::Go(None));
        }
        let own = if back.is_none() && self.hub_on() {
            self.hub_payment_back(okey, None)?
        } else {
            None
        };
        let gate = self
            .hub_ask_refund(
                hub_key,
                okey,
                back.or(own.as_ref()),
                (&act, amount),
                &asked,
                approval.as_ref(),
            )
            .await?;
        self.give_back(&asked, gate)
    }

    /// A pay-out by any ways of paying. Only the cash of it leaves the drawer.
    /// All of it cash is today's pay-out ([`Self::record_pay_out`]).
    pub async fn record_pay_out_by(
        &self,
        act: String,
        legs: Vec<MoneyLeg>,
        note: String,
        payout_type: String,
        item: Option<String>,
        advance_to: Option<String>,
    ) -> Result<(), CoreError> {
        let act = parse_act(&act)?;
        if self.is_queued_act(&act, &legs)? {
            return Ok(());
        }
        let total: i64 = legs.iter().map(|l| l.amount_minor).sum();
        self.check_legs(&legs, total)?;
        let cash = self.cash_by(HashMap::new());
        if legs.iter().all(|l| cash(&l.method)) {
            let mut label = self.pay_out_label(payout_type, item)?;
            label.named = uuid::Uuid::parse_str(&act).ok();
            let kind = Some("pay_out".into());
            return self
                .record_cash_movement_tagged(-total, note, kind, None, advance_to, label)
                .await
                .map(|_| ());
        }
        let label = self.pay_out_label(payout_type, item)?;
        // Checked, stamped and worded as every pay-out is.
        let (op, mut row) = self.cash_movement_op(
            -total,
            note,
            Some("pay_out".into()),
            None,
            advance_to.clone(),
            label,
        )?;
        if let Value::Object(m) = &mut row {
            for k in ["id", "client_ref", "corrects_id"] {
                m.remove(k);
            }
        }
        let till = op.till_id.clone().unwrap_or_default();
        let rows = pay_out_rows(&row, &act, &legs, &cash);
        let payload = json!({
            "till_id": till,
            "request": {
                "id": act,
                "legs": wire(&legs),
                "payout_type": row["payout_type"],
                "payout_item_id": row["payout_item_id"],
                "note": row["note"],
                "created_at": row["created_at"],
                "expense_advance_to": advance_to,
            },
        });
        let held = held_by(&act, &rows);
        let op = store::NewOutboxOp {
            id: format!("{act}:{PAY_OUT}"),
            op_type: PAY_OUT.into(),
            idempotency_key: act,
            payload: serde_json::to_string(&payload)?,
            entity_type: held.as_ref().map(|(ty, _)| ty.clone()),
            entity_id: held.map(|(_, key)| key),
            ..op
        };
        self.store
            .with_tx_touch(|tx, touched| {
                ledger::local::commit_act(tx, &op, &rows)?;
                touched.extend(crate::changes::tables_for_op(PAY_OUT));
                Ok(())
            })
            .map_err(|e| self.act_in_words(e))?;
        self.send_in_background(vec![op.id]);
        Ok(())
    }

    /// A pay-out still waiting to be sent, as a report from the server lacks it.
    pub(crate) fn queued_pay_out(
        &self,
        item: &store::OutboxItem,
        teller: &str,
    ) -> Option<till::TillReportCashLine> {
        let payload: Value = serde_json::from_str(&item.payload).ok()?;
        let request = payload.get("request")?;
        let cash_names = self.cash_by(HashMap::new());
        let all = handed_of(&payload)?;
        let cash = handed_by(&payload, cash_names);
        Some(till::TillReportCashLine {
            id: item.id.clone(),
            payout: None,
            amount_minor: -all,
            cash_minor: -cash,
            legs: legs_of(request),
            note: s(request, "note").unwrap_or("").to_string(),
            moved_by_name: teller.to_string(),
            created_at: item.event_at.clone(),
            payout_type: s(request, "payout_type").map(str::to_string),
            payout_item_name: s(request, "payout_item_id")
                .and_then(|id| crate::pay_out::feed_item_name(&self.store, id)),
        })
    }

    /// A server that predates the act refused it: when it is tried again.
    pub(crate) fn wait_for_newer_server(&self, op_id: &str) {
        let key = format!("{K_OLD_SERVER}{op_id}");
        let _ = self
            .store
            .kv_put(&key, &self.pump.clock.now_ms().to_string());
    }

    /// Put the acts an older server refused back in the queue once in a while:
    /// nobody has to know that the server was updated. `now_too`: a person asked for
    /// a sync, and they go with it.
    pub(crate) fn retry_newer_acts(&self, now_too: bool) -> crate::error::CoreResult<()> {
        let now = self.pump.clock.now_ms();
        for (key, at) in self.store.kv_list_prefix(K_OLD_SERVER)? {
            let since = now - at.parse::<i64>().unwrap_or(0);
            if !now_too && (0..OLD_SERVER_MS).contains(&since) {
                continue;
            }
            self.store.kv_delete(&key)?;
            let id = key[K_OLD_SERVER.len()..].to_string();
            if self.store.requeue_dead_ids(&[id])? > 0 {
                self.store.emit_changes([crate::changes::OUTBOX]);
            }
        }
        Ok(())
    }

    /// The ways money can go back or out by, as the Charge sheet offers them and
    /// in its order, but the shop's own cash before any other that is cash; `id`
    /// is the name the act carries. `used`: ways on the sale, good though switched
    /// off since.
    pub fn money_ways(
        &self,
        used: Vec<String>,
    ) -> Result<Vec<crate::menu::PaymentMethodView>, CoreError> {
        let raw = crate::menu::cached_payment_methods(&self.store)?;
        let cash = cash_name(&self.store);
        let mut out = self.list_payment_methods()?;
        for m in &mut out {
            if let Some(r) = raw.iter().find(|r| r.id.to_string() == m.id) {
                m.id = r.name.clone();
            }
        }
        for name in used {
            if name.is_empty() || out.iter().any(|m| m.id == name) {
                continue;
            }
            let known = raw.iter().find(|r| r.name == name);
            // Cash is always one of them, whatever this shop calls it.
            let known = known.or_else(|| raw.iter().find(|r| name == "cash" && r.name == cash));
            let name = known.map_or(name, |r| r.name.clone());
            if out.iter().any(|m| m.id == name) {
                continue;
            }
            out.push(crate::menu::PaymentMethodView {
                name: self.payment_method_label(name.clone()),
                is_cash: known.map_or(name == "cash", |r| r.is_cash),
                icon: known.map(|r| r.icon.clone()).unwrap_or_default(),
                color: known.map(|r| r.color.clone()).unwrap_or_default(),
                id: name,
            });
        }
        // The sheets start with the first that is cash.
        let first = out.iter().position(|m| m.is_cash);
        let ours = out.iter().position(|m| m.is_cash && m.id == cash);
        if let (Some(first), Some(ours)) = (first, ours) {
            out.swap(first, ours);
        }
        Ok(out)
    }

    /// A name for one press of a sheet that gives money back or pays it out.
    pub fn new_act(&self) -> String {
        uuid::Uuid::new_v4().to_string()
    }
}

pub(crate) fn parse_act(act: &str) -> Result<String, CoreError> {
    uuid::Uuid::parse_str(act)
        .map(|u| u.to_string())
        .map_err(|_| CoreError::Validation {
            field: "act".into(),
            detail: "an act is named by a uuid".into(),
        })
}
