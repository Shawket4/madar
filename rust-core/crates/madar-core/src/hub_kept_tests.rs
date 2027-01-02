//! Money the server keeps for the owner to look at: it may still book it, so
//! nobody here takes it or gives it back again. And money an older app did over
//! all the same has one name on every road.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, busy_server, list, server_with, till};
use crate::giveback_tests::{leg, queued, refund, two_at, void, SALE};
use crate::hub_ask_tests::paid_by;
use crate::hub_run_tests::{charge, fire, open_till, pass, refusal, settle, shop, CARD, CASH};
use crate::hub_send_tests::{of, says, send, shop_server, waiting, Refuses};
use crate::ledger;
use crate::offline_b_tests::seed_methods;
use crate::store::{NewOutboxOp, OutboxItem};
use crate::testkit::StubResponse;
use crate::trust_tests::approval;
use crate::MadarCore;

const KEPT: (u16, &str) = (404, "KEPT_FOR_REVIEW");

fn dead(core: &MadarCore) -> Vec<OutboxItem> {
    let mut all = core.store.list_active().unwrap();
    all.retain(|r| r.status == "dead");
    all
}

async fn cash(core: &MadarCore) -> i64 {
    core.till_report().await.unwrap().expected_cash_minor
}

/// What the owner is told, sent already or not, and which acts the server must
/// leave alone.
fn told(core: &MadarCore) -> Value {
    let all = core.store.with_conn(|c| {
        let mut all = c.prepare("SELECT payload FROM outbox WHERE op_type='record_discard'")?;
        let all = all.query_map([], |r| r.get::<_, String>(0))?;
        Ok(all.collect::<Result<Vec<_>, _>>()?)
    });
    let all = all.unwrap();
    assert_eq!(all.len(), 1);
    let mut said: Value = serde_json::from_str(&all[0]).unwrap();
    said["request"].take()
}

fn asks_nothing_twice(words: &str) {
    assert!(
        words.contains("don't take it or give it back again"),
        "{words}"
    );
    assert!(words.contains("press Discard"), "{words}");
}

/// The server has booked it after all: its own copy of the sale comes down.
fn booked_later(core: &MadarCore, key: &str, change: impl FnOnce(&mut Value)) {
    core.store
        .with_tx(|tx| {
            let had = ledger::stored(tx, ledger::T_ORDER, key)?.unwrap();
            let mut row = had.srv_raw.unwrap_or(had.raw);
            change(&mut row);
            ledger::shadow(tx, ledger::T_ORDER, key, &row, 90)?;
            Ok(())
        })
        .unwrap();
}

/// The whole sale is voided, and the server keeps the void. It is not given back
/// again. Discarded, this till says what the server says: the sale stands and
/// can be voided, or the void it booked meanwhile is there.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_the_owner_has_is_not_given_back_again() {
    for booked in [false, true] {
        let refuses = Refuses::default();
        let stub = shop_server(&refuses).await;
        let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
        let a = &*both[usize::from(both[1].hub_status().here)];
        refuses.lock().unwrap().extend([("void_order", KEPT)]);
        let ways = || vec![leg("Cash", 10_500)];
        let before = cash(a).await;
        void(a, &a.new_act(), None, ways()).await.unwrap();
        let gone = cash(a).await;
        // The sale's 100.00 and its tip of 5.00 are out of the drawer.
        assert_eq!(gone, before - 10_500);
        send(&[a], 6).await;
        // The server hears the 100.00; it has the tip on the sale, and takes it
        // out by itself.
        let said = &of(&stub, "void_order")[0].envelope["request"];
        assert_eq!(said["amount"], 10_000);
        assert!(said.get("tip_amount").is_none());
        let row = dead(a).pop().expect("the person hears of it");
        let words = row.last_error.clone().unwrap();
        asks_nothing_twice(&words);
        assert_eq!(cash(a).await, gone, "the money went");

        let again = || a.void_order_approved(SALE.into(), "mistake".into(), None, true, None);
        assert_eq!(refusal(again().await), ("HUB_SALE_VOIDED".into(), words));
        assert!(void(a, &a.new_act(), None, ways()).await.is_err());
        assert_eq!(cash(a).await, gone);

        if booked {
            booked_later(a, SALE, |row| row["status"] = json!("voided"));
        }
        let act = of(&stub, "void_order").remove(0).act;
        let by = Some(approval("approvals.review"));
        assert!(a.discard_outbox_item(row.id, by).unwrap());
        assert!(dead(a).is_empty());
        assert_eq!(told(a)["hub_ops"], json!([format!("note:act:{act}")]));
        assert_eq!(cash(a).await, if booked { gone } else { before });
        let redone = void(a, &a.new_act(), None, ways()).await;
        assert_eq!(redone.is_err(), booked);
        assert_eq!(cash(a).await, gone, "once");
    }
}

/// The server has the bill and no payment of it, so it sends it down open.
fn sent_down_open(core: &MadarCore, bill: &str) {
    let round = core.hub_running().unwrap().with(|r| {
        let key = madar_hub::BillId::new(bill);
        let bill = r.node().state().bill(&key).unwrap();
        bill.rounds.first().unwrap().to_string()
    });
    let theirs = json!({ "id": bill, "client_key": bill, "branch_id": crate::testkit::BRANCH,
        "status": "open", "subtotal": 5_000, "opened_at": "2026-12-29T01:00:00Z",
        "opened_by": crate::testkit::TELLER,
        "rounds": [{ "id": round, "number": 1, "client_key": round,
                     "fired_at": "2026-12-29T01:00:00Z" }],
        "items": [{ "id": uuid::Uuid::from_u128(1), "line": { "name": "Latte", "qty": 1 },
                    "round_number": 1, "round_fired_at": "2026-12-29T01:00:00Z", "line_no": 0,
                    "line_total": 5_000, "voided": false }] });
    crate::hub_ask_tests::row(core, "open_ticket", bill, &theirs);
    core.hub_read_feed();
}

