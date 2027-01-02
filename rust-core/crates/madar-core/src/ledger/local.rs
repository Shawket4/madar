//! The write path's ledger half (OFFLINE_B_DESIGN §5): the local row a
//! mutation writes, in the SAME transaction as its outbox op. A crash between
//! "the sale is in the queue" and "the sale is on the screen" is therefore
//! impossible — both commit or neither does.
//!
//! Local rows are written in the changefeed's projection shape, so every read
//! (history, drawer, Z report) handles a queued sale and a synced one with the
//! same code.

use crate::time_compat::OwnOffset;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

use super::report::Method;
use super::{s, stored, write_row, Origin, T_CASH, T_ORDER, T_PAYOUT, T_REFUND, T_TILL};
use crate::checkout::CheckoutCommand;
use crate::error::{CoreError, CoreResult};
use crate::store::{enqueue_on, NewOutboxOp};

/// The server's `is_cash_of`: the org method of that NAME decides; a name the
/// catalogue does not know is cash only when it is literally `cash`.
pub(crate) fn is_cash_of(methods: &[Method], name: &str) -> bool {
    methods
        .iter()
        .find(|m| m.name == name)
        .map(|m| m.is_cash)
        .unwrap_or(name == "cash")
}

fn flat<T: Clone>(o: &Option<Option<T>>) -> Option<T> {
    o.clone().flatten()
}

/// Who rang a sale, for its local row.
pub(crate) struct Ringer<'a> {
    pub teller_id: &'a str,
    pub teller_name: &'a str,
    /// Who was picked as serving (`sold_by`) and their name, on a branch that
    /// asks; the row then names them the way the feed will (`sold_by`,
    /// `sold_by_name`), so history, LAN peers and the local Z see it at once.
    pub sold_by: Option<&'a str>,
    pub sold_by_name: Option<&'a str>,
}

impl Ringer<'_> {
    /// The picked person's two keys, only when someone was picked: a row with
    /// nobody picked keeps exactly the keys it always had.
    fn stamp(&self, row: &mut Value) {
        if let (Some(id), Some(obj)) = (self.sold_by.filter(|s| !s.is_empty()), row.as_object_mut())
        {
            obj.insert("sold_by".into(), id.into());
            obj.insert(
                "sold_by_name".into(),
                self.sold_by_name.filter(|n| !n.is_empty()).into(),
            );
        }
    }
}

/// A queued sale as the changefeed will later project it. `is_cash` is resolved
/// NOW, from the catalogue at the moment of the sale, exactly as the server
/// snapshots it on insert — so the drawer never depends on a later catalogue.
pub(crate) fn order_json(
    cmd: &CheckoutCommand,
    okey: &str,
    who: &Ringer<'_>,
    methods: &[Method],
) -> Value {
    let r = &cmd.request;
    let total = flat(&r.total_amount).unwrap_or(0);
    let legs: Vec<Value> = match flat(&r.payment_splits) {
        Some(splits) => splits
            .iter()
            .map(|l| json!({ "method": l.method, "amount": l.amount, "is_cash": is_cash_of(methods, &l.method) }))
            .collect(),
        None => vec![json!({ "method": r.payment_method, "amount": total, "is_cash": is_cash_of(methods, &r.payment_method) })],
    };
    let tip = flat(&r.tip_amount).unwrap_or(0);
    let tip_method = flat(&r.tip_payment_method);
    let tip_is_cash =
        (tip > 0).then(|| is_cash_of(methods, tip_method.as_deref().unwrap_or(&r.payment_method)));
    let (order_number, device_code, display) = match &cmd.device {
        Some(d) => (
            Some(d.order_number),
            Some(d.device_code.clone()),
            crate::checkout::display_number(&d.device_code, d.order_number),
        ),
        None => (flat(&r.order_number).map(i64::from), None, String::new()),
    };
    let mut row = json!({
        "id": okey,
        "idempotency_key": okey,
        "branch_id": r.branch_id,
        "till_id": r.till_id,
        "shift_id": r.till_id,
        "teller_id": who.teller_id,
        "teller_name": who.teller_name,
        "order_number": order_number,
        "device_code": device_code,
        "display_number": display,
        "verification": cmd.device.as_ref().map(|d| d.verification.clone()),
        "order_ref": flat(&r.order_ref),
        // A counter sale (a dine-in bill settles through a ticket, a different op).
        "status": "completed",
        "order_type": "takeaway",
        "subtotal": flat(&r.subtotal).unwrap_or(0),
        "discount_type": flat(&r.discount_type),
        "discount_amount": flat(&r.discount_amount).unwrap_or(0),
        "discount_id": flat(&r.discount_id),
        "discount_kind": flat(&r.discount_kind),
        "discount_percent_bps": flat(&r.discount_percent_bps),
        "discount_applied_by": flat(&r.discount_applied_by),
        "discount_approval_id": flat(&r.discount_approval_id),
        "tax_amount": flat(&r.tax_amount).unwrap_or(0),
        "service_charge_amount": 0,
        "delivery_fee": 0,
        "total_amount": total,
        "amount_tendered": flat(&r.amount_tendered),
        "change_given": flat(&r.change_given),
        "tip_amount": tip,
        "tip_payment_method": tip_method,
        "tip_is_cash": tip_is_cash,
        "payment_method": r.payment_method,
        "payment_legs": legs,
        "customer_name": flat(&r.customer_name),
        "customer_id": flat(&r.customer_id),
        "notes": flat(&r.notes),
        "price_flagged": false,
        "created_at": flat(&r.created_at).map(|d| d.rfc3339_own()),
        "items": [],
        // The lines as rung (ids, size, add-ons), until the feed's named
        // `items` supersede them: see [`LOCAL_ITEMS`].
        LOCAL_ITEMS: serde_json::to_value(&r.items).unwrap_or(Value::Null),
    });
    who.stamp(&mut row);
    row
}

