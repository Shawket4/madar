//! An open bill on a till that loses its connection: fired, added to, moved,
//! charged and voided while its fire is still on its way, against a stand-in
//! server that keeps the bills. The till knows such a bill by its own id until
//! it lands, and by the server's from then on; it is one bill either way.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering::SeqCst};
use std::sync::{Arc, Mutex};

use madar_time::ext::*;
use serde_json::{json, Value};

use crate::testkit::{self, Stub, StubResponse};
use crate::MadarCore;

/// The bills the server refused.
#[path = "refused_bill_tests.rs"]
mod refused;

/// One bill whose answer was lost, and its two ids.
#[path = "one_bill_tests.rs"]
mod one_bill;

/// A bill paid before the till knew the server's name for it.
#[path = "one_sale_tests.rs"]
mod one_sale;

/// A refused bill whose guest pays.
#[path = "refused_sale_tests.rs"]
mod sold_apart;

const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
const CARD: &str = "00000000-0000-0000-0000-0000000000e2";

fn uid(label: &str) -> String {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, label.as_bytes()).to_string()
}

/// A moment as the server's database keeps it: microseconds, no finer.
fn kept(at: &Value) -> Value {
    let Some(at) = at.as_str().and_then(crate::time_compat::api_instant) else {
        return Value::Null;
    };
    let micros = at.unix_timestamp_nanos() / 1_000 * 1_000;
    json!(
        madar_time::OffsetDateTime::from_unix_timestamp_nanos(micros)
            .unwrap()
            .rfc3339()
    )
}

fn now() -> String {
    madar_time::OffsetDateTime::now_utc().rfc3339()
}

/// (seq, row or None = deleted)
type FeedRow = (i64, Option<Value>);

/// What the stand-in server holds.
#[derive(Default)]
pub(crate) struct World {
    up: AtomicBool,
    seq: AtomicI64,
    /// The feed: (type, id) → (seq, row or None = deleted).
    feed: Mutex<HashMap<(String, String), FeedRow>>,
    /// A bill's client key → the server's id.
    bill_of: Mutex<HashMap<String, String>>,
    /// The next answer of these ops is lost on the way back (once each).
    lose: Mutex<Vec<String>>,
    /// These ops are refused like this, until taken off.
    refuse: Mutex<HashMap<String, (u16, Value)>>,
    /// What was applied, in order.
    applied: Mutex<Vec<Value>>,
    /// The second payments the owner is told of.
    told: Mutex<Vec<Value>>,
}

impl World {
    /// One that answers.
    pub(crate) fn there() -> Self {
        let world = Self::default();
        world.up.store(true, SeqCst);
        world.seq.store(1, SeqCst);
        world
    }

    fn put(&self, ty: &str, id: &str, row: Value) -> i64 {
        let seq = self.seq.fetch_add(1, SeqCst) + 1;
        self.feed
            .lock()
            .unwrap()
            .insert((ty.into(), id.into()), (seq, Some(row)));
        seq
    }
    fn get(&self, ty: &str, id: &str) -> Option<Value> {
        self.feed
            .lock()
            .unwrap()
            .get(&(ty.to_string(), id.to_string()))
            .and_then(|(_, v)| v.clone())
    }
    fn server_bill(&self, any: &str) -> String {
        self.bill_of
            .lock()
            .unwrap()
            .get(any)
            .cloned()
            .unwrap_or_else(|| any.to_string())
    }

    /// What the device that opened it called a bill.
    fn key_of(&self, id: &str) -> Option<String> {
        let bills = self.bill_of.lock().unwrap();
        bills
            .iter()
            .find(|(_, there)| *there == id)
            .map(|(key, _)| key.clone())
    }

    fn lines(env: &Value, round: i32) -> (Vec<Value>, i64) {
        let req = &env["request"];
        // A replayed round is stamped with when it was sent to the kitchen.
        let at = env["occurred_at"]
            .as_str()
            .map(str::to_string)
            .unwrap_or_else(now);
        let mut sum = 0;
        let lines = req["items"]
            .as_array()
            .cloned()
            .unwrap_or_default()
            .iter()
            .map(|it| {
                let qty = it["quantity"].as_i64().unwrap_or(1);
                let total = it["unit_price"].as_i64().unwrap_or(0) * qty;
                sum += total;
                json!({ "id": uuid::Uuid::new_v4().to_string(), "line": { "name": "Item", "qty": qty, "input": it },
                    "line_total": total, "menu_item_id": it["menu_item_id"], "round_number": round,
                    "round_fired_at": at, "voided": false })
            })
            .collect();
        (lines, sum)
    }

    /// The lines of a paid sale, as the server answers them.
    fn sold_lines(order: &str, req: &Value) -> Value {
        req["items"].as_array().cloned().unwrap_or_default().iter().enumerate().map(|(i, it)| {
            let qty = it["quantity"].as_i64().unwrap_or(1);
            let unit = it["unit_price"].as_i64().unwrap_or(0);
            json!({ "id": uid(&format!("{order}-line-{i}")), "order_id": order, "menu_item_id": it["menu_item_id"],
                "item_name": "Steak", "name_translations": {}, "size_label": null, "quantity": qty, "unit_price": unit,
                "line_total": unit * qty, "cost_missing": false, "deductions_snapshot": [], "addons": [], "optionals": [] })
        }).collect::<Vec<_>>().into()
    }

    fn price(bill: &mut Value) {
        let total: i64 = bill["items"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|l| l["voided"] != json!(true))
            .map(|l| l["line_total"].as_i64().unwrap())
            .sum();
        // 14% on top, the test session's own policy: both sides price alike.
        let tax = total * 14 / 100;
        bill["subtotal"] = json!(total);
        bill["bill"] = json!({ "subtotal": total, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": tax,
            "tax_inclusive": false, "total": total + tax, "tax_rate": 0.14, "service_charge_rate": 0.0, "service_charge_taxable": true });
    }

    /// MadarRust looks for a bill's key before it finds fault with the bill (a
    /// 400, 404, 409 or 422), and answers one it has with a yes.
    fn has(&self, env: &Value, status: u16) -> bool {
        let key = env["request"]["idempotency_key"].as_str();
        env["op"] == "fire_open_ticket"
            && matches!(status, 400 | 404 | 409 | 422)
            && key.is_some_and(|k| self.bill_of.lock().unwrap().contains_key(k))
    }