/// The same of a payment.
#[tokio::test(flavor = "multi_thread")]
async fn a_payment_the_owner_has_is_not_taken_again() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    let before = cash(a).await;
    charge(a, &bill, &t).await.unwrap();
    refuses
        .lock()
        .unwrap()
        .extend([("settle_open_ticket", KEPT)]);
    settle(a, &bill, &t, CASH).await.unwrap();
    let taken = cash(a).await;
    send(&[a], 6).await;
    let row = dead(a).pop().expect("the person hears of it");
    assert!(a.is_paid(&bill).unwrap());
    let Err(crate::error::CoreError::Validation { detail, .. }) =
        paid_by(a, &bill, &t, CARD, 4_000).await
    else {
        panic!("it was taken twice");
    };
    asks_nothing_twice(&detail);
    assert_eq!(detail, row.last_error.clone().unwrap());
    assert_eq!(cash(a).await, taken);

    let act = of(&stub, "settle_open_ticket").remove(0).act;
    let by = Some(approval("approvals.review"));
    assert!(a.discard_outbox_item(row.id, by).unwrap());
    assert_eq!(told(a)["hub_ops"], json!([format!("note:act:{act}")]));
    assert!(!a.is_paid(&bill).unwrap(), "it never happened");
    assert_eq!(cash(a).await, before);
    sent_down_open(a, &bill);
    // The guest pays now, and once. The latte is 50.00, and the shop's settings
    // (`testkit`) put 14 % tax on top, 7.00: 57.00.
    refuses.lock().unwrap().clear();
    charge(a, &bill, &t).await.unwrap();
    paid_by(a, &bill, &t, CASH, 5_700).await.unwrap();
    assert_eq!(cash(a).await, before + 5_700);
    let hub = a.hub_running().unwrap();
    hub.with(|r| {
        let state = r.node().state();
        let b = state.bill(&madar_hub::BillId::new(&*bill)).unwrap();
        assert_eq!((b.paid, b.flags.len()), (5_700, 0), "{:?}", b.flags);
    });
    assert!(charge(a, &bill, &t).await.is_err());
}

/// The same of a refund.
#[tokio::test(flavor = "multi_thread")]
async fn a_refund_the_owner_has_is_taken_off_when_it_never_happened() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let may = [madar_hub::Act::OpenTill, madar_hub::Act::Refund];
    let both = two_at(&stub, &may).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    refuses
        .lock()
        .unwrap()
        .extend([("refund_order", KEPT), ("refund_split", KEPT)]);
    let before = cash(a).await;
    let back = |amount| refund(a, SALE, vec![leg("Cash", amount)], Vec::new());
    back(3_000).await.unwrap();
    send(&[a], 6).await;
    let row = dead(a).pop().expect("the person hears of it");
    asks_nothing_twice(row.last_error.as_deref().unwrap());
    assert_eq!(cash(a).await, before - 3_000);
    let by = Some(approval("approvals.review"));
    assert!(a.discard_outbox_item(row.id, by).unwrap());
    assert_eq!(told(a)["hub_ops"].as_array().unwrap().len(), 1);
    assert_eq!(cash(a).await, before);
    // The right amount, once: no pay-in, no pay-out. All that a refund may give:
    // the sale's 100.00 without the tip of 5.00.
    back(10_000).await.unwrap();
    assert_eq!(cash(a).await, before - 10_000);
}

/// The person throws the void away, and the server has booked it meanwhile. With
/// internet the server is asked first: the till says so, nothing is thrown away
/// and nothing can be recorded twice. Without, the server hears of the discard
/// before it hears of what was recorded again.
#[tokio::test(flavor = "multi_thread")]
async fn a_kept_act_that_is_booked_is_not_recorded_again() {
    // Booked by this till's act, or by another till's: the same words.
    for (online, by_another) in [(true, false), (true, true), (false, false)] {
        let refuses = Refuses::default();
        let (no, up) = (refuses.clone(), Arc::new(AtomicBool::new(online)));
        let there = up.clone();
        let stub = server_with(Arc::default(), move |req| {
            if !req.path.starts_with("/sync/replay") {
                return says(req, &no);
            }
            let said = req.json();
            if said["op"] != "record_discard" || !there.load(Ordering::SeqCst) {
                return Some(StubResponse::json(503, json!({})));
            }
            assert_eq!(said["request"]["ask"], true);
            Some(StubResponse::json(
                200,
                json!({ "recorded": false, "already_booked":
                        { "op_type": "void_order", "amount_minor": 10_500, "by_another": by_another } }),
            ))
        })
        .await;
        let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
        let a = &*both[usize::from(both[1].hub_status().here)];
        refuses.lock().unwrap().extend([("void_order", KEPT)]);
        let ways = || vec![leg("Cash", 10_500)];
        void(a, &a.new_act(), None, ways()).await.unwrap();
        let gone = cash(a).await;
        send(&[a], 6).await;
        let row = dead(a).pop().unwrap();
        assert!(a
            .discard_question(row.id.clone())
            .contains("never changed hands"));
        let by = || Some(approval("approvals.review"));
        let thrown = a.discard_asked(row.id.clone(), by()).await;
        if online {
            let Err(crate::error::CoreError::Validation { field, detail }) = thrown else {
                panic!("{thrown:?}");
            };
            assert_eq!(field, "already_booked");
            assert!(detail.contains("105"), "{detail}");
            assert!(detail.contains("Don't record it again"), "{detail}");
            assert!(dead(a).is_empty(), "nothing left to look at");
            assert!(
                queued(a, "record_discard").is_empty(),
                "nothing thrown away"
            );
            assert_eq!(cash(a).await, gone);
            assert!(void(a, &a.new_act(), None, ways()).await.is_err());
            continue;
        }
        assert!(thrown.unwrap());
        refuses.lock().unwrap().clear();
        void(a, &a.new_act(), None, ways()).await.unwrap();
        send(&[a], 6).await;
        let mut sent = Vec::new();
        for req in stub.requests("/sync/hub") {
            let push: madar_hub::cloud::HubPush = serde_json::from_value(req.json()).unwrap();
            let acts = push
                .ops
                .iter()
                .filter_map(|op| madar_hub::cloud::HubAct::of(&op.body));
            sent.extend(acts.filter_map(|x| x.envelope["op"].as_str().map(str::to_owned)));
        }
        let of = |op: &str| sent.iter().rposition(|s| s == op);
        assert!(of("record_discard").is_some(), "{sent:?}");
        assert!(sent.iter().position(|s| s == "record_discard") < of("void_order"));
    }
}

