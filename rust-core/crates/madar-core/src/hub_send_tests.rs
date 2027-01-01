//! Who sends the shop's work where the branch has a hub (phase A4): its main
//! device, once, with nobody signed in too; what the server says of an act
//! reaches the device it was done on; and with no hub, or once it is switched
//! off, the queue sends as it always did.

use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use madar_hub::cloud::{HubAct, HubOpResult, HubOutcome, HubPush, HubPushAnswer, VERSION};
use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, busy_server, list, server, server_with, sign_out, till};
use crate::hub_ask_tests::may;
use crate::hub_run_tests::{
    charge, fire, open_till, pass, people_of, put_people, settle, shop, CASH,
};
use crate::offline_b_tests::seed_methods;
use crate::testkit::{SeenRequest, Stub, StubResponse, TELLER};
use crate::MadarCore;

/// What the server says of the acts of an op, by its name: a status and a code.
/// Every other act, and every operation, is kept.
pub(crate) type Refuses = Arc<Mutex<BTreeMap<&'static str, (u16, &'static str)>>>;

pub(crate) fn says(req: &SeenRequest, refuses: &Refuses) -> Option<StubResponse> {
    if req.path.starts_with("/devices/me/hub-session") {
        let session = json!({ "token": "hub-token", "expires_at": "2030-01-01T00:00:00Z" });
        return Some(StubResponse::json(200, session));
    }
    if !req.path.starts_with("/sync/hub") {
        return None;
    }
    let push: HubPush = serde_json::from_value(req.json()).unwrap();
    let refuses = refuses.lock().unwrap();
    let results = push.ops.iter().map(|op| {
        let act = HubAct::of(&op.body);
        let named = act.as_ref().and_then(|a| a.envelope["op"].as_str());
        let no = named.and_then(|op| refuses.get(op));
        HubOpResult {
            op: op.id(),
            outcome: match no {
                Some(_) => HubOutcome::Refused,
                None => HubOutcome::Kept,
            },
            status: no.map(|n| n.0),
            code: no.map(|n| n.1.to_string()),
            body: None,
            sync_seq: None,
        }
    });
    let answer = HubPushAnswer {
        v: VERSION,
        newest: None,
        results: results.collect(),
        sync_seq: Some(7),
    };
    Some(StubResponse::json(
        200,
        serde_json::to_value(answer).unwrap(),
    ))
}

pub(crate) async fn shop_server(refuses: &Refuses) -> Stub {
    let refuses = refuses.clone();
    server_with(Arc::default(), move |req| says(req, &refuses)).await
}

/// Time passes, and every device's pump makes its passes.
pub(crate) async fn send(cores: &[&MadarCore], seconds: i64) {
    for _ in 0..seconds {
        pass(cores, 1).await;
        for core in cores {
            let _ = core.drain_outbox().await;
        }
    }
}

/// The acts the server was handed, by the name of their op, each once.
fn acts(stub: &Stub) -> Vec<HubAct> {
    let mut seen = BTreeMap::new();
    for req in stub.requests("/sync/hub") {
        let push: HubPush = serde_json::from_value(req.json()).unwrap();
        for act in push.ops.iter().filter_map(|op| HubAct::of(&op.body)) {
            seen.insert(act.key(), act);
        }
    }
    seen.into_values().collect()
}

pub(crate) fn of(stub: &Stub, op: &str) -> Vec<HubAct> {
    let all = acts(stub).into_iter();
    all.filter(|a| a.envelope["op"] == op).collect()
}

/// Rows of `core` still in its queue, whatever they wait for.
pub(crate) fn waiting(core: &MadarCore) -> Vec<String> {
    let rows = core.store.pending().unwrap();
    rows.into_iter().map(|r| r.op_type).collect()
}

#[tokio::test(flavor = "multi_thread")]
async fn with_no_hub_every_row_goes_as_it_always_did() {
    let stub = busy_server().await;
    let core = till(&stub).await;
    core.set_manual_scheduling(true);
    seed_methods(&core);
    let t = open_till(&core).await;
    let bill = fire(&core, 5_000).await;
    settle(&core, &bill, &t, CASH).await.unwrap();
    let _ = core.drain_outbox().await;
    assert!(!stub.requests("/sync/replay").is_empty());
    assert!(stub.requests("/sync/hub").is_empty());
    assert!(stub.requests("/devices/me/hub-session").is_empty());
    assert!(!core.hub_sending().wants());
    assert!(core.store.kv_list_prefix("hub:").unwrap().is_empty());
}

