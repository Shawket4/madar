//! One bill, one card, one payment: the REAL `MadarCore` against the REAL
//! backend, with answers lost on the way back.
//!
//! Ignored by `cargo test`. Run it with the offline-B runner:
//!
//! ```sh
//! MADAR_OB_TESTS=one_bill_backend tool/offline_b_backend.sh
//! ```

mod common;

use std::sync::Arc;
use std::time::Duration;

use common::*;
use madar_core::checkout::CheckoutSplit;
use madar_core::MadarCore;

const FIRE: &str = "\"fire_open_ticket\"";
const PAY: &str = "\"settle_open_ticket\"";

struct Till {
    core: Arc<MadarCore>,
    proxy: Proxy,
    db: String,
    who: String,
    till: String,
    cash: String,
    card: String,
}

async fn till(fx: &Fixture, n: usize) -> Till {
    let who = fx.tellers[n].1.clone();
    let proxy = Proxy::start(&fx.base).await;
    let db = temp_db("one_bill");
    // A device of the branch, so a manager's PIN can be checked on it.
    let code = format!("{:08}", uuid::Uuid::new_v4().as_u128() % 100_000_000);
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .execute(
            "INSERT INTO device_activation_codes (org_id, branch_id, code, label)
             SELECT org_id, id, $2, 'One bill' FROM branches WHERE id = $1",
            &[&branch, &code],
        )
        .await
        .unwrap();
    let fresh = MadarCore::new(madar_core::MadarConfig {
        base_url: proxy.base.clone(),
        environment: "dev".into(),
        db_path: db.clone(),
        locale: "en".into(),
        app_version: None,
    });
    fresh
        .unwrap()
        .activate_device(code)
        .await
        .expect("activate");
    let core = core_at(&proxy.base, &db, &who, &fx.branch).await;
    let till = core.open_till(0, Some("one bill".into())).await.unwrap();
    settle(&core, 60).await;
    core.sync_full().await.expect("full");
    Till {
        cash: method(&core, true).expect("cash"),
        card: method(&core, false).expect("card"),
        till: till.till.expect("till").id,
        core,
        proxy,
        db,
        who,
    }
}

async fn wait(ms: u64) {
    tokio::time::sleep(Duration::from_millis(ms)).await;
}

/// The bill as the server has it: id, and what is due.
async fn at_server(fx: &Fixture, mine: &str) -> String {
    let key = uuid::Uuid::parse_str(mine).unwrap();
    for _ in 0..100 {
        let row = fx
            .db
            .query_opt(
                "SELECT id::text FROM open_tickets WHERE idempotency_key = $1 OR id = $1",
                &[&key],
            )
            .await
            .unwrap();
        if let Some(r) = row {
            return r.get(0);
        }
        wait(100).await;
    }
    panic!("the bill never reached the server");
}

async fn order(t: &Till) -> String {
    let item = t.core.list_menu_items().unwrap();
    let item = item.into_iter().find(|i| i.base_price_minor > 0).unwrap();
    let price = item.base_price_minor;
    t.core.cart_add(None, item.id, item.name, price).unwrap();
    let fired = t.core.fire_ticket(None, None, None, Some(2), None, None);
    fired.await.expect("fire").ticket_id
}

/// Somebody who holds `approvals.review` (the owner's by default), by their PIN.
/// They never used a till here: only the server knows them.
async fn owner(fx: &Fixture) -> String {
    let pin = format!("{:06}", uuid::Uuid::new_v4().as_u128() % 900_000 + 100_000);
    let boss = uuid::Uuid::new_v4();
    let boss_name = format!("OB-boss-{}", &boss.simple().to_string()[..6]);
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .execute(
            "INSERT INTO users (id, org_id, name, role, pin_hash)
             SELECT $1, org_id, $2, 'org_admin'::public.user_role, crypt($3, gen_salt('bf', 4))
               FROM branches WHERE id = $4",
            &[&boss, &boss_name, &pin, &branch],
        )
        .await
        .unwrap();
    fx.db
        .execute(
            "INSERT INTO user_branch_assignments (user_id, branch_id) VALUES ($1, $2)",
            &[&boss, &branch],
        )
        .await
        .unwrap();
    pin
}

#[derive(Default)]
struct How {
    tip: Option<i64>,
    percent_off: Option<f64>,
    split: bool,
}

fn due(t: &Till, bill: &str, how: &How) -> i64 {
    t.core
        .bill_with_rewards(
            bill.to_string(),
            vec![],
            how.percent_off.map(|_| "percentage".to_string()),
            how.percent_off,
            false,
        )
        .unwrap()
        .expect("priced")
        .total_minor
}