/// A manager confirmed the payment at another till, and the server booked it by
/// that. Whoever throws this till's kept copy away hears so, in both languages:
/// nothing is thrown away, the bill stays paid, and can't be charged again.
#[tokio::test(flavor = "multi_thread")]
async fn a_payment_confirmed_at_another_till_is_not_thrown_away() {
    for (locale, words) in [
        (
            "en",
            ["57", "confirmed at another till", "Don't charge it again"],
        ),
        ("ar", ["57", "اتأكدت من جهاز تاني", "متحصّلهاش تاني"]),
    ] {
        let refuses = Refuses::default();
        let no = refuses.clone();
        let stub = server_with(Arc::default(), move |req| {
            if !req.path.starts_with("/sync/replay") {
                return says(req, &no);
            }
            let booked = json!({ "op_type": "settle_open_ticket", "amount_minor": 5_700,
                "by_another": true });
            let said = json!({ "recorded": false, "already_booked": booked });
            Some(StubResponse::json(200, said))
        })
        .await;
        let shop = shop(&stub, 1).await;
        let a = &*shop[0];
        pass(&[a], 25).await;
        let t = open_till(a).await;
        let bill = fire(a, 5_000).await;
        charge(a, &bill, &t).await.unwrap();
        refuses
            .lock()
            .unwrap()
            .extend([("settle_open_ticket", KEPT)]);
        settle(a, &bill, &t, CASH).await.unwrap();
        let taken = cash(a).await;
        send(&[a], 6).await;
        a.set_locale(locale.into());
        let row = dead(a).pop().expect("the person hears of it");
        let by = Some(approval("approvals.review"));
        let thrown = a.discard_asked(row.id, by).await;
        let Err(crate::error::CoreError::Validation { field, detail }) = thrown else {
            panic!("{thrown:?}");
        };
        assert_eq!(field, "already_booked");
        assert!(words.iter().all(|w| detail.contains(w)), "{detail}");
        assert!(dead(a).is_empty() && queued(a, "record_discard").is_empty());
        assert_eq!(cash(a).await, taken);
        assert!(a.is_paid(&bill).unwrap());
        assert!(charge(a, &bill, &t).await.is_err());
    }
}

/// The pull shows that the server booked it: the notice goes by itself, and no
/// record says that anything was thrown away. Somebody else's void is not it.
#[tokio::test(flavor = "multi_thread")]
async fn the_notice_goes_once_the_pull_shows_it_booked() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    refuses.lock().unwrap().extend([("void_order", KEPT)]);
    void(a, &a.new_act(), None, vec![leg("Cash", 10_500)])
        .await
        .unwrap();
    let gone = cash(a).await;
    send(&[a], 6).await;
    let row = dead(a).pop().unwrap();
    let said: Value = serde_json::from_str(&row.payload).unwrap();
    for (at, left) in [
        (json!("2020-01-01T00:00:00Z"), 1),
        (said["request"]["voided_at"].clone(), 0),
    ] {
        booked_later(a, SALE, |row| {
            row["status"] = json!("voided");
            row["voided_at"] = at;
        });
        a.clear_booked().unwrap();
        assert_eq!(dead(a).len(), left);
        assert_eq!(cash(a).await, gone);
    }
    assert!(queued(a, "record_discard").is_empty());
    // The sale is voided in the books: from the sheet of its items, and as a
    // whole.
    let more = void(a, &a.new_act(), None, vec![leg("Cash", 10_500)]).await;
    let Err(crate::error::CoreError::Validation { field, detail }) = more else {
        panic!("{more:?}");
    };
    let words = "Nothing is left on this sale to void.";
    assert_eq!((&*field, &*detail), ("order_id", words));
    let whole = a.void_order_approved(SALE.into(), "mistake".into(), None, true, None);
    let words = "This sale was voided, so its money already went back.";
    let said = ("HUB_SALE_VOIDED".to_owned(), words.to_owned());
    assert_eq!(refusal(whole.await), said);
    assert_eq!(cash(a).await, gone);
}

/// A shop without a hub: a void given up on without an answer is what it was,
/// its own words and its own way out.
#[tokio::test(flavor = "multi_thread")]
async fn without_a_hub_nothing_is_kept_for_the_owner() {
    let stub = busy_server().await;
    let a = till(&stub).await;
    seed_methods(&a);
    let t = open_till(&a).await;
    let bill = fire(&a, 5_000).await;
    settle(&a, &bill, &t, CASH).await.unwrap();
    let row = a.store.pending().unwrap();
    let row = row.iter().find(|r| r.op_type == "settle_open_ticket");
    let row = row.unwrap();
    a.store.note_failing(row.seq, a.corrected_now_ms()).unwrap();
    a.store.mark_dead(row.seq, "no answer").unwrap();
    assert!(!a.owner_has(&row.id).unwrap());
    let Err(crate::error::CoreError::Validation { detail, .. }) =
        paid_by(&a, &bill, &t, CARD, 4_000).await
    else {
        panic!("it was taken twice");
    };
    assert_eq!(detail, crate::i18n::tr("en", "bill.already_paid_waits"));
    let by = Some(approval("approvals.review"));
    assert!(a.discard_outbox_item(row.id.clone(), by).unwrap());
    assert!(told(&a).get("hub_ops").is_none());
}

/// `row` in the queue again with another amount, as a new row of the same thing.
fn done_over(core: &MadarCore, row: &OutboxItem, amount: i64) -> NewOutboxOp {
    let mut said: Value = serde_json::from_str(&row.payload).unwrap();
    said["amount"] = json!(amount);
    let over = NewOutboxOp {
        id: row.id.clone(),
        op_type: row.op_type.clone(),
        idempotency_key: row.idempotency_key.clone(),
        payload: said.to_string(),
        event_at: row.event_at.clone(),
        user_id: row.user_id.clone(),
        till_id: row.till_id.clone(),
        entity_type: row.entity_type.clone(),
        entity_id: row.entity_id.clone(),
        ..Default::default()
    };
    core.store.enqueue(&over).unwrap();
    over
}