/// Two tills: what the second did is sent by the first alone, once, and the
/// second's rows are done.
#[tokio::test(flavor = "multi_thread")]
async fn the_main_device_sends_for_everyone_and_nobody_else_does() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let (hub, other) = if a.hub_status().here { (a, b) } else { (b, a) };
    let t = open_till(other).await;
    let bill = fire(other, 5_000).await;
    pass(&[a, b], 2).await;
    charge(other, &bill, &t).await.unwrap();
    settle(other, &bill, &t, CASH).await.unwrap();
    assert!(!waiting(other).is_empty());
    send(&[a, b], 8).await;

    assert!(stub.requests("/sync/replay").is_empty());
    let me = hub.lan_device_id();
    for req in stub.requests("/sync/hub") {
        assert_eq!(req.header("x-madar-device"), Some(me.clone()));
        assert_eq!(req.header("authorization"), Some("Bearer hub-token".into()));
    }
    let paid = of(&stub, "settle_open_ticket");
    assert_eq!(paid.len(), 1);
    assert_eq!(paid[0].device.as_str(), other.lan_device_id());
    assert_eq!(waiting(other), Vec::<String>::new());
    assert_eq!(other.store.dead_count().unwrap(), 0);
}

/// The hub sends with nobody signed in on it, and its queue is not parked.
#[tokio::test(flavor = "multi_thread")]
async fn a_main_device_with_nobody_signed_in_still_sends() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    sign_out(a);
    send(&[a], 6).await;
    assert_eq!(of(&stub, "settle_open_ticket").len(), 1);
    assert_eq!(waiting(a), Vec::<String>::new());
    let parked = &a.auth_paused;
    assert!(!parked.load(std::sync::atomic::Ordering::SeqCst));
}

/// Refused for a right: listed under "needs a manager" like any other, and the
/// manager's word goes as a next try. Kept for the owner: never again.
#[tokio::test(flavor = "multi_thread")]
async fn a_refusal_is_read_where_it_was_done() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let left = open_till(a).await;
    let no = ("force_close_till", (403, "FORBIDDEN"));
    refuses.lock().unwrap().extend([no]);
    may(a, TELLER, &[madar_hub::Act::ForceCloseTill]);
    a.force_close_till(left, "left".into()).await.unwrap();
    send(&[a], 6).await;
    let refused = a.store.refused_ops().unwrap();
    assert_eq!(refused.len(), 1);
    let sent = of(&stub, "force_close_till").len();
    assert_eq!(sent, 1, "not sent again by itself");

    refuses.lock().unwrap().clear();
    let row = &refused[0].0;
    a.store.requeue_refused(row.seq, &row.payload).unwrap();
    send(&[a], 6).await;
    let tries: Vec<u32> = of(&stub, "force_close_till")
        .iter()
        .map(|x| x.again)
        .collect();
    assert_eq!(tries, [0, 1]);
    assert_eq!(waiting(a), Vec::<String>::new());

    let kept = ("settle_open_ticket", (422, "KEPT_FOR_REVIEW"));
    refuses.lock().unwrap().extend([kept]);
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    send(&[a], 6).await;
    assert_eq!(a.store.dead_count().unwrap(), 1);
    a.store.requeue_dead().unwrap();
    send(&[a], 6).await;
    assert_eq!(a.store.dead_count().unwrap(), 1);
    assert_eq!(of(&stub, "settle_open_ticket").len(), 1);
}

/// Nothing is lost when the shop loses its hub in the middle of a day.
#[tokio::test(flavor = "multi_thread")]
async fn switched_off_the_queue_sends_what_is_left() {
    let stub = server(Arc::default()).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    send(&[a], 4).await;
    assert!(
        stub.requests("/sync/replay").is_empty(),
        "the hub's to send"
    );
    assert!(waiting(a).contains(&"settle_open_ticket".to_string()));

    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(a);
    bundle(a, Some(list(3, false, &[(a, Some(key))]))).await;
    put_people(a, people);
    let _ = a.drain_outbox().await;
    let sent: Vec<Value> = stub
        .requests("/sync/replay")
        .iter()
        .map(SeenRequest::json)
        .collect();
    assert!(!sent.is_empty());
}

