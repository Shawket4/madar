//! A bill the server refused, or a round of one: it stays on the floor with
//! the reason, is sent again under the same keys, and is paid for once.

use super::*;
use crate::store::OutboxItem;
use crate::tickets::TicketView;

const NO: &str = "Unknown item on this bill";

pub(super) fn refuse(world: &World, op: &str, status: u16) {
    world
        .refuse
        .lock()
        .unwrap()
        .insert(op.into(), (status, json!({ "error": NO })));
}

pub(super) fn accept(world: &World) {
    world.refuse.lock().unwrap().clear();
}

pub(super) async fn order(core: &Arc<MadarCore>, table: Option<&str>) -> String {
    core.cart_add(table.map(uid), uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(table.map(uid), None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

pub(super) async fn round(core: &Arc<MadarCore>, bill: &str) -> String {
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    core.add_ticket_round(None, bill.into())
        .await
        .unwrap()
        .ticket_id
}

/// A read of all the server has. The first may join one that began earlier.
pub(super) async fn read(core: &MadarCore) {
    core.pull(false).await.unwrap();
    core.pull(false).await.unwrap();
}

pub(super) async fn board(core: &MadarCore) -> Vec<TicketView> {
    core.list_open_tickets().await.unwrap()
}

/// The one bill on the board, refused.
async fn the_refused(core: &MadarCore) -> (TicketView, crate::refused_bill::RefusedBillView) {
    let mut bills = board(core).await;
    assert_eq!(bills.len(), 1, "{bills:?}");
    let bill = bills.remove(0);
    let said = bill.refused.clone().expect("marked as refused");
    (bill, said)
}

pub(super) fn field(r: Result<Option<String>, crate::CoreError>) -> String {
    match r {
        Ok(_) => "charged".into(),
        Err(crate::CoreError::Validation { field, detail }) => {
            assert!(field != "bill_refused" || !detail.is_empty());
            field
        }
        Err(e) => format!("{e:?}"),
    }
}

pub(super) fn row(core: &MadarCore, id: &str) -> Option<OutboxItem> {
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.id == id)
}

/// The sales the server has.
pub(super) fn sales(world: &World) -> Vec<Value> {
    let feed = world.feed.lock().unwrap();
    feed.iter()
        .filter(|((ty, _), _)| ty == "order")
        .filter_map(|(_, (_, v))| v.clone())
        .collect()
}

pub(super) fn open_at_the_server(world: &World) -> usize {
    let feed = world.feed.lock().unwrap();
    feed.iter()
        .filter(|((ty, _), (_, v))| {
            ty == "open_ticket" && v.as_ref().is_some_and(|v| v["status"] == "open")
        })
        .count()
}

/// The times the server opened something for the kitchen: a send it has already
/// taken, by its key, opens nothing.
pub(super) fn kitchen(world: &World) -> usize {
    let applied = world.applied.lock().unwrap();
    let keys = applied.iter().filter_map(|env| match env["op"].as_str()? {
        "fire_open_ticket" => env["request"]["round_idempotency_key"].as_str(),
        "add_ticket_round" => env["request"]["idempotency_key"].as_str(),
        _ => None,
    });
    keys.collect::<std::collections::HashSet<_>>().len()
}

pub(super) async fn cash(core: &MadarCore) -> i64 {
    core.till_report().await.unwrap().expected_cash_minor
}

/// Paid once, wherever one looks.
pub(super) async fn paid_once(world: &World, core: &Arc<MadarCore>, total: i64) {
    flush(core).await;
    read(core).await;
    let at_server = sales(world);
    assert_eq!(at_server.len(), 1, "{at_server:?}");
    assert_eq!(at_server[0]["total_amount"], total);
    assert_eq!(cash(core).await, total);
    assert_eq!(core.list_till_orders().await.unwrap().len(), 1);
    assert!(board(core).await.is_empty(), "nothing left to charge");
    let left: Vec<_> = core.store.list_active().unwrap();
    assert!(left.is_empty(), "{left:?}");
}

// ── On the floor ────────────────────────────────────────────────────────────

/// Whatever the server refused it for: the bill is where it was, with the
/// reason, and charging it takes no money before the cashier has read it.
#[tokio::test]
async fn a_refused_bill_stays_on_the_floor_and_is_not_charged_blind() {
    for status in [400u16, 403, 404, 409, 422] {
        let (world, _stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", status);
        let bill = order(&core, Some("5")).await;
        let (view, said) = the_refused(&core).await;
        assert_eq!((view.id.as_str(), view.lines.len()), (bill.as_str(), 1));
        assert_eq!(view.table_id, Some(uid("5")));
        assert_eq!(view.bill.unwrap().total_minor, 17_100);
        assert!(!said.reason.is_empty() && said.whole && !said.paid);
        let r = charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100)).await;
        assert_eq!(field(r), "bill_refused", "{status}");
        assert_eq!(cash(&core).await, 0);
        assert!(row(&core, &format!("{bill}:settle")).is_none());

        // The reason is gone: charging sends it first, under its own keys.
        accept(&world);
        charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
            .await
            .unwrap();
        paid_once(&world, &core, 17_100).await;
        assert_eq!(kitchen(&world), 1);
        let applied = world.applied.lock().unwrap();
        let fires = applied.iter().filter(|e| e["op"] == "fire_open_ticket");
        assert_eq!(fires.count(), 1);
    }
}

/// A row stuck since before the till kept what the server said: nobody knows
/// what became of it, so it is where it was. Sent again and refused, it shows.
#[tokio::test]
async fn an_old_stuck_bill_shows_once_the_server_has_answered_it() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let known = |sql: &str| core.store.with_conn(|c| Ok(c.execute(sql, [])?)).unwrap();
    assert_eq!(known("DELETE FROM kv WHERE k LIKE 'bill_not_there:%'"), 1);
    assert!(board(&core).await.is_empty());
    assert_eq!(row(&core, &bill).unwrap().status, "dead");
    core.retry_outbox().await.unwrap();
    assert!(the_refused(&core).await.1.whole);
    accept(&world);
    assert!(!core.send_bill_again(bill.clone()).await.unwrap().refused);
    read(&core).await;
    let bills = board(&core).await;
    assert_eq!(bills.len(), 1);
    assert!(bills[0].refused.is_none() && !bills[0].queued_offline);
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    paid_once(&world, &core, 17_100).await;
}

