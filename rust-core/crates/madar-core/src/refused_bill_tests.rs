//! A bill the server refused, or a round of one: it stays on the floor with
//! the reason, is sent again under the same keys, and is paid for once.

use super::*;
use crate::store::OutboxItem;
use crate::tickets::TicketView;

const NO: &str = "Unknown item on this bill";

fn refuse(world: &World, op: &str, status: u16) {
    world
        .refuse
        .lock()
        .unwrap()
        .insert(op.into(), (status, json!({ "error": NO })));
}

fn accept(world: &World) {
    world.refuse.lock().unwrap().clear();
}

async fn order(core: &Arc<MadarCore>, table: Option<&str>) -> String {
    core.cart_add(table.map(uid), uid("steak"), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(table.map(uid), None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

async fn round(core: &Arc<MadarCore>, bill: &str) -> String {
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    core.add_ticket_round(None, bill.into())
        .await
        .unwrap()
        .ticket_id
}

async fn board(core: &MadarCore) -> Vec<TicketView> {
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

fn field(r: Result<Option<String>, crate::CoreError>) -> String {
    match r {
        Ok(_) => "charged".into(),
        Err(crate::CoreError::Validation { field, detail }) => {
            assert!(field != "bill_refused" || !detail.is_empty());
            field
        }
        Err(e) => format!("{e:?}"),
    }
}

fn row(core: &MadarCore, id: &str) -> Option<OutboxItem> {
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.id == id)
}

/// The sales the server has.
fn sales(world: &World) -> Vec<Value> {
    let feed = world.feed.lock().unwrap();
    feed.iter()
        .filter(|((ty, _), _)| ty == "order")
        .filter_map(|(_, (_, v))| v.clone())
        .collect()
}

fn open_at_the_server(world: &World) -> usize {
    let feed = world.feed.lock().unwrap();
    feed.iter()
        .filter(|((ty, _), (_, v))| {
            ty == "open_ticket" && v.as_ref().is_some_and(|v| v["status"] == "open")
        })
        .count()
}

/// The kitchen tickets the server makes of what it took, by MadarRust's rule: a
/// sale's is `derive_kitchen_ticket_id(idempotency_key)`, inserted `ON CONFLICT
/// (id) DO NOTHING` (`orders/handlers.rs`, `emit_kitchen_ticket`); a round's is
/// the same function of the round's key, unless that id is taken, then a new one
/// (`tickets/mod.rs`, `fire_round`).
fn kitchen(world: &World) -> Vec<String> {
    let mut made: Vec<String> = Vec::new();
    let id = |k: &Value| crate::kds::derive_kitchen_ticket_id(k.as_str().unwrap()).unwrap();
    for env in world.applied.lock().unwrap().iter() {
        let req = &env["request"];
        let kt = match env["op"].as_str().unwrap() {
            "fire_open_ticket" => id(&req["round_idempotency_key"]),
            "add_ticket_round" => id(&req["idempotency_key"]),
            "create_order" => {
                let kt = id(&req["idempotency_key"]);
                if made.contains(&kt) {
                    continue;
                }
                kt
            }
            _ => continue,
        };
        let taken = made.contains(&kt);
        made.push(if taken {
            format!("another of {kt}")
        } else {
            kt
        });
    }
    made
}

fn told(world: &World) -> Vec<Value> {
    let applied = world.applied.lock().unwrap();
    applied
        .iter()
        .filter(|e| e["op"] == "record_discard")
        .cloned()
        .collect()
}

async fn cash(core: &MadarCore) -> i64 {
    core.till_report().await.unwrap().expected_cash_minor
}

/// Paid once, wherever one looks.
async fn paid_once(world: &World, core: &Arc<MadarCore>, total: i64) {
    flush(core).await;
    core.pull(false).await.unwrap();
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
        assert!(said.sure, "{status}: it was asked once and said no");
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
        assert_eq!(kitchen(&world).len(), 1);
        let applied = world.applied.lock().unwrap();
        let fires = applied.iter().filter(|e| e["op"] == "fire_open_ticket");
        assert_eq!(fires.count(), 1);
        assert!(told(&world).is_empty() || applied.is_empty());
    }
}

/// A row that was stuck before this till knew what to do with one: nothing is
/// known of what the server said to it.
#[tokio::test]
async fn an_old_stuck_bill_comes_back_and_survives_a_restart() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM kv WHERE k LIKE 'refused_bill:%'", [])?))
        .unwrap();
    core.store.recover_inflight().unwrap();
    let (_, said) = the_refused(&core).await;
    assert!(!said.sure, "nobody can say yet");
    let r = core.take_refused_bill_anyway(bill.clone());
    assert_eq!(field(r.map(|()| None)), "bill_refused");
    // Sent again, the server looks for it by its key and says no: now it is sure.
    let again = core.send_bill_again(bill.clone()).await.unwrap();
    assert!(again.refused);
    assert!(the_refused(&core).await.1.sure);
    accept(&world);
    assert!(!core.send_bill_again(bill.clone()).await.unwrap().refused);
    core.pull(false).await.unwrap();
    let bills = board(&core).await;
    assert_eq!(bills.len(), 1);
    assert!(bills[0].refused.is_none() && !bills[0].queued_offline);
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    paid_once(&world, &core, 17_100).await;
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
        core.pull(false).await.unwrap();
        assert_eq!(board(&core).await[0].table_id, to);
        let applied = world.applied.lock().unwrap();
        let fire = applied.iter().find(|e| e["op"] == "fire_open_ticket");
        assert_eq!(fire.unwrap()["request"]["idempotency_key"], json!(bill));
    }
}

