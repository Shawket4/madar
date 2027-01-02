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

#[path = "roads_tests.rs"]
mod roads;

pub(crate) const SALE: &str = "00000000-0000-0000-0000-00000000d001";
pub(crate) const LATTE: &str = "00000000-0000-0000-0000-00000000f001";
pub(crate) const CAKE: &str = "00000000-0000-0000-0000-00000000f002";
const WATER: &str = "00000000-0000-0000-0000-00000000f003";

pub(crate) fn leg(method: &str, amount_minor: i64) -> MoneyLeg {
    MoneyLeg {
        method: method.into(),
        amount_minor,
    }
}

pub(crate) fn pick(id: &str, qty: i32) -> RefundLinePick {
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
pub(crate) fn paid(core: &MadarCore, till: &str, legs: &[(&str, i64)], tip: i64) {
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

/// A shop with a third way of paying.
fn with_wallet(core: &MadarCore) {
    let key = crate::menu::K_PAYMENT_METHODS;
    let mut all: Value = serde_json::from_str(&core.store.kv_get(key).unwrap().unwrap()).unwrap();
    all.as_array_mut().unwrap().push(json!({
        "id": "00000000-0000-0000-0000-0000000000e3", "name": "Wallet", "is_cash": false,
        "is_active": true, "created_at": "2026-01-01T00:00:00Z" }));
    core.store.kv_put(key, &all.to_string()).unwrap();
}

pub(crate) fn queued(core: &MadarCore, op: &str) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == op)
        .map(|i| serde_json::from_str(&i.payload).unwrap())
        .collect()
}