/// The app is closed and opened again, with the server away meanwhile.
#[tokio::test]
async fn a_refused_bill_survives_a_restart() {
    let db = std::env::temp_dir().join(format!("refused-{}.db", uuid::Uuid::new_v4()));
    let db = db.to_string_lossy().into_owned();
    let world = Arc::new(World::there());
    let w = world.clone();
    let stub = Stub::start(move |r| w.handle(r)).await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = {
        let core = testkit::online_core(&stub.base, &db).await;
        core.set_online(true);
        crate::offline_b_tests::seed_methods(&core);
        core.open_till(0, None).await.unwrap();
        order(&core, None).await
    };
    world.up.store(false, SeqCst);
    let core = testkit::online_core(&stub.base, &db).await;
    let (view, said) = the_refused(&core).await;
    assert_eq!(view.id, bill);
    assert!(said.whole && !said.reason.is_empty());
    drop(core);
    let _ = std::fs::remove_file(&db);
}

/// With no internet it is a bill that waits, as any other made offline.
#[tokio::test]
async fn sent_again_offline_it_waits_like_any_bill() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    offline(&world, &core);
    let again = core.send_bill_again(bill.clone()).await.unwrap();
    assert!(again.queued_offline && !again.refused);
    assert!(board(&core).await[0].refused.is_none());
    charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap();
    assert_eq!(cash(&core).await, 17_100);
    accept(&world);
    back_online(&world, &core);
    paid_once(&world, &core, 17_100).await;
}

#[tokio::test]
async fn a_refused_bill_takes_another_table_or_none() {
    for to in [Some(uid("6")), None] {
        let (world, _stub, core, _till) = shop().await;
        refuse(&world, "fire_open_ticket", 409);
        let bill = order(&core, Some("5")).await;
        accept(&world);
        let sent = core
            .refused_bill_table(bill.clone(), to.clone())
            .await
            .unwrap();
        assert!(!sent.refused && !sent.queued_offline);
        read(&core).await;
        assert_eq!(board(&core).await[0].table_id, to);
        let applied = world.applied.lock().unwrap();
        let fire = applied.iter().find(|e| e["op"] == "fire_open_ticket");
        assert_eq!(fire.unwrap()["request"]["idempotency_key"], json!(bill));
    }
}

