//! Items voided on a paid sale, a refund and a pay-out by any ways of paying:
//! what the drawer, the report, the receipt and the queue say of them, and what
//! happens when a person presses twice, is late, or the server is an older one.

use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Arc, Mutex};

use madar_time::ext::*;
use serde_json::{json, Value};

use crate::giveback::MoneyLeg;
use crate::ledger::{self, Origin, T_ORDER, T_REFUND};
use crate::offline_b_tests::{ring, seed_methods, CASH};
use crate::orders::RefundLinePick;
use crate::testkit::{self, Stub, StubResponse};
use crate::MadarCore;

const SALE: &str = "00000000-0000-0000-0000-00000000d001";
const LATTE: &str = "00000000-0000-0000-0000-00000000f001";
const CAKE: &str = "00000000-0000-0000-0000-00000000f002";
const WATER: &str = "00000000-0000-0000-0000-00000000f003";

fn leg(method: &str, amount_minor: i64) -> MoneyLeg {
    MoneyLeg {
        method: method.into(),
        amount_minor,
    }
}

fn pick(id: &str, qty: i32) -> RefundLinePick {
    RefundLinePick {
        order_item_id: id.into(),
        qty,
    }
}

fn line(id: &str, name: &str, qty: i64, total: i64) -> Value {
    json!({ "id": id, "order_id": SALE, "menu_item_id": id, "item_name": name, "name_translations": {},
        "size_label": null, "quantity": qty, "unit_price": total / qty, "line_total": total,
        "cost_missing": false, "deductions_snapshot": [], "addons": [], "optionals": [] })
}

/// A paid sale the server has: two lattes of 30.00, a cake of 40.00 and a free
/// water; `legs` paid its 100.00, `tip` in cash on top.
fn paid(core: &MadarCore, till: &str, legs: &[(&str, i64)], tip: i64) {
    let legs: Vec<Value> = legs
        .iter()
        .map(|(m, a)| json!({ "method": m, "amount": a, "is_cash": *m == "Cash" }))
        .collect();
    let method = if legs.len() == 1 {
        legs[0]["method"].clone()
    } else {
        json!("mixed")
    };
    let row = json!({ "id": SALE, "branch_id": testkit::BRANCH, "till_id": till, "shift_id": till,
        "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": "DT-1",
        "display_number": "7", "status": "completed", "order_type": "takeaway", "payment_method": method,
        "payment_legs": legs, "subtotal": 10_000, "tax_amount": 0, "total_amount": 10_000,
        "discount_amount": 0, "discount_value": 0, "delivery_fee": 0, "service_charge_amount": 0,
        "amount_tendered": 10_000, "change_given": 0, "tip_amount": tip, "tip_payment_method": "Cash",
        "tip_is_cash": true, "idempotency_key": SALE, "created_at": madar_time::OffsetDateTime::now_utc().rfc3339(),
        "timezone": "Africa/Cairo", "price_flagged": false,
        "items": [line(LATTE, "Latte", 2, 6_000), line(CAKE, "Cake", 1, 4_000), line(WATER, "Water", 1, 0)] });
    core.store
        .with_tx(|tx| {
            ledger::write_row(tx, T_ORDER, SALE, &row, Origin::Feed(1), None)?;
            Ok(())
        })
        .unwrap();
}

/// Money another till gave back on it.
fn elsewhere(core: &MadarCore, id: &str, kind: &str, line: &str, qty: i64, amount: i64) {
    core.store
        .with_tx(|tx| {
            ledger::write_row(tx, T_REFUND, id, &json!({ "id": id, "order_id": SALE, "till_id": "t-other",
                "amount": amount, "method": "Cash", "is_cash": true, "kind": kind,
                "issued_at": madar_time::OffsetDateTime::now_utc().rfc3339(),
                "lines": [{ "order_item_id": line, "item_name": "x", "quantity": qty, "amount": amount, "restock": true }] }),
                Origin::Feed(2), None)?;
            Ok(())
        })
        .unwrap();
}

/// Offline, with 500.00 in the drawer.
async fn till(base: &str) -> (Arc<MadarCore>, String) {
    let core = testkit::offline_core(base, "").await;
    seed_methods(&core);
    let till = core.open_till(50_000, None).await.unwrap().till.unwrap().id;
    (core, till)
}

fn queued(core: &MadarCore, op: &str) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == op)
        .map(|i| serde_json::from_str(&i.payload).unwrap())
        .collect()
}

async fn void(
    core: &MadarCore,
    act: &str,
    lines: Option<Vec<RefundLinePick>>,
    legs: Vec<MoneyLeg>,
) -> Result<(), crate::error::CoreError> {
    core.void_lines(
        act.into(),
        SALE.into(),
        lines,
        legs,
        "mistake".into(),
        None,
        None,
    )
    .await
}

// ── items voided on a paid sale ─────────────────────────────────────────────