pub(crate) async fn void(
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
    // The list says that part of it is gone. The till's sales (the card, the
    // header) stay whole, as the report's payments above what was voided.
    assert_eq!((o.voided_minor, o.refunded_minor), (Some(3_000), None));
    assert_eq!(core.till_stats(vec![o]).sales_minor, 10_000);
    assert_eq!(r.total_payments_minor, 10_000);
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

/// Nobody throws money away blind: a refused row says how much it is, which
/// sale it is of, what went and why, in the till's language of now.
#[tokio::test]
async fn a_refused_row_says_its_money_its_sale_and_its_note() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    core.void_lines(
        core.new_act(),
        SALE.into(),
        Some(vec![pick(LATTE, 1)]),
        vec![leg("Cash", 3_000)],
        "mistake".into(),
        Some("wrong cup".into()),
        None,
    )
    .await
    .unwrap();
    core.record_cash_movement(-5_000, "milk".into(), Some("pay_out".into()), None)
        .await
        .unwrap();
    core.record_pay_out_by(
        core.new_act(),
        vec![leg("Cash", 2_000), leg("Card", 3_000)],
        "rent".into(),
        "expense".into(),
        None,
        None,
    )
    .await
    .unwrap();
    let said = |l: &str| crate::i18n::tr(l, "sync.err_till_not_open");
    for i in core.store.pending().unwrap() {
        core.store.mark_dead(i.seq, &said("en")).unwrap();
    }
    for l in ["en", "ar"] {
        core.set_locale(l.into());
        let rows = core.list_outbox().unwrap();
        let row = |op: &str| rows.iter().find(|r| r.op_type == op).unwrap();
        let bare = |r: &crate::OutboxItemView| {
            let about = r.about.clone().unwrap();
            about.replace(['\u{2066}', '\u{2068}', '\u{2069}'], "")
        };
        let void = row("void_lines");
        assert_eq!(void.amount_minor, Some(3_000));
        let cash = core.payment_method_label("Cash".into());
        assert_eq!(bare(void), format!("#7 · Latte · {cash} · wrong cup"));
        assert_eq!(void.last_error.as_deref(), Some(said(l).as_str()));
        let out = row("cash_movement");
        assert_eq!(
            (out.amount_minor, bare(out).as_str()),
            (Some(-5_000), "milk")
        );
        // By two ways: cash out all the same, and each way with its money.
        let out = row("pay_out");
        let comma = if l == "ar" { "،" } else { "," };
        let card = core.payment_method_label("Card".into());
        assert_eq!(out.amount_minor, Some(-5_000));
        assert_eq!(
            bare(out),
            format!("{cash} 20.00{comma} {card} 30.00 · rent")
        );
    }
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

/// The void of a whole paid sale is the guest's money, as one of its items is:
/// thrown away only by who may, or with their word, and the owner is told. Free
/// as before when no money is in it, or when the sale never left this till.
#[tokio::test]
async fn a_refused_void_of_a_paid_sale_is_not_thrown_away_alone() {
    let dead = |core: &MadarCore, change: &dyn Fn(&mut Value)| {
        let all = core.store.list_active().unwrap();
        let row = all.into_iter().find(|i| i.op_type == "void_order").unwrap();
        let mut payload: Value = serde_json::from_str(&row.payload).unwrap();
        change(&mut payload);
        core.store
            .with_conn(|c| {
                Ok(c.execute("UPDATE outbox SET payload=?1 WHERE seq=?2", (payload.to_string(), row.seq))?)
            })
            .unwrap();
        core.store.mark_dead(row.seq, "refused").unwrap();
        row.id
    };
    let drop = |m: &mut Value| {
        for k in ["amount", "void_id"] {
            m.as_object_mut().unwrap().remove(k);
        }
    };
    // A void queued by 0.32.0 names no money: it is the sale's.
    for change in [&(|_: &mut Value| ()) as &dyn Fn(&mut Value), &drop] {
        let (core, till) = till("http://127.0.0.1:1").await;
        crate::trust_tests::sign_in(&core, testkit::TELLER, &["orders.create", "orders.void"]);
        paid(&core, &till, &[("Cash", 10_000)], 0);
        core.void_order(SALE.into(), "mistake".into(), None, true).await.unwrap();
        let id = dead(&core, change);
        assert_eq!(core.decide_discard(id.clone()).outcome, "needs_approval");
        assert!(core.discard_outbox_item(id.clone(), None).is_err());
        assert!(queued(&core, "record_discard").is_empty());
        // Nobody there who may: it stays, and can be sent again as before.
        assert_eq!(core.store.requeue_dead().unwrap(), 1);
        assert_eq!(queued(&core, "void_order").len(), 1);
        dead(&core, &|_| ());
        assert_eq!(core.till_report().await.unwrap().expected_cash_minor, 50_000);
        let word = Some(crate::trust_tests::approval("approvals.review"));
        assert!(core.discard_outbox_item(id, word).unwrap());
        let told = queued(&core, "record_discard");
        assert_eq!(told.len(), 1);
        assert_eq!(told[0]["request"]["op_type"], "void_order");
        assert_eq!(told[0]["request"]["amount_minor"], 10_000);
        assert!(!told[0]["approval"].is_null());
        assert_eq!(core.till_report().await.unwrap().expected_cash_minor, 60_000);
    }
    // Who may throw money away is not asked; the owner hears of it all the same.
    let (core, till_id) = till("http://127.0.0.1:1").await;
    crate::trust_tests::sign_in(&core, testkit::TELLER, &["orders.void", "approvals.review"]);
    paid(&core, &till_id, &[("Cash", 10_000)], 0);
    core.void_order(SALE.into(), "mistake".into(), None, true).await.unwrap();
    let id = dead(&core, &|_| ());
    assert_eq!(core.decide_discard(id.clone()).outcome, "allow");
    assert!(core.discard_outbox_item(id, None).unwrap());
    assert_eq!(queued(&core, "record_discard").len(), 1);
    // No money in it; and a sale the server never had.
    for free in [true, false] {
        let (core, till) = till("http://127.0.0.1:1").await;
        crate::trust_tests::sign_in(&core, testkit::TELLER, &["orders.create", "orders.void"]);
        let sale = if free {
            paid(&core, &till, &[("Cash", 10_000)], 0);
            SALE.into()
        } else {
            ring(&core, 5_000, CASH, 10_000).await.local_order_id
        };
        core.void_order(sale, "mistake".into(), None, true).await.unwrap();
        let id = dead(&core, &|m| {
            if free {
                m["amount"] = json!(0);
            }
        });
        assert_eq!(core.decide_discard(id.clone()).outcome, "allow", "{free}");
        assert!(core.discard_outbox_item(id, None).unwrap());
        assert!(queued(&core, "record_discard").is_empty());
    }
    // A relayed void has its money inside the request.
    let relayed = json!({ "op": "void_order", "order_id": SALE, "request": { "amount": 10_000 } });
    let amount = crate::discard_amount("lan_mirror", &relayed.to_string());
    assert_eq!(amount, Some(10_000));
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

/// A shop keeps a second way that is cash, switched off, and it is first in the
/// list. The cash of a pay-out by several ways is still called what the server
/// calls it: by the other name, a fix of the pay-out is refused.
#[tokio::test]
async fn the_cash_of_a_pay_out_has_the_name_of_the_way_in_use() {
    let method = |n: u8, name: &str, cash: bool, active: bool| {
        json!({ "id": format!("00000000-0000-0000-0000-0000000000e{n}"), "name": name,
            "is_cash": cash, "is_active": active, "created_at": "2026-01-01T00:00:00Z" })
    };
    let off = method(3, "courier_cash", true, false);
    let on = method(3, "courier_cash", true, true);
    let (cash, card) = (
        method(1, "cash", true, true),
        method(2, "card", false, true),
    );
    for all in [
        json!([off, card, cash]),
        json!([cash, off, card]),
        json!([on, card, cash]),
    ] {
        let (core, _) = till("http://127.0.0.1:1").await;
        let key = crate::menu::K_PAYMENT_METHODS;
        core.store.kv_put(key, &all.to_string()).unwrap();
        core.record_pay_out_by(
            core.new_act(),
            vec![leg("cash", 1_500), leg("card", 250)],
            "milk".into(),
            "expense".into(),
            None,
            None,
        )
        .await
        .unwrap();
        let r = core.till_report().await.unwrap();
        let mut ways: Vec<String> = r.cash_movements[0]
            .legs
            .iter()
            .map(|l| l.method.clone())
            .collect();
        ways.sort();
        assert_eq!(ways, ["card", "cash"]);
    }
}

/// The sheets start with the cash that is marked: it is the one the till calls
/// its cash. One switched off is never offered instead, and the shop's cash is
/// not offered twice when it was renamed.
#[tokio::test]
async fn the_ways_money_goes_back_by_start_with_the_shops_cash() {
    let method = |n: u8, name: &str, active: bool, made: &str| {
        json!({ "id": format!("00000000-0000-0000-0000-0000000000e{n}"), "name": name,
            "is_cash": n != 2, "is_active": active, "created_at": format!("{made}T00:00:00Z") })
    };
    let card = method(2, "card", true, "2026-01-01");
    let ways = |all: Value, used: &[&str]| {
        let used: Vec<String> = used.iter().map(ToString::to_string).collect();
        async move {
            let (core, _) = till("http://127.0.0.1:1").await;
            let key = crate::menu::K_PAYMENT_METHODS;
            core.store.kv_put(key, &all.to_string()).unwrap();
            let ways = core.money_ways(used).unwrap();
            let name = crate::giveback::cash_name(&core.store);
            for m in &ways {
                assert_eq!(m.shop_cash, (m.id == name).then_some(true), "{}", m.id);
            }
            let cash: Vec<String> = ways
                .into_iter()
                .filter(|m| m.is_cash)
                .map(|m| m.id)
                .collect();
            (cash, name)
        }
    };
    // Two in use: the older one is the shop's, wherever it stands.
    let both = json!([
        method(3, "courier_cash", true, "2026-02-01"),
        card,
        method(1, "cash", true, "2026-01-01")
    ]);
    let (cash, name) = ways(both, &[]).await;
    assert_eq!(cash, ["courier_cash", "cash"]);
    assert_eq!(name, "cash");
    // Renamed, and a sale from before: neither the one that is off nor a copy.
    let renamed = json!([
        method(3, "courier_cash", false, "2026-01-01"),
        card,
        method(1, "drawer", true, "2026-01-01")
    ]);
    let (cash, name) = ways(renamed, &["cash"]).await;
    assert_eq!(
        (cash, name.as_str()),
        (vec!["drawer".to_string()], "drawer")
    );
    // None in use: the shop still has a drawer.
    let none = json!([
        method(3, "courier_cash", false, "2026-01-01"),
        card,
        method(1, "cash", false, "2026-01-01")
    ]);
    let (cash, name) = ways(none, &["cash"]).await;
    assert_eq!((cash, name.as_str()), (vec!["cash".to_string()], "cash"));
    let (cash, name) = ways(json!([card]), &["cash"]).await;
    assert_eq!((cash, name.as_str()), (vec!["cash".to_string()], "cash"));
}

/// The server's rows of a pay-out all carry the act as their `client_ref`: each
/// way is still a row of its own, and the ones this till wrote are met by them,
/// not listed and taken off a second time.
#[tokio::test]
async fn a_pay_out_by_several_ways_is_one_on_every_till_once_the_server_has_it() {
    let cases = [true, false]
        .into_iter()
        .flat_map(|m| ["the act", "none", "its own"].map(|n| (m, n)));
    for (mine, named) in cases {
        let (core, till) = till("http://127.0.0.1:1").await;
        with_wallet(&core);
        let act = core.new_act();
        if mine {
            core.record_pay_out_by(
                act.clone(),
                vec![leg("Cash", 1_000), leg("Card", 2_000), leg("Wallet", 700)],
                "milk".into(),
                "expense".into(),
                None,
                None,
            )
            .await
            .unwrap();
            core.store
                .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='acked'", [])?))
                .unwrap();
        }
        let at = madar_time::OffsetDateTime::now_utc().rfc3339();
        let row = |method: Option<&str>, amount: i64| {
            let name = match (method, named) {
                (None, _) | (_, "none") => None,
                (_, "the act") => Some(act.clone()),
                _ => Some(uuid::Uuid::new_v4().to_string()),
            };
            json!({ "id": uuid::Uuid::new_v4(), "act_id": act, "client_ref": name, "method": method,
                "till_id": till, "amount": -amount, "kind": "pay_out", "note": "milk",
                "payout_type": "expense", "created_at": at })
        };
        page(&core, 9, "cash_movement", row(None, 1_000));
        page(&core, 10, "method_payout", row(Some("Card"), 2_000));
        page(&core, 11, "method_payout", row(Some("Wallet"), 700));

        let r = core.till_report().await.unwrap();
        assert_eq!(
            r.expected_cash_minor, 49_000,
            "mine: {mine}, named: {named}"
        );
        let mut other = r.payouts_other.clone();
        other.sort_by_key(|l| l.amount_minor);
        assert_eq!(
            other,
            vec![leg("Wallet", 700), leg("Card", 2_000)],
            "mine: {mine}, named: {named}"
        );
        let m = core.list_cash_movements().await.unwrap();
        assert_eq!(m.len(), 1, "mine: {mine}, named: {named}: {m:?}");
        assert_eq!((m[0].amount_minor, m[0].legs.len()), (-3_700, 3));
    }
}

/// A refund, a void of items and a void of the whole by three ways: the parts
/// share no name but the act's, and the server's rows take the place of the
/// till's own, in whatever order it lists the ways.
#[tokio::test]
async fn an_act_by_several_ways_is_counted_once_when_the_server_has_it() {
    for (kind, first) in [("void", 0), ("void", 1), ("refund", 0), ("refund", 2)] {
        let (core, till) = till("http://127.0.0.1:1").await;
        with_wallet(&core);
        paid(&core, &till, &[("Cash", 10_000)], 0);
        let act = core.new_act();
        let ways = vec![leg("Card", 1_500), leg("Wallet", 1_000), leg("Cash", 500)];
        let done = if kind == "void" {
            void(&core, &act, Some(vec![pick(LATTE, 1)]), ways.clone()).await
        } else {
            core.refund_by(
                Some(act.clone()),
                SALE.into(),
                ways.clone(),
                "customer".into(),
                None,
                vec![],
                None,
                None,
            )
            .await
        };
        done.unwrap();
        core.store
            .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='acked'", [])?))
            .unwrap();
        let mut theirs = ways.clone();
        theirs.rotate_left(first);
        let at = madar_time::OffsetDateTime::now_utc().rfc3339();
        for (n, l) in theirs.iter().enumerate() {
            let row = json!({ "id": uuid::Uuid::new_v4(), "act_id": act,
                "client_ref": (n == 0).then_some(&act), "order_id": SALE, "till_id": till,
                "amount": l.amount_minor, "method": l.method, "is_cash": l.method == "Cash",
                "kind": (kind == "void").then_some("void"), "issued_at": at, "lines": [] });
            page(&core, 9 + n as i64, "refund", row);
        }
        let mut held: Vec<(String, i64)> = core
            .store
            .with_conn(|c| {
                let mut q = c.prepare("SELECT method, amount FROM ledger_refunds")?;
                let rows = q.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
                Ok(rows.collect::<Result<_, _>>()?)
            })
            .unwrap();
        held.sort();
        let want = [("Card", 1_500), ("Cash", 500), ("Wallet", 1_000)];
        assert_eq!(
            held,
            want.map(|(m, a)| (m.to_string(), a)),
            "{kind} {first}"
        );
        let r = core.till_report().await.unwrap();
        assert_eq!(
            r.expected_cash_minor,
            50_000 + 10_000 - 500,
            "{kind} {first}"
        );
    }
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

/// Nobody waits half an hour for a drawer that reads wrong on the server: Sync
/// now sends them at once. Pressed on a server not updated yet they are asked
/// once a press, and wait again.
#[tokio::test]
async fn sync_now_sends_what_waited_for_a_newer_server() {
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
    send(&core).await;
    assert_eq!(core.sync_status().dead_outbox, 2);
    core.sync_now().await.unwrap();
    assert_eq!(of(&stub, "void_lines").len(), 2);
    assert_eq!(core.sync_status().dead_outbox, 2, "still an older server");

    updated.store(true, SeqCst);
    let before = core.till_report().await.unwrap().voids_issued_minor;
    core.sync_now().await.unwrap();
    let s = core.sync_status();
    assert_eq!((s.pending_outbox, s.dead_outbox), (0, 0));
    for op in ["void_lines", "pay_out"] {
        let sent = of(&stub, op);
        assert_eq!(sent.len(), 3, "{op}");
        assert_eq!(sent[0]["request"], sent[2]["request"], "{op}: the same act");
    }
    core.sync_now().await.unwrap();
    assert_eq!(of(&stub, "void_lines").len(), 3, "and never again");
    assert_eq!(core.till_report().await.unwrap().voids_issued_minor, before);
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

/// A pay-out by two ways was booked and its answer lost; the feed brought its
/// rows before the till asked again. The queue row settles, and so do the rows
/// of the list: it was "still waiting to be sent" for good, with no Fix.
#[test]
fn a_settled_act_settles_its_rows_though_the_feed_came_first() {
    use crate::ledger::{self, apply, fold};
    let dir = std::env::temp_dir().join(format!("madar-settled-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("till.db");
    let open = || crate::store::Store::open(path.to_str().unwrap()).unwrap();
    const ACT: &str = "00000000-0000-4000-8000-0000000000c1";
    let row = |method: Option<&str>, amount: i64, id: Option<&str>| {
        let mut v = json!({
            "act_id": ACT, "till_id": "t1", "amount": amount, "kind": "pay_out", "note": "tape",
            "created_at": "2027-01-01T01:36:52Z",
        });
        if let Some(m) = method {
            v["method"] = json!(m);
        }
        if let Some(id) = id {
            v["id"] = json!(id);
            v["moved_by"] = json!("u1");
        }
        v
    };
    let parts = [
        (ledger::T_CASH, None, -800, "drawer", "sid-cash"),
        (ledger::T_PAYOUT, Some("card"), -1_200, "card", "sid-card"),
    ];
    let store = open();
    store
        .with_tx(|tx| {
            for (ty, method, amount, name, _) in parts {
                let key = format!("{ACT}:{name}");
                let v = row(method, amount, None);
                ledger::write_row(tx, ty, &key, &v, ledger::Origin::Local, None)?;
            }
            tx.execute(
                "INSERT INTO outbox(id, op_type, idempotency_key, payload, event_at, enqueued_at, status, entity_type, entity_id)
                 VALUES(?1, 'pay_out', ?1, '{}', '', '', 'inflight', ?2, ?3)",
                rusqlite::params![ACT, ledger::T_CASH, format!("{ACT}:drawer")],
            )?;
            Ok(())
        })
        .unwrap();
    let item = store.list_active().unwrap().remove(0);
    store
        .with_tx(|tx| {
            let ctx = apply::PageCtx {
                full: false,
                window_from: None,
                stream_window_from: None,
                now_ms: 0,
                horizon: Some(9),
            };
            for (n, (ty, method, amount, _, sid)) in parts.into_iter().enumerate() {
                apply::upsert(tx, ty, &row(method, amount, Some(sid)), 5 + n as i64, &ctx)?;
            }
            tx.execute("UPDATE outbox SET status='acked'", [])?;
            fold::fold(tx, &item, Some(&json!({ "id": ACT })), &[])?;
            Ok(())
        })
        .unwrap();
    drop(store);
    // At once, and after the app was closed.
    let store = open();
    for (ty, _, amount, name, sid) in parts {
        let held = store
            .with_conn(|c| ledger::stored(c, ty, &format!("{ACT}:{name}")))
            .unwrap()
            .expect(name);
        assert_eq!(held.raw["id"], sid, "{name}: it is the server's now");
        assert_eq!(held.raw["moved_by"], "u1");
        assert_eq!(held.raw["amount"], amount);
        assert_eq!(held.origin, "server");
        let (table, _) = ledger::table_of(ty).unwrap();
        let named: i64 = store
            .with_conn(|c| {
                Ok(c.query_row(
                    &format!("SELECT COUNT(*) FROM {table} WHERE server_id=?1"),
                    [sid],
                    |r| r.get(0),
                )?)
            })
            .unwrap();
        assert_eq!(named, 1, "{name}: once, by the server's id");
    }
    let _ = std::fs::remove_dir_all(&dir);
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

/// A cashier's fingers know where each way stands: void, refund and pay-out have
/// them as Charge does, and another till's news of one does not move them.
#[tokio::test]
async fn the_ways_stand_where_charge_has_them() {
    let (core, _) = till("http://127.0.0.1:1").await;
    let way = |n: u8, name: &str, color: &str| {
        json!({ "id": format!("00000000-0000-0000-0000-0000000000e{n}"), "name": name,
            "is_cash": name == "Cash", "is_active": true, "color": color })
    };
    for color in ["red", "blue"] {
        let all = json!([
            way(1, "Wallet", color),
            way(2, "Cash", ""),
            way(3, "Card", "")
        ]);
        let key = crate::menu::K_PAYMENT_METHODS;
        core.store.kv_put(key, &all.to_string()).unwrap();
        let charge = core.list_payment_methods().unwrap();
        let charge: Vec<String> = charge.into_iter().map(|m| m.name).collect();
        assert_eq!(charge, ["Wallet", "Cash", "Card"]);
        for used in [vec![], vec!["Card".to_string()]] {
            let back = core.money_ways(used).unwrap();
            let back: Vec<String> = back.into_iter().map(|m| m.name).collect();
            assert_eq!(back, charge);
        }
    }
}

/// With a courier's cash beside the shop's own, whichever of the two comes
/// first: the order is Charge's, and the shop's own is the one marked.
#[tokio::test]
async fn two_cash_ways_stand_where_charge_has_them() {
    let way = |n: u8, name: &str, made: &str| {
        json!({ "id": format!("00000000-0000-0000-0000-0000000000e{n}"), "name": name,
            "is_cash": name != "card", "is_active": true, "created_at": made })
    };
    for (ours, couriers) in [(1, 3), (3, 1)] {
        let (core, _) = till("http://127.0.0.1:1").await;
        let mut all = vec![
            way(ours, "cash", "2026-01-01T00:00:00Z"),
            way(2, "card", "2026-01-01T00:00:00Z"),
            way(couriers, "courier_cash", "2026-02-01T00:00:00Z"),
        ];
        // The feed hands them over by id.
        all.sort_by_key(|m| m["id"].to_string());
        let key = crate::menu::K_PAYMENT_METHODS;
        core.store.kv_put(key, &json!(all).to_string()).unwrap();
        let charge = core.list_payment_methods().unwrap();
        for used in [vec![], vec!["courier_cash".to_string()]] {
            let back = core.money_ways(used).unwrap();
            let names = |w: &[crate::menu::PaymentMethodView]| {
                w.iter().map(|m| m.name.clone()).collect::<Vec<_>>()
            };
            assert_eq!(names(&back), names(&charge));
            let marked: Vec<&str> = back
                .iter()
                .filter(|m| m.shop_cash == Some(true))
                .map(|m| m.id.as_str())
                .collect();
            assert_eq!(marked, ["cash"]);
        }
    }
}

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
    let stub = crate::branch_hub_tests::server(Arc::default()).await;
    let shop = two_at(&stub, may).await;
    (stub, shop)
}

pub(crate) async fn two_at(
    stub: &crate::testkit::Stub,
    may: &[madar_hub::Act],
) -> Vec<Arc<MadarCore>> {
    use crate::hub_run_tests as hub;
    let shop = hub::shop(stub, 2).await;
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
    shop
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
    // The first till's void can be here before this one asks.
    let said = format!("{no:?}");
    assert!(
        said.contains("HUB_ITEM_GONE") || said.contains("already voided or refunded: 0 left"),
        "{said}"
    );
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
        // The first till's void can be here before this one asks: see the next test.
        (Ok(()), Err(e @ crate::error::CoreError::Validation { .. })) => {
            (e, "already refunded", "")
        }
        (Ok(()), Err(e)) => (e, "HUB_REFUND_TOO_BIG", "60.00"),
        (Err(e), Ok(())) => (e, "HUB_SALE_VOIDED", ""),
        both => panic!("{both:?}"),
    };
    let said = format!("{:?}", no.0);
    assert!(said.contains(no.1) && said.contains(no.2), "{said}");
    let sent = queued(&a, "void_lines").len() + queued(&b, "void_order").len();
    assert_eq!(sent, 1, "{said}");
    crate::hub_run_tests::pass(&[&a, &b], 2).await;
    let (acts, log) = given(&shop);
    println!("raced: {said}; {acts:?}; {log:?}");
    assert_eq!(acts.len(), 1, "{acts:?}");
    for (by_item, whole) in log {
        assert_eq!(
            (by_item, whole),
            if acts[0].0 == "void_lines" {
                (4_000, false)
            } else {
                (0, true)
            }
        );
    }
}

/// An act in a queue, and its money.
type Queued = (String, i64);
/// What went back by item, and whether the whole sale did.
type Back = (i64, bool);

/// What the two tills queued of their own, `(act, money)` (the other's act is
/// kept under another name), and what the shop's log has on each: the money that
/// went back by item, and whether the whole sale did.
fn given(shop: &[Arc<MadarCore>]) -> (Vec<Queued>, Vec<Back>) {
    let mut acts = Vec::new();
    let mut log = Vec::new();
    for core in shop {
        for act in queued(core, "void_lines") {
            let legs = act["request"]["legs"].as_array().unwrap().clone();
            let sum = legs.iter().filter_map(|l| l["amount"].as_i64()).sum();
            acts.push(("void_lines".to_string(), sum));
        }
        for act in queued(core, "void_order") {
            acts.push(("void_order".to_string(), act["amount"].as_i64().unwrap()));
        }
        log.push(core.hub_running().unwrap().with(|r| {
            let s = &r.node().state().kitchen.sales[&madar_hub::SaleId::new(SALE)];
            (s.refunded(), s.voided_at.is_some())
        }));
    }
    (acts, log)
}

/// The same, one after the other: the second till has heard of the first one's
/// act before it asks. It says so by itself, and hands nothing over.
#[tokio::test(flavor = "multi_thread")]
async fn an_item_and_the_whole_sale_one_after_the_other_give_back_once() {
    use madar_hub::Act;
    for item_first in [true, false] {
        let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale]).await;
        let (a, b) = (shop[0].clone(), shop[1].clone());
        let item = |core: Arc<MadarCore>| async move {
            let ways = vec![leg("Cash", 4_000)];
            void(&core, &core.new_act(), Some(vec![pick(CAKE, 1)]), ways).await
        };
        let whole = |core: Arc<MadarCore>| async move {
            core.void_order_approved(SALE.into(), "mistake".into(), None, true, None)
                .await
        };
        if item_first {
            item(a).await.unwrap();
        } else {
            whole(a).await.unwrap();
        }
        let heard = || {
            b.store.with_conn(|c| {
                Ok(c.query_row(
                    "SELECT (SELECT count(*) FROM ledger_refunds)
                          + (SELECT count(*) FROM ledger_orders WHERE status = 'voided')",
                    [],
                    |r| r.get::<_, i64>(0),
                )?)
            })
        };
        for _ in 0..50 {
            if heard().unwrap() > 0 {
                break;
            }
            crate::hub_run_tests::pass(&[&shop[0], &shop[1]], 1).await;
        }
        assert_eq!(heard().unwrap(), 1, "{item_first}");
        let no = if item_first {
            whole(b.clone()).await
        } else {
            item(b.clone()).await
        };
        let no = format!("{:?}", no.unwrap_err());
        crate::hub_run_tests::pass(&[&shop[0], &shop[1]], 2).await;
        let (acts, log) = given(&shop);
        println!("{item_first}: {no}; {acts:?}; {log:?}");
        assert_eq!(acts.len(), 1, "one act: {acts:?}");
        if item_first {
            assert!(no.contains("already refunded"), "{no}");
            assert_eq!(acts[0], ("void_lines".into(), 4_000));
            assert_eq!(log, [(4_000, false); 2]);
        } else {
            assert_eq!(acts[0], ("void_order".into(), 10_000));
            assert!(log.iter().all(|(_, voided)| *voided), "{log:?}");
        }
    }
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
    old.as_object_mut().unwrap().remove("void_id");
    item.payload = old.to_string();
    let env = core.replay_envelope(&item).ok().unwrap().0;
    let mut same = now.clone();
    same["request"].as_object_mut().unwrap().remove("amount");
    // It had no name either, and gets none now.
    same.as_object_mut().unwrap().remove("void_id");
    same.as_object_mut().unwrap().remove("till_id");
    assert_eq!(env, same);

    let (peer, _) = self::till("http://127.0.0.1:1").await;
    crate::mirror_replay_op(&peer.store, &now.to_string());
    let (kept, sent) = on_the_wire(&peer, "lan_mirror");
    assert_eq!(sent["request"]["amount"], 10_000);
    assert_eq!(peer.outbox_about("en", &kept).0, Some(10_000));
}

// ── a refund on a sale not sent yet ─────────────────────────────────────────

pub(crate) async fn refund(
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

// ── a whole void, by its own name and from its own drawer ───────────────────

const THEIRS: &str = "00000000-0000-0000-0000-0000000000d1";

/// A shop with no main device; the sale was rung on another till, still open.
async fn sold_elsewhere() -> (Arc<MadarCore>, String) {
    let (core, till) = till("http://127.0.0.1:1").await;
    let row = json!({ "id": THEIRS, "branch_id": testkit::BRANCH, "teller_id": "x",
        "teller_name": "Mona", "status": "open", "opening_cash": 0,
        "opened_at": "2026-12-01T08:00:00Z" });
    core.store
        .with_tx(|tx| ledger::write_row(tx, ledger::T_TILL, THEIRS, &row, Origin::Feed(1), None))
        .unwrap();
    paid(&core, THEIRS, &[("Cash", 10_000)], 500);
    (core, till)
}

/// The cash rows of the drawers: which one, how much.
fn drawers(core: &MadarCore) -> Vec<(String, i64)> {
    core.store
        .with_conn(|c| {
            let mut q = c.prepare("SELECT till_id, amount FROM ledger_cash ORDER BY amount")?;
            let rows = q.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            Ok(rows.collect::<Result<_, _>>()?)
        })
        .unwrap()
}

/// A page of the feed with one row, as the server sends it.
fn page(core: &MadarCore, seq: i64, ty: &str, row: Value) {
    let resp = madar_api::models::PullResponse {
        next: Some(Some(seq)),
        changes: Some(vec![madar_api::models::PullChange {
            seq,
            r#type: ty.into(),
            id: uuid::Uuid::parse_str(row["id"].as_str().unwrap()).unwrap(),
            op: "upsert".into(),
            data: row,
        }]),
        ..Default::default()
    };
    let protected = crate::sync_pull::protected_rows(&core.store);
    crate::sync_pull::apply_page(&core.store, testkit::BRANCH, &resp, &protected, true).unwrap();
}

/// With no main device too: the void has one name on every send, another
/// device's void of the sale has another, and it says which drawer paid. The
/// money is off that drawer at once.
#[tokio::test]
async fn a_whole_void_has_its_name_and_its_drawer_with_no_main_device() {
    let mut names = Vec::new();
    for _ in 0..2 {
        let (core, till) = sold_elsewhere().await;
        void_whole(&core, SALE).await;
        let (item, env) = on_the_wire(&core, "void_order");
        let again = core.replay_envelope(&item).ok().unwrap().0;
        assert_eq!(env["void_id"], again["void_id"]);
        assert_eq!(env["till_id"], json!(till));
        let kept: Value = serde_json::from_str(&item.payload).unwrap();
        assert_eq!(kept["void_id"], env["void_id"], "kept with the queued act");
        names.push(env["void_id"].as_str().unwrap().to_string());
        assert_eq!(
            drawers(&core),
            [(till, -10_500), (THEIRS.to_string(), 10_500)]
        );
        let r = core.till_report().await.unwrap();
        assert_eq!(r.expected_cash_minor, 50_000 - 10_500);
    }
    assert_ne!(names[0], names[1], "two devices, two voids");
}

/// The server had the sale voided already, or some items of it: it books this
/// void by another key. The money left this drawer once, whichever way.
#[tokio::test]
async fn a_void_the_server_books_otherwise_is_counted_once() {
    for way in ["first", "second", "rest", "twice"] {
        let (core, till) = sold_elsewhere().await;
        void_whole(&core, SALE).await;
        let (_, env) = on_the_wire(&core, "void_order");
        let void = uuid::Uuid::parse_str(env["void_id"].as_str().unwrap()).unwrap();
        let sale = uuid::Uuid::parse_str(SALE).unwrap();
        let v5 = |of: &uuid::Uuid, name: &str| uuid::Uuid::new_v5(of, name.as_bytes()).to_string();
        let other = uuid::Uuid::new_v4().to_string();
        let at = madar_time::OffsetDateTime::now_utc().rfc3339();
        let cash = |key: String, act: Option<String>| {
            json!({ "id": other, "client_ref": key, "act_id": act, "till_id": till,
                "amount": -10_500, "kind": "pay_out", "note": "x", "created_at": at })
        };
        let (ty, row) = match way {
            "first" => ("cash_movement", cash(v5(&void, "paid_from"), None)),
            "second" => (
                "cash_movement",
                cash(v5(&sale, &format!("void:{void}:cash")), None),
            ),
            "twice" => {
                let act = v5(&void, "given back twice");
                ("cash_movement", cash(other.clone(), Some(act)))
            }
            _ => (
                "refund",
                json!({ "id": other, "client_ref": void, "act_id": void, "order_id": SALE, "till_id": till,
                    "amount": 10_500, "tip_amount": 500, "method": "Cash", "is_cash": true, "kind": "void",
                    "issued_at": at, "lines": [] }),
            ),
        };
        page(&core, 9, ty, row);
        let left: i64 = drawers(&core)
            .iter()
            .filter(|d| d.0 == till)
            .map(|d| d.1)
            .sum();
        let refunded = if way == "rest" { 10_500 } else { 0 };
        assert_eq!(left - refunded, -10_500, "{way}: {:?}", drawers(&core));
        let theirs = drawers(&core).iter().filter(|d| d.0 == THEIRS).count();
        assert_eq!(theirs, usize::from(way == "first"), "{way}");
    }
}

/// A sheet left open over a void of its own: the second one hands out nothing
/// and queues nothing, in words. One the server refused is done again.
#[tokio::test]
async fn a_sale_voided_here_is_not_voided_again() {
    let (core, _) = sold_elsewhere().await;
    void_whole(&core, SALE).await;
    let before = drawers(&core);
    let again = |core: Arc<MadarCore>| async move {
        core.void_order_approved(SALE.into(), "mistake".into(), None, true, None)
            .await
    };
    let no = again(core.clone()).await.unwrap_err();
    let words = crate::i18n::tr(&core.current_locale(), "hub.sale_voided");
    assert!(no.to_string().contains(&words), "{no}");
    assert_eq!(queued(&core, "void_order").len(), 1);
    assert_eq!(drawers(&core), before);

    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='dead' WHERE op_type='void_order'",
                [],
            )?)
        })
        .unwrap();
    again(core.clone()).await.unwrap();
    assert_eq!(queued(&core, "void_order").len(), 1, "it goes again");
}

