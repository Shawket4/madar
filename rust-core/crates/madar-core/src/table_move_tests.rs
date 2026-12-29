//! A party moved to another table, and where its bill is when the server says no.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering::SeqCst};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{json, Value};

use crate::testkit::{self, Stub, StubResponse};
use crate::MadarCore;

const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
const T3: &str = "00000000-0000-0000-0000-00000000a003";
const T5: &str = "00000000-0000-0000-0000-00000000b005";
const T7: &str = "00000000-0000-0000-0000-00000000c007";
const BILL: &str = "00000000-0000-0000-0000-0000000000f1";

/// The server: a feed of rows (each with its seq, checksummed as MadarRust
/// does), and a floor that says yes or no to a move.
#[derive(Default)]
struct Server {
    up: AtomicBool,
    seq: AtomicI64,
    rows: Mutex<HashMap<(String, String), (i64, Value)>>,
    /// The move is refused: nobody lands on plates (`TABLE_DIRTY`).
    refuse_move: AtomicBool,
    /// The party has left, or was moved already: nobody is moved.
    move_nobody: AtomicBool,
    /// How long it takes over the move.
    slow_ms: AtomicI64,
}

impl Server {
    fn put(&self, ty: &str, id: &str, row: Value) {
        let seq = self.seq.fetch_add(1, SeqCst) + 1;
        self.rows
            .lock()
            .unwrap()
            .insert((ty.into(), id.into()), (seq, row));
    }

    fn table(&self, id: &str, label: &str, status: &str) {
        self.put(
            "floor_table",
            id,
            json!({ "id": id, "label": label, "seats": 4, "shape": "rect", "status": status }),
        );
    }

    fn bill_on(&self, table: &str) {
        self.put("open_ticket", BILL, json!({
            "id": BILL, "branch_id": testkit::BRANCH, "table_id": table, "status": "open", "ready": true,
            "opened_by": testkit::TELLER, "subtotal": 1000, "opened_at": "2026-12-24T18:05:00+00:00", "items": []
        }));
    }

    fn table_of(&self, id: &str) -> Value {
        self.rows.lock().unwrap()[&("floor_table".to_string(), id.to_string())]
            .1
            .clone()
    }