/// Thrown away: the bill, its round and its marks, and none of it comes back.
#[tokio::test]
async fn a_refused_bill_thrown_away_is_gone() {
    let (world, _stub, core, _till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    round(&core, &bill).await;
    assert_eq!(the_refused(&core).await.0.lines.len(), 2);
    assert!(core.discard_outbox_item(bill, None).unwrap());
    assert!(board(&core).await.is_empty());
    assert!(core.store.list_active().unwrap().is_empty());
    accept(&world);
    core.retry_outbox().await.unwrap();
    assert_eq!(open_at_the_server(&world), 0);
}

// ── The server may have it ─────────────────────────────────────────────────

/// The server took the bill and its answer was lost. Given up on, or answered
/// with a no that says nothing of the bill, it is not shown as refused: the
/// server's own copy is the bill, whatever the clock says by then. Paid once.
#[tokio::test]
async fn a_bill_whose_answer_was_lost_is_one_bill() {
    for skew in [0, 1, 300] {
        for then in [503, 403, 422] {
            let (world, _stub, core, till) = shop().await;
            world.lose.lock().unwrap().push("fire_open_ticket".into());
            let mine = order(&core, None).await;
            assert_eq!(open_at_the_server(&world), 1);
            core.clock_skew_secs.fetch_add(skew, SeqCst);
            refuse(&world, "fire_open_ticket", then);
            if then == 422 {
                // Looked for by its key, and there.
                flush(&core).await;
            } else {
                gives_up(&core, &mine).await;
                assert!(board(&core).await.iter().all(|b| b.refused.is_none()));
            }
            read(&core).await;
            let bills = board(&core).await;
            assert_eq!(bills.len(), 1, "{skew} {then}: {bills:?}");
            assert!(bills[0].refused.is_none(), "it is the server's");
            charge(&core, &bills[0].id, &till, CASH, None, Some(17_100))
                .await
                .unwrap();
            accept(&world);
            core.retry_outbox().await.unwrap();
            paid_once(&world, &core, 17_100).await;
            assert_eq!(open_at_the_server(&world), 0);
            assert_eq!(kitchen(&world), 1);
        }
    }
}

/// Its answer lost before it got there, then refused by a server that looked
/// for it: it is not there, and it shows.
#[tokio::test]
async fn a_bill_that_never_got_there_shows_when_it_is_refused() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = order(&core, None).await;
    let _ = core.drain_outbox().await;
    refuse(&world, "fire_open_ticket", 422);
    back_online(&world, &core);
    flush(&core).await;
    assert!(the_refused(&core).await.1.whole);
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
}