async fn pay(t: &Till, bill: &str, cash: bool, how: &How) -> Result<i64, String> {
    let total = due(t, bill, how);
    let by = if cash { &t.cash } else { &t.card };
    let splits = if how.split {
        vec![
            CheckoutSplit {
                payment_method_id: t.cash.clone(),
                amount_minor: total / 3,
            },
            CheckoutSplit {
                payment_method_id: t.card.clone(),
                amount_minor: total - total / 3,
            },
        ]
    } else {
        vec![]
    };
    t.core
        .settle_ticket(
            bill.into(),
            t.till.clone(),
            by.clone(),
            (cash && !how.split).then_some(total + 5_000),
            how.tip,
            None,
            None,
            how.percent_off.map(|_| "percentage".into()),
            how.percent_off,
            None,
            vec![],
            splits,
            false,
            None,
            None,
            None,
        )
        .await
        .map(|_| total)
        .map_err(|e| format!("{e:?}"))
}

/// Everything sent and answered, dead rows allowed.
async fn quiet(t: &Till) {
    for _ in 0..120 {
        let s = t.core.sync_now().await.expect("sync");
        if s.pending_outbox == 0 {
            t.core.sync_now().await.expect("sync");
            return;
        }
        wait(500).await;
    }
    panic!("still waiting: {:#?}", t.core.list_outbox());
}

async fn expected(t: &Till) -> i64 {
    t.core.till_report().await.unwrap().expected_cash_minor
}

async fn server_cash(fx: &Fixture, t: &Till) -> i64 {
    server_report(fx, &t.who, &t.till).await.expected_cash_minor
}

fn cards(all: &[madar_core::tickets::TicketView], mine: &str, theirs: &str) -> usize {
    all.iter()
        .filter(|b| b.id == mine || b.id == theirs)
        .count()
}

/// The answer to the send is lost, once or for good: one card, one payment.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_bill_whose_answer_was_lost_is_one_card() {
    let fx = fixture(1).await;
    let t = till(&fx, 0).await;
    let mut before = expected(&t).await;
    for lost in [1usize, 1_000] {
        t.proxy.lose_answers(FIRE, lost);
        let mine = order(&t).await;
        let theirs = at_server(&fx, &mine).await;
        assert_ne!(mine, theirs, "two ids, one bill");
        let _ = t.core.sync_now().await;
        wait(1_500).await;
        let bills = t.core.list_open_tickets().await.unwrap();
        let seen: Vec<_> = bills
            .iter()
            .filter(|b| b.id == mine || b.id == theirs)
            .map(|b| (b.id == mine, b.maybe_there))
            .collect();
        eprintln!("\nONE CARD lost={lost}: (own id, marked) = {seen:?}");
        assert_eq!(seen.len(), 1, "one card");
        let total = pay(&t, &theirs, true, &How::default()).await.unwrap();
        assert!(
            !t.core.bill_paid_key(mine.clone()).is_empty(),
            "by either id"
        );
        t.proxy.lose_answers(FIRE, 0);
        quiet(&t).await;
        assert!(t.core.paid_twice().unwrap().is_empty());
        assert_eq!(expected(&t).await, before + total, "counted once");
        before += total;
        let left = t.core.list_open_tickets().await.unwrap();
        assert_eq!(cards(&left, &mine, &theirs), 0);
    }
    assert_eq!(
        server_cash(&fx, &t).await,
        before,
        "the server says the same"
    );
}