/// Where a queued sale keeps its lines AS RUNG: the command's items (menu item
/// id, size, add-on ids, optional field ids), with no names. `items` stays
/// empty for the reason [`LOCAL_RECEIPT`] gives; this is only what this device
/// sold, read by the item sheet's "Last: …" chip (`last_config.rs`) so the sale
/// just rung counts before it acks. Local-only, like the receipt stash.
pub(crate) const LOCAL_ITEMS: &str = "local_items";

/// Where a queued sale keeps the receipt it printed, on its own ledger row.
///
/// A sale rung offline cannot be projected back into an `OrderFull`: the
/// outbox command carries `menu_item_id` and a price, but no item NAME — the
/// server names the lines — so `order_json` writes `"items": []` and the
/// receipt could not be rebuilt from the row. Previewing one therefore fell
/// through to the network and failed with "this sale is not on this device
/// yet", which is how a till lost the ability to look at a receipt it had just
/// printed.
///
/// So the `ReceiptView` the printer was handed rides along with the row.
/// It is not a cache of anything on the server: it is THIS device's own record
/// of what it put on paper, and it is what makes a re-preview byte-identical to
/// the print. The moment the sale acks, the server's record supersedes it and
/// every read resolves through `order_full` as before.
pub(crate) const LOCAL_RECEIPT: &str = "local_receipt";

/// Attach the printed receipt to a queued sale's row (see [`LOCAL_RECEIPT`]).
/// An extra key is safe: the row is local-only — the outbox carries the command
/// — and the generated models ignore fields they do not know.
pub(crate) fn stash_receipt(row: &mut Value, receipt: &crate::checkout::ReceiptView) {
    if let Ok(v) = serde_json::to_value(receipt) {
        row[LOCAL_RECEIPT] = v;
    }
}

/// The receipt a queued sale printed, by client key or server id. `None` once
/// the sale has synced (the server's record answers instead) or for a sale this
/// device never rang.
pub(crate) fn queued_receipt(
    store: &crate::store::Store,
    order_id: &str,
) -> CoreResult<Option<crate::checkout::ReceiptView>> {
    let raw: Option<String> = store.with_conn(|c| {
        Ok(c.query_row(
            "SELECT raw FROM ledger_orders WHERE server_id=?1 OR okey=?1 LIMIT 1",
            [order_id],
            |r| r.get(0),
        )
        .optional()?)
    })?;
    let Some(raw) = raw else { return Ok(None) };
    let v: Value = serde_json::from_str(&raw).unwrap_or(Value::Null);
    let Some(stashed) = v.get(LOCAL_RECEIPT) else {
        return Ok(None);
    };
    let Ok(mut receipt) = serde_json::from_value::<crate::checkout::ReceiptView>(stashed.clone())
    else {
        return Ok(None);
    };
    // The stash is frozen at the moment of printing; the ROW keeps moving. A
    // sale voided after it was rung must preview with its VOIDED stamp, or the
    // preview would quietly disagree with the history beside it.
    if v.get("status").and_then(Value::as_str) == Some("voided") {
        receipt.is_voided = true;
    }
    Ok(Some(receipt))
}