    /// One replayed op, applied like MadarRust's handler.
    fn apply(&self, env: &Value) -> (u16, Value) {
        let req = &env["request"];
        match env["op"].as_str().unwrap_or("") {
            "open_till" => {
                let id = req["id"].as_str().unwrap().to_string();
                let row = json!({ "id": id, "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER, "teller_name": "Sara",
                    "status": "open", "opening_cash": req["opening_cash"], "opened_at": req["opened_at"],
                    "opening_cash_was_edited": false, "verification": "unverified",
                    "opened_while_another_open": false, "disagreement_count": 0 });
                self.put("till", &id, row.clone());
                (201, row)
            }
            "fire_open_ticket" => {
                let key = req["idempotency_key"].as_str().unwrap().to_string();
                if let Some(id) = self.bill_of.lock().unwrap().get(&key).cloned() {
                    return (
                        200,
                        self.get("open_ticket", &id).unwrap_or(json!({ "id": id })),
                    );
                }
                let id = uid(&format!("server-bill-{key}"));
                let (items, _) = Self::lines(env, 1);
                let mut bill = json!({ "id": id, "branch_id": testkit::BRANCH, "status": "open", "ready": false,
                    "ticket_ref": "T-0001", "opened_by": testkit::TELLER, "opened_by_name": "Sara",
                    "table_id": req["table_id"], "opened_at": env["occurred_at"], "items": items, "subtotal": 0 });
                Self::price(&mut bill);
                self.bill_of.lock().unwrap().insert(key, id.clone());
                self.put("open_ticket", &id, bill.clone());
                (201, bill)
            }
            "add_ticket_round" => {
                let id = self.server_bill(env["ticket_id"].as_str().unwrap());
                let Some(mut bill) = self.get("open_ticket", &id) else {
                    return (404, json!({ "error": "Not found: Open ticket not found" }));
                };
                if bill["status"] != "open" {
                    return (409, json!({ "error": "Conflict: Ticket is not open" }));
                }
                let n = bill["items"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|l| l["round_number"].as_i64().unwrap())
                    .max()
                    .unwrap_or(0) as i32;
                let (items, _) = Self::lines(env, n + 1);
                bill["items"].as_array_mut().unwrap().extend(items);
                Self::price(&mut bill);
                self.put("open_ticket", &id, bill.clone());
                (200, bill)
            }
            "settle_open_ticket" => {
                let id = self.server_bill(env["ticket_id"].as_str().unwrap());
                let order = uid(&format!("order-of-{id}"));
                if let Some(o) = self.get("order", &order) {
                    // MadarRust `settle_open_ticket_once`: the first sale
                    // stands, and the owner hears of a second TILL's money.
                    if o["till_id"] != req["till_id"] {
                        self.told.lock().unwrap().push(req.clone());
                    }
                    return (200, o);
                }
                let Some(mut bill) = self.get("open_ticket", &id) else {
                    return (404, json!({ "error": "Not found: Open ticket not found" }));
                };
                if bill["status"] == "voided" {
                    return (
                        409,
                        json!({ "error": "Conflict: Cannot settle a voided ticket" }),
                    );
                }
                let total = bill["bill"]["total"].as_i64().unwrap();
                let tendered = req["amount_tendered"].as_i64();
                // madar-money `recorded_tender`: the till's change, else tendered − total.
                let change = req["change_given"]
                    .as_i64()
                    .or(tendered.map(|t| (t - total).max(0)));
                let row = json!({ "id": order, "branch_id": testkit::BRANCH, "till_id": req["till_id"], "shift_id": req["till_id"],
                    "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": "DT-1", "display_number": "7",
                    "status": "completed", "order_type": "dine_in", "payment_method": req["payment_method"],
                    "payment_legs": [{ "method": req["payment_method"], "amount": total, "is_cash": req["payment_method"] == "Cash" }],
                    "subtotal": total, "tax_amount": 0, "total_amount": total, "discount_amount": 0, "discount_value": 0,
                    "delivery_fee": 0, "service_charge_amount": 0, "amount_tendered": tendered, "change_given": change,
                    "tip_amount": req["tip_amount"], "idempotency_key": id, "open_ticket_id": id, "open_ticket_key": self.key_of(&id),
                    "created_at": kept(&req["settled_at"]), "timezone": "Africa/Cairo", "price_flagged": false,
                    "items": [] });
                bill["status"] = json!("settled");
                bill["order_id"] = json!(order);
                self.put("open_ticket", &id, bill);
                self.put("order", &order, row.clone());
                (200, row)
            }
            "void_open_ticket" => {
                let id = self.server_bill(env["ticket_id"].as_str().unwrap());
                let Some(mut bill) = self.get("open_ticket", &id) else {
                    return (404, json!({ "error": "Not found: Open ticket not found" }));
                };
                if bill["status"] == "settled" {
                    return (
                        409,
                        json!({ "error": "Conflict: Ticket is already settled", "code": "TICKET_SETTLED" }),
                    );
                }
                bill["status"] = json!("voided");
                self.put("open_ticket", &id, bill.clone());
                (200, bill)
            }
            "create_order" => {
                let key = req["idempotency_key"].as_str().unwrap().to_string();
                let id = uid(&format!("order-{key}"));
                if let Some(o) = self.get("order", &id) {
                    return (200, o);
                }
                let total = req["total_amount"].as_i64().unwrap();
                let row = json!({ "id": id, "branch_id": testkit::BRANCH, "till_id": req["till_id"], "shift_id": req["till_id"],
                    "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 8, "order_ref": req["order_ref"],
                    "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
                    "payment_legs": [{ "method": req["payment_method"], "amount": total, "is_cash": req["payment_method"] == "Cash" }],
                    "subtotal": req["subtotal"], "tax_amount": req["tax_amount"], "total_amount": total, "discount_amount": 0,
                    "discount_value": 0, "delivery_fee": 0, "service_charge_amount": 0, "amount_tendered": req["amount_tendered"],
                    "change_given": req["change_given"], "idempotency_key": key, "created_at": req["created_at"],
                    "timezone": "Africa/Cairo", "price_flagged": false, "items": Self::sold_lines(&id, req) });
                self.put("order", &id, row.clone());
                (201, row)
            }
            "void_order" => {
                let id = env["order_id"].as_str().unwrap().to_string();
                let Some(mut o) = self.get("order", &id) else {
                    return (404, json!({ "error": "Not found: Order not found" }));
                };
                o["status"] = json!("voided");
                o["voided_at"] = req["voided_at"].clone();
                o["void_reason"] = req["reason"].clone();
                self.put("order", &id, o.clone());
                // MadarRust answers a void with the sale's header, no lines.
                o.as_object_mut().unwrap().remove("items");
                (200, o)
            }
            // MadarRust bookings `seat_core`: a seated party is moved on the
            // floor, never seated again somewhere else, unless it sits nowhere.
            "seat_booking" => {
                let id = env["booking_id"].as_str().unwrap().to_string();
                let mut b = self.get("booking", &id).unwrap();
                let want = req["table_ids"].clone();
                let sits = b["table_ids"].as_array().unwrap().iter().any(|t| {
                    self.get("floor_table", t.as_str().unwrap())
                        .is_some_and(|t| t["status"] == "seated")
                });
                if b["status"] == "seated" && sits {
                    if want.is_array() && want != b["table_ids"] {
                        return (
                            409,
                            json!({ "error": "Conflict: The party is already seated — move them on the floor", "code": "BOOKING_SEATED_ELSEWHERE" }),
                        );
                    }
                    return (200, b);
                }
                if b["status"] == "confirmed" {
                    b["booked_table_ids"] = b["table_ids"].clone();
                }
                if want.is_array() {
                    b["table_ids"] = want;
                }
                for t in b["table_ids"].as_array().unwrap() {
                    self.table_is(t.as_str().unwrap(), "seated");
                }
                b["status"] = json!("seated");
                self.put("booking", &id, b.clone());
                (200, b)
            }
            "booking_arrived" => {
                let id = env["booking_id"].as_str().unwrap().to_string();
                let mut b = self.get("booking", &id).unwrap();
                b["arrived_at"] = req["arrived_at"].clone();
                self.put("booking", &id, b.clone());
                (200, b)
            }
            // MadarRust bookings `unseat_core`, for a till that says it in order.
            "unseat_booking" => {
                let id = env["booking_id"].as_str().unwrap().to_string();
                let mut b = self.get("booking", &id).unwrap();
                if b["status"] == "seated" {
                    for t in b["table_ids"].as_array().unwrap() {
                        self.table_is(t.as_str().unwrap(), "free");
                    }
                    b["table_ids"] = json!([uid("3")]);
                    b["status"] = json!("confirmed");
                    self.put("booking", &id, b.clone());
                }
                (200, b)
            }
            "release_table" => {
                self.table_is(env["table_id"].as_str().unwrap(), "free");
                (200, json!({ "ok": true }))
            }
            "hold_table" => {
                self.table_is(env["table_id"].as_str().unwrap(), "seated");
                (200, json!({ "ok": true }))
            }
            // MadarRust floor_ops `swap_tables_inner`: the parties change
            // tables, their bills with them.
            "swap_tables" => {
                let (a, b) = (
                    req["table_a"].as_str().unwrap(),
                    req["table_b"].as_str().unwrap(),
                );
                let of = |t: &str| {
                    self.get("floor_table", t)
                        .and_then(|v| v["status"].as_str().map(str::to_string))
                };
                if let (Some(at_a), Some(at_b)) = (of(a), of(b)) {
                    self.table_is(a, &at_b);
                    self.table_is(b, &at_a);
                }
                let bills: Vec<Value> = self
                    .feed
                    .lock()
                    .unwrap()
                    .iter()
                    .filter(|((ty, _), _)| ty == "open_ticket")
                    .filter_map(|(_, (_, v))| v.clone())
                    .collect();
                for mut bill in bills {
                    let to = match bill["table_id"].as_str() {
                        Some(t) if t == a => b,
                        Some(t) if t == b => a,
                        _ => continue,
                    };
                    bill["table_id"] = json!(to);
                    let id = bill["id"].as_str().unwrap().to_string();
                    self.put("open_ticket", &id, bill);
                }
                (200, json!({ "ok": true }))
            }
            _ => (200, json!({ "id": uuid::Uuid::new_v4().to_string() })),
        }
    }

