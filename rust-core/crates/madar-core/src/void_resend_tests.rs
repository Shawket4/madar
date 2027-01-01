//! A void that waits in the queue keeps the name it was written with, whatever
//! the app that sends it names a new one by: the server knows a void that comes
//! again by it.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use madar_hub::cloud::act_name;
use madar_hub::{Act, OpBody};
use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, list, server_with};
use crate::giveback_tests::{leg, paid, queued, two_at, void, SALE};
use crate::hub_run_tests::{pass, people_of, put_people};
use crate::hub_send_tests::{of, says, send, Refuses};
use crate::offline_b_tests::seed_methods;
use crate::testkit::{online_core, SeenRequest, Stub, StubResponse, BRANCH, TELLER};
use crate::MadarCore;

/// The server, and whether its answers are lost: it has what was sent, and the
/// till hears nothing.
async fn lossy() -> (Stub, Arc<AtomicBool>) {
    let lost = Arc::new(AtomicBool::new(true));
    let (now, none) = (lost.clone(), Refuses::default());
    let stub = server_with(Arc::default(), move |req| {
        let sends = req.path.starts_with("/sync/hub") || req.path.starts_with("/sync/replay");
        match sends && now.load(Ordering::SeqCst) {
            true => Some(StubResponse::hangup()),
            false => says(req, &none)
                .or_else(|| sends.then(|| StubResponse::json(200, json!({ "status": "voided" })))),
        }
    });
    (stub.await, lost)
}

fn sent_voids(stub: &Stub) -> Vec<Value> {
    let all = stub.requests("/sync/replay");
    let all = all.iter().map(SeenRequest::json);
    all.filter(|e| e["op"] == "void_order").collect()
}

async fn started(stub: &Stub, db: &str) -> Arc<MadarCore> {
    let core = online_core(&stub.base, db).await;
    core.set_manual_scheduling(true);
    core.set_device_branch(BRANCH.into(), Some("Garden".into()))
        .unwrap();
    core
}

/// Written by 0.32.0, which names no void, and by the build before this one,
/// which names it by the sale and the till. Sent once, the answer lost, and the
/// app is updated: each goes out again as it did.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_queued_before_an_update_goes_out_as_it_was() {
    for named in [false, true] {
        let (stub, lost) = lossy().await;
        let file = std::env::temp_dir().join(format!("resend-{}.db", uuid::Uuid::new_v4()));
        let db = file.to_string_lossy().to_string();
        let old = started(&stub, &db).await;
        seed_methods(&old);
        let till = uuid::Uuid::new_v4().to_string();
        let open = crate::till::TillRecord {
            id: till.clone(),
            branch_id: BRANCH.into(),
            teller_id: TELLER.into(),
            teller_name: "Sara".into(),
            opening_cash: 50_000,
            status: "open".into(),
            ..Default::default()
        };
        crate::till::save(&old.store, &open).unwrap();
        paid(&old, &till, &[("Cash", 10_000)], 500);
        let ways = vec![leg("Cash", 10_500)];
        void(&old, &old.new_act(), None, ways).await.unwrap();

        // The row as that app wrote it. The name is spelled out: no change of
        // ours may touch it.
        let device = old.lan_device_id().to_lowercase();
        let name = format!("void:{SALE}:{device}");
        let name = uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, name.as_bytes()).to_string();
        let mut row = old.store.pending().unwrap().into_iter();
        let row = row.rfind(|r| r.op_type == "void_order").unwrap();
        let mut wrote: Value = serde_json::from_str(&row.payload).unwrap();
        let words = wrote.as_object_mut().unwrap();
        words.remove("void_id");
        match named {
            true => drop(words.insert("void_id".into(), json!(name))),
            false => drop(words.remove("amount")),
        }
        let sql = "UPDATE outbox SET payload=?1 WHERE seq=?2";
        {
            // The void sent itself as it was made: that one is not that app's.
            let _pass = old.drain_lock.lock().await;
            old.store
                .with_conn(|c| Ok(c.execute(sql, rusqlite::params![wrote.to_string(), row.seq])?))
                .unwrap();
            stub.seen.lock().unwrap().clear();
        }
        old.store.clear_network_backoff().unwrap();
        let _ = old.drain_outbox().await;
        let first = sent_voids(&stub);
        assert!(!first.is_empty(), "sent, and no answer");
        assert_eq!(queued(&old, "void_order").len(), 1, "so it waits");
        drop(old);

        lost.store(false, Ordering::SeqCst);
        let new = started(&stub, &db).await;
        assert_eq!(new.lan_device_id().to_lowercase(), device);
        new.store.clear_network_backoff().unwrap();
        let _ = new.drain_outbox().await;
        let all = sent_voids(&stub);
        assert_eq!(all.len(), first.len() + 1, "once more");
        for e in &all {
            assert_eq!(e, &all[0], "the same each time");
        }
        let mut said: Vec<&str> = all[0].as_object().unwrap().keys().map(|k| &**k).collect();
        said.sort_unstable();
        let mut knows = vec!["device_id", "op", "order_id", "request", "teller_id"];
        if named {
            assert_eq!(all[0]["void_id"], json!(name));
            assert_eq!(all[0]["request"]["amount"], 10_000);
            knows.extend(["till_id", "void_id"]);
            knows.sort_unstable();
        } else {
            assert!(all[0]["request"].get("amount").is_none());
        }
        assert_eq!(said, knows, "named: {named}");
        assert!(queued(&new, "void_order").is_empty(), "done");
        let ways = vec![leg("Cash", 10_500)];
        assert!(void(&new, &new.new_act(), None, ways).await.is_err());
        drop(new);
        for end in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{db}{end}"));
        }
    }
}

