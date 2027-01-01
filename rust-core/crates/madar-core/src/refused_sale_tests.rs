//! The guest pays for a bill the server refused: the money is taken and booked
//! once as a sale of its own, whatever answers are lost, whoever else has the
//! bill, and money taken twice is said.

use super::refused::*;
use super::*;

/// Taken on a person's word, with 200.00 handed over.
async fn anyway(core: &Arc<MadarCore>, bill: &str, till: &str, total: i64) {
    core.take_refused_anyway(bill.into()).unwrap();
    let r = charge(core, bill, till, CASH, Some(20_000), Some(total)).await;
    assert_eq!(field(r), "charged");
}

fn told(world: &World) -> Vec<Value> {
    let applied = world.applied.lock().unwrap();
    let told = applied.iter().filter(|e| e["op"] == "record_discard");
    told.cloned().collect()
}

fn sale_of(world: &World) -> Value {
    let applied = world.applied.lock().unwrap();
    let sale = applied.iter().find(|e| e["op"] == "create_order");
    sale.expect("a sale")["request"].clone()
}

/// The kitchen tickets the server makes of what it took: a sale's is named by
/// its key and is not made when that one is there; a round's likewise.
fn tickets_made(world: &World) -> usize {
    let applied = world.applied.lock().unwrap();
    let keys = applied.iter().filter_map(|env| match env["op"].as_str()? {
        "fire_open_ticket" => env["request"]["round_idempotency_key"].as_str(),
        "add_ticket_round" | "create_order" => env["request"]["idempotency_key"].as_str(),
        _ => None,
    });
    keys.collect::<std::collections::HashSet<_>>().len()
}

/// Another till of the same shop, its own drawer open.
async fn second_till(
    world: &World,
    stub: &Stub,
    core: &Arc<MadarCore>,
) -> (Arc<MadarCore>, crate::LanBridge, String) {
    let (other, ear) = beside(stub, core).await;
    let till = other.open_till(0, None).await.unwrap().till.unwrap().id;
    flush(&other).await;
    assert!(world.get("till", &till).is_some());
    (other, ear, till)
}

/// One sale with the bill's and its round's items, one kitchen ticket, and the
/// owner is told who did it and why.
#[tokio::test]
async fn a_refused_bill_is_paid_for_as_a_sale_of_its_own() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, Some("5")).await;
    round(&core, &bill).await;
    let total = board(&core).await[0].bill.clone().unwrap().total_minor;
    assert_eq!(total, 18_240);
    let r = charge(&core, &bill, &till, CASH, None, Some(total)).await;
    assert_eq!(field(r), "bill_refused", "not before a person said so");
    anyway(&core, &bill, &till, total).await;
    paid_once(&world, &core, total).await;
    let sale = sale_of(&world);
    assert_eq!(sale["items"].as_array().unwrap().len(), 2);
    assert_eq!(sale["service_mode"], "dine_in");
    assert_eq!(sale["change_given"], 20_000 - total);
    assert!(sale.get("tax_amount").is_none_or(Value::is_null));
    assert_eq!((tickets_made(&world), open_at_the_server(&world)), (1, 0));
    let told = told(&world);
    assert_eq!(told.len(), 1, "{told:?}");
    assert_eq!(told[0]["teller_id"], testkit::TELLER);
    let r = &told[0]["request"];
    assert_eq!(r["op_type"], "open_ticket");
    assert_eq!(r["amount_minor"], total);
    assert_eq!(r["subject_id"], sale["idempotency_key"]);
    assert!(r["last_error"].as_str().unwrap().contains(NO_WORDS));
}

/// Part of the reason the stand-in server gives, as the till words it.
const NO_WORDS: &str = "Charged anyway";

/// The word counts for one Charge: put away, the next one asks again.
#[tokio::test]
async fn the_word_is_for_one_charge() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    core.take_refused_anyway(bill.clone()).unwrap();
    core.charge_over(bill.clone());
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
    assert_eq!(cash(&core).await, 0);
    // The word of a bill nobody answered for is another one.
    core.charge_anyway(bill.clone()).unwrap();
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_refused");
}