    fn table_is(&self, id: &str, status: &str) {
        if let Some(mut t) = self.get("floor_table", id) {
            t["status"] = json!(status);
            self.put("floor_table", id, t);
        }
    }

    pub(crate) fn handle(&self, r: &testkit::SeenRequest) -> Option<StubResponse> {
        if !self.up.load(SeqCst) {
            return Some(StubResponse::hangup());
        }
        if r.path.starts_with("/sync/pull") {
            let since = r.json()["since"].as_i64().unwrap_or(0);
            let feed = self.feed.lock().unwrap();
            let mut changes: Vec<(i64, Value)> = feed
                .iter()
                .filter(|(_, (seq, _))| *seq > since)
                .map(|((ty, id), (seq, row))| {
                    (*seq, match row {
                        // The feed's open bills are the live ones only.
                        Some(v) if ty == "open_ticket" && v["status"] != "open" =>
                            json!({ "seq": seq, "type": ty, "id": id, "op": "delete", "data": null }),
                        Some(v) => json!({ "seq": seq, "type": ty, "id": id, "op": "upsert", "data": v }),
                        None => json!({ "seq": seq, "type": ty, "id": id, "op": "delete", "data": null }),
                    })
                })
                .collect();
            changes.sort_by_key(|c| c.0);
            return Some(StubResponse::json(
                200,
                json!({ "full": false, "has_more": false,
                "next": self.seq.load(SeqCst).max(1), "server_time": now(),
                "changes": changes.into_iter().map(|c| c.1).collect::<Vec<_>>() }),
            ));
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let env = r.json();
        let op = env["op"].as_str().unwrap_or("").to_string();
        let no = self.refuse.lock().unwrap().get(&op).cloned();
        if let Some((status, body)) = no.filter(|(status, _)| !self.has(&env, *status)) {
            return Some(StubResponse::json(status, body));
        }
        let (status, body) = self.apply(&env);
        if status < 300 {
            self.applied.lock().unwrap().push(env);
        }
        let mut lose = self.lose.lock().unwrap();
        if let Some(i) = lose.iter().position(|o| *o == op) {
            lose.remove(i);
            return Some(StubResponse::hangup());
        }
        Some(StubResponse::json(status, body))
    }
}

/// A signed-in till with its drawer open and synced, on a fake server.
async fn shop() -> (Arc<World>, Stub, Arc<MadarCore>, String) {
    let world = Arc::new(World::default());
    world.up.store(true, SeqCst);
    let w = world.clone();
    let stub = Stub::start(move |r| w.handle(r)).await;
    let core = testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(
            crate::menu::K_PAYMENT_METHODS,
            &json!([{ "id": CASH, "name": "Cash", "is_cash": true, "is_active": true, "created_at": "2026-01-01T00:00:00Z" },
                    { "id": CARD, "name": "Card", "is_cash": false, "is_active": true, "created_at": "2026-01-01T00:00:00Z" }])
            .to_string(),
        )
        .unwrap();
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "1",
        )
        .unwrap();
    world.seq.store(1, SeqCst);
    core.set_online(true);
    let till = core.open_till(0, None).await.unwrap().till.unwrap();
    flush(&core).await;
    assert!(
        core.store.pending().unwrap().is_empty(),
        "the till's open is on the server"
    );
    (world, stub, core, till.id)
}

/// Send all that may go, skipping the backoff waits.
async fn flush(core: &Arc<MadarCore>) {
    for _ in 0..40 {
        core.store
            .with_conn(|c| Ok(c.execute("UPDATE outbox SET next_attempt_at=0", [])?))
            .unwrap();
        let _ = core.drain_outbox().await;
        if core.store.pending().unwrap().is_empty() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    }
}

fn offline(world: &World, core: &MadarCore) {
    world.up.store(false, SeqCst);
    core.set_online(false);
}

fn back_online(world: &World, core: &MadarCore) {
    world.up.store(true, SeqCst);
    core.set_online(true);
}

#[allow(clippy::too_many_arguments)]
async fn charge(
    core: &MadarCore,
    bill: &str,
    till: &str,
    method: &str,
    tendered: Option<i64>,
    shown: Option<i64>,
) -> Result<Option<String>, crate::CoreError> {
    core.settle_ticket_split(
        bill.into(),
        till.into(),
        method.into(),
        tendered,
        None,
        None,
        None,
        None,
        None,
        None,
        vec![],
        vec![],
        false,
        None,
        None,
        None,
        None,
        shown,
    )
    .await
}