/// No false alarm: payments whose answers were lost, however they were made.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_payment_sent_again_says_nothing() {
    let fx = fixture(1).await;
    let mut t = till(&fx, 0).await;
    let mut cash = 0;
    let plain = How::default();
    let tip = How {
        tip: Some(1_000),
        ..How::default()
    };
    let off = How {
        percent_off: Some(0.1),
        ..How::default()
    };
    let split = How {
        split: true,
        ..How::default()
    };
    let rounded = How {
        percent_off: Some(0.0777),
        ..How::default()
    };
    for (what, how, by_cash, lost, restart) in [
        ("plain", &plain, true, 0, false),
        ("sent twice", &plain, true, 1, false),
        ("sent three times", &plain, true, 2, false),
        ("card, sent twice", &plain, false, 1, false),
        ("after a restart", &plain, true, 1, true),
        ("tip", &tip, true, 1, false),
        ("discount", &off, true, 1, false),
        ("split", &split, true, 1, false),
        (
            "a total that does not come out even",
            &rounded,
            true,
            1,
            false,
        ),
    ] {
        let mine = order(&t).await;
        quiet(&t).await;
        let bill = at_server(&fx, &mine).await;
        t.proxy.lose_answers(PAY, lost);
        let total = pay(&t, &bill, by_cash, how).await.unwrap();
        cash += if how.split {
            total / 3
        } else if by_cash {
            total + how.tip.unwrap_or(0)
        } else {
            0
        };
        if restart {
            wait(500).await;
            t.core = core_at(&t.proxy.base, &t.db, &t.who, &fx.branch).await;
        }
        quiet(&t).await;
        let left = t.proxy.lose.lock().unwrap().1;
        eprintln!("\nSILENT {what}: total {total}, answers still to lose {left}");
        assert_eq!(left, 0, "{what}: the answers were lost");
        assert!(t.core.paid_twice().unwrap().is_empty(), "{what}: silent");
        assert_eq!(t.core.sync_status().dead_outbox, 0, "{what}");
        assert_eq!(expected(&t).await, cash, "{what}: the drawer");
    }
    assert_eq!(server_cash(&fx, &t).await, cash, "the server says the same");
}

/// A round added on another till after this one looked, and a payment sent
/// after its till was closed and the next one opened.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_late_payment_says_nothing() {
    let fx = fixture(1).await;
    let t = till(&fx, 0).await;
    let mine = order(&t).await;
    quiet(&t).await;
    let bill = at_server(&fx, &mine).await;
    t.proxy.offline();
    let total = pay(&t, &bill, true, &How::default()).await.unwrap();
    close_with_count(&t.core).await;
    let next = t.core.open_till(0, None).await.unwrap().till.unwrap().id;
    assert_ne!(next, t.till);
    t.proxy.online();
    t.core.refresh_connectivity().await;
    quiet(&t).await;
    assert!(t.core.paid_twice().unwrap().is_empty());
    assert_eq!(t.core.sync_status().dead_outbox, 0);
    assert_eq!(
        server_cash(&fx, &t).await,
        total,
        "on the till that took it"
    );
}