/// Thrown away: off this till, and off a device that backs it up.
#[tokio::test]
async fn a_refused_bill_thrown_away_is_gone_everywhere() {
    let (world, stub, core, _till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    round(&core, &bill).await;
    let other = beside(&stub, &core).await;
    let _ = other.0.drain_outbox().await;
    assert!(the_refused(&other.0).await.1.whole);

    assert!(core.discard_outbox_item(bill.clone(), None).unwrap());
    assert!(board(&core).await.is_empty());
    assert!(core.store.list_active().unwrap().is_empty());
    hear(&other.1, said_on_the_lan(&core));
    assert!(board(&other.0).await.is_empty());
    accept(&world);
    core.retry_outbox().await.unwrap();
    other.0.retry_outbox().await.unwrap();
    assert_eq!(open_at_the_server(&world), 0);
}

// ── Paid for though the server will not have it ─────────────────────────────

async fn anyway(core: &Arc<MadarCore>, bill: &str, till: &str, total: i64) {
    core.take_refused_bill_anyway(bill.into()).unwrap();
    charge(core, bill, till, CASH, Some(20_000), Some(total))
        .await
        .unwrap();
}

/// One sale with the bill's and its round's items, one kitchen ticket, and the
/// owner is told who did it and why.
#[tokio::test]
async fn a_refused_bill_is_paid_for_as_a_sale_of_its_own() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, Some("5")).await;
    round(&core, &bill).await;
    let (view, _) = the_refused(&core).await;
    let total = view.bill.unwrap().total_minor;
    assert_eq!((view.lines.len(), total), (2, 18_240));
    anyway(&core, &bill, &till, total).await;
    paid_once(&world, &core, total).await;
    let sale = {
        let applied = world.applied.lock().unwrap();
        let sale = applied.iter().find(|e| e["op"] == "create_order");
        sale.unwrap()["request"].clone()
    };
    assert_eq!(sale["items"].as_array().unwrap().len(), 2);
    assert_eq!(sale["service_mode"], "dine_in");
    assert_eq!(sale["change_given"], 20_000 - total);
    assert!(sale.get("tax_amount").is_none_or(Value::is_null));
    assert_eq!(kitchen(&world).len(), 1);
    assert_eq!(open_at_the_server(&world), 0);
    let told = told(&world);
    assert_eq!(told.len(), 1, "{told:?}");
    assert_eq!(told[0]["teller_id"], testkit::TELLER);
    let r = &told[0]["request"];
    assert_eq!(r["op_type"], "open_ticket");
    assert_eq!(r["amount_minor"], total);
    assert_eq!(r["subject_id"], sale["idempotency_key"]);
    assert!(r["last_error"].as_str().unwrap().len() > 20);
}

