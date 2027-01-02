//! A bill sent and paid before this till knew the server's name for it: it is
//! one sale, whatever lands first, whether the answer came back or a main
//! device booked it, and whatever was given back of it meanwhile.

use super::refused::*;
use super::*;
use crate::giveback_tests::{leg, pick};

/// Two plates sent and paid with no connection: 228.00, of it 100.00 by card,
/// and 5.00 cash on top for the waiter.
async fn paid_offline() -> (Arc<World>, Stub, Arc<MadarCore>, String, String) {
    let (world, stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = two_plates(&core).await;
    let shown = core.get_ticket(bill.clone()).await.unwrap().bill.unwrap();
    assert_eq!(shown.total_minor, TOTAL);
    let split = |method: &str, amount_minor| crate::checkout::CheckoutSplit {
        payment_method_id: method.into(),
        amount_minor,
    };
    core.settle_ticket_split(
        bill.clone(),
        till.clone(),
        CASH.into(),
        None,
        Some(500),
        Some(CASH.into()),
        None,
        None,
        None,
        None,
        vec![],
        vec![split(CASH, TOTAL - 10_000), split(CARD, 10_000)],
        false,
        None,
        None,
        None,
        None,
        Some(TOTAL),
    )
    .await
    .unwrap();
    (world, stub, core, till, bill)
}

const TOTAL: i64 = 22_800;
const DRAWER: i64 = TOTAL - 10_000 + 500;

/// The shop's main device handed the bill and its payment to the server: the
/// till hears that they are booked, and no more.
fn booked_by_the_main_device(world: &World, core: &MadarCore) {
    for row in core.store.pending().unwrap() {
        if !matches!(&*row.op_type, "open_ticket" | "settle_open_ticket") {
            continue;
        }
        let (env, _) = core.replay_envelope(&row).ok().unwrap();
        assert!(world.apply(&env).0 < 300, "{env}");
        core.store.mark_acked(row.seq, None).unwrap();
    }
}

/// The server's sale is the one the till rang: the ways, the tip, the lines.
fn as_rung(world: &World, core: &MadarCore, bill: &str) {
    let mut sale = sales(world).remove(0);
    let rung = core
        .store
        .with_conn(|c| {
            let raw: String = c.query_row(
                "SELECT raw FROM ledger_orders WHERE okey=?1",
                [bill],
                |r| r.get(0),
            )?;
            Ok(serde_json::from_str::<Value>(&raw)?)
        })
        .unwrap();
    for k in [
        "payment_method",
        "payment_legs",
        "tip_amount",
        "tip_payment_method",
        "tip_is_cash",
        "tax_amount",
        "subtotal",
    ] {
        sale[k] = rung[k].clone();
    }
    let id = sale["id"].as_str().unwrap().to_string();
    let line = |name: &str, price: i64| {
        json!({ "id": uid(&format!("line of {name}")), "order_id": id, "menu_item_id": uid(name), "item_name": name,
            "name_translations": {}, "size_label": null, "quantity": 1, "unit_price": price, "line_total": price,
            "cost_missing": false, "deductions_snapshot": [], "addons": [], "optionals": [] })
    };
    sale["items"] = json!([line("steak", 15_000), line("cola", 5_000)]);
    world.put("order", &id, sale);
}

/// All that a person reads of it: the drawer, the cash tips, what was voided
/// and refunded, the ways, and the sale in the list.
async fn read_off(core: &MadarCore) -> String {
    let r = core.till_report().await.unwrap();
    let ways: Vec<_> = r
        .payment_lines
        .iter()
        .map(|l| format!("{l:?}"))
        .collect();
    let list = core.list_till_orders().await.unwrap();
    let list: Vec<_> = list
        .iter()
        .map(|o| (o.status.replace("queued", "completed"), o.total_minor, o.voided_minor, o.refunded_minor))
        .collect();
    format!(
        "drawer {} tips {} voided {} voids {} refunds {} {ways:?} {list:?}",
        r.expected_cash_minor,
        r.cash_tips_minor,
        r.voided_amount_minor,
        r.voids_issued_minor,
        r.refunds_issued_minor
    )
}

/// No main device: the bill and its money wait together and go in the order
/// they were made. Whatever is late or lost, it is one sale with one drawer.
#[tokio::test]
async fn a_bill_sent_and_paid_offline_is_one_sale() {
    for what in ["the bill first", "the bill is kept back", "no answer to the bill", "no answer to either"] {
        let (world, _stub, core, till) = shop().await;
        offline(&world, &core);
        let bill = order(&core, None).await;
        charge(&core, &bill, &till, CASH, None, Some(17_100)).await.unwrap();
        assert_eq!(cash(&core).await, 17_100, "{what}: not sent yet");
        match what {
            "the bill first" => refuse(&world, "settle_open_ticket", 503),
            "the bill is kept back" => refuse(&world, "fire_open_ticket", 503),
            "no answer to the bill" => world.lose.lock().unwrap().push("fire_open_ticket".into()),
            _ => world
                .lose
                .lock()
                .unwrap()
                .extend(["fire_open_ticket".into(), "settle_open_ticket".into()]),
        }
        back_online(&world, &core);
        core.store.clear_network_backoff().unwrap();
        let _ = core.drain_outbox().await;
        core.set_online(true);
        if what == "the bill is kept back" {
            assert!(world.applied.lock().unwrap().iter().all(|e| e["op"] != "settle_open_ticket"),
                "the money does not go before its bill");
        }
        read(&core).await;
        assert_eq!(cash(&core).await, 17_100, "{what}: half way");
        assert_eq!(core.list_till_orders().await.unwrap().len(), 1, "{what}");
        accept(&world);
        paid_once(&world, &core, 17_100).await;
    }
}

/// Booked by the main device, which says no more than that.
#[tokio::test]
async fn a_bill_booked_by_the_main_device_is_one_sale() {
    let (world, _stub, core, _, bill) = paid_offline().await;
    let before = read_off(&core).await;
    assert_eq!(cash(&core).await, DRAWER);
    booked_by_the_main_device(&world, &core);
    assert_eq!(read_off(&core).await, before, "booked, not read yet");
    as_rung(&world, &core, &bill);
    back_online(&world, &core);
    read(&core).await;
    assert_eq!(read_off(&core).await, before);
    assert_eq!(ledger_rows(&core).len(), 1);
}

/// The feed has the sale before the till hears that the main device booked it,
/// its own or the copy it keeps of a neighbour's: then it is the server's sale,
/// number and all, without the app being started again.
#[tokio::test]
async fn a_sale_the_feed_had_first_is_the_servers_once_booked() {
    for copy in [false, true] {
        let (world, _stub, core, _, bill) = paid_offline().await;
        let rows = core.store.pending().unwrap();
        let said: Vec<String> = rows
            .iter()
            .filter(|i| matches!(&*i.op_type, "open_ticket" | "settle_open_ticket"))
            .map(|i| core.replay_envelope(i).ok().unwrap().0.to_string())
            .collect();
        for env in &said {
            assert!(world.apply(&serde_json::from_str(env).unwrap()).0 < 300);
        }
        as_rung(&world, &core, &bill);
        let (_, _stub2, other, _) = shop().await;
        let till = if copy { &other } else { &core };
        if copy {
            crate::mirror_replay_op(&other.store, &said[1]);
        }
        let theirs = sales(&world).remove(0);
        let feed = crate::ledger::apply::PageCtx {
            full: false,
            window_from: None,
            stream_window_from: None,
            now_ms: 0,
            horizon: None,
        };
        till.store
            .with_tx(|tx| crate::ledger::apply::upsert(tx, "order", &theirs, 9, &feed))
            .unwrap();
        let named = || {
            till.store
                .with_conn(|c| {
                    let sql = "SELECT server_id, order_ref FROM ledger_orders";
                    let all = c
                        .prepare(sql)?
                        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
                        .collect::<Result<Vec<(Option<String>, Option<String>)>, _>>()?;
                    Ok(all)
                })
                .unwrap()
        };
        assert_eq!(named().len(), 1);
        assert_eq!(named()[0].0, None, "still on its way");
        for row in till.store.pending().unwrap() {
            till.store.mark_acked(row.seq, None).unwrap();
            // Without a main device a row is marked so and nothing else.
            assert_eq!(named()[0].0, None, "marked");
            till.store.mark_booked(row.seq).unwrap();
        }
        let text = |k: &str| theirs[k].as_str().map(str::to_string);
        assert_eq!(named(), [(text("id"), text("order_ref"))], "copy: {copy}");
    }
}

/// "Booked" for a till's own row, or for one the ledger has no row of, changes
/// nothing but the queue.
#[tokio::test]
async fn booked_leaves_a_till_and_other_rows_alone() {
    let (_, _stub, core, till) = shop().await;
    let held = || {
        core.store
            .with_conn(|c| {
                let mut all = Vec::new();
                for t in ["tills", "orders", "cash", "refunds", "method_payouts"] {
                    let n = format!("SELECT COUNT(*) FROM ledger_{t}");
                    all.push(c.query_row(&n, [], |r| r.get::<_, i64>(0))?.to_string());
                }
                let sql = "SELECT raw || COALESCE(srv_raw,'') || origin || srv_seq || acked FROM ledger_tills";
                let mut st = c.prepare(sql)?;
                let tills = st.query_map([], |r| r.get(0))?;
                all.extend(tills.collect::<Result<Vec<String>, _>>()?);
                Ok(all)
            })
            .unwrap()
    };
    let before = held();
    let kinds = [
        (Some("till"), Some(till.as_str())),
        (Some("customer"), Some("c1")),
        (Some("order"), Some("not here")),
        (Some("order"), None),
        (None, None),
    ];
    for (n, (ty, key)) in kinds.into_iter().enumerate() {
        let id = format!("row-{n}");
        let op = crate::store::NewOutboxOp {
            id: id.clone(),
            op_type: "lan_mirror".into(),
            idempotency_key: id,
            payload: "{}".into(),
            event_at: "2026-09-14T10:00:00Z".into(),
            entity_type: ty.map(str::to_string),
            entity_id: key.map(str::to_string),
            ..Default::default()
        };
        let seq = core.store.enqueue(&op).unwrap();
        core.store.mark_booked(seq).unwrap();
        assert!(core.store.pending().unwrap().iter().all(|r| r.seq != seq));
        assert_eq!(held(), before, "{ty:?} {key:?}");
    }
}

/// Another till: the feed brought the sale, and only then it hears, by the name
/// the bill had on the till that opened it, that it was paid, and that money of
/// it was given back.
#[tokio::test]
async fn a_bill_heard_by_its_first_name_after_the_feed_is_one_sale() {
    for twice in [false, true] {
        let (world, _stub, core, _, bill) = paid_offline().await;
        let act = core.new_act();
        let ways = vec![leg("Card", 1_000), leg("Cash", 2_000)];
        let why = "customer".to_string();
        core.refund_by(Some(act), bill.clone(), ways, why, None, vec![], None, None)
            .await
            .unwrap();
        let said: Vec<String> = core
            .store
            .pending()
            .unwrap()
            .iter()
            .filter(|i| matches!(&*i.op_type, "settle_open_ticket" | "refund_split"))
            .map(|i| core.replay_envelope(i).ok().unwrap().0.to_string())
            .collect();
        assert_eq!(said.len(), 2);
        booked_by_the_main_device(&world, &core);
        as_rung(&world, &core, &bill);
        let (_, _stub2, other, _) = shop().await;
        let theirs = sales(&world).remove(0);
        other
            .store
            .with_tx(|tx| {
                use crate::ledger::{write_row, Origin, T_ORDER};
                let key = theirs["idempotency_key"].as_str().unwrap();
                write_row(tx, T_ORDER, key, &theirs, Origin::Feed(9), None)?;
                Ok(())
            })
            .unwrap();
        for env in &said {
            crate::mirror_replay_op(&other.store, env);
            if twice {
                crate::mirror_replay_op(&other.store, env);
            }
        }
        let rows = ledger_rows(&other);
        assert_eq!(rows.len(), 1, "{rows:?}");
        for name in [bill.as_str(), theirs["id"].as_str().unwrap()] {
            let due = crate::ledger::views::order_refunds(&other.store, name)
                .unwrap()
                .unwrap();
            assert_eq!(due.refundable_remaining_minor, TOTAL - 3_000, "{name}");
        }
    }
}

const ACTS: [&str; 3] = ["refund", "item", "whole"];

/// What a person gives back of it, and what the drawer then holds.
async fn give_back(core: &Arc<MadarCore>, sale: &str, act: &str) -> i64 {
    match act {
        "refund" => {
            let way = vec![leg("Cash", 3_000)];
            crate::giveback_tests::refund(core, sale, way, vec![]).await.unwrap();
            DRAWER - 3_000
        }
        "item" => {
            let sheet = core.void_sheet(sale.into()).await.expect("its items");
            assert!(sheet.whole_only.is_none(), "{sheet:?}");
            let lines = Some(vec![pick(&sheet.lines[1].order_item_id, 1)]);
            let due = core.void_due(sale.into(), lines.clone()).await.unwrap();
            assert_eq!(due.handed_minor, 5_700);
            let way = vec![leg("Cash", 5_700)];
            core.void_lines(core.new_act(), sale.into(), lines, way, "mistake".into(), None, None)
                .await
                .unwrap();
            DRAWER - 5_700
        }
        _ => {
            core.void_order(sale.into(), "mistake".into(), None, true).await.unwrap();
            0
        }
    }
}

/// Money given back of it before the till knew the server's name for the sale,
/// or after: the same figures, and nothing of it can be given back twice.
#[tokio::test]
async fn what_was_given_back_stays_with_the_sale() {
    for act in ACTS {
        for first in [true, false] {
            let what = format!("{act}, before the two were joined: {first}");
            if act == "item" && first {
                // A bill's items have no names of the server's yet: until the
                // sale is here only the whole of it can be voided.
                continue;
            }
            let (world, _stub, core, _, bill) = paid_offline().await;
            booked_by_the_main_device(&world, &core);
            as_rung(&world, &core, &bill);
            core.store.with_conn(|c| Ok(c.execute("UPDATE outbox SET next_attempt_at=9e15", [])?)).unwrap();
            let mut holds = 0;
            let mut before = String::new();
            if first {
                holds = give_back(&core, &bill, act).await;
                assert_eq!(cash(&core).await, holds, "{what}");
                before = read_off(&core).await;
            }
            // Its own act stays here: nothing but the sale is read.
            refuse(&world, "void_order", 503);
            refuse(&world, "void_lines", 503);
            refuse(&world, "refund_order", 503);
            back_online(&world, &core);
            read(&core).await;
            if !first {
                // The screen still has the name it was paid under.
                holds = give_back(&core, &bill, act).await;
            } else {
                assert_eq!(read_off(&core).await, before, "{what}");
            }
            assert_eq!(cash(&core).await, holds, "{what}");
            assert_eq!(ledger_rows(&core).len(), 1, "{what}");
            let due = core.list_order_refunds(bill.clone()).await.unwrap();
            let left = match act {
                "refund" => TOTAL - 3_000,
                "item" => TOTAL - 5_700,
                _ => 0,
            };
            let there = core.list_till_orders().await.unwrap().remove(0);
            let same = core.list_order_refunds(there.id.clone()).await.unwrap();
            if act != "whole" {
                assert_eq!(same.refundable_remaining_minor, left, "{what}");
                assert_eq!(due.refundable_remaining_minor, left, "{what}, by its first name");
            } else {
                assert_eq!(there.status, "voided", "{what}");
                assert!(core.void_order(there.id, "mistake".into(), None, true).await.is_err());
            }
        }
    }
}

/// A till of a test shop that kept the two apart before this version: they are
/// joined when it starts, by the name the server says the bill had here. What
/// was given back of either copy stays, and a bill like it stays its own.
#[tokio::test]
async fn two_rows_kept_before_become_one() {
    for given in ["nothing", "of ours", "of theirs", "of both", "ours voided"] {
        let (world, _stub, core, till, bill) = paid_offline().await;
        booked_by_the_main_device(&world, &core);
        as_rung(&world, &core, &bill);
        let theirs = sales(&world).remove(0);
        let key = theirs["idempotency_key"].as_str().unwrap().to_string();
        let back = |order: &str, name: &str| {
            json!({ "client_ref": uid(name), "order_id": order, "till_id": till, "amount": 1_000,
                "method": "Cash", "is_cash": true, "issued_at": now() })
        };
        if given == "ours voided" {
            core.void_order(bill.clone(), "mistake".into(), None, true)
                .await
                .unwrap();
        }
        // As the version before wrote it: the server's row beside the own one.
        core.store
            .with_tx(|tx| {
                use crate::ledger::{write_row, Origin, T_ORDER, T_REFUND};
                let mut told = theirs.clone();
                told.as_object_mut().unwrap().remove("open_ticket_key");
                write_row(tx, T_ORDER, &key, &told, Origin::Feed(9), None)?;
                tx.execute(
                    "UPDATE ledger_orders SET raw=?1 WHERE okey=?2",
                    [&theirs.to_string(), &key],
                )?;
                if matches!(given, "of ours" | "of both") {
                    let row = back(&bill, "ours");
                    write_row(tx, T_REFUND, &uid("ours"), &row, Origin::Local, None)?;
                }
                if matches!(given, "of theirs" | "of both") {
                    let row = back(theirs["id"].as_str().unwrap(), "theirs");
                    write_row(tx, T_REFUND, &uid("theirs"), &row, Origin::Local, None)?;
                }
                // Another bill of the same money and the same minute.
                let mut other = theirs.clone();
                for k in ["id", "idempotency_key", "open_ticket_id", "open_ticket_key", "order_ref"] {
                    other[k] = json!(uid(&format!("another {k}")));
                }
                let okey = other["idempotency_key"].as_str().unwrap();
                write_row(tx, T_ORDER, okey, &other, Origin::Feed(10), None)?;
                Ok(())
            })
            .unwrap();
        assert_eq!(ledger_rows(&core).len(), 3, "{given}");
        for start in 1..=2 {
            core.store
                .with_tx(|tx| crate::ledger::fold::settle_told(tx))
                .unwrap();
            assert_eq!(ledger_rows(&core).len(), 2, "{given}, start {start}");
            let back = match given {
                "nothing" => 0,
                "of both" => 2_000,
                "ours voided" => DRAWER,
                _ => 1_000,
            };
            assert_eq!(cash(&core).await, 2 * DRAWER - back, "{given}, start {start}");
        }
        let due = core.list_order_refunds(key.clone()).await.unwrap();
        let left = match given {
            "of both" => TOTAL - 2_000,
            "nothing" => TOTAL,
            "ours voided" => {
                let list = core.list_till_orders().await.unwrap();
                assert_eq!(list.iter().filter(|o| o.status == "voided").count(), 1);
                continue;
            }
            _ => TOTAL - 1_000,
        };
        assert_eq!(due.refundable_remaining_minor, left, "{given}");
    }
}
