//! The outbox pump (`pump.rs`), end to end against a stub server.
//!
//! Owner, 2026-12-19: a customer edit on the till's Customers profile read
//! "NOT SYNCED" and the header "1 queued" until someone pressed sync or rang
//! a sale. Root cause: the edit is an FRB `#[frb(sync)]` call, made on the UI
//! thread, which has no tokio runtime, so `send_in_background` never spawned
//! its drain. Nothing else woke one: the drain ran only when someone asked, and
//! an op it could not finish (a blip, a 5xx, a dependency) had no timer.
//!
//! Time here is the pump's hand-moved clock (`MadarCore::pump_manual_clock`):
//! a 15 s retry is a call to `advance`, not 15 s of waiting.

use std::sync::atomic::{AtomicU32, Ordering::SeqCst};
use std::sync::Arc;
use std::time::{Duration, Instant};

use madar_time::ext::*;
use serde_json::json;

use crate::store::NewOutboxOp;
use crate::testkit::{self, SeenRequest, Stub, StubResponse};
use crate::MadarCore;

/// How long a test waits for something that should happen at once.
const SOON: Duration = Duration::from_secs(5);

/// The server's answer to a customer op (an object, as the real one sends).
fn took(r: &SeenRequest) -> StubResponse {
    let b = r.json();
    match b["op"].as_str() {
        Some("update_customer") => StubResponse::json(
            200,
            json!({"id": b["customer_id"], "name": b["request"]["name"]}),
        ),
        _ => StubResponse::json(
            201,
            json!({"id": b["request"]["id"], "name": b["request"]["name"]}),
        ),
    }
}

/// A stub that answers `/sync/replay` with `answer(n, request)`, `n` counting
/// from 0 per replay request.
async fn replay_stub(
    answer: impl Fn(u32, &SeenRequest) -> StubResponse + Send + Sync + 'static,
) -> Stub {
    let n = Arc::new(AtomicU32::new(0));
    Stub::start(move |r| {
        r.path
            .starts_with("/sync/replay")
            .then(|| answer(n.fetch_add(1, SeqCst), r))
    })
    .await
}

fn replays(stub: &Stub) -> Vec<serde_json::Value> {
    stub.requests("/sync/replay")
        .iter()
        .map(SeenRequest::json)
        .collect()
}

/// Wait until `f` holds, or fail after [`SOON`].
async fn eventually(what: &str, f: impl Fn() -> bool) {
    let t0 = Instant::now();
    while !f() {
        assert!(t0.elapsed() < SOON, "never happened: {what}");
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

/// Let the pump run whatever it is going to run.
async fn settle() {
    tokio::time::sleep(Duration::from_millis(150)).await;
}

/// The till's grants for the Customers tab, and a server that takes edits.
fn customers_on(core: &MadarCore) {
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: [
                "payments.take",
                "till.open",
                "customers.view",
                "customers.create",
                "customers.edit",
            ]
            .map(String::from)
            .to_vec(),
            ..Default::default()
        });
    }
    core.store
        .kv_put(
            crate::sync_pull::K_SERVER_FEATURES,
            r#"["update_customer"]"#,
        )
        .unwrap();
}

/// A customer the server already has (a feed row).
fn server_customer(core: &MadarCore, id: &str, name: &str) {
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('customer',?1,?2,5,?3)",
                rusqlite::params![
                    id,
                    testkit::BRANCH,
                    json!({"id": id, "name": name, "phone": null, "phone_key": null,
                           "updated_at": "2026-09-01T08:00:00Z"})
                    .to_string()
                ],
            )?;
            Ok(())
        })
        .unwrap();
}

/// Queue a customer's create straight into the store, the way a path that
/// never calls `send_in_background` would (a LAN backup, a re-arm): only the
/// store's hook can wake the pump for it.
fn queue_create(core: &MadarCore, name: &str) -> (String, i64) {
    let id = uuid::Uuid::new_v4().to_string();
    let seq = core
        .store
        .enqueue(&NewOutboxOp {
            id: format!("customer:{id}"),
            op_type: "create_customer".into(),
            idempotency_key: format!("customer:{id}"),
            payload: json!({"id": id, "name": name, "phone": null, "branch_id": testkit::BRANCH})
                .to_string(),
            event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
            user_id: Some(testkit::TELLER.into()),
            entity_type: Some("customer".into()),
            entity_id: Some(id.clone()),
            ..Default::default()
        })
        .unwrap();
    (id, seq)
}

/// `(attempts, next_attempt_at)` of one op: a failure is recorded, its retry set.
fn retry_of(core: &MadarCore, seq: i64) -> (i64, i64) {
    core.store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT attempts, next_attempt_at FROM outbox WHERE seq=?1",
                [seq],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )?)
        })
        .unwrap()
}

fn status_of(core: &MadarCore, seq: i64) -> String {
    core.store.status_of_seq(seq).unwrap().unwrap_or_default()
}

/// A signed-in till holding a bearer, that has heard from the server (its
/// first connectivity check), with the pump on a hand-moved clock.
async fn online_till(stub: &Stub) -> (Arc<MadarCore>, Arc<crate::pump::ManualClock>) {
    let core = testkit::online_core(&stub.base, "").await;
    let clock = core.pump_manual_clock();
    core.note_connectivity(true);
    (core, clock)
}

// ── The owner's case ─────────────────────────────────────────────────────────