/// An act that moved money is never lost behind another under its name: the
/// same one is done once, one with other money is an error.
#[tokio::test]
async fn the_queue_never_loses_an_act_that_moved_money() {
    let (core, till) = till("http://127.0.0.1:1").await;
    let op = |ty: &str, payload: Value| crate::store::NewOutboxOp {
        id: "x:1".into(),
        op_type: ty.into(),
        idempotency_key: "x:1".into(),
        payload: payload.to_string(),
        event_at: "2026-12-31T10:00:00Z".into(),
        entity_type: Some(T_ORDER.into()),
        entity_id: Some(SALE.into()),
        ..Default::default()
    };
    let put = |op: &crate::store::NewOutboxOp| {
        core.store.with_tx(|tx| {
            ledger::local::commit_void(tx, op, "2026-12-31T10:00:00Z", "mistake", None)
        })
    };
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let one = |amount: i64, at: &str| json!({ "amount": amount, "request": { "voided_at": at } });
    put(&op("void_order", one(10_000, "a"))).unwrap();
    put(&op("void_order", one(10_000, "a"))).unwrap();
    assert!(
        put(&op("void_order", one(4_500, "a"))).is_err(),
        "other money"
    );
    assert!(
        put(&op("void_order", one(10_000, "b"))).is_err(),
        "another void"
    );
    assert!(
        put(&op("void_ticket", one(10_000, "a"))).is_err(),
        "another act"
    );
    assert_eq!(queued(&core, "void_order").len(), 1);

    // A second payment of one bill, by its own id.
    let settle = |payment: Value| {
        let mut op = op(
            "settle_open_ticket",
            json!({ "payment_id": payment, "request": {} }),
        );
        op.id = "b:settle".into();
        core.store
            .with_tx(|tx| ledger::local::commit_order(tx, &op, &json!({ "id": SALE })))
    };
    settle(json!("p1")).unwrap();
    settle(json!("p1")).unwrap();
    assert!(settle(json!("p2")).is_err(), "another payment");
}