/// Taken on two tills: the one that is answered second says so and counts its
/// own money, in every pairing, and both ways to close it reach the server.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn a_bill_paid_on_two_tills_is_said() {
    let fx = fixture(2).await;
    let pin = owner(&fx).await;
    let (a, b) = (till(&fx, 0).await, till(&fx, 1).await);
    let (mut cash_a, mut in_drawer) = (0, false);
    for (first, second) in [(true, true), (true, false), (false, true), (false, false)] {
        let mine = order(&a).await;
        quiet(&a).await;
        let bill = at_server(&fx, &mine).await;
        quiet(&b).await;
        // This till's link is down: it takes the money, the other one too.
        a.proxy.offline();
        a.core.refresh_connectivity().await;
        let total = pay(&a, &bill, second, &How::default()).await.unwrap();
        pay(&b, &bill, first, &How::default()).await.unwrap();
        quiet(&b).await;
        assert!(
            b.core.paid_twice().unwrap().is_empty(),
            "the first is its own"
        );
        a.proxy.online();
        a.core.refresh_connectivity().await;
        quiet(&a).await;
        let open = a.core.paid_twice().unwrap();
        eprintln!("\nTWO TILLS first cash={first} second cash={second}: {open:?}");
        assert_eq!(open.len(), 1);
        let one = &open[0];
        let in_cash = if second { total } else { 0 };
        assert_eq!(
            (one.certain, one.amount_minor, one.cash_minor),
            (true, total, in_cash)
        );
        assert_eq!(
            expected(&a).await,
            cash_a + in_cash,
            "the money is in the drawer"
        );
        // A teller alone cannot; the money stays said until a manager can.
        let alone = a.core.close_second_payment(one.id.clone(), in_drawer, None);
        assert!(alone.await.is_err());
        assert_eq!(a.core.paid_twice().unwrap(), open, "still there, unchanged");
        let row = a.core.list_outbox().unwrap();
        let row = row.iter().find(|r| r.id == one.id).unwrap();
        assert_eq!(row.last_error.as_deref(), Some(one.words.as_str()));
        let by = a
            .core
            .approve_second_payment(one.id.clone(), pin.clone())
            .expect("the manager's PIN");
        assert!(a
            .core
            .close_second_payment(one.id.clone(), in_drawer, Some(by))
            .await
            .unwrap());
        if in_drawer {
            cash_a += in_cash;
        }
        quiet(&a).await;
        assert!(a.core.paid_twice().unwrap().is_empty());
        assert_eq!(
            a.core.sync_status().dead_outbox,
            0,
            "{:#?}",
            a.core.list_outbox()
        );
        assert_eq!(expected(&a).await, cash_a, "after it was closed");
        assert_eq!(
            server_cash(&fx, &a).await,
            cash_a,
            "the server says the same"
        );
        in_drawer = !in_drawer;
    }
    // Left open, it holds up nothing: not a sale, not the close, not signing
    // out; and it is still there afterwards.
    let mine = order(&a).await;
    quiet(&a).await;
    let bill = at_server(&fx, &mine).await;
    quiet(&b).await;
    a.proxy.offline();
    a.core.refresh_connectivity().await;
    pay(&a, &bill, true, &How::default()).await.unwrap();
    pay(&b, &bill, true, &How::default()).await.unwrap();
    quiet(&b).await;
    a.proxy.online();
    a.core.refresh_connectivity().await;
    quiet(&a).await;
    let open = a.core.paid_twice().unwrap();
    let next = order(&a).await;
    quiet(&a).await;
    let next = at_server(&fx, &next).await;
    let sold = pay(&a, &next, true, &How::default()).await.unwrap();
    quiet(&a).await;
    let z = close_with_count(&a.core).await;
    assert_eq!(z.expected_cash_minor, cash_a + sold + open[0].cash_minor);
    quiet(&a).await;
    a.core.logout(false).expect("signing out");
    let back = core_at(&a.proxy.base, &a.db, &a.who, &fx.branch).await;
    assert_eq!(back.paid_twice().unwrap(), open, "kept");
    let by = back
        .approve_second_payment(open[0].id.clone(), pin.clone())
        .expect("the manager's PIN");
    let id = open[0].id.clone();
    assert!(back.close_second_payment(id, true, Some(by)).await.unwrap());
    let a = Till { core: back, ..a };
    quiet(&a).await;
    assert_eq!(a.core.sync_status().dead_outbox, 0);
    let n: i64 = fx
        .db
        .query_one(
            "SELECT COUNT(*) FROM orders WHERE till_id = $1",
            &[&uuid::Uuid::parse_str(&a.till).unwrap()],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(n, 1, "the sale after it, and no second one");
}