/// An app from before did a kept void over with another amount, under the same
/// id: it is that act's next try, in the log and when the hub is off.
#[tokio::test(flavor = "multi_thread")]
async fn other_money_has_one_name_on_every_road() {
    for off in [false, true] {
        let refuses = Refuses::default();
        let stub = shop_server(&refuses).await;
        let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
        let a = &*both[usize::from(both[1].hub_status().here)];
        refuses.lock().unwrap().extend([("void_order", KEPT)]);
        let ways = vec![leg("Cash", 10_500)];
        void(a, &a.new_act(), None, ways).await.unwrap();
        send(&[a], 6).await;
        let row = dead(a).pop().unwrap();
        let over = done_over(a, &row, 9_000);
        let said: Value = serde_json::from_str(&row.payload).unwrap();
        let first = said["void_id"].as_str().unwrap();
        let act = madar_hub::cloud::act_name(first, &a.lan_device_id().into()).to_string();
        let name = || {
            let rows = a.store.pending().unwrap();
            let row = rows.iter().find(|r| r.id == over.id).unwrap();
            let (mut said, _) = a.replay_envelope(row).ok().unwrap();
            a.hub_name_act(row, &mut said);
            (said["act"].clone(), said["void_id"].clone())
        };
        pass(&[a], 1).await;
        let own = name();
        assert_eq!(own, (json!(act), json!(first)));
        if off {
            a.hub_links_stop();
            a.hub_run_drop();
            assert_eq!(name(), own, "as its copy in the log");
            continue;
        }
        refuses.lock().unwrap().clear();
        send(&[a], 6).await;
        assert_eq!(waiting(a), Vec::<String>::new());
        assert!(dead(a).is_empty(), "booked, and not shown as refused");
        let sent = of(&stub, "void_order");
        let tries: Vec<_> = sent.iter().map(|x| (&*x.act, x.again)).collect();
        assert_eq!(tries, [(&*act, 0), (&*act, 1)]);
    }
}

/// How the hub is not running here when a kept void is thrown away.
#[derive(Clone, Copy, Debug, PartialEq)]
enum Without {
    /// It stopped, and the next send starts it again.
    Stopped,
    /// It cannot start: the till has not pulled far enough.
    CannotStart,
    /// The owner switched it off for the branch, and on again later.
    SwitchedOff,
}

/// The synced staff list as a pull brings it: Sara is a manager here.
fn staff_list(core: &MadarCore) {
    let id = crate::testkit::TELLER;
    let row = json!({ "id": id, "user_id": id, "name": "Sara", "role": "branch_manager",
        "role_kinds": ["branch_manager"], "is_active": true, "authz_epoch": 7, "seq": 1,
        "capabilities": ["orders.create", "payments.take", "till.open", "orders.void"] });
    let page = serde_json::from_value(json!({ "full": false, "next": 1, "has_more": false,
        "server_time": "2026-12-31T10:00:00Z",
        "changes": [{ "seq": 1, "type": "teller", "id": id, "op": "upsert", "data": row }] }));
    let (branch, none) = (crate::testkit::BRANCH, Default::default());
    crate::sync_pull::apply_page(&core.store, branch, &page.unwrap(), &none, false).unwrap();
    let sara = &core.hub_people().people[&madar_hub::PersonId::new(id)];
    assert!(sara.may.contains(&madar_hub::Act::VoidSale), "it came");
}

/// The hub was not running on this till when the void was thrown away: the till
/// keeps that, through a restart, and tells the log once, when it runs again. It
/// never says that the sale was voided. The void done after is sent.
#[tokio::test(flavor = "multi_thread")]
async fn what_was_thrown_away_without_the_hub_is_told_when_it_runs() {
    for how in [Without::Stopped, Without::CannotStart, Without::SwitchedOff] {
        let refuses = Refuses::default();
        let stub = shop_server(&refuses).await;
        let rights = [madar_hub::Act::OpenTill, madar_hub::Act::VoidSale];
        let both = two_at(&stub, &rights).await;
        let a = &*both[usize::from(both[1].hub_status().here)];
        // From here on everybody's rights are the synced list's, on both.
        both.iter().for_each(|core| staff_list(core));
        refuses.lock().unwrap().extend([("void_order", KEPT)]);
        let again = || async { void(a, &a.new_act(), None, vec![leg("Cash", 10_500)]).await };
        let before = cash(a).await;
        again().await.unwrap();
        let gone = cash(a).await;
        send(&[a], 6).await;
        let row = dead(a).pop().unwrap();
        let act = of(&stub, "void_order").remove(0).act;
        let both = &both;
        let switch = |version, on| async move {
            let key = |c: &MadarCore| Some(c.hub_own().unwrap().key().unwrap().public());
            let devices = [(&*both[0], key(&both[0])), (&*both[1], key(&both[1]))];
            bundle(a, Some(list(version, on, &devices))).await;
        };

        match how {
            Without::Stopped => a.hub_run_drop(),
            Without::CannotStart => {
                a.hub_pull_past(10);
                a.hub_run_drop();
            }
            Without::SwitchedOff => switch(50, false).await,
        }
        let by = Some(approval("approvals.review"));
        assert!(a.discard_outbox_item(row.id, by).unwrap(), "{how:?}");
        assert_eq!(cash(a).await, before, "{how:?}");
        let names = told(a)["hub_ops"].clone();
        assert_eq!(names, json!([format!("note:act:{act}")]), "{how:?}");
        let kept = || a.store.kv_list_prefix(crate::hub_kept::K_NEVER).unwrap();
        if how != Without::Stopped {
            for _ in 0..2 {
                a.hub_run_ensure();
                assert!(a.hub_running().is_none(), "{how:?}");
                assert_eq!(kept().len(), 1, "{how:?}: written down with it");
            }
        }
        match how {
            Without::Stopped => {}
            Without::CannotStart => {
                let (code, words) = refusal(again().await);
                assert_eq!(code, "HUB_NOT_READY", "{words}");
                a.hub_pull_past(0);
            }
            Without::SwitchedOff => switch(51, true).await,
        }

        let never = || {
            let hub = a.hub_running().unwrap();
            hub.with(|r| {
                let log = r.node().ledger();
                let all = log
                    .ops()
                    .filter(|op| op.id().as_str().starts_with("not-done:"));
                (all.count(), r.was_thrown_away(&act))
            })
        };
        for _ in 0..2 {
            a.hub_run_ensure();
            assert_eq!(never(), (1, true), "{how:?}: once");
            assert!(kept().is_empty(), "{how:?}");
            a.hub_run_drop();
        }
        a.hub_run_ensure();
        // Nobody hands it the people: a start reads the synced list itself.
        for _ in 0..60 {
            if a.hub_ready() {
                break;
            }
            pass(&[a], 1).await;
        }
        again().await.unwrap();
        assert_eq!(cash(a).await, gone, "{how:?}");
        refuses.lock().unwrap().clear();
        send(&[a], 6).await;
        let sent = of(&stub, "void_order").len();
        let mut left = dead(a);
        // Sent past the hub while it was not running, to a test server that has
        // no answer to one.
        left.retain(|r| r.op_type != "record_discard");
        assert!(left.is_empty(), "{how:?}: {left:?} of {sent} sent");
        let mut left = waiting(a);
        left.retain(|op| op != "record_discard");
        assert_eq!(left, Vec::<String>::new(), "{how:?}");
        let sent = of(&stub, "void_order");
        assert_eq!(sent.len(), 2, "{how:?}");
        assert_ne!(sent[0].envelope["void_id"], sent[1].envelope["void_id"]);
        assert!(again().await.is_err(), "{how:?}");
        assert_eq!(cash(a).await, gone, "{how:?}: once");
    }
}

