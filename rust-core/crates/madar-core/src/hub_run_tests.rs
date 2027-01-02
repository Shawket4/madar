//! The branch hub running in the core (phase A3): nothing of it where the
//! branch has none; one bill, one payment, with nobody online; a sign-in by
//! another device's word; and money already taken, booked whatever happened.

use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex};

use madar_hub::BillId;
use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, busy_server, list, server, sign_out, till};
use crate::error::CoreError;
use crate::offline_b_tests::seed_methods;
use crate::testkit::{Stub, TELLER};
use crate::{session, MadarCore};

pub(crate) const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
pub(crate) const CARD: &str = "00000000-0000-0000-0000-0000000000e2";

/// Both clocks go on together, and nothing looks at them in between. Moved
/// alone, the one people set is a second ahead of the other at every turn: just
/// what the rules still take for time, or a millisecond more and nobody was
/// silent for that second, by how the two happen to round on this machine.
fn a_second(core: &MadarCore) {
    let both = || {
        core.clock_skew_secs.fetch_add(1, Ordering::Relaxed);
        core.hub.slept_ms.fetch_add(1_000, Ordering::Relaxed);
    };
    match core.hub_running() {
        Some(hub) => hub.with(|_| both()),
        None => both(),
    }
}

/// Time passes on every device, a second at a time.
pub(crate) async fn pass(cores: &[&MadarCore], seconds: i64) {
    for _ in 0..seconds {
        for core in cores {
            a_second(core);
            core.hub_tick();
        }
        // What was said crosses the links meanwhile.
        tokio::time::sleep(std::time::Duration::from_millis(15)).await;
    }
}

/// A shop with its hub on: the devices named, linked with each other.
pub(crate) async fn shop(stub: &Stub, n: usize) -> Vec<Arc<MadarCore>> {
    let cores = unlinked_shop(stub, n).await;
    link(&cores.iter().map(|c| &**c).collect::<Vec<_>>()).await;
    cores
}

/// The same, before any device heard where the others are.
pub(crate) async fn unlinked_shop(stub: &Stub, n: usize) -> Vec<Arc<MadarCore>> {
    let mut cores = Vec::new();
    let mut keys = Vec::new();
    for _ in 0..n {
        let core = till(stub).await;
        core.set_manual_scheduling(true);
        // The stub's answers say no time.
        core.api.clock_as_it_is();
        seed_methods(&core);
        bundle(&core, Some(list(1, false, &[(&core, None)]))).await;
        core.hub_unlock(core.hub_new_secret().unwrap())
            .await
            .unwrap();
        keys.push(core.hub_own().unwrap().key().unwrap().public());
        cores.push(core);
    }
    let all: Vec<_> = cores
        .iter()
        .zip(&keys)
        .map(|(c, k)| (&**c, Some(*k)))
        .collect();
    for core in &cores {
        // The bundle the stub serves names nobody: keep the test's people.
        let people = people_of(core);
        bundle(core, Some(list(2, true, &all))).await;
        put_people(core, people);
        // Only now is it whole.
        core.hub_run_sync();
    }
    cores
}

