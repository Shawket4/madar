//! Ack folding (OFFLINE_B_DESIGN §5): the server's answer to a sent op becomes
//! the row, in the same transaction that marks the op acked.
//!
//! `/sync/replay` answers with the live route's body — the created or changed
//! entity — so the device knows the server's version the moment the op lands,
//! without waiting for the next pull. The row is flagged `acked` until the feed
//! shows it (a snapshot that started before the ack cannot delete it).
//!
//! When there is no body (an idempotent 409/404 ack, an old server, a body this
//! build cannot read), the row simply stays as the device wrote it, flagged
//! `acked`, and the scheduler's post-ack pull brings the server version. The row
//! never disappears.

use rusqlite::{params, Connection};
use serde_json::{json, Value};

use super::report::Method;
use super::{s, stored, write_row, Origin, T_CASH, T_ORDER, T_PAYOUT, T_REFUND, T_TILL};
use crate::error::CoreResult;
use crate::store::OutboxItem;

/// Flag a row acknowledged without changing its data.
fn mark_acked(conn: &Connection, ty: &str, key: &str) -> CoreResult<()> {
    let (table, kcol) = super::table_of(ty).unwrap();
    conn.execute(
        &format!("UPDATE {table} SET acked=1, local_updated_at=?1 WHERE {kcol}=?2 AND srv_seq=0"),
        params![super::now_ms(), key],
    )?;
    let parts = super::siblings(conn, ty, key)?;
    for (ty, key) in &parts {
        let (table, kcol) = super::table_of(ty).unwrap();
        conn.execute(
            &format!("UPDATE {table} SET acked=1, local_updated_at=?1 WHERE {kcol}=?2 AND srv_seq=0"),
            params![super::now_ms(), key],
        )?;
    }
    told_first(conn, ty, key)?;
    for (ty, key) in &parts {
        told_first(conn, ty, key)?;
    }
    Ok(())
}

/// The feed brought this row before the op that made it was answered (the first
/// answer was lost): the server's version was kept aside while the op was live
/// ([`super::shadow`]), and nothing brings it again. It is the row from now on;
/// left aside, the row had no id of the server's and said "waiting to be sent"
/// for good. Only a row the server has not named before, so what was kept aside
/// is never older than the act; a sale that stands otherwise here (voided
/// since) waits for the feed, which has that still to say.
fn told_first(conn: &Connection, ty: &str, key: &str) -> CoreResult<()> {
    let (table, kcol) = super::table_of(ty).unwrap();
    if ty == T_TILL || super::is_protected(conn, ty, key)? {
        return Ok(());
    }
    let unnamed = format!(
        "SELECT 1 FROM {table} WHERE {kcol}=?1 AND origin='local' AND srv_seq>0 AND server_id IS NULL"
    );
    if !conn.prepare_cached(&unnamed)?.exists([key])? {
        return Ok(());
    }
    let Some((server, p)) = stored(conn, ty, key)?.and_then(|p| Some((p.srv_raw.clone()?, p))) else {
        return Ok(());
    };
    if ty != T_ORDER || s(&server, "status") == s(&p.raw, "status") {
        write_row(conn, ty, key, &server, Origin::Feed(p.srv_seq), None)?;
    }
    Ok(())
}

/// Queue row `seq` is booked and nobody answers it here: what the feed kept
/// aside of its rows is them from now on.
pub(crate) fn booked(conn: &Connection, seq: i64) -> CoreResult<()> {
    let (ty, key): (Option<String>, Option<String>) = conn
        .prepare_cached("SELECT entity_type, entity_id FROM outbox WHERE seq=?1")?
        .query_row([seq], |r| Ok((r.get(0)?, r.get(1)?)))?;
    let (Some(ty), Some(key)) = (ty, key) else {
        return Ok(());
    };
    if super::table_of(&ty).is_none() {
        return Ok(());
    }
    told_first(conn, &ty, &key)?;
    for (ty, key) in super::siblings(conn, &ty, &key)? {
        told_first(conn, ty, &key)?;
    }
    Ok(())
}

/// By `server_id`, which every table has an index of: the sales the server has
/// named, all but today's, are not read.
pub(crate) fn told_first_rows(ty: &str) -> String {
    let (table, kcol) = super::table_of(ty).unwrap();
    format!(
        "SELECT {kcol} FROM {table} WHERE server_id IS NULL AND origin='local' AND srv_seq>0 AND srv_raw IS NOT NULL"
    )
}