/// The till dies in the middle of it: the bill as it was, and no sale.
#[tokio::test]
async fn cut_short_it_is_the_bill_or_the_sale_never_both() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    core.take_refused_bill_anyway(bill.clone()).unwrap();
    let cut = |sql: &'static str| {
        core.store.with_conn(|c| Ok(c.execute_batch(sql)?)).unwrap();
    };
    // The last write of the swap fails: nothing of it stands.
    cut(
        "CREATE TRIGGER cut BEFORE INSERT ON outbox WHEN NEW.op_type='record_discard' \
         BEGIN SELECT RAISE(ABORT, 'power'); END",
    );
    assert!(charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .is_err());
    assert_eq!(the_refused(&core).await.0.id, bill);
    assert_eq!(cash(&core).await, 0);
    let ops: Vec<String> = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .map(|i| i.op_type)
        .collect();
    assert_eq!(ops, ["open_ticket"]);
    cut("DROP TRIGGER cut");
    // Whole, and no word from the server: the sale, and no bill.
    offline_after_refusal(&world, &core, &bill, &till).await;
    assert!(board(&core).await.is_empty());
    assert_eq!(cash(&core).await, 17_100);
    accept(&world);
    back_online(&world, &core);
    paid_once(&world, &core, 17_100).await;
    assert_eq!(kitchen(&world).len(), 1);
}

/// The bill is refused once more and the sale's own answer is lost.
async fn offline_after_refusal(world: &World, core: &Arc<MadarCore>, bill: &str, till: &str) {
    world.lose.lock().unwrap().push("create_order".into());
    charge(core, bill, till, CASH, None, Some(17_100))
        .await
        .unwrap();
}

/// Condition A: the server took the bill and its answer was lost, then it failed
/// until the till gave up. It may have the bill, so nothing is sold beside it:
/// asked by the bill's key it has it, and the bill is what is paid.
#[tokio::test]
async fn an_answer_lost_is_asked_for_and_never_a_second_sale() {
    let (world, _stub, core, till) = shop().await;
    world.lose.lock().unwrap().push("fire_open_ticket".into());
    let bill = order(&core, None).await;
    assert_eq!(open_at_the_server(&world), 1);
    refuse(&world, "fire_open_ticket", 503);
    gives_up(&core, &bill).await;
    let (_, said) = the_refused(&core).await;
    assert!(!said.sure);
    let r = core.take_refused_bill_anyway(bill.clone());
    assert_eq!(field(r.map(|()| None)), "bill_refused");
    accept(&world);
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    paid_once(&world, &core, 17_100).await;
    assert_eq!(open_at_the_server(&world), 0);
    assert_eq!(kitchen(&world).len(), 1);
}

/// Eight tries and a quarter of an hour of a server that fails.
async fn gives_up(core: &Arc<MadarCore>, bill: &str) {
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

/// ... and while it can't be known, the payment waits behind the bill.
#[tokio::test]
async fn while_nobody_knows_the_payment_waits_for_the_bill() {
    let (world, _stub, core, till) = shop().await;
    world.lose.lock().unwrap().push("fire_open_ticket".into());
    let bill = order(&core, None).await;
    refuse(&world, "fire_open_ticket", 503);
    gives_up(&core, &bill).await;
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    assert_eq!(cash(&core).await, 17_100);
    assert!(sales(&world).is_empty());
    // A no that says nothing of the bill (who sends it) does not make it sure.
    refuse(&world, "fire_open_ticket", 403);
    flush(&core).await;
    let (_, said) = the_refused(&core).await;
    assert!(said.paid && !said.sure);
    let r = core.record_refused_payment(bill.clone()).await;
    assert_eq!(field(r), "bill_refused");
    assert!(sales(&world).is_empty());
    accept(&world);
    core.send_bill_again(bill.clone()).await.unwrap();
    paid_once(&world, &core, 17_100).await;
}

/// Paid offline and refused afterwards: the bill comes back saying so, is not
/// thrown away, and its payment is recorded once.
#[tokio::test]
async fn a_payment_that_waits_for_a_refused_bill_becomes_a_sale() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = order(&core, None).await;
    charge(&core, &bill, &till, CASH, Some(17_100), Some(17_100))
        .await
        .unwrap();
    assert!(board(&core).await.is_empty());
    refuse(&world, "fire_open_ticket", 422);
    back_online(&world, &core);
    flush(&core).await;
    let (_, said) = the_refused(&core).await;
    assert!(said.paid && said.sure);
    assert_eq!(cash(&core).await, 17_100, "the drawer has it all along");
    let r = core.discard_outbox_item(bill.clone(), None).map(|_| None);
    assert_eq!(field(r), "bill_paid");
    core.record_refused_payment(bill.clone()).await.unwrap();
    paid_once(&world, &core, 17_100).await;
    assert_eq!(kitchen(&world).len(), 1);
    assert_eq!(told(&world).len(), 1);
    // Pressed again: nothing more.
    core.record_refused_payment(bill).await.unwrap();
    paid_once(&world, &core, 17_100).await;
}