/// One latte of two: its money leaves the drawer, the sale stands with the
/// rest, and the drawer, the report, History and the receipt all say so.
#[tokio::test]
async fn one_item_of_a_paid_sale_is_voided() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let sheet = core.void_sheet(SALE.into()).await.unwrap();
    assert_eq!(
        sheet.lines.iter().map(|l| l.left_qty).collect::<Vec<_>>(),
        [2, 1, 1]
    );
    assert!(sheet.whole_only.is_none() && !sheet.nothing_left);

    let due = core
        .void_due(SALE.into(), Some(vec![pick(LATTE, 1)]))
        .await
        .unwrap();
    assert_eq!((due.handed_minor, due.whole), (3_000, false));
    assert_eq!(due.legs, vec![leg("Cash", 3_000)]);

    void(&core, &core.new_act(), Some(vec![pick(LATTE, 1)]), due.legs)
        .await
        .unwrap();

    let sent = queued(&core, "void_lines");
    assert_eq!(sent.len(), 1);
    let request = &sent[0]["request"];
    assert_eq!(request["till_id"], json!(till));
    assert_eq!(
        request["legs"],
        json!([{ "method": "Cash", "amount": 3_000 }])
    );
    assert_eq!(request["lines"][0]["order_item_id"], json!(LATTE));
    assert_eq!(request["lines"][0]["quantity"], json!(1));

    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000 + 10_000 - 3_000);
    assert_eq!((r.voids_issued_minor, r.voids_issued_count), (3_000, 1));
    assert_eq!((r.refunds_issued_minor, r.refunds_issued_count), (0, 0));

    let o = core.list_till_orders().await.unwrap().remove(0);
    assert_eq!(o.status, "completed");
    let left = core.void_sheet(SALE.into()).await.unwrap();
    assert_eq!(left.lines[0].left_qty, 1);
    assert!(left.touched);

    let paper = core.order_receipt_view(SALE.into()).await.unwrap();
    assert!(!paper.is_voided);
    let voided = paper.voided.expect("the paper says what was voided");
    assert_eq!(voided.total_left_minor, 7_000);
    assert_eq!(
        (voided.lines[0].name.as_str(), voided.lines[0].qty),
        ("Latte", 1)
    );
    assert_eq!(voided.ways[0].amount_minor, 3_000);
}

/// All of it, the way the guest paid: the void a till always sent, so any
/// server takes it.
#[tokio::test]
async fn everything_the_way_it_was_paid_is_todays_void() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let due = core.void_due(SALE.into(), None).await.unwrap();
    assert!(due.whole);
    void(&core, &core.new_act(), None, due.legs).await.unwrap();
    assert_eq!(queued(&core, "void_order").len(), 1);
    assert!(queued(&core, "void_lines").is_empty());
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000);
    assert_eq!(
        r.voids_issued_count, 0,
        "the sale is off, nothing was handed out"
    );
}

/// All of it, half by another way: the sale reads voided, and only the cash of
/// it leaves the drawer. The tip goes with it.
#[tokio::test]
async fn everything_by_two_ways_leaves_only_its_cash() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 500);
    let due = core.void_due(SALE.into(), None).await.unwrap();
    assert_eq!((due.amount_minor, due.tip_minor), (10_000, 500));
    void(
        &core,
        &core.new_act(),
        None,
        vec![leg("Cash", 4_500), leg("Card", 6_000)],
    )
    .await
    .unwrap();
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000 + 10_000 + 500 - 4_500);
    assert_eq!(
        (
            r.voids_issued_minor,
            r.voids_issued_cash_minor,
            r.voids_issued_count
        ),
        (10_500, 4_500, 1),
        "one act, whatever ways it went"
    );
    let o = core.list_till_orders().await.unwrap().remove(0);
    assert_eq!(o.status, "voided");
    assert!(
        core.order_receipt_view(SALE.into())
            .await
            .unwrap()
            .is_voided
    );
    assert!(core.void_sheet(SALE.into()).await.unwrap().nothing_left);
}

/// Pressed twice, one act. Amounts that do not add up, or that were worked out
/// before another till took the item, move nothing.
#[tokio::test]
async fn a_press_again_and_a_late_press_move_no_money() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let latte = || Some(vec![pick(LATTE, 1)]);
    assert!(
        void(&core, &core.new_act(), latte(), vec![leg("Cash", 2_999)])
            .await
            .is_err()
    );
    let twice = vec![leg("Cash", 1_000), leg("Cash", 2_000)];
    assert!(void(&core, &core.new_act(), latte(), twice).await.is_err());
    assert!(
        void(&core, &core.new_act(), Some(vec![]), vec![])
            .await
            .is_err(),
        "nothing picked"
    );
    assert!(core
        .store
        .pending()
        .unwrap()
        .iter()
        .all(|i| i.op_type == "open_till"));

    let act = core.new_act();
    for _ in 0..2 {
        void(&core, &act, latte(), vec![leg("Cash", 3_000)])
            .await
            .unwrap();
    }
    assert_eq!(queued(&core, "void_lines").len(), 1);
    assert_eq!(core.till_report().await.unwrap().voids_issued_minor, 3_000);

    // The cake, voided by another till while this sheet was open.
    let due = core
        .void_due(SALE.into(), Some(vec![pick(CAKE, 1)]))
        .await
        .unwrap();
    elsewhere(&core, "r-far", "void", CAKE, 1, 4_000);
    let late = void(&core, &core.new_act(), Some(vec![pick(CAKE, 1)]), due.legs).await;
    assert!(late.is_err());
    assert_eq!(queued(&core, "void_lines").len(), 1, "nothing more moved");
}

/// A free item gives nothing back and is still taken off, stock and all.
#[tokio::test]
async fn a_free_item_is_voided_for_nothing() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let due = core
        .void_due(SALE.into(), Some(vec![pick(WATER, 1)]))
        .await
        .unwrap();
    assert_eq!(due.handed_minor, 0);
    assert!(due.legs.is_empty());
    void(&core, &core.new_act(), Some(vec![pick(WATER, 1)]), vec![])
        .await
        .unwrap();
    let sheet = core.void_sheet(SALE.into()).await.unwrap();
    assert_eq!(sheet.lines[2].left_qty, 0);
    let r = core.till_report().await.unwrap();
    assert_eq!((r.expected_cash_minor, r.voids_issued_count), (60_000, 1));
}