/// Pressed again, or charged with something else: one sale.
#[tokio::test]
async fn the_same_press_again_is_the_same_sale() {
    for there in [true, false] {
        let (world, _stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        refuse(&world, "record_discard", 503);
        if !there {
            refuse(&world, "create_order", 503);
        }
        let bill = order(&core, None).await;
        anyway(&core, &bill, &till, 17_100).await;
        let again = charge(&core, &bill, &till, CASH, Some(20_000), Some(17_100)).await;
        assert_eq!(field(again), "charged");
        let card = charge(&core, &bill, &till, CARD, None, Some(17_100)).await;
        assert_eq!(field(card), "bill_paid");
        let key = core.bill_paid_key(bill.clone());
        assert_eq!(key.ends_with("waits"), !there, "{key}");
        accept(&world);
        paid_once(&world, &core, 17_100).await;
        assert_eq!(told(&world).len(), 1);
    }
}

/// The till dies in the middle of it: the bill as it was, and no sale. And the
/// answer of the sale is lost, once or for long.
#[tokio::test]
async fn cut_short_it_is_the_bill_or_the_sale_never_both() {
    let (world, _stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let sql = |q: &'static str| {
        core.store.with_conn(|c| Ok(c.execute_batch(q)?)).unwrap();
    };
    sql(
        "CREATE TRIGGER cut BEFORE INSERT ON outbox WHEN NEW.op_type='record_discard' \
         BEGIN SELECT RAISE(ABORT, 'power'); END",
    );
    core.take_refused_anyway(bill.clone()).unwrap();
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert!(r.is_err());
    let bills = board(&core).await;
    assert_eq!((bills.len(), &bills[0].id), (1, &bill));
    assert!(bills[0].refused.is_some());
    assert_eq!(cash(&core).await, 0);
    assert_eq!(core.store.list_active().unwrap().len(), 1);
    sql("DROP TRIGGER cut");
    let lost = std::iter::repeat_n("create_order".to_string(), 3);
    world.lose.lock().unwrap().extend(lost);
    anyway(&core, &bill, &till, 17_100).await;
    assert!(board(&core).await.is_empty());
    assert_eq!(cash(&core).await, 17_100);
    accept(&world);
    paid_once(&world, &core, 17_100).await;
    assert_eq!((tickets_made(&world), open_at_the_server(&world)), (1, 0));
    assert_eq!(core.paid_twice().unwrap(), vec![], "its own answer");
}

/// The bill's send at Charge gets no answer, whether it landed or not, and the
/// till goes offline: nothing is sold beside the bill. The payment waits for it,
/// and is the bill's, or, refused once more, recorded as a sale.
#[tokio::test]
async fn offline_midway_the_payment_waits_for_the_bill() {
    for landed in [true, false] {
        for refused_later in [false, true] {
            let what = format!("landed {landed}, refused later {refused_later}");
            let (world, _stub, core, till) = shop().await;
            refuse(&world, "fire_open_ticket", 422);
            let bill = order(&core, None).await;
            core.take_refused_anyway(bill.clone()).unwrap();
            if landed {
                accept(&world);
                world.lose.lock().unwrap().push("fire_open_ticket".into());
            } else {
                offline(&world, &core);
            }
            let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
            assert_eq!(field(r), "charged", "{what}");
            assert_eq!(cash(&core).await, 17_100, "{what}");
            assert!(world.applied.lock().unwrap().iter().all(|e| e["op"] != "create_order"));
            if refused_later {
                refuse(&world, "fire_open_ticket", 422);
            } else {
                accept(&world);
            }
            back_online(&world, &core);
            flush(&core).await;
            if refused_later && !landed {
                let bills = board(&core).await;
                assert!(bills[0].refused.as_ref().unwrap().paid, "{what}");
                core.record_refused_payment(bill.clone()).await.unwrap();
                // Pressed again: nothing more.
                core.record_refused_payment(bill.clone()).await.unwrap();
            }
            paid_once(&world, &core, 17_100).await;
            assert_eq!(open_at_the_server(&world), 0, "{what}");
            assert_eq!(tickets_made(&world), 1, "{what}");
        }
    }
}

/// The bill's reason is gone when its waiting payment is recorded: it is the
/// bill's payment, not a sale beside it.
#[tokio::test]
async fn a_waiting_payment_follows_a_bill_accepted_at_last() {
    let (world, _stub, core, till) = shop().await;
    offline(&world, &core);
    let bill = order(&core, None).await;
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "charged");
    refuse(&world, "fire_open_ticket", 422);
    back_online(&world, &core);
    flush(&core).await;
    accept(&world);
    core.record_refused_payment(bill).await.unwrap();
    paid_once(&world, &core, 17_100).await;
    assert!(told(&world).is_empty());
}