/// Every device hears where the others are, and links with them.
pub(crate) async fn link(cores: &[&MadarCore]) {
    for a in cores {
        for b in cores {
            if a.lan_device_id() != b.lan_device_id() {
                a.hub_heard(&b.lan_device_id(), "127.0.0.1", b.hub_link_port());
            }
        }
    }
    let others = cores.len().saturating_sub(1);
    for _ in 0..200 {
        if cores.iter().all(|c| c.hub_setup().links as usize == others) {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
}

/// The offline list of [`crate::testkit::offline_core`]: Sara, PIN 1234.
pub(crate) fn pin_hash(pin: &str) -> String {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let phc = Argon2::default()
        .hash_password(pin.as_bytes(), &salt)
        .unwrap();
    phc.to_string()
}

pub(crate) fn people_of(core: &MadarCore) -> Value {
    let _ = core;
    let phc = pin_hash("1234");
    json!([{ "user_id": TELLER, "name": "Sara", "role": "teller",
             "is_active": true, "offline_pin_hash": phc }])
}

pub(crate) fn put_people(core: &MadarCore, people: Value) {
    let raw = core.store.kv_get(session::BUNDLE_KEY).unwrap().unwrap();
    let mut v: Value = serde_json::from_str(&raw).unwrap();
    v["tellers"] = people;
    core.store
        .kv_put(session::BUNDLE_KEY, &v.to_string())
        .unwrap();
}

pub(crate) async fn fire(core: &MadarCore, price: i64) -> String {
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        price,
    )
    .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id
}

pub(crate) async fn open_till(core: &MadarCore) -> String {
    // On a busy machine the main device is not found within the usual seconds.
    for _ in 0..60 {
        if core.hub_running().is_none() || core.hub_ready() {
            break;
        }
        pass(&[core], 1).await;
    }
    core.open_till(0, None).await.unwrap().till.unwrap().id
}

pub(crate) async fn charge(core: &MadarCore, bill: &str, till: &str) -> Result<(), CoreError> {
    core.hub_charge(bill.into(), till.into(), vec![], None, None, false, false)
        .await
        .map(|_| ())
}

pub(crate) async fn settle(
    core: &MadarCore,
    bill: &str,
    till: &str,
    method: &str,
) -> Result<(), CoreError> {
    core.settle_ticket_split(
        bill.into(),
        till.into(),
        method.into(),
        None,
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
        None,
    )
    .await
    .map(|_| ())
}

pub(crate) fn refusal(r: Result<(), CoreError>) -> (String, String) {
    match r {
        Err(CoreError::Forbidden { resource, action }) => (resource, action),
        other => panic!("{other:?}"),
    }
}

pub(crate) fn state(core: &MadarCore, bill: &str) -> String {
    let bills = core.hub_bills();
    let of = bills.iter().find(|b| b.bill_key == bill);
    of.map_or("free".into(), |b| b.state.clone())
}

pub(crate) fn queued(core: &MadarCore, op_type: &str) -> Vec<Value> {
    let rows = core.store.queued_after(0, 1_000).unwrap();
    rows.iter()
        .filter(|r| r.op_type == op_type)
        .map(|r| core.replay_envelope(r).ok().unwrap().0)
        .collect()
}

/// With no hub a day of the till leaves nothing of the hub's behind: no
/// table, no key, no word in an envelope; and the hub's calls do nothing.
#[tokio::test(flavor = "multi_thread")]
async fn where_there_is_no_hub_nothing_of_it_exists() {
    let stub = busy_server().await;
    let core = till(&stub).await;
    core.set_manual_scheduling(true);
    seed_methods(&core);
    let t = open_till(&core).await;
    let bill = fire(&core, 5_000).await;
    charge(&core, &bill, &t).await.unwrap();
    core.hub_card_started(bill.clone()).unwrap();
    core.hub_let_go(bill.clone(), false).unwrap();
    assert_eq!(core.hub_status(), Default::default());
    assert!(core.hub_bills().is_empty());
    assert!(core.hub_unfinished().is_empty());
    core.hub_finish("refund:1".into(), true).unwrap();
    assert!(core.hub_still_mine(bill.clone()));
    assert_eq!(core.hub_ran_out(bill.clone()), None);
    core.hub_took_it(bill.clone()).unwrap();
    assert_eq!(core.hub_starting_seconds(), None);
    settle(&core, &bill, &t, CASH).await.unwrap();
    let paid = queued(&core, "settle_open_ticket");
    assert_eq!(paid.len(), 1);
    assert!(paid[0]["request"].get("card_reference").is_none());
    core.close_till(5_700, None, vec![]).await.unwrap();
    for op in ["open_till", "settle_open_ticket", "close_till"] {
        for sent in queued(&core, op) {
            for new in ["act", "past_hub", "payment_id"] {
                assert!(sent.get(new).is_none(), "{op}: {new}");
            }
        }
    }
    core.hub_tick();
    core.hub_follow();
    assert!(core.hub_running().is_none());
    assert!(core.store.kv_list_prefix("hub:").unwrap().is_empty());
    let tables: i64 = core
        .store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT count(*) FROM sqlite_master WHERE name LIKE 'hub_%'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert_eq!(tables, 0);
    // Closing someone else's till is still the server's alone.
    let closed = core.force_close_till(t, "left".into()).await;
    assert!(matches!(closed, Err(CoreError::Offline { .. })));
    assert!(queued(&core, "force_close_till").is_empty());
}

/// One till, no internet: it waits 15 s for others, then charges alone.
#[tokio::test(flavor = "multi_thread")]
async fn a_lone_till_waits_then_charges_and_the_bill_is_paid_once() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 1).await;
    assert!(a
        .hub_starting_seconds()
        .is_some_and(|s| (1..=15).contains(&s)));
    let (code, words) = refusal(a.open_till(0, None).await.map(|_| ()));
    assert_eq!(code, "HUB_NOT_READY");
    assert!(!words.is_empty());
    // Orders never wait.
    let bill = fire(a, 5_000).await;
    pass(&[a], 25).await;
    assert_eq!(a.hub_starting_seconds(), None);
    let status = a.hub_status();
    assert!(status.is_on && status.here && status.ready);

    let t = open_till(a).await;
    charge(a, &bill, &t).await.unwrap();
    assert_eq!(state(a, &bill), "being_paid");
    assert!(a.hub_bills()[0].here);
    a.hub_let_go(bill.clone(), false).unwrap();
    assert_eq!(state(a, &bill), "free");

    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    let hub = a.hub_running().unwrap();
    hub.with(|r| {
        let b = r.node().state().bill(&BillId::new(bill.as_str())).unwrap();
        assert_eq!(b.payments.len(), 1);
        assert_eq!(b.paid, b.total);
        assert!(!b.is_open());
    });
    a.close_till(5_700, None, vec![]).await.unwrap();
    assert!(a.store.kv_list_prefix("hub:taking:").unwrap().is_empty());
    assert!(a.store.kv_list_prefix("hub:facts:").unwrap().is_empty());
}