/// [`told_first`] for every row, when the app starts: an older till settled the
/// queue row and left the server's version aside. Each row by itself: one that
/// fails stays as it was and the others go on. Returns how many were put in
/// place and how many were left.
pub(crate) fn settle_told(conn: &Connection) -> CoreResult<(usize, usize)> {
    let (mut done, mut left) = (0, 0);
    conn.execute_batch("SAVEPOINT bills")?;
    if join_bills(conn).is_err() {
        conn.execute_batch("ROLLBACK TO bills")?;
    }
    conn.execute_batch("RELEASE bills")?;
    // A part of an act by several ways that an older till counted twice.
    conn.execute_batch("SAVEPOINT acts")?;
    if super::local::acts_settled(conn, false).is_err() {
        conn.execute_batch("ROLLBACK TO acts")?;
    }
    conn.execute_batch("RELEASE acts")?;
    // Money given back that an older till counted as cash and as a refund.
    let _ = conn.execute(
        "DELETE FROM ledger_cash WHERE srv_seq=0 AND server_id IS NULL
            AND EXISTS (SELECT 1 FROM ledger_refunds r WHERE r.rkey=ledger_cash.ckey
                         AND (r.srv_seq>0 OR r.server_id IS NOT NULL))",
        [],
    );
    for ty in [T_ORDER, T_CASH, T_REFUND, T_PAYOUT] {
        let keys = conn
            .prepare(&told_first_rows(ty))?
            .query_map([], |r| r.get::<_, String>(0))?
            .collect::<Result<Vec<_>, _>>()?;
        for key in &keys {
            conn.execute_batch("SAVEPOINT told")?;
            let named = told_first(conn, ty, key).and_then(|()| {
                let (table, kcol) = super::table_of(ty).unwrap();
                Ok(conn.query_row(
                    &format!("SELECT server_id IS NOT NULL FROM {table} WHERE {kcol}=?1"),
                    [key],
                    |r| r.get::<_, bool>(0),
                )?)
            });
            if matches!(named, Ok(true)) {
                done += 1;
            } else {
                left += 1;
                conn.execute_batch("ROLLBACK TO told")?;
            }
            conn.execute_batch("RELEASE told")?;
        }
    }
    Ok((done, left))
}

/// A bill paid with a main device in the shop was kept twice by the version
/// before: under this device's id of it, and as the server's sale beside it.
fn join_bills(conn: &Connection) -> CoreResult<()> {
    let twice = conn
        .prepare(
            "SELECT theirs.raw, theirs.okey FROM ledger_orders mine CROSS JOIN ledger_orders theirs
              WHERE mine.server_id IS NULL AND mine.origin='local' AND theirs.till_id=mine.till_id
                AND theirs.server_id IS NOT NULL AND json_extract(theirs.raw,'$.open_ticket_key')=mine.okey",
        )?
        .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
        .collect::<Result<Vec<_>, _>>()?;
    for (raw, okey) in twice {
        let key = super::resolve_key(conn, T_ORDER, &serde_json::from_str(&raw)?, &okey)?;
        super::local::reapply_pending(conn, T_ORDER, &key)?;
    }
    Ok(())
}

/// The sale `order_id` as the server says it stands now, unless an act on it
/// still waits here.
fn put_order_status(
    conn: &Connection,
    order_id: &str,
    f: impl FnOnce(&mut Value),
) -> CoreResult<()> {
    let Some(okey) = super::order_key_for(conn, order_id)? else {
        return Ok(());
    };
    if super::is_protected(conn, T_ORDER, &okey)? {
        return Ok(());
    }
    if let Some(p) = stored(conn, T_ORDER, &okey)? {
        let mut raw = p.raw.clone();
        f(&mut raw);
        write_row(conn, T_ORDER, &okey, &raw, Origin::Ack, None)?;
    }
    Ok(())
}