/// Two equal bills by one person in one second, one of them refused.
#[tokio::test]
async fn two_equal_bills_and_one_refused() {
    let (world, _stub, core, till) = shop().await;
    order(&core, None).await;
    refuse(&world, "fire_open_ticket", 422);
    let no = order(&core, None).await;
    read(&core).await;
    let bills = board(&core).await;
    assert_eq!(bills.len(), 2);
    let is_no = |b: &&TicketView| b.id == no;
    assert!(bills.iter().find(is_no).unwrap().refused.is_some());
    let yes = bills.iter().find(|b| b.id != no).unwrap();
    assert!(yes.refused.is_none());
    charge(&core, &yes.id, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    let r = charge(&core, &no, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
    assert_eq!(the_refused(&core).await.0.id, no);
    assert_eq!(cash(&core).await, 17_100);
    accept(&world);
    charge(&core, &no, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    flush(&core).await;
    assert_eq!(sales(&world).len(), 2);
    assert_eq!(cash(&core).await, 34_200);
}

/// Refused for certain; the send that Charge makes first lands and its answer is
/// lost: the payment waits behind the bill, and there is one of each.
#[tokio::test]
async fn charging_while_the_answer_is_lost_pays_the_bill_once() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    accept(&world);
    world.lose.lock().unwrap().push("fire_open_ticket".into());
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    assert_eq!(cash(&core).await, 17_100);
    paid_once(&world, &core, 17_100).await;
    assert_eq!(open_at_the_server(&world), 0);
    assert_eq!(kitchen(&world), 1);
}

/// Paid offline and refused afterwards: the bill says so, its payment is not
/// taken twice nor thrown away without a manager, and follows once it is taken.
#[tokio::test]
async fn a_payment_waits_for_a_refused_bill() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = order(&core, None).await;
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    assert!(board(&core).await.is_empty());
    refuse(&world, "fire_open_ticket", 422);
    back_online(&world, &core);
    flush(&core).await;
    assert!(the_refused(&core).await.1.paid);
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
    assert_eq!(cash(&core).await, 17_100, "not taken twice");
    assert!(core.discard_outbox_item(bill.clone(), None).is_err());
    assert!(sales(&world).is_empty());
    accept(&world);
    core.send_bill_again(bill).await.unwrap();
    paid_once(&world, &core, 17_100).await;
}

/// A bill paid here is not paid a second time, refused or not, while the
/// payment waits and once it is sent; the same press again changes nothing.
#[tokio::test]
async fn a_paid_bill_is_not_charged_a_second_time() {
    for refused in [true, false] {
        let (world, _stub, core, till) = shop().await;
        offline(&world, &core);
        let bill = order(&core, None).await;
        assert_eq!(core.bill_paid_key(bill.clone()), "");
        let pay = |method, given| charge(&core, &bill, &till, method, given, Some(17_100));
        pay(CASH, Some(20_000)).await.unwrap();
        assert_eq!(core.bill_paid_key(bill.clone()), "bill.already_paid_waits");
        if refused {
            refuse(&world, "fire_open_ticket", 422);
            back_online(&world, &core);
            flush(&core).await;
            assert!(the_refused(&core).await.1.paid);
            offline(&world, &core);
            assert!(
                core.send_bill_again(bill.clone())
                    .await
                    .unwrap()
                    .queued_offline
            );
            assert_eq!(core.bill_paid_key(bill.clone()), "bill.already_paid_waits");
        }
        let first = row(&core, &format!("{bill}:settle")).unwrap().payload;
        assert_eq!(field(pay(CARD, None).await), "bill_paid");
        assert_eq!(field(pay(CASH, Some(17_100)).await), "bill_paid");
        // The same press.
        pay(CASH, Some(20_000)).await.unwrap();
        assert_eq!(
            row(&core, &format!("{bill}:settle")).unwrap().payload,
            first
        );
        accept(&world);
        back_online(&world, &core);
        paid_once(&world, &core, 17_100).await;
        assert_eq!(core.bill_paid_key(bill.clone()), "bill.already_paid");
        assert_eq!(field(pay(CARD, None).await), "bill_paid");
        paid_once(&world, &core, 17_100).await;
    }
}

/// A payment the server refused is no payment: the bill is charged again, with
/// anything. One it never answered was taken.
#[tokio::test]
async fn a_refused_payment_is_taken_again() {
    let (world, _stub, core, till) = shop().await;
    let bill = order(&core, None).await;
    flush(&core).await;
    refuse(&world, "settle_open_ticket", 422);
    let _ = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(
        row(&core, &format!("{bill}:settle")).unwrap().status,
        "dead"
    );
    assert_eq!(core.bill_paid_key(bill.clone()), "");
    accept(&world);
    charge(&core, &bill, &till, CARD, None, Some(17_100))
        .await
        .unwrap();
    flush(&core).await;
    assert_eq!(sales(&world).len(), 1);
}

/// Part in cash, part by card: one payment with two legs, taken whole, for a
/// refused bill too.
#[tokio::test]
async fn a_bill_paid_in_parts_is_taken() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    flush(&core).await;
    accept(&world);
    let part = |method: &str, amount_minor| crate::checkout::CheckoutSplit {
        payment_method_id: method.into(),
        amount_minor,
    };
    let parts = |a, b| {
        core.settle_ticket_split(
            bill.clone(),
            till.clone(),
            CASH.into(),
            None,
            None,
            None,
            None,
            None,
            None,
            None,
            vec![],
            vec![part(CASH, a), part(CARD, b)],
            false,
            None,
            None,
            None,
            None,
            Some(17_100),
        )
    };
    offline(&world, &core);
    assert_eq!(core.bill_paid_key(bill.clone()), "");
    parts(10_000, 7_100).await.unwrap();
    parts(10_000, 7_100).await.unwrap();
    assert_eq!(field(parts(7_100, 10_000).await), "bill_paid");
    back_online(&world, &core);
    flush(&core).await;
    assert_eq!(sales(&world).len(), 1);
    let applied = world.applied.lock().unwrap();
    let paid = applied.iter().find(|e| e["op"] == "settle_open_ticket");
    let legs = paid.unwrap()["request"]["payment_splits"].as_array();
    assert_eq!(legs.unwrap().len(), 2);
}

/// Eight tries and a quarter of an hour of a server that fails.
pub(super) async fn gives_up(core: &Arc<MadarCore>, bill: &str) {
    let ago = madar_time::OffsetDateTime::now_utc().unix_millis() - 3_600_000;
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET attempts=8, failing_since=?1, next_attempt_at=0 WHERE id=?2",
                rusqlite::params![ago, bill],
            )?)
        })
        .unwrap();
    let _ = core.drain_outbox().await;
    assert_eq!(row(core, bill).unwrap().status, "dead");
}