/// All the money back is not the end of it: the free item left can still go,
/// and the tip goes with it. Only then does the sale read voided.
#[tokio::test]
async fn the_free_item_goes_last_and_the_tip_with_it() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 500);
    let status = async || {
        let o = core.list_till_orders().await.unwrap().remove(0);
        o.status
    };
    void(
        &core,
        &core.new_act(),
        Some(vec![pick(LATTE, 2), pick(CAKE, 1)]),
        vec![leg("Cash", 10_000)],
    )
    .await
    .unwrap();
    assert_ne!(status().await, "voided", "an item is left on it");
    assert!(!core.void_sheet(SALE.into()).await.unwrap().nothing_left);
    assert!(
        !core
            .order_receipt_view(SALE.into())
            .await
            .unwrap()
            .is_voided
    );
    let due = core.void_due(SALE.into(), None).await.unwrap();
    assert_eq!((due.amount_minor, due.tip_minor), (0, 500));
    void(&core, &core.new_act(), None, vec![leg("Cash", 500)])
        .await
        .unwrap();
    assert_eq!(status().await, "voided");
    assert!(core.void_sheet(SALE.into()).await.unwrap().nothing_left);
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000);
}

/// A combo goes whole, by its one line; what it was made of is not offered. As
/// the server books it (the header for nothing, each part for its share) it is
/// one line again, on the sheet and on the paper.
#[tokio::test]
async fn a_combo_is_voided_whole_and_reads_as_one() {
    const MEAL: &str = "00000000-0000-0000-0000-00000000f011";
    const BURGER: &str = "00000000-0000-0000-0000-00000000f012";
    const FRIES: &str = "00000000-0000-0000-0000-00000000f013";
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let part = |id: &str, name: &str, total: i64| {
        let mut l = line(id, name, 1, total);
        l["line_kind"] = "combo_part".into();
        l["combo_line_id"] = MEAL.into();
        l
    };
    core.store
        .with_tx(|tx| {
            let mut row = ledger::local::stored_raw(tx, T_ORDER, SALE)?.unwrap();
            let mut meal = line(MEAL, "Meal", 1, 0);
            meal["line_kind"] = "combo".into();
            row["items"] = json!([
                line(CAKE, "Cake", 1, 4_000),
                meal,
                part(BURGER, "Burger", 4_500),
                part(FRIES, "Fries", 1_500)
            ]);
            ledger::write_row(tx, T_ORDER, SALE, &row, Origin::Feed(3), None)?;
            Ok(())
        })
        .unwrap();
    let sheet = core.void_sheet(SALE.into()).await.unwrap();
    let names: Vec<&str> = sheet.lines.iter().map(|l| l.name.as_str()).collect();
    assert_eq!(names, ["Cake", "Meal"]);
    let one = Some(vec![pick(BURGER, 1)]);
    assert!(
        core.void_due(SALE.into(), one).await.is_err(),
        "a part alone"
    );
    let due = core
        .void_due(SALE.into(), Some(vec![pick(MEAL, 1)]))
        .await
        .unwrap();
    assert_eq!(due.amount_minor, 6_000);

    // Another till voided it, and the server sent its rows.
    core.store
        .with_tx(|tx| {
            let of = |id: &str, name: &str, amount: i64| {
                json!({ "order_item_id": id, "item_name": name, "quantity": 1,
                        "amount": amount, "restock": true })
            };
            let row = json!({ "id": "r-meal", "order_id": SALE, "till_id": "t-other",
                "amount": 6_000, "method": "Cash", "is_cash": true, "kind": "void",
                "issued_at": madar_time::OffsetDateTime::now_utc().rfc3339(),
                "lines": [of(MEAL, "Meal", 0), of(BURGER, "Burger", 4_500), of(FRIES, "Fries", 1_500)] });
            ledger::write_row(tx, T_REFUND, "r-meal", &row, Origin::Feed(4), None)?;
            Ok(())
        })
        .unwrap();
    let paper = core.order_receipt_view(SALE.into()).await.unwrap();
    let gone = paper.voided.unwrap();
    assert_eq!(gone.lines.len(), 1);
    assert_eq!(
        (gone.lines[0].name.as_str(), gone.lines[0].amount_minor),
        ("Meal", 6_000)
    );
    assert_eq!(gone.total_left_minor, 4_000);
    let sheet = core.void_sheet(SALE.into()).await.unwrap();
    assert_eq!(sheet.lines[1].left_qty, 0);
}

/// With no till open there is no drawer for it to leave, and it says so.
#[tokio::test]
async fn items_are_voided_out_of_an_open_till() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    paid(
        &core,
        "00000000-0000-0000-0000-0000000000e9",
        &[("Cash", 10_000)],
        0,
    );
    let e = void(
        &core,
        &core.new_act(),
        Some(vec![pick(LATTE, 1)]),
        vec![leg("Cash", 3_000)],
    )
    .await
    .unwrap_err();
    assert!(format!("{e:?}").contains("Open your till first"), "{e:?}");
}