/// The till's ledger rows as they are kept: key, method, total.
fn ledger_rows(core: &MadarCore) -> Vec<(String, String, i64)> {
    core.store
        .with_conn(|c| {
            let mut st = c.prepare("SELECT okey, raw FROM ledger_orders ORDER BY okey")?;
            let rows = st
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(rows)
        })
        .unwrap()
        .into_iter()
        .map(|(k, raw)| {
            let v: Value = serde_json::from_str(&raw).unwrap();
            (
                k,
                v["payment_method"].as_str().unwrap_or("").to_string(),
                v["total_amount"].as_i64().unwrap_or(-1),
            )
        })
        .collect()
}

// ── A bill whose fire lands while the Charge sheet is up ────────────────────

/// a bill still on its way is charged at what the sheet showed.
#[tokio::test]
async fn a_bill_still_queued_is_charged_at_its_price() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    let shown = core
        .get_ticket(bill.clone())
        .await
        .unwrap()
        .bill
        .unwrap()
        .total_minor;
    charge(&core, &bill, &till, CASH, Some(shown + 5_000), Some(shown))
        .await
        .unwrap();
    let report = core.till_report().await.unwrap();
    assert_eq!(
        report.expected_cash_minor, shown,
        "the drawer holds the bill"
    );
    let item = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == "settle_open_ticket")
        .unwrap();
    let cmd: Value = serde_json::from_str(&item.payload).unwrap();
    assert_eq!(cmd["request"]["change_given"], json!(5_000));
}

/// The teller sends a table's order and charges it at once: the sheet is up on
/// the bill as this till knows it while the fire reaches the server.
#[tokio::test]
async fn a_bill_charged_as_its_fire_lands_keeps_its_price_and_change() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    // The Charge sheet opens on this bill.
    let shown = core
        .get_ticket(bill.clone())
        .await
        .unwrap()
        .bill
        .unwrap()
        .total_minor;
    // The connection returns; the bill lands and comes back on the feed.
    back_online(&world, &core);
    flush(&core).await;
    core.pull(false).await.unwrap();
    // The guest hands over 50.00 more than the bill.
    let order = charge(&core, &bill, &till, CASH, Some(shown + 5_000), Some(shown))
        .await
        .unwrap();
    let order = order.expect("online: the settle is answered");
    let receipt = core.order_receipt_view(order).await.unwrap();
    assert_eq!(
        (receipt.total_minor, receipt.change_minor),
        (shown, 5_000),
        "total and change on the receipt"
    );
}

// ── A bill paid here is not on the board again as unpaid ────────────────────

/// The link returns: the fire lands, the payment behind it has to wait (the
/// server answers 503 for a moment), and the feed brings the bill.
#[tokio::test]
async fn a_bill_paid_offline_does_not_come_back_unpaid() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap();
    assert_eq!(
        core.till_report().await.unwrap().expected_cash_minor,
        17_100
    );

    world.refuse.lock().unwrap().insert(
        "settle_open_ticket".into(),
        (503, json!({ "error": "try again" })),
    );
    back_online(&world, &core);
    flush(&core).await;
    core.pull(false).await.unwrap();
    let board = core.list_open_tickets().await.unwrap();
    assert!(board.is_empty(), "paid: not there to be charged again");
}

// ── One sale is one row, whatever the network does ──────────────────────────

/// A table's bill sent and paid offline: the settle lands but its answer does
/// not come back, and the feed brings the paid order.
#[tokio::test]
async fn a_bill_whose_answer_was_lost_counts_once() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap();
    world.lose.lock().unwrap().push("settle_open_ticket".into());
    back_online(&world, &core);
    core.store.clear_network_backoff().unwrap();
    let _ = core.drain_outbox().await;
    core.set_online(true);
    core.pull(false).await.unwrap();
    let left: Vec<String> = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .map(|i| i.op_type)
        .collect();
    assert_eq!(
        left,
        ["settle_open_ticket"],
        "the settle's answer was lost, it is to be sent again"
    );
    let sales = core.list_till_orders().await.unwrap();
    let cash = core.till_report().await.unwrap().expected_cash_minor;
    assert_eq!(
        (sales.len(), cash),
        (1, 17_100),
        "one guest, one bill, one payment: {:?}",
        ledger_rows(&core)
    );
}

// ── A voided sale says so on paper ──────────────────────────────────────────

/// A sale rung and synced here, then voided while the connection is down.
#[tokio::test]
async fn a_sale_voided_offline_reprints_with_its_void_stamp() {
    let (world, _stub, core, _till) = shop().await;
    crate::offline_b_tests::ring(&core, 15_000, CASH, 17_100).await;
    flush(&core).await;
    let sale = core.list_till_orders().await.unwrap().remove(0);
    assert!(!sale.queued, "on the server");
    offline(&world, &core);
    core.void_order(sale.id.clone(), "wrong_order".into(), None, true)
        .await
        .unwrap();
    let row = core.list_till_orders().await.unwrap().remove(0);
    assert_eq!(row.status, "voided", "history shows it voided at once");
    let detail = core.order_detail(sale.id.clone()).await.unwrap();
    let receipt = core.order_receipt_view(sale.id).await.unwrap();
    assert_eq!(
        (detail.status.as_str(), receipt.is_voided),
        ("voided", true),
        "the sale's detail and its reprint"
    );
    // This shop has no hub: the void says its name and its drawer all the same.
    let sent = crate::hub_run_tests::queued(&core, "void_order");
    assert_eq!(sent.len(), 1);
    assert!(sent[0]["void_id"].is_string(), "{}", sent[0]);
    assert!(sent[0]["till_id"].is_string(), "{}", sent[0]);
}

// ── Voids on a bill that is still on its way ────────────────────────────────

/// A manager's PIN approval of a void, which this teller needs.
fn manager() -> Option<crate::approvals::ApprovalView> {
    Some(crate::trust_tests::approval("tickets.void"))
}

/// Two plates on one table, sent while the connection is down.
async fn two_plates(core: &Arc<MadarCore>) -> String {
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 5_000)
        .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

/// on a bill the server has, one plate comes off, offline too.
#[tokio::test]
async fn a_plate_comes_off_a_bill_the_server_has() {
    let (world, _stub, core, _till) = shop().await;
    two_plates(&core).await;
    flush(&core).await;
    core.pull(false).await.unwrap();
    offline(&world, &core);
    let bill = core.list_open_tickets().await.unwrap().remove(0);
    assert_eq!(bill.bill.as_ref().unwrap().total_minor, 22_800);
    let cola = bill
        .lines
        .iter()
        .find(|l| l.line_total_minor == 5_000)
        .unwrap();
    core.void_ticket_line(
        bill.id.clone(),
        cola.id.clone(),
        Some("mistake".into()),
        manager(),
    )
    .await
    .unwrap();
    let now = core.list_open_tickets().await.unwrap().remove(0);
    assert_eq!(now.bill.unwrap().total_minor, 17_100);
}