/// A discard sent from here, of a void the server had booked: the shop's log has
/// it again, and nobody voids that sale once more.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_that_was_booked_comes_back_into_the_log() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    refuses.lock().unwrap().extend([("void_order", KEPT)]);
    let ways = || vec![leg("Cash", 10_500)];
    void(a, &a.new_act(), None, ways()).await.unwrap();
    send(&[a], 6).await;
    let row = dead(a).pop().unwrap();
    let by = Some(approval("approvals.review"));
    assert!(a.discard_outbox_item(row.id.clone(), by).unwrap());
    let said = OutboxItem {
        op_type: "record_discard".into(),
        payload: json!({ "request": told(a) }).to_string(),
        ..row
    };
    let state = || {
        let hub = a.hub_running().unwrap();
        hub.with(|r| {
            let sales = &r.node().state().kitchen.sales;
            sales.values().filter(|s| !s.voids.is_empty()).count()
        })
    };
    assert_eq!(state(), 0);
    a.hub_booked_after_all(&said, Some(&json!({ "id": "x" })));
    assert_eq!(state(), 0);
    let name = told(a)["hub_ops"][0].clone();
    let booked = json!({ "already_booked": { "op": name, "op_type": "void_order" } });
    a.hub_booked_after_all(&said, Some(&booked));
    assert_eq!(state(), 1);
    let (code, _) = refusal(void(a, &a.new_act(), None, ways()).await);
    assert_eq!(code, "HUB_SALE_VOIDED");
}

/// A void refused, done over with another amount, kept, thrown away while the
/// server books it late, recorded at the first amount, refused, and done over at
/// the second amount: the amounts are those of the first void, and it is another
/// void all the same. It is sent. The simulator found it (Discard, seed 102).
#[tokio::test(flavor = "multi_thread")]
async fn back_at_the_first_amount_it_is_sent() {
    const NO: (u16, &str) = (422, "NOT_TODAY");
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    let answers = |no| {
        refuses.lock().unwrap().insert("void_order", no);
    };
    let whole = || async { void(a, &a.new_act(), None, vec![leg("Cash", 10_500)]).await };
    answers(NO);
    whole().await.unwrap();
    send(&[a], 6).await;
    let row = dead(a).pop().expect("refused");
    let first = a.hub_act_of(&row).unwrap();
    answers(KEPT);
    done_over(a, &row, 9_999);
    send(&[a], 6).await;
    let row = dead(a).pop().expect("kept");
    assert!(a.owner_has(&row.id).unwrap());

    let by = Some(approval("approvals.review"));
    assert!(a.discard_outbox_item(row.id.clone(), by).unwrap());
    whole().await.unwrap();
    let said = OutboxItem {
        op_type: "record_discard".into(),
        payload: json!({ "request": told(a) }).to_string(),
        ..row
    };
    let names = told(a)["hub_ops"].clone();
    let kept_try = names.as_array().unwrap().last().unwrap();
    let booked = json!({ "already_booked": { "op": kept_try, "op_type": "void_order" } });
    a.hub_booked_after_all(&said, Some(&booked));
    answers(NO);
    send(&[a], 6).await;
    let row = dead(a).pop().expect("refused, by its own name");
    refuses.lock().unwrap().clear();
    done_over(a, &row, 9_999);
    send(&[a], 6).await;
    assert!(dead(a).is_empty());
    assert_eq!(waiting(a), Vec::<String>::new());

    // Each act once, by its name and its try. A whole void says what the sale
    // came to, 100.00, without the tip of 5.00 (`whole_void_amount`).
    let sent = of(&stub, "void_order");
    let mut sent: Vec<_> = sent
        .iter()
        .map(|x| {
            let amount = x.envelope["request"]["amount"].as_i64().unwrap();
            (x.act != first, x.again, amount)
        })
        .collect();
    sent.sort_unstable();
    let all = [
        (false, 0, 10_000),
        (false, 1, 9_999),
        (true, 0, 10_000),
        (true, 1, 9_999),
    ];
    assert_eq!(sent, all);
}