/// A sale still waiting to be sent: its lines have the ids the server will give
/// them, and the void waits behind it.
#[tokio::test]
async fn an_item_of_a_sale_not_sent_yet_is_voided_behind_it() {
    let (core, _) = till("http://127.0.0.1:1").await;
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    let id = sale.local_order_id.clone();
    let sheet = core.void_sheet(id.clone()).await.unwrap();
    assert!(sheet.whole_only.is_none(), "{sheet:?}");
    let line =
        madar_sync::sale_lines::sale_line_id(testkit::ORG.parse().unwrap(), id.parse().unwrap(), 0);
    assert_eq!(sheet.lines[0].order_item_id, line.to_string());
    let due = core
        .void_due(id.clone(), Some(vec![pick(&line.to_string(), 1)]))
        .await
        .unwrap();
    core.void_lines(
        core.new_act(),
        id.clone(),
        Some(vec![pick(&line.to_string(), 1)]),
        vec![leg("Card", due.handed_minor)],
        "mistake".into(),
        None,
        None,
    )
    .await
    .unwrap();
    let items = core.store.pending().unwrap();
    let sale_op = items.iter().find(|i| i.op_type == "create_order").unwrap();
    let act = items.iter().find(|i| i.op_type == "void_lines").unwrap();
    assert_eq!(act.depends_on_seq, Some(sale_op.seq));
    assert!(core.store.must_wait(act).unwrap());
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000 + sale.total_minor);
    assert_eq!(r.voids_issued_minor, sale.total_minor);
}

// ── a refund by several ways ────────────────────────────────────────────────

/// Two ways are one refund; one way is the refund a till always sent.
#[tokio::test]
async fn a_refund_by_two_ways_is_one_refund() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Card", 7_000), ("Cash", 3_000)], 0);
    assert_eq!(
        core.refund_way(SALE.into(), 10_000).await.unwrap().len(),
        2,
        "the way the guest paid"
    );
    let refund = |act: String, legs: Vec<MoneyLeg>| {
        let core = core.clone();
        async move {
            core.refund_by(
                Some(act),
                SALE.into(),
                legs,
                "customer".into(),
                None,
                vec![],
                None,
                None,
            )
            .await
        }
    };
    refund(core.new_act(), vec![leg("Cash", 1_000), leg("Card", 1_500)])
        .await
        .unwrap();
    let sent = queued(&core, "refund_split");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["request"]["legs"].as_array().unwrap().len(), 2);
    let r = core.till_report().await.unwrap();
    assert_eq!(
        (
            r.refunds_issued_minor,
            r.refunds_issued_cash_minor,
            r.refunds_issued_count
        ),
        (2_500, 1_000, 1)
    );
    assert_eq!(r.voids_issued_count, 0);
    let back = core.list_order_refunds(SALE.into()).await.unwrap();
    assert_eq!(back.refundable_remaining_minor, 7_500);

    refund(core.new_act(), vec![leg("Card", 500)])
        .await
        .unwrap();
    assert_eq!(queued(&core, "refund_order").len(), 1);
}

// ── a pay-out by several ways ───────────────────────────────────────────────

/// Only its cash leaves the drawer, it is one line of the ledger, and pressed
/// twice it is one. All cash is the pay-out a till always sent.
#[tokio::test]
async fn a_pay_out_by_two_ways_takes_only_its_cash() {
    let (core, _) = till("http://127.0.0.1:1").await;
    let act = core.new_act();
    for _ in 0..2 {
        core.record_pay_out_by(
            act.clone(),
            vec![leg("Cash", 2_000), leg("Card", 3_000)],
            "milk".into(),
            "expense".into(),
            None,
            None,
        )
        .await
        .unwrap();
    }
    assert_eq!(queued(&core, "pay_out").len(), 1);
    assert!(queued(&core, "cash_movement").is_empty());
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 48_000);
    assert_eq!(r.cash_out_minor, 2_000);
    assert_eq!(r.payouts_other, vec![leg("Card", 3_000)]);
    let m = core.list_cash_movements().await.unwrap();
    assert_eq!(m.len(), 1, "{m:?}");
    assert_eq!((m[0].amount_minor, m[0].cash_minor), (-5_000, -2_000));
    assert_eq!(m[0].legs.len(), 2);

    core.record_pay_out_by(
        core.new_act(),
        vec![leg("Cash", 1_000)],
        "ice".into(),
        "expense".into(),
        None,
        None,
    )
    .await
    .unwrap();
    assert_eq!(queued(&core, "cash_movement").len(), 1);
    assert_eq!(
        core.till_report().await.unwrap().expected_cash_minor,
        47_000
    );
}

/// None of it cash: the drawer does not move at all.
#[tokio::test]
async fn a_pay_out_with_no_cash_leaves_the_drawer_alone() {
    let (core, _) = till("http://127.0.0.1:1").await;
    core.record_pay_out_by(
        core.new_act(),
        vec![leg("Card", 3_000)],
        "rent".into(),
        "expense".into(),
        None,
        None,
    )
    .await
    .unwrap();
    let r = core.till_report().await.unwrap();
    assert_eq!((r.expected_cash_minor, r.cash_out_minor), (50_000, 0));
    assert_eq!(core.list_cash_movements().await.unwrap().len(), 1);
}

// ── the server ──────────────────────────────────────────────────────────────

/// Online, both ops the stub answers by `reply` (op, times seen).
async fn served(
    reply: impl Fn(&str, usize) -> StubResponse + Send + Sync + 'static,
) -> (Stub, Arc<MadarCore>, String) {
    let seen: Mutex<Vec<String>> = Mutex::default();
    let up = Arc::new(AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let op = r.json()["op"].as_str().unwrap_or("").to_string();
        let mut seen = seen.lock().unwrap();
        seen.push(op.clone());
        let times = seen.iter().filter(|o| **o == op).count();
        Some(reply(&op, times))
    })
    .await;
    let (core, till) = till(&stub.base).await;
    core.api.set_bearer(Some("test-token".into()));
    paid(&core, &till, &[("Cash", 10_000)], 0);
    void(
        &core,
        &core.new_act(),
        Some(vec![pick(LATTE, 1)]),
        vec![leg("Cash", 3_000)],
    )
    .await
    .unwrap();
    core.record_pay_out_by(
        core.new_act(),
        vec![leg("Card", 700)],
        "rent".into(),
        "expense".into(),
        None,
        None,
    )
    .await
    .unwrap();
    up.store(true, SeqCst);
    core.set_online(true);
    (stub, core, till)
}

