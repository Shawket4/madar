//! One bill whose send reached the server and whose answer did not come back:
//! one card, one payment, and money taken twice is never dropped in silence.

use super::refused::*;
use super::*;
use crate::one_bill::{judge, Answer, Known};

/// The bill's send lands `n` times without an answer getting back.
fn lose(world: &World, op: &str, n: usize) {
    let mut lose = world.lose.lock().unwrap();
    lose.extend(std::iter::repeat_n(op.to_string(), n));
}

/// A bill the server has and this till was never told so, `n` sends long.
async fn unanswered(n: usize) -> (Arc<World>, Stub, Arc<MadarCore>, String, String, String) {
    let (world, stub, core, till) = shop().await;
    lose(&world, "fire_open_ticket", n);
    let mine = order(&core, None).await;
    let theirs = world.server_bill(&mine);
    assert_ne!(mine, theirs, "the server has it");
    (world, stub, core, till, mine, theirs)
}

fn name(method: &str) -> &'static str {
    if method == CASH {
        "Cash"
    } else {
        "Card"
    }
}

/// The cash the till says is in the drawer, and what it wants a person for.
async fn says(core: &Arc<MadarCore>) -> (i64, Vec<(bool, i64, i64)>) {
    let open = core.paid_twice().unwrap();
    let open = open
        .iter()
        .map(|p| (p.certain, p.amount_minor, p.cash_minor))
        .collect();
    (cash(core).await, open)
}

async fn pay(core: &MadarCore, bill: &str, till: &str, method: &str) {
    let r = charge(core, bill, till, method, None, Some(17_100)).await;
    assert_eq!(field(r), "charged");
}

const PAIRS: [(&str, &str); 4] = [(CASH, CASH), (CASH, CARD), (CARD, CASH), (CARD, CARD)];

// ── One card ────────────────────────────────────────────────────────────────

/// The read that brings the server's copy asks again at once: one card, and it
/// is paid once.
#[tokio::test]
async fn an_unanswered_bill_is_one_card_after_the_next_read() {
    let (world, _stub, core, till, mine, _) = unanswered(1).await;
    read(&core).await;
    let bills = board(&core).await;
    // The pump has its own task: give it its turn.
    let bills = if bills.len() == 1 {
        bills
    } else {
        tokio::time::sleep(std::time::Duration::from_millis(400)).await;
        board(&core).await
    };
    assert_eq!(bills.len(), 1, "{bills:?}");
    pay(&core, &mine, &till, CASH).await;
    paid_once(&world, &core, 17_100).await;
}

/// The kitchen's copy of the round names the bill: one card, though no answer
/// ever gets through.
#[tokio::test]
async fn the_kitchens_copy_ties_the_two_ids() {
    let (world, _stub, core, till, mine, theirs) = unanswered(1_000).await;
    let round = {
        let applied = world.applied.lock().unwrap();
        let sent = applied.iter().find(|e| e["op"] == "fire_open_ticket");
        sent.unwrap()["request"]["round_idempotency_key"]
            .as_str()
            .unwrap()
            .to_string()
    };
    let id = crate::kds::derive_kitchen_ticket_id(&round).unwrap();
    world.put(
        "kitchen_ticket",
        &id,
        json!({ "id": id, "branch_id": testkit::BRANCH, "source_type": "open_ticket", "source_id": theirs,
            "round_number": 1, "status": "firing", "created_at": now(), "items": [] }),
    );
    read(&core).await;
    let bills = board(&core).await;
    assert_eq!(bills.len(), 1, "{bills:?}");
    assert_eq!(bills[0].id, theirs);
    pay(&core, &theirs, &till, CASH).await;
    assert!(!core.bill_paid_key(mine).is_empty(), "paid, by either id");
    world.lose.lock().unwrap().clear();
    paid_once(&world, &core, 17_100).await;
}