/// A refund has one name: its row's key, the name the server gets, the act in
/// the shop's log and the money there. What was thrown away is found by it.
#[tokio::test(flavor = "multi_thread")]
async fn a_refund_and_its_row_have_one_name() {
    for (op, legs) in [
        ("refund_order", vec![leg("Cash", 3_000)]),
        ("refund_split", vec![leg("Cash", 1_000), leg("Card", 2_000)]),
    ] {
        let stub = shop_server(&Refuses::default()).await;
        let may = [madar_hub::Act::OpenTill, madar_hub::Act::Refund];
        let both = two_at(&stub, &may).await;
        let a = &*both[usize::from(both[1].hub_status().here)];
        refund(a, SALE, legs, Vec::new()).await.unwrap();
        let mut rows = a.store.pending().unwrap().into_iter();
        let row = rows.find(|r| r.op_type == op).unwrap();
        let name = row.idempotency_key.clone();
        assert!(uuid::Uuid::parse_str(&name).is_ok(), "{name}");
        let said: Value = serde_json::from_str(&row.payload).unwrap();
        assert_eq!(said["request"]["client_ref"], json!(name), "{op}");
        let act = madar_hub::cloud::act_name(&name, &a.lan_device_id().into()).to_string();
        assert_eq!(a.hub_act_of(&row), Some(act.clone()), "{op}");
        let in_log = a.hub_running().unwrap().with(|r| {
            let log = r.node().ledger();
            let money = |id: &str| log.get(&madar_hub::OpId::new(id)).is_some();
            money(&format!("refund:{name}")) || money(&format!("sale-refund:{name}"))
        });
        assert!(in_log, "{op}");
        send(&[a], 6).await;
        let sent: Vec<_> = of(&stub, op).into_iter().map(|x| x.act).collect();
        assert_eq!(sent, [act]);
    }
}

/// What the server keeps is not done over before it is thrown away: not by the
/// same press again, not by Retry, and not by a row an app from before left.
#[tokio::test(flavor = "multi_thread")]
async fn nothing_kept_is_done_over_without_a_discard() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let may = [
        madar_hub::Act::OpenTill,
        madar_hub::Act::VoidSale,
        madar_hub::Act::Refund,
    ];
    let both = two_at(&stub, &may).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    refuses.lock().unwrap().extend([("void_order", KEPT)]);
    let ways = |amount| vec![leg("Cash", amount)];
    void(a, &a.new_act(), None, ways(10_500)).await.unwrap();
    let gone = cash(a).await;
    send(&[a], 6).await;
    let row = dead(a).pop().expect("kept");
    let first = of(&stub, "void_order");
    assert_eq!(first.len(), 1);

    let press = a.void_order_approved(SALE.into(), "mistake".into(), None, true, None);
    assert_eq!(refusal(press.await).0, "HUB_SALE_VOIDED");
    for amount in [10_500, 10_000] {
        assert!(void(a, &a.new_act(), None, ways(amount)).await.is_err());
        assert!(refund(a, SALE, ways(amount), Vec::new()).await.is_err());
    }
    for _ in 0..2 {
        let _ = a.retry_outbox().await;
        send(&[a], 6).await;
        assert_eq!(dead(a).len(), 1, "still to be looked at");
    }
    done_over(a, &row, 10_000);
    send(&[a], 6).await;
    let acts = |all: Vec<madar_hub::cloud::HubAct>| -> Vec<_> {
        all.into_iter().map(|x| x.key()).collect()
    };
    assert_eq!(acts(of(&stub, "void_order")), acts(first), "one act");
    assert!(of(&stub, "refund_order").is_empty());
    assert_eq!(cash(a).await, gone, "once");
}

/// The owner dealt with it, and may have entered it by hand: the person hears
/// that before it is thrown away, once, and can still throw it away.
#[tokio::test(flavor = "multi_thread")]
async fn what_the_owner_dealt_with_is_said_before_it_goes() {
    let refuses = Refuses::default();
    let no = refuses.clone();
    let stub = server_with(Arc::default(), move |req| {
        if !req.path.starts_with("/sync/replay") {
            return says(req, &no);
        }
        assert_eq!(req.json()["request"]["ask"], true);
        let said = json!({ "op_type": "void_order", "amount_minor": 10_000 });
        let said = json!({ "recorded": false, "already_reviewed": said });
        Some(StubResponse::json(200, said))
    })
    .await;
    let both = two_at(&stub, &[madar_hub::Act::OpenTill, madar_hub::Act::VoidSale]).await;
    let a = &*both[usize::from(both[1].hub_status().here)];
    refuses.lock().unwrap().extend([("void_order", KEPT)]);
    let before = cash(a).await;
    let ways = vec![leg("Cash", 10_500)];
    void(a, &a.new_act(), None, ways).await.unwrap();
    let gone = cash(a).await;
    send(&[a], 6).await;
    let row = dead(a).pop().unwrap();
    let by = || Some(approval("approvals.review"));
    let first = a.discard_asked(row.id.clone(), by()).await;
    let Err(crate::error::CoreError::Validation { field, detail }) = first else {
        panic!("{first:?}");
    };
    assert_eq!(field, "already_reviewed");
    assert_eq!(detail, crate::i18n::tr("en", "sync.owner_dealt"));
    assert!(detail.contains("may have entered it by hand"), "{detail}");
    assert_eq!((dead(a).len(), cash(a).await), (1, gone));
    assert!(a.owner_has(&row.id).unwrap(), "it still stands here");
    assert!(a.discard_asked(row.id, by()).await.unwrap());
    assert!(dead(a).is_empty());
    // What the sale came to, without the tip.
    assert_eq!(told(a)["amount_minor"], 10_000);
    assert_eq!(cash(a).await, before);
}

/// `two_at` writes the sale into each till's own drawer. In a shop it is in one:
/// `a`'s, and `b` knows that.
fn one_drawer_has_the_sale(a: &MadarCore, b: &MadarCore) {
    use ledger::{write_row, Origin, T_ORDER, T_TILL};
    let own = |c: &MadarCore| crate::till::current(&c.store).unwrap().unwrap().id;
    let (of_a, of_b) = (own(a), own(b));
    for (core, other) in [(a, &of_b), (b, &of_a)] {
        let row = json!({ "id": other, "branch_id": crate::testkit::BRANCH, "teller_id": "x",
            "teller_name": "Mona", "status": "open", "opening_cash": 50_000,
            "opened_at": "2026-12-01T08:00:00Z" });
        let write = |c: &rusqlite::Connection| {
            write_row(c, T_TILL, other, &row, Origin::Feed(1), None)?;
            Ok(())
        };
        core.store.with_conn(write).unwrap();
    }
    let write = |c: &rusqlite::Connection| {
        let mut sale = ledger::local::stored_raw(c, T_ORDER, SALE)?.unwrap();
        sale["till_id"] = json!(of_a);
        sale["shift_id"] = json!(of_a);
        write_row(c, T_ORDER, SALE, &sale, Origin::Feed(1), None)?;
        Ok(())
    };
    b.store.with_conn(write).unwrap();
}