/// Queue an act that moved money. The queue keeps the first of two rows with one
/// id and says nothing, so the same act pressed or written twice is done once;
/// another act under that id would be lost with its money gone, and is refused
/// here instead. A copy of a peer's act is the peer's to send.
fn queue_money(tx: &Connection, op: &NewOutboxOp) -> CoreResult<i64> {
    if op.op_type != "lan_mirror" {
        let kept: Option<(String, String)> = tx
            .query_row(
                "SELECT op_type, payload FROM outbox WHERE id=?1 AND status<>'dead'",
                [&op.id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        if let Some((op_type, payload)) = kept {
            let judged = if op_type == "settle_open_ticket" {
                // By what the guest handed over, before it comes here
                // (`refuse_second_payment`); with a main device by its own id.
                let id = |p: &str| {
                    serde_json::from_str::<Value>(p)
                        .map_or(Value::Null, |v| v["payment_id"].clone())
                };
                let (first, now) = (id(&payload), id(&op.payload));
                first == now || first.is_null() || now.is_null()
            } else {
                money_of(&op_type, &payload) == money_of(&op_type, &op.payload)
            };
            if op_type != op.op_type || !judged {
                return Err(CoreError::Validation {
                    field: ACT_DIFFERS.into(),
                    detail: crate::i18n::tr("en", "giveback.done_otherwise"),
                });
            }
        }
    }
    Ok(enqueue_on(tx, op)?)
}

/// The field of the error [`queue_money`] refuses with; whoever shows it says it
/// in the person's language (`MadarCore::act_in_words`).
pub(crate) const ACT_DIFFERS: &str = "act";

/// What makes a queued act the act it is: the money, and what it is for. Not its
/// time, its note or who approved it, which a second press has anew. Only a void
/// of a whole sale has its time in it: its row is named after the sale, so two
/// voids are told apart by nothing else.
fn money_of(op_type: &str, payload: &str) -> Value {
    let p: Value = serde_json::from_str(payload).unwrap_or(Value::Null);
    let r = &p["request"];
    json!([
        p["amount"],
        p["payment_id"],
        r["amount"],
        r["method"],
        r["legs"],
        r["payment_method"],
        r["payment_splits"],
        r["total_amount"],
        r["tip_amount"],
        r["corrects_id"],
        if op_type == "void_order" {
            r["voided_at"].clone()
        } else {
            Value::Null
        },
    ])
}

/// Queue a sale: the outbox op and its local row, one transaction. A bill
/// charged again after the server refused its payment is the new payment, here
/// as in the queue ([`enqueue_on`]); a row the server has is left to it.
pub(crate) fn commit_order(tx: &Connection, op: &NewOutboxOp, row: &Value) -> CoreResult<i64> {
    let again: bool = tx.query_row(
        "SELECT EXISTS(SELECT 1 FROM outbox WHERE id=?1 AND status='dead')",
        [&op.id],
        |r| r.get(0),
    )?;
    let seq = queue_money(tx, op)?;
    let key = op.entity_id.as_deref().expect("create_order names its row");
    // A bill by the name its own till gave it, heard of after its sale came by
    // the server's.
    if let Some(there) = super::order_key_for(tx, key)?.filter(|k| k != key) {
        tx.execute(
            "UPDATE outbox SET entity_id=?1 WHERE seq=?2",
            params![there, seq],
        )?;
        return Ok(seq);
    }
    if stored(tx, T_ORDER, key)?.is_none_or(|s| again && s.origin == "local" && !s.acked) {
        write_row(tx, T_ORDER, key, row, Origin::Local, None)?;
    }
    Ok(seq)
}

/// A row's JSON as this device holds it (local state wins), by key.
pub(crate) fn stored_raw(conn: &Connection, ty: &str, key: &str) -> CoreResult<Option<Value>> {
    Ok(stored(conn, ty, key)?.map(|s| s.raw))
}

/// Change a row in place for a local op, keeping its origin, seq and ack, and
/// remembering the server version it had (the first local change of a server
/// row copies it to `srv_raw`, so a discarded op can put it back).
pub(crate) fn modify(
    conn: &Connection,
    ty: &str,
    key: &str,
    f: impl FnOnce(&mut Value),
) -> CoreResult<bool> {
    let Some(prev) = stored(conn, ty, key)? else {
        return Ok(false);
    };
    let mut raw = prev.raw.clone();
    f(&mut raw);
    let srv = match (&prev.srv_raw, prev.origin.as_str()) {
        (Some(s), _) => Some(s.clone()),
        (None, "server") => Some(prev.raw.clone()),
        (None, _) => None,
    };
    let origin = match prev.origin.as_str() {
        "local" => Origin::Local,
        "peer" => Origin::Peer(
            super::stored_meta(conn, ty, key)?
                .and_then(|m| m.peer_seq)
                .unwrap_or(0),
        ),
        _ => Origin::Fetch,
    };
    let key = write_row(conn, ty, key, &raw, origin, srv.as_ref())?;
    // write_row(Fetch) would not touch acked/seq; restore the exact ack flag.
    let (table, kcol) = super::table_of(ty).unwrap();
    conn.execute(
        &format!("UPDATE {table} SET acked=?1 WHERE {kcol}=?2"),
        params![prev.acked as i64, key],
    )?;
    Ok(true)
}

fn void_fields(v: &mut Value, voided_at: &str, reason: &str, note: Option<&str>) {
    if let Value::Object(m) = v {
        m.insert("status".into(), json!("voided"));
        m.insert("voided_at".into(), json!(voided_at));
        m.insert("void_reason".into(), json!(reason));
        m.insert("void_note".into(), json!(note));
    }
}

/// A settled bill as its paid order, before the server has priced it: the bill
/// the cashier saw (`total`), the tender, keyed by the TICKET id — the server
/// uses the ticket id as the order's idempotency key, so the feed's row lands on
/// this one.
#[allow(clippy::too_many_arguments)]
/// A settle row's bill from a cached ticket's server `bill` JSON (or nothing),
/// with `total` as the drawer collected it. For paths that only hold the raw
/// ticket — a migrated or mirrored queued settle; a live settle prices the bill
/// through `bill_with_rewards` instead.
pub(crate) fn bill_from_json(bill: Option<&Value>, total: i64) -> crate::tickets::TicketBillView {
    let n = |k: &str| {
        bill.and_then(|b| b.get(k))
            .and_then(Value::as_i64)
            .unwrap_or(0)
    };
    let f = |k: &str| {
        bill.and_then(|b| b.get(k))
            .and_then(Value::as_f64)
            .unwrap_or(0.0)
    };
    let same = bill.and_then(|b| b.get("total")).and_then(Value::as_i64) == Some(total);
    crate::tickets::TicketBillView {
        subtotal_minor: if bill.is_some() { n("subtotal") } else { total },
        // A different total (split legs that disagree, a discount picked at
        // settle) cannot be broken down honestly; its parts stay at zero.
        discount_minor: if same { n("discount_amount") } else { 0 },
        service_charge_minor: if same { n("service_charge_amount") } else { 0 },
        tax_minor: if same { n("tax_amount") } else { 0 },
        total_minor: total,
        tax_rate: f("tax_rate"),
        service_charge_rate: f("service_charge_rate"),
        tax_inclusive: bill
            .and_then(|b| b.get("tax_inclusive"))
            .and_then(Value::as_bool)
            .unwrap_or(false),
        service_charge_taxable: bill
            .and_then(|b| b.get("service_charge_taxable"))
            .and_then(Value::as_bool)
            .unwrap_or(true),
        service_charge_waived_minor: 0,
    }
}

#[allow(
    clippy::too_many_arguments,
    reason = "every input of a settle, named; a struct would only rename them"
)]
pub(crate) fn settle_json(
    ticket_id: &str,
    branch_id: &str,
    till_id: &str,
    who: &Ringer<'_>,
    payment_method: &str,
    splits: &[(String, i64)],
    bill: &crate::tickets::TicketBillView,
    waived_by: Option<&str>,
    tip: i64,
    tip_method: Option<&str>,
    at: &str,
    methods: &[Method],
) -> Value {
    let total = bill.total_minor;
    let legs: Vec<Value> = if splits.is_empty() {
        vec![
            json!({ "method": payment_method, "amount": total, "is_cash": is_cash_of(methods, payment_method) }),
        ]
    } else {
        splits
            .iter()
            .map(|(m, a)| json!({ "method": m, "amount": a, "is_cash": is_cash_of(methods, m) }))
            .collect()
    };
    let mut row = json!({
        "id": ticket_id,
        "idempotency_key": ticket_id,
        "open_ticket_id": ticket_id,
        "branch_id": branch_id,
        "till_id": till_id,
        "shift_id": till_id,
        "teller_id": who.teller_id,
        "teller_name": who.teller_name,
        "status": "completed",
        "order_type": "dine_in",
        // The bill as the drawer collected it — tax and service charge
        // included — so the local Z has the same figures the server will book.
        "subtotal": bill.subtotal_minor,
        "discount_amount": bill.discount_minor,
        "service_charge_amount": bill.service_charge_minor,
        "tax_amount": bill.tax_minor,
        "tax_inclusive": bill.tax_inclusive,
        "tax_rate_applied": bill.tax_rate,
        "service_charge_rate_applied": if waived_by.is_some() { 0.0 } else { bill.service_charge_rate },
        "service_charge_taxable_applied": bill.service_charge_taxable,
        "service_charge_waived_by": waived_by,
        "service_charge_waived_at": waived_by.map(|_| at),
        "service_charge_waived_amount": bill.service_charge_waived_minor,
        "total_amount": total,
        "tip_amount": tip,
        "tip_payment_method": tip_method,
        "tip_is_cash": (tip > 0).then(|| is_cash_of(methods, tip_method.unwrap_or(payment_method))),
        "payment_method": payment_method,
        "payment_legs": legs,
        "price_flagged": false,
        "created_at": at,
        "items": [],
    });
    who.stamp(&mut row);
    row
}