/// The owner's report, reproduced: the edit is made on the UI thread (no tokio
/// runtime, as an FRB `#[frb(sync)]` call), and nothing else happens. Before
/// the pump this sat "1 queued" forever: the stub never saw a request, the op
/// stayed `pending` with no attempt and no error. No deferral was involved;
/// the one pass was never started.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn owner_case_a_customer_edit_made_on_the_ui_thread_reaches_the_server_by_itself() {
    let stub = replay_stub(|_, r| took(r)).await;
    let (core, _clock) = online_till(&stub).await;
    customers_on(&core);
    let omar = uuid::Uuid::new_v4().to_string();
    server_customer(&core, &omar, "Omar");

    let ui = core.clone();
    let id = omar.clone();
    std::thread::spawn(move || {
        assert!(
            tokio::runtime::Handle::try_current().is_err(),
            "the UI thread has no runtime"
        );
        ui.update_customer(id, Some("Omar Khaled".into()), None)
            .unwrap();
    })
    .join()
    .unwrap();

    // No sale, no Sync button, no connectivity check.
    eventually("the edit is sent", || !replays(&stub).is_empty()).await;
    eventually("the edit is acked", || {
        core.store.pending_count().unwrap() == 0
    })
    .await;
    let sent = replays(&stub);
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["op"], "update_customer");
    assert_eq!(sent[0]["request"]["name"], "Omar Khaled");
    assert_eq!(
        core.customer_by_id(omar).unwrap().unwrap().name,
        "Omar Khaled"
    );
}

/// The same edit behind the customer's own create, both made on the UI thread
/// and the create's first send lost to a blip: the chain goes by itself once
/// its retry comes due.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn owner_case_a_new_customer_and_their_edit_go_by_themselves_after_a_blip() {
    let stub = replay_stub(|n, r| {
        if n == 0 {
            StubResponse::hangup()
        } else {
            took(r)
        }
    })
    .await;
    let (core, clock) = online_till(&stub).await;
    customers_on(&core);

    let ui = core.clone();
    let hana = std::thread::spawn(move || {
        let hana = ui.create_customer("Hana".into(), None).unwrap();
        ui.update_customer(hana.id.clone(), Some("Hana Adel".into()), None)
            .unwrap();
        hana.id
    })
    .join()
    .unwrap();

    eventually("the create is tried", || replays(&stub).len() == 1).await;
    eventually("its retry is set", || {
        core.store
            .list_active()
            .unwrap()
            .iter()
            .any(|o| o.op_type == "create_customer" && o.next_attempt_at > 0)
    })
    .await;
    settle().await;
    assert_eq!(replays(&stub).len(), 1, "the edit waits behind its create");
    assert_eq!(core.store.pending_count().unwrap(), 2);

    clock.advance(15_000);
    eventually("both acked", || core.store.pending_count().unwrap() == 0).await;
    let ops: Vec<String> = replays(&stub)
        .iter()
        .map(|b| b["op"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(
        ops,
        ["create_customer", "create_customer", "update_customer"]
    );
    assert_eq!(
        core.customer_by_id(hana).unwrap().unwrap().name,
        "Hana Adel"
    );
}

// ── Wakes ────────────────────────────────────────────────────────────────────

/// Any write into the outbox wakes the pump, whoever wrote it: here a row the
/// store takes with no `send_in_background` at all.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_op_queued_while_online_is_sent_with_no_other_action() {
    let stub = replay_stub(|_, r| took(r)).await;
    let (core, _clock) = online_till(&stub).await;
    let (_, seq) = queue_create(&core, "Mona");
    eventually("acked", || status_of(&core, seq) == "acked").await;
    assert_eq!(replays(&stub).len(), 1);
}

/// A blip reschedules the op 15 s out, uncounted; the pump wakes for that time
/// and not before.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_blip_is_retried_when_its_retry_comes_due() {
    let stub = replay_stub(|n, r| {
        if n == 0 {
            StubResponse::hangup()
        } else {
            took(r)
        }
    })
    .await;
    let (core, clock) = online_till(&stub).await;
    let (_, seq) = queue_create(&core, "Mona");
    eventually("tried once", || replays(&stub).len() == 1).await;
    eventually("its retry is set", || retry_of(&core, seq).1 > 0).await;
    assert_eq!(status_of(&core, seq), "pending");

    clock.advance(14_000);
    settle().await;
    assert_eq!(replays(&stub).len(), 1, "not before its time");

    clock.advance(1_000);
    eventually("retried and acked", || status_of(&core, seq) == "acked").await;
    assert_eq!(replays(&stub).len(), 2);
}

/// A 5xx backs off (2 s and up, counted) and is retried on that schedule.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_server_error_is_retried_on_its_backoff() {
    let stub = replay_stub(|n, r| {
        if n < 2 {
            StubResponse::json(503, json!({"error": "busy"}))
        } else {
            took(r)
        }
    })
    .await;
    let (core, clock) = online_till(&stub).await;
    let (_, seq) = queue_create(&core, "Mona");
    // Wait for the failure to be recorded (its retry is set from the clock
    // as it stands then), not just for the request to land.
    let tried = |n: i64| {
        let core = core.clone();
        move || op_state(&core, "create_customer").1 == n
    };
    eventually("tried once", tried(1)).await;
    // 2 s + jitter (under 1 s), then 4 s + jitter.
    clock.advance(3_000);
    eventually("tried twice", tried(2)).await;
    clock.advance(5_000);
    eventually("acked", || status_of(&core, seq) == "acked").await;
    assert_eq!(replays(&stub).len(), 3);
    let attempts: i64 = core
        .store
        .with_conn(|c| {
            Ok(
                c.query_row("SELECT attempts FROM outbox WHERE seq=?1", [seq], |r| {
                    r.get(0)
                })?,
            )
        })
        .unwrap();
    assert_eq!(attempts, 2, "two counted failures, as before");
}