/// Two tills, one bill: the second hears where it is being paid, and gets it
/// when the first lets go.
#[tokio::test(flavor = "multi_thread")]
async fn two_tills_never_charge_one_bill() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    let both = [a, b];
    pass(&both, 25).await;
    assert_eq!(a.hub_status().here, !b.hub_status().here, "one main device");
    // The same person cannot have a till on each.
    let t = open_till(a).await;
    pass(&both, 1).await;
    assert_eq!(
        refusal(b.open_till(0, None).await.map(|_| ())).0,
        "HUB_TILL_OPEN"
    );
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    pass(&both, 2).await;
    assert_eq!(state(b, &bill), "being_paid");
    let seen = b.hub_bills().remove(0);
    assert!(!seen.here && seen.words.contains("Till"), "{}", seen.words);
    a.hub_let_go(bill.clone(), false).unwrap();
    pass(&both, 2).await;
    assert_eq!(state(b, &bill), "free");
}

/// The main device dies with a bill on the floor. The other till is the main
/// device in about 20 s with nothing lost, charges that bill, and when the old
/// one comes back it follows: one main device, and the bill is paid once.
#[tokio::test(flavor = "multi_thread")]
async fn a_dead_main_device_is_replaced_and_comes_back_as_a_follower() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let both = [&*shop[0], &*shop[1]];
    pass(&both, 25).await;
    let (old, new) = if both[0].hub_status().here {
        (both[0], both[1])
    } else {
        (both[1], both[0])
    };
    let t = open_till(new).await;
    let bill = fire(old, 5_000).await;
    pass(&both, 2).await;
    old.hub_links_stop();
    old.hub_run_drop();

    // Within 30 s of the last word from it: 12 s of silence, then the rest.
    let mut took = 0;
    while !(new.hub_status().here && new.hub_status().ready) {
        pass(&[new], 1).await;
        took += 1;
        assert!(took <= 30, "{:?}", new.hub_status());
    }
    // The bill fired on the dead one is here, and charged here.
    let seen = new.hub_running().unwrap().with(|r| {
        let b = r.node().state().bill(&BillId::new(bill.as_str())).cloned();
        b.is_some_and(|b| b.is_open())
    });
    assert!(seen, "the bill came over");
    // It may have taken the money before it died: one more tap, once.
    assert_eq!(refusal(charge(new, &bill, &t).await).0, "HUB_CHECK_FIRST");
    new.hub_charge(bill.clone(), t.clone(), vec![], None, None, false, true)
        .await
        .unwrap();
    settle(new, &bill, &t, CASH).await.unwrap();

    // The old one is back, with its own log from before.
    old.hub_in_front(true).await;
    link(&both).await;
    pass(&both, 25).await;
    assert!(new.hub_status().here && !old.hub_status().here);
    for core in both {
        core.hub_running().unwrap().with(|r| {
            let b = r.node().state().bill(&BillId::new(bill.as_str())).unwrap();
            assert_eq!(b.payments.len(), 1);
            assert!(!b.is_open());
        });
    }
    let sent = queued(old, "settle_open_ticket").len() + queued(new, "settle_open_ticket").len();
    assert_eq!(sent, 1);
}