/// A refused round of a bill the server has: on the bill, marked, in its total;
/// thrown away, the rest is charged.
#[tokio::test]
async fn a_refused_round_is_on_its_bill() {
    for thrown in [false, true] {
        let (world, _stub, core, till) = shop().await;
        order(&core, None).await;
        read(&core).await;
        let bill = board(&core).await[0].id.clone();
        refuse(&world, "add_ticket_round", 422);
        round(&core, &bill).await;
        let (view, said) = the_refused(&core).await;
        assert!(!said.whole && !said.paid);
        assert_eq!(view.bill.unwrap().total_minor, 18_240);
        let r = charge(&core, &bill, &till, CASH, None, Some(18_240)).await;
        assert_eq!(field(r), "bill_refused");
        assert_eq!(cash(&core).await, 0);
        let mut total = 18_240;
        if thrown {
            let rows = core.store.list_active().unwrap();
            assert!(core.discard_outbox_item(rows[0].id.clone(), None).unwrap());
            total = 17_100;
        } else {
            accept(&world);
        }
        charge(&core, &bill, &till, CASH, None, Some(total))
            .await
            .unwrap();
        accept(&world);
        paid_once(&world, &core, total).await;
        assert_eq!(kitchen(&world), if thrown { 1 } else { 2 });
    }
}

// ── A second device ─────────────────────────────────────────────────────────

/// Another till of the shop that heard all `core` said on the shop's network.
pub(super) async fn beside(
    stub: &Stub,
    core: &Arc<MadarCore>,
) -> (Arc<MadarCore>, crate::LanBridge) {
    let other = testkit::online_core(&stub.base, "").await;
    crate::offline_b_tests::seed_methods(&other);
    let ear = crate::LanBridge {
        listener: Arc::new(Mutex::new(None)),
        store: other.store.clone(),
        branch_id: testkit::BRANCH.into(),
        core: Arc::downgrade(&other),
    };
    other
        .store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "1",
        )
        .unwrap();
    // It reads the server when the test says so: a send that was answered starts
    // a read of its own a moment later, and a slow machine puts that anywhere.
    other.set_manual_scheduling(true);
    other.set_online(true);
    hear(&ear, said_on_the_lan(core));
    (other, ear)
}

/// Another till got the bill accepted: charged here, by either of the two cards,
/// it is paid once.
#[tokio::test]
async fn a_bill_another_till_got_accepted_is_paid_once() {
    for read_first in [false, true] {
        let (world, stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        let bill = order(&core, None).await;
        let (other, _ear) = beside(&stub, &core).await;
        accept(&world);
        flush(&other).await;
        assert_eq!(open_at_the_server(&world), 1);
        if read_first {
            read(&core).await;
            let bills = board(&core).await;
            let theirs = bills.iter().find(|b| b.id != bill).unwrap();
            charge(&core, &theirs.id, &till, CASH, None, Some(17_100))
                .await
                .unwrap();
            let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
            assert_ne!(field(r), "charged", "a second payment");
        } else {
            charge(&core, &bill, &till, CASH, None, Some(17_100))
                .await
                .unwrap();
        }
        paid_once(&world, &core, 17_100).await;
        assert_eq!(open_at_the_server(&world), 0);
        assert_eq!(kitchen(&world), 1);
    }
}

/// The server took the round and its answer was lost: given up on, it is not
/// shown as refused, and the bill is charged for it once.
#[tokio::test]
async fn a_round_whose_answer_was_lost_is_charged_once() {
    let (world, _stub, core, till) = shop().await;
    order(&core, None).await;
    read(&core).await;
    let bill = board(&core).await[0].id.clone();
    world.lose.lock().unwrap().push("add_ticket_round".into());
    round(&core, &bill).await;
    refuse(&world, "add_ticket_round", 503);
    let rows = core.store.list_active().unwrap();
    gives_up(&core, &rows[0].id).await;
    read(&core).await;
    let bills = board(&core).await;
    assert!(bills[0].refused.is_none());
    assert_eq!(bills[0].bill.clone().unwrap().total_minor, 18_240);
    charge(&core, &bill, &till, CASH, None, Some(18_240))
        .await
        .unwrap();
    assert_eq!(cash(&core).await, 18_240);
    assert_eq!(sales(&world).len(), 1);
}