/// Nobody can say: the unsent card is marked, and Charge asks a person first.
#[tokio::test]
async fn an_unsure_bill_asks_before_it_is_charged() {
    let (world, _stub, core, till, mine, theirs) = unanswered(1_000).await;
    read(&core).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let bills = board(&core).await;
    let marked: Vec<_> = bills
        .iter()
        .filter(|b| b.maybe_there)
        .map(|b| b.id.clone())
        .collect();
    assert_eq!((bills.len(), marked), (2, vec![mine.clone()]));
    let key = core.before_charge_key(mine.clone()).await.unwrap();
    assert_eq!(key, "bill.unsure");
    let r = charge(&core, &mine, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_unsure");
    assert_eq!(cash(&core).await, 0, "no money before the answer");
    // The server's card is not in doubt.
    assert_eq!(core.before_charge_key(theirs).await.unwrap(), "");
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    world.lose.lock().unwrap().clear();
    paid_once(&world, &core, 17_100).await;
}

/// "Charge anyway" is said of one Charge: put away or opened again, the next
/// one asks.
#[tokio::test]
async fn charge_anyway_counts_once() {
    let (world, _stub, core, till, mine, _) = unanswered(1_000).await;
    read(&core).await;
    let asks = |core: Arc<MadarCore>, mine: String| async move {
        core.before_charge_key(mine).await.unwrap()
    };
    assert_eq!(asks(core.clone(), mine.clone()).await, "bill.unsure");
    core.charge_anyway(mine.clone()).unwrap();
    assert_eq!(asks(core.clone(), mine.clone()).await, "bill.unsure");
    let r = charge(&core, &mine, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_unsure", "opened again");
    core.charge_anyway(mine.clone()).unwrap();
    core.charge_over(mine.clone());
    let r = charge(&core, &mine, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_unsure", "put away");
    assert_eq!(cash(&core).await, 0);
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    core.charge_over(mine);
    world.lose.lock().unwrap().clear();
    paid_once(&world, &core, 17_100).await;
}

/// The wait for the server is before the question. Whoever has answered it does
/// not wait once more at Pay.
#[tokio::test]
async fn charge_anyway_does_not_wait_again() {
    let world = Arc::new(World::there());
    let slow = Arc::new(AtomicBool::new(false));
    let (w, s) = (world.clone(), slow.clone());
    let stub = Stub::start(move |r| {
        let a = w.handle(r);
        if s.load(SeqCst) && r.path.starts_with("/sync/replay") {
            return a.map(|a| a.after_ms(12_000));
        }
        a
    })
    .await;
    let core = another(&stub).await;
    let till = core.open_till(0, None).await.unwrap().till.unwrap().id;
    flush(&core).await;
    lose(&world, "fire_open_ticket", 1_000);
    let mine = order(&core, None).await;
    read(&core).await;
    slow.store(true, SeqCst);
    core.set_online(true);
    core.charge_anyway(mine.clone()).unwrap();
    let at = std::time::Instant::now();
    core.sure_before_charge(&mine).await.unwrap();
    assert!(at.elapsed().as_secs() < 2, "{:?}", at.elapsed());
    pay(&core, &mine, &till, CASH).await;
}

/// Asked in time, the bill another till has paid is not charged again.
#[tokio::test]
async fn a_bill_paid_on_another_till_is_not_charged_here() {
    let (world, stub, core, till, mine, theirs) = unanswered(1_000).await;
    let other = another(&stub).await;
    let till2 = other.open_till(0, None).await.unwrap().till.unwrap().id;
    read(&other).await;
    pay(&other, &theirs, &till2, CASH).await;
    flush(&other).await;
    core.pull(false).await.unwrap();
    world.lose.lock().unwrap().clear();
    let key = core.before_charge_key(mine.clone()).await.unwrap();
    assert_eq!(key, "bill.closed_elsewhere");
    let r = charge(&core, &mine, &till, CASH, None, Some(17_100)).await;
    assert!(r.is_err(), "no second payment");
    assert!(world.told.lock().unwrap().is_empty());
}

/// Offline nothing was read since, so nothing is in doubt: no mark, no question.
#[tokio::test]
async fn a_bill_sent_offline_is_not_marked() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let mine = order(&core, None).await;
    let _ = core.drain_outbox().await;
    let _ = core.pull(false).await;
    let bills = board(&core).await;
    assert_eq!(bills.len(), 1);
    assert!(!bills[0].maybe_there);
    assert_eq!(core.before_charge_key(mine.clone()).await.unwrap(), "");
    pay(&core, &mine, &till, CASH).await;
    back_online(&world, &core);
    paid_once(&world, &core, 17_100).await;
}

/// Reads one after another do not send the bill over and over: each asks once,
/// and never two at a time.
#[tokio::test]
async fn a_read_asks_once() {
    let (world, _stub, core, _till, _mine, _) = unanswered(1_000).await;
    let sent = |w: &World| {
        let a = w.applied.lock().unwrap();
        a.iter().filter(|e| e["op"] == "fire_open_ticket").count()
    };
    for _ in 0..5 {
        core.pull(false).await.unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
    }
    let n = sent(&world);
    assert!((2..=7).contains(&n), "{n} sends for five reads");
    tokio::time::sleep(std::time::Duration::from_millis(1_000)).await;
    assert!(sent(&world) <= n + 1, "and none without a read");
}

/// Marked by a read, and then the server says no to it: nothing is in doubt,
/// and it is charged like any refused bill sent again with no internet.
#[tokio::test]
async fn a_no_ends_the_doubt() {
    let (world, _stub, core, till) = shop().await;
    world.up.store(false, SeqCst);
    let bill = order(&core, None).await;
    refuse(&world, "fire_open_ticket", 422);
    world.up.store(true, SeqCst);
    read(&core).await;
    flush(&core).await;
    assert!(
        board(&core).await[0].refused.is_some(),
        "the server said no"
    );
    offline(&world, &core);
    core.send_bill_again(bill.clone()).await.unwrap();
    assert!(!board(&core).await[0].maybe_there);
    pay(&core, &bill, &till, CASH).await;
}

/// The core's half of a till that stays offline with work queued: a lost answer
/// turns it offline, and then it sends nothing by itself, though the bill is
/// due and reads work. The app's check is what brings it back, and everything
/// goes, once.
#[tokio::test]
async fn after_a_lost_answer_the_queue_waits_for_a_check() {
    let (world, _stub, core, till, mine, _) = unanswered(1_000).await;
    pay(&core, &mine, &till, CASH).await;
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    let online = || core.current_session().is_some_and(|s| s.online);
    // Sends get no answer, reads do.
    for _ in 0..4 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    assert!(!online(), "the lost answers alone turned it offline");
    world.lose.lock().unwrap().clear();
    let _ = core.store.clear_network_backoff();
    assert!(!online());
    let sent = || world.applied.lock().unwrap().len();
    let before = sent();
    // Every wake the pump has by itself: a write, a due time.
    core.wake_pump();
    tokio::time::sleep(std::time::Duration::from_millis(2_000)).await;
    assert_eq!(sent(), before, "offline it sends nothing by itself");
    assert!(core.probe_connectivity().await);
    flush(&core).await;
    paid_once(&world, &core, 17_100).await;
}

// ── Money taken twice ───────────────────────────────────────────────────────

async fn another(stub: &Stub) -> Arc<MadarCore> {
    let other = testkit::online_core(&stub.base, "").await;
    crate::offline_b_tests::seed_methods(&other);
    let next = format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH);
    other.store.kv_put(&next, "1").unwrap();
    other.set_online(true);
    other
}

/// Both cards charged on one till, in whatever order and with whatever: one
/// sale, the second payment waits for a person, and the drawer has what was put
/// in it until they say what became of it.
#[tokio::test]
async fn a_bill_paid_twice_on_one_till_is_said() {
    for (a, b) in PAIRS {
        for own_first in [false, true] {
            let what = format!("{} then {}, own first {own_first}", name(a), name(b));
            let (world, _stub, core, till, mine, theirs) = unanswered(1_000).await;
            read(&core).await;
            core.charge_anyway(mine.clone()).unwrap();
            core.charge_anyway(theirs.clone()).unwrap();
            let (one, two) = if own_first {
                (&mine, &theirs)
            } else {
                (&theirs, &mine)
            };
            pay(&core, one, &till, a).await;
            pay(&core, two, &till, b).await;
            world.lose.lock().unwrap().clear();
            flush(&core).await;
            read(&core).await;
            let sold = sales(&world);
            assert_eq!(sold.len(), 1, "{what}");
            let booked = if sold[0]["payment_method"] == name(a) {
                b
            } else {
                a
            };
            let extra = if booked == CASH { 17_100 } else { 0 };
            let first = if sold[0]["payment_method"] == "Cash" {
                17_100
            } else {
                0
            };
            assert_eq!(
                says(&core).await,
                (first + extra, vec![(true, 17_100, extra)]),
                "{what}: {:?}",
                ledger_rows(&core)
            );
            let it = core.paid_twice().unwrap().remove(0);
            assert!(
                it.words.contains("171.00") && it.words.contains(name(booked)),
                "{}",
                it.words
            );
            // Sent again by hand, it is still the same one entry.
            core.retry_outbox().await.unwrap();
            read(&core).await;
            assert_eq!(says(&core).await.1.len(), 1, "{what}");
            let done = core
                .close_second_payment(it.id, false, approved())
                .await
                .unwrap();
            assert!(done, "{what}");
            assert_eq!(says(&core).await, (first, vec![]), "{what}: given back");
        }
    }
}

fn approved() -> Option<crate::approvals::ApprovalView> {
    manager().map(|mut a| {
        a.capability = crate::one_bill::SECOND_CAP.into();
        a
    })
}

/// Two tills, one bill: the second to arrive holds money without a sale.
#[tokio::test]
async fn a_bill_paid_on_two_tills_is_said_on_the_second() {
    for (a, b) in PAIRS {
        for in_drawer in [false, true] {
            let what = format!("{} there, {} here, kept {in_drawer}", name(a), name(b));
            let (world, stub, core, till, mine, theirs) = unanswered(1_000).await;
            let other = another(&stub).await;
            let till2 = other.open_till(0, None).await.unwrap().till.unwrap().id;
            read(&other).await;
            pay(&other, &theirs, &till2, a).await;
            flush(&other).await;
            core.charge_anyway(mine.clone()).unwrap();
            pay(&core, &mine, &till, b).await;
            world.lose.lock().unwrap().clear();
            flush(&core).await;
            read(&core).await;
            read(&other).await;
            assert_eq!(sales(&world).len(), 1, "{what}");
            assert_eq!(world.told.lock().unwrap().len(), 1, "{what}: the owner");
            let here = if b == CASH { 17_100 } else { 0 };
            assert_eq!(
                says(&core).await,
                (here, vec![(true, 17_100, here)]),
                "{what}"
            );
            let there = if a == CASH { 17_100 } else { 0 };
            assert_eq!(says(&other).await, (there, vec![]), "{what}");
            // "Retry all" beside it: the same answer, the same entry.
            core.retry_outbox().await.unwrap();
            flush(&core).await;
            read(&core).await;
            assert_eq!(
                says(&core).await,
                (here, vec![(true, 17_100, here)]),
                "{what}: retried"
            );
            let id = core.paid_twice().unwrap().remove(0).id;
            let done = core.close_second_payment(id, in_drawer, approved()).await;
            assert!(done.unwrap(), "{what}");
            let left = if in_drawer { here } else { 0 };
            assert_eq!(says(&core).await, (left, vec![]), "{what}");
        }
    }
}

/// This till paid a bill in cash that another one had paid in cash: the entry
/// is there, 17,100 more in the drawer than was sold here.
async fn paid_twice_here() -> (Arc<World>, Stub, Arc<MadarCore>, String, String) {
    let (world, stub, core, till, mine, theirs) = unanswered(1_000).await;
    let other = another(&stub).await;
    let till2 = other.open_till(0, None).await.unwrap().till.unwrap().id;
    read(&other).await;
    pay(&other, &theirs, &till2, CASH).await;
    flush(&other).await;
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    world.lose.lock().unwrap().clear();
    flush(&core).await;
    let id = core.paid_twice().unwrap().remove(0).id;
    (world, stub, core, till, id)
}

/// The entry goes and its money is written into the drawer together: stopped in
/// between, nothing has happened and it can be said again.
#[tokio::test]
async fn money_kept_in_the_drawer_is_one_write() {
    let (_world, _stub, core, _till, id) = paid_twice_here().await;
    let before = says(&core).await;
    let words = core.store.list_active().unwrap()[0].last_error.clone();
    let sql = |q: &'static str| {
        core.store.with_conn(|c| Ok(c.execute_batch(q)?)).unwrap();
    };
    sql("CREATE TRIGGER stop BEFORE INSERT ON outbox WHEN NEW.op_type='cash_movement'
         BEGIN SELECT RAISE(ABORT, 'stopped'); END");
    let r = core.close_second_payment(id.clone(), true, approved()).await;
    assert!(r.is_err(), "{r:?}");
    assert_eq!(says(&core).await, before);
    let left = core.store.list_active().unwrap();
    assert_eq!(left.len(), 1, "no record of what did not happen: {left:?}");
    assert_eq!(left[0].last_error, words);
    sql("DROP TRIGGER stop");
    let r = core.close_second_payment(id.clone(), true, approved()).await;
    assert!(r.unwrap());
    assert_eq!(says(&core).await, (17_100, vec![]));
    let r = core.close_second_payment(id, true, approved()).await;
    assert!(!r.unwrap(), "said once");
    assert_eq!(says(&core).await, (17_100, vec![]));
}

/// Said in the language of whoever reads it, not of whoever took the money.
#[tokio::test]
async fn it_is_said_in_the_language_of_now() {
    let (_world, _stub, core, _till, _) = paid_twice_here().await;
    let said = || core.paid_twice().unwrap().remove(0);
    let en = said();
    core.set_locale("ar".into());
    let ar = said();
    assert!(ar.words.contains("مدفوعة بالفعل"), "{}", ar.words);
    assert!(ar.short.contains("دُفعت مرتين"), "{}", ar.short);
    core.set_locale("en".into());
    assert_eq!((said().words, said().short), (en.words, en.short));
}

/// "Retry" with no server, all of it or this till's: the entry stays in sight
/// and can be cleared, and whatever else is stuck is sent again.
#[tokio::test]
async fn retry_leaves_the_entry_in_sight() {
    let (world, _stub, core, till, id) = paid_twice_here().await;
    offline(&world, &core);
    let other = core.record_cash_movement(500, "change".into(), Some("pay_in".into()), None);
    let other = other.await.unwrap().id;
    let row = || {
        let rows = core.store.list_active().unwrap();
        rows.into_iter().find(|r| r.id == other).unwrap()
    };
    let said = says(&core).await;
    for of_till in [false, true] {
        core.store.mark_dead(row().seq, "no").unwrap();
        if of_till {
            assert_eq!(core.retry_till_outbox(till.clone()).await.unwrap(), 1);
        } else {
            let _ = core.retry_outbox().await;
        }
        assert_eq!(says(&core).await, said, "of the till: {of_till}");
        assert_eq!(row().status, "pending", "the rest is sent again");
        assert_eq!(core.sync_status().dead_outbox, 1);
    }
    let r = core.close_second_payment(id, false, approved()).await;
    assert!(r.unwrap());
    assert_eq!(core.paid_twice().unwrap(), vec![]);
}

/// Without a manager the entry stays, the words are there, and the till goes on
/// selling and closes.
#[tokio::test]
async fn an_open_entry_blocks_nothing() {
    let (world, stub, core, till, mine, theirs) = unanswered(1_000).await;
    let other = another(&stub).await;
    let till2 = other.open_till(0, None).await.unwrap().till.unwrap().id;
    read(&other).await;
    pay(&other, &theirs, &till2, CASH).await;
    flush(&other).await;
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    world.lose.lock().unwrap().clear();
    flush(&core).await;
    let next = order(&core, None).await;
    pay(&core, &next, &till, CASH).await;
    flush(&core).await;
    assert_eq!(sales(&world).len(), 2, "selling goes on");
    let preview = core.close_till_preview().await.unwrap();
    assert_eq!(preview.expected_cash_minor, 34_200);
    assert_eq!(core.paid_twice().unwrap()[0].till_id, till);
}

/// The entry says whose PIN clears it: the owner's, unless a manager here has
/// been given the right.
#[tokio::test]
async fn the_entry_says_who_can_clear_it() {
    let (world, stub, core, till, mine, theirs) = unanswered(1_000).await;
    let other = another(&stub).await;
    let till2 = other.open_till(0, None).await.unwrap().till.unwrap().id;
    read(&other).await;
    pay(&other, &theirs, &till2, CASH).await;
    flush(&other).await;
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    world.lose.lock().unwrap().clear();
    flush(&core).await;
    let who = |core: &MadarCore| core.paid_twice().unwrap().remove(0).who;
    let says = |key: &str| crate::i18n::tr("en", key);
    assert_eq!(who(&core), says("bill.manager_clears"), "by default");
    let boss = |kind: &str, caps: Value| {
        let id = uid(kind);
        world.put(
            "teller",
            &id,
            json!({ "id": id, "name": kind, "role_kinds": [kind], "capabilities": caps }),
        );
    };
    boss("org_admin", json!([crate::one_bill::SECOND_CAP]));
    boss("branch_manager", json!(["orders.void"]));
    read(&core).await;
    assert_eq!(who(&core), says("bill.owner_clears"));
    boss(
        "branch_manager",
        json!(["orders.void", crate::one_bill::SECOND_CAP]),
    );
    read(&core).await;
    assert_eq!(who(&core), says("bill.manager_clears"));
}

// ── Never told to give back what was paid once ──────────────────────────────

/// Nothing is said, and nothing waits.
async fn quiet(core: &Arc<MadarCore>, what: &str) {
    assert_eq!(core.paid_twice().unwrap(), vec![], "{what}");
    let left = core.store.list_active().unwrap();
    assert!(left.is_empty(), "{what}: {left:?}");
}

async fn bill_at_the_server(core: &Arc<MadarCore>) -> String {
    let mine = order(core, None).await;
    flush(core).await;
    read(core).await;
    core.server_ticket_id(&mine)
}

/// One payment, its answer lost once, twice, and over a restart of the app.
#[tokio::test]
async fn a_payment_sent_again_is_no_second_one() {
    for method in [CASH, CARD] {
        for times in [1, 2, 3] {
            let (world, _stub, core, till) = shop().await;
            let bill = bill_at_the_server(&core).await;
            lose(&world, "settle_open_ticket", times);
            pay(&core, &bill, &till, method).await;
            // The app died between the send and the answer.
            core.store
                .with_conn(|c| {
                    Ok(c.execute(
                        "UPDATE outbox SET status='inflight' WHERE status='pending'",
                        [],
                    )?)
                })
                .unwrap();
            // The clock was put right in between: it goes out a little changed.
            core.clock_skew_secs.fetch_add(2, SeqCst);
            read(&core).await;
            flush(&core).await;
            read(&core).await;
            quiet(&core, &format!("{} lost {times}", name(method))).await;
            assert_eq!(sales(&world).len(), 1);
            assert_eq!(core.list_till_orders().await.unwrap().len(), 1);
        }
    }
}

/// What the server works out by itself is its business: another total, a round
/// added late, the payment's legs, a tip, a discount, points.
#[test]
fn a_sale_worked_out_differently_is_still_its_payment() {
    // As the till sends it, and as the server's database keeps it.
    let at = "2026-12-29T20:00:00.123456789Z";
    let back = "2026-12-29T20:00:00.123456Z";
    let sent = json!({ "till_id": "t1", "payment_method": "Cash", "total_amount": 17_100,
        "amount_tendered": 20_000, "tip_amount": 500, "settled_at": at });
    let sale = json!({ "id": "o1", "till_id": "T1", "payment_method": "Cash", "total_amount": 17_100,
        "amount_tendered": 20_000, "tip_amount": 500, "created_at": back });
    let with = |more: Value| {
        let mut v = sale.clone();
        for (k, x) in more.as_object().unwrap() {
            v[k] = x.clone();
        }
        v
    };
    let other_instant = json!("2026-12-29T20:00:02Z");
    let none = Known::default();
    for more in [
        json!({}),
        json!({ "total_amount": 17_101 }),
        json!({ "total_amount": 18_240, "price_flagged": true }),
        json!({ "discount_amount": 1_000, "total_amount": 16_100 }),
        json!({ "payment_method": "Points", "total_amount": 0 }),
        json!({ "payment_legs": [{ "method": "Cash", "amount": 1 }, { "method": "Card", "amount": 2 }] }),
        json!({ "created_at": null }),
        json!({ "created_at": "2026-12-29T20:03:00.123456Z" }),
    ] {
        assert_eq!(
            judge(&sent, &with(more.clone()), none.clone()),
            Answer::Its,
            "{more}"
        );
    }
    // Another moment: a question, unless the moment says nothing, a till whose
    // clock was minutes off or a payment an older version wrote.
    let no_moment = Known {
        no_moment: true,
        ..Known::default()
    };
    for more in [
        json!({ "created_at": other_instant }),
        json!({ "created_at": other_instant, "total_amount": 18_240 }),
        json!({ "created_at": other_instant, "tip_amount": 0 }),
        json!({ "created_at": other_instant, "amount_tendered": null }),
        json!({ "created_at": other_instant, "payment_method": "Mixed",
            "payment_legs": [{ "method": "Cash", "amount": 1 }, { "method": "Card", "amount": 2 }] }),
    ] {
        let sale = with(more.clone());
        assert_eq!(judge(&sent, &sale, none.clone()), Answer::Differs, "{more}");
        assert_eq!(judge(&sent, &sale, no_moment.clone()), Answer::Its, "{more}");
    }
    // Read differently, and nothing else is known: a question, no more.
    for more in [
        json!({ "payment_method": "Card" }),
        json!({ "amount_tendered": 17_100 }),
    ] {
        let mut v = with(more.clone());
        v["created_at"] = other_instant.clone();
        assert_eq!(judge(&sent, &v, none.clone()), Answer::Differs, "{more}");
    }
    // Only another payment here, or another till, is certain.
    assert_eq!(
        judge(&sent, &with(json!({ "till_id": "t2" })), none.clone()),
        Answer::Another
    );
    // Two payments here: the sale is the one's whose moment it carries, the
    // till's clock put right by seconds in between or not. Neither's: ask.
    let other = |at: &str| Known {
        beside: Some(json!(at)),
        ..Known::default()
    };
    let card = with(json!({ "payment_method": "Card" }));
    assert_eq!(
        judge(&sent, &card, other("2026-12-29T20:00:09.5Z")),
        Answer::Its
    );
    let theirs = with(json!({ "created_at": "2026-12-29T20:00:07.500000Z" }));
    assert_eq!(
        judge(&sent, &theirs, other("2026-12-29T20:00:09.5Z")),
        Answer::Another
    );
    assert_eq!(
        judge(&sent, &theirs, other("2026-12-29T20:00:09.6Z")),
        Answer::Differs
    );
    let known = Known {
        answered_another: true,
        ..none
    };
    assert_eq!(judge(&sent, &sale, known.clone()), Answer::Another);
    // One the server refused before may have been paid again instead.
    let known = Known {
        refused: true,
        ..known
    };
    assert_eq!(judge(&sent, &sale, known), Answer::Differs);
}

/// Refused, charged once more, and then the first one is retried: the guest may
/// have paid once. It is a question, and the drawer is not raised for it.
#[tokio::test]
async fn a_payment_refused_and_taken_again_is_a_question() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let mine = order(&core, None).await;
    pay(&core, &mine, &till, CASH).await;
    refuse(&world, "settle_open_ticket", 422);
    back_online(&world, &core);
    flush(&core).await;
    read(&core).await;
    accept(&world);
    let theirs = world.server_bill(&mine);
    // Under the other id, as from the server's card.
    let first = core.store.list_active().unwrap().remove(0);
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET id='kept:settle' WHERE id=?1",
                [&first.id],
            )?)
        })
        .unwrap();
    core.store
        .kv_put("payment_refused:kept:settle", "1")
        .unwrap();
    pay(&core, &theirs, &till, CASH).await;
    flush(&core).await;
    core.retry_outbox().await.unwrap();
    flush(&core).await;
    let open = core.paid_twice().unwrap();
    assert_eq!(open.len(), 1, "{open:?}");
    assert!(!open[0].certain, "{open:?}");
    assert_eq!(cash(&core).await, 17_100);
    for p in open {
        assert!(!p.words.contains("back"), "{}", p.words);
        core.close_second_payment(p.id, false, approved())
            .await
            .unwrap();
    }
    assert_eq!(cash(&core).await, 17_100);
}