/// A refused round of a bill the server has: on the bill, marked, in its total,
/// and gone with its payment.
#[tokio::test]
async fn a_refused_round_is_on_its_bill() {
    let (world, _stub, core, till) = shop().await;
    order(&core, None).await;
    core.pull(false).await.unwrap();
    let bill = board(&core).await[0].id.clone();
    refuse(&world, "add_ticket_round", 422);
    round(&core, &bill).await;
    let (view, said) = the_refused(&core).await;
    assert!(!said.whole && said.sure && !said.paid);
    assert_eq!(view.bill.unwrap().total_minor, 18_240);
    let r = charge(&core, &bill, &till, CASH, None, Some(18_240)).await;
    assert_eq!(field(r), "bill_refused");
    core.take_refused_bill_anyway(bill.clone()).unwrap();
    charge(&core, &bill, &till, CASH, None, Some(18_240))
        .await
        .unwrap();
    accept(&world);
    flush(&core).await;
    core.retry_outbox().await.unwrap();
    assert_eq!(sales(&world).len(), 1);
    assert_eq!(open_at_the_server(&world), 0, "no late round opens another");
    let applied = world.applied.lock().unwrap();
    let settle = applied.iter().find(|e| e["op"] == "settle_open_ticket");
    assert_eq!(settle.unwrap()["request"]["total_amount"], 18_240);
    drop(applied);
    assert_eq!(told(&world).len(), 1);
}

// ── A second device ─────────────────────────────────────────────────────────

/// Another till of the shop that heard all `core` said on the shop's network.
async fn beside(stub: &Stub, core: &Arc<MadarCore>) -> (Arc<MadarCore>, crate::LanBridge) {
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
    other.set_online(true);
    hear(&ear, said_on_the_lan(core));
    (other, ear)
}

/// Condition A: another till backs the bill up. It is paid for as a sale, then
/// the server would take the bill from the other till: it has none to send.
#[tokio::test]
async fn a_bill_paid_for_is_not_opened_late_by_another_till() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, ear) = beside(&stub, &core).await;
    let _ = other.drain_outbox().await;
    assert!(the_refused(&other).await.1.whole, "it shows there too");
    anyway(&core, &bill, &till, 17_100).await;
    hear(&ear, said_on_the_lan(&core));
    accept(&world);
    other.retry_outbox().await.unwrap();
    flush(&other).await;
    assert_eq!(open_at_the_server(&world), 0);
    paid_once(&world, &core, 17_100).await;
    assert!(board(&other).await.is_empty());
    assert_eq!(kitchen(&world).len(), 1);
}

/// ... and taken from the other till first: here it is charged as the bill it is.
#[tokio::test]
async fn a_bill_another_till_got_accepted_is_charged_as_a_bill() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, _ear) = beside(&stub, &core).await;
    core.take_refused_bill_anyway(bill.clone()).unwrap();
    accept(&world);
    flush(&other).await;
    assert_eq!(open_at_the_server(&world), 1);
    charge(&core, &bill, &till, CASH, None, Some(17_100))
        .await
        .unwrap();
    paid_once(&world, &core, 17_100).await;
    assert_eq!(open_at_the_server(&world), 0);
    assert_eq!(kitchen(&world).len(), 1);
    assert!(told(&world).is_empty());
}

/// The till charges a waiter's bill the server refused: from its own copy, and
/// the waiter's tablet has nothing left to send.
#[tokio::test]
async fn a_waiters_refused_bill_is_charged_at_the_till() {
    let (world, stub, till_core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let (tablet, ear) = beside(&stub, &till_core).await;
    let bill = order(&tablet, None).await;
    let mine = crate::LanBridge {
        listener: Arc::new(Mutex::new(None)),
        store: till_core.store.clone(),
        branch_id: testkit::BRANCH.into(),
        core: Arc::downgrade(&till_core),
    };
    hear(&mine, said_on_the_lan(&tablet));
    let _ = till_core.drain_outbox().await;
    assert!(the_refused(&till_core).await.1.sure);
    let r = charge(&till_core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
    anyway(&till_core, &bill, &till, 17_100).await;
    hear(&ear, said_on_the_lan(&till_core));
    accept(&world);
    tablet.retry_outbox().await.unwrap();
    assert!(board(&tablet).await.is_empty());
    paid_once(&world, &till_core, 17_100).await;
    assert_eq!(open_at_the_server(&world), 0);
    assert_eq!(kitchen(&world).len(), 1);
}