async fn send(core: &MadarCore) {
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
}

fn of(stub: &Stub, op: &str) -> Vec<Value> {
    stub.requests("/sync/replay")
        .iter()
        .map(|r| r.json())
        .filter(|b| b["op"] == op)
        .collect()
}

/// A server released before these acts refuses them as unknown. Nothing is
/// lost, the drawer still counts them, the queue says why in words, and what
/// waits behind them goes. They are sent again by themselves once it is
/// updated, under the ids they always had.
#[tokio::test]
async fn an_older_server_keeps_the_acts_waiting() {
    let updated = Arc::new(AtomicBool::new(false));
    let new = updated.clone();
    let (stub, core, _) = served(move |op, _| match op {
        "void_lines" | "pay_out" | "refund_split" if !new.load(SeqCst) => StubResponse::text(
            400,
            &format!(r#"{{"error":"Bad request: Json deserialize error: unknown variant `{op}`, expected one of `open_till`, `create_order`"}}"#),
        ),
        _ => StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4().to_string() })),
    })
    .await;
    ring(&core, 1_000, CASH, 2_000).await;
    send(&core).await;
    let s = core.sync_status();
    assert_eq!((s.pending_outbox, s.dead_outbox), (0, 2));
    assert_eq!(
        of(&stub, "create_order").len(),
        1,
        "the sale behind them went"
    );
    assert_eq!(
        of(&stub, "void_lines").len(),
        1,
        "asked once, not over and over"
    );
    let words = crate::i18n::tr("en", "giveback.old_server");
    let list = core.list_outbox().unwrap();
    assert_eq!(
        list.iter()
            .filter(|i| format!("{i:?}").contains(&words))
            .count(),
        2,
        "{list:?}"
    );
    let r = core.till_report().await.unwrap();
    assert_eq!(r.voids_issued_minor, 3_000, "the money is out either way");

    updated.store(true, SeqCst);
    send(&core).await;
    assert_eq!(of(&stub, "void_lines").len(), 1, "not before its time");
    for (key, _) in core.store.kv_list_prefix("giveback:old_server:").unwrap() {
        core.store.kv_put(&key, "0").unwrap();
    }
    send(&core).await;
    let voids = of(&stub, "void_lines");
    assert_eq!(voids.len(), 2);
    assert_eq!(voids[0]["request"]["id"], voids[1]["request"]["id"]);
    assert_eq!(core.sync_status().dead_outbox, 0);
}

/// The answer is lost on its way back: the same act is asked again.
#[tokio::test]
async fn a_lost_answer_is_asked_again_as_the_same_act() {
    let (stub, core, _) = served(|op, times| {
        if op == "void_lines" && times == 1 {
            return StubResponse::hangup();
        }
        StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4().to_string() }))
    })
    .await;
    send(&core).await;
    let voids = of(&stub, "void_lines");
    assert_eq!(voids.len(), 2);
    assert_eq!(voids[0]["request"], voids[1]["request"]);
    assert_eq!(core.till_report().await.unwrap().voids_issued_minor, 3_000);
}

/// The sale itself is refused: its void does not go out alone.
#[tokio::test]
async fn a_void_stays_with_a_sale_the_server_refused() {
    let stub = Stub::start(|r| {
        r.path
            .starts_with("/sync/replay")
            .then(|| match r.json()["op"].as_str().unwrap_or("") {
                "create_order" => StubResponse::json(422, json!({ "error": "no such item" })),
                _ => StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4().to_string() })),
            })
    })
    .await;
    let (core, _) = till(&stub.base).await;
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    let id = sale.local_order_id;
    let due = core.void_due(id.clone(), None).await.unwrap();
    core.void_lines(
        core.new_act(),
        id,
        None,
        vec![leg("Card", due.handed_minor)],
        "mistake".into(),
        None,
        None,
    )
    .await
    .unwrap();
    core.api.set_bearer(Some("test-token".into()));
    core.set_online(true);
    send(&core).await;
    assert_eq!(of(&stub, "create_order").len(), 1);
    assert!(of(&stub, "void_lines").is_empty(), "it stays with its sale");
    let kept = core.store.list_active().unwrap();
    assert!(kept.iter().any(|i| i.op_type == "void_lines"), "{kept:?}");
}

// ── the ways offered ────────────────────────────────────────────────────────

/// The Charge sheet's ways, named as the act names them. The guest's own way is
/// there though the shop switched it off since, and cash always.
#[tokio::test]
async fn the_ways_are_the_shops_and_the_guests_own() {
    let (core, _) = till("http://127.0.0.1:1").await;
    let ids = |used: Vec<String>| -> Vec<String> {
        core.money_ways(used)
            .unwrap()
            .into_iter()
            .map(|m| m.id)
            .collect()
    };
    assert_eq!(ids(vec![]), ["Cash", "Card"]);
    assert_eq!(ids(vec!["Wallet".into()]), ["Cash", "Card", "Wallet"]);
    core.store
        .kv_put(
            crate::menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":false},
                 {"id":"00000000-0000-0000-0000-0000000000e2","name":"Card","is_cash":false,"is_active":true}]"##,
        )
        .unwrap();
    assert_eq!(ids(vec![]), ["Card"]);
    assert_eq!(ids(vec!["cash".into()]), ["Card", "Cash"]);
}

// ── a shop with a main device ───────────────────────────────────────────────