/// An op waiting on a dependency goes as soon as the dependency is acked, in
/// the same round, even when it sits EARLIER in the queue than what it waits
/// on (an attach re-pointed at a later op): the pump goes round again after
/// any pass that acked something.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_op_waiting_on_a_dependency_goes_as_soon_as_it_is_acked() {
    let gate = Arc::new(AtomicU32::new(0));
    let open = gate.clone();
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let b = r.json();
        // "Later" is refused (5xx) until the test opens the gate.
        if b["request"]["name"] == "Later" && open.load(SeqCst) == 0 {
            return Some(StubResponse::json(503, json!({"error": "busy"})));
        }
        Some(took(r))
    })
    .await;
    let (core, clock) = online_till(&stub).await;
    // Hold the pump off while the pair is wired.
    let (first, later) = core
        .hold_pump_settled(|| {
            let (_, first) = queue_create(&core, "Earlier");
            let (_, later) = queue_create(&core, "Later");
            core.store
                .with_conn(|c| {
                    Ok(c.execute(
                        "UPDATE outbox SET depends_on_seq=?2 WHERE seq=?1",
                        [first, later],
                    )?)
                })
                .unwrap();
            (first, later)
        })
        .await;
    core.wake_pump();
    eventually("the dependency is tried", || replays(&stub).len() == 1).await;
    eventually("its retry is set", || retry_of(&core, later).0 == 1).await;
    settle().await;
    assert_eq!(status_of(&core, first), "pending", "it waits");
    assert_eq!(replays(&stub).len(), 1, "and is not sent");

    gate.store(1, SeqCst);
    clock.advance(3_000);
    eventually("both acked", || status_of(&core, first) == "acked").await;
    assert_eq!(status_of(&core, later), "acked");
    let names: Vec<String> = replays(&stub)
        .iter()
        .map(|b| b["request"]["name"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(names, ["Later", "Later", "Earlier"]);
}

/// Offline the pump sends nothing on its own: not for a queued op, not for a
/// retry coming due. Coming back online flushes the lot.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn offline_nothing_is_tried_and_back_online_everything_goes() {
    let stub = replay_stub(|_, r| took(r)).await;
    // Signed in offline (PIN unlock): online stays false until a check.
    let core = testkit::online_core(&stub.base, "").await;
    let clock = core.pump_manual_clock();
    assert!(!core.current_session().unwrap().online);
    let (_, a) = queue_create(&core, "Mona");
    let (_, b) = queue_create(&core, "Omar");
    core.store
        .mark_retry_no_count(b, clock.now_ms() + 15_000)
        .unwrap();
    settle().await;
    clock.advance(60_000);
    settle().await;
    assert!(replays(&stub).is_empty(), "no request while offline");

    core.note_connectivity(true);
    eventually("flushed", || {
        status_of(&core, a) == "acked" && status_of(&core, b) == "acked"
    })
    .await;
    assert_eq!(replays(&stub).len(), 2);
}

/// A 401 parks the queue: no retry burns anything, whatever the clock says.
/// The sign-in that un-parks it flushes it, with nothing else done.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_401_parks_the_queue_and_the_sign_in_flushes_it() {
    let token_ok = Arc::new(AtomicU32::new(0));
    let ok = token_ok.clone();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/auth/permissions") {
            return Some(StubResponse::json(200, json!({"permissions": []})).on_auth());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        Some(if ok.load(SeqCst) == 0 {
            StubResponse::json(401, json!({"error": "token expired"}))
        } else {
            took(r)
        })
    })
    .await;
    let (core, clock) = online_till(&stub).await;
    let (_, seq) = queue_create(&core, "Mona");
    eventually("refused once", || replays(&stub).len() == 1).await;
    eventually("parked", || {
        core.auth_paused.load(std::sync::atomic::Ordering::Relaxed)
    })
    .await;
    clock.advance(600_000);
    queue_create(&core, "Omar");
    settle().await;
    assert_eq!(replays(&stub).len(), 1, "parked: nothing is tried");

    token_ok.store(1, SeqCst);
    // What a connectivity check does once it can prove the token (a sign-in
    // un-parks the same way, `unpark_outbox`).
    core.unpark_if_token_accepted().await;
    eventually("flushed", || core.store.pending_count().unwrap() == 0).await;
    assert_eq!(status_of(&core, seq), "acked");
    assert_eq!(replays(&stub).len(), 3);
}

// ── A server outage never kills a sale (owner, 2026-12-19) ──────────────────

/// A server that takes what it is sent.
pub(crate) fn takes(body: &serde_json::Value) -> StubResponse {
    let req = &body["request"];
    match body["op"].as_str().unwrap_or("") {
        "open_till" => StubResponse::json(
            201,
            json!({
                "id": req["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
                "teller_name": "Sara", "status": "open", "opening_cash": req["opening_cash"],
                "opened_at": req["opened_at"], "opening_cash_was_edited": false,
                "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0}),
        ),
        "create_order" => StubResponse::json(
            201,
            json!({
                "id": uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, req["idempotency_key"].as_str().unwrap().as_bytes()),
                "branch_id": req["branch_id"], "till_id": req["till_id"], "shift_id": req["till_id"],
                "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": req["order_ref"],
                "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
                "payment_legs": [], "subtotal": req["subtotal"], "tax_amount": req["tax_amount"],
                "total_amount": req["total_amount"], "discount_amount": 0, "discount_value": 0, "delivery_fee": 0,
                "created_at": req["created_at"], "items": []}),
        ),
        _ => StubResponse::json(200, json!({"id": uuid::Uuid::new_v4()})),
    }
}

/// A till whose server answers every replay 503 until `up` is set, and then
/// takes the till's open and its sale.
async fn outage_stub(up: Arc<AtomicU32>) -> Stub {
    Stub::start(move |r| {
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        if up.load(SeqCst) == 0 {
            return Some(StubResponse::json(503, json!({"error": "bad gateway"})));
        }
        Some(takes(&r.json()))
    })
    .await
}

/// `(status, attempts, next_attempt_at)` of the op `op_type`.
fn op_state(core: &MadarCore, op_type: &str) -> (String, i64, i64) {
    core.store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT status, attempts, next_attempt_at FROM outbox WHERE op_type=?1",
                [op_type],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )?)
        })
        .unwrap()
}