/// The till was closed, and another opened, while the payment's answer was out.
#[tokio::test]
async fn a_payment_of_a_till_closed_since_is_its_own() {
    let (world, _stub, core, till) = shop().await;
    let bill = bill_at_the_server(&core).await;
    lose(&world, "settle_open_ticket", 1);
    pay(&core, &bill, &till, CASH).await;
    let mut row = world.get("till", &till).unwrap();
    row["status"] = json!("force_closed");
    row["closed_at"] = json!(now());
    world.put("till", &till, row);
    read(&core).await;
    let next = core.open_till(0, None).await.unwrap().till.unwrap().id;
    assert_ne!(next, till);
    flush(&core).await;
    read(&core).await;
    quiet(&core, "a new till").await;
    assert_eq!(sales(&world).len(), 1);
}

/// Payments already on the device when it updates carry nothing new: sent or
/// waiting, refused or never answered, they go as they always did.
#[tokio::test]
async fn payments_from_an_older_version_go_as_before() {
    let (world, _stub, core, till) = shop().await;
    let bill = bill_at_the_server(&core).await;
    pay(&core, &bill, &till, CASH).await;
    flush(&core).await;
    let two = bill_at_the_server(&core).await;
    lose(&world, "settle_open_ticket", 1);
    pay(&core, &two, &till, CARD).await;
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM kv WHERE k LIKE 'bill_%' OR k LIKE 'pa%:%'", [])?))
        .unwrap();
    flush(&core).await;
    read(&core).await;
    quiet(&core, "after the update").await;
    assert_eq!(sales(&world).len(), 2);
    assert_eq!(cash(&core).await, 17_100);
}