/// Queue a void: the op, and the order row reading `voided` (when this device
/// holds the order).
pub(crate) fn commit_void(
    tx: &Connection,
    op: &NewOutboxOp,
    voided_at: &str,
    reason: &str,
    note: Option<&str>,
) -> CoreResult<i64> {
    let seq = queue_money(tx, op)?;
    if let Some(key) = op.entity_id.as_deref() {
        modify(tx, T_ORDER, key, |v| {
            void_fields(v, voided_at, reason, note)
        })?;
    }
    Ok(seq)
}

/// Queue a cash movement and its row.
pub(crate) fn commit_cash(tx: &Connection, op: &NewOutboxOp, row: &Value) -> CoreResult<i64> {
    let seq = queue_money(tx, op)?;
    let key = op
        .entity_id
        .as_deref()
        .expect("cash_movement names its row");
    if stored(tx, T_CASH, key)?.is_none() {
        write_row(tx, T_CASH, key, row, Origin::Local, None)?;
        super::refund_took_cashs_place(tx, key)?;
    }
    Ok(seq)
}

/// Cash movements the server makes of another act, shown at once; by the
/// server's own keys, so the feed's take their place.
pub(crate) fn write_moves(tx: &Connection, rows: &[Value]) -> CoreResult<()> {
    for row in rows {
        let Some(key) = super::key_of(T_CASH, row) else {
            continue;
        };
        if stored(tx, T_CASH, &key)?.is_none() {
            write_row(tx, T_CASH, &key, row, Origin::Local, None)?;
        }
    }
    Ok(())
}