/// The bill's copy at the kitchen gone, so that nothing ties the two ids: both
/// cards are charged on one till, and the money taken twice is said.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_bill_paid_twice_on_one_till_is_said() {
    let fx = fixture(1).await;
    let pin = owner(&fx).await;
    let t = till(&fx, 0).await;
    let mut cash = 0;
    for own_first in [true, false] {
        for (first, second) in [(true, true), (true, false), (false, true), (false, false)] {
            t.proxy.lose_answers(FIRE, 1_000);
            let mine = order(&t).await;
            let theirs = at_server(&fx, &mine).await;
            fx.db
                .execute(
                    "DELETE FROM kitchen_tickets WHERE open_ticket_id = $1",
                    &[&uuid::Uuid::parse_str(&theirs).unwrap()],
                )
                .await
                .unwrap();
            let mut seen = 0;
            for _ in 0..40 {
                let _ = t.core.sync_now().await;
                seen = cards(&t.core.list_open_tickets().await.unwrap(), &mine, &theirs);
                if seen == 2 {
                    break;
                }
                wait(250).await;
            }
            assert_eq!(seen, 2, "nothing says that they are one");
            assert_eq!(
                t.core.before_charge_key(mine.clone()).await.unwrap(),
                "bill.unsure"
            );
            assert!(
                pay(&t, &mine, true, &How::default()).await.is_err(),
                "asked first"
            );
            t.core.charge_anyway(mine.clone()).unwrap();
            let (one, two) = if own_first {
                (&mine, &theirs)
            } else {
                (&theirs, &mine)
            };
            let total = pay(&t, one, first, &How::default()).await.unwrap();
            pay(&t, two, second, &How::default()).await.unwrap();
            t.proxy.lose_answers(FIRE, 0);
            quiet(&t).await;
            let open = t.core.paid_twice().unwrap();
            eprintln!("\nONE TILL own first={own_first} cash={first} then cash={second}: {open:?}");
            assert_eq!(open.len(), 1);
            assert!(open[0].certain);
            assert_eq!(open[0].amount_minor, total);
            // Which of the two the server booked decides which one goes back.
            let by = |cash: bool| if cash { total } else { 0 };
            let booked: bool = fx
                .db
                .query_one(
                    "SELECT payment_method = 'cash' FROM orders WHERE open_ticket_id = $1",
                    &[&uuid::Uuid::parse_str(&theirs).unwrap()],
                )
                .await
                .unwrap()
                .get(0);
            let one_is_sold = booked == first;
            cash += i64::from(first) * total + i64::from(second) * total;
            assert_eq!(
                open[0].cash_minor,
                if one_is_sold { by(second) } else { by(first) }
            );
            assert_eq!(expected(&t).await, cash, "both are in the drawer");
            let n: i64 = fx
                .db
                .query_one(
                    "SELECT COUNT(*) FROM orders WHERE open_ticket_id = $1",
                    &[&uuid::Uuid::parse_str(&theirs).unwrap()],
                )
                .await
                .unwrap()
                .get(0);
            assert_eq!(n, 1, "one sale");
            t.core.refresh_connectivity().await;
            let by = t
                .core
                .approve_second_payment(open[0].id.clone(), pin.clone())
                .unwrap();
            let id = open[0].id.clone();
            assert!(t
                .core
                .close_second_payment(id, false, Some(by))
                .await
                .unwrap());
            quiet(&t).await;
            cash -= open[0].cash_minor;
            assert_eq!(expected(&t).await, cash, "given back");
            assert_eq!(server_cash(&fx, &t).await, cash, "the server says the same");
            // The owner's notice says who let it go, how much, and what became of it.
            let (approver, amount, why): (Option<String>, Option<String>, Option<String>) = {
                let r = fx
                    .db
                    .query_one(
                        "SELECT details->>'approver_name', details->>'amount_minor', details->>'last_error'
                           FROM authz_replay_flags WHERE op = 'RecordDiscard' ORDER BY created_at DESC LIMIT 1",
                        &[],
                    )
                    .await
                    .unwrap();
                (r.get(0), r.get(1), r.get(2))
            };
            assert!(approver.is_some_and(|a| a.starts_with("OB-boss-")));
            assert_eq!(amount, Some(total.to_string()));
            assert!(why.unwrap().contains("already paid"));
        }
    }
}

/// A round added on another till after this one took the money, and the same
/// person on a new device while the old one's payment waits.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn a_late_round_and_a_new_device_say_nothing() {
    let fx = fixture(2).await;
    let (a, b) = (till(&fx, 0).await, till(&fx, 1).await);
    let mine = order(&a).await;
    quiet(&a).await;
    let bill = at_server(&fx, &mine).await;
    quiet(&b).await;
    a.proxy.offline();
    a.core.refresh_connectivity().await;
    let total = pay(&a, &bill, true, &How::default()).await.unwrap();
    let item = b.core.list_menu_items().unwrap().remove(0);
    b.core
        .cart_add(None, item.id, item.name, item.base_price_minor)
        .unwrap();
    b.core.add_ticket_round(None, bill.clone()).await.unwrap();
    quiet(&b).await;
    a.proxy.online();
    a.core.refresh_connectivity().await;
    quiet(&a).await;
    eprintln!("\nSILENT a late round: {:?}", a.core.paid_twice().unwrap());
    assert!(a.core.paid_twice().unwrap().is_empty());
    assert_eq!(expected(&a).await, server_cash(&fx, &a).await);
    assert!(expected(&a).await >= total);

    // The payment reached the server, its answer did not reach this device.
    let mine = order(&a).await;
    quiet(&a).await;
    let bill = at_server(&fx, &mine).await;
    a.proxy.lose_answers(PAY, 1_000);
    pay(&a, &bill, false, &How::default()).await.unwrap();
    wait(1_000).await;
    a.proxy.offline();
    a.core.refresh_connectivity().await;
    let new = core_at(&fx.base, &temp_db("one_bill_new"), &a.who, &fx.branch).await;
    new.sync_now().await.unwrap();
    assert!(new.paid_twice().unwrap().is_empty(), "the new device");
    let open = new.list_open_tickets().await.unwrap();
    assert_eq!(cards(&open, &mine, &bill), 0, "paid is paid there too");
    a.proxy.lose_answers(PAY, 0);
    a.proxy.online();
    a.core.refresh_connectivity().await;
    quiet(&a).await;
    assert!(a.core.paid_twice().unwrap().is_empty(), "the old device");
    assert_eq!(a.core.sync_status().dead_outbox, 0);
}
