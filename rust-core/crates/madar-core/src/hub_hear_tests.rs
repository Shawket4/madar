//! What is done on one device shows on the others where the branch has a hub,
//! with no internet (phase A4); nothing goes by the old relay then; and a copy
//! of somebody else's act is never sent from here.

use std::sync::{Arc, Mutex};

use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, list, server, till};
use crate::hub_run_tests::{
    charge, fire, open_till, pass, people_of, put_people, settle, shop, CASH,
};
use crate::lan::{LanInbound, LanMessage, LanRelay, LanTransport, Peer};
use crate::{lan_kds_read, LanBridge, MadarCore};

fn copies(core: &MadarCore) -> Vec<Value> {
    let rows = core.store.pending().unwrap();
    rows.iter()
        .filter(|r| r.op_type == "lan_mirror")
        .map(|r| serde_json::from_str(&r.payload).unwrap())
        .collect()
}

fn bills(core: &MadarCore) -> Vec<String> {
    let all = core.overlay_bills(&[]).unwrap();
    all.into_iter().map(|b| b.id).collect()
}

/// A round fired on one till is on the other's kitchen screen and among its
/// bills; paid, it is gone from both; and the copy is not sent.
#[tokio::test(flavor = "multi_thread")]
async fn a_round_and_its_payment_show_on_the_other_till_with_no_internet() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    pass(&[a, b], 3).await;
    assert_eq!(bills(b), std::slice::from_ref(&bill));
    assert_eq!(lan_kds_read(&b.store).len(), 1);
    assert_eq!(lan_kds_read(&a.store).len(), 1, "its own board too");
    let _ = b.drain_outbox().await;
    assert!(stub.requests("/sync/replay").is_empty());

    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    pass(&[a, b], 3).await;
    assert!(bills(b).is_empty());
    let paid = |c: &MadarCore| {
        let all = copies(c);
        all.iter()
            .filter(|e| e["op"] == "settle_open_ticket")
            .count()
    };
    assert_eq!(paid(b), 1);
    assert_eq!(paid(a), 0, "its own act needs no copy");
}

/// A phone out of the main device's reach says so of its round, at once and on
/// the bill, and stops saying it when the round arrived. In reach nobody waits
/// for the internet.
#[tokio::test(flavor = "multi_thread")]
async fn a_round_the_main_device_does_not_have_says_so() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    let add = |c: &MadarCore| {
        c.cart_add(
            None,
            uuid::Uuid::new_v4().to_string(),
            "Latte".into(),
            5_000,
        )
        .unwrap();
    };
    // Nobody is the main device yet.
    add(a);
    let from = std::time::Instant::now();
    let fired = a
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    assert!(fired.queued_offline);
    assert!(
        from.elapsed() < std::time::Duration::from_secs(1),
        "it waited"
    );
    let said = a.hub_bills();
    assert_eq!(said.len(), 1);
    assert_eq!(said[0].state, "not_sent");
    assert!(said[0].words.starts_with("Not sent yet."));

    pass(&[a], 25).await;
    assert!(a.hub_bills().is_empty());
    add(a);
    let fired = a
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    assert!(!fired.queued_offline);
}

/// A round that comes after its bill was paid, with no internet: a bill of its
/// own, marked, on both devices, and the cashier can charge it.
#[tokio::test(flavor = "multi_thread")]
async fn a_round_after_the_payment_is_a_bill_the_till_can_charge() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    b.cart_add(None, uuid::Uuid::new_v4().to_string(), "Tea".into(), 2_000)
        .unwrap();
    b.add_ticket_round(None, bill.clone()).await.unwrap();
    pass(&[a, b], 4).await;
    let of = |c: &MadarCore| c.overlay_bills(&[]).unwrap();
    for core in [a, b] {
        let open = of(core);
        assert_eq!(open.len(), 1);
        assert_ne!(open[0].id, bill);
        assert!(open[0].added_after_payment.is_some());
        assert_eq!(open[0].added_after_void, None);
    }
    let late = of(a).remove(0);
    charge(a, &late.id, &t).await.unwrap();
    settle(a, &late.id, &t, CASH).await.unwrap();
    pass(&[a, b], 3).await;
    assert!(of(a).is_empty() && of(b).is_empty());
}