/// A refused round goes with the payment: the bill is paid at the whole figure,
/// the owner is told, and no other till sends that round later.
#[tokio::test]
async fn a_refused_round_is_paid_with_its_bill() {
    let (world, stub, core, till) = shop().await;
    order(&core, None).await;
    read(&core).await;
    let bill = board(&core).await[0].id.clone();
    refuse(&world, "add_ticket_round", 422);
    round(&core, &bill).await;
    let (other, ear, _) = second_till(&world, &stub, &core).await;
    core.take_refused_anyway(bill.clone()).unwrap();
    let r = charge(&core, &bill, &till, CASH, None, Some(18_240)).await;
    assert_eq!(field(r), "charged");
    hear(&ear, said_on_the_lan(&core));
    // Heard once more, as catch-up does.
    hear(&ear, said_on_the_lan(&core));
    accept(&world);
    flush(&core).await;
    other.retry_outbox().await.unwrap();
    flush(&other).await;
    assert_eq!((sales(&world).len(), open_at_the_server(&world)), (1, 0));
    let applied = world.applied.lock().unwrap();
    assert!(applied.iter().all(|e| e["op"] != "add_ticket_round"));
    let settle = applied.iter().find(|e| e["op"] == "settle_open_ticket");
    assert_eq!(settle.unwrap()["request"]["total_amount"], 18_240);
    drop(applied);
    assert_eq!(told(&world).len(), 1);
}

// ── A second till ───────────────────────────────────────────────────────────

/// Another till keeps a copy of the bill. It is paid for as a sale, then the
/// server would take the bill from that till: it has none to send, whether it
/// heard the sale or read it.
#[tokio::test]
async fn a_bill_paid_for_is_not_opened_late_by_another_till() {
    for heard in [true, false] {
        let (world, stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        let bill = order(&core, None).await;
        let (other, ear, _) = second_till(&world, &stub, &core).await;
        let bill_said = said_on_the_lan(&core);
        world.lose.lock().unwrap().push("create_order".into());
        anyway(&core, &bill, &till, 17_100).await;
        // Said while it is on its way, as the pump says it.
        let sale_said = said_on_the_lan(&core);
        flush(&core).await;
        if heard {
            // The sale first, and then the bill once more.
            hear(&ear, sale_said);
            hear(&ear, bill_said);
        } else {
            read(&other).await;
        }
        accept(&world);
        other.retry_outbox().await.unwrap();
        flush(&other).await;
        assert_eq!(open_at_the_server(&world), 0, "heard {heard}");
        assert!(board(&other).await.is_empty(), "heard {heard}");
        paid_once(&world, &core, 17_100).await;
        assert_eq!(tickets_made(&world), 1);
    }
}

/// ... and it landed from there first: here it is charged as the bill it is.
#[tokio::test]
async fn a_bill_another_till_got_accepted_is_charged_as_a_bill() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, _ear, _) = second_till(&world, &stub, &core).await;
    core.take_refused_anyway(bill.clone()).unwrap();
    accept(&world);
    other.retry_outbox().await.unwrap();
    flush(&other).await;
    assert_eq!(open_at_the_server(&world), 1);
    let r = charge(&core, &bill, &till, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "charged");
    paid_once(&world, &core, 17_100).await;
    assert_eq!((tickets_made(&world), open_at_the_server(&world)), (1, 0));
    assert!(told(&world).is_empty());
}