    fn handle(&self, r: &testkit::SeenRequest) -> Option<StubResponse> {
        if !self.up.load(SeqCst) {
            return Some(StubResponse::hangup());
        }
        if r.path.starts_with("/sync/pull") {
            let body = r.json();
            let since: i64 = r
                .path
                .split("since=")
                .nth(1)
                .and_then(|s| s.split('&').next()?.parse().ok())
                .unwrap_or(0);
            let types: Option<Vec<String>> = serde_json::from_value(body["types"].clone()).ok();
            let rows = self.rows.lock().unwrap();
            let mut changes: Vec<(i64, Value)> = rows
                .iter()
                .filter(|((ty, _), (seq, _))| {
                    *seq > since && types.as_ref().is_none_or(|t| t.contains(ty))
                })
                .map(|((ty, id), (seq, v))| {
                    (
                        *seq,
                        json!({ "seq": seq, "type": ty, "id": id, "op": "upsert", "data": v }),
                    )
                })
                .collect();
            changes.sort_by_key(|c| c.0);
            let sums: serde_json::Map<String, Value> = ["floor_table", "open_ticket", "payment_method"]
                .into_iter()
                .map(|t| {
                    let held: Vec<(String, i64)> =
                        rows.iter().filter(|((ty, _), _)| ty == t).map(|((_, id), (seq, _))| (id.clone(), *seq)).collect();
                    (t.to_string(), json!({ "checksum": crate::sync_pull::checksum_of(&held), "count": held.len() }))
                })
                .collect();
            return Some(StubResponse::json(
                200,
                json!({
                "full": false, "has_more": false, "next": self.seq.load(SeqCst), "server_time": "2026-12-24T19:00:00Z",
                "checksums": sums, "changes": changes.into_iter().map(|c| c.1).collect::<Vec<_>>() }),
            ));
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let env = r.json();
        if env["op"] != "swap_tables" {
            return Some(StubResponse::json(
                200,
                json!({ "id": uuid::Uuid::new_v4().to_string() }),
            ));
        }
        let answer = if self.refuse_move.load(SeqCst) {
            StubResponse::json(
                409,
                json!({ "error": "Table has not been cleared since the last party", "code": "TABLE_DIRTY" }),
            )
        } else if self.move_nobody.load(SeqCst) {
            StubResponse::json(200, json!({ "ok": true, "moved": false }))
        } else {
            self.table(T3, "3", "free");
            self.table(T5, "5", "seated");
            self.bill_on(T5);
            StubResponse::json(200, json!({ "ok": true }))
        };
        Some(answer.after_ms(self.slow_ms.load(SeqCst) as u64))
    }
}

/// A teller at the till: a party with its bill on table 3, table 5 free, all
/// of it read from the server.
async fn shop() -> (Arc<Server>, Stub, Arc<MadarCore>) {
    let server = Arc::new(Server::default());
    server.up.store(true, SeqCst);
    server.seq.store(1, SeqCst);
    server.table(T3, "3", "seated");
    server.table(T5, "5", "free");
    server.table(T7, "7", "free");
    server.bill_on(T3);
    server.put("payment_method", CASH, json!({ "id": CASH, "name": "Cash", "is_cash": true, "is_active": true, "created_at": "2026-01-01T00:00:00Z" }));
    let s = server.clone();
    let stub = Stub::start(move |r| s.handle(r)).await;
    let core = testkit::online_core(&stub.base, "").await;
    crate::offline_b_tests::seed_methods(&core);
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "1",
        )
        .unwrap();
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            "2026-12-24T17:00:00Z",
        )
        .unwrap();
    core.set_online(true);
    core.open_till(0, None).await.unwrap();
    let _ = core.drain_outbox().await;
    core.pull(false).await.unwrap();
    assert_eq!(
        bill_table(&core).await.as_deref(),
        Some(T3),
        "the party's bill is on table 3"
    );
    (server, stub, core)
}

async fn bill_table(core: &MadarCore) -> Option<String> {
    core.list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == BILL)
        .unwrap()
        .table_id
}

fn status(core: &MadarCore, id: &str) -> String {
    core.floor_layout()
        .unwrap()
        .tables
        .into_iter()
        .find(|t| t.id == id)
        .unwrap()
        .status
}