/// The silent case: the same till and equal cash, and this device knows of no
/// other payment (its row is long gone, or another device took it on this
/// till). The sale is of another moment, so somebody is asked.
#[tokio::test]
async fn equal_cash_on_the_same_till_is_a_question() {
    let (world, stub, core, till) = shop().await;
    let bill = bill_at_the_server(&core).await;
    let other = another(&stub).await;
    read(&other).await;
    pay(&core, &bill, &till, CASH).await;
    flush(&core).await;
    // The other device has not read the payment.
    pay(&other, &bill, &till, CASH).await;
    flush(&other).await;
    assert_eq!(sales(&world).len(), 1);
    let open = other.paid_twice().unwrap();
    assert_eq!(open.len(), 1, "taken twice in silence");
    assert!(!open[0].certain);
    assert_eq!(core.paid_twice().unwrap(), vec![]);
}

/// No false alarm: a till minutes ahead whose first answer was lost. The server
/// put its own time on the sale; the till's clock is put right by then.
#[tokio::test]
async fn a_clock_minutes_off_is_no_second_payment() {
    let (world, _stub, core, till) = shop().await;
    let bill = bill_at_the_server(&core).await;
    lose(&world, "settle_open_ticket", 1);
    pay(&core, &bill, &till, CASH).await;
    let order = uid(&format!("order-of-{}", world.server_bill(&bill)));
    let mut sale = world.get("order", &order).unwrap();
    sale["created_at"] = json!(now());
    world.put("order", &order, sale);
    core.clock_skew_secs.fetch_add(-600, SeqCst);
    flush(&core).await;
    read(&core).await;
    quiet(&core, "a clock put right").await;
}