/// It landed from another till after the guest paid for it as a sale, that till
/// not knowing: whoever knows both ids takes no money for it again.
#[tokio::test]
async fn a_bill_that_lands_after_its_sale_is_not_charged() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, _ear, till2) = second_till(&world, &stub, &core).await;
    anyway(&core, &bill, &till, 17_100).await;
    flush(&core).await;
    // Nothing heard, nothing read: the other till's copy goes in.
    accept(&world);
    other.retry_outbox().await.unwrap();
    flush(&other).await;
    assert_eq!(open_at_the_server(&world), 1);
    read(&other).await;
    let bills = board(&other).await;
    assert_eq!(bills.len(), 1);
    assert_eq!(other.bill_paid_key(bills[0].id.clone()), "bill.already_paid");
    assert!(bills[0].already_paid, "and it says so on the floor");
    let r = charge(&other, &bills[0].id, &till2, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "bill_paid");
    // It can be voided, and that is the end of it.
    other
        .void_ticket(bills[0].id.clone(), Some("other".into()), manager())
        .await
        .unwrap();
    flush(&other).await;
    read(&other).await;
    assert!(board(&other).await.is_empty());
    paid_once(&world, &core, 17_100).await;
}

/// Both tills sell the refused bill: one sale at the server, and the second
/// till's money waits for a person.
#[tokio::test]
async fn a_sale_booked_by_both_tills_is_said() {
    for method in [CASH, CARD] {
        for lost in [0, 2] {
            let (world, _stub, core, till) = shop().await;
            refuse(&world, "fire_open_ticket", 422);
            let bill = order(&core, None).await;
            // The same till's device, copied: the other has the bill as its own.
            let (other, till2) = the_same_bill(&world, &_stub, &core, &bill).await;
            anyway(&core, &bill, &till, 17_100).await;
            flush(&core).await;
            other.take_refused_anyway(bill.clone()).unwrap();
            let lose = std::iter::repeat_n("create_order".to_string(), lost);
            world.lose.lock().unwrap().extend(lose);
            let r = charge(&other, &bill, &till2, method, None, Some(17_100)).await;
            assert_eq!(field(r), "charged");
            flush(&other).await;
            read(&other).await;
            flush(&other).await;
            assert_eq!(sales(&world).len(), 1);
            let open = other.paid_twice().unwrap();
            let here = if method == CASH { 17_100 } else { 0 };
            assert_eq!(open.len(), 1, "{open:?}");
            assert!(open[0].certain);
            assert_eq!((open[0].amount_minor, open[0].cash_minor), (17_100, here));
            assert_eq!(cash(&other).await, here, "it is in that drawer");
            assert_eq!(core.paid_twice().unwrap(), vec![]);
            assert_eq!(cash(&core).await, 17_100);
            // Retry does not hide it, and a manager's word ends it.
            other.retry_outbox().await.unwrap();
            assert_eq!(other.paid_twice().unwrap().len(), 1);
            let ok = manager().map(|mut a| {
                a.capability = crate::one_bill::SECOND_CAP.into();
                a
            });
            let id = open[0].id.clone();
            assert!(other.close_second_payment(id, false, ok).await.unwrap());
            assert_eq!(cash(&other).await, 0);
            assert_eq!(other.paid_twice().unwrap(), vec![]);
        }
    }
}