/// The latest tap on a dish stands, whichever way round the taps are heard.
#[tokio::test(flavor = "multi_thread")]
async fn a_late_tap_does_not_undo_a_later_one() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    fire(a, 5_000).await;
    pass(&[a, b], 3).await;
    let dish = lan_kds_read(&b.store)[0].items[0].id.clone();
    a.kds_bump(dish.clone()).await.unwrap();
    pass(&[a, b], 3).await;
    a.kds_unbump(dish.clone()).await.unwrap();
    pass(&[a, b], 3).await;
    let taps: Vec<Value> = copies(b)
        .into_iter()
        .filter(|e| e["item_id"] == dish.as_str())
        .collect();
    assert_eq!(taps.len(), 1);
    assert_eq!(taps[0]["op"], "unbump_kitchen_item");
    assert!(!lan_kds_read(&b.store)[0].items[0].bumped);
}

fn other_till(relay: &LanRelay) {
    relay.add_peer(Peer {
        device_id: "till-9".into(),
        branch_id: crate::testkit::BRANCH.into(),
        role: "teller".into(),
        host: "10.0.0.9".into(),
        port: 1,
        station_id: None,
        open_shift_id: None,
        device_code: None,
        open_tills: vec![],
        last_seen_ms: i64::MAX,
    });
}

/// Every line the old relay puts on the network.
#[derive(Default)]
struct Wire(Mutex<Vec<String>>);
impl LanTransport for Wire {
    fn send(&self, _host: &str, _port: u16, line: String) {
        self.0.lock().unwrap().push(line);
    }
}

fn bridge(core: &Arc<MadarCore>) -> LanBridge {
    LanBridge {
        listener: core.unified_listener.clone(),
        store: core.store.clone(),
        branch_id: core.lan_branch().unwrap(),
        core: Arc::downgrade(core),
    }
}

fn frame(bill: &str) -> LanMessage {
    LanMessage {
        msg_id: uuid::Uuid::new_v4().to_string(),
        topic: "tickets".into(),
        event_type: "ticket.voided".into(),
        data: "{}".into(),
        replay_op: Some(
            json!({ "op": "void_open_ticket", "teller_id": crate::testkit::TELLER,
                    "ticket_id": bill, "request": { "reason": "mistake" } })
            .to_string(),
        ),
        branch_id: crate::testkit::BRANCH.into(),
        hop: 0,
        sender_id: "till-9".into(),
        sent_at_ms: madar_time::wire::unix_millis(madar_time::OffsetDateTime::now_utc()),
    }
}

/// The old relay says nothing and takes nothing once the list says on, and
/// does both again once it says off.
#[tokio::test(flavor = "multi_thread")]
async fn the_old_relay_is_silent_while_the_branch_has_a_hub() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &shop[0];
    let wire = Arc::new(Wire::default());
    let relay = a.lan_start_virtual(wire.clone()).unwrap();
    other_till(&relay);
    pass(&[a], 25).await;
    fire(a, 5_000).await;
    pass(&[a], 1).await;
    assert!(wire.0.lock().unwrap().is_empty());
    bridge(a).on_lan_message(&frame("00000000-0000-0000-0000-00000000aa01"));
    assert!(copies(a).is_empty());
    assert!(bridge(a).lan_digest().is_none());

    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(a);
    bundle(a, Some(list(3, false, &[(a, Some(key))]))).await;
    put_people(a, people);
    fire(a, 5_000).await;
    assert!(!wire.0.lock().unwrap().is_empty());
    bridge(a).on_lan_message(&frame("00000000-0000-0000-0000-00000000aa02"));
    assert_eq!(copies(a).len(), 1);
    assert!(bridge(a).lan_digest().is_some());
}

/// With no hub a frame is taken, copied and offered on as it always was, and
/// nothing is written down about it.
#[tokio::test(flavor = "multi_thread")]
async fn with_no_hub_the_relay_works_as_it_did() {
    let stub = server(Arc::default()).await;
    let a = till(&stub).await;
    put_people(&a, people_of(&a));
    let wire = Arc::new(Wire::default());
    let relay = a.lan_start_virtual(wire.clone()).unwrap();
    other_till(&relay);
    fire(&a, 5_000).await;
    assert!(!wire.0.lock().unwrap().is_empty());
    bridge(&a).on_lan_message(&frame("00000000-0000-0000-0000-00000000aa03"));
    assert_eq!(copies(&a).len(), 1);
    assert!(bridge(&a).lan_digest().is_some());
    assert!(a.store.kv_list_prefix("hub:").unwrap().is_empty());
}