/// A phone holds no PINs: it signs in by the main device's word, and a wrong
/// PIN there is wrong here.
#[tokio::test(flavor = "multi_thread")]
async fn a_phone_signs_in_by_the_main_devices_word() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let both = [&*shop[0], &*shop[1]];
    pass(&both, 25).await;
    let b = both[usize::from(both[0].hub_status().here)];
    sign_out(b);
    let mut nameless = people_of(b);
    nameless[0]["offline_pin_hash"] = Value::Null;
    put_people(b, nameless);
    let try_pin = |pin: &str| session::LoginRequest {
        mode: session::LoginMode::Pin,
        name: None,
        pin: Some(pin.into()),
        branch_id: Some(crate::testkit::BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    };
    let wrong = b.hub_sign_in(&try_pin("9999")).await;
    assert!(matches!(
        wrong,
        Some(Err(CoreError::Unauthenticated { .. }))
    ));
    crate::offline_pin::cleared(&b.store);
    let right = b.hub_sign_in(&try_pin("1234")).await.unwrap().unwrap();
    assert_eq!(right.user_id, TELLER);
    assert!(b.current_session().is_some());
    // Known to the shop under that sign-in: it may open a till at once.
    open_till(b).await;
}

/// The till took the card and died. A manager looks at the machine and marks
/// it paid, with the machine's own number and never without one.
#[tokio::test(flavor = "multi_thread")]
async fn a_dead_tills_card_payment_needs_the_machines_number() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    a.hub_card_started(bill.clone()).unwrap();
    assert_eq!(
        refusal(a.hub_let_go(bill.clone(), false)).0,
        "HUB_CARD_STARTED"
    );
    pass(&[a, b], 2).await;
    a.hub_links_stop();
    a.hub_run_drop();
    pass(&[b], 60).await;
    assert_eq!(state(b, &bill), "payment_unknown");
    let seen = b.hub_bills().remove(0);
    assert_eq!(seen.way_out.as_deref(), Some("check_machine"));

    // Sara may not alone; as a manager would, her rights say so.
    let hub = b.hub_running().unwrap();
    let mark = |number: Option<&str>| {
        b.hub_resolve_payment(bill.clone(), CARD.into(), number.map(Into::into), None)
    };
    assert_eq!(refusal(mark(Some("0042")).await).0, "approval");
    b.hub.running.stop_reading_people();
    let mut people = b.hub_people();
    let who = people
        .people
        .get_mut(&madar_hub::PersonId::new(TELLER))
        .unwrap();
    who.may.insert(madar_hub::Act::ResolvePayment);
    people.version += 1;
    hub.with(|r| r.set_people(people));
    assert_eq!(refusal(mark(Some("  ")).await).0, "HUB_REFERENCE");
    mark(Some(" 0042 ")).await.unwrap();
    assert_eq!(state(b, &bill), "free");
    let sent = queued(b, "settle_open_ticket");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["request"]["card_reference"], "0042");
    assert_eq!(sent[0]["request"]["till_id"], t);
    hub.with(|r| {
        let b = r.node().state().bill(&BillId::new(bill.as_str())).unwrap();
        assert_eq!(b.payments.len(), 1);
        assert!(!b.is_open());
    });
}

/// The claim was let go by someone else while the cash was in the cashier's
/// hand: the settle is booked, at what was taken.
#[tokio::test(flavor = "multi_thread")]
async fn money_in_hand_is_booked_though_the_claim_is_gone() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    let hub = a.hub_running().unwrap();
    hub.let_go(
        &BillId::new(bill.as_str()),
        madar_hub::ReleaseReason::Cancelled,
    )
    .unwrap();
    assert!(hub.held(&BillId::new(bill.as_str())).is_none());
    settle(a, &bill, &t, CASH).await.unwrap();
    assert_eq!(queued(a, "settle_open_ticket").len(), 1);
    assert!(a.store.kv_list_prefix("hub:taking:").unwrap().is_empty());
}

/// Switched off: the till goes on by itself, and what it queued is the queue
/// it always was.
#[tokio::test(flavor = "multi_thread")]
async fn switched_off_the_till_works_as_before() {
    let stub = server(Arc::new(Mutex::new(None))).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(a);
    bundle(a, Some(list(3, false, &[(a, Some(key))]))).await;
    put_people(a, people);
    assert!(a.hub_running().is_none());
    assert_eq!(a.hub_status(), Default::default());
    assert!(a.hub_bills().is_empty());
    settle(a, &bill, &t, CASH).await.unwrap();
    a.close_till(5_700, None, vec![]).await.unwrap();
    assert_eq!(queued(a, "settle_open_ticket").len(), 1);
}