/// A till opened and a sale rung during an outage: returns when the outage began.
async fn open_and_sell_in_an_outage(core: &Arc<MadarCore>) -> i64 {
    crate::offline_b_tests::seed_methods(core);
    let t0 = core.pump.clock.now_ms();
    core.open_till(1_000, None).await.unwrap();
    crate::offline_b_tests::ring(core, 700, crate::offline_b_tests::CASH, 700).await;
    eventually("the open is tried", || op_state(core, "open_till").1 == 1).await;
    t0
}

/// Let the pump retry the open each time it comes due, while the outage lasts
/// `minutes` from `t0` (and the op is still queued).
async fn ride_the_outage(
    core: &MadarCore,
    clock: &crate::pump::ManualClock,
    t0: i64,
    minutes: i64,
) {
    // Settled = the retry recorded (`attempts` moved) or the op gone from the
    // queue; `inflight` is a send still on the wire.
    let over = |s: &str| matches!(s, "dead" | "acked");
    loop {
        let (status, attempts, next) = op_state(core, "open_till");
        if over(&status) || next > t0 + minutes * 60_000 {
            return;
        }
        clock.advance((next - clock.now_ms()).max(0));
        eventually("the retry ran", || {
            let (s, a, _) = op_state(core, "open_till");
            over(&s) || a > attempts
        })
        .await;
    }
}

/// A 10-minute 5xx outage (a slow deploy, the proxy's 502s): 8 tries and more
/// fail, and nothing dead-letters. The server comes back and the open and the
/// sale go, with nothing else done.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_ten_minute_server_outage_kills_no_sale_and_then_it_flushes() {
    let up = Arc::new(AtomicU32::new(0));
    let stub = outage_stub(up.clone()).await;
    let (core, clock) = online_till(&stub).await;
    let t0 = open_and_sell_in_an_outage(&core).await;
    ride_the_outage(&core, &clock, t0, 10).await;

    let (status, attempts, _) = op_state(&core, "open_till");
    assert_eq!(status, "pending", "ten minutes of 5xx kill nothing");
    assert!(
        attempts >= 8,
        "the old count alone would have killed it: {attempts}"
    );
    assert_eq!(
        op_state(&core, "create_order").0,
        "pending",
        "the sale waits"
    );
    assert_eq!(core.store.dead_count().unwrap(), 0);

    up.store(1, SeqCst);
    let (_, _, next) = op_state(&core, "open_till");
    clock.advance(next - clock.now_ms());
    eventually("the open and the sale are taken", || {
        core.store.pending_count().unwrap() == 0
    })
    .await;
    assert_eq!(core.store.dead_count().unwrap(), 0);
    assert!(replays(&stub).iter().any(|b| b["op"] == "create_order"));
}

/// Past 15 minutes of 5xx without a break, the op dead-letters as before
/// (retryable from Sync): at the deadline, not later and not before. The sale
/// behind its till's open is held, never cascaded dead.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_sixteen_minute_server_outage_dead_letters_at_fifteen() {
    let up = Arc::new(AtomicU32::new(0));
    let stub = outage_stub(up).await;
    let (core, clock) = online_till(&stub).await;
    let t0 = open_and_sell_in_an_outage(&core).await;
    ride_the_outage(&core, &clock, t0, 14).await;
    assert_eq!(op_state(&core, "open_till").0, "pending", "alive at 14 min");

    ride_the_outage(&core, &clock, t0, 16).await;
    let (status, attempts, _) = op_state(&core, "open_till");
    assert_eq!(status, "dead", "past 15 minutes it dead-letters");
    assert!(attempts >= 8);
    let dead_at = clock.now_ms() - t0;
    assert!(
        (15 * 60_000..15 * 60_000 + 5_000).contains(&dead_at),
        "at the deadline: {dead_at} ms"
    );
    assert_eq!(
        op_state(&core, "create_order").0,
        "pending",
        "the sale is held behind it, not killed"
    );
}

// ── Dawam with the pump live (the staff app, and a till's Dawam) ────────────

/// The staff server: Sara (token `t1`) or, once `omar` is set, Omar (`t2`);
/// `up` false drops every request; `fail_5xx` answers punches 503.
#[derive(Default)]
struct StaffNet {
    up: std::sync::atomic::AtomicBool,
    omar: std::sync::atomic::AtomicBool,
    fail_5xx: std::sync::atomic::AtomicBool,
}

impl StaffNet {
    fn new() -> Arc<StaffNet> {
        let net = StaffNet::default();
        net.up.store(true, SeqCst);
        Arc::new(net)
    }
}

const OMAR: &str = "00000000-0000-0000-0000-0000000000e2";