/// Two tills of a shop with a main device, one paid sale of 100.00 on both and
/// known to the main device.
async fn two(may: &[madar_hub::Act]) -> (crate::testkit::Stub, Vec<Arc<MadarCore>>) {
    use crate::hub_run_tests as hub;
    let stub = crate::branch_hub_tests::server(Arc::default()).await;
    let shop = hub::shop(&stub, 2).await;
    hub::pass(&[&shop[0], &shop[1]], 25).await;
    for core in &shop {
        crate::hub_ask_tests::may(core, crate::testkit::TELLER, may);
        seed_methods(core);
        // A till on each; the main device lets one person open only one.
        let till = uuid::Uuid::new_v4().to_string();
        crate::till::save(
            &core.store,
            &crate::till::TillRecord {
                id: till.clone(),
                branch_id: testkit::BRANCH.into(),
                teller_id: testkit::TELLER.into(),
                teller_name: "Sara".into(),
                opening_cash: 50_000,
                status: "open".into(),
                ..Default::default()
            },
        )
        .unwrap();
        paid(core, &till, &[("Cash", 10_000)], 500);
    }
    crate::hub_ask_tests::counter_sale_of(&shop[0], SALE, 10_000);
    hub::pass(&[&shop[0], &shop[1]], 2).await;
    (stub, shop)
}

/// Both tills give all of it back by two ways, before either heard of the
/// other: the money leaves once.
#[tokio::test(flavor = "multi_thread")]
async fn two_tills_of_a_shop_do_not_both_give_a_sale_back() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    let all = |core: Arc<MadarCore>| async move {
        let ways = vec![leg("Cash", 4_500), leg("Card", 6_000)];
        void(&core, &core.new_act(), None, ways).await
    };
    let both: [Result<_, _>; 2] = tokio::join!(all(shop[0].clone()), all(shop[1].clone())).into();
    assert_eq!(both.iter().filter(|r| r.is_ok()).count(), 1, "{both:?}");
    let sent = |c: &MadarCore| queued(c, "void_lines").len();
    assert_eq!(sent(&shop[0]) + sent(&shop[1]), 1);
}

/// One latte each on two tills is two voids: both are right.
#[tokio::test(flavor = "multi_thread")]
async fn one_item_each_on_two_tills_is_two_voids() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    for core in &shop {
        void(
            core,
            &core.new_act(),
            Some(vec![pick(LATTE, 1)]),
            vec![leg("Cash", 3_000)],
        )
        .await
        .unwrap();
        crate::hub_run_tests::pass(&[&shop[0], &shop[1]], 2).await;
        assert_eq!(queued(core, "void_lines").len(), 1);
    }
}

/// The same item on two tills that did not hear each other: the second is told
/// how many are left, and nothing of it is queued.
#[tokio::test(flavor = "multi_thread")]
async fn one_item_is_not_voided_on_two_tills() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    let cake = |core: Arc<MadarCore>| async move {
        let ways = vec![leg("Cash", 4_000)];
        void(&core, &core.new_act(), Some(vec![pick(CAKE, 1)]), ways).await
    };
    let both: [Result<_, _>; 2] = tokio::join!(cake(shop[0].clone()), cake(shop[1].clone())).into();
    assert_eq!(both.iter().filter(|r| r.is_ok()).count(), 1, "{both:?}");
    let no = both.into_iter().find_map(Result::err).unwrap();
    assert!(format!("{no:?}").contains("HUB_ITEM_GONE"), "{no:?}");
    let sent = |c: &MadarCore| queued(c, "void_lines").len();
    assert_eq!(sent(&shop[0]) + sent(&shop[1]), 1);
}

/// One item on one till while the other voids the whole sale, neither having
/// heard: one of them is told, and the guest is not paid for the item twice.
#[tokio::test(flavor = "multi_thread")]
async fn an_item_and_the_whole_sale_are_not_both_given_back() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    let (a, b) = (shop[0].clone(), shop[1].clone());
    let (item, whole) = tokio::join!(
        async {
            let ways = vec![leg("Cash", 4_000)];
            void(&a, &a.new_act(), Some(vec![pick(CAKE, 1)]), ways).await
        },
        b.void_order_approved(SALE.into(), "mistake".into(), None, true, None),
    );
    let no = match (item, whole) {
        (Ok(()), Err(e)) => (e, "HUB_REFUND_TOO_BIG", "60.00"),
        (Err(e), Ok(())) => (e, "HUB_SALE_VOIDED", ""),
        both => panic!("{both:?}"),
    };
    let said = format!("{:?}", no.0);
    assert!(said.contains(no.1) && said.contains(no.2), "{said}");
    let sent = queued(&a, "void_lines").len() + queued(&b, "void_order").len();
    assert_eq!(sent, 1);
}

/// Voiding an item is a void: the right to refund does not give it.
#[tokio::test(flavor = "multi_thread")]
async fn an_item_is_voided_by_who_may_void_the_sale() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::Refund]).await;
    let core = &shop[0];
    let ways = vec![leg("Cash", 4_000)];
    let e = void(core, &core.new_act(), Some(vec![pick(CAKE, 1)]), ways).await;
    assert!(e.is_err());
    assert!(queued(core, "void_lines").is_empty());
}

/// A free item gives no money back, and is asked for like any other: a void of
/// nothing is not a refund of nothing.
#[tokio::test(flavor = "multi_thread")]
async fn a_free_item_goes_where_the_shop_has_a_main_device() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    void(
        &shop[0],
        &shop[0].new_act(),
        Some(vec![pick(WATER, 1)]),
        vec![],
    )
    .await
    .unwrap();
    assert_eq!(queued(&shop[0], "void_lines").len(), 1);
}

// ── what a whole void says it hands back ────────────────────────────────────