/// The second till hears of the sale before it charges: it takes no money, even
/// on the word a person gave a moment earlier.
#[tokio::test]
async fn a_sale_heard_of_before_the_charge_is_not_paid_again() {
    for method in [CASH, CARD] {
        let (world, stub, core, till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        let bill = order(&core, None).await;
        let (other, till2) = the_same_bill(&world, &stub, &core, &bill).await;
        anyway(&core, &bill, &till, 17_100).await;
        flush(&core).await;
        other.take_refused_anyway(bill.clone()).unwrap();
        read(&other).await;
        let r = charge(&other, &bill, &till2, method, None, Some(17_100)).await;
        assert_eq!(field(r), "bill_paid");
        flush(&other).await;
        assert_eq!(sales(&world).len(), 1);
        assert_eq!((cash(&other).await, cash(&core).await), (0, 17_100));
        assert_eq!(other.paid_twice().unwrap(), vec![]);
    }
}

/// Another till that holds the refused bill as its own send.
async fn the_same_bill(
    world: &World,
    stub: &Stub,
    core: &Arc<MadarCore>,
    bill: &str,
) -> (Arc<MadarCore>, String) {
    let (other, _ear, till) = second_till(world, stub, core).await;
    let mine = row(core, bill).unwrap();
    other
        .store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox WHERE op_type='lan_mirror'", [])?))
        .unwrap();
    other
        .store
        .enqueue(&crate::store::NewOutboxOp {
            id: bill.into(),
            op_type: "open_ticket".into(),
            idempotency_key: bill.into(),
            payload: mine.payload,
            event_at: mine.event_at,
            user_id: mine.user_id,
            ..Default::default()
        })
        .unwrap();
    other.not_sent_yet(bill).unwrap();
    flush(&other).await;
    let bills = board(&other).await;
    let rows = other.store.list_active().unwrap();
    assert!(bills.first().is_some_and(|b| b.refused.is_some()), "{bills:?} {rows:?}");
    (other, till)
}

/// Paid on this till while it waited, and sold apart on another meanwhile: the
/// waiting money is not left behind a bill that will never be.
#[tokio::test]
async fn money_behind_a_bill_sold_elsewhere_is_said() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, till2) = the_same_bill(&world, &stub, &core, &bill).await;
    offline(&world, &other);
    let r = charge(&other, &bill, &till2, CASH, None, Some(17_100)).await;
    assert_eq!(field(r), "charged");
    back_online(&world, &core);
    anyway(&core, &bill, &till, 17_100).await;
    flush(&core).await;
    other.set_online(true);
    read(&other).await;
    flush(&other).await;
    assert_eq!((sales(&world).len(), open_at_the_server(&world)), (1, 0));
    let open = other.paid_twice().unwrap();
    assert_eq!(open.len(), 1, "{open:?}");
    assert!(open[0].certain);
    assert_eq!(cash(&other).await, 17_100);
    paid_once(&world, &core, 17_100).await;
}

/// The bill landed from another till, which charged it, while here it was sold
/// apart: two sales are booked, and the owner is told once.
#[tokio::test]
async fn a_bill_and_its_sale_both_booked_is_told() {
    let (world, stub, core, till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, _ear, till2) = second_till(&world, &stub, &core).await;
    anyway(&core, &bill, &till, 17_100).await;
    refuse(&world, "create_order", 503);
    accept(&world);
    flush(&other).await;
    offline(&world, &core);
    world.up.store(true, SeqCst);
    let theirs = world.server_bill(&bill);
    // The sale has not been read there: nothing to stop it with.
    other
        .store
        .with_conn(|c| Ok(c.execute("DELETE FROM ledger_orders", [])?))
        .unwrap();
    let r = charge(&other, &theirs, &till2, CASH, None, Some(17_100)).await;
    if field(r) != "charged" {
        panic!("the other till charges its bill");
    }
    flush(&other).await;
    back_online(&world, &core);
    flush(&core).await;
    assert_eq!(sales(&world).len(), 2, "no money is refused");
    for _ in 0..3 {
        read(&other).await;
        flush(&other).await;
    }
    let told = told(&world);
    let twice: Vec<_> = told
        .iter()
        .filter(|t| t["request"]["last_error"].as_str().unwrap().contains("twice"))
        .collect();
    assert_eq!(twice.len(), 1, "{told:?}");
}