/// The main device allowed it and sent it, and no answer came; then the owner
/// switches the hub off. The queue sends it by the id it was allowed under, as
/// the same act.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_the_hub_allowed_keeps_its_id_when_the_hub_goes_off() {
    let (stub, lost) = lossy().await;
    lost.store(false, Ordering::SeqCst);
    let both = two_at(&stub, &[Act::OpenTill, Act::VoidSale]).await;
    // What came before is with the server: it waits for nothing when it posts
    // the void.
    send(&[&both[0], &both[1]], 8).await;
    lost.store(true, Ordering::SeqCst);
    let a = &*both[usize::from(both[1].hub_status().here)];
    let ways = vec![leg("Cash", 10_500)];
    void(a, &a.new_act(), None, ways).await.unwrap();
    pass(&[&both[0], &both[1]], 1).await;
    let id = a.hub_running().unwrap().with(|r| {
        let mut all = r.node().ledger().ops().filter_map(|op| match &op.body {
            OpBody::SaleVoided { void, .. } => Some(void.to_string()),
            _ => None,
        });
        let id = all.next().unwrap();
        assert!(all.next().is_none(), "one void");
        id
    });
    send(&[a], 6).await;
    let act = act_name(&id, &a.lan_device_id().into()).to_string();
    let pushed = of(&stub, "void_order");
    assert_eq!(pushed.len(), 1, "by the hub, and no answer");
    assert_eq!(pushed[0].act, act);
    assert_eq!(pushed[0].envelope["void_id"], json!(id));
    assert!(sent_voids(&stub).is_empty());

    let key = a.hub_own().unwrap().key().unwrap().public();
    let people = people_of(a);
    bundle(a, Some(list(3, false, &[(a, Some(key))]))).await;
    put_people(a, people);
    assert!(a.hub_running().is_none());
    lost.store(false, Ordering::SeqCst);
    a.store.clear_network_backoff().unwrap();
    let _ = a.drain_outbox().await;
    let sent = sent_voids(&stub);
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["void_id"], json!(id));
    assert_eq!(sent[0]["act"], json!(act));
    // The moment is put right by the seconds this test let pass.
    for word in ["amount", "reason", "note"] {
        let said = &pushed[0].envelope["request"][word];
        assert_eq!(&sent[0]["request"][word], said, "{word}");
    }
    assert!(queued(a, "void_order").is_empty(), "done");
}