/// The sheet's name for a press, used again with other money: refused in words,
/// for every act a sheet names. The very same press is done once.
#[tokio::test]
async fn a_press_with_other_money_is_not_taken_for_the_first() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    let words = crate::i18n::tr(&core.current_locale(), "giveback.done_otherwise");
    let says = |r: Result<(), crate::error::CoreError>| {
        let e = r.unwrap_err().to_string();
        assert!(e.contains(&words), "{e}");
    };

    let act = core.new_act();
    let latte = || Some(vec![pick(LATTE, 1)]);
    for _ in 0..2 {
        void(&core, &act, latte(), vec![leg("Cash", 3_000)])
            .await
            .unwrap();
    }
    says(void(&core, &act, latte(), vec![leg("Card", 3_000)]).await);
    says(void(&core, &act, None, vec![leg("Cash", 7_000)]).await);

    let give = |act: String, legs: Vec<MoneyLeg>| {
        core.refund_by(
            Some(act),
            SALE.into(),
            legs,
            "quality".into(),
            None,
            vec![],
            None,
            None,
        )
    };
    for (first, then) in [
        (vec![leg("Cash", 1_000)], vec![leg("Cash", 900)]),
        (
            vec![leg("Cash", 500), leg("Card", 500)],
            vec![leg("Cash", 600), leg("Card", 400)],
        ),
    ] {
        let act = core.new_act();
        give(act.clone(), first.clone()).await.unwrap();
        give(act.clone(), first).await.unwrap();
        says(give(act, then).await);
    }

    let out = |act: String, legs: Vec<MoneyLeg>| {
        core.record_pay_out_by(act, legs, "rent".into(), "expense".into(), None, None)
    };
    for (first, then) in [
        (vec![leg("Cash", 700)], vec![leg("Cash", 800)]),
        (vec![leg("Card", 700)], vec![leg("Cash", 700)]),
    ] {
        let act = core.new_act();
        out(act.clone(), first.clone()).await.unwrap();
        out(act.clone(), first).await.unwrap();
        says(out(act, then).await);
    }
    let sent: Vec<usize> = [
        "void_lines",
        "refund_order",
        "refund_split",
        "cash_movement",
        "pay_out",
    ]
    .iter()
    .map(|op| queued(&core, op).len())
    .collect();
    assert_eq!(sent, [1, 1, 1, 1, 1]);
}