async fn staff_stub(net: Arc<StaffNet>) -> Stub {
    use crate::staff::session_tests::{later, session, EMP, ORG};
    let exp = later();
    Stub::start(move |r| {
        if !net.up.load(SeqCst) {
            return Some(StubResponse::hangup());
        }
        let as_omar = r.header("authorization").as_deref() == Some("Bearer t2");
        let path = r.path.split('?').next().unwrap_or_default();
        Some(match path {
            "/auth/staff/otp/verify" if net.omar.load(SeqCst) => StubResponse::json(200, json!({
                "needs_org": false, "orgs": [], "new_phone": false,
                "token": "t2", "token_expires_at": exp, "device_token": "dev-2",
                "employee_id": OMAR, "user_id": null, "name": "Omar", "org_id": ORG,
            })),
            "/auth/staff/otp/verify" => StubResponse::json(200, session(&exp)),
            "/health" => StubResponse::text(200, "ok"),
            "/staff/me/context" => StubResponse::json(200, json!({
                "role": "employee", "org_name": "Nile Café", "caps": [], "privacy_accepted_at": "2026-09-01T08:00:00Z",
                "branches": [{ "id": testkit::BRANCH, "name": "Zamalek", "geo_radius_meters": 200, "latitude": 30.0609, "longitude": 31.2197, "timezone": "Africa/Cairo" }],
                "work_shifts": [],
                "people": [{ "employee_id": if as_omar { OMAR } else { EMP }, "name": if as_omar { "Omar" } else { "Sara" },
                             "role": "employee", "branch_ids": [testkit::BRANCH], "base_salary_piastres": 900000, "pay_method": "cash", "cant_work_days": [] }],
                "settings": { "period_start_day": 26, "advance_cap_percent": "50" },
            })),
            "/staff/me/roster" => StubResponse::json(200, json!({ "shifts": [], "team": [], "open_shifts": [], "swaps": [], "unpublished_weeks": [] })),
            "/staff/me/check-in" if net.fail_5xx.load(SeqCst) => {
                StubResponse::json(503, json!({ "error": "deploying" }))
            }
            "/staff/me/check-in" => StubResponse::json(201, json!({ "id": uuid::Uuid::new_v4() })),
            "/staff/me/sign-out" => StubResponse::json(200, json!({})),
            p if p.ends_with("estimate") => StubResponse::json(200, json!({})),
            _ => StubResponse::json(200, json!([])),
        })
    })
    .await
}

/// Someone signs in on the staff app (Sara, or Omar once `net.omar` is set),
/// and the app's connectivity check says online. The pump is NOT held.
async fn staff_sign_in(core: &MadarCore, net: &StaffNet) {
    let phone = if net.omar.load(SeqCst) {
        "+201009999999"
    } else {
        "+201001234567"
    };
    core.staff_otp_verify(phone.into(), "123456".into(), None, None, None)
        .await
        .unwrap();
    core.note_connectivity(true);
}

/// A staff app on the hand-moved pump clock, Sara signed in, pump live.
async fn staff_app(stub: &Stub, net: &StaffNet) -> (Arc<MadarCore>, Arc<crate::pump::ManualClock>) {
    let core = crate::staff::session_tests::fresh(&stub.base);
    let clock = core.pump_manual_clock();
    staff_sign_in(&core, net).await;
    (core, clock)
}

/// Queue a check-in the way a punch is queued, and nothing else.
fn punch(core: &MadarCore, who: &str) -> String {
    core.dawam_enqueue(
        "dawam_check_in",
        "/staff/me/check-in",
        json!({ "who": who }),
        None,
    )
    .unwrap()
}

/// `(status, attempts, next_attempt_at)` of an op by its id.
fn op(core: &MadarCore, id: &str) -> (String, i64, i64) {
    core.store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT status, attempts, next_attempt_at FROM outbox WHERE id=?1",
                [id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )?)
        })
        .unwrap()
}

/// Every check-in the server saw: whose punch, under whose token.
fn check_ins(stub: &Stub) -> Vec<(String, Option<String>)> {
    stub.requests("/staff/me/check-in")
        .iter()
        .map(|r| {
            (
                r.json()["who"].as_str().unwrap_or_default().to_string(),
                r.header("authorization"),
            )
        })
        .collect()
}

/// A punch queued while online reaches `/staff/*` by itself (no
/// `dawam_sync`, no other call), under its own person's token.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_dawam_punch_queued_online_goes_by_itself_under_its_persons_token() {
    let net = StaffNet::new();
    let stub = staff_stub(net.clone()).await;
    let (core, _clock) = staff_app(&stub, &net).await;
    let id = punch(&core, "sara");
    eventually("the punch is taken", || op(&core, &id).0 == "acked").await;
    assert_eq!(
        check_ins(&stub),
        [("sara".to_string(), Some("Bearer t1".to_string()))]
    );
}