/// The cash of a payment for a bill this till was paid for already (`row`: the
/// bill's sale as this payment would make it), as the server books it: into the
/// drawer, by the payment's own id. `None`: no cash.
pub(crate) fn extra_cash(row: &Value, payment: &str, locale: &str) -> Option<Value> {
    let legs = row["payment_legs"].as_array()?;
    let cash = legs.iter().filter(|l| l["is_cash"] == true);
    let mut amount: i64 = cash.filter_map(|l| l["amount"].as_i64()).sum();
    if row["tip_is_cash"] == true {
        amount += row["tip_amount"].as_i64().unwrap_or(0);
    }
    let bill = s(row, "order_ref").unwrap_or("-");
    let note = crate::i18n::tr(locale, "till.paid_twice").replace("{bill}", bill);
    (amount > 0).then(|| {
        json!({
            "id": payment, "client_ref": payment, "till_id": row["till_id"], "amount": amount,
            "kind": "pay_in", "note": note, "moved_by_name": row["teller_name"],
            "created_at": row["created_at"],
        })
    })
}

/// That payment will never be sent: its cash goes with it.
pub(crate) fn extra_cash_gone(tx: &Connection, payload: &str) -> CoreResult<bool> {
    let payload: Value = serde_json::from_str(payload)?;
    let Some(payment) = payload["payment_id"].as_str() else {
        return Ok(false);
    };
    let sql = "DELETE FROM ledger_cash WHERE ckey=?1 AND origin='local' AND acked=0";
    Ok(tx.execute(sql, [payment])? > 0)
}

/// A void that will never be sent moved no money between drawers: its two rows
/// go with it. Those the server has stay.
pub(crate) fn void_moves_gone(tx: &Connection, payload: &str) -> CoreResult<bool> {
    let payload: Value = serde_json::from_str(payload)?;
    let void = payload["void_id"].as_str();
    let Some(void) = void.and_then(|v| uuid::Uuid::parse_str(v).ok()) else {
        return Ok(false);
    };
    void_legs_gone(tx, &void)
}

/// A void the server took as the second one of its sale, or as the rest of one
/// some items of which were gone, is booked there by another key than the two
/// rows it wrote here ([`crate::orders::PaidFrom::moves`]). Once that row is
/// here they go: the money left one drawer once. Read after every page of the
/// feed.
pub(crate) fn void_moves_settled(tx: &Connection) -> CoreResult<bool> {
    let held: Vec<(String, String)> = tx
        .prepare_cached(
            "SELECT DISTINCT json_extract(raw,'$.void_id'), json_extract(raw,'$.void_of')
               FROM ledger_cash WHERE origin='local' AND acked=0 AND srv_seq=0
                AND json_extract(raw,'$.void_id') IS NOT NULL AND json_extract(raw,'$.void_of') IS NOT NULL",
        )?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
        .collect::<Result<_, _>>()?;
    let mut any = false;
    for (void, okey) in held {
        let Ok(id) = uuid::Uuid::parse_str(&void) else {
            continue;
        };
        // The server's names (MadarRust `refunds::named::void_gave_back`,
        // `refunds::giveback::twice_id`).
        let sale: Option<String> = tx
            .query_row(
                "SELECT server_id FROM ledger_orders WHERE okey=?1",
                [&okey],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        let second = sale
            .and_then(|s| uuid::Uuid::parse_str(&s).ok())
            .map(|s| uuid::Uuid::new_v5(&s, format!("void:{id}:cash").as_bytes()).to_string());
        let twice = uuid::Uuid::new_v5(&id, b"given back twice").to_string();
        let booked: bool = tx.query_row(
            "SELECT EXISTS (SELECT 1 FROM ledger_cash WHERE srv_seq>0
                             AND (ckey=?1 OR json_extract(raw,'$.act_id')=?2))
                 OR EXISTS (SELECT 1 FROM ledger_refunds WHERE srv_seq>0 AND json_extract(raw,'$.act_id')=?3)",
            params![second, twice, id.to_string()],
            |r| r.get(0),
        )?;
        if booked {
            any |= void_legs_gone(tx, &id)?;
        }
    }
    Ok(any)
}

fn void_legs_gone(tx: &Connection, void: &uuid::Uuid) -> CoreResult<bool> {
    let mut gone = 0;
    for leg in crate::orders::VOID_LEGS {
        let key = uuid::Uuid::new_v5(void, leg.as_bytes()).to_string();
        gone += tx.execute(
            "DELETE FROM ledger_cash WHERE ckey=?1 AND origin='local' AND acked=0",
            [key],
        )?;
    }
    Ok(gone > 0)
}

/// The server's name for money an act gave back twice (MadarRust
/// `refunds::giveback::twice_id`).
fn twice_of(act: &str) -> Option<String> {
    let act = uuid::Uuid::parse_str(act).ok()?;
    Some(uuid::Uuid::new_v5(&act, b"given back twice").to_string())
}

/// Has the server's own row of it reached this device?
fn booked_apart(conn: &Connection, act: &str) -> CoreResult<bool> {
    let Some(twice) = twice_of(act) else {
        return Ok(false);
    };
    Ok(conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM ledger_cash WHERE srv_seq>0 AND json_extract(raw,'$.act_id')=?1)
             OR EXISTS (SELECT 1 FROM ledger_method_payouts WHERE srv_seq>0 AND json_extract(raw,'$.act_id')=?1)",
        [twice],
        |r| r.get(0),
    )?)
}