/// The hub is switched off with a void in its log that the server never heard
/// of. The till's own queue sends it and hears a plain no; the log's copy gets
/// there too, and is kept for the owner, or booked. Thrown away, the server must
/// hear of both, and with the hub on again the guest can have their money, at
/// this till or another.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_thrown_away_while_the_hub_was_off_can_be_done_again() {
    const NO: &str = "A note is required when void reason is 'other'";
    let mut wrong = Vec::new();
    for booked in [false, true] {
        for again_at_b in [false, true] {
            for gap in [0, 5 * 60, 26 * 3_600] {
                let why = format!("booked {booked}, again at B {again_at_b}, {gap} s");
                let refuses = Refuses::default();
                let down = Arc::new(AtomicBool::new(false));
                let (is_down, r) = (down.clone(), refuses.clone());
                let stub = server_with(Arc::default(), move |req| {
                    let sends =
                        req.path.starts_with("/sync/hub") || req.path.starts_with("/sync/replay");
                    if sends && is_down.load(Ordering::SeqCst) {
                        return Some(StubResponse::hangup());
                    }
                    if !req.path.starts_with("/sync/replay") {
                        return says(req, &r);
                    }
                    let said = req.json();
                    Some(match said["op"].as_str().unwrap_or_default() {
                        "void_order" => StubResponse::json(400, json!({ "error": NO })),
                        "record_discard" => {
                            let mut answer = json!({ "recorded": said["request"]["ask"] != true });
                            if let (true, Some(op)) = (booked, said["request"]["hub_ops"].get(0)) {
                                answer["already_booked"] =
                                    json!({ "op": op, "op_type": "void_order", "amount_minor": 10_500 });
                            }
                            StubResponse::json(200, answer)
                        }
                        _ => StubResponse::json(200, json!({ "status": "ok" })),
                    })
                })
                .await;
                if !booked {
                    refuses.lock().unwrap().extend([("void_order", KEPT)]);
                }
                let can = [madar_hub::Act::OpenTill, madar_hub::Act::VoidSale];
                let both = two_at(&stub, &can).await;
                let main = usize::from(both[1].hub_status().here);
                let (a, b) = (&*both[main], &*both[1 - main]);
                both.iter().for_each(|core| staff_list(core));
                one_drawer_has_the_sale(a, b);
                send(&[a, b], 6).await;
                let ways = || vec![leg("Cash", 10_500)];
                let key = |c: &MadarCore| Some(c.hub_own().unwrap().key().unwrap().public());
                let devices = [(&*both[0], key(&both[0])), (&*both[1], key(&both[1]))];
                let full = cash(a).await;
                assert_eq!((full, cash(b).await), (60_500, 50_000), "{why}");
                down.store(true, Ordering::SeqCst);
                void(a, &a.new_act(), None, ways()).await.unwrap();
                pass(&[a, b], 2).await;
                for c in [a, b] {
                    bundle(c, Some(list(50, false, &devices))).await;
                }
                down.store(false, Ordering::SeqCst);
                for c in [a, b] {
                    c.store.clear_network_backoff().unwrap();
                }
                send(&[a, b], 8).await;
                assert_eq!(cash(a).await, full - 10_500, "{why}");
                let row = dead(a).pop().expect("the till hears no");
                let by = Some(approval("approvals.review"));
                let thrown = a.discard_asked(row.id, by).await;
                if booked {
                    let gone = matches!(&thrown, Err(crate::error::CoreError::Validation { field, .. })
                        if field == "already_booked");
                    if !gone || cash(a).await != full - 10_500 {
                        wrong.push(format!("{why}: {thrown:?} cash {}", cash(a).await));
                    }
                    continue;
                }
                assert!(thrown.unwrap(), "{why}");
                assert_eq!(cash(a).await, full, "{why}");
                send(&[a, b], 4).await;
                bundle(b, Some(list(50, false, &devices))).await;
                let told = stub.requests("/sync/replay").into_iter().map(|r| r.json());
                let told =
                    told.filter(|e| e["op"] == "record_discard" && e["request"]["ask"] != true);
                let told: Vec<_> = told.map(|e| e["request"]["hub_ops"].clone()).collect();
                for c in [a, b] {
                    c.clock_skew_secs.fetch_add(gap, Ordering::Relaxed);
                    bundle(c, Some(list(51, true, &devices))).await;
                    c.hub_run_ensure();
                }
                crate::hub_run_tests::link(&[a, b]).await;
                for _ in 0..90 {
                    pass(&[a, b], 1).await;
                }
                for c in [a, b] {
                    crate::hub_ask_tests::may(c, crate::testkit::TELLER, &can);
                }
                send(&[a, b], 10).await;
                refuses.lock().unwrap().clear();
                // By hand, each till's own drawer:
                //                                   A's        B's
                //   opening cash                  500.00     500.00
                //   the sale, 100.00 + 5.00 tip   +105.00          -
                //   first void, out of A's        -105.00          -
                //   thrown away: it never was     +105.00          -
                //   before the second void        605.00     500.00
                //   second void handed over at A  -105.00          -
                //                                 500.00     500.00
                //   or handed over at B                 -    -105.00
                //                                 605.00     395.00
                // The server's own sum for the same two drawers: MadarRust
                // `hub_sync_tests::a_void_done_again_leaves_the_drawer_it_came_from`.
                let before = (cash(a).await, cash(b).await);
                let c = if again_at_b { b } else { a };
                let again = void(c, &c.new_act(), None, ways()).await;
                send(&[a, b], 8).await;
                let now = (cash(a).await, cash(b).await);
                let had = (60_500, 50_000);
                let want = if again_at_b {
                    (60_500, 39_500)
                } else {
                    (50_000, 50_000)
                };
                let named = told.len() == 1 && told[0].as_array().is_some_and(|n| !n.is_empty());
                if again.is_err() || before != had || now != want || !named {
                    wrong.push(format!(
                        "{why}: {again:?} cash {before:?}, {now:?} not {want:?} told {told:?}"
                    ));
                }
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

/// A manager says that the card machine of a dead till took a payment, and the
/// server does not book it. Whoever may only throw records away can't take his
/// word back; one who may give it can, with the same press. Then the bill is
/// charged again, as another payment, and the server has that one alone. Was
/// the dead till the main device too, its successor marked the bill, and who
/// charges it next is asked once to look at the card machine, as ever.
#[tokio::test(flavor = "multi_thread")]
async fn a_managers_word_is_taken_back_and_the_bill_charged_again() {
    for of_the_main_device in [true, false] {
        let refuses = Refuses::default();
        let stub = shop_server(&refuses).await;
        let shop = shop(&stub, 2).await;
        pass(&[&shop[0], &shop[1]], 25).await;
        let main = shop
            .iter()
            .position(|c| c.hub_running().unwrap().with(|r| r.node().is_hub()))
            .unwrap();
        let first = if of_the_main_device { main } else { 1 - main };
        let (a, b) = (&*shop[first], &*shop[1 - first]);
        let may_vouch = |c: &MadarCore| {
            c.hub.running.stop_reading_people();
            let mut people = c.hub_people();
            let who = madar_hub::PersonId::new(crate::testkit::TELLER);
            let who = people.people.get_mut(&who).unwrap();
            who.may.insert(madar_hub::Act::ResolvePayment);
            people.version += 1;
            c.hub_running().unwrap().with(|r| r.set_people(people));
        };
        let t = open_till(a).await;
        let bill = fire(a, 5_000).await;
        charge(a, &bill, &t).await.unwrap();
        a.hub_card_started(bill.clone()).unwrap();
        pass(&[a, b], 2).await;
        // The till is there: it says itself what became of the money.
        may_vouch(&shop[main]);
        let vouch = || b.hub_resolve_payment(bill.clone(), CARD.into(), Some("0042".into()), None);
        let here = refusal(vouch().await.map(|_| ()));
        assert_eq!(here.0, "HUB_DEVICE_HERE", "{}", here.1);
        a.hub_links_stop();
        a.hub_run_drop();
        pass(&[b], 60).await;
        may_vouch(b);
        refuses
            .lock()
            .unwrap()
            .extend([("settle_open_ticket", KEPT)]);
        vouch().await.unwrap();
        send(&[b], 6).await;
        let row = dead(b).pop().expect("the manager hears of it");
        let seen = || {
            b.hub_running().unwrap().with(|r| {
                let state = r.node().state();
                let b = state.bill(&madar_hub::BillId::new(&*bill)).unwrap();
                let flags: Vec<_> = b.flags.iter().cloned().collect();
                (b.paid > 0, b.payments.len(), flags)
            })
        };
        assert_eq!(seen(), (true, 1, vec![]));
        let asks = b.discard_question(row.id.clone());
        assert!(asks.contains("unpaid again on every till"), "{asks}");
        assert!(asks.contains("card machine shows no payment. This can't be undone here"));
        let words = row.last_error.clone().unwrap();
        assert!(
            words.contains("Only this till can take that back"),
            "{words}"
        );
        // The Sync list names the money and how it was paid, in the till's
        // language now.
        for l in ["ar", "en"] {
            b.set_locale(l.into());
            let shown = b.list_outbox().unwrap();
            let shown = shown.into_iter().find(|r| r.id == row.id).unwrap();
            let way = b.payment_method_label("card".into());
            assert_eq!(shown.amount_minor, Some(5_700), "with the tax");
            let about = shown.about.expect("what it was for");
            assert!(about.contains(&way), "{about}");
            let said = ["sync.err_kept_money", "sync.word_only_here"].map(|k| crate::i18n::tr(l, k));
            assert_eq!(shown.last_error, Some(said.join(" ")));
            let asks = crate::i18n::tr(l, "sync.discard_word_body");
            assert_eq!(b.discard_question(row.id.clone()), asks);
        }
        let alone = b.discard_asked(row.id.clone(), None).await;
        assert_eq!(refusal(alone.map(|_| ())).0, "DISCARD_NEEDS_MANAGER");
        let only_records = Some(approval("approvals.review"));
        let no = b.discard_asked(row.id.clone(), only_records).await;
        assert_eq!(refusal(no.map(|_| ())).0, "DISCARD_NEEDS_MANAGER");
        assert_eq!((seen(), dead(b).len()), ((true, 1, vec![]), 1));
        let by = Some(approval("till.force_close"));
        assert!(b.discard_asked(row.id, by).await.unwrap());
        let device = madar_hub::DeviceId::new(a.lan_device_id().to_lowercase());
        let look = madar_hub::Flag::CheckFirst { device };
        let flags = if of_the_main_device {
            vec![look]
        } else {
            vec![]
        };
        assert_eq!(seen(), (false, 0, flags));
        let kept = of(&stub, "settle_open_ticket").remove(0);
        let names = told(b)["hub_ops"].clone();
        assert_eq!(names, json!([format!("note:act:{}", kept.act)]));

        refuses.lock().unwrap().clear();
        sent_down_open(b, &bill);
        if of_the_main_device {
            let first = refusal(charge(b, &bill, &t).await);
            assert_eq!(first.0, "HUB_CHECK_FIRST");
            assert!(first.1.contains("may have taken payment"), "{}", first.1);
            assert_eq!(crate::hub_run_tests::state(b, &bill), "check_first");
            b.hub_charge(bill.clone(), t.clone(), vec![], None, None, false, true)
                .await
                .unwrap();
        } else {
            charge(b, &bill, &t).await.unwrap();
        }
        settle(b, &bill, &t, CASH).await.unwrap();
        send(&[b], 6).await;
        assert_eq!(seen(), (true, 1, vec![]));
        let sent = of(&stub, "settle_open_ticket");
        assert_eq!(sent.len(), 2, "one refused, one booked");
        // In no order: the other one is another act, of another payment.
        let other: Vec<_> = sent.iter().filter(|s| s.act != kept.act).collect();
        assert_eq!(other.len(), 1);
        assert_ne!(other[0].envelope["payment_id"], kept.envelope["payment_id"]);
        assert!(charge(b, &bill, &t).await.is_err(), "once");
    }
}