/// Two people on one phone or till. Sara's punch is queued (the network is
/// down), she signs out, Omar signs in: the pump never sends her punch with
/// his token, not even once it comes due, and his own punch goes. Sara signs
/// in again: hers goes, with her token.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_persons_punch_waits_for_them_and_never_goes_under_anothers_token() {
    let net = StaffNet::new();
    let stub = staff_stub(net.clone()).await;
    let (core, clock) = staff_app(&stub, &net).await;

    net.up.store(false, SeqCst);
    let sara = punch(&core, "sara");
    eventually("tried and kept", || {
        let (status, _, next) = op(&core, &sara);
        status == "pending" && next > 0
    })
    .await;
    core.logout(false).unwrap();

    net.omar.store(true, SeqCst);
    net.up.store(true, SeqCst);
    staff_sign_in(&core, &net).await;
    let omar = punch(&core, "omar");
    eventually("Omar's punch goes", || op(&core, &omar).0 == "acked").await;

    // Sara's punch comes due while Omar is signed in: a timer pass, then a
    // pass asked for, both leave it for her.
    let passes = core.pump_passes();
    clock.advance(60_000);
    eventually("the pump woke for it", || core.pump_passes() > passes).await;
    core.drain_outbox().await.unwrap();
    assert_eq!(op(&core, &sara).0, "pending", "kept for Sara");
    assert!(
        !check_ins(&stub).contains(&("sara".into(), Some("Bearer t2".into()))),
        "never with Omar's token: {:?}",
        check_ins(&stub)
    );

    core.logout(false).unwrap();
    net.omar.store(false, SeqCst);
    staff_sign_in(&core, &net).await;
    eventually("Sara's punch goes", || op(&core, &sara).0 == "acked").await;
    let sent = check_ins(&stub);
    assert!(
        sent.iter().all(|(who, token)| match who.as_str() {
            "sara" => token.as_deref() == Some("Bearer t1"),
            _ => token.as_deref() == Some("Bearer t2"),
        }),
        "each punch under its own person's token: {sent:?}"
    );
    assert_eq!(
        sent.last(),
        Some(&("sara".to_string(), Some("Bearer t1".to_string())))
    );
}

/// A punch outlives a long server outage (70 minutes of 503s, well past the
/// 15-minute rule, the 8 tries and the hour mark): Dawam never dies. The
/// server comes back and it goes, with nothing else done.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_dawam_punch_outlives_a_long_server_outage_and_then_goes() {
    let net = StaffNet::new();
    net.fail_5xx.store(true, SeqCst);
    let stub = staff_stub(net.clone()).await;
    let (core, clock) = staff_app(&stub, &net).await;
    let t0 = clock.now_ms();
    let id = punch(&core, "sara");
    eventually("tried once", || op(&core, &id).1 == 1).await;
    loop {
        let (status, attempts, next) = op(&core, &id);
        assert_eq!(status, "pending", "a punch is never dead-lettered");
        if next > t0 + 70 * 60_000 {
            break;
        }
        clock.advance((next - clock.now_ms()).max(0));
        eventually("the retry ran", || op(&core, &id).1 > attempts).await;
    }
    let (status, attempts, next) = op(&core, &id);
    assert_eq!(status, "pending");
    assert!(attempts >= 15, "{attempts} tries");

    net.fail_5xx.store(false, SeqCst);
    clock.advance(next - clock.now_ms());
    eventually("it goes", || op(&core, &id).0 == "acked").await;
}

// ── Single flight, no spin, bounded waits ────────────────────────────────────

/// Many writers on many threads at once, runtime or not: every op is sent
/// exactly once.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn many_writers_at_once_send_every_op_exactly_once() {
    let stub = replay_stub(|_, r| took(r).after_ms(2)).await;
    let (core, _clock) = online_till(&stub).await;
    customers_on(&core);
    let mut threads = Vec::new();
    for t in 0..6 {
        let c = core.clone();
        threads.push(std::thread::spawn(move || {
            for i in 0..8 {
                c.create_customer(format!("T{t} C{i}"), None).unwrap();
            }
        }));
    }
    let mut tasks = Vec::new();
    for t in 0..4 {
        let c = core.clone();
        tasks.push(tokio::spawn(async move {
            for i in 0..4 {
                queue_create(&c, &format!("R{t} C{i}"));
                tokio::task::yield_now().await;
            }
        }));
    }
    for t in threads {
        t.join().unwrap();
    }
    for t in tasks {
        t.await.unwrap();
    }
    eventually("all acked", || core.store.pending_count().unwrap() == 0).await;
    let mut ids: Vec<String> = replays(&stub)
        .iter()
        .map(|b| b["request"]["id"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(ids.len(), 64);
    ids.sort();
    ids.dedup();
    assert_eq!(ids.len(), 64, "no op sent twice");
}

/// With nothing due, the pump sleeps: an op behind a dead dependency and an op
/// whose retry is an hour out cost no pass at all.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_pump_sleeps_when_nothing_is_due() {
    let stub = replay_stub(|_, r| took(r)).await;
    let (core, clock) = online_till(&stub).await;
    let (held, later) = core
        .hold_pump_settled(|| {
            let (_, root) = queue_create(&core, "Root");
            let (_, held) = queue_create(&core, "Held");
            let (_, later) = queue_create(&core, "Later");
            core.store.mark_dead(root, "refused").unwrap();
            core.store
                .with_conn(|c| {
                    Ok(c.execute(
                        "UPDATE outbox SET depends_on_seq=?2 WHERE seq=?1",
                        [held, root],
                    )?)
                })
                .unwrap();
            core.store
                .mark_retry_no_count(later, clock.now_ms() + 3_600_000)
                .unwrap();
            (held, later)
        })
        .await;
    core.wake_pump();
    settle().await;
    let passes = core.pump_passes();
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(core.pump_passes(), passes, "no pass while nothing is due");
    assert!(replays(&stub).is_empty());
    assert!(core.pump_running());

    // Its time comes: one more pass, which sends it.
    clock.advance(3_600_000);
    eventually("sent at its time", || status_of(&core, later) == "acked").await;
    assert_eq!(
        status_of(&core, held),
        "pending",
        "still behind its dead root"
    );
}