/// What the server booked of a void by line. It is not always what this device
/// did: a plain one is an ordinary void, with no rows; units another till had
/// taken already are not on it, and the money of those is a pay-out that the
/// feed brings.
fn fold_void_lines(
    conn: &Connection,
    act: &str,
    payload: &str,
    b: &Value,
    methods: &[Method],
) -> CoreResult<()> {
    let head = stored(conn, T_REFUND, act)?;
    // Told by the feed already.
    if head.as_ref().is_some_and(|h| h.srv_seq > 0) {
        return mark_acked(conn, T_REFUND, act);
    }
    for (ty, key) in super::siblings(conn, T_REFUND, act)? {
        // One the feed has named already stays: nothing brings it again.
        if super::stored_meta(conn, ty, &key)?.is_some_and(|m| m.srv_seq > 0) {
            told_first(conn, ty, &key)?;
            continue;
        }
        super::delete_row(conn, ty, &key)?;
    }
    let order_id = s(b, "order_id").unwrap_or("");
    let status = s(b, "order_status").unwrap_or("completed");
    let legs = b.get("legs").and_then(Value::as_array).cloned();
    let legs = legs.unwrap_or_default();
    let none = |k: &str| b.get(k).and_then(Value::as_array).is_none_or(Vec::is_empty);
    if status == "voided" || (none("legs") && none("lines")) {
        super::delete_row(conn, T_REFUND, act)?;
    } else if let Some(head) = &head {
        let mut base = head.raw.clone();
        if let Value::Object(m) = &mut base {
            for k in ["id", "client_ref", "tip_amount", "lines"] {
                m.remove(k);
            }
        }
        let okey = super::order_key_for(conn, order_id)?;
        let sale = match okey {
            Some(okey) => stored(conn, T_ORDER, &okey)?.map(|p| p.raw),
            None => None,
        }
        .unwrap_or_default();
        let own = s(&sale, "payment_method").unwrap_or("");
        let went: Vec<crate::giveback::MoneyLeg> = legs
            .iter()
            .map(|l| crate::giveback::MoneyLeg {
                method: s(l, "method").unwrap_or("").to_string(),
                amount_minor: super::i(l, "amount"),
            })
            .collect();
        let cash = |name: &str| {
            legs.iter()
                .find(|l| s(l, "method") == Some(name))
                .and_then(|l| super::b(l, "is_cash"))
                .unwrap_or_else(|| is_cash_named(methods, name))
        };
        let rows = crate::giveback::act_rows(
            &crate::giveback::ActRow {
                base,
                act,
                legs: &went,
                tip: (
                    super::i(b, "tip_amount"),
                    s(&sale, "tip_payment_method").unwrap_or(own),
                ),
                lines: b.get("lines").cloned().unwrap_or_else(|| json!([])),
            },
            &cash,
            s(&head.raw, "method").unwrap_or(own),
        );
        for mut row in rows {
            let key = crate::giveback::row_key(T_REFUND, act, &row);
            // The act's name is no id of a row of the server's.
            if let Value::Object(m) = &mut row {
                m.remove("id");
            }
            if !super::local::told_way(conn, T_REFUND, act, s(&row, "method").unwrap_or(""))? {
                write_row(conn, T_REFUND, &key, &row, Origin::Ack, None)?;
            }
        }
    }
    let request: Value = serde_json::from_str::<Value>(payload)
        .ok()
        .and_then(|p| p.get("request").cloned())
        .unwrap_or_default();
    let all = super::b(b, "all_voided") == Some(true);
    put_order_status(conn, order_id, |raw| {
        raw["status"] = json!(status);
        if status == "voided" {
            for (to, from) in [
                ("voided_at", "voided_at"),
                ("void_reason", "reason"),
                ("void_note", "note"),
            ] {
                raw[to] = request.get(from).cloned().unwrap_or_default();
            }
        } else if all {
            raw["all_voided_at"] = request.get("voided_at").cloned().unwrap_or_default();
        }
    })
}

fn is_cash_named(methods: &[Method], name: &str) -> bool {
    methods
        .iter()
        .find(|m| m.name == name)
        .map(|m| m.is_cash)
        .unwrap_or(name == "cash")
}