/// The guest changes their mind about the cola, on a bill sent offline.
#[tokio::test]
async fn a_plate_comes_off_a_bill_sent_offline() {
    let (world, _stub, core, _till) = shop().await;
    offline(&world, &core);
    two_plates(&core).await;
    let bill = core.list_open_tickets().await.unwrap().remove(0);
    assert_eq!(bill.bill.as_ref().unwrap().total_minor, 22_800);
    let cola = bill
        .lines
        .iter()
        .find(|l| l.line_total_minor == 5_000)
        .unwrap();
    let said = core
        .void_ticket_line(
            bill.id.clone(),
            cola.id.clone(),
            Some("mistake".into()),
            manager(),
        )
        .await;
    let now = core.list_open_tickets().await.unwrap().remove(0);
    let total = now.bill.unwrap().total_minor;
    back_online(&world, &core);
    flush(&core).await;
    let stuck: Vec<_> = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .map(|i| (i.op_type, i.status, i.last_error))
        .collect();
    assert!(
        said.is_err() || total == 17_100,
        "the plate comes off, or the till says it cannot: answered {said:?}, the bill still {total}, and once online {stuck:?}"
    );
}

/// A bill voided here must not be back on the board to be charged.
#[tokio::test]
async fn a_bill_voided_offline_does_not_come_back() {
    let (world, _stub, core, _till) = shop().await;
    offline(&world, &core);
    let bill = two_plates(&core).await;
    core.void_ticket(bill, Some("mistake".into()), manager())
        .await
        .unwrap();
    assert_eq!(
        core.list_open_tickets().await.unwrap().len(),
        0,
        "voided: off the board"
    );
    world.refuse.lock().unwrap().insert(
        "void_open_ticket".into(),
        (503, json!({ "error": "try again" })),
    );
    back_online(&world, &core);
    flush(&core).await;
    core.pull(false).await.unwrap();
    assert_eq!(
        core.list_open_tickets().await.unwrap().len(),
        0,
        "still voided while its void is on the way"
    );
}

// ── Two devices on one open bill ────────────────────────────────────────────

/// A bill the server has, and a waiter's round that reached this till over the
/// shop's own network while the internet is down.
async fn bill_with_a_waiters_round() -> (Arc<World>, Stub, Arc<MadarCore>, String, String) {
    let (world, stub, core, till) = shop().await;
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    flush(&core).await;
    core.pull(false).await.unwrap();
    let bill = core.list_open_tickets().await.unwrap().remove(0).id;
    offline(&world, &core);
    tokio::time::sleep(std::time::Duration::from_millis(1_200)).await;
    crate::mirror_replay_op(&core.store, &json!({ "op": "add_ticket_round", "ticket_id": bill, "teller_id": testkit::TELLER,
        "origin_device_id": "the waiter's tablet", "occurred_at": now(),
        "request": { "idempotency_key": uid("waiter"), "items": [{ "menu_item_id": uid("fish"), "quantity": 1, "unit_price": 20_000,
            "addons": [], "optional_field_ids": [] }] } }).to_string());
    (world, stub, core, till, bill)
}

/// The Charge sheet was up when the round came. "The bill changed": the sheet
/// reads the bill again (`get_ticket`) and the cashier charges what it says.
#[tokio::test]
async fn the_sheet_reads_the_changed_bill_and_can_charge_it() {
    let (_world, _stub, core, till, bill) = bill_with_a_waiters_round().await;
    let refused = charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap_err();
    assert!(
        format!("{refused:?}").contains("bill_changed"),
        "{refused:?}"
    );
    let fresh = core
        .get_ticket(bill.clone())
        .await
        .unwrap()
        .bill
        .unwrap()
        .total_minor;
    let again = charge(&core, &bill, &till, CASH, Some(fresh), Some(fresh)).await;
    assert!(
        again.is_ok(),
        "the sheet now shows {fresh} and the charge says {again:?}"
    );
}

/// A round added to a bill sent offline, still on its way once the bill landed.
#[tokio::test]
async fn a_round_on_its_way_is_on_the_bill_that_landed() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    core.cart_add(None, uid("fish"), "Fish".into(), 20_000)
        .unwrap();
    core.add_ticket_round(None, bill.clone()).await.unwrap();
    assert_eq!(
        core.get_ticket(bill)
            .await
            .unwrap()
            .bill
            .unwrap()
            .total_minor,
        39_900,
        "steak and fish"
    );
    world.refuse.lock().unwrap().insert(
        "add_ticket_round".into(),
        (503, json!({ "error": "try again" })),
    );
    back_online(&world, &core);
    flush(&core).await;
    core.pull(false).await.unwrap();
    let landed = core.list_open_tickets().await.unwrap().remove(0);
    let shown = landed.bill.unwrap().total_minor;
    // The cashier charges what the till shows.
    charge(&core, &landed.id, &till, CASH, Some(shown), Some(shown))
        .await
        .unwrap();
    world.refuse.lock().unwrap().clear();
    flush(&core).await;
    let stuck: Vec<_> = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .map(|i| (i.op_type, i.status, i.last_error))
        .collect();
    assert_eq!(
        shown, 39_900,
        "the guest ate the fish too; what is left behind: {stuck:?}"
    );
}

// ── A bill moves to another table ───────────────────────────────────────────