/// The bill was voided, brought back and paid: its sale has the bill's name,
/// and its void is an act of its own.
#[tokio::test]
async fn a_sales_void_is_not_lost_behind_its_bills() {
    let (core, till) = till("http://127.0.0.1:1").await;
    paid(&core, &till, &[("Cash", 10_000)], 0);
    core.store
        .enqueue(&crate::store::NewOutboxOp {
            id: format!("{SALE}:void"),
            op_type: "void_ticket".into(),
            idempotency_key: format!("{SALE}:void"),
            payload: "{}".into(),
            event_at: "2026-12-31T10:00:00Z".into(),
            ..Default::default()
        })
        .unwrap();
    void_whole(&core, SALE).await;
    assert_eq!(queued(&core, "void_order").len(), 1);
}

/// Two other tills' voids of one sale: a copy of each is kept.
#[tokio::test]
async fn a_copy_of_each_tills_void_is_kept() {
    let (peer, _) = till("http://127.0.0.1:1").await;
    for _ in 0..2 {
        let (core, _) = sold_elsewhere().await;
        void_whole(&core, SALE).await;
        let (_, env) = on_the_wire(&core, "void_order");
        crate::mirror_replay_op(&peer.store, &env.to_string());
        crate::mirror_replay_op(&peer.store, &env.to_string());
    }
    assert_eq!(queued(&peer, "lan_mirror").len(), 2);
}