/// Is a refund the server answered with no refund booked as money given back
/// twice, by a name of its own? So is the rest of a voided sale, and any by
/// several ways. Another is booked by its own name, or not at all.
pub(crate) fn is_apart(
    conn: &Connection,
    item: &crate::store::OutboxItem,
    act: Option<&str>,
) -> CoreResult<bool> {
    if item.op_type == crate::giveback::REFUND_SPLIT {
        return Ok(true);
    }
    let row = act.map(|act| stored(conn, T_REFUND, act)).transpose()?;
    Ok(row.flatten().is_some_and(|r| r.raw["rest"] == true))
}

/// The refund `act` is no refund of its sale: the money left the drawer, and
/// that is all. Its rows give way to the pay-out the server booked, or to the
/// same until the feed brings that. Its sale holds nothing any more.
pub(crate) fn refund_went_apart(conn: &Connection, act: &str) -> CoreResult<bool> {
    let mut keys = vec![act.to_string()];
    keys.extend(
        super::siblings(conn, T_REFUND, act)?
            .into_iter()
            .map(|(_, k)| k),
    );
    let mut rows = Vec::new();
    for key in keys {
        if let Some(row) = stored(conn, T_REFUND, &key)?.filter(|r| r.srv_seq == 0) {
            super::delete_row(conn, T_REFUND, &key)?;
            rows.push(row.raw);
        }
    }
    let (Some(first), Some(twice)) = (rows.first(), twice_of(act)) else {
        return Ok(false);
    };
    if !booked_apart(conn, act)? {
        let base = json!({
            "till_id": first["till_id"], "note": first["note"],
            "moved_by_name": first["issued_by_name"], "created_at": first["issued_at"],
            "stands_for": act,
        });
        let cash = |name: &str| {
            rows.iter()
                .any(|r| s(r, "method") == Some(name) && r["is_cash"] == true)
        };
        let legs: Vec<_> = rows
            .iter()
            .map(|r| crate::giveback::MoneyLeg {
                method: s(r, "method").unwrap_or("").to_string(),
                amount_minor: super::i(r, "amount"),
            })
            .collect();
        for (ty, row) in crate::giveback::pay_out_rows(&base, &twice, &legs, &cash) {
            let key = crate::giveback::row_key(&ty, &twice, &row);
            write_row(conn, &ty, &key, &row, Origin::Ack, None)?;
        }
    }
    if first["rest"] == true {
        let sale = super::order_key_for(conn, s(first, "order_id").unwrap_or(""))?;
        if let Some(okey) = sale {
            // The server's figure is from before the other till's refund.
            conn.execute(
                "UPDATE ledger_orders SET raw=json_remove(raw,'$.still_held') WHERE okey=?1",
                [okey],
            )?;
        }
    }
    Ok(true)
}

/// Money a refund took out of a drawer is in the books once. The feed may bring
/// its pay-out before the answer, while the refund's own rows are here; and the
/// server may book it by the other of its two names than this device took from
/// the answer: it did not know of a void, or of a second one. Read after every
/// page.
pub(crate) fn refunds_apart_settled(tx: &Connection) -> CoreResult<bool> {
    let read = |sql: &str| -> CoreResult<Vec<(String, String)>> {
        let mut st = tx.prepare_cached(sql)?;
        let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<Result<_, _>>()?)
    };
    let mut any = false;
    for (act, _) in
        read("SELECT rkey, '' FROM ledger_refunds WHERE srv_seq=0 AND instr(rkey,':')=0")?
    {
        if booked_apart(tx, &act)? {
            any |= refund_went_apart(tx, &act)?;
        }
    }
    // Taken for cash by the act's own name, booked by the other.
    for (act, _) in read("SELECT ckey, '' FROM ledger_cash WHERE srv_seq=0 AND instr(ckey,':')=0")? {
        if booked_apart(tx, &act)? {
            any |= super::delete_row(tx, T_CASH, &act)? > 0;
        }
    }
    // And the other way round.
    for (key, act) in read(
        "SELECT ckey, json_extract(raw,'$.stands_for') FROM ledger_cash
          WHERE srv_seq=0 AND json_extract(raw,'$.stands_for') IS NOT NULL",
    )? {
        if stored(tx, T_CASH, &act)?.is_some_and(|r| r.srv_seq > 0) {
            any |= super::delete_row(tx, T_CASH, &key)? > 0;
        }
    }
    Ok(any)
}

/// Queue a refund and its row.
pub(crate) fn commit_refund(tx: &Connection, op: &NewOutboxOp, row: &Value) -> CoreResult<i64> {
    let seq = queue_money(tx, op)?;
    let key = op.entity_id.as_deref().expect("refund_order names its row");
    // Heard of late, after the server booked it as cash: nothing to add.
    if booked_apart(tx, key)? {
        return Ok(seq);
    }
    if stored(tx, T_REFUND, key)?.is_none() && stored(tx, T_CASH, key)?.is_none() {
        write_row(tx, T_REFUND, key, row, Origin::Local, None)?;
    }
    Ok(seq)
}

/// Queue an act by several ways of paying and every row of it, `(type, row)`:
/// all of them or none.
pub(crate) fn commit_act(
    tx: &Connection,
    op: &NewOutboxOp,
    rows: &[(String, Value)],
) -> CoreResult<i64> {
    let seq = queue_money(tx, op)?;
    write_act(tx, act_of(op), rows)?;
    Ok(seq)
}