/// T11: the waiter's refused bill is on the cashier's till as well, with the
/// server's reason, and the money taken there is booked once.
#[tokio::test]
async fn a_waiters_refused_bill_is_on_the_other_till() {
    let (world, stub, core, _till) = shop().await;
    refuse(&world, "fire_open_ticket", 422);
    let bill = order(&core, None).await;
    let (other, ear) = beside(&stub, &core).await;
    flush(&other).await;
    let there = board(&other).await;
    assert_eq!(there.len(), 1);
    assert_eq!(there[0].id, bill);
    let said = there[0].refused.as_ref().expect("marked on the other till");
    assert!(said.whole && !said.paid && said.reason.contains("Unknown item"));

    // Thrown away by the waiter: it does not stay on the other till.
    let given = manager();
    assert!(core.discard_outbox_item(bill.clone(), given).unwrap());
    hear(&ear, said_on_the_lan(&core));
    assert!(board(&other).await.is_empty(), "a bill that is no more");
}

/// Sent again from the other till, and charged there: one bill, one payment.
#[tokio::test]
async fn a_waiters_refused_bill_is_charged_on_the_other_till() {
    for accepted in [true, false] {
        let (world, stub, core, _till) = shop().await;
        refuse(&world, "fire_open_ticket", 422);
        let bill = order(&core, None).await;
        let (other, _ear, till) = second_till(&world, &stub, &core).await;
        let e = field(charge(&other, &bill, &till, CASH, None, Some(17_100)).await);
        assert_eq!(e, "bill_refused");
        if accepted {
            accept(&world);
        } else {
            other.take_refused_anyway(bill.clone()).unwrap();
        }
        let r = charge(&other, &bill, &till, CASH, None, Some(17_100)).await;
        assert_eq!(field(r), "charged");
        flush(&other).await;
        accept(&world);
        let ear = crate::LanBridge {
            listener: Arc::new(Mutex::new(None)),
            store: core.store.clone(),
            branch_id: testkit::BRANCH.into(),
            core: Arc::downgrade(&core),
        };
        hear(&ear, said_on_the_lan(&other));
        flush(&core).await;
        read(&core).await;
        assert_eq!(sales(&world).len(), 1, "accepted {accepted}");
        assert!(board(&core).await.is_empty(), "accepted {accepted}");
        assert!(board(&other).await.is_empty(), "accepted {accepted}");
    }
}

/// A newer server says outright that the bill is a sale already: this copy goes,
/// it is not a bill to charge, and a round the sale did not hold is told.
#[tokio::test]
async fn a_bill_the_server_says_is_sold_is_dropped() {
    for paid_here in [false, true] {
        let (world, _stub, core, till) = shop().await;
        offline(&world, &core);
        let bill = order(&core, None).await;
        round(&core, &bill).await;
        if paid_here {
            let r = charge(&core, &bill, &till, CASH, None, Some(18_240)).await;
            assert_eq!(field(r), "charged");
        }
        world.refuse.lock().unwrap().insert(
            "fire_open_ticket".into(),
            (409, json!({ "error": "paid", "code": "BILL_ALREADY_SOLD" })),
        );
        back_online(&world, &core);
        flush(&core).await;
        flush(&core).await;
        let rows = core.store.list_active().unwrap();
        let bills = board(&core).await;
        assert!(bills.is_empty(), "paid here {paid_here}: {bills:?} {rows:?}");
        assert_eq!(open_at_the_server(&world), 0);
        // Money taken here for it is sent as the sale it is, never thrown away.
        assert_eq!(sales(&world).len(), usize::from(paid_here));
        assert_eq!(told(&world).len(), 1);
        assert!(core.store.list_active().unwrap().is_empty());
    }
}