/// Everything of the sale the server has, voided as a till always did.
async fn void_whole(core: &MadarCore, id: &str) {
    core.void_order_approved(id.into(), "mistake".into(), None, true, None)
        .await
        .unwrap();
}

/// The one queued send of `op`, as it goes on the wire.
fn on_the_wire(core: &MadarCore, op: &str) -> (crate::store::OutboxItem, Value) {
    let item = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == op)
        .unwrap();
    let env = core.replay_envelope(&item).ok().unwrap().0;
    (item, env)
}

/// The money about to leave, without the tip, of a sale the server has and of
/// one still waiting here.
#[tokio::test]
async fn a_whole_void_says_what_it_hands_back() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 500);
    void_whole(&core, SALE).await;
    let (_, env) = on_the_wire(&core, "void_order");
    assert_eq!(env["request"]["amount"], 10_000);

    let (core, _) = self::till("http://127.0.0.1:1").await;
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    void_whole(&core, &sale.local_order_id).await;
    let (_, env) = on_the_wire(&core, "void_order");
    assert_eq!(env["request"]["amount"], sale.total_minor);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_whole_void_says_it_where_the_shop_has_a_main_device() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
    void_whole(&shop[0], SALE).await;
    let (_, env) = on_the_wire(&shop[0], "void_order");
    assert_eq!(env["request"]["amount"], 10_000);
}

/// One queued by the version before says no amount: it goes as it always did.
/// And another till that keeps a copy sends the amount the first one said.
#[tokio::test]
async fn a_void_queued_before_the_update_goes_as_it_was() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    void_whole(&core, SALE).await;
    let (mut item, now) = on_the_wire(&core, "void_order");
    let mut old: Value = serde_json::from_str(&item.payload).unwrap();
    old.as_object_mut().unwrap().remove("amount");
    item.payload = old.to_string();
    let env = core.replay_envelope(&item).ok().unwrap().0;
    let mut same = now.clone();
    same["request"].as_object_mut().unwrap().remove("amount");
    assert_eq!(env, same);

    let (peer, _) = self::till("http://127.0.0.1:1").await;
    crate::mirror_replay_op(&peer.store, &now.to_string());
    let (_, sent) = on_the_wire(&peer, "lan_mirror");
    assert_eq!(sent["request"]["amount"], 10_000);
}

// ── a refund on a sale not sent yet ─────────────────────────────────────────

async fn refund(
    core: &MadarCore,
    id: &str,
    legs: Vec<MoneyLeg>,
    lines: Vec<RefundLinePick>,
) -> Result<(), crate::error::CoreError> {
    let why = "customer_request".to_string();
    core.refund_by(
        Some(core.new_act()),
        id.into(),
        legs,
        why,
        None,
        lines,
        None,
        None,
    )
    .await
}

/// An item of it goes back by one way or by two, behind the sale, and is not
/// offered twice.
#[tokio::test]
async fn an_item_of_a_sale_not_sent_yet_is_refunded_behind_it() {
    for (op, ways) in [("refund_order", 1), ("refund_split", 2)] {
        let (core, _) = till("http://127.0.0.1:1").await;
        let sale = ring(&core, 5_000, CASH, 10_000).await;
        let (id, total) = (sale.local_order_id.clone(), sale.total_minor);
        let line = core.refundable_lines(id.clone()).await.unwrap().remove(0);
        assert_eq!((line.refundable_qty, line.unit_share_minor), (1, total));
        let legs = match ways {
            1 => vec![leg("Card", total)],
            _ => vec![leg("Card", total - 1_000), leg("Cash", 1_000)],
        };
        refund(&core, &id, legs, vec![pick(&line.order_item_id, 1)])
            .await
            .unwrap();
        let items = core.store.pending().unwrap();
        let sale_op = items.iter().find(|i| i.op_type == "create_order").unwrap();
        let act = items.iter().find(|i| i.op_type == op).unwrap();
        assert_eq!(act.depends_on_seq, Some(sale_op.seq), "{op}");
        assert!(core.store.must_wait(act).unwrap());
        let left = core.refundable_lines(id.clone()).await.unwrap();
        assert_eq!(left[0].refundable_qty, 0);
        let due = core.list_order_refunds(id.clone()).await.unwrap();
        assert_eq!(due.refundable_remaining_minor, 0);
        let r = core.till_report().await.unwrap();
        let cash = if ways == 2 { 1_000 } else { 0 };
        assert_eq!(r.expected_cash_minor, 50_000 + total - cash);
        // What the sheet keeps the amount within, and the item itself.
        let again = vec![pick(&line.order_item_id, 1)];
        assert!(refund(&core, &id, vec![leg("Card", 1)], again)
            .await
            .is_err());
    }
}

/// Part of the money, no item said.
#[tokio::test]
async fn an_amount_of_a_sale_not_sent_yet_is_refunded_behind_it() {
    let (core, _) = till("http://127.0.0.1:1").await;
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    let id = sale.local_order_id;
    refund(&core, &id, vec![leg("Cash", 1_000)], vec![])
        .await
        .unwrap();
    let due = core.list_order_refunds(id).await.unwrap();
    assert_eq!(due.refundable_remaining_minor, sale.total_minor - 1_000);
}