/// The act an op by several ways is, whoever queued it.
fn act_of(op: &NewOutboxOp) -> &str {
    op.entity_id
        .as_deref()
        .map_or("", |k| k.split(':').next().unwrap_or(k))
}

fn write_act(tx: &Connection, act: &str, rows: &[(String, Value)]) -> CoreResult<()> {
    let apart = booked_apart(tx, act)?;
    // Heard of after the feed had it: all the server booked of it is here.
    let told = told_act(tx, act)? && !pull_is_half(tx)?;
    for (ty, row) in rows {
        let way = s(row, "method").unwrap_or("");
        if ((apart || told) && ty == T_REFUND) || told_way(tx, ty, act, way)? {
            continue;
        }
        let key = crate::giveback::row_key(ty, act, row);
        match stored(tx, ty, &key)? {
            None => {
                write_row(tx, ty, &key, row, Origin::Local, None)?;
            }
            Some(held) => own_way(tx, ty, act, &held.raw, row)?,
        }
    }
    Ok(())
}

/// Another way has the act's own name on this device (`held`): `row` is kept
/// under the act and its way.
fn own_way(tx: &Connection, ty: &str, act: &str, held: &Value, row: &Value) -> CoreResult<()> {
    let way = s(row, "method").unwrap_or("");
    if ty != T_REFUND || s(held, "method") == Some(way) {
        return Ok(());
    }
    let key = super::act_key(ty, act, way);
    if stored(tx, ty, &key)?.is_none() {
        let mut row = row.clone();
        if let Value::Object(m) = &mut row {
            m.remove("id");
            m.remove("client_ref");
            m.insert("lines".into(), json!([]));
        }
        write_row(tx, ty, &key, &row, Origin::Local, None)?;
    }
    Ok(())
}

/// Has the server's row of this way of the act reached this device, by the feed
/// or from another till? A pay-out's cash is one row, whatever it is called.
pub(super) fn told_way(conn: &Connection, ty: &str, act: &str, way: &str) -> CoreResult<bool> {
    let (table, _) = super::table_of(ty).expect("ledger type");
    let same = if ty == T_CASH {
        "?2 IS NOT NULL AND kind<>'correction'"
    } else if ty == T_REFUND {
        "method=?2"
    } else {
        "method=?2 AND kind<>'correction'"
    };
    Ok(conn
        .prepare_cached(&format!(
            "SELECT 1 FROM {table} WHERE (srv_seq>0 OR server_id IS NOT NULL)
                AND json_extract(raw,'$.act_id')=?1 AND {same} LIMIT 1"
        ))?
        .exists(params![act, way])?)
}

/// Has the feed brought any way of a void or a refund?
fn told_act(conn: &Connection, act: &str) -> CoreResult<bool> {
    Ok(conn
        .prepare_cached(
            "SELECT 1 FROM ledger_refunds WHERE srv_seq>0 AND json_extract(raw,'$.act_id')=?1 LIMIT 1",
        )?
        .exists([act])?)
}

/// kv: the last page applied was not the last there was.
const K_HALF: &str = "sync:half";

fn pull_is_half(conn: &Connection) -> CoreResult<bool> {
    Ok(conn
        .prepare_cached("SELECT 1 FROM kv WHERE k=?1 AND v='1'")?
        .exists([K_HALF])?)
}

/// The server names another way first than this device did: the one that had the
/// act's own name here goes by the act and its way, until the feed brings it.
pub(crate) fn head_moved(conn: &Connection, act: &str, v: &Value) -> CoreResult<()> {
    let Some(p) = stored(conn, T_REFUND, act)? else {
        return Ok(());
    };
    let named = s(&p.raw, "act_id") == Some(act) && s(v, "act_id") == Some(act);
    if !named || p.srv_seq > 0 || s(&p.raw, "method") == s(v, "method") {
        return Ok(());
    }
    super::delete_row(conn, T_REFUND, act)?;
    let way = s(&p.raw, "method").unwrap_or("");
    if !told_way(conn, T_REFUND, act, way)? {
        own_way(conn, T_REFUND, act, v, &p.raw)?;
        conn.execute(
            "UPDATE ledger_refunds SET acked=?1 WHERE rkey=?2",
            params![p.acked as i64, super::act_key(T_REFUND, act, way)],
        )?;
    }
    Ok(())
}

/// The rows this device wrote of an act by several ways give way to the
/// server's, way by way. What the server did not book of it goes too, once
/// nothing more is on its way (`all`): it books an act in one go, and may book
/// less of a void than was done here (the units were gone already).
pub(crate) fn acts_settled(conn: &Connection, all: bool) -> CoreResult<bool> {
    let mut any = false;
    for ty in [T_REFUND, T_CASH, T_PAYOUT] {
        let (table, kcol) = super::table_of(ty).expect("ledger type");
        let rows = conn
            .prepare_cached(&format!(
                "SELECT {kcol}, json_extract(raw,'$.act_id'), COALESCE(json_extract(raw,'$.method'),'') FROM {table}
                  WHERE server_id IS NULL AND srv_seq=0 AND json_extract(raw,'$.act_id') IS NOT NULL"
            ))?
            .query_map([], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?))
            })?
            .collect::<Result<Vec<_>, _>>()?;
        for (key, act, way) in rows {
            if told_way(conn, ty, &act, &way)? || (all && ty == T_REFUND && told_act(conn, &act)?) {
                any |= super::delete_row(conn, ty, &key)? > 0;
            }
        }
    }
    Ok(any)
}