// ── what a voided sale still holds ──────────────────────────────────────────

/// The sale as the server sends it when items voided on several tills emptied
/// it: it reads Voided. `held`: what nobody gave back, on a server that says.
fn emptied(core: &MadarCore, seq: i64, held: Option<i64>) {
    let mut row = core
        .store
        .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, SALE))
        .unwrap()
        .unwrap();
    row["status"] = json!("refunded");
    row["all_voided_at"] = json!("2026-12-01T09:00:00Z");
    match held {
        Some(held) => row["still_held"] = json!(held),
        None => drop(row.as_object_mut().unwrap().remove("still_held")),
    }
    page(core, seq, "order", row);
}

async fn held(core: &MadarCore) -> i64 {
    let r = core.list_order_refunds(SALE.into()).await.unwrap();
    r.still_held_minor
}

async fn give_rest(
    core: &MadarCore,
    act: &str,
    legs: Vec<MoneyLeg>,
) -> Result<(), crate::error::CoreError> {
    let why = "customer_request".to_string();
    core.refund_by(
        Some(act.into()),
        SALE.into(),
        legs,
        why,
        None,
        Vec::new(),
        None,
        None,
    )
    .await
}

const GOODS_BACK: &str = "00000000-0000-0000-0000-00000000e001";

/// The tip is still in the shop: it goes back as one refund of just that, by
/// one way or by two, once, and then the sale holds nothing.
#[tokio::test]
async fn what_a_voided_sale_still_holds_goes_back_once() {
    for legs in [
        vec![leg("Cash", 500)],
        vec![leg("Cash", 200), leg("Card", 300)],
    ] {
        let op = ["refund_order", "refund_split"][legs.len() - 1];
        let cash = legs[0].amount_minor;
        let (core, till) = sold_elsewhere().await;
        elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
        emptied(&core, 5, Some(500));
        assert_eq!(held(&core).await, 500);

        let act = core.new_act();
        let less = give_rest(&core, &act, vec![leg("Cash", 400)]).await;
        let words = crate::i18n::tr(&core.current_locale(), "giveback.amount_changed");
        assert!(less.unwrap_err().to_string().contains(&words));
        assert!(queued(&core, "refund_order").is_empty());

        give_rest(&core, &act, legs.clone()).await.unwrap();
        give_rest(&core, &act, legs.clone()).await.unwrap();
        let sent = queued(&core, op);
        assert_eq!(sent.len(), 1, "pressed twice, done once");
        assert_eq!(sent[0]["request"]["amount"], 500);
        assert_eq!(sent[0]["request"]["till_id"], json!(till));
        assert!(sent[0]["request"]["lines"].is_null(), "money, no items");
        let drawer = || async {
            let r = core.till_report().await.unwrap();
            r.expected_cash_minor
        };
        assert_eq!(drawer().await, 50_000 - cash);
        assert_eq!(held(&core).await, 0, "gone at once");

        // Another sheet, open since before: the money is not handed out again.
        let again = give_rest(&core, &core.new_act(), legs.clone()).await;
        let words = crate::i18n::tr(&core.current_locale(), "hub.sale_voided");
        assert!(again.unwrap_err().to_string().contains(&words));
        assert_eq!(queued(&core, op).len(), 1);
        assert_eq!(drawer().await, 50_000 - cash);

        // A page that left the server before it heard of this one.
        emptied(&core, 6, Some(500));
        assert_eq!(held(&core).await, 0);
    }
}

/// The server books it as the rest of the void: one row of each way, the money
/// off the drawer once, the sale still Voided.
#[tokio::test]
async fn the_rest_comes_back_as_part_of_the_void() {
    let (core, till) = sold_elsewhere().await;
    elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
    emptied(&core, 5, Some(500));
    let act = core.new_act();
    give_rest(&core, &act, vec![leg("Cash", 500)])
        .await
        .unwrap();
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox WHERE op_type='refund_order'", [])?))
        .unwrap();
    let id = uuid::Uuid::new_v4();
    page(
        &core,
        7,
        "refund",
        json!({ "id": id, "client_ref": act, "act_id": act, "order_id": SALE, "till_id": till,
            "amount": 500, "tip_amount": 500, "method": "Cash", "is_cash": true, "kind": "void",
            "issued_at": madar_time::OffsetDateTime::now_utc().rfc3339(), "lines": [] }),
    );
    emptied(&core, 8, None);
    let r = core.list_order_refunds(SALE.into()).await.unwrap();
    assert_eq!((r.still_held_minor, r.refunds.len()), (0, 2));
    assert_eq!(r.order_status, "voided");
    let report = core.till_report().await.unwrap();
    assert_eq!(report.expected_cash_minor, 50_000 - 500);
}