/// A drawer someone walked away from is closed with no internet, through the
/// queue, by someone who may.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_is_closed_for_someone_else_with_no_internet() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let refused = a.force_close_till(t.clone(), "left".into()).await;
    assert_eq!(refusal(refused).0, "approval");
    a.hub.running.stop_reading_people();
    let mut people = a.hub_people();
    let who = people
        .people
        .get_mut(&madar_hub::PersonId::new(TELLER))
        .unwrap();
    who.may.insert(madar_hub::Act::ForceCloseTill);
    people.version += 1;
    a.hub_running().unwrap().with(|r| r.set_people(people));
    a.force_close_till(t.clone(), "left".into()).await.unwrap();
    let sent = queued(a, "force_close_till");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["till_id"], t);
    assert_eq!(sent[0]["request"]["reason"], "left");
    let op: madar_sync::replay::ReplayOp = serde_json::from_value(sent[0].clone()).unwrap();
    assert_eq!(op.op(), "force_close_till");
}

/// A bill the server has and no device here sent: brought in whole, a line
/// voided before counts for nothing, and a line goes by its round and place.
#[test]
fn a_servers_bill_is_read_by_the_shops_own_names() {
    let (r1, r2) = (uuid::Uuid::from_u128(1), uuid::Uuid::from_u128(2));
    let row = json!({
        "id": "srv", "status": "open", "client_key": "KEY", "table_id": "T1",
        "rounds": [ { "id": "x", "number": 1, "client_key": r1.to_string() },
                    { "id": r2.to_string(), "number": 2 } ],
        "items": [
            { "id": "i1", "round_number": 1, "line_no": 0, "line_total": 500, "voided": true },
            { "id": "i2", "round_number": 1, "line_no": 1, "line_total": 700 },
            { "id": "i3", "round_number": 2, "line_no": 0, "line_total": 900 } ]
    });
    let brought = super::hub_run::brought_from(&row, BillId::new("key")).unwrap();
    assert_eq!(
        brought.rounds,
        vec![(r1, vec![(0, 1), (700, 1)]), (r2, vec![(900, 1)])]
    );
    let lines = madar_hub::ops::round_lines(r1, &[(500, 1), (700, 1)]);
    assert_eq!(
        super::hub_run::line_of(&row, "i2").as_ref(),
        Some(&lines[1].line)
    );
    assert_eq!(super::hub_run::line_of(&row, "none"), None);
    let mut paid = row;
    paid["status"] = "settled".into();
    assert!(super::hub_run::brought_from(&paid, BillId::new("key")).is_none());
}

/// Letting go of a dead till's bill: nobody can know what it took last, so the
/// question says to look at its card machine and its cash first.
#[test]
fn letting_a_bill_go_asks_to_look_at_the_card_machine_first() {
    for (lang, machine, maybe, cash) in [
        ("en", "card machine", "may have taken", "cash"),
        ("ar", "ماكينة الكارت", "ممكن يكون أخد", "كاش"),
    ] {
        let words = crate::i18n::tr(lang, "hub.free_it_hint");
        for part in [machine, maybe, cash] {
            assert!(words.contains(part), "{lang}: {part} not in {words}");
        }
    }
}

/// What the app shows of its only bill: looked for by the id the bill has on the
/// floor, or by the shop's own key where that is the id.
async fn on_the_floor(core: &MadarCore) -> (String, Option<crate::hub_run::HubBillView>) {
    let floor = core.list_open_tickets().await.unwrap();
    assert_eq!(floor.len(), 1, "one bill");
    let id = floor[0].id.clone();
    let mut bills = core.hub_bills().into_iter();
    let seen = bills.find(|b| b.ticket_id == id || b.bill_key == id);
    (id, seen)
}

/// The server has the bill under an id of its own, and this device hears it from
/// the feed alone: its sends are done by the main device's word.
fn landed(core: &MadarCore, bill: &str, id: &str) {
    for row in core.store.pending().unwrap() {
        core.store.mark_booked(row.seq).unwrap();
    }
    let at = "2026-12-29T01:00:00Z";
    let round = core.hub_running().unwrap().with(|r| {
        let bill = r.node().state().bill(&BillId::new(bill)).unwrap();
        bill.rounds.first().unwrap().to_string()
    });
    let theirs = json!({ "id": id, "client_key": bill, "branch_id": crate::testkit::BRANCH,
        "status": "open", "subtotal": 5_000, "opened_at": at, "opened_by": TELLER,
        "rounds": [{ "id": round, "number": 1, "client_key": round, "fired_at": at }],
        "items": [{ "id": uuid::Uuid::from_u128(1), "line": { "name": "Latte", "qty": 1 },
                    "round_number": 1, "round_fired_at": at, "line_no": 0,
                    "line_total": 5_000, "voided": false }] });
    crate::hub_ask_tests::row(core, "open_ticket", id, &theirs);
}