/// A party at table 3 (steak ordered), table 5 empty.
async fn party_at_three(core: &Arc<MadarCore>) -> (String, String) {
    let (three, five) = (uid("table 3"), uid("table 5"));
    crate::held::save_floor(&core.store, "[]",
        &json!([{ "id": three, "label": "3", "seats": 4 }, { "id": five, "label": "5", "seats": 4 }]).to_string()).unwrap();
    core.seat_table(three.clone(), Some(2)).await.unwrap();
    core.cart_add(Some(three.clone()), uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(Some(three.clone()), None, None, Some(2), None, None)
        .await
        .unwrap();
    (three, five)
}

/// The party ordered and moved while the internet was down all along.
#[tokio::test]
async fn a_bill_sent_offline_moves_with_its_party() {
    let (world, _stub, core, _till) = shop().await;
    offline(&world, &core);
    let (three, five) = party_at_three(&core).await;
    core.swap_tables(three, five.clone()).await.unwrap();
    let floor = core
        .floor_layout()
        .unwrap()
        .tables
        .into_iter()
        .map(|t| format!("{} {}", t.label, t.status))
        .collect::<Vec<_>>();
    assert_eq!(
        core.list_open_tickets().await.unwrap()[0].table_id,
        Some(five),
        "the bill is where the party sits; the floor: {floor:?}"
    );
}

// ── A voided bill leaves the kitchen ────────────────────────────────────────

/// Everything this device has said on the shop's own network, oldest first.
fn said_on_the_lan(core: &MadarCore) -> Vec<crate::lan_sync::LogEntry> {
    core.lan_log_own_queue();
    core.store
        .with_conn(|c| {
            let mut st = c.prepare("SELECT key, topic, event_type, data, replay_op, origin, sent_at_ms FROM lan_log ORDER BY rowid")?;
            let rows = st.query_map([], |r| {
                Ok(crate::lan_sync::LogEntry { key: r.get(0)?, topic: r.get(1)?, event_type: r.get(2)?, data: r.get(3)?,
                    replay_op: r.get(4)?, origin: r.get(5)?, sent_at_ms: r.get(6)? })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
        .unwrap()
}

/// A kitchen screen on the shop's own network that heard `fired`, cooking it.
async fn kitchen_that_heard(
    fired: Vec<crate::lan_sync::LogEntry>,
) -> (Arc<MadarCore>, crate::LanBridge) {
    let kitchen = testkit::offline_core("http://127.0.0.1:1", "").await;
    let screen = crate::LanBridge {
        listener: Arc::new(Mutex::new(None)),
        store: kitchen.store.clone(),
        branch_id: testkit::BRANCH.into(),
        core: Arc::downgrade(&kitchen),
    };
    hear(&screen, fired);
    assert_eq!(
        kitchen.kds_list(None).await.unwrap().len(),
        1,
        "the kitchen cooks it"
    );
    (kitchen, screen)
}

fn hear(screen: &crate::LanBridge, entries: Vec<crate::lan_sync::LogEntry>) {
    let offer = serde_json::to_value(crate::lan_sync::SyncBody::Offer { entries }).unwrap();
    crate::lan::LanInbound::lan_sync(screen, &offer);
}

/// The internet is down, the shop's own network is up: a table orders, then
/// the bill is voided. The kitchen screen heard both.
#[tokio::test]
async fn a_bill_voided_offline_leaves_the_kitchen_screen() {
    let (world, _stub, core, _till) = shop().await;
    offline(&world, &core);
    let bill = two_plates(&core).await;
    let (kitchen, screen) = kitchen_that_heard(said_on_the_lan(&core)).await;
    core.void_ticket(bill, Some("mistake".into()), manager())
        .await
        .unwrap();
    hear(&screen, said_on_the_lan(&core));
    let heard: Vec<_> = said_on_the_lan(&kitchen)
        .into_iter()
        .map(|e| e.event_type)
        .collect();
    let floor = kitchen.list_open_tickets().await.unwrap().len();
    let cooking = kitchen.kds_list(None).await.unwrap().len();
    assert_eq!(
        cooking, 0,
        "voided: nothing left to cook; the screen heard {heard:?} and shows {floor} open bill(s)"
    );
}

// ── A voided order is not on the Orders strip to be handed over ─────────────

/// The shop tracks its orders until the guest has them.
fn orders_are_tracked(core: &MadarCore) {
    core.store.with_conn(|c| {
        c.execute("INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('branch_settings',?1,?1,1,?2)",
            rusqlite::params![testkit::BRANCH, json!({ "id": testkit::BRANCH, "order_flow": true }).to_string()])?;
        Ok(())
    }).unwrap();
}

/// Orders the strip still asks somebody to hand over.
fn waiting(core: &MadarCore) -> usize {
    core.order_flow_units(false).len()
}

/// A paid counter sale the server tracks, as this till holds it.
async fn a_tracked_sale(world: &World, core: &Arc<MadarCore>) -> String {
    crate::offline_b_tests::ring(core, 15_000, CASH, 17_100).await;
    flush(core).await;
    let id = core.list_till_orders().await.unwrap()[0].id.clone();
    world.put("order_flow", &uid("unit"), json!({ "id": uid("unit"), "branch_id": testkit::BRANCH, "kind": "counter",
        "step": "preparing", "started_at": now(), "track_token": uid("token"), "order_id": id, "order_number": 8 }));
    core.pull(false).await.unwrap();
    assert_eq!(waiting(core), 1, "the guest waits for it");
    id
}

#[tokio::test]
async fn a_sale_voided_offline_leaves_the_orders_strip() {
    let (world, _stub, core, _till) = shop().await;
    orders_are_tracked(&core);
    let sale = a_tracked_sale(&world, &core).await;
    offline(&world, &core);
    core.void_order_approved(sale, "mistake".into(), None, true, manager())
        .await
        .unwrap();
    assert_eq!(waiting(&core), 0, "voided: nobody hands it over");
}

#[tokio::test]
async fn a_bill_voided_offline_leaves_the_orders_strip() {
    let (world, _stub, core, _till) = shop().await;
    orders_are_tracked(&core);
    offline(&world, &core);
    let bill = two_plates(&core).await;
    assert_eq!(waiting(&core), 1, "the table waits for it");
    core.void_ticket(bill, Some("mistake".into()), manager())
        .await
        .unwrap();
    assert_eq!(waiting(&core), 0, "voided: nobody hands it over");
}

// ── Who brought a round that was already handed over ────────────────────────

/// The shop tracks its orders and asks who served at the handover.
fn who_served_is_asked(core: &MadarCore) {
    let row = |ty: &str, id: &str, v: Value| {
        core.store.with_conn(|c| {
            c.execute("INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                rusqlite::params![ty, id, testkit::BRANCH, v.to_string()])?;
            Ok(())
        }).unwrap();
    };
    for (id, name) in [
        (uid("omar"), "Omar"),
        (uid("mona"), "Mona"),
        (testkit::TELLER.to_string(), "Sara"),
    ] {
        row(
            "teller",
            &id,
            json!({ "id": id, "user_id": id, "name": name, "role": "teller", "is_active": true, "permissions": [],
            "capabilities": ["orders.create", "payments.take", "till.open"], "is_owner": false }),
        );
    }
    row(
        "branch_settings",
        testkit::BRANCH,
        json!({ "id": testkit::BRANCH, "order_flow": true, "serve_pick": "at_handover",
        "pick_teller_at_checkout": true }),
    );
}

/// The shop asks who served at the handover. Omar brought the first round
/// (150.00); the second (50.00) still waits when the bill is paid offline.
/// Returns the till, the bill's tracking token and the second round's unit.
async fn first_round_was_omars() -> (Arc<MadarCore>, String, String, String) {
    let (world, _stub, core, till) = shop().await;
    who_served_is_asked(&core);
    core.cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    flush(&core).await;
    core.pull(false).await.unwrap();
    let bill = core.list_open_tickets().await.unwrap()[0].id.clone();
    core.cart_add(None, uid("cola"), "Cola".into(), 5_000)
        .unwrap();
    core.add_ticket_round(None, bill.clone()).await.unwrap();
    flush(&core).await;
    for n in [1, 2] {
        let id = uid(&format!("round {n}"));
        world.put("order_flow", &id, json!({ "id": id, "branch_id": testkit::BRANCH, "kind": "round", "step": "preparing",
            "started_at": now(), "track_token": uid("token"), "open_ticket_id": bill, "round_number": n }));
    }
    core.pull(false).await.unwrap();
    assert_eq!(waiting(&core), 2);
    offline(&world, &core);
    core.order_flow_hand_over_pick(uid("round 1"), brought_by("omar"))
        .await
        .unwrap();
    charge(&core, &bill, &till, CASH, Some(22_800), Some(22_800))
        .await
        .unwrap();
    assert_eq!(
        core.order_flow_open_of_ticket(&bill).len(),
        1,
        "one round still to serve"
    );
    (core, uid("token"), uid("round 2"), bill)
}

fn brought_by(who: &str) -> crate::serve_pick::ServePickInput {
    crate::serve_pick::ServePickInput {
        person: Some(uid(who)),
        ..Default::default()
    }
}

/// Who the till says served the bill: name and items' worth.
fn served(core: &MadarCore, bill: &str) -> Vec<(String, i64)> {
    let raw = core.order_raw(bill).expect("the paid bill");
    let mut people: Vec<(String, i64)> = match raw["serve_shares"].as_array() {
        Some(s) => s
            .iter()
            .map(|p| {
                (
                    p["name"].as_str().unwrap_or("?").to_string(),
                    p["subtotal"].as_i64().unwrap_or(-1),
                )
            })
            .collect(),
        None => vec![(
            raw["sold_by_name"].as_str().unwrap_or("nobody").to_string(),
            raw["subtotal"].as_i64().unwrap_or(-1),
        )],
    };
    people.sort();
    people
}

/// the second round handed over on its own.
#[tokio::test]
async fn each_round_goes_to_who_brought_it() {
    let (core, _token, second, bill) = first_round_was_omars().await;
    core.order_flow_hand_over_pick(second, brought_by("mona"))
        .await
        .unwrap();
    assert_eq!(
        served(&core, &bill),
        [("Mona".to_string(), 5_000), ("Omar".to_string(), 15_000)]
    );
}

/// "Hand over all · 1" on the Done card, naming Mona for what still waits.
#[tokio::test]
async fn hand_over_all_leaves_a_served_round_with_who_brought_it() {
    let (core, token, _second, bill) = first_round_was_omars().await;
    core.order_flow_close_all_pick(token, brought_by("mona"))
        .await
        .unwrap();
    assert_eq!(
        served(&core, &bill),
        [("Mona".to_string(), 5_000), ("Omar".to_string(), 15_000)]
    );
}

// ── A booked party seated at the wrong table ────────────────────────────────

/// Pull until this till has all the server has: a pull already on its way may
/// have left before the last change.
async fn caught_up(world: &World, core: &MadarCore) {
    core.set_online(true);
    let next = format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH);
    while core.store.kv_get(&next).unwrap() != Some(world.seq.load(SeqCst).to_string()) {
        core.pull(false).await.unwrap();
    }
}

/// Tables 3, 5 and 9, all free, on a till that holds the server's whole floor.
async fn room() -> (Arc<World>, Stub, Arc<MadarCore>) {
    let (world, stub, core, _till) = shop().await;
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            &madar_time::OffsetDateTime::now_utc()
                .unix_millis()
                .to_string(),
        )
        .unwrap();
    for t in ["3", "5", "9"] {
        world.put("floor_table", &uid(t), json!({ "id": uid(t), "branch_id": testkit::BRANCH, "label": t, "seats": 4, "status": "free", "is_active": true }));
    }
    caught_up(&world, &core).await;
    (world, stub, core)
}

/// Mona has a booking for now; tables 3, 5 and 9 are free.
async fn mona_booked() -> (Arc<World>, Stub, Arc<MadarCore>, String) {
    let (world, stub, core) = room().await;
    let id = uid("mona's booking");
    let ends =
        (madar_time::OffsetDateTime::now_utc() + madar_time::Duration::minutes(90)).rfc3339();
    world.put("booking", &id, json!({ "id": id, "branch_id": testkit::BRANCH, "status": "confirmed", "guest_name": "Mona", "guest_phone": "01000000000",
        "party_size": 2, "starts_at": now(), "ends_at": ends, "held_from": now(), "created_at": now(), "updated_at": now(), "locale": "ar",
        "needs_table": false, "phone_verified": true, "source": "phone", "table_ids": [uid("3")], "table_labels": ["3"] }));
    caught_up(&world, &core).await;
    assert_eq!(
        core.list_arrivals().unwrap().len(),
        1,
        "she is on the Arrivals list"
    );
    (world, stub, core, id)
}

/// How table 5 reads once this till has heard the latest from the server.
async fn table_five(world: &World, core: &Arc<MadarCore>) -> String {
    flush(core).await;
    // Another tablet seats somebody at 9: any news brings the server's floor.
    world.table_is(&uid("9"), "seated");
    caught_up(world, core).await;
    core.floor_layout()
        .unwrap()
        .tables
        .into_iter()
        .find(|t| t.label == "5")
        .unwrap()
        .status
}

/// seated once, at the table she gets.
#[tokio::test]
async fn a_booked_party_is_seated_on_every_screen() {
    let (world, _stub, core, mona) = mona_booked().await;
    core.seat_booking(mona, Some(uid("5"))).await.unwrap();
    assert_eq!(table_five(&world, &core).await, "seated");
}

/// Seated at 3 by mistake, "Unseat", then "Seat a booking here" at 5.
#[tokio::test]
async fn a_booked_party_seated_at_the_wrong_table_is_seated_again() {
    let (world, _stub, core, mona) = mona_booked().await;
    core.seat_booking(mona.clone(), Some(uid("3")))
        .await
        .unwrap();
    assert_eq!(table_five(&world, &core).await, "free");
    core.unseat_table(uid("3")).await.unwrap();
    flush(&core).await;
    caught_up(&world, &core).await;
    assert_eq!(
        core.list_arrivals().unwrap().len(),
        1,
        "the list still offers her"
    );
    assert!(core.list_arrivals().unwrap()[0].needs_table);
    core.seat_booking(mona.clone(), Some(uid("5")))
        .await
        .unwrap();
    assert_eq!(table_five(&world, &core).await, "seated");
    // She sits there now: not at a third.
    let said = core.seat_booking(mona, Some(uid("3"))).await;
    assert!(said.is_err(), "{said:?}");
    let at: Vec<Value> = world
        .applied
        .lock()
        .unwrap()
        .iter()
        .filter(|e| e["op"] == "seat_booking")
        .map(|e| e["request"]["table_ids"].clone())
        .collect();
    assert_eq!(at, [json!([uid("3")]), json!([uid("5")])]);
}

/// "Not here yet", then she comes and is seated: every screen follows, on line
/// and off. The second seating is a new word, not the first one again.
#[tokio::test]
async fn a_party_put_back_to_waiting_is_seated_when_it_comes() {
    for up in [true, false] {
        let (world, _stub, core, mona) = mona_booked().await;
        if !up {
            offline(&world, &core);
        }
        core.seat_booking(mona.clone(), Some(uid("5")))
            .await
            .unwrap();
        if up {
            assert_eq!(table_five(&world, &core).await, "seated");
        }
        assert!(core.unseat_booking(mona.clone(), false).await.unwrap());
        let b = core.list_arrivals().unwrap().remove(0);
        assert_eq!((b.status.as_str(), b.needs_table), ("confirmed", false));
        assert_eq!(b.table_ids, vec![uid("3")], "where she was booked");
        if up {
            assert_eq!(table_five(&world, &core).await, "free");
            assert_eq!(core.list_arrivals().unwrap()[0].status, "confirmed");
        }
        core.seat_booking(mona, Some(uid("5"))).await.unwrap();
        world.up.store(true, SeqCst);
        assert_eq!(table_five(&world, &core).await, "seated");
        assert_eq!(core.list_arrivals().unwrap()[0].status, "seated");
        assert!(core.store.pending().unwrap().is_empty(), "nothing stuck");
    }
}

/// The same with no connection the whole time: both seatings wait, in order.
#[tokio::test]
async fn seated_at_the_wrong_table_offline_is_put_right_offline() {
    let (world, _stub, core, mona) = mona_booked().await;
    offline(&world, &core);
    core.seat_booking(mona.clone(), Some(uid("3")))
        .await
        .unwrap();
    core.unseat_table(uid("3")).await.unwrap();
    core.seat_booking(mona, Some(uid("5"))).await.unwrap();
    world.up.store(true, SeqCst);
    assert_eq!(table_five(&world, &core).await, "seated");
    assert_eq!(core.list_arrivals().unwrap()[0].table_ids, vec![uid("5")]);
}

// ── A move that has to wait ─────────────────────────────────────────────────

/// A party at table 3 with a steak on its bill, all of it on the server; the
/// internet goes down and the host moves them to table 5.
async fn moved_offline() -> (Arc<World>, Stub, Arc<MadarCore>) {
    let (world, stub, core) = room().await;
    core.seat_table(uid("3"), Some(2)).await.unwrap();
    core.cart_add(Some(uid("3")), uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(Some(uid("3")), None, None, Some(2), None, None)
        .await
        .unwrap();
    flush(&core).await;
    caught_up(&world, &core).await;
    assert_eq!(party_is_at(&core).await, at("3"));
    offline(&world, &core);
    core.swap_tables(uid("3"), uid("5")).await.unwrap();
    assert_eq!(
        party_is_at(&core).await,
        at("5"),
        "moved at once on this till"
    );
    (world, stub, core)
}

/// The tables this till draws as seated, and the table it has the bill on.
async fn party_is_at(core: &MadarCore) -> (Vec<String>, Option<String>) {
    let tables = core.floor_layout().unwrap().tables;
    let bill = core.list_open_tickets().await.unwrap().remove(0).table_id;
    let seated = tables
        .iter()
        .filter(|t| t.status == "seated")
        .map(|t| t.label.clone())
        .collect();
    (
        seated,
        tables
            .iter()
            .find(|t| Some(&t.id) == bill.as_ref())
            .map(|t| t.label.clone()),
    )
}

fn at(table: &str) -> (Vec<String>, Option<String>) {
    (vec![table.to_string()], Some(table.to_string()))
}

/// the move is sent when the internet is back.
#[tokio::test]
async fn a_move_made_offline_lands() {
    let (world, _stub, core) = moved_offline().await;
    back_online(&world, &core);
    flush(&core).await;
    caught_up(&world, &core).await;
    assert_eq!(party_is_at(&core).await, at("5"));
}

/// Table 5 has plates on it, says another tablet: the server refuses the move.
fn five_is_dirty(world: &World) {
    world.table_is(&uid("5"), "dirty");
    world.refuse.lock().unwrap().insert("swap_tables".into(),
        (409, json!({ "error": "Conflict: Table has not been cleared since the last party", "code": "TABLE_DIRTY" })));
}

/// Refused later, when the internet is back: the bill must be where the server
/// and every other screen have it, beside its party.
#[tokio::test]
async fn a_move_refused_later_is_taken_back() {
    let (world, _stub, core) = moved_offline().await;
    five_is_dirty(&world);
    back_online(&world, &core);
    flush(&core).await;
    caught_up(&world, &core).await;
    let stuck: Vec<_> = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .map(|i| (i.op_type, i.status, i.last_error))
        .collect();
    assert_eq!(
        party_is_at(&core).await,
        at("3"),
        "one party, one table (stuck: {stuck:?})"
    );
}

// ── A waiter's bill, charged at the till ────────────────────────────────────

/// A waiter's tablet sends a steak while the internet is down, and the till
/// hears it over the shop's own network. The bill as the till knows it.
async fn a_waiters_bill(core: &Arc<MadarCore>) -> String {
    let tablet = testkit::offline_core("http://127.0.0.1:1", "").await;
    tablet
        .cart_add(None, uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    let bill = tablet
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    for op in said_on_the_lan(&tablet)
        .into_iter()
        .filter_map(|e| e.replay_op)
    {
        crate::mirror_replay_op(&core.store, &op);
    }
    let floor = core.list_open_tickets().await.unwrap();
    assert_eq!(
        floor.iter().map(|t| t.id.as_str()).collect::<Vec<_>>(),
        [bill.as_str()],
        "on the till's floor"
    );
    bill
}

/// The Charge sheet is up on the waiter's bill when the internet comes back.
#[tokio::test]
async fn a_waiters_bill_charged_as_it_lands_keeps_its_price_and_change() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = a_waiters_bill(&core).await;
    let shown = core
        .get_ticket(bill.clone())
        .await
        .unwrap()
        .bill
        .unwrap()
        .total_minor;
    back_online(&world, &core);
    flush(&core).await;
    caught_up(&world, &core).await;
    let order = charge(&core, &bill, &till, CASH, Some(shown + 5_000), Some(shown))
        .await
        .unwrap();
    let receipt = core
        .order_receipt_view(order.expect("online: the settle is answered"))
        .await
        .unwrap();
    assert_eq!(
        (receipt.total_minor, receipt.change_minor),
        (shown, 5_000),
        "total and change on the receipt"
    );
}

/// Charged offline; back online the payment has to wait a moment.
#[tokio::test]
async fn a_waiters_bill_paid_offline_does_not_come_back_unpaid() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = a_waiters_bill(&core).await;
    charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap();
    world.refuse.lock().unwrap().insert(
        "settle_open_ticket".into(),
        (503, json!({ "error": "try again" })),
    );
    back_online(&world, &core);
    flush(&core).await;
    caught_up(&world, &core).await;
    assert_eq!(
        core.list_open_tickets().await.unwrap().len(),
        0,
        "the guest has paid this bill"
    );
}

/// The floor is read at the very moment a queued bill's answer comes in: it is
/// on the floor, once.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_bill_that_lands_while_the_floor_is_read_is_there_once() {
    let (world, _stub, core, _till) = shop().await;
    offline(&world, &core);
    two_plates(&core).await;
    assert_eq!(core.bills_now().unwrap().1.len(), 1, "waiting to be sent");
    back_online(&world, &core);

    let sender = core.clone();
    let rt = tokio::runtime::Handle::current();
    crate::feed_reads::BETWEEN.with(|b| {
        *b.borrow_mut() = Some(Box::new(move || {
            std::thread::spawn(move || rt.block_on(flush(&sender)))
                .join()
                .unwrap();
        }));
    });
    let (rows, bills) = tokio::task::block_in_place(|| core.bills_now()).unwrap();
    assert_eq!(core.store.pending().unwrap().len(), 0, "it landed meanwhile");
    assert_eq!(rows.len(), 1, "and its row was read");
    assert_eq!(bills.len(), 1, "shown once");
}

// ── A bill this till does not know ──────────────────────────────────────────

/// Paid or voided on another till while the sheet was up: it has no price here,
/// so no money is taken for it.
#[tokio::test]
async fn a_bill_this_till_cannot_find_is_not_charged() {
    let (_world, _stub, core, till) = shop().await;
    let err = charge(&core, &uid("gone"), &till, CASH, None, Some(20_000))
        .await
        .unwrap_err();
    assert!(
        matches!(&err, crate::CoreError::Validation { field, .. } if field == "bill_changed"),
        "{err:?}"
    );
    assert!(ledger_rows(&core).is_empty());
}