/// The till's own card and the server's are one bill the moment the answer is
/// written, whenever the floor is read.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_never_blinks_off_the_floor() {
    let (_world, _stub, core, _till) = shop().await;
    for n in 0..12 {
        order(&core, None).await;
        round(&core, &board(&core).await[0].id).await;
        let reader = core.clone();
        let done = Arc::new(AtomicBool::new(false));
        let stop = done.clone();
        let read = Arc::new(AtomicBool::new(false));
        let began = read.clone();
        let reads = tokio::spawn(async move {
            let mut seen = std::collections::BTreeSet::new();
            while !stop.load(SeqCst) {
                seen.insert(reader.list_open_tickets().await.unwrap().len());
                began.store(true, SeqCst);
                tokio::task::yield_now().await;
            }
            seen
        });
        // On a busy machine it may get its first turn only after the bill landed.
        while !read.load(SeqCst) {
            tokio::time::sleep(std::time::Duration::from_millis(1)).await;
        }
        flush(&core).await;
        done.store(true, SeqCst);
        let seen: Vec<_> = reads.await.unwrap().into_iter().collect();
        assert_eq!(seen, [n + 1], "bills on the floor while one lands");
    }
}

/// "Charge anyway" on this till's own card: the server's copy of the bill, which
/// nobody can tie to it yet, asks as well, and a word is given for each.
#[tokio::test]
async fn after_charge_anyway_the_other_card_asks_too() {
    let (world, _stub, core, till, mine, theirs) = unanswered(1_000).await;
    // Another party's bill at another table is not in doubt.
    read(&core).await;
    core.charge_anyway(mine.clone()).unwrap();
    pay(&core, &mine, &till, CASH).await;
    core.charge_over(mine);
    let bills = board(&core).await;
    assert_eq!(bills.len(), 1);
    assert!(bills[0].maybe_there, "marked on the floor");
    let key = core.before_charge_key(theirs.clone()).await.unwrap();
    assert_eq!(key, "bill.unsure_paid");
    let r = charge(&core, &theirs, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_unsure_paid");
    assert_eq!(cash(&core).await, 17_100, "no second payment in silence");
    // No dead end: the word lets it through, and the answer tells them apart.
    core.charge_anyway(theirs.clone()).unwrap();
    pay(&core, &theirs, &till, CASH).await;
    world.lose.lock().unwrap().clear();
    flush(&core).await;
    read(&core).await;
    assert_eq!(core.paid_twice().unwrap().len(), 1);
}

/// Refused here, and another till's copy got in: the two are one card after the
/// next read, with nobody pressing anything; by the bill's own key where the
/// server says it, and by asking it once where it does not.
#[tokio::test]
async fn a_refused_bill_that_got_in_elsewhere_is_one_card() {
    for keyed in [true, false] {
        let (world, stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        let mine = order(&core, None).await;
        let (other, _ear) = beside(&stub, &core).await;
        accept(&world);
        flush(&other).await;
        let theirs = world.server_bill(&mine);
        if keyed {
            let mut bill = world.get("open_ticket", &theirs).unwrap();
            bill["client_key"] = json!(mine);
            world.put("open_ticket", &theirs, bill);
        }
        read(&core).await;
        for _ in 0..40 {
            if core.store.list_active().unwrap().is_empty() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        let bills = board(&core).await;
        assert_eq!(bills.len(), 1, "keyed {keyed}: {bills:?}");
        assert_eq!(bills[0].id, theirs);
        assert!(bills[0].refused.is_none());
        pay(&core, &theirs, &till, CASH).await;
        paid_once(&world, &core, 17_100).await;
    }
}

/// Only a new bill that could be it has it sent again, and each only once.
#[tokio::test]
async fn a_refused_bill_is_not_sent_at_every_read() {
    let (world, _stub, core, _till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    order(&core, None).await;
    let sent = || core.sends_attempted.load(SeqCst);
    let before = sent();
    for _ in 0..3 {
        read(&core).await;
    }
    assert_eq!(sent(), before, "nothing new to ask about");
    let id = uid("somebody's");
    world.put(
        "open_ticket",
        &id,
        json!({ "id": id, "branch_id": testkit::BRANCH, "status": "open", "ready": false, "ticket_ref": "T-9",
            "opened_by": testkit::TELLER, "opened_at": now(), "items": [{ "id": uid("l"), "line": { "name": "Item", "qty": 1 },
            "line_total": 1_000, "round_number": 1, "round_fired_at": now(), "voided": false }], "subtotal": 1_000 }),
    );
    for _ in 0..4 {
        read(&core).await;
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
    }
    assert_eq!(sent(), before + 1, "asked once");
    assert_eq!(board(&core).await.len(), 2, "two bills, by their keys");
}