/// The till that charges a bill dies. The other one shows who was charging it
/// and a manager's way on, by whatever id its floor has the bill: the server's,
/// whichever device opened it, and the shop's own where the server never saw it.
/// Was the dead one the main device, nobody heard its last: still to be checked
/// before the next charge. That is a written rule (madar-hub, `reconcile`).
/// Was it not, the bill is free at once: this only pins what happens today, it
/// is no written rule.
#[tokio::test(flavor = "multi_thread")]
async fn a_dead_tills_bill_is_let_go_from_the_screen() {
    let (never, before, after) = (0, 1, 2);
    for (by_b, feed, main_dies) in [
        (false, before, true),
        (true, before, true),
        (false, after, true),
        (true, after, true),
        (false, never, true),
        (true, never, true),
        (false, before, false),
        (true, after, false),
        (true, never, false),
    ] {
        let what = format!("opened by the one that is left: {by_b}, feed {feed}, main {main_dies}");
        let stub = server(Arc::default()).await;
        let shop = shop(&stub, 2).await;
        pass(&[&*shop[0], &*shop[1]], 25).await;
        let first = usize::from(shop[0].hub_status().here != main_dies);
        let (a, b) = (&*shop[first], &*shop[1 - first]);
        assert_eq!(a.hub_status().here, main_dies, "{what}");
        let t = open_till(a).await;
        let bill = fire(if by_b { b } else { a }, 5_000).await;
        pass(&[a, b], 2).await;
        let id = uuid::Uuid::new_v4().to_string();
        if feed == before {
            landed(a, &bill, &id);
            landed(b, &bill, &id);
        }
        let (at_a, free) = on_the_floor(a).await;
        assert_eq!(free, None, "{what}: nobody charges it");
        charge(a, &at_a, &t).await.unwrap();
        pass(&[a, b], 2).await;
        for (core, here) in [(a, true), (b, false)] {
            let (_, seen) = on_the_floor(core).await;
            let seen = seen.unwrap_or_else(|| panic!("{what}: nothing on the floor"));
            assert_eq!((seen.state.as_str(), seen.here), ("being_paid", here));
        }
        a.hub_links_stop();
        a.hub_run_drop();
        pass(&[b], 60).await;
        if feed == after {
            let (_, seen) = on_the_floor(b).await;
            let way = seen.and_then(|s| s.way_out);
            assert_eq!(way.as_deref(), Some("release"), "{what}: not heard yet");
            landed(b, &bill, &id);
        }
        let (at_b, seen) = on_the_floor(b).await;
        assert_eq!(at_b, if feed == never { bill.clone() } else { id }, "{what}");
        let seen = seen.unwrap_or_else(|| panic!("{what}: no way on"));
        assert_eq!(seen.way_out.as_deref(), Some("release"), "{what}");

        // A manager lets it go, and it is charged once.
        b.hub.running.stop_reading_people();
        let mut people = b.hub_people();
        let who = people.people.get_mut(&madar_hub::PersonId::new(TELLER));
        who.unwrap().may.insert(madar_hub::Act::ReleaseClaim);
        people.version += 1;
        b.hub_running().unwrap().with(|r| r.set_people(people));
        b.hub_release_bill(at_b.clone(), None).await.unwrap();
        let (_, seen) = on_the_floor(b).await;
        if main_dies {
            assert_eq!(seen.unwrap().state, "check_first", "{what}");
            let refused = refusal(charge(b, &at_b, &t).await);
            assert_eq!(refused.0, "HUB_CHECK_FIRST", "{what}");
            b.hub_charge(at_b.clone(), t.clone(), vec![], None, None, false, true)
                .await
                .unwrap();
        } else {
            assert_eq!(seen, None, "{what}: free again");
            charge(b, &at_b, &t).await.unwrap();
        }
        settle(b, &at_b, &t, CASH).await.unwrap();
        b.hub_running().unwrap().with(|r| {
            let bill = r.node().state().bill(&BillId::new(bill.as_str())).unwrap();
            assert_eq!((bill.payments.len(), bill.is_open()), (1, false), "{what}");
        });
        assert!(b.hub_bills().is_empty(), "{what}");
    }
}