/// The server had the sale and calls its line by an id of its own: the refund
/// names the sale and the line as the server does.
#[tokio::test]
async fn a_refund_names_the_line_as_the_server_does() {
    const ITS_SALE: &str = "00000000-0000-0000-0000-00000000d0aa";
    const ITS_LINE: &str = "00000000-0000-0000-0000-00000000f0aa";
    for (op, ways) in [("refund_order", 1), ("refund_split", 2)] {
        let stub = Stub::start(|r| {
            if r.path.starts_with(&format!("/orders/{ITS_SALE}")) {
                return Some(StubResponse::json(
                    200,
                    json!({ "id": ITS_SALE, "branch_id": testkit::BRANCH, "till_id": SALE, "shift_id": SALE,
                        "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7,
                        "status": "completed", "order_type": "takeaway", "payment_method": "Cash",
                        "payment_legs": [], "subtotal": 5_000, "tax_amount": 0, "total_amount": 5_000,
                        "discount_amount": 0, "discount_value": 0, "delivery_fee": 0, "service_charge_amount": 0,
                        "created_at": madar_time::OffsetDateTime::now_utc().rfc3339(),
                        "timezone": "Africa/Cairo", "price_flagged": false,
                        "items": [line(ITS_LINE, "Latte", 1, 5_000)] }),
                ));
            }
            r.path.starts_with("/sync/replay").then(|| {
                let id = match r.json()["op"].as_str() {
                    Some("create_order") => ITS_SALE.to_string(),
                    _ => uuid::Uuid::new_v4().to_string(),
                };
                StubResponse::json(200, json!({ "id": id }))
            })
        })
        .await;
        let (core, _) = till(&stub.base).await;
        let sale = ring(&core, 5_000, CASH, 10_000).await;
        let (id, total) = (sale.local_order_id, sale.total_minor);
        let line = core.refundable_lines(id.clone()).await.unwrap().remove(0);
        assert_ne!(line.order_item_id, ITS_LINE);
        let legs = match ways {
            1 => vec![leg("Card", total)],
            _ => vec![leg("Card", total - 1_000), leg("Cash", 1_000)],
        };
        refund(&core, &id, legs, vec![pick(&line.order_item_id, 1)])
            .await
            .unwrap();
        core.api.set_bearer(Some("test-token".into()));
        core.set_online(true);
        send(&core).await;
        let sent = of(&stub, op);
        assert_eq!(sent.len(), 1, "{op}");
        assert_eq!(sent[0]["request"]["order_id"], ITS_SALE);
        assert_eq!(sent[0]["request"]["lines"][0]["order_item_id"], ITS_LINE);
        assert!(sent[0].get("named").is_none());
    }
}

/// The server refused the sale: its refund does not go out alone.
#[tokio::test]
async fn a_refund_stays_with_a_sale_the_server_refused() {
    let stub = Stub::start(|r| {
        r.path
            .starts_with("/sync/replay")
            .then(|| match r.json()["op"].as_str().unwrap_or("") {
                "create_order" => StubResponse::json(422, json!({ "error": "no such item" })),
                _ => StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4().to_string() })),
            })
    })
    .await;
    let (core, _) = till(&stub.base).await;
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    let id = sale.local_order_id;
    let line = core.refundable_lines(id.clone()).await.unwrap().remove(0);
    let picked = vec![pick(&line.order_item_id, 1)];
    refund(&core, &id, vec![leg("Card", sale.total_minor)], picked)
        .await
        .unwrap();
    core.api.set_bearer(Some("test-token".into()));
    core.set_online(true);
    send(&core).await;
    assert_eq!(of(&stub, "create_order").len(), 1);
    assert!(
        of(&stub, "refund_order").is_empty(),
        "it stays with its sale"
    );
    let kept = core.store.list_active().unwrap();
    assert!(kept.iter().any(|i| i.op_type == "refund_order"), "{kept:?}");
}

/// The same with a main device: it is asked, and the item goes back once.
#[tokio::test(flavor = "multi_thread")]
async fn an_item_not_sent_yet_is_refunded_where_the_shop_has_a_main_device() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::Charge, Act::Refund]).await;
    let core = &shop[0];
    let sale = ring(core, 5_000, CASH, 10_000).await;
    let id = sale.local_order_id;
    let line = core.refundable_lines(id.clone()).await.unwrap().remove(0);
    let picked = || vec![pick(&line.order_item_id, 1)];
    let all = || vec![leg("Cash", sale.total_minor)];
    refund(core, &id, all(), picked()).await.unwrap();
    assert!(refund(core, &id, all(), picked()).await.is_err());
    assert_eq!(queued(core, "refund_order").len(), 1);
}

/// A whole void that handed back less than was left: the server calls the sale
/// voided (`all_voided_at`) while its status is still `completed`. It reads as
/// voided everywhere here, and the drawer is short only of what left it.
#[tokio::test]
async fn a_whole_void_that_gave_less_reads_as_voided() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let at = madar_time::OffsetDateTime::now_utc().rfc3339();
    core.store
        .with_tx(|tx| {
            let mut row = ledger::local::stored_raw(tx, T_ORDER, SALE)?.unwrap();
            row["all_voided_at"] = json!(at);
            ledger::write_row(tx, T_ORDER, SALE, &row, Origin::Feed(3), None)?;
            let void = json!({ "id": LATTE, "order_id": SALE, "till_id": till, "amount": 6_000,
                "method": "Cash", "is_cash": true, "kind": "void", "issued_at": at, "lines": [] });
            ledger::write_row(tx, T_REFUND, LATTE, &void, Origin::Feed(4), None)?;
            Ok(())
        })
        .unwrap();
    assert!(core.hub_sale_is_voided(SALE));
    let refunds = core.list_order_refunds(SALE.into()).await.unwrap();
    assert_eq!(refunds.order_status, "voided");
    let full = ledger::views::order_full(&core.store, SALE).unwrap();
    assert_eq!(full.unwrap().status, "voided");
    let r = core.till_report().await.unwrap();
    assert_eq!(r.expected_cash_minor, 50_000 + 10_000 - 6_000);
}
