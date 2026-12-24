//! A till's figures while its work waits to be sent and once it is: a sale
//! given back in full; and a till closed here when the next one is opened.
use serde_json::{json, Value};

use crate::offline_b_tests::{ring, seed_methods, CASH};
use crate::testkit::{self, SeenRequest, Stub, StubResponse};
use crate::till::TillReportView;
use crate::MadarCore;

fn sid(key: &str) -> uuid::Uuid {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, key.as_bytes())
}

/// The server's answers to a till's queued work, as MadarRust gives them: the
/// sale under its own id, the refund with where the sale now stands.
fn answer(r: &SeenRequest, sale_total: i64) -> Option<StubResponse> {
    if !r.path.starts_with("/sync/replay") {
        return None;
    }
    let body = r.json();
    let req = &body["request"];
    Some(match body["op"].as_str().unwrap_or("") {
        "open_till" => StubResponse::json(
            201,
            json!({
            "id": req["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
            "teller_name": "Sara", "status": "open", "opening_cash": req["opening_cash"],
            "opened_at": req["opened_at"], "opening_cash_was_edited": false, "device_id": req["device_id"],
            "verification": "server", "opened_while_another_open": false, "disagreement_count": 0}),
        ),
        "create_order" => StubResponse::json(
            201,
            json!({
            "id": sid(req["idempotency_key"].as_str().unwrap()), "idempotency_key": req["idempotency_key"],
            "branch_id": req["branch_id"], "till_id": req["till_id"],
            "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": req["order_ref"],
            "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
            "payment_legs": [], "subtotal": req["subtotal"], "tax_amount": req["tax_amount"],
            "total_amount": req["total_amount"], "discount_amount": 0, "discount_value": 0, "delivery_fee": 0,
            "created_at": req["created_at"], "items": []}),
        ),
        "refund_order" => {
            let amount = req["amount"].as_i64().unwrap();
            StubResponse::json(
                201,
                json!({
                "id": sid(req["client_ref"].as_str().unwrap()), "client_ref": req["client_ref"],
                "order_id": req["order_id"], "branch_id": testkit::BRANCH, "till_id": req["till_id"],
                "amount": amount, "method": req["method"], "is_cash": true, "reason": req["reason"],
                "issued_at": req["issued_at"], "created_at": req["issued_at"],
                "order_status": if amount >= sale_total { "refunded" } else { "completed" }}),
            )
        }
        _ => StubResponse::json(200, json!({"id": uuid::Uuid::new_v4()})),
    })
}

/// A manager's rights on the till, so the Metrics screen opens.
fn may_see_metrics(core: &MadarCore) {
    let mut g = core.session.write().unwrap();
    g.as_mut().unwrap().authz = Some(crate::session::AuthzGrants {
        capabilities: vec![
            "pos.sign_in".into(),
            crate::metrics::CAP.into(),
            crate::cash_spot::CAP_CASH_SPOT.into(),
        ],
        ask_manager: vec![],
        limits: Default::default(),
        owner: false,
    });
}

async fn synced(core: &MadarCore) {
    for _ in 0..50 {
        let _ = core.drain_outbox().await;
        if core.store.pending_count().unwrap() == 0 {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    panic!(
        "the queue did not empty: {:?}",
        core.store.pending().unwrap()
    );
}

/// The money lines of a Z report, by the words printed on it.
fn figures(r: &TillReportView) -> Vec<(String, i64)> {
    let mut out = vec![
        ("expected cash".to_string(), r.expected_cash_minor),
        ("total collected".to_string(), r.total_payments_minor),
        ("refunds".to_string(), r.refunds_issued_minor),
        ("cash refunds".to_string(), r.refunds_issued_cash_minor),
        (
            "cash in refunded sales".to_string(),
            r.cash_in_refunded_sales_minor,
        ),
        ("tax".to_string(), r.total_tax_minor),
    ];
    for l in &r.payment_lines {
        out.push((
            format!("{} ({} sales)", l.method, l.order_count),
            l.total_minor,
        ));
    }
    out
}

/// A till opened and one cash sale rung online and sent; then the cable is
/// pulled and `back` of the sale is given back in cash. The till's figures
/// while the refund waits, and once the server has it.
async fn refund_offline(
    back: impl Fn(i64) -> i64,
) -> (Vec<(String, i64)>, Vec<(String, i64)>, Value, Value) {
    let total = std::sync::Arc::new(std::sync::atomic::AtomicI64::new(i64::MAX));
    let t = total.clone();
    let stub = Stub::start(move |r| answer(r, t.load(std::sync::atomic::Ordering::SeqCst))).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    core.open_till(1_000, None).await.unwrap().till.unwrap();
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    total.store(sale.total_minor, std::sync::atomic::Ordering::SeqCst);
    synced(&core).await;
    let order = core.list_till_orders().await.unwrap().remove(0);
    assert!(!order.queued, "the sale is on the server");

    core.hold_pump_for_good().await;
    core.set_online(false);
    core.refund_order(
        order.id.clone(),
        back(sale.total_minor),
        "Cash".into(),
        "customer".into(),
        None,
    )
    .await
    .unwrap();
    may_see_metrics(&core);
    let waiting = figures(&core.till_report().await.unwrap());
    let m = |v: crate::metrics::PosMetricsView| {
        json!({"orders": v.order_count, "gross": v.gross_sales_minor, "net": v.net_sales_minor,
               "average": v.average_ticket_minor, "refunded orders": v.refunded_orders_count,
               "refunds": v.refunds_issued_amount_minor})
    };
    let day_waiting = m(core
        .pos_metrics_on_device("today".into(), None, None)
        .unwrap());

    core.set_online(true);
    synced(&core).await;
    let sent = figures(&core.till_report().await.unwrap());
    let day_sent = m(core
        .pos_metrics_on_device("today".into(), None, None)
        .unwrap());
    (waiting, sent, day_waiting, day_sent)
}

/// Half of the sale given back reads the same before and after it syncs.
#[tokio::test]
async fn a_half_refund_reads_the_same_before_and_after_it_syncs() {
    let (waiting, sent, day_waiting, day_sent) = refund_offline(|total| total / 2).await;
    assert_eq!(waiting, sent, "the Z report");
    assert_eq!(day_waiting, day_sent, "the Metrics screen");
}

/// The whole sale given back: the same.
#[tokio::test]
async fn a_whole_refund_reads_the_same_before_and_after_it_syncs() {
    let (waiting, sent, _, _) = refund_offline(|total| total).await;
    assert_eq!(
        waiting, sent,
        "the Z report: while the refund waits, and once it is sent"
    );
}

#[tokio::test]
async fn a_whole_refund_counts_the_same_in_metrics_before_and_after_it_syncs() {
    let (_, _, day_waiting, day_sent) = refund_offline(|total| total).await;
    assert_eq!(
        day_waiting, day_sent,
        "the Metrics screen: while the refund waits, and once it is sent"
    );
}

// ── Closed here, the close still in the queue; then opened again ────────────

use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Arc, Mutex};

/// A server that takes the open and the sales. While `busy`, it cannot take
/// the close yet (503: the till keeps it and tries again), so what it says of
/// the person's till is still "open on this tablet".
async fn server_with_a_slow_close(busy: Arc<AtomicBool>) -> Stub {
    let till: Arc<Mutex<Option<Value>>> = Arc::default();
    Stub::start(move |r| {
        if r.path
            .starts_with(&format!("/tills/branches/{}/current", testkit::BRANCH))
        {
            let mut pf = serde_json::to_value(madar_api::models::TillPreFill::default()).unwrap();
            if let Some(t) = till.lock().unwrap().clone() {
                pf["has_open_till"] = json!(true);
                pf["open_till"] = t;
            }
            return Some(StubResponse::json(200, pf));
        }
        if r.path.starts_with("/sync/replay") {
            let body = r.json();
            match body["op"].as_str().unwrap_or("") {
                "close_till" if busy.load(SeqCst) => {
                    return Some(StubResponse::json(503, json!({"error": "busy"})));
                }
                "close_till" => {
                    let mut t = till.lock().unwrap().take().unwrap_or(json!({}));
                    t["status"] = json!("closed");
                    t["closed_at"] = body["request"]["closed_at"].clone();
                    t["closing_cash_declared"] = body["request"]["closing_cash_declared"].clone();
                    t["closing_cash_system"] = body["request"]["closing_cash_declared"].clone();
                    return Some(StubResponse::json(
                        200,
                        json!({"till": t, "reconciliation": []}),
                    ));
                }
                "open_till" => {
                    let a = answer(r, 0).unwrap();
                    *till.lock().unwrap() = Some(serde_json::from_str(&a.body).unwrap());
                    return Some(a);
                }
                _ => {}
            }
        }
        answer(r, 0)
    })
    .await
}

/// The day's till closed at 1,000, then the next one opened at 1,000.
async fn close_then_open_again(
    busy: bool,
) -> (MadarCoreHandle, String, crate::till::OpenTillOutcome) {
    let busy = Arc::new(AtomicBool::new(busy));
    let stub = server_with_a_slow_close(busy).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    let first = core.open_till(1_000, None).await.unwrap().till.unwrap();
    synced(&core).await;
    core.close_till(1_000, None, vec![]).await.unwrap();
    assert!(
        core.own_open_till().is_none(),
        "the till is closed on this tablet"
    );
    core.set_online(true);
    let again = core.open_till(1_000, None).await.unwrap();
    (MadarCoreHandle { core, _stub: stub }, first.id, again)
}

struct MadarCoreHandle {
    core: Arc<MadarCore>,
    _stub: Stub,
}

/// Once the close has reached the server, the next till opens.
#[tokio::test]
async fn opening_after_a_close_that_was_sent_opens_a_new_till() {
    let (h, first, again) = close_then_open_again(false).await;
    assert!(!again.already_open);
    let now = h.core.own_open_till().expect("a till is open").id;
    assert_ne!(now, first);
}

/// The close is still in the queue: the till is closed all the same, and the
/// next one opens.
#[tokio::test]
async fn opening_while_the_last_close_still_waits_opens_a_new_till() {
    let (h, first, again) = close_then_open_again(true).await;
    let open = h.core.own_open_till().map(|t| t.id);
    assert!(
        open.is_some() && open.as_deref() != Some(first.as_str()),
        "no till is open after Open: the answer was already_open={} with till {:?} (closed a moment ago: {first}); the lock says {:?}",
        again.already_open,
        again.till.map(|t| t.id),
        (h.core.till_lock(), h.core.app_route()),
    );
}

// ── Yesterday's till closed right after sign-in, and today's opened ─────────

/// The real sign-in answer: the token, the person, and their till that is open
/// on this tablet.
fn signed_in_with(till: &Value) -> StubResponse {
    let mut login = serde_json::to_value(madar_api::models::LoginResponse::default()).unwrap();
    login["token"] = json!("t");
    login["currency_code"] = json!("EGP");
    login["user"] = json!({"id": testkit::TELLER, "name": "Sara", "role": "teller", "is_active": true,
        "org_id": testkit::ORG, "branch_id": testkit::BRANCH});
    login["open_till"] = json!({"id": till["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
        "teller_name": "Sara", "status": "open", "opened_at": till["opened_at"], "device_id": till["device_id"],
        "opened_while_another_open": false, "verification": "server"});
    StubResponse::json(200, login).on_auth()
}

/// Sara left yesterday's till open. She signs in, counts and closes it (the
/// server has the close), then opens today's. `drops`: the one call that asks
/// the server about her till finds no signal.
async fn close_yesterdays_and_open_todays(
    drops: bool,
) -> (Arc<MadarCore>, Stub, String, crate::till::OpenTillOutcome) {
    let till: Arc<Mutex<Option<Value>>> = Arc::default();
    let asked_with_no_signal = Arc::new(AtomicBool::new(false));
    let (t, cut) = (till.clone(), asked_with_no_signal.clone());
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/auth/login") {
            return Some(signed_in_with(t.lock().unwrap().as_ref()?));
        }
        if r.path.contains("/current") {
            if cut.load(SeqCst) {
                return Some(StubResponse::hangup());
            }
            let mut pf = serde_json::to_value(madar_api::models::TillPreFill::default()).unwrap();
            if let Some(t) = t.lock().unwrap().clone().filter(|t| t["status"] == "open") {
                pf["has_open_till"] = json!(true);
                pf["open_till"] = t;
            }
            return Some(StubResponse::json(200, pf));
        }
        if r.path.starts_with("/sync/replay") {
            let body = r.json();
            match body["op"].as_str().unwrap_or("") {
                "close_till" => {
                    let mut held = t.lock().unwrap();
                    let till = held.as_mut().unwrap();
                    till["status"] = json!("closed");
                    till["closed_at"] = body["request"]["closed_at"].clone();
                    till["closing_cash_declared"] =
                        body["request"]["closing_cash_declared"].clone();
                    till["closing_cash_system"] = json!(1_000);
                    return Some(StubResponse::json(
                        200,
                        json!({"till": till.clone(), "reconciliation": []}),
                    ));
                }
                "open_till" => {
                    let a = answer(r, 0).unwrap();
                    let mut held = t.lock().unwrap();
                    if held.is_none() {
                        *held = Some(serde_json::from_str(&a.body).unwrap());
                    }
                    return Some(a);
                }
                _ => {}
            }
        }
        answer(r, 0)
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_device_branch(testkit::BRANCH.into(), None)
        .unwrap();
    seed_methods(&core);
    core.set_online(true);
    let yesterday = core.open_till(1_000, None).await.unwrap().till.unwrap();
    synced(&core).await;

    let signed = core
        .sign_in(crate::session::LoginRequest {
            mode: crate::session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some(testkit::BRANCH.into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .unwrap();
    assert!(signed.online, "signed in with the server");
    seed_methods(&core);
    core.close_till(1_000, None, vec![]).await.unwrap();
    synced(&core).await;
    assert_eq!(
        till.lock().unwrap().as_ref().unwrap()["status"],
        "closed",
        "the server has the close"
    );
    assert!(
        core.own_open_till().is_none(),
        "and the till is closed here"
    );

    asked_with_no_signal.store(drops, SeqCst);
    let out = core.open_till(1_000, None).await.unwrap();
    asked_with_no_signal.store(false, SeqCst);
    (core, stub, yesterday.id, out)
}

#[tokio::test]
async fn todays_till_opens_after_yesterdays_was_closed() {
    let (core, _stub, yesterday, out) = close_yesterdays_and_open_todays(false).await;
    assert!(!out.already_open);
    assert_ne!(core.own_open_till().unwrap().id, yesterday);
}

/// A closed till never comes back open: a lost call opens today's till
/// unverified, as with no signal at all.
#[tokio::test]
async fn a_closed_till_never_reopens_when_the_opening_call_is_lost() {
    let (core, stub, yesterday, out) = close_yesterdays_and_open_todays(true).await;
    let open = core.own_open_till().map(|t| t.id);
    let sale = ring(&core, 5_000, CASH, 10_000).await;
    synced(&core).await;
    let sold_on: Vec<Value> = stub
        .requests("/sync/replay")
        .iter()
        .map(SeenRequest::json)
        .filter(|b| b["op"] == "create_order")
        .map(|b| b["request"]["till_id"].clone())
        .collect();
    assert_ne!(
        open.as_deref(),
        Some(yesterday.as_str()),
        "yesterday's till, closed and counted, is open again (already_open={}); the next sale ({}) went to till {sold_on:?}",
        out.already_open,
        sale.total_minor,
    );
}

// ── The Till tab's two cards against the till's own Z report ────────────────

/// What the Till tab says ("Sales" and its count, "Cash sales") and what the
/// same till's Z report says (total collected, how many sales, cash taken).
async fn till_tab_and_z(core: &MadarCore) -> ((i64, i64, i64), (i64, i64, i64)) {
    let stats = core.till_stats(core.list_till_orders().await.unwrap());
    let r = core.till_report().await.unwrap();
    let cash = r
        .payment_lines
        .iter()
        .filter(|l| l.is_cash)
        .map(|l| l.total_minor)
        .sum();
    (
        (
            stats.sales_minor,
            stats.order_count,
            crate::till_views::cash_sales_minor(&r),
        ),
        (
            r.total_payments_minor,
            r.payment_lines.iter().map(|l| l.order_count).sum(),
            cash,
        ),
    )
}

/// Two cash sales on the server, then `act` on the first; everything sent.
async fn two_sales_then(
    act: impl AsyncFnOnce(&MadarCore, &crate::orders::OrderSummaryView),
) -> ((i64, i64, i64), (i64, i64, i64)) {
    let total = Arc::new(std::sync::atomic::AtomicI64::new(i64::MAX));
    let t = total.clone();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/sync/replay") && r.json()["op"] == "void_order" {
            return Some(StubResponse::json(
                200,
                json!({"id": r.json()["order_id"], "status": "voided"}),
            ));
        }
        answer(r, t.load(SeqCst))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    core.open_till(1_000, None).await.unwrap().till.unwrap();
    total.store(ring(&core, 5_000, CASH, 10_000).await.total_minor, SeqCst);
    ring(&core, 2_000, CASH, 10_000).await;
    synced(&core).await;
    let first = core
        .list_till_orders()
        .await
        .unwrap()
        .into_iter()
        .max_by_key(|o| o.total_minor)
        .unwrap();
    act(&core, &first).await;
    synced(&core).await;
    till_tab_and_z(&core).await
}

/// With nothing given back, and with a sale voided, the Till tab says
/// what the Z report says.
#[tokio::test]
async fn the_till_tab_adds_up_with_sales_and_a_void() {
    let (tab, z) = two_sales_then(async |_, _| {}).await;
    assert_eq!(tab, z);
    let (tab, z) = two_sales_then(async |core, first| {
        core.void_order(
            first.id.clone(),
            "customer_changed_mind".into(),
            None,
            false,
        )
        .await
        .unwrap();
    })
    .await;
    assert_eq!(tab, z);
    assert_eq!(z.1, 1, "one sale left");
}

/// A sale given back in full (and sent) leaves the Till tab's Sales as it
/// leaves the Z report's.
#[tokio::test]
async fn the_sales_card_leaves_out_a_sale_given_back_in_full() {
    let (tab, z) = two_sales_then(async |core, first| {
        core.refund_order(
            first.id.clone(),
            first.total_minor,
            "Cash".into(),
            "customer".into(),
            None,
        )
        .await
        .unwrap();
    })
    .await;
    assert_eq!(
        (tab.0, tab.1),
        (z.0, z.1),
        "the Till tab's (sales, how many) and the Z report's of the same till"
    );
}

/// A manager closed this till from the dashboard while the refund sheet was
/// up: no cash leaves a closed drawer.
#[tokio::test]
async fn a_closed_till_gives_no_money_back() {
    let core = testkit::online_core("http://127.0.0.1:1", "").await;
    let id = core.open_till(50_000, None).await.unwrap().till.unwrap().id;
    let refund = async || {
        core.refund_order(
            uuid::Uuid::new_v4().to_string(),
            5_000,
            "Cash".into(),
            "customer_request".into(),
            None,
        )
        .await
    };
    refund().await.expect("an open till gives money back");
    let mut rec = crate::till::record(&core.store, &id).unwrap();
    rec.status = "force_closed".into();
    crate::till::update_record(&core.store, &rec).unwrap();
    let refused = refund().await;
    assert!(
        matches!(&refused, Err(crate::CoreError::Validation { field, .. }) if field == "shift"),
        "{refused:?}"
    );
}