/// Another till gave the rest back at the same moment. The server books this one
/// as money given back twice, out of this drawer, and answers with no refund:
/// it is done, and it is counted once, by every way it went, whichever comes
/// first, the answer or the feed.
#[tokio::test]
async fn the_rest_given_back_on_two_tills_leaves_each_drawer_once() {
    for legs in [
        vec![leg("Cash", 500)],
        vec![leg("Card", 500)],
        vec![leg("Cash", 200), leg("Card", 300)],
        vec![leg("Card", 300), leg("Wallet", 200)],
    ] {
        for feed_first in [false, true] {
            let ways: Vec<String> = legs.iter().map(|l| l.method.clone()).collect();
            let case = format!("{ways:?}, feed first: {feed_first}");
            let (core, till) = sold_elsewhere().await;
            with_wallet(&core);
            elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
            emptied(&core, 5, Some(500));
            let act = core.new_act();
            give_rest(&core, &act, legs.clone()).await.unwrap();
            let op = ["refund_order", "refund_split"][legs.len() - 1];
            let (item, _) = on_the_wire(&core, op);
            let answer = || {
                core.store
                    .with_tx(|tx| {
                        tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [item.seq])?;
                        ledger::fold::fold(tx, &item, Some(&json!({ "ok": true })), &[])
                    })
                    .unwrap();
            };
            let twice =
                uuid::Uuid::new_v5(&uuid::Uuid::parse_str(&act).unwrap(), b"given back twice")
                    .to_string();
            let feed = |seq: i64| {
                let at = madar_time::OffsetDateTime::now_utc().rfc3339();
                for (n, l) in legs.iter().enumerate() {
                    let id = uuid::Uuid::from_u128(0xf00 + n as u128).to_string();
                    let mut row = json!({ "id": id, "act_id": twice, "till_id": till,
                        "amount": -l.amount_minor, "kind": "pay_out", "note": "x", "created_at": at });
                    let ty = if l.method == "Cash" {
                        "cash_movement"
                    } else {
                        row["client_ref"] = json!(twice);
                        row["method"] = json!(l.method);
                        row["is_cash"] = json!(false);
                        "method_payout"
                    };
                    page(&core, seq + n as i64, ty, row);
                }
            };
            let sum = |name: &str| -> i64 {
                legs.iter()
                    .filter(|l| l.method == name)
                    .map(|l| l.amount_minor)
                    .sum()
            };
            let right = |step: &'static str| {
                let (core, case) = (&core, &case);
                let (cash, others) = (sum("Cash"), sum("Card") + sum("Wallet"));
                async move {
                    let r = core.till_report().await.unwrap();
                    assert_eq!(r.expected_cash_minor, 50_000 - cash, "{case}, {step}");
                    let out: i64 = core
                        .store
                        .with_conn(|c| {
                            Ok(c.query_row(
                                "SELECT (SELECT COALESCE(SUM(-amount),0) FROM ledger_method_payouts)
                                      + (SELECT COALESCE(SUM(amount),0) FROM ledger_refunds
                                          WHERE is_cash=0 AND srv_seq=0)",
                                [],
                                |r| r.get(0),
                            )?)
                        })
                        .unwrap();
                    assert_eq!(out, others, "{case}, {step}: the other ways");
                    assert_eq!(held(core).await, 0, "{case}, {step}: not offered again");
                }
            };
            right("made").await;
            if feed_first {
                feed(7);
                right("fed").await;
                answer();
            } else {
                answer();
                right("answered").await;
                feed(7);
            }
            right("both").await;
            let r = core.list_order_refunds(SALE.into()).await.unwrap();
            assert_eq!(r.refunds.len(), 1, "{case}: only the void before it");
            assert_eq!(r.order_status, "voided", "{case}");
        }
    }
}

/// Another till gave back a part of the rest first: the sale takes what is
/// left of this one, and the remainder is a pay-out by its other name. This
/// drawer loses what it handed out, once.
#[tokio::test]
async fn a_rest_that_is_part_refund_part_pay_out_is_counted_once() {
    for split in [false, true] {
        for feed_first in [false, true] {
            let case = format!("split: {split}, feed first: {feed_first}");
            let (core, till) = sold_elsewhere().await;
            elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
            emptied(&core, 5, Some(500));
            let act = core.new_act();
            let (legs, op) = match split {
                false => (vec![leg("Cash", 500)], "refund_order"),
                true => (vec![leg("Cash", 200), leg("Card", 300)], "refund_split"),
            };
            let cash = legs[0].amount_minor;
            give_rest(&core, &act, legs).await.unwrap();
            let (item, _) = on_the_wire(&core, op);
            let at = madar_time::OffsetDateTime::now_utc().rfc3339();
            let refund = |n: u128, amount: i64, method: &str| {
                let mut row = json!({ "id": uuid::Uuid::from_u128(n), "act_id": act, "order_id": SALE,
                    "till_id": till, "amount": amount, "tip_amount": amount, "method": method,
                    "is_cash": method == "Cash", "kind": "void", "issued_at": at, "lines": [] });
                if n == 1 {
                    row["client_ref"] = json!(act);
                }
                row
            };
            let twice =
                uuid::Uuid::new_v5(&uuid::Uuid::parse_str(&act).unwrap(), b"given back twice");
            let mut out = json!({ "id": uuid::Uuid::from_u128(9), "act_id": twice, "till_id": till,
                "amount": -200, "kind": "pay_out", "note": "x", "created_at": at });
            // 3.00 of the 5.00 was left.
            let rows = if split {
                out["method"] = json!("Card");
                out["is_cash"] = json!(false);
                vec![
                    ("refund", refund(1, 200, "Cash")),
                    ("refund", refund(2, 100, "Card")),
                    ("method_payout", out),
                ]
            } else {
                vec![("refund", refund(1, 300, "Cash")), ("cash_movement", out)]
            };
            let mut body = rows[0].1.clone();
            body["order_status"] = json!("voided");
            let answer = || {
                core.store
                    .with_tx(|tx| {
                        tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [item.seq])?;
                        ledger::fold::fold(tx, &item, Some(&body), &[])
                    })
                    .unwrap();
            };
            let feed = || {
                for (n, (ty, row)) in rows.iter().enumerate() {
                    page(&core, 7 + n as i64, ty, row.clone());
                }
            };
            if feed_first {
                feed();
                answer();
            } else {
                answer();
                feed();
            }
            let r = core.till_report().await.unwrap();
            assert_eq!(r.expected_cash_minor, 50_000 - cash, "{case}");
            let card: i64 = core
                .store
                .with_conn(|c| {
                    Ok(c.query_row(
                        "SELECT (SELECT COALESCE(SUM(-amount),0) FROM ledger_method_payouts)
                              + (SELECT COALESCE(SUM(amount),0) FROM ledger_refunds
                                  WHERE is_cash=0)",
                        [],
                        |r| r.get(0),
                    )?)
                })
                .unwrap();
            assert_eq!(card, 500 - cash, "{case}");
        }
    }
}