/// `send_soon` waits at most `K_SEND_SOON_WAIT` online, the send carrying on
/// behind it; offline it does not wait at all.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn send_soon_returns_within_its_wait() {
    let stub = replay_stub(|_, r| took(r).after_ms(8_000)).await;
    let core = testkit::online_core(&stub.base, "").await;
    queue_create(&core, "Mona");
    let t0 = Instant::now();
    core.send_soon(Vec::new()).await;
    assert!(
        t0.elapsed() < Duration::from_millis(300),
        "offline never waits"
    );

    core.note_connectivity(true);
    queue_create(&core, "Omar");
    let t0 = Instant::now();
    core.send_soon(Vec::new()).await;
    let took = t0.elapsed();
    assert!(
        took >= Duration::from_millis(2_000) && took < Duration::from_millis(4_000),
        "online it waits up to K_SEND_SOON_WAIT, then lets go: {took:?}"
    );
}

/// The pump's runtime goes away (an FFI runtime torn down, a test runtime
/// ended): the next caller on a live runtime gets a working pump again, and a
/// caller waiting on the dead one is not left hanging.
#[test]
fn a_pump_whose_runtime_ended_starts_again_on_the_next_one() {
    let first = tokio::runtime::Runtime::new().unwrap();
    let core = first.block_on(async {
        let core = testkit::online_core("http://127.0.0.1:1", "").await;
        assert!(core.pump_running());
        core
    });
    drop(first);
    assert!(!core.pump_running(), "its task went with its runtime");

    let second = tokio::runtime::Runtime::new().unwrap();
    second.block_on(async {
        let (_, seq) = queue_create(&core, "Mona");
        let passes = core.pump_passes();
        tokio::time::timeout(SOON, core.drain_outbox())
            .await
            .expect("the caller is answered")
            .unwrap();
        assert!(core.pump_running(), "started again on this runtime");
        assert!(core.pump_passes() > passes, "and it ran the pass");
        assert_eq!(status_of(&core, seq), "pending", "nobody to take it");
    });
}

// ── The till-open strip (same owner ask) ─────────────────────────────────────

fn pull_reply(ok: bool) -> StubResponse {
    if ok {
        StubResponse::text(
            200,
            r#"{"full":true,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","types":[],"data":{}}"#,
        )
    } else {
        // Not the network (a 5xx reads as offline, and the strip says
        // "Offline since"): a refusal the core files under `server`.
        StubResponse::json(422, json!({"error": "cursor ahead of the feed"}))
    }
}

/// One failed run at open (a shop\'s till, the morning of a deploy) used to
/// keep "Sync failed" on the Sell screen all day. A later good pull answers it.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_failed_till_open_sync_is_answered_by_a_later_good_pull() {
    let up = Arc::new(AtomicU32::new(0));
    let serving = up.clone();
    let stub = Stub::start(move |r| {
        r.path
            .starts_with("/sync/pull")
            .then(|| pull_reply(serving.load(SeqCst) == 1))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_manual_scheduling(true);
    core.spawn_till_open_sync("till-1".into());
    core.run_till_open_sync().await;
    let v = core.sync_on_till_open_status();
    assert_eq!(v.state, "stale");
    assert_eq!(
        v.stale_reason.as_deref(),
        Some("server_error"),
        "what failed, as the core knows it"
    );

    up.store(1, SeqCst);
    core.pull(false).await.unwrap();
    let v = core.sync_on_till_open_status();
    assert_eq!(v.state, "done", "answered: no Sync failed strip");
    assert_eq!(v.stale_reason, None);

    // Ops the server refused keep it, said as such (Retry cannot help them).
    let (_, seq) = queue_create(&core, "Mona");
    core.store.mark_dead(seq, "refused").unwrap();
    // Answered, but a refused op is waiting.
    let mut st = core.sync_state.lock().unwrap();
    st.till_open.state = "stale".into();
    drop(st);
    let v = core.sync_on_till_open_status();
    assert_eq!(v.state, "stale");
    assert_eq!(v.stale_reason.as_deref(), Some("refused"));
}

/// A failure that persists still shows, with what failed.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_till_open_sync_that_keeps_failing_still_says_so() {
    let stub = Stub::start(|r| r.path.starts_with("/sync/pull").then(|| pull_reply(false))).await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_manual_scheduling(true);
    core.spawn_till_open_sync("till-1".into());
    core.run_till_open_sync().await;
    let _ = core.pull(false).await;
    let v = core.sync_on_till_open_status();
    assert_eq!(v.state, "stale");
    assert_eq!(v.stale_reason.as_deref(), Some("server_error"));
}

// ── What a refused or unanswered op holds, and what it does not ─────────────

/// The owner took the right to add customers off the teller while the till was
/// offline: the server refuses the new customer. Only that is stuck: their
/// sale, the next one and the till's close are sent.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_refused_new_customer_does_not_hold_the_tills_queue() {
    let stub = replay_stub(|_, r| match r.json()["op"].as_str() {
        Some("create_customer") => StubResponse::json(403, json!({"error": "not allowed"})),
        _ => StubResponse::json(200, json!({"id": uuid::Uuid::new_v4()})),
    })
    .await;
    let core = testkit::offline_core(&stub.base, "").await;
    let _clock = core.pump_manual_clock();
    customers_on(&core);
    crate::offline_b_tests::seed_methods(&core);
    core.open_till(1_000, None).await.unwrap();
    let hana = core.create_customer("Hana".into(), None).unwrap().id;
    let theirs = crate::offline_b_tests::ring(&core, 700, crate::offline_b_tests::CASH, 700).await;
    // As the charge queues it when the customer was picked before it.
    let customer = core.store.live_seq_of(&format!("customer:{hana}")).unwrap();
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET depends_on_seq=?1 WHERE id=?2",
                rusqlite::params![customer, theirs.local_order_id],
            )?)
        })
        .unwrap();
    crate::offline_b_tests::ring(&core, 900, crate::offline_b_tests::CASH, 900).await;
    core.close_till(2_600, None, vec![]).await.unwrap();

    core.api.set_bearer(Some("test-token".into()));
    core.unpark_outbox(); // as the sign-in that brings the token does
    core.note_connectivity(true);
    core.drain_outbox().await.unwrap();
    eventually("all but the customer is sent", || {
        core.store.pending_count().unwrap() == 0
    })
    .await;
    let sent: Vec<String> = replays(&stub)
        .iter()
        .map(|b| b["op"].as_str().unwrap().to_string())
        .filter(|op| op != "create_customer")
        .collect();
    assert_eq!(
        sent,
        ["open_till", "create_order", "create_order", "close_till"]
    );
    assert_eq!(op_state(&core, "create_customer").0, "dead");
}