/// The legs of `body` with `is_cash`: the server snapshots it but the order
/// response does not carry it, so take it from the device's own leg at the same
/// position (same method) — resolved from the catalogue at the sale — else from
/// the catalogue now.
fn legs_with_cash(body: &Value, local: Option<&Value>, methods: &[Method]) -> Value {
    let local_legs = local
        .and_then(|l| l.get("payment_legs"))
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    let legs: Vec<Value> = body
        .get("payment_legs")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .enumerate()
        .map(|(n, mut leg)| {
            if leg.get("is_cash").map(Value::is_null).unwrap_or(true) {
                let method = s(&leg, "method").unwrap_or("").to_string();
                let cash = local_legs
                    .get(n)
                    .filter(|l| s(l, "method") == Some(method.as_str()))
                    .and_then(|l| l.get("is_cash").and_then(Value::as_bool))
                    .unwrap_or_else(|| is_cash_named(methods, &method));
                leg["is_cash"] = json!(cash);
            }
            leg
        })
        .collect();
    Value::Array(legs)
}

fn merged(base: Option<&Value>, body: &Value) -> Value {
    let mut out = base.cloned().unwrap_or_else(|| json!({}));
    if let (Value::Object(o), Value::Object(b)) = (&mut out, body) {
        for (k, v) in b {
            o.insert(k.clone(), v.clone());
        }
    }
    out
}

/// The figures the server leaves out of a closed till for a person the shop
/// hides them from (`till_close_report`, owner 2026-12-29).
const HIDDEN_FIGURES: [&str; 4] = [
    "closing_cash_system",
    "cash_discrepancy",
    "reconciliation_status",
    "disagreement_count",
];

/// A closed till's row without its expected cash: every close books it, so the
/// server kept it from whoever asked (or never knew it, on a very old till).
pub(crate) fn figures_missing(till: &Value) -> bool {
    s(till, "status").is_some_and(|st| st != "open")
        && till
            .get("closing_cash_system")
            .map(Value::is_null)
            .unwrap_or(true)
}

/// `row` with the closed till's figures `from` holds.
pub(crate) fn with_figures(mut row: Value, from: &Value) -> Value {
    for k in HIDDEN_FIGURES {
        if let Some(v) = from.get(k) {
            row[k] = v.clone();
        }
    }
    row
}

/// The server's till over the one held here. Figures it kept from the person
/// who sent the op are no news about the till: the ones the feed already
/// brought stay, for whoever at this device may see them.
fn merged_till(prev: Option<&super::Stored>, body: &Value) -> Value {
    let row = merged(prev.map(|p| &p.raw), body);
    if !figures_missing(&row) {
        return row;
    }
    let held = prev.and_then(|p| {
        [p.srv_raw.as_ref(), Some(&p.raw)]
            .into_iter()
            .flatten()
            .find(|v| s(v, "status").is_some_and(|st| st != "open") && !figures_missing(v))
    });
    match held {
        Some(h) => with_figures(row, h),
        None => row,
    }
}

/// A sale's full record, kept for detail and reprint.
pub(crate) fn put_order_detail(conn: &Connection, order_id: &str, full: &Value) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO order_details(order_id, raw, fetched_at) VALUES(?1, ?2, ?3)
         ON CONFLICT(order_id) DO UPDATE SET raw=excluded.raw, fetched_at=excluded.fetched_at",
        params![order_id, full.to_string(), super::now_ms()],
    )?;
    Ok(())
}

fn fold_order_body(
    conn: &Connection,
    key: &str,
    body: &Value,
    methods: &[Method],
) -> CoreResult<()> {
    let prev = stored(conn, T_ORDER, key)?;
    let mut row = merged(prev.as_ref().map(|p| &p.raw), body);
    row["idempotency_key"] = json!(key);
    row["payment_legs"] = legs_with_cash(body, prev.as_ref().map(|p| &p.raw), methods);
    if row.get("tip_is_cash").map(Value::is_null).unwrap_or(true)
        && super::i(&row, "tip_amount") > 0
    {
        let local_tip = prev
            .as_ref()
            .and_then(|p| p.raw.get("tip_is_cash"))
            .and_then(Value::as_bool);
        let method = s(&row, "tip_payment_method")
            .or(s(&row, "payment_method"))
            .unwrap_or("")
            .to_string();
        row["tip_is_cash"] = json!(local_tip.unwrap_or_else(|| is_cash_named(methods, &method)));
    }
    // The create response's legs are written just after its row: an empty list
    // in the body is not "no tender" — keep the device's legs.
    if row["payment_legs"]
        .as_array()
        .map(Vec::is_empty)
        .unwrap_or(true)
    {
        if let Some(l) = prev.as_ref().and_then(|p| p.raw.get("payment_legs")) {
            row["payment_legs"] = l.clone();
        }
    }
    if let Some(id) = s(body, "id") {
        if body.get("items").map(Value::is_array).unwrap_or(false) {
            put_order_detail(conn, id, body)?;
        }
    }
    write_row(conn, T_ORDER, key, &row, Origin::Ack, None)?;
    // Another op still holding the sale (a void queued behind its create) keeps
    // its effect on top of the server's answer.
    super::local::reapply_pending(conn, T_ORDER, key)?;
    Ok(())
}