/// The teller moves the party 3 → 5; the server takes a moment, and `meanwhile`
/// happens on the same till before its answer. Returns the move's own answer.
async fn move_while<F: std::future::Future<Output = ()>>(
    server: &Server,
    stub: &Stub,
    core: &Arc<MadarCore>,
    meanwhile: F,
) -> Result<(), crate::CoreError> {
    server.slow_ms.store(4_000, SeqCst);
    let c = core.clone();
    let moving = tokio::spawn(async move { c.swap_tables(T3.into(), T5.into()).await });
    for _ in 0..200 {
        if stub
            .requests("/sync/replay")
            .iter()
            .any(|r| r.json()["op"] == "swap_tables")
        {
            break;
        }
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    meanwhile.await;
    assert!(
        !moving.is_finished(),
        "the server has not answered the move yet"
    );
    moving.await.unwrap()
}

// ── The till works on while a move waits for its answer ─────────────────────

/// Another waiter adds a round to the party's bill while the move waits, and
/// the feed brings that bill (on table 3, where the server has it).
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_bill_refreshed_during_a_refused_move_stays_on_its_table() {
    let (server, stub, core) = shop().await;
    server.refuse_move.store(true, SeqCst);
    let round = async {
        server.bill_on(T3);
        core.pull(false).await.unwrap();
    };
    move_while(&server, &stub, &core, round).await.unwrap_err();
    core.pull(false).await.unwrap();
    assert_eq!(status(&core, T3), "seated", "the party sits at 3");
    assert_eq!(
        bill_table(&core).await.as_deref(),
        Some(T3),
        "and so does its bill"
    );
}

// ── A move made offline ─────────────────────────────────────────────────────

/// The teller moves 3 → 5 with the internet down, then it comes back.
async fn moved_offline(refused: bool) -> (Arc<Server>, Stub, Arc<MadarCore>) {
    let (server, stub, core) = shop().await;
    server.up.store(false, SeqCst);
    core.set_online(false);
    core.swap_tables(T3.into(), T5.into()).await.unwrap();
    assert_eq!(
        bill_table(&core).await.as_deref(),
        Some(T5),
        "offline, the bill goes with its party"
    );
    if refused {
        // Meanwhile a party ate at 5 through another till, and left its plates.
        server.table(T5, "5", "dirty");
        server.refuse_move.store(true, SeqCst);
    }
    server.up.store(true, SeqCst);
    core.set_online(true);
    core.store.clear_network_backoff().unwrap();
    let _ = core.drain_outbox().await;
    core.pull(false).await.unwrap();
    assert!(
        core.store.pending().unwrap().is_empty(),
        "the server has answered the move"
    );
    (server, stub, core)
}

/// the server takes it; floor and bill agree with the server.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_move_made_offline_lands() {
    let (_server, _stub, core) = moved_offline(false).await;
    assert_eq!(
        (status(&core, T3).as_str(), status(&core, T5).as_str()),
        ("free", "seated")
    );
    assert_eq!(bill_table(&core).await.as_deref(), Some(T5));
}

/// The server refuses it: the party and its bill are still at 3.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_move_made_offline_and_refused_leaves_the_bill_on_its_table() {
    let (server, _stub, core) = moved_offline(true).await;
    assert_eq!(server.table_of(T3)["status"], "seated");
    assert_eq!(
        (status(&core, T3).as_str(), status(&core, T5).as_str()),
        ("seated", "dirty"),
        "the floor is the server's again"
    );
    // The teller reads why in the stuck list and throws the move away, and the till syncs again.
    let dead = core
        .list_outbox()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == "swap_tables")
        .unwrap();
    assert_eq!(dead.status, "dead");
    assert!(core.discard_outbox_item(dead.id, None).unwrap());
    core.pull(false).await.unwrap();
    assert_eq!(
        bill_table(&core).await.as_deref(),
        Some(T3),
        "the bill is where its party sits, as the server has it"
    );
}

/// A move made offline says who it was for and when, and a "They left" when it
/// was said: the server moves or frees nobody else. When it moved nobody, the
/// bill is not drawn at the new table.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_move_made_offline_names_its_party() {
    let (server, stub, core) = shop().await;
    server.move_nobody.store(true, SeqCst);
    server.up.store(false, SeqCst);
    core.set_online(false);
    core.swap_tables(T3.into(), T5.into()).await.unwrap();
    core.seat_table(T7.into(), None).await.unwrap();
    core.unseat_table(T7.into()).await.unwrap();
    server.up.store(true, SeqCst);
    core.set_online(true);
    core.store.clear_network_backoff().unwrap();
    let _ = core.drain_outbox().await;
    let sent = |op: &str| {
        stub.requests("/sync/replay")
            .iter()
            .map(|r| r.json())
            .rfind(|e| e["op"] == op)
            .unwrap()["request"]
            .clone()
    };
    let moved = sent("swap_tables");
    assert_eq!(moved["on_a"]["bill"], BILL);
    assert!(moved["on_b"].is_null(), "nobody was at 5");
    assert!(moved["moved_at"].is_string());
    let (sat, left) = (sent("hold_table"), sent("release_table"));
    assert!(sat["seated_at"].as_str().unwrap() <= left["released_at"].as_str().unwrap());
    core.pull(false).await.unwrap();
    assert_eq!(bill_table(&core).await.as_deref(), Some(T3));
}