/// A round whose bill was paid before it arrived is answered with the new bill
/// it opened: it is on this device with the ack, marked, before any download.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_bill_a_late_round_opened_is_here_with_the_answer() {
    const PAID: &str = "00000000-0000-0000-0000-0000000005f2";
    const NEW: &str = "00000000-0000-0000-0000-0000000005f3";
    let stub = replay_stub(|_, _| StubResponse::json(200, json!({}))).await;
    let (core, _clock) = online_till(&stub).await;
    let answer = json!({"id": NEW, "branch_id": testkit::BRANCH, "status": "open", "ready": false,
                        "opened_by": testkit::TELLER, "subtotal": 2_500, "items": [],
                        "opened_at": "2026-06-19T10:00:00Z", "added_after_payment": "T7"});
    core.store
        .with_tx_touch(|tx, _| {
            crate::sync_pull::fold_bill_answer(tx, "add_ticket_round", PAID, &answer, Some(9))
        })
        .unwrap();
    let bills = core.overlay_bills(&core.bill_source()).unwrap();
    assert_eq!(bills.len(), 1);
    assert_eq!(bills[0].id, NEW);
    assert_eq!(bills[0].added_after_payment.as_deref(), Some("T7"));
}

/// A bill paid while the server keeps failing stays off the board once the
/// payment is given up: the money is in the drawer. One the server REFUSED is
/// back to be charged, and the new payment is the one that counts and is sent.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn an_unanswered_payment_keeps_the_bill_paid_and_a_refused_one_brings_it_back() {
    const BILL: &str = "00000000-0000-0000-0000-0000000005f1";
    let refuses = Arc::new(AtomicU32::new(0));
    let now = refuses.clone();
    let stub = replay_stub(move |_, r| match r.json()["op"].as_str() {
        Some("settle_open_ticket") if now.load(SeqCst) == 1 => StubResponse::json(
            409,
            json!({"error": "The bill changed while it was being paid."}),
        ),
        Some("settle_open_ticket") => StubResponse::json(503, json!({"error": "down"})),
        _ => StubResponse::json(200, json!({"id": uuid::Uuid::new_v4()})),
    })
    .await;
    let (core, _clock) = online_till(&stub).await;
    crate::offline_b_tests::seed_methods(&core);
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('open_ticket',?1,?2,5,?3)",
                rusqlite::params![
                    BILL,
                    testkit::BRANCH,
                    json!({"id": BILL, "branch_id": testkit::BRANCH, "status": "open", "ready": false,
                           "opened_by": testkit::TELLER, "subtotal": 20_000,
                           "opened_at": "2026-06-19T10:00:00Z", "items": [],
                           "bill": {"subtotal": 20_000, "discount_amount": 0, "service_charge_amount": 0,
                                    "tax_amount": 0, "tax_inclusive": false, "total": 20_000, "tax_rate": 0.0,
                                    "service_charge_rate": 0.0, "service_charge_taxable": true}})
                    .to_string()
                ],
            )?)
        })
        .unwrap();
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap().id;
    let charge = |method: &str| {
        core.settle_ticket(
            BILL.into(),
            till.clone(),
            method.into(),
            Some(20_000),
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
        )
    };
    let on_the_board = || core.overlay_bills(&core.bill_source()).unwrap().len();
    let state = || op_state(&core, "settle_open_ticket");
    assert_eq!(on_the_board(), 1);
    charge(crate::offline_b_tests::CASH).await.unwrap();
    eventually("the server fails the payment", || state().1 == 1).await;
    assert_eq!(on_the_board(), 0);

    // Sixteen minutes of it.
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET attempts=8, next_attempt_at=0, failing_since=failing_since-960000
                  WHERE op_type='settle_open_ticket'",
                [],
            )?)
        })
        .unwrap();
    eventually("the payment is given up", || state().0 == "dead").await;
    assert_eq!(on_the_board(), 0, "never asked for again");

    refuses.store(1, SeqCst);
    core.retry_outbox().await.unwrap();
    eventually("the bill is back", || on_the_board() == 1).await;
    assert_eq!(state().0, "dead", "refused");

    refuses.store(0, SeqCst);
    charge("00000000-0000-0000-0000-0000000000e2")
        .await
        .unwrap();
    eventually("the new payment is sent", || {
        replays(&stub).last().unwrap()["request"]["payment_method"] == "Card"
    })
    .await;
    assert_eq!(on_the_board(), 0);
    let rows: Vec<(String, i64)> = core
        .store
        .with_conn(|c| {
            let mut st = c.prepare("SELECT payment_method, total_amount FROM ledger_orders")?;
            let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            Ok(rows.collect::<Result<_, _>>()?)
        })
        .unwrap();
    assert_eq!(rows, [("Card".to_string(), 20_000)], "one bill, paid once");
}