/// [`acts_settled`] after a page of the feed; `more` of it is still to come.
pub(crate) fn acts_after_page(conn: &Connection, more: bool, cursor: bool) -> CoreResult<bool> {
    if cursor {
        crate::sync_pull::put_kv(conn, K_HALF, if more { "1" } else { "0" })?;
    }
    acts_settled(conn, !more && !pull_is_half(conn)?)
}

/// Queue a till open and the till's row.
pub(crate) fn commit_open_till(
    tx: &Connection,
    op: &NewOutboxOp,
    record: &Value,
) -> CoreResult<i64> {
    let seq = enqueue_on(tx, op)?;
    let key = op.entity_id.as_deref().expect("open_till names its till");
    write_row(tx, T_TILL, key, record, Origin::Local, None)?;
    // A till opened on this device is complete by construction: every row of
    // it is written here or reaches here through the feed.
    tx.execute("UPDATE ledger_tills SET complete=1 WHERE id=?1", [key])?;
    Ok(seq)
}

/// Queue a till close and mark the row closed.
pub(crate) fn commit_close_till(
    tx: &Connection,
    op: &NewOutboxOp,
    closed_at: &str,
    declared: i64,
) -> CoreResult<i64> {
    let seq = enqueue_on(tx, op)?;
    if let Some(key) = op.entity_id.as_deref() {
        let p: Value = serde_json::from_str(&op.payload).unwrap_or(Value::Null);
        modify(tx, T_TILL, key, |v| {
            close_fields(v, closed_at, declared, &p["request"])
        })?;
    }
    Ok(seq)
}

fn close_fields(v: &mut Value, closed_at: &str, declared: i64, req: &Value) {
    if let Value::Object(m) = v {
        for k in ["held_orders_left_open", "held_orders_left_open_total"] {
            if let Some(n) = req.get(k).filter(|n| !n.is_null()) {
                m.insert(k.into(), n.clone());
            }
        }
        m.insert("status".into(), json!("closed"));
        if m.get("closed_at").map(Value::is_null).unwrap_or(true) {
            m.insert("closed_at".into(), json!(closed_at));
        }
        m.insert("closing_cash_declared".into(), json!(declared));
    }
}

/// A server row was written over a row a live op still holds and that this
/// device did not have: put the op's effect back on it.
pub(crate) fn reapply_pending(conn: &Connection, ty: &str, key: &str) -> CoreResult<()> {
    let ops: Vec<(String, String, String)> = {
        let mut st = conn.prepare(
            "SELECT op_type, payload, event_at FROM outbox
              WHERE entity_type=?1 AND entity_id=?2 AND status IN ('pending','inflight','dead') ORDER BY seq",
        )?;
        let v = st
            .query_map(params![ty, key], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
            .collect::<Result<Vec<_>, _>>()?;
        v
    };
    for (op_type, payload, event_at) in ops {
        match (ty, op_type.as_str()) {
            (T_ORDER, "void_order") => {
                let p: Value = serde_json::from_str(&payload).unwrap_or(Value::Null);
                let req = &p["request"];
                let at = s(req, "voided_at").unwrap_or(&event_at).to_string();
                let reason = s(req, "reason").unwrap_or("other").to_string();
                let note = s(req, "note").map(str::to_string);
                modify(conn, ty, key, |v| {
                    void_fields(v, &at, &reason, note.as_deref())
                })?;
            }
            (T_TILL, "close_till" | "close_shift") => {
                let p: Value = serde_json::from_str(&payload).unwrap_or(Value::Null);
                let req = &p["request"];
                let at = s(req, "closed_at").unwrap_or(&event_at).to_string();
                let declared = req
                    .get("closing_cash_declared")
                    .and_then(Value::as_i64)
                    .unwrap_or(0);
                modify(conn, ty, key, |v| close_fields(v, &at, declared, req))?;
            }
            _ => {}
        }
    }
    Ok(())
}

/// The teller gave up on a dead op: drop the local row it created (nothing of
/// it is on the server), or put the server's version back on a row it changed.
/// Runs in the same transaction as the outbox delete.
pub(crate) fn discard(conn: &Connection, ty: &str, key: &str) -> CoreResult<()> {
    if super::is_protected(conn, ty, key)? {
        return Ok(()); // another live op still holds the row
    }
    let Some(p) = stored(conn, ty, key)? else {
        return Ok(());
    };
    match (&p.srv_raw, p.origin.as_str()) {
        (Some(server), _) => {
            write_row(conn, ty, key, server, Origin::Feed(p.srv_seq), None)?;
        }
        (None, "local") if !p.acked && p.srv_seq == 0 => {
            // The other ways an act went by go with it.
            for (ty, key) in super::siblings(conn, ty, key)? {
                super::delete_row(conn, ty, &key)?;
            }
            super::delete_row(conn, ty, key)?;
        }
        _ => {}
    }
    Ok(())
}