/// Switched off: what the main device's log has and the server lacks goes for
/// a week, the main device's own words too, with nobody signed in; and once
/// with nothing, so that the owner knows it was heard. Then never again.
#[tokio::test(flavor = "multi_thread")]
async fn after_the_switch_off_the_log_is_brought_to_the_server() {
    // The shop has no internet until its hub is switched off.
    let reached = Arc::new(AtomicBool::new(false));
    let open = reached.clone();
    let stub = server_with(Arc::default(), move |req| {
        let post = req.path.starts_with("/sync/hub");
        if post && !open.load(Ordering::SeqCst) {
            return Some(StubResponse::text(503, ""));
        }
        says(req, &Refuses::default())
    })
    .await;
    let shop = shop(&stub, 2).await;
    let (a, b) = (&*shop[0], &*shop[1]);
    pass(&[a, b], 25).await;
    let t = open_till(a).await;
    let bill = fire(a, 5_000).await;
    charge(a, &bill, &t).await.unwrap();
    settle(a, &bill, &t, CASH).await.unwrap();
    pass(&[a, b], 3).await;
    let keys = [a, b].map(|c| (c, Some(c.hub_own().unwrap().key().unwrap().public())));
    a.hub_links_stop();
    a.hub_run_drop();
    let before = stub.requests("/sync/hub").len();
    reached.store(true, Ordering::SeqCst);

    // Only b is left, and it was not the one that took the money.
    bundle(b, Some(list(3, false, &keys))).await;
    assert!(b.hub_running().is_none());
    sign_out(b);
    for _ in 0..4 {
        let _ = b.drain_outbox().await;
    }
    let sent: Vec<HubPush> = stub
        .requests("/sync/hub")
        .iter()
        .skip(before)
        .map(|r| serde_json::from_value(r.json()).unwrap())
        .collect();
    let paid = sent.iter().flat_map(|p| &p.ops).filter_map(|op| {
        let act = HubAct::of(&op.body)?;
        (act.envelope["op"] == "settle_open_ticket").then_some(act.act)
    });
    assert_eq!(paid.collect::<BTreeSet<_>>().len(), 1);
    let claims = |p: &HubPush| {
        let claim = |op: &madar_hub::Op| matches!(op.body, madar_hub::OpBody::ClaimGranted { .. });
        p.ops.iter().any(claim)
    };
    assert!(sent.iter().any(claims), "the hub's own decisions too");
    let posts = sent.len();
    for _ in 0..4 {
        let _ = b.drain_outbox().await;
    }
    assert_eq!(
        stub.requests("/sync/hub").len(),
        before + posts,
        "said once"
    );
    assert!(b.store.kv_get("hub:after").unwrap().is_none());
}

/// Killed while a refusal is written down: that it was answered is on the disk
/// first, so the person's next try is a new one and is sent.
#[tokio::test(flavor = "multi_thread")]
async fn a_refusal_half_written_does_not_eat_the_next_try() {
    let refuses = Refuses::default();
    let stub = shop_server(&refuses).await;
    let shop = shop(&stub, 1).await;
    let a = &*shop[0];
    pass(&[a], 25).await;
    open_till(a).await;
    let no = ("cash_movement", (403, "FORBIDDEN"));
    refuses.lock().unwrap().extend([no]);
    a.record_cash_movement(-500, "milk".into(), None, None)
        .await
        .unwrap();
    let sql = "CREATE TRIGGER cut BEFORE UPDATE OF status ON outbox WHEN NEW.status = 'dead' \
               BEGIN SELECT RAISE(ABORT, 'cut'); END";
    a.store.with_conn(|c| Ok(c.execute_batch(sql)?)).unwrap();
    send(&[a], 6).await;
    assert!(a.store.refused_ops().unwrap().is_empty());
    let told = a.store.kv_list_prefix(crate::hub_send::K_ANSWERED).unwrap();
    assert_eq!(told.len(), 1);
}