/// Two tills refund one sale and the server hears this one second: it is no
/// refund of the sale. Cash is a drawer row by the refund's own name, a card
/// has no row at all, and several ways are a pay-out by another name.
#[tokio::test]
async fn a_second_refund_the_sale_has_no_room_for_is_counted_once() {
    for legs in [
        vec![leg("Cash", 10_000)],
        vec![leg("Card", 10_000)],
        vec![leg("Cash", 4_000), leg("Card", 6_000)],
    ] {
        let (core, till) = sold_elsewhere().await;
        let act = core.new_act();
        give_rest(&core, &act, legs.clone()).await.unwrap();
        let op = ["refund_order", "refund_split"][legs.len() - 1];
        let (item, _) = on_the_wire(&core, op);
        core.store
            .with_tx(|tx| {
                tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [item.seq])?;
                ledger::fold::fold(tx, &item, Some(&json!({ "ok": true })), &[])
            })
            .unwrap();
        let ways: Vec<&str> = legs.iter().map(|l| l.method.as_str()).collect();
        let r = core.list_order_refunds(SALE.into()).await.unwrap();
        assert!(r.refunds.is_empty(), "{ways:?}: no refund of the sale");
        let cash: i64 = legs
            .iter()
            .filter(|l| l.method == "Cash")
            .map(|l| l.amount_minor)
            .sum();
        let drawer = || async { core.till_report().await.unwrap().expected_cash_minor };
        assert_eq!(drawer().await, 50_000 - cash, "{ways:?}, answered");
        if cash > 0 {
            let twice =
                uuid::Uuid::new_v5(&uuid::Uuid::parse_str(&act).unwrap(), b"given back twice");
            let mut row = json!({ "id": uuid::Uuid::new_v4(), "till_id": till, "amount": -cash,
                "kind": "pay_out", "note": "x",
                "created_at": madar_time::OffsetDateTime::now_utc().rfc3339() });
            match legs.len() {
                1 => row["client_ref"] = json!(act),
                _ => row["act_id"] = json!(twice),
            }
            page(&core, 9, "cash_movement", row);
            assert_eq!(drawer().await, 50_000 - cash, "{ways:?}, fed");
        }
        let card: i64 = core
            .store
            .with_conn(|c| {
                Ok(c.query_row(
                    "SELECT COALESCE(SUM(-amount),0) FROM ledger_method_payouts",
                    [],
                    |r| r.get(0),
                )?)
            })
            .unwrap();
        assert_eq!(card, if legs.len() == 2 { 6_000 } else { 0 }, "{ways:?}");
    }
}

/// The server books a refund by the other name than this till takes from the
/// answer. The till had not heard that the sale was voided, sent an ordinary
/// refund, and it was the rest that another till gave back first; or it gave
/// back the rest of a sale that was voided whole meanwhile. Counted once, the
/// answer first or the feed first.
#[tokio::test]
async fn a_refund_booked_by_its_other_name_is_counted_once() {
    for (legs, knew) in [
        (vec![leg("Cash", 500)], false),
        (vec![leg("Card", 500)], false),
        (vec![leg("Cash", 200), leg("Card", 300)], false),
        (vec![leg("Cash", 500)], true),
    ] {
        for feed_first in [false, true] {
            let ways: Vec<&str> = legs.iter().map(|l| l.method.as_str()).collect();
            let case = format!("{ways:?}, knew: {knew}, feed first: {feed_first}");
            let (core, till) = sold_elsewhere().await;
            if knew {
                elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
                emptied(&core, 5, Some(500));
            }
            let act = core.new_act();
            give_rest(&core, &act, legs.clone()).await.unwrap();
            let op = ["refund_order", "refund_split"][legs.len() - 1];
            let (item, _) = on_the_wire(&core, op);
            let answer = || {
                core.store
                    .with_tx(|tx| {
                        tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [item.seq])?;
                        ledger::fold::fold(tx, &item, Some(&json!({ "ok": true })), &[])
                    })
                    .unwrap();
            };
            let feed = || {
                let twice =
                    uuid::Uuid::new_v5(&uuid::Uuid::parse_str(&act).unwrap(), b"given back twice");
                for (n, l) in legs.iter().enumerate() {
                    let mut row = json!({ "id": uuid::Uuid::from_u128(0xf00 + n as u128),
                        "till_id": till, "amount": -l.amount_minor, "kind": "pay_out", "note": "x",
                        "created_at": madar_time::OffsetDateTime::now_utc().rfc3339() });
                    if knew {
                        row["client_ref"] = json!(act);
                    } else {
                        row["act_id"] = json!(twice);
                    }
                    let ty = if l.method == "Cash" {
                        "cash_movement"
                    } else {
                        row["method"] = json!(l.method);
                        row["is_cash"] = json!(false);
                        "method_payout"
                    };
                    page(&core, 7 + n as i64, ty, row);
                }
            };
            if feed_first {
                feed();
                answer();
            } else {
                answer();
                feed();
            }
            let sum = |name: &str| -> i64 {
                legs.iter()
                    .filter(|l| l.method == name)
                    .map(|l| l.amount_minor)
                    .sum()
            };
            let mine: i64 = drawers(&core)
                .iter()
                .filter(|d| d.0 == till)
                .map(|d| d.1)
                .sum();
            assert_eq!(mine, -sum("Cash"), "{case}: {:?}", drawers(&core));
            let r = core.till_report().await.unwrap();
            assert_eq!(r.expected_cash_minor, 50_000 - sum("Cash"), "{case}");
            let card: i64 = core
                .store
                .with_conn(|c| {
                    Ok(c.query_row(
                        "SELECT (SELECT COALESCE(SUM(-amount),0) FROM ledger_method_payouts)
                              + (SELECT COALESCE(SUM(amount),0) FROM ledger_refunds
                                  WHERE is_cash=0)",
                        [],
                        |r| r.get(0),
                    )?)
                })
                .unwrap();
            assert_eq!(card, sum("Card"), "{case}");
        }
    }
}

/// A server that does not say what is held: nothing is offered, and a refund
/// sheet left open over the void hands nothing out.
#[tokio::test]
async fn an_older_server_offers_no_rest() {
    let (core, _) = sold_elsewhere().await;
    elsewhere(&core, GOODS_BACK, "void", LATTE, 2, 10_000);
    emptied(&core, 5, None);
    assert_eq!(held(&core).await, 0);
    let act = core.new_act();
    give_rest(&core, &act, vec![leg("Cash", 500)])
        .await
        .unwrap_err();
    assert!(queued(&core, "refund_order").is_empty());
    // A figure on a sale that is not voided is no offer either.
    let (core, _) = sold_elsewhere().await;
    let mut row = core
        .store
        .with_conn(|c| ledger::local::stored_raw(c, T_ORDER, SALE))
        .unwrap()
        .unwrap();
    row["still_held"] = json!(500);
    page(&core, 5, "order", row);
    assert_eq!(held(&core).await, 0);
}

/// The main device knows the sale as voided and would say no: it is not asked,
/// and the refund goes to the server from this till's drawer.
#[tokio::test(flavor = "multi_thread")]
async fn the_rest_goes_back_where_the_shop_has_a_main_device() {
    use madar_hub::Act;
    let (_stub, shop) = two(&[Act::OpenTill, Act::VoidSale, Act::Refund]).await;
    let a = &shop[0];
    void_whole(a, SALE).await;
    crate::hub_run_tests::pass(&[&shop[0], &shop[1]], 2).await;
    let b = &shop[1];
    // Its copy of the other till's void has not reached the server: the figure
    // is from before that void, and nothing is offered on it.
    emptied(b, 9, Some(500));
    assert_eq!(held(b).await, 0);
    let sent = |c: &rusqlite::Connection| {
        Ok(c.execute("DELETE FROM outbox WHERE op_type='lan_mirror'", [])?)
    };
    assert_eq!(b.store.with_conn(sent).unwrap(), 1, "the other till's void");
    emptied(b, 10, Some(500));
    assert_eq!(held(b).await, 500);
    give_rest(b, &b.new_act(), vec![leg("Cash", 500)])
        .await
        .unwrap();
    let sent = queued(b, "refund_order");
    assert_eq!(sent.len(), 1);
    assert!(sent[0].get("payment_id").is_none());
    let open = crate::till::current(&b.store).unwrap().unwrap().id;
    assert_eq!(sent[0]["request"]["till_id"], json!(open));
}