/// Fold one acknowledged op. `body` is the replay response when there was one.
pub(crate) fn fold(
    conn: &Connection,
    item: &OutboxItem,
    body: Option<&Value>,
    methods: &[Method],
) -> CoreResult<Vec<&'static str>> {
    use crate::changes as c;
    let ty = item.entity_type.as_deref().unwrap_or("");
    let key = item.entity_id.clone();
    let mut touched = vec![c::OUTBOX];
    // A void by line relayed for another till is answered as this one's own.
    let mirrored = item.op_type == "lan_mirror" && ty == T_REFUND;
    if item.op_type == crate::giveback::VOID_LINES
        || (mirrored && crate::giveback::op_of(&item.payload) == crate::giveback::VOID_LINES)
    {
        if let (Some(act), Some(b)) = (&key, body.filter(|b| s(b, "act_id").is_some())) {
            fold_void_lines(conn, act, &item.payload, b, methods)?;
            touched.extend([c::REFUNDS, c::ORDERS, c::TILLS, c::CUSTOMERS]);
            return Ok(touched);
        }
    }
    match (item.op_type.as_str(), body) {
        ("create_order", Some(b)) if s(b, "id").is_some() => {
            let key = key.unwrap_or_else(|| item.id.clone());
            fold_order_body(conn, &key, b, methods)?;
            touched.extend([c::ORDERS, c::TILLS]);
        }
        ("settle_open_ticket", Some(b)) if s(b, "id").is_some() => {
            // The paid order the settle produced, keyed by its ticket (the
            // server's idempotency key for it), on the till at once.
            let key = key
                .or_else(|| s(b, "open_ticket_id").map(str::to_string))
                .unwrap_or_else(|| s(b, "id").unwrap().to_string());
            fold_order_body(conn, &key, b, methods)?;
            touched.extend([c::ORDERS, c::TILLS, c::OPEN_TICKETS]);
        }
        ("void_order", Some(b)) if s(b, "id").is_some() => {
            if let Some(key) = key.or_else(|| {
                super::order_key_for(conn, s(b, "id").unwrap())
                    .ok()
                    .flatten()
            }) {
                fold_order_body(conn, &key, b, methods)?;
            }
            touched.extend([c::ORDERS, c::TILLS]);
        }
        ("refund_order" | crate::giveback::REFUND_SPLIT, Some(b)) if s(b, "id").is_some() => {
            let key = key
                .or_else(|| super::key_of(T_REFUND, b))
                .unwrap_or_default();
            let prev = stored(conn, T_REFUND, &key)?;
            let row = merged(prev.as_ref().map(|p| &p.raw), b);
            write_row(conn, T_REFUND, &key, &row, Origin::Ack, None)?;
            if super::refund_took_cashs_place(conn, &key)? {
                touched.push(c::CASH_MOVEMENTS);
            }
            // The other ways it went by are booked with it.
            mark_acked(conn, T_REFUND, &key)?;
            // Where the sale now stands (`refunded` once fully returned).
            if let (Some(status), Some(order_id)) = (s(b, "order_status"), s(b, "order_id")) {
                put_order_status(conn, order_id, |raw| raw["status"] = json!(status))?;
            }
            touched.extend([c::REFUNDS, c::ORDERS, c::TILLS]);
        }
        // No refund of the sale: what a voided sale still held, that another till
        // gave back first, or one by several ways that was more than was left.
        // It is a pay-out by a name of its own, which the feed brings.
        ("refund_order" | crate::giveback::REFUND_SPLIT, Some(b))
            if b["ok"] == true
                && ty == T_REFUND
                && super::local::is_apart(conn, item, key.as_deref())? =>
        {
            super::local::refund_went_apart(conn, key.as_deref().unwrap_or_default())?;
            touched.extend([c::REFUNDS, c::CASH_MOVEMENTS, c::ORDERS, c::TILLS]);
        }
        // Not a refund of the sale: it was more than the sale had left. Cash
        // given is a cash movement, which the feed brings; of another way the
        // server keeps a record and no row.
        ("refund_order", Some(b)) if b["ok"] == true && ty == T_REFUND => {
            let key = key.unwrap_or_default();
            if let Some(refund) = stored(conn, T_REFUND, &key)? {
                if refund.raw["is_cash"] == true && stored(conn, T_CASH, &key)?.is_none() {
                    let r = &refund.raw;
                    let row = json!({
                        "id": key, "client_ref": key, "till_id": r["till_id"],
                        "amount": -super::i(r, "amount"), "kind": "pay_out", "note": r["note"],
                        "moved_by_name": r["issued_by_name"], "created_at": r["issued_at"],
                    });
                    write_row(conn, T_CASH, &key, &row, Origin::Ack, None)?;
                }
                super::cash_took_refunds_place(conn, &key)?;
            }
            touched.extend([c::REFUNDS, c::CASH_MOVEMENTS, c::ORDERS, c::TILLS]);
        }
        ("attach_customer", Some(b)) if b.get("customer_id").is_some() => {
            // The server answered with who the sale is for now. The sale's row
            // says so at once, rather than showing the settle's own customer
            // until the next pull brings the order down again.
            let okey = match key {
                Some(k) => super::order_key_for(conn, &k)?.or(Some(k)),
                None => None,
            };
            if let Some(okey) = okey {
                if !super::is_protected(conn, T_ORDER, &okey)? {
                    if let Some(p) = stored(conn, T_ORDER, &okey)? {
                        let mut raw = p.raw.clone();
                        raw["customer_id"] = b["customer_id"].clone();
                        write_row(conn, T_ORDER, &okey, &raw, Origin::Ack, None)?;
                    }
                }
            }
            touched.push(c::ORDERS);
        }
        ("cash_movement", Some(b)) if s(b, "id").is_some() => {
            let key = key.or_else(|| super::key_of(T_CASH, b)).unwrap_or_default();
            let prev = stored(conn, T_CASH, &key)?;
            let row = merged(prev.as_ref().map(|p| &p.raw), b);
            write_row(conn, T_CASH, &key, &row, Origin::Ack, None)?;
            touched.extend([c::CASH_MOVEMENTS, c::TILLS]);
        }
        ("open_till" | "open_shift", Some(b)) if s(b, "id").is_some() => {
            let id = s(b, "id").unwrap().to_string();
            let prev = stored(conn, T_TILL, &id)?;
            let mut row = merged_till(prev.as_ref(), b);
            // An old server answers `open_shift` with the legacy shape.
            if row.get("verification").map(Value::is_null).unwrap_or(true) {
                if let Some(v) = prev
                    .as_ref()
                    .and_then(|p| p.raw.get("verification"))
                    .cloned()
                {
                    row["verification"] = v;
                }
            }
            write_row(conn, T_TILL, &id, &row, Origin::Ack, None)?;
            // A close queued behind this open keeps the till closed here.
            super::local::reapply_pending(conn, T_TILL, &id)?;
            touched.push(c::TILLS);
        }
        ("close_till" | "close_shift", Some(b)) => {
            let till = b.get("till").or_else(|| b.get("shift")).cloned();
            if let Some(t) = till.filter(|t| s(t, "id").is_some()) {
                let id = s(&t, "id").unwrap().to_string();
                let prev = stored(conn, T_TILL, &id)?;
                let row = merged_till(prev.as_ref(), &t);
                write_row(conn, T_TILL, &id, &row, Origin::Ack, None)?;
            }
            touched.push(c::TILLS);
        }
        // A customer's add or edit is folded by the drain itself, with the
        // answer's feed horizon (`customer_sync::acked`).
        ("create_customer" | "update_customer", _) => {}
        ("lan_mirror", _) if ty == crate::customer_sync::TYPE => {}
        (_, _) => {
            if let Some(key) = key.as_deref() {
                if !ty.is_empty() && super::is_ledger_type(ty) {
                    mark_acked(conn, ty, key)?;
                    touched.extend(crate::changes::tables_for_op(&item.op_type));
                }
            }
        }
    }
    Ok(touched)
}
