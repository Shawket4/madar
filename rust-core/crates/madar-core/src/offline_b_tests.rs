//! Offline plan B scenario tests (OFFLINE_B_DESIGN), phase by phase. Each one
//! drives the real `MadarCore` against the `testkit` stub server.

use crate::time_compat::OwnOffset;
use madar_time::ext::*;
use std::sync::atomic::Ordering;
use std::time::Duration;

use crate::testkit::{self, Stub, StubResponse};
use crate::{changes, menu, store};

// ── Phase 0: store foundations + the quick fixes ────────────────────────────

/// A payment-methods 403 and a discounts 500 during a catalog refresh leave
/// both mirrors exactly as they were; the rest of the catalog still commits.
#[tokio::test]
async fn a_partial_catalog_failure_never_wipes_payment_methods_or_discounts() {
    let stub = Stub::start(|r| {
        let p = r.path.as_str();
        if p.starts_with("/menu-items")
            || p.starts_with("/addon-items")
            || p.starts_with("/categories")
        {
            Some(StubResponse::text(200, "[]"))
        } else if p.starts_with("/payment-methods") {
            Some(StubResponse::text(403, r#"{"error":"forbidden"}"#))
        } else if p.starts_with("/discounts") {
            Some(StubResponse::text(500, r#"{"error":"boom"}"#))
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    let methods = r#"[{"id":"00000000-0000-0000-0000-00000000c001","name":"cash","is_cash":true,"is_active":true}]"#;
    let discounts = r#"[{"id":"00000000-0000-0000-0000-00000000d001","name":"Staff","type":"percentage","value":10}]"#;
    core.store.kv_put(menu::K_PAYMENT_METHODS, methods).unwrap();
    core.store.kv_put(menu::K_DISCOUNTS, discounts).unwrap();
    core.store
        .kv_put(menu::K_MENU_ITEMS, r#"[{"stale":true}]"#)
        .unwrap();

    core.refresh_catalog()
        .await
        .expect("the required streams answered");

    assert_eq!(
        core.store
            .kv_get(menu::K_PAYMENT_METHODS)
            .unwrap()
            .as_deref(),
        Some(methods)
    );
    assert_eq!(
        core.store.kv_get(menu::K_DISCOUNTS).unwrap().as_deref(),
        Some(discounts)
    );
    assert_eq!(
        core.store.kv_get(menu::K_MENU_ITEMS).unwrap().as_deref(),
        Some("[]"),
        "the rest committed"
    );
}

/// The catalog commit is one transaction: a failure on the last row rolls
/// back every row before it.
#[test]
fn catalog_kv_rows_commit_all_or_nothing() {
    let s = store::Store::open("").unwrap();
    s.kv_put("catalog:a", "old-a").unwrap();
    s.with_conn(|c| {
        c.execute_batch(
            "CREATE TRIGGER refuse_b BEFORE INSERT ON kv WHEN NEW.k = 'catalog:b'
             BEGIN SELECT RAISE(ABORT, 'disk full'); END;",
        )?;
        Ok(())
    })
    .unwrap();
    assert!(s
        .kv_put_many(&[("catalog:a", "new-a"), ("catalog:b", "new-b")])
        .is_err());
    assert_eq!(
        s.kv_get("catalog:a").unwrap().as_deref(),
        Some("old-a"),
        "rolled back"
    );
    assert!(s.kv_get("catalog:b").unwrap().is_none());
}

/// The backlog must not mask a dead network: with every queued op inside its
/// backoff gate a drain sends nothing, so failed probes still count and the
/// banner goes offline after the confirm threshold.
#[tokio::test]
async fn a_gated_backlog_does_not_hold_the_online_flag_up() {
    let core = testkit::online_core("http://127.0.0.1:1", "").await;
    core.set_online(true);
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "gated".into(),
            op_type: "cash_movement".into(),
            idempotency_key: "gated".into(),
            payload: "{}".into(),
            event_at: "2026-09-14T10:00:00Z".into(),
            user_id: Some(testkit::TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    let seq = core.store.list_active().unwrap()[0].seq;
    core.store
        .mark_retry_no_count(
            seq,
            madar_time::OffsetDateTime::now_utc().unix_millis() + 3_600_000,
        )
        .unwrap();

    assert!(core.refresh_connectivity().await, "one blip is tolerated");
    assert!(
        !core.refresh_connectivity().await,
        "two blips with nothing sendable → offline"
    );
    assert_eq!(
        core.sends_attempted.load(Ordering::Relaxed),
        0,
        "nothing was sent"
    );
}

/// A pull that fails for want of a network is connectivity evidence too.
#[tokio::test]
async fn failed_pulls_count_toward_offline_and_a_good_pull_restores_online() {
    let core = testkit::online_core("http://127.0.0.1:1", "").await;
    core.set_online(true);
    let _ = core.pull(false).await;
    assert!(
        core.current_session().unwrap().online,
        "one failure tolerated"
    );
    let _ = core.pull(false).await;
    assert!(!core.current_session().unwrap().online);
    let status = core.sync_status();
    assert_eq!(status.freshness.state, "bootstrapping");
    assert_eq!(status.freshness.reason.as_deref(), Some("offline"));
}

#[test]
fn freshness_follows_the_stream_row() {
    use crate::sync_pull::{freshness, record_pull_outcome, K_LAST_FULL};
    let s = store::Store::open("").unwrap();
    let b = testkit::BRANCH;
    let now = 1_000_000_000i64;
    assert_eq!(
        freshness(&s, b, false, now).reason.as_deref(),
        Some("never_synced")
    );
    s.kv_put(&format!("{K_LAST_FULL}{b}"), "2026-09-14T10:00:00Z")
        .unwrap();
    record_pull_outcome(&s, b, Ok(()), now);
    assert_eq!(freshness(&s, b, false, now + 1_000).state, "fresh");
    assert_eq!(
        freshness(&s, b, false, now + 61_000).state,
        "stale",
        "a quiet minute ages it"
    );
    assert_eq!(
        freshness(&s, b, true, now + 600_000).state,
        "fresh",
        "a live stream keeps it fresh"
    );
    let unauth = crate::error::CoreError::Unauthenticated {
        detail: "401".into(),
    };
    record_pull_outcome(&s, b, Err(&unauth), now + 2_000);
    let f = freshness(&s, b, true, now + 2_000);
    assert_eq!(
        (f.state.as_str(), f.reason.as_deref()),
        ("stale", Some("auth_expired"))
    );
    let forbidden = crate::error::CoreError::Server {
        status: 403,
        code: "FORBIDDEN".into(),
        detail: String::new(),
    };
    record_pull_outcome(&s, b, Err(&forbidden), now + 3_000);
    assert_eq!(
        freshness(&s, b, false, now + 3_000).reason.as_deref(),
        Some("forbidden")
    );
    let paced = crate::error::CoreError::Server {
        status: 429,
        code: "Too Many Requests".into(),
        detail: String::new(),
    };
    record_pull_outcome(&s, b, Err(&paced), now + 4_000);
    let f = freshness(&s, b, false, now + 4_000);
    assert_eq!(
        (f.reason.as_deref(), f.banner),
        (Some("throttled"), None),
        "pacing shows no banner"
    );
}

/// Realtime events nudge exactly one debounced pull; a dropped stream starts
/// the core's fallback poll.
#[tokio::test]
async fn realtime_events_nudge_one_debounced_pull_and_a_drop_starts_the_poll() {
    let stub = Stub::start(|r| {
        r.path.starts_with("/sync/pull").then(|| {
            StubResponse::text(
                200,
                r#"{"full":true,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","types":[],"data":{}}"#,
            )
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    struct Nop;
    impl crate::realtime::EventListener for Nop {
        fn on_event(&self, _: crate::realtime::RealtimeEvent) {}
        fn on_connection_changed(&self, _: bool) {}
    }
    let l = crate::scheduler::SyncNudgeListener {
        inner: std::sync::Arc::new(Nop),
        core: std::sync::Arc::downgrade(&core),
        connected: core.realtime_connected.clone(),
    };
    use crate::realtime::EventListener;
    for _ in 0..5 {
        l.on_event(crate::realtime::RealtimeEvent {
            event_type: "order.created".into(),
            data: "{}".into(),
        });
    }
    tokio::time::sleep(crate::scheduler::NUDGE_DEBOUNCE + Duration::from_millis(400)).await;
    assert_eq!(
        stub.requests("/sync/pull").len(),
        1,
        "five events, one pull"
    );
    l.on_connection_changed(false);
    assert!(core.scheduler.poll_running.load(Ordering::SeqCst));
    assert!(!core.realtime_live());
}

#[tokio::test]
async fn enqueue_and_pull_outcomes_notify_subscribers() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let mut sub = core.store.subscribe_changes();
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "x".into(),
            op_type: "cash_movement".into(),
            idempotency_key: "x".into(),
            payload: "{}".into(),
            event_at: "t".into(),
            ..Default::default()
        })
        .unwrap();
    let got = sub.next(Duration::from_millis(5)).await.unwrap();
    assert!(
        got.contains(&changes::OUTBOX.to_string())
            && got.contains(&changes::CASH_MOVEMENTS.to_string())
    );
}

// ── Phase 2: shifts/tills, orders and cash on the ledger read path ──────────

pub(crate) fn seed_methods(core: &crate::MadarCore) {
    core.store
        .kv_put(
            menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"},
                 {"id":"00000000-0000-0000-0000-0000000000e2","name":"Card","is_cash":false,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"##,
        )
        .unwrap();
}

pub(crate) async fn ring(
    core: &crate::MadarCore,
    price: i64,
    method_id: &str,
    tendered: i64,
) -> crate::checkout::ReceiptView {
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        price,
    )
    .unwrap();
    core.checkout(
        None,
        crate::checkout::CheckoutInput {
            sold_by: None,
            serve_split: None,
            payment_method_id: method_id.into(),
            amount_tendered_minor: tendered,
            tip_minor: 0,
            tip_payment_method_id: None,
            customer_name: None,
            notes: None,
            splits: vec![],
            loyalty_customer_id: None,
            dine_in: false,
            customer_id: None,
            loyalty_redemptions: vec![],
        },
    )
    .await
    .unwrap()
}

pub(crate) const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
const CARD: &str = "00000000-0000-0000-0000-0000000000e2";

/// A whole offline till: sell cash and card, pay out, void the cash sale, refund
/// part of the card sale, preview the close, close — every figure from the rows,
/// with no network at all.
#[tokio::test]
async fn an_offline_till_day_is_computed_from_its_rows() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    let till = core.open_till(10_000, None).await.unwrap().till.unwrap();
    let cash_sale = ring(&core, 1_000, CASH, 5_000).await;
    let card_sale = ring(&core, 2_500, CARD, 0).await;
    assert!(cash_sale.queued_offline && card_sale.queued_offline);
    core.record_cash_movement(-500, "milk".into(), Some("pay_out".into()), None)
        .await
        .unwrap();

    let report = core.till_report().await.unwrap();
    assert_eq!(
        report.expected_cash_minor,
        10_000 + cash_sale.total_minor - 500
    );
    assert!(
        !report.from_server,
        "queued work is not the server's figure yet"
    );
    assert_eq!(report.cash_out_minor, 500);

    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(orders.len(), 2);
    assert!(orders.iter().all(|o| o.status == "queued" && o.queued));
    let cash_row = orders
        .iter()
        .find(|o| o.total_minor == cash_sale.total_minor)
        .unwrap();

    core.void_order(cash_row.id.clone(), "mistake".into(), None, false)
        .await
        .unwrap();
    let report = core.till_report().await.unwrap();
    assert_eq!(
        report.expected_cash_minor,
        10_000 - 500,
        "the voided cash sale left the drawer"
    );
    assert_eq!(report.voided_amount_minor, cash_sale.total_minor);
    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(
        orders.iter().find(|o| o.id == cash_row.id).unwrap().status,
        "voided"
    );

    let movements = core.list_cash_movements().await.unwrap();
    assert_eq!(movements.len(), 1);
    assert_eq!(
        (movements[0].amount_minor, movements[0].kind.as_str()),
        (-500, "pay_out")
    );

    let preview = core.close_till_preview().await.unwrap();
    assert_eq!(preview.expected_cash_minor, 9_500);
    let cash_line = preview.methods.iter().find(|m| m.is_cash).unwrap();
    assert_eq!(cash_line.system_total_minor, 9_500);
    let card_line = preview.methods.iter().find(|m| m.method == "Card").unwrap();
    assert_eq!(card_line.system_total_minor, card_sale.total_minor);

    let outcome = core.close_till(9_500, None, vec![]).await.unwrap();
    assert!(outcome.queued);
    let tills = core.list_tills().await.unwrap();
    let t = tills.iter().find(|x| x.id == till.id).unwrap();
    assert!(!t.is_open && t.status == "closed");
    let z = core.till_report_for(till.id.clone()).await.unwrap();
    assert_eq!(z.expected_cash_minor, 9_500);
    assert_eq!(z.closing_cash_declared_minor, Some(9_500));
}

/// The replay answers each op; the answers fold into the rows, the sale never
/// leaves the list, and a snapshot that does not list it yet cannot remove it.
#[tokio::test]
async fn acked_sales_fold_and_survive_the_next_snapshot() {
    let stub = Stub::start(|r| {
        if r.path.starts_with("/sync/replay") {
            let body = r.json();
            let op = body["op"].as_str().unwrap_or("");
            return Some(match op {
                "open_till" => StubResponse::json(201, serde_json::json!({
                    "id": body["request"]["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
                    "teller_name": "Sara", "status": "open", "opening_cash": body["request"]["opening_cash"],
                    "opened_at": body["request"]["opened_at"], "opening_cash_was_edited": false,
                    "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0})),
                "create_order" => {
                    let req = &body["request"];
                    StubResponse::json(201, serde_json::json!({
                        "id": uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, req["idempotency_key"].as_str().unwrap().as_bytes()),
                        "branch_id": req["branch_id"], "till_id": req["till_id"], "shift_id": req["till_id"],
                        "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": req["order_ref"],
                        "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
                        "payment_legs": [], "subtotal": req["subtotal"], "tax_amount": req["tax_amount"],
                        "total_amount": req["total_amount"], "discount_amount": 0, "discount_value": 0, "delivery_fee": 0,
                        "created_at": req["created_at"], "items": []}))
                }
                _ => StubResponse::json(200, serde_json::json!({"id": uuid::Uuid::new_v4()})),
            });
        }
        if r.path.starts_with("/sync/pull") {
            // A snapshot taken before the sale committed: no orders at all.
            return Some(StubResponse::text(
                200,
                r#"{"full":true,"next":10,"has_more":false,"server_time":"2026-09-14T10:00:00Z","types":["till","order","cash_movement","refund"],"data":{"till":[],"order":[],"cash_movement":[],"refund":[]},"ledger_window":{"from":"2020-01-01T00:00:00Z"}}"#,
            ));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    let _till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    let sale = ring(&core, 700, CASH, 700).await;
    // The sale returns at once and sends in the background; wait for that send.
    let _ = core.drain_outbox().await;
    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(orders.len(), 1);
    assert_eq!(
        orders[0].order_number,
        Some(7),
        "the server's answer folded in"
    );
    assert!(!orders[0].queued);
    core.pull(false).await.unwrap();
    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(
        orders.len(),
        1,
        "the snapshot could not remove a freshly acked sale"
    );
    assert_eq!(
        core.till_report().await.unwrap().expected_cash_minor,
        1_000 + sale.total_minor
    );
}

/// A 429 from the replay route paces the drain: the op stays queued with its
/// retry budget intact, the pass stops, and the core resumes by itself once the
/// pause is over (the 1000-sale integration run dead-lettered every op past the
/// limiter's burst before this).
#[tokio::test]
async fn a_paced_drain_never_dead_letters_and_resumes_by_itself() {
    use std::sync::atomic::AtomicUsize;
    use std::sync::Arc;
    let refused = Arc::new(AtomicUsize::new(0));
    let r2 = refused.clone();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/sync/replay") {
            let body = r.json();
            // The first three sends are paced.
            if r2.fetch_add(1, Ordering::SeqCst) < 3 {
                return Some(StubResponse::json(429, serde_json::json!({"error": "Too many requests just now."})));
            }
            return Some(match body["op"].as_str().unwrap_or("") {
                "open_till" => StubResponse::json(201, serde_json::json!({
                    "id": body["request"]["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
                    "teller_name": "Sara", "status": "open", "opening_cash": body["request"]["opening_cash"],
                    "opened_at": body["request"]["opened_at"], "opening_cash_was_edited": false,
                    "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0})),
                _ => StubResponse::json(200, serde_json::json!({"id": uuid::Uuid::new_v4()})),
            });
        }
        if r.path.starts_with("/sync/pull") {
            return Some(StubResponse::text(200, r#"{"full":true,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","types":[],"data":{}}"#));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    core.open_till(1_000, None).await.unwrap();
    core.drain_outbox().await.unwrap();
    let s = core.sync_status();
    assert_eq!(
        (s.pending_outbox, s.dead_outbox),
        (1, 0),
        "paced, not rejected: {s:?}"
    );
    let attempts: i64 = core
        .store
        .with_conn(|c| Ok(c.query_row("SELECT attempts FROM outbox", [], |r| r.get(0))?))
        .unwrap();
    assert_eq!(attempts, 0, "pacing burns no retry budget");
    assert!(
        core.current_session().unwrap().online,
        "a paced server is reachable, not offline"
    );
    // Nobody calls sync: the core's own resume nudges drain it.
    for _ in 0..60 {
        if core.sync_status().pending_outbox == 0 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    let s = core.sync_status();
    assert_eq!((s.pending_outbox, s.dead_outbox), (0, 0), "{s:?}");
    let sends = stub.requests("/sync/replay");
    assert_eq!(sends.len(), 4, "three paced sends, one that landed");
    assert!(sends.iter().all(|r| r.method == "POST"));
}

// ── Phases 3–4: the floor-side boards from the synced rows ──────────────────

fn seed_rows(core: &crate::MadarCore, rows: &[(&str, serde_json::Value)]) {
    core.store
        .with_conn(|c| {
            for (ty, v) in rows {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                    rusqlite::params![ty, v["id"].as_str().unwrap(), testkit::BRANCH, v.to_string()],
                )?;
            }
            Ok(())
        })
        .unwrap();
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            "2026-09-14T08:00:00Z",
        )
        .unwrap();
}

fn uid(label: &str) -> String {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, label.as_bytes()).to_string()
}

/// With the rows synced and NO network at all, every board reads — bills with
/// this device's queued work applied, the kitchen per station, the delivery
/// queue by status with the synced prep minutes, today's arrivals.
#[tokio::test]
async fn the_boards_read_offline_from_the_synced_rows() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let now = madar_time::OffsetDateTime::now_utc();
    let bill = madar_api::models::OpenTicketView {
        id: uuid::Uuid::parse_str(&uid("bill-1")).unwrap(),
        status: "open".into(),
        subtotal: 4_200,
        opened_at: now.rfc3339_z(),
        ..Default::default()
    };
    let mut settled_here = bill.clone();
    settled_here.id = uuid::Uuid::parse_str(&uid("bill-2")).unwrap();

    let station = uuid::Uuid::parse_str(&uid("grill")).unwrap();
    let line = madar_api::models::KitchenTicketItemView {
        id: uuid::Uuid::parse_str(&uid("kt-1-line")).unwrap(),
        station_id: Some(Some(station)),
        qty: 1,
        ..Default::default()
    };
    let kt = madar_api::models::KitchenTicketView {
        id: uuid::Uuid::parse_str(&uid("kt-1")).unwrap(),
        status: "open".into(),
        created_at: now.rfc3339_z(),
        items: vec![line],
        ..Default::default()
    };
    let mut closed_kt = kt.clone();
    closed_kt.id = uuid::Uuid::parse_str(&uid("kt-2")).unwrap();
    closed_kt.closed_at = Some(Some(now.rfc3339_z()));

    let delivery = |label: &str, status: &str| {
        serde_json::json!({"id": uid(label), "branch_id": testkit::BRANCH, "status": status, "channel": "pickup",
            "cart": {"lines": []}, "customer_name": "C", "customer_phone": "0100", "created_at": now.rfc3339(),
            "delivery_fee": 0, "extra_prep_minutes": 0, "otp_verified": true, "subtotal": 1000, "total": 1000})
    };
    let booking = |label: &str, status: &str, starts: madar_time::OffsetDateTime| {
        serde_json::json!({"id": uid(label), "branch_id": testkit::BRANCH, "status": status, "party_size": 2,
            "starts_at": starts.rfc3339(), "ends_at": (starts + madar_time::Duration::hours(1)).rfc3339(),
            "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(), "guest_name": "G", "guest_phone": "0101",
            "created_at": now.rfc3339(), "updated_at": now.rfc3339(), "locale": "en", "needs_table": false,
            "phone_verified": true, "source": "host", "table_ids": [], "table_labels": []})
    };
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    // Bookings at fixed hours of the branch's day, so the test reads the same
    // at any time of day (an offset from now crosses midnight late at night).
    let today = madar_time::today_in(crate::time_compat::testing::zone("UTC"), now);
    let at = |day: madar_time::Date, hm: &str| {
        madar_time::testing::wall(crate::time_compat::testing::zone("UTC"), day, hm)
    };
    seed_rows(
        &core,
        &[
            ("open_ticket", serde_json::to_value(&bill).unwrap()),
            ("open_ticket", serde_json::to_value(&settled_here).unwrap()),
            ("kitchen_ticket", serde_json::to_value(&kt).unwrap()),
            ("kitchen_ticket", serde_json::to_value(&closed_kt).unwrap()),
            ("delivery", delivery("d-new", "received")),
            ("delivery", delivery("d-done", "delivered")),
            (
                "booking",
                booking("b-today", "confirmed", at(today, "12:00")),
            ),
            (
                "booking",
                booking("b-no-show", "confirmed", at(today, "12:30")),
            ),
            (
                "booking",
                booking(
                    "b-tomorrow",
                    "confirmed",
                    at(today.next_day().unwrap(), "12:00"),
                ),
            ),
            (
                "branch_settings",
                serde_json::json!({"id": testkit::BRANCH, "delivery_prep_minutes": 35}),
            ),
        ],
    );
    // This device settled one bill and marked one booking a no-show, both queued.
    core.store
        .enqueue(&store::NewOutboxOp {
            id: format!("{}:settle", uid("bill-2")),
            op_type: "settle_open_ticket".into(),
            idempotency_key: "s".into(),
            payload: serde_json::json!({"ticket_id": uid("bill-2"), "request": {}}).to_string(),
            event_at: now.rfc3339(),
            user_id: Some(testkit::TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    core.no_show_booking(uid("b-no-show")).unwrap();

    let bills = core.list_open_tickets().await.unwrap();
    assert_eq!(
        bills.iter().map(|b| b.id.clone()).collect::<Vec<_>>(),
        vec![uid("bill-1")]
    );
    assert_eq!(
        core.get_ticket(uid("bill-1")).await.unwrap().subtotal_minor,
        4_200
    );

    let all = core.kds_list(None).await.unwrap();
    assert_eq!(all.len(), 1, "a closed kitchen ticket is off the board");
    assert_eq!(
        core.kds_list(Some(station.to_string()))
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        core.kds_list(Some(uid("bar"))).await.unwrap().len(),
        0,
        "nothing for another station"
    );

    let queue = core
        .list_delivery_orders(Some("received,confirmed".into()))
        .await
        .unwrap();
    assert_eq!(queue.len(), 1);
    assert_eq!(core.list_delivery_orders(None).await.unwrap().len(), 2);
    assert_eq!(
        core.prep_minutes(),
        35,
        "prep minutes from the synced branch settings"
    );

    let arrivals = core.list_arrivals().unwrap();
    assert_eq!(
        arrivals.iter().map(|b| b.id.clone()).collect::<Vec<_>>(),
        vec![uid("b-today"), uid("b-no-show")],
        "a no-show stays, last: they may still walk in"
    );
    assert_eq!(arrivals[1].status, "no_show");

    let notice = core
        .open_bills_notice()
        .await
        .unwrap()
        .expect("one bill open");
    assert_eq!(
        (notice.open_bills_count, notice.open_bills_amount_minor),
        (1, 4_200),
        "the bill paid here is not left open"
    );
}

/// Today's arrivals are the branch's today on the till's server-corrected
/// clock, like every other "today" the till reads: a device clock two days
/// behind still lists the bookings of the day the branch is in, not the
/// device's day.
#[tokio::test]
async fn arrivals_are_todays_on_the_corrected_clock_not_the_devices() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let tz = madar_time::DEFAULT_ZONE;
    core.store
        .kv_put(
            crate::checkout::KEY_BRANCH_TZ,
            madar_time::DEFAULT_ZONE_NAME,
        )
        .unwrap();
    core.clock_skew_secs.store(2 * 86_400, Ordering::Relaxed);
    let device_day = madar_time::today_in(tz, madar_time::OffsetDateTime::now_utc());
    let branch_day = madar_time::today_in(
        tz,
        madar_time::OffsetDateTime::now_utc() + madar_time::Duration::days(2),
    );
    assert_ne!(device_day, branch_day);
    let booking = |label: &str, day: madar_time::Date| {
        let starts = madar_time::testing::wall(tz, day, "12:00");
        serde_json::json!({"id": uid(label), "branch_id": testkit::BRANCH, "status": "confirmed", "party_size": 2,
            "starts_at": starts.rfc3339(), "ends_at": (starts + madar_time::Duration::hours(1)).rfc3339(),
            "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(), "guest_name": "G", "guest_phone": "0101",
            "created_at": starts.rfc3339(), "updated_at": starts.rfc3339(), "locale": "en", "needs_table": false,
            "phone_verified": true, "source": "host", "table_ids": [], "table_labels": []})
    };
    seed_rows(
        &core,
        &[
            ("booking", booking("b-branch-day", branch_day)),
            ("booking", booking("b-device-day", device_day)),
        ],
    );
    let arrivals = core.list_arrivals().unwrap();
    assert_eq!(
        arrivals.iter().map(|b| b.id.clone()).collect::<Vec<_>>(),
        vec![uid("b-branch-day")]
    );
}

/// The Metrics screen's "today" is the branch's today on the server-corrected
/// clock, online (the day asked of the server) and on the device: a device
/// clock two days behind still reads the day the branch is in.
#[tokio::test]
async fn metrics_today_is_the_branch_day_on_the_corrected_clock() {
    let stub = Stub::start(|_| Some(StubResponse::json(503, serde_json::json!({})))).await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    grant_customers(&core, &[crate::metrics::CAP]);
    let tz = madar_time::DEFAULT_ZONE;
    core.store
        .kv_put(
            crate::checkout::KEY_BRANCH_TZ,
            madar_time::DEFAULT_ZONE_NAME,
        )
        .unwrap();
    core.clock_skew_secs.store(2 * 86_400, Ordering::Relaxed);
    let device_day = madar_time::today_in(tz, madar_time::OffsetDateTime::now_utc());
    let branch_day = madar_time::today_in(
        tz,
        madar_time::OffsetDateTime::now_utc() + madar_time::Duration::days(2),
    )
    .to_string();
    assert_ne!(device_day.to_string(), branch_day);

    let online = core.pos_metrics("today".into(), None, None).await.unwrap();
    let asked = stub.requests("/reports/branches/");
    assert_eq!(asked.len(), 1, "the server was asked once");
    assert!(
        asked[0].path.contains(&format!("from={branch_day}")),
        "{}",
        asked[0].path
    );
    assert!(
        asked[0].path.contains(&format!("to={branch_day}")),
        "{}",
        asked[0].path
    );
    assert_eq!(
        (online.from_date.as_str(), online.to_date.as_str()),
        (branch_day.as_str(), branch_day.as_str())
    );

    let device = core
        .pos_metrics_on_device("today".into(), None, None)
        .unwrap();
    assert_eq!(
        (device.from_date.as_str(), device.to_date.as_str()),
        (branch_day.as_str(), branch_day.as_str())
    );
}

/// The gaps the feed now carries reach the till: the person's grants, the
/// branch-effective addons (a disabled one is not offered) and the prep minutes
/// — and a server that does not send addons yet leaves the fetched list alone.
#[tokio::test]
async fn permissions_addons_and_prep_minutes_arrive_with_the_feed() {
    let with_addons = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let flag = with_addons.clone();
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let mut types: Vec<&str> = crate::sync_pull::REQUIRED_TYPES.to_vec();
        let mut data = serde_json::Map::new();
        for t in &types {
            data.insert(t.to_string(), serde_json::json!([]));
        }
        data.insert("teller".into(), serde_json::json!([{"id": testkit::TELLER, "user_id": testkit::TELLER, "name": "Sara",
            "role": "teller", "is_active": true, "permissions": ["orders:create", "tills:update"], "seq": 3}]));
        data.insert("branch_settings".into(), serde_json::json!([{"id": testkit::BRANCH, "delivery_prep_minutes": 25, "seq": 4}]));
        if flag.load(std::sync::atomic::Ordering::SeqCst) {
            types.push("addon_item");
            data.insert("addon_item".into(), serde_json::json!([
                {"id": uid("oat"), "name": "Oat", "addon_type": "milk", "default_price": 1500, "is_active": true, "is_available": true, "ingredients": [], "seq": 5},
                {"id": uid("soy"), "name": "Soy", "addon_type": "milk", "default_price": 1200, "is_active": true, "is_available": false, "ingredients": [], "seq": 6}]));
        }
        Some(StubResponse::json(200, serde_json::json!({"full": true, "next": 9, "has_more": false,
            "server_time": "2026-09-14T10:00:00Z", "types": types, "data": data,
            "ledger_window": {"from": "2026-09-12T10:00:00Z"}})))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(menu::K_ADDONS, r#"[{"id":"fetched"}]"#)
        .unwrap();
    assert!(
        !core.has_permission("anything".into(), "at_all".into()),
        "unloaded grants deny all but selling"
    );
    assert!(
        core.has_permission("orders".into(), "create".into()),
        "selling continues while unloaded"
    );
    core.pull(true).await.unwrap();
    assert!(core.has_permission("orders".into(), "create".into()));
    assert!(
        !core.has_permission("orders".into(), "delete".into()),
        "the feed's grants replace the optimistic gate"
    );
    assert_eq!(
        core.store
            .kv_get(crate::K_DELIVERY_PREP_MINUTES)
            .unwrap()
            .as_deref(),
        Some("25")
    );
    assert_eq!(
        core.store.kv_get(menu::K_ADDONS).unwrap().as_deref(),
        Some(r#"[{"id":"fetched"}]"#),
        "no addon type: untouched"
    );

    with_addons.store(true, std::sync::atomic::Ordering::SeqCst);
    core.pull(true).await.unwrap();
    let addons: Vec<serde_json::Value> =
        serde_json::from_str(&core.store.kv_get(menu::K_ADDONS).unwrap().unwrap()).unwrap();
    assert_eq!(addons.len(), 1, "the branch-disabled addon is not offered");
    assert_eq!(addons[0]["name"], "Oat");
    assert!(addons[0].get("is_available").is_none() && addons[0].get("seq").is_none());
}

/// Discounts were DOUBLE-SOURCED: the checksum self-heal validated the feed's
/// discount rows, but every consumer (the cart, the discount sheet, checkout)
/// reads the kv mirror — and nothing rebuilt that mirror from the feed. So a
/// preset deleted on the server kept being offered on the till, indefinitely,
/// while the feed and the checksum both said everything was fine.
#[tokio::test]
async fn a_discount_deleted_on_the_server_stops_being_offered() {
    let present = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true));
    let flag = present.clone();
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let mut types: Vec<&str> = crate::sync_pull::REQUIRED_TYPES.to_vec();
        types.push("discount");
        let mut data = serde_json::Map::new();
        for t in &types {
            data.insert(t.to_string(), serde_json::json!([]));
        }
        let rows = if flag.load(std::sync::atomic::Ordering::SeqCst) {
            serde_json::json!([{ "id": uid("staff"), "name": "Staff 20%", "kind": "percent",
                                 "value": 20, "is_active": true, "seq": 5 }])
        } else {
            serde_json::json!([])
        };
        data.insert("discount".into(), rows);
        Some(StubResponse::json(
            200,
            serde_json::json!({"full": true, "next": 9, "has_more": false,
                "server_time": "2026-09-14T10:00:00Z", "types": types, "data": data,
                "ledger_window": {"from": "2026-09-12T10:00:00Z"}}),
        ))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;

    core.pull(true).await.unwrap();
    let offered: Vec<serde_json::Value> =
        serde_json::from_str(&core.store.kv_get(menu::K_DISCOUNTS).unwrap().unwrap()).unwrap();
    assert_eq!(offered.len(), 1, "the feed's preset reaches the mirror");
    assert_eq!(offered[0]["name"], "Staff 20%");

    // The manager deletes it on the dashboard.
    present.store(false, std::sync::atomic::Ordering::SeqCst);
    core.pull(true).await.unwrap();
    let offered: Vec<serde_json::Value> =
        serde_json::from_str(&core.store.kv_get(menu::K_DISCOUNTS).unwrap().unwrap()).unwrap();
    assert!(
        offered.is_empty(),
        "a deleted preset must stop being offered: {offered:?}"
    );
}

// ── The item sheet's modifier groups ride the feed (T1 sheet-cache regression) ──
//
// An item sold with one tap; the owner attaches a REQUIRED group to it on the
// dashboard. The pull brought the `menu_item` row (the `SyncItem` shape
// `/catalog/sync` returns, groups included) within seconds, but the sheet read
// its groups only from the `/catalog/sync` mirror, which only a manual sync
// rewrites: the next tap still quick-added the item without its pick.

/// A pull that serves the one sandwich row with `groups()` as its modifier
/// groups, and records nothing else. `/catalog/sync` and `/menu-items` are
/// never answered: a test that reaches them has touched the network for a read.
async fn sandwich_feed(groups: std::sync::Arc<std::sync::Mutex<serde_json::Value>>) -> Stub {
    Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let types: Vec<&str> = crate::sync_pull::REQUIRED_TYPES.to_vec();
        let mut data = serde_json::Map::new();
        for t in &types {
            data.insert(t.to_string(), serde_json::json!([]));
        }
        data.insert(
            "menu_item".into(),
            serde_json::json!([{ "id": uid("sandwich"), "name": "Chicken sweet chili", "name_translations": {},
                "category_id": null, "kind": "item", "meal": null, "combo": null, "image_hash": null,
                "channel_prices": {},
                "sizes": [{ "id": uid("sandwich-one"), "label": "Regular", "price": 9_000, "is_available": true }],
                "modifier_groups": groups.lock().unwrap().clone(), "seq": 7 }]),
        );
        Some(StubResponse::json(
            200,
            serde_json::json!({"full": true, "next": 9, "has_more": false,
                "server_time": "2026-09-14T10:00:00Z", "types": types, "data": data,
                "ledger_window": {"from": "2026-09-12T10:00:00Z"}}),
        ))
    })
    .await
}

/// The dashboard's "Bread" group as the feed ships it (option recipes stripped).
fn bread_group(required: bool, brown_price: i64) -> serde_json::Value {
    let opt = |label: &str, name: &str, price: i64| {
        serde_json::json!({ "id": uid(label), "name": name, "price": price, "is_available": true,
            "replaces_ingredient_id": null, "is_default": false })
    };
    serde_json::json!({ "group_id": uid("bread"), "name": "Bread", "name_translations": {"ar": "الخبز"},
        "selection_type": "single", "min": i32::from(required), "max": 1, "is_required": required,
        "legacy_addon_type": null, "effect": "adds", "swap_category_id": null, "swap_category_slug": null,
        "options": [opt("white", "White bread", 0), opt("brown", "Brown bread", brown_price)] })
}

/// The catalogue as the last manual sync left it: the sandwich (one size, no
/// slots) in the menu mirror, and the `/catalog/sync` mirror at revision 5
/// with `groups` on it.
fn seed_sandwich_catalog(core: &crate::MadarCore, groups: serde_json::Value) {
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &serde_json::json!([{ "id": uid("sandwich"), "org_id": testkit::ORG, "name": "Chicken sweet chili",
                "name_translations": {}, "description_translations": {}, "base_price": 9_000, "is_active": true,
                "sizes": [], "addon_slots": [], "allowed_addon_ids": [], "optional_fields": [], "recipes": [] }])
            .to_string(),
        )
        .unwrap();
    core.store.kv_put(menu::K_ADDONS, "[]").unwrap();
    core.store
        .kv_put(
            menu::K_UNIFIED,
            &serde_json::json!({ "catalog_revision": 5, "changed": true, "ingredients": [],
                "items": [{ "id": uid("sandwich"), "name": "Chicken sweet chili", "name_translations": {},
                    "category_id": null, "kind": "item", "sizes": [], "modifier_groups": groups }] })
            .to_string(),
        )
        .unwrap();
    core.invalidate_catalog_cache();
}

/// What the tap reads: does the item need its sheet (a required pick)?
fn needs_a_pick(core: &crate::MadarCore) -> bool {
    core.list_item_modifier_groups(uid("sandwich"))
        .unwrap()
        .iter()
        .any(|g| g.is_required || g.min_selections > 0)
}

#[tokio::test]
async fn a_required_group_attached_on_the_dashboard_reaches_the_sheet_with_the_pull() {
    let groups = std::sync::Arc::new(std::sync::Mutex::new(serde_json::json!([])));
    let stub = sandwich_feed(groups.clone()).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_sandwich_catalog(&core, serde_json::json!([]));
    core.pull(true).await.unwrap();
    assert!(!needs_a_pick(&core), "one tap while nothing is attached");

    // The owner attaches a REQUIRED bread group; the pull brings the row.
    *groups.lock().unwrap() = serde_json::json!([bread_group(true, 500)]);
    let mut ticks = core.store.subscribe_changes();
    core.pull(true).await.unwrap();

    let sheet = core.list_item_modifier_groups(uid("sandwich")).unwrap();
    let bread = sheet
        .iter()
        .find(|g| g.group_id == uid("bread"))
        .unwrap_or_else(|| panic!("the pulled group reaches the sheet: {sheet:?}"));
    assert!(bread.is_required && bread.min_selections >= 1, "{bread:?}");
    assert_eq!(bread.name, "Bread");
    assert_eq!(
        bread
            .options
            .iter()
            .map(|o| (o.name.as_str(), o.charged_price_minor))
            .collect::<Vec<_>>(),
        vec![("White bread", 0), ("Brown bread", 500)]
    );
    assert!(needs_a_pick(&core), "the next tap opens the sheet");
    let refused = core
        .validate_item_selections(uid("sandwich"), vec![], vec![])
        .unwrap();
    assert_eq!(refused.len(), 1, "no bread picked is refused: {refused:?}");
    // The catalogue tick still fires, so the till forgets its one-tap answer.
    let batch = tokio::time::timeout(Duration::from_secs(2), ticks.next(Duration::ZERO))
        .await
        .unwrap()
        .unwrap();
    assert!(
        batch
            .iter()
            .any(|t| t == changes::CATALOG || t == changes::ALL),
        "{batch:?}"
    );

    // An edit to the group (a price, the pick made optional) lands the same way.
    *groups.lock().unwrap() = serde_json::json!([bread_group(false, 700)]);
    core.pull(true).await.unwrap();
    let bread = core
        .list_item_modifier_groups(uid("sandwich"))
        .unwrap()
        .into_iter()
        .find(|g| g.group_id == uid("bread"))
        .expect("the group is still attached");
    assert!(!bread.is_required && bread.min_selections == 0, "{bread:?}");
    assert_eq!(bread.options[1].charged_price_minor, 700);

    assert!(
        stub.requests("/catalog").is_empty(),
        "no catalogue read went to the network"
    );
    assert!(
        stub.requests("/menu-items").is_empty(),
        "no catalogue read went to the network"
    );
}

#[tokio::test]
async fn a_group_detached_on_the_dashboard_leaves_the_sheet_with_the_pull() {
    let groups = std::sync::Arc::new(std::sync::Mutex::new(serde_json::json!([])));
    let stub = sandwich_feed(groups.clone()).await;
    let core = testkit::online_core(&stub.base, "").await;
    // The last manual sync saw the bread group attached, and the tap asked for it.
    seed_sandwich_catalog(&core, serde_json::json!([bread_group(true, 500)]));
    assert!(needs_a_pick(&core));

    // The owner detaches it; the pull brings the row with no groups.
    core.pull(true).await.unwrap();
    let sheet = core.list_item_modifier_groups(uid("sandwich")).unwrap();
    assert!(
        sheet.iter().all(|g| g.group_id != uid("bread")),
        "a group the feed no longer lists is off the sheet: {sheet:?}"
    );
    assert!(!needs_a_pick(&core), "one tap again");
    assert!(core
        .validate_item_selections(uid("sandwich"), vec![], vec![])
        .unwrap()
        .is_empty());
    assert!(stub.requests("/catalog").is_empty() && stub.requests("/menu-items").is_empty());
}

/// A pull that serves `items()` as the branch's menu, and one category row.
async fn menu_feed(items: std::sync::Arc<std::sync::Mutex<serde_json::Value>>) -> Stub {
    Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let types: Vec<&str> = crate::sync_pull::REQUIRED_TYPES.to_vec();
        let mut data = serde_json::Map::new();
        for t in &types {
            data.insert(t.to_string(), serde_json::json!([]));
        }
        data.insert("menu_item".into(), items.lock().unwrap().clone());
        data.insert(
            "category".into(),
            serde_json::json!([{ "id": uid("drinks"), "name": "Cold drinks", "name_translations": {},
                "is_active": true, "display_order": 1, "seq": 3 }]),
        );
        Some(StubResponse::json(
            200,
            serde_json::json!({"full": true, "next": 9, "has_more": false,
                "server_time": "2026-09-14T10:00:00Z", "types": types, "data": data,
                "ledger_window": {"from": "2026-09-12T10:00:00Z"}}),
        ))
    })
    .await
}

/// A `menu_item` feed row; `sizes` are (label, price, on at this branch).
fn feed_item(name: &str, sizes: &[(&str, i64, bool)]) -> serde_json::Value {
    let sizes: Vec<_> = sizes
        .iter()
        .map(|(label, price, on)| {
            serde_json::json!({ "id": uid(&format!("{name}-{label}")), "label": label,
                "price": price, "is_available": on })
        })
        .collect();
    serde_json::json!({ "id": uid(name), "name": name, "name_translations": {},
        "category_id": uid("drinks"), "kind": "item", "meal": null, "combo": null,
        "image_hash": null, "channel_prices": {}, "sizes": sizes, "modifier_groups": [], "seq": 7 })
}

/// The same item as the last catalogue refresh stored it; `sizes` are
/// (label, catalogue price, this branch's own price).
fn stored_item(name: &str, sizes: &[(&str, i64, Option<i64>)]) -> serde_json::Value {
    let one = sizes.iter().find(|s| s.0 == "one_size");
    let lowest = sizes.iter().map(|s| s.1).min().unwrap();
    let shown: Vec<_> = sizes
        .iter()
        .filter(|s| s.0 != "one_size")
        .map(|(label, price, branch)| {
            serde_json::json!({ "id": uid(&format!("{name}-{label}")), "label": label,
                "price_override": branch.unwrap_or(*price), "is_active": true })
        })
        .collect();
    let priced: Vec<_> = sizes
        .iter()
        .map(|(label, price, branch)| {
            serde_json::json!({ "label": label, "price": price, "is_active": true,
                "branch_price": branch.filter(|_| *label != "one_size") })
        })
        .collect();
    let branch_price = one.and_then(|s| s.2);
    serde_json::json!({ "id": uid(name), "name": name, "name_translations": {},
        "description": "Kept", "description_translations": {}, "category_id": uid("drinks"),
        "base_price": branch_price.unwrap_or(lowest), "is_active": true, "kind": "item",
        "sizes": shown, "addon_slots": [], "allowed_addon_ids": [], "optional_fields": [],
        "recipes": [{ "ingredient_name": "Sugar", "ingredient_unit": "g", "quantity_used": 5 }],
        "pricing": { "id": uid(name), "branch_price": branch_price, "sizes": priced } })
}

/// A price, a size, a name or an item switched off in the dashboard is on the
/// grid and in the cart with the pull, not on the next manual sync.
#[tokio::test]
async fn the_menu_and_its_prices_follow_the_pull() {
    let feed = std::sync::Arc::new(std::sync::Mutex::new(serde_json::json!([
        feed_item("Cola", &[("one_size", 3_500, true)]),
        feed_item("Water", &[("one_size", 1_200, true)]),
        feed_item(
            "Latte",
            &[
                ("Small", 5_500, true),
                ("Medium", 6_500, true),
                ("Large", 8_000, true)
            ]
        ),
        feed_item("Cookie", &[("one_size", 2_500, true)]),
        feed_item("Juice", &[("one_size", 4_000, true)]),
    ])));
    let stub = menu_feed(feed.clone()).await;
    let core = testkit::online_core(&stub.base, "").await;
    let stored = serde_json::json!([
        stored_item("Cola", &[("one_size", 3_500, None)]),
        stored_item("Water", &[("one_size", 1_000, Some(1_200))]),
        stored_item(
            "Latte",
            &[
                ("Small", 5_500, None),
                ("Medium", 6_500, None),
                ("Large", 7_500, Some(8_000))
            ]
        ),
        stored_item("Cookie", &[("one_size", 2_500, None)]),
        stored_item("Juice", &[("one_size", 4_000, None)]),
    ])
    .to_string();
    core.store.kv_put(menu::K_MENU_ITEMS, &stored).unwrap();
    core.store.kv_put(menu::K_ADDONS, "[]").unwrap();
    core.store
        .kv_put(
            menu::K_CATEGORIES,
            &serde_json::json!([{ "id": uid("drinks"), "name": "Drinks", "is_active": true }])
                .to_string(),
        )
        .unwrap();
    core.pull(true).await.unwrap();
    assert_eq!(
        core.store.kv_get(menu::K_MENU_ITEMS).unwrap().unwrap(),
        stored,
        "a feed that says the same rewrites nothing"
    );
    assert_eq!(core.list_categories().unwrap()[0].name, "Cold drinks");
    let on_sale = |name: &str| {
        let items = core.list_menu_items().unwrap();
        items.into_iter().find(|i| i.name == name && i.is_active)
    };
    let rings = |name: &str, size: Option<&str>| {
        core.cart_add_configured(
            None,
            uid(name),
            size.map(Into::into),
            vec![],
            vec![],
            1,
            None,
        )
        .unwrap()
        .into_iter()
        .rfind(|l| l.name == name)
        .unwrap()
        .unit_price_minor
    };
    assert_eq!(rings("Cola", None), 3_500);

    *feed.lock().unwrap() = serde_json::json!([
        feed_item("Cola", &[("one_size", 5_000, true)]),
        feed_item("Water", &[("one_size", 1_500, true)]),
        // Medium removed, Small re-priced, the branch's own Large re-priced,
        // a new Mega.
        feed_item(
            "Latte",
            &[
                ("Small", 6_000, true),
                ("Large", 9_000, true),
                ("Mega", 9_900, true)
            ]
        ),
        // The Cookie is switched off for the shop, the Juice for this branch.
        feed_item("Juice", &[("one_size", 4_000, false)]),
        feed_item("Tea", &[("one_size", 2_000, true)]),
    ]);
    core.pull(true).await.unwrap();

    assert_eq!(
        core.cart_lines(None).unwrap()[0].unit_price_minor,
        3_500,
        "a line already in the cart keeps the price it was added at"
    );
    core.cart_clear(None).unwrap();
    for (name, size, price) in [
        ("Cola", None, 5_000),
        ("Water", None, 1_500),
        ("Latte", Some("Small"), 6_000),
        ("Latte", Some("Large"), 9_000),
        ("Latte", Some("Mega"), 9_900),
        ("Tea", None, 2_000),
    ] {
        let shown = on_sale(name).unwrap_or_else(|| panic!("{name} is on sale"));
        let shown = size.map_or(shown.base_price_minor, |l| {
            let z = shown.sizes.iter().find(|z| z.label == l && z.is_active);
            z.unwrap().price_minor
        });
        assert_eq!(
            (shown, rings(name, size)),
            (price, price),
            "{name} {size:?}"
        );
        core.cart_clear(None).unwrap();
    }
    let latte = on_sale("Latte").unwrap();
    assert!(latte
        .sizes
        .iter()
        .any(|z| z.label == "Medium" && !z.is_active));
    assert_eq!(latte.recipes.len(), 1, "what the feed has not, stays");
    assert_eq!(latte.description.as_deref(), Some("Kept"));
    assert!(on_sale("Cookie").is_none() && on_sale("Juice").is_none());
    assert!(stub.requests("/menu-items").is_empty(), "no network read");

    // Switched on again: it comes back whole.
    feed.lock()
        .unwrap()
        .as_array_mut()
        .unwrap()
        .push(feed_item("Cookie", &[("one_size", 2_500, true)]));
    core.pull(true).await.unwrap();
    assert_eq!(on_sale("Cookie").unwrap().recipes.len(), 1);
}

/// A group deleted on the dashboard is soft-deleted (`is_active=false`) and
/// its attachment row stays: the feed and `/catalog/sync` drop it, but the
/// legacy `/menu-items` slot view does not, so the menu mirror still carries
/// it as a REQUIRED slot. An item the unified catalogue lists with no groups
/// then fell back to that slot and opened the sheet on a pick that no longer
/// exists (T1: the deleted "Glass" group on a freshly wiped till).
#[tokio::test]
async fn a_deleted_group_never_comes_back_as_required_from_a_stale_legacy_slot() {
    let groups = std::sync::Arc::new(std::sync::Mutex::new(serde_json::json!([])));
    let stub = sandwich_feed(groups).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_sandwich_catalog(&core, serde_json::json!([]));
    // The menu mirror as the legacy route serves it: the deleted group's slot,
    // its options still in the addon list.
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &serde_json::json!([{ "id": uid("sandwich"), "org_id": testkit::ORG, "name": "Chicken sweet chili",
                "name_translations": {}, "description_translations": {}, "base_price": 9_000, "is_active": true,
                "sizes": [], "allowed_addon_ids": [], "optional_fields": [], "recipes": [],
                "addon_slots": [{ "id": uid("glass-slot"), "label": "Glass", "label_translations": {"ar": "الكأس"},
                    "addon_type": "glass", "is_required": true, "min_selections": 1, "max_selections": 1 }] }])
            .to_string(),
        )
        .unwrap();
    let glass = |label: &str, name: &str| {
        serde_json::json!({ "id": uid(label), "name": name, "name_translations": {}, "addon_type": "glass",
            "default_price": 0, "is_active": true, "ingredients": [] })
    };
    core.store
        .kv_put(
            menu::K_ADDONS,
            &serde_json::json!([glass("tall", "Tall"), glass("short", "Short")]).to_string(),
        )
        .unwrap();
    core.invalidate_catalog_cache();

    core.pull(true).await.unwrap();
    let sheet = core.list_item_modifier_groups(uid("sandwich")).unwrap();
    assert!(
        sheet
            .iter()
            .all(|g| !g.is_required && g.min_selections == 0),
        "no attached group, so nothing is required: {sheet:?}"
    );
    assert!(core
        .validate_item_selections(uid("sandwich"), vec![], vec![])
        .unwrap()
        .is_empty());
}

/// A till with nothing waiting is confirmed when someone looks at it, not at the
/// next ten-minute check: a "not confirmed yet" that stays is no longer read.
/// The screen never waits for it, ten looks are one request, one that failed is
/// made again by itself, and none is made offline or while something waits.
#[tokio::test]
async fn an_open_till_is_confirmed_when_it_is_looked_at() {
    use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
    let till_id = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
    let tid = till_id.clone();
    let asked = std::sync::Arc::new(AtomicUsize::new(0));
    let times = asked.clone();
    // The first ask fails; after it the server is well.
    let stub = Stub::start(move |r| {
        if !r.path.contains("/report") {
            return None;
        }
        if times.fetch_add(1, SeqCst) == 0 {
            return Some(StubResponse::json(503, serde_json::json!({})));
        }
        let mut rep =
            serde_json::to_value(madar_api::models::TillReportResponse::default()).unwrap();
        rep["till"]["id"] = serde_json::json!(tid.lock().unwrap().clone());
        rep["till"]["branch_id"] = serde_json::json!(testkit::BRANCH);
        rep["till"]["status"] = serde_json::json!("open");
        rep["till"]["opening_cash"] = serde_json::json!(1_000);
        rep["expected_cash"] = serde_json::json!(1_000);
        rep["as_of_seq"] = serde_json::json!(40);
        Some(StubResponse::json(200, rep))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    *till_id.lock().unwrap() = till.id.clone();
    let count = || asked.load(SeqCst);
    let later = |ms| tokio::time::sleep(Duration::from_millis(ms));

    // Its open is still queued: there is nothing to confirm.
    core.till_report().await.unwrap();
    later(300).await;
    assert_eq!(count(), 0);

    core.store
        .with_conn(|c| {
            c.execute("UPDATE outbox SET status='acked'", [])?;
            c.execute("UPDATE ledger_tills SET acked=0", [])?;
            Ok(())
        })
        .unwrap();
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "40",
        )
        .unwrap();
    // The ten-minute check has just been: it is not what answers.
    let now = madar_time::OffsetDateTime::now_utc().unix_millis();
    core.store
        .kv_put("ledger:parity_checked_at", &now.to_string())
        .unwrap();

    core.set_online(false);
    core.till_report().await.unwrap();
    later(300).await;
    assert_eq!(count(), 0, "offline: nothing is asked");

    core.set_online(true);
    for _ in 0..10 {
        assert!(!core.till_report().await.unwrap().from_server);
        core.close_till_preview().await.unwrap();
    }
    later(20).await;
    assert_eq!(count(), 1, "ten looks, one request");
    // It failed, and is made again with nobody looking.
    let mut waited = 0;
    while count() < 2 && waited < 5_000 {
        later(50).await;
        waited += 50;
    }
    later(100).await;
    let seen = core.till_report().await.unwrap();
    assert!(seen.from_server, "confirmed");
    assert_eq!(seen.expected_cash_minor, 1_000);
    for _ in 0..10 {
        core.till_report().await.unwrap();
    }
    later(300).await;
    assert_eq!(count(), 2, "nothing more to ask");
}

/// A server that keeps failing is asked a few times and left alone, until
/// somebody looks again.
#[tokio::test]
async fn a_till_that_cannot_be_confirmed_is_not_asked_for_ever() {
    let stub = Stub::start(|r| {
        r.path
            .contains("/report")
            .then(|| StubResponse::json(503, serde_json::json!({})))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.open_till(1_000, None).await.unwrap().till.unwrap();
    core.store
        .with_conn(|c| {
            c.execute("UPDATE outbox SET status='acked'", [])?;
            c.execute("UPDATE ledger_tills SET acked=0", [])?;
            Ok(())
        })
        .unwrap();
    core.set_online(true);
    let asked = || {
        let seen = stub.requests("/tills/");
        seen.iter().filter(|r| r.path.contains("/report")).count()
    };
    for round in 1..=2 {
        assert!(!core.till_report().await.unwrap().from_server);
        tokio::time::sleep(Duration::from_millis(3_000)).await;
        assert_eq!(asked(), round * 4, "look {round}");
    }
}

/// The production parity guard: a quiescent, complete till whose figures differ
/// from the server's report is logged.
#[tokio::test]
async fn the_money_parity_guard_logs_a_difference() {
    let till_id = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
    let tid = till_id.clone();
    let stub = Stub::start(move |r| {
        if r.path.contains("/report") {
            let id = tid.lock().unwrap().clone();
            let mut rep =
                serde_json::to_value(madar_api::models::TillReportResponse::default()).unwrap();
            rep["till"]["id"] = serde_json::json!(id);
            rep["till"]["branch_id"] = serde_json::json!(testkit::BRANCH);
            rep["till"]["status"] = serde_json::json!("open");
            rep["till"]["opening_cash"] = serde_json::json!(1_000);
            rep["expected_cash"] = serde_json::json!(999_999);
            rep["as_of_seq"] = serde_json::json!(40);
            return Some(StubResponse::json(200, rep));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    *till_id.lock().unwrap() = till.id.clone();
    core.store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='acked'", [])?))
        .unwrap();
    core.store
        .with_conn(|c| Ok(c.execute("UPDATE ledger_tills SET acked=0", [])?))
        .unwrap();
    // The device has pulled up to the report's horizon.
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "40",
        )
        .unwrap();
    core.set_online(true);

    // Before any server report: the report is the device's own, and says so.
    let local = core.till_report().await.unwrap();
    assert!(!local.from_server, "computed here, not the server's");
    assert_eq!(local.expected_cash_minor, 1_000);

    core.money_parity_check().await;
    assert!(!stub
        .requests(&format!("/tills/{}/report", till.id))
        .is_empty());
    assert!(core
        .recent_logs()
        .iter()
        .any(|l| l.message.contains("money") && l.message.contains("expected_cash")));
    // The mismatch switches the till's report to the server's.
    let served = core.till_report().await.unwrap();
    assert!(served.from_server);
    assert_eq!(
        served.expected_cash_minor, 999_999,
        "the server is the authority"
    );
    // Rate-limited: a second check right away does not ask again.
    let asked = stub.requests("/tills/").len();
    core.money_parity_check().await;
    assert_eq!(stub.requests("/tills/").len(), asked);
    // A sale rung here since: the device holds more than the report → local again.
    let sale = ring(&core, 500, CASH, 1_000).await;
    let after = core.till_report().await.unwrap();
    assert!(!after.from_server);
    assert_eq!(after.expected_cash_minor, 1_000 + sale.total_minor);
}

/// Every field of the report is compared (not just the money totals), and a
/// closed till awaiting reconciliation is checked too.
#[tokio::test]
async fn the_parity_guard_compares_every_field_and_closed_unreviewed_tills() {
    let mk = |v: &mut crate::till::TillReportView| {
        v.teller_name = "Sara".into();
        v.opened_at = "2026-09-14T08:00:00Z".into();
    };
    let mut a = crate::till::TillReportView {
        teller_name: String::new(),
        opened_at: String::new(),
        closed_at: None,
        printed_at: "x".into(),
        is_open: true,
        expected_cash_minor: 0,
        opening_cash_minor: 0,
        opening_cash_was_edited: false,
        opening_cash_original_minor: None,
        opening_cash_edit_reason: None,
        closing_cash_declared_minor: None,
        total_payments_minor: 0,
        net_payments_minor: 0,
        voided_amount_minor: 0,
        refunds_issued_minor: 0,
        refunds_issued_cash_minor: 0,
        refunds_issued_count: 0,
        voids_issued_minor: 0,
        voids_issued_cash_minor: 0,
        voids_issued_count: 0,
        payouts_other: vec![],
        cash_in_refunded_sales_minor: 0,
        cash_tips_minor: 0,
        total_tax_minor: 0,
        total_service_charge_minor: 0,
        service_charge_waived_count: 0,
        service_charge_waived_minor: 0,
        cash_movements_net_minor: 0,
        cash_in_minor: 0,
        cash_out_minor: 0,
        payment_lines: vec![],
        cash_movements: vec![],
        from_server: false,
        device_code: None,
        order_number_first: None,
        order_number_last: None,
        reconciliation: vec![],
        old_bills_count: None,
        open_bills_count: None,
        held_orders_left_open: None,
        held_orders_left_open_total_minor: None,
        opened_while_another_open: false,
        verification: "server".into(),
        spot_views: vec![],
        by_person: vec![],
    };
    mk(&mut a);
    let mut b = a.clone();
    b.printed_at = "y".into();
    b.from_server = true;
    b.opened_at = "2026-09-14T10:00:00+02:00".into();
    let keyed = |v: &crate::till::TillReportView| crate::parity::report_keyed(v);
    assert!(
        crate::parity::diff_keyed("r", &keyed(&a), &keyed(&b)).is_empty(),
        "print time, side and offset spelling are not differences"
    );
    for change in [
        |v: &mut crate::till::TillReportView| v.order_number_last = Some(9),
        |v: &mut crate::till::TillReportView| v.device_code = Some("36B".into()),
        |v: &mut crate::till::TillReportView| v.opening_cash_edit_reason = Some("r".into()),
        |v: &mut crate::till::TillReportView| v.open_bills_count = Some(2),
        |v: &mut crate::till::TillReportView| v.held_orders_left_open = Some(1),
        |v: &mut crate::till::TillReportView| v.verification = "lan".into(),
        |v: &mut crate::till::TillReportView| {
            v.cash_movements.push(crate::till::TillReportCashLine {
                id: String::new(),
                payout: None,
                amount_minor: 5,
                cash_minor: 5,
                legs: vec![],
                note: "n".into(),
                moved_by_name: "m".into(),
                created_at: "2026-09-14T09:00:00Z".into(),
                payout_type: None,
                payout_item_name: None,
            })
        },
        |v: &mut crate::till::TillReportView| {
            v.reconciliation.push(crate::till::ReconciliationLineView {
                method: "card".into(),
                label: "Card".into(),
                is_cash: false,
                system_total_minor: 1,
                status: "disagreed".into(),
                declared_amount_minor: Some(0),
                note: None,
                changed_after_close: false,
            })
        },
    ] {
        let mut c = a.clone();
        change(&mut c);
        assert!(
            !crate::parity::diff_keyed("r", &keyed(&a), &keyed(&c)).is_empty(),
            "{c:?}"
        );
    }

    let store = store::Store::open("").unwrap();
    store
        .with_tx(|tx| {
            for (id, status, recon, closed) in [
                ("open", "open", None, None),
                ("closed-unreviewed", "closed", Some("unreviewed"), Some(madar_time::OffsetDateTime::now_utc().rfc3339())),
                ("closed-disagreed", "closed", Some("disagreed"), Some(madar_time::OffsetDateTime::now_utc().rfc3339())),
                ("closed-clean", "closed", Some("clean"), Some(madar_time::OffsetDateTime::now_utc().rfc3339())),
                ("closed-old", "closed", Some("unreviewed"), Some((madar_time::OffsetDateTime::now_utc() - madar_time::Duration::days(5)).rfc3339())),
            ] {
                crate::ledger::write_row(tx, crate::ledger::T_TILL, id, &serde_json::json!({"id": id, "branch_id": "B", "status": status,
                    "opened_at": (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::days(6)).rfc3339(), "closed_at": closed,
                    "reconciliation_status": recon}), crate::ledger::Origin::Feed(1), None)?;
            }
            tx.execute("UPDATE ledger_tills SET complete=1", [])?;
            Ok(())
        })
        .unwrap();
    let mut got = crate::ledger::views::tills_to_check(&store, false).unwrap();
    got.sort();
    let mut want = vec!["closed-disagreed", "closed-unreviewed", "open"];
    if crate::EDITION {
        want.insert(0, "closed-clean");
    }
    assert_eq!(got, want);
    let mut closed = crate::ledger::views::tills_to_check(&store, true).unwrap();
    closed.sort();
    want.pop();
    assert_eq!(closed, want);
}

/// LAN: a waiter's fire mirrored from a peer tablet shows on this device's
/// bills while the cloud is unreachable; the peer's settle clears it; the
/// mirror's arrival notifies the boards.
#[tokio::test]
async fn a_peers_mirrored_fire_and_settle_overlay_the_bills() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&core, &[]);
    let mut sub = core.store.subscribe_changes();
    let ticket = uid("peer-ticket");
    let req = madar_api::models::CreateOpenTicketRequest {
        branch_id: uuid::Uuid::parse_str(testkit::BRANCH).unwrap(),
        idempotency_key: Some(Some(uuid::Uuid::parse_str(&ticket).unwrap())),
        ..Default::default()
    };
    let fire =
        serde_json::json!({"op": "fire_open_ticket", "teller_id": testkit::TELLER, "request": req});
    crate::mirror_replay_op(&core.store, &fire.to_string());
    let got = sub.next(Duration::from_millis(5)).await.unwrap();
    assert!(got.contains(&changes::OPEN_TICKETS.to_string()));
    let bills = core.list_open_tickets().await.unwrap();
    assert_eq!(bills.len(), 1);
    assert_eq!(
        (bills[0].id.as_str(), bills[0].status.as_str()),
        (ticket.as_str(), "queued")
    );
    let settle = serde_json::json!({"op": "settle_open_ticket", "teller_id": testkit::TELLER, "ticket_id": ticket, "request": {}});
    crate::mirror_replay_op(&core.store, &settle.to_string());
    assert!(
        core.list_open_tickets().await.unwrap().is_empty(),
        "the peer settled it"
    );
}

/// A bill paid on another till while this one was off is listed at the time
/// it was paid, not when this till heard of it.
#[tokio::test]
async fn a_peers_paid_bill_is_listed_at_the_time_it_was_paid() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&core, &[]);
    let ticket = uid("peer-ticket");
    let settle = serde_json::json!({"op": "settle_open_ticket", "teller_id": testkit::TELLER, "ticket_id": ticket,
        "request": { "till_id": uid("peer-till"), "payment_method": "Cash", "total_amount": 5_000,
                     "settled_at": "2026-09-13T18:05:00Z" }});
    crate::mirror_replay_op(&core.store, &settle.to_string());
    let at: String = core
        .store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT created_at FROM ledger_orders WHERE okey=?1",
                [&ticket],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert!(at.starts_with("2026-09-13T18:05:00"), "{at}");
}

/// Discarding a dead sale removes its row with the op, in one transaction.
#[tokio::test]
async fn discarding_a_dead_sale_takes_its_row_with_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    let r = ring(&core, 900, CASH, 900).await;
    assert_eq!(
        core.till_report().await.unwrap().expected_cash_minor,
        r.total_minor
    );
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='dead' WHERE op_type='create_order'",
                [],
            )?)
        })
        .unwrap();
    assert_eq!(core.list_till_orders().await.unwrap()[0].status, "failed");
    // A manager's act (CORE-W2-3).
    assert!(core
        .discard_outbox_item(
            r.local_order_id.clone(),
            Some(crate::trust_tests::approval("approvals.review"))
        )
        .unwrap());
    assert!(core.list_till_orders().await.unwrap().is_empty());
    assert_eq!(core.till_report().await.unwrap().expected_cash_minor, 0);
}

#[tokio::test]
async fn watch_tables_delivers_coalesced_batches() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let got = std::sync::Arc::new(std::sync::Mutex::new(Vec::<Vec<String>>::new()));
    let sink = got.clone();
    core.watch_tables(20, move |b| {
        sink.lock().unwrap().push(b);
        true
    })
    .unwrap();
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    tokio::time::sleep(Duration::from_millis(80)).await;
    let batches = got.lock().unwrap().clone();
    assert!(!batches.is_empty());
    assert!(batches.iter().flatten().any(|t| t == changes::TILLS));
}

/// A void or refund reason the server would 400 without a note never queues
/// note-less: an unknown host key keeps its wording, a bare `other` is refused
/// at the till (found by the backend integration run: both dead-lettered).
#[test]
fn an_other_reason_always_reaches_the_server_with_a_note() {
    use crate::note_for_reason;
    assert_eq!(
        note_for_reason("customer_changed_mind", true, None)
            .unwrap()
            .as_deref(),
        Some("customer_changed_mind")
    );
    assert_eq!(
        note_for_reason("damaged", true, Some("  ".into()))
            .unwrap()
            .as_deref(),
        Some("damaged")
    );
    assert_eq!(
        note_for_reason("other", true, Some("spilt".into()))
            .unwrap()
            .as_deref(),
        Some("spilt")
    );
    assert!(note_for_reason("other", true, None).is_err());
    assert!(note_for_reason("", true, None).is_err());
    assert_eq!(note_for_reason("wrong_order", false, None).unwrap(), None);
}

/// A close never predates its own open, whatever the corrected clock says (the
/// server refuses one that does, which dead-lettered a quick close).
#[tokio::test]
async fn a_close_never_predates_its_open() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    // The offset is re-estimated a minute slow.
    core.clock_skew_secs.store(-60, Ordering::Relaxed);
    core.close_till(1_000, None, vec![]).await.unwrap();
    let payload: String = core
        .store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT payload FROM outbox WHERE op_type='close_till'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    let v: serde_json::Value = serde_json::from_str(&payload).unwrap();
    let closed =
        madar_time::wire::parse_rfc3339(v["request"]["closed_at"].as_str().unwrap()).unwrap();
    let opened = madar_time::wire::parse_rfc3339(&till.opened_at).unwrap();
    assert!(
        closed >= opened,
        "closed {closed:?} before opened {opened:?}"
    );

    // At replay the skew is re-estimated again and the till's open has been
    // confirmed a moment LATER by the server: the close still never predates it.
    let later = (opened + madar_time::Duration::milliseconds(700)).rfc3339_own();
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='acked' WHERE op_type='open_till'",
                [],
            )?)
        })
        .unwrap();
    let mut rec = crate::till::record(&core.store, &till.id).unwrap();
    rec.opened_at = later.clone();
    crate::till::update_record(&core.store, &rec).unwrap();
    core.clock_skew_secs.store(-120, Ordering::Relaxed);
    let item = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == "close_till")
        .unwrap();
    let (env, _) = core.replay_envelope(&item).ok().unwrap();
    let sent =
        madar_time::wire::parse_rfc3339(env["request"]["closed_at"].as_str().unwrap()).unwrap();
    let confirmed = madar_time::wire::parse_rfc3339(&later).unwrap();
    assert!(
        sent >= confirmed,
        "replayed close {sent:?} before the confirmed open {confirmed:?}"
    );
}

/// A paged full snapshot: page one brings state and the first ledger rows, the
/// device asks for page two with the cursor, and only when the LAST page is in
/// does it sweep ledger rows the snapshot never listed and move the cursor. A
/// failure between pages leaves the store as it was (nothing swept, cursor
/// unmoved) and the next pull starts the snapshot again.
#[tokio::test]
async fn a_paged_snapshot_sweeps_and_moves_the_cursor_only_after_its_last_page() {
    use std::sync::atomic::AtomicUsize;
    use std::sync::Arc;
    let fail_page_two = Arc::new(AtomicUsize::new(1));
    let fail = fail_page_two.clone();
    let till = uid("paged-till");
    let (t1, t2) = (till.clone(), till.clone());
    let order = move |label: &str, seq: i64| {
        serde_json::json!({"id": uid(label), "idempotency_key": uid(&format!("k-{label}")), "order_ref": format!("REF-{label}"),
            "branch_id": testkit::BRANCH, "till_id": t1, "status": "completed", "payment_method": "cash", "total_amount": 100,
            "created_at": madar_time::OffsetDateTime::now_utc().rfc3339(), "payment_legs": [], "seq": seq})
    };
    let o2 = order.clone();
    let window =
        (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::hours(48)).rfc3339();
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let body = r.json();
        assert!(!r.path.contains("since="), "a full pull");
        assert_eq!(body["ledger_page_size"], serde_json::json!(crate::sync_pull::LEDGER_PAGE_SIZE));
        let window = window.clone();
        let cursor = serde_json::json!({"horizon": 90, "window_from": window, "started_at": "2026-09-14T10:00:00Z", "after_seq": 60});
        let mut types: Vec<&str> = crate::sync_pull::REQUIRED_TYPES.iter().copied().filter(|t| !crate::ledger::is_ledger_type(t)).collect();
        if body["snapshot_cursor"].is_null() {
            let mut data = serde_json::Map::new();
            for t in &types {
                data.insert(t.to_string(), serde_json::json!([]));
            }
            data.insert("till".into(), serde_json::json!([{"id": t2, "branch_id": testkit::BRANCH, "teller_id": "u", "status": "open",
                "opening_cash": 0, "opened_at": madar_time::OffsetDateTime::now_utc().rfc3339(), "seq": 10}]));
            data.insert("order".into(), serde_json::json!([order("a", 60)]));
            for t in ["cash_movement", "refund"] {
                data.insert(t.into(), serde_json::json!([]));
            }
            types.extend(["till", "order", "cash_movement", "refund"]);
            return Some(StubResponse::json(200, serde_json::json!({"full": true, "next": 90, "has_more": true, "server_time": "2026-09-14T10:00:00Z",
                "types": types, "data": data, "checksums": {}, "ledger_window": {"from": window}, "asset_bundle": null, "snapshot_cursor": cursor})));
        }
        assert_eq!(body["snapshot_cursor"], cursor, "page two names page one's cursor");
        if fail.load(Ordering::SeqCst) > 0 {
            fail.fetch_sub(1, Ordering::SeqCst);
            return Some(StubResponse::text(503, r#"{"error":"busy"}"#));
        }
        Some(StubResponse::json(200, serde_json::json!({"full": true, "next": 90, "has_more": false, "server_time": "2026-09-14T10:00:00Z",
            "types": ["till", "order", "cash_movement", "refund"], "data": {"till": [], "order": [o2("b", 70)], "cash_movement": [], "refund": []},
            "ledger_window": {"from": window}})))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    // A sale the device held from before that the snapshot no longer lists.
    core.store
        .with_tx(|tx| {
            crate::ledger::write_row(tx, crate::ledger::T_ORDER, "stale", &serde_json::json!({"id": "stale", "idempotency_key": "stale",
                "order_ref": "REF-stale", "branch_id": testkit::BRANCH, "till_id": till, "status": "completed", "payment_method": "cash",
                "total_amount": 100, "created_at": madar_time::OffsetDateTime::now_utc().rfc3339(), "payment_legs": []}), crate::ledger::Origin::Feed(3), None)?;
            Ok(())
        })
        .unwrap();
    let keys = |core: &crate::MadarCore| -> Vec<String> {
        core.store
            .with_conn(|c| {
                let mut st = c.prepare("SELECT order_ref FROM ledger_orders ORDER BY order_ref")?;
                let v = st
                    .query_map([], |r| r.get(0))?
                    .collect::<Result<Vec<String>, _>>()?;
                Ok(v)
            })
            .unwrap()
    };
    let cursor = |core: &crate::MadarCore| {
        core.store
            .kv_get(&format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH))
            .unwrap()
    };

    assert!(core.pull(true).await.is_err(), "page two failed");
    assert_eq!(
        keys(&core),
        vec!["REF-a".to_string(), "REF-stale".into()],
        "page one applied, nothing swept yet"
    );
    assert_eq!(
        cursor(&core),
        None,
        "the cursor waits for the whole snapshot"
    );

    core.pull(true).await.expect("the snapshot, both pages");
    assert_eq!(
        keys(&core),
        vec!["REF-a".to_string(), "REF-b".into()],
        "swept against every page, once"
    );
    assert_eq!(cursor(&core).as_deref(), Some("90"));
    assert_eq!(stub.requests("/sync/pull").len(), 4);
}

/// A store written by a newer build opens read-only: its queue and data read
/// back, every write is refused (nothing this build would write lands in a shape
/// it does not know), and the freshness says why.
#[test]
fn a_store_from_a_newer_build_opens_read_only() {
    let path = std::env::temp_dir().join(format!(
        "madar_newer_{}.sqlite",
        uuid::Uuid::new_v4().simple()
    ));
    let path = path.to_string_lossy().into_owned();
    {
        let s = store::Store::open(&path).unwrap();
        s.kv_put("kept", "yes").unwrap();
        s.enqueue(&store::NewOutboxOp {
            id: "op-from-newer".into(),
            op_type: "create_order".into(),
            idempotency_key: "k".into(),
            payload: "{}".into(),
            event_at: "2026-09-14T10:00:00Z".into(),
            ..Default::default()
        })
        .unwrap();
        s.with_conn(|c| Ok(c.pragma_update(None, "user_version", crate::schema::latest() + 7)?))
            .unwrap();
    }
    let s = store::Store::open(&path).unwrap();
    assert!(s.future_schema());
    assert_eq!(
        s.kv_get("kept").unwrap().as_deref(),
        Some("yes"),
        "reads work"
    );
    assert_eq!(
        s.pending_count().unwrap(),
        1,
        "the newer build's queue is intact"
    );
    assert!(s.kv_put("x", "y").is_err(), "writes are refused");
    assert!(s
        .enqueue(&store::NewOutboxOp {
            id: "mine".into(),
            op_type: "create_order".into(),
            idempotency_key: "m".into(),
            payload: "{}".into(),
            event_at: "t".into(),
            ..Default::default()
        })
        .is_err());
    let user_version: i64 = s
        .with_conn(|c| Ok(c.pragma_query_value(None, "user_version", |r| r.get(0))?))
        .unwrap();
    assert_eq!(
        user_version,
        crate::schema::latest() + 7,
        "not migrated backwards"
    );
    let f = crate::sync_pull::freshness(&s, testkit::BRANCH, false, 0);
    assert_eq!(
        (f.state.as_str(), f.reason.as_deref(), f.banner.as_deref()),
        ("stale", Some("newer_build"), Some("sync.store_newer_build"))
    );
    drop(s);
    let _ = std::fs::remove_file(&path);
}

/// The transfers waitlist comes from the feed once the branch holds a snapshot:
/// rebuilt from the `table_transfer` rows (waiting only), a transfer this device
/// queued keeps its local state, the cursor is the feed's seq, and the old
/// wall-clock `GET /floor/transfers?since=` pull is not made.
#[tokio::test]
async fn the_transfers_waitlist_rides_the_feed_cursor() {
    let stub = Stub::start(|r| {
        if r.path.starts_with("/sync/pull") {
            return Some(StubResponse::text(503, r#"{"error":"not in this test"}"#));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    let transfer = |label: &str, status: &str| {
        serde_json::json!({"id": uid(label), "branch_id": testkit::BRANCH, "occupant_kind": "held_order", "occupant_id": uid(&format!("o-{label}")),
            "status": status, "created_at": "2026-09-14T10:00:00Z", "updated_at": "2026-09-14T10:00:00Z"})
    };
    seed_rows(
        &core,
        &[
            ("table_transfer", transfer("waiting", "waiting")),
            ("table_transfer", transfer("done", "fulfilled")),
        ],
    );
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH),
            "321",
        )
        .unwrap();
    // A transfer this device created and has not drained yet.
    let local = crate::held::TransferWire {
        id: uid("mine"),
        branch_id: testkit::BRANCH.into(),
        occupant_kind: "held_order".into(),
        occupant_id: uid("o-mine"),
        occupant_label: None,
        from_table_id: None,
        target_section_id: None,
        target_table_id: None,
        note: None,
        status: "waiting".into(),
        created_at: "2026-09-14T09:00:00Z".into(),
        updated_at: String::new(),
    };
    core.store
        .kv_put(
            crate::held::K_TRANSFERS,
            &serde_json::to_string(&vec![local]).unwrap(),
        )
        .unwrap();
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "tr-op".into(),
            op_type: "create_table_transfer".into(),
            idempotency_key: "tr-op".into(),
            payload: serde_json::json!({"transfer_id": uid("mine"), "request": {}}).to_string(),
            event_at: "2026-09-14T09:00:00Z".into(),
            ..Default::default()
        })
        .unwrap();

    core.project_pull_mirrors(testkit::BRANCH);
    let mut ids: Vec<String> = crate::held::load_transfers(&core.store)
        .unwrap()
        .into_iter()
        .map(|t| t.id)
        .collect();
    ids.sort();
    let mut want = vec![uid("mine"), uid("waiting")];
    want.sort();
    assert_eq!(
        ids, want,
        "waiting feed rows plus the queued local one; the fulfilled one is not waiting"
    );
    assert_eq!(
        core.store
            .kv_get(crate::held::K_TRANSFERS_CURSOR)
            .unwrap()
            .as_deref(),
        Some("seq:321")
    );

    core.refresh_floor_and_held().await;
    assert!(
        stub.requests("/floor/transfers").is_empty(),
        "no wall-clock transfers pull once the feed carries them"
    );
}

/// LAN multi-till: what a peer rang offline — a sale, its void, a movement, a
/// refund — arrives here as the exact replay envelope its drain would send, and
/// becomes the rows it stands for on the peer's till, held by the backup op.
#[tokio::test]
async fn a_peers_money_ops_become_held_rows_here() {
    let a = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&a);
    seed_methods(&b);
    let till = a.open_till(2_000, None).await.unwrap().till.unwrap();
    let sale = ring(&a, 1_000, CASH, 2_000).await;
    a.record_cash_movement(-300, "change run".into(), Some("pay_out".into()), None)
        .await
        .unwrap();
    let relay = |from: &crate::MadarCore, to: &crate::MadarCore, op_type: &str| {
        for item in from
            .store
            .pending()
            .unwrap()
            .into_iter()
            .filter(|i| i.op_type == op_type)
        {
            let (env, _) = from.replay_envelope(&item).map_err(|_| "envelope").unwrap();
            crate::mirror_replay_op(&to.store, &env.to_string());
        }
    };
    relay(&a, &b, "create_order");
    relay(&a, &b, "cash_movement");
    let one = |core: &crate::MadarCore, q: &str| -> i64 {
        core.store
            .with_conn(|c| Ok(c.query_row(q, [], |r| r.get(0))?))
            .unwrap()
    };
    assert_eq!(
        one(
            &b,
            &format!(
                "SELECT total_amount FROM ledger_orders WHERE okey='{}' AND till_id='{}'",
                sale.local_order_id, till.id
            )
        ),
        sale.total_minor
    );
    assert_eq!(
        one(
            &b,
            &format!(
                "SELECT COUNT(*) FROM ledger_payments WHERE okey='{}' AND is_cash=1",
                sale.local_order_id
            )
        ),
        1
    );
    assert_eq!(
        one(
            &b,
            &format!("SELECT amount FROM ledger_cash WHERE till_id='{}'", till.id)
        ),
        -300
    );
    assert!(
        b.store
            .with_conn(|c| crate::ledger::is_protected(
                c,
                crate::ledger::T_ORDER,
                &sale.local_order_id
            ))
            .unwrap(),
        "held by the backup until it lands"
    );
    // A second copy of the same envelope changes nothing.
    relay(&a, &b, "create_order");
    assert_eq!(one(&b, "SELECT COUNT(*) FROM ledger_orders"), 1);
    assert_eq!(
        one(&b, "SELECT COUNT(*) FROM outbox WHERE op_type='lan_mirror'"),
        2
    );

    // The peer voids the sale and refunds another synced one: both follow.
    a.void_order(
        sale.local_order_id.clone(),
        "wrong_order".into(),
        None,
        false,
    )
    .await
    .unwrap();
    relay(&a, &b, "void_order");
    assert_eq!(
        one(
            &b,
            &format!(
                "SELECT status = 'voided' FROM ledger_orders WHERE okey='{}'",
                sale.local_order_id
            )
        ),
        1
    );
    let refund = serde_json::json!({"op": "refund_order", "teller_id": testkit::TELLER, "request": {
        "client_ref": uid("refund-1"), "order_id": uid("synced-sale"), "till_id": till.id, "amount": 250, "method": "Cash",
        "reason": "wrong_order", "issued_at": "2026-09-14T11:00:00Z"}});
    crate::mirror_replay_op(&b.store, &refund.to_string());
    assert_eq!(
        one(
            &b,
            &format!(
                "SELECT amount FROM ledger_refunds WHERE rkey='{}' AND is_cash=1",
                uid("refund-1")
            )
        ),
        250
    );

    // A dead backup that the teller discards takes its row with it.
    b.store.with_conn(|c| Ok(c.execute("UPDATE outbox SET status='dead' WHERE op_type='lan_mirror' AND entity_type='cash_movement'", [])?)).unwrap();
    let dead = b
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.status == "dead")
        .unwrap();
    b.discard_outbox_item(
        dead.id.clone(),
        Some(crate::trust_tests::approval("approvals.review")),
    )
    .unwrap();
    assert_eq!(one(&b, "SELECT COUNT(*) FROM ledger_cash"), 0);
}

/// A peer's queued round and line void show on the bill here, re-priced, and a
/// round the server already lists is not added twice; this device's own queued
/// round shows too.
#[tokio::test]
async fn a_peers_rounds_and_line_voids_overlay_the_bill() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let item = uid("latte");
    core.store
        .kv_put(crate::menu::K_MENU_ITEMS, &serde_json::json!([{"id": item, "org_id": testkit::ORG, "name": "Latte", "base_price": 500,
            "is_active": true, "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"}]).to_string())
        .unwrap();
    let ticket = uid("bill");
    let line = uid("line-1");
    let bill = serde_json::json!({"id": ticket, "branch_id": testkit::BRANCH, "status": "open", "subtotal": 800, "opened_at": "2026-09-13T09:00:00Z",
        "opened_by": testkit::TELLER, "items": [{"id": line, "line": {"name": "Tea", "qty": 1}, "line_total": 800, "round_number": 1,
        "round_fired_at": "2026-09-13T09:00:00Z", "voided": false}],
        "bill": {"subtotal": 800, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": 0, "total": 800, "tax_rate": 0.0,
                 "service_charge_rate": 0.0, "tax_inclusive": false}});
    seed_rows(&core, &[("open_ticket", bill)]);
    let round = serde_json::json!({"op": "add_ticket_round", "teller_id": testkit::TELLER, "ticket_id": ticket,
        "request": {"idempotency_key": uid("round-2"), "items": [{"menu_item_id": item, "quantity": 2, "unit_price": 500}]}});
    crate::mirror_replay_op(&core.store, &round.to_string());
    let bills = core.list_open_tickets().await.unwrap();
    let b = bills.iter().find(|t| t.id == ticket).unwrap();
    assert_eq!(b.lines.len(), 2);
    let added = b
        .lines
        .iter()
        .find(|l| l.round_number == 2)
        .expect("the peer's round");
    assert_eq!(
        (added.name.as_str(), added.qty, added.line_total_minor),
        ("Latte", 2, 1_000)
    );
    assert_eq!(b.subtotal_minor, 1_800);
    assert_eq!(
        b.bill.as_ref().unwrap().total_minor,
        1_800,
        "re-priced through the bill engine"
    );
    assert!(b.queued_offline);

    let void_line = serde_json::json!({"op": "void_ticket_line", "teller_id": testkit::TELLER, "ticket_id": ticket, "item_id": line, "request": {}});
    crate::mirror_replay_op(&core.store, &void_line.to_string());
    let b = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == ticket)
        .unwrap();
    assert!(
        b.lines.iter().find(|l| l.id == line).unwrap().voided,
        "the peer's line void shows"
    );
    assert_eq!(b.subtotal_minor, 1_000);

    // This device's own queued round shows the same way.
    let own = crate::tickets::AddRoundCommand {
        ticket_id: ticket.clone(),
        round_id: uid("round-3"),
        request: crate::tickets::build_round_request(
            vec![madar_api::models::OrderItemInput {
                menu_item_id: Some(Some(uuid::Uuid::parse_str(&item).unwrap())),
                unit_price: Some(Some(500)),
                ..madar_api::models::OrderItemInput::new(1)
            }],
            uuid::Uuid::parse_str(&uid("round-3")).unwrap(),
            None,
        ),
    };
    core.store
        .enqueue(&store::NewOutboxOp {
            id: uid("round-3"),
            op_type: "ticket_add_round".into(),
            idempotency_key: uid("round-3"),
            payload: serde_json::to_string(&own).unwrap(),
            event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
            ..Default::default()
        })
        .unwrap();
    let b = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == ticket)
        .unwrap();
    assert_eq!(b.lines.len(), 3);
    assert_eq!(b.subtotal_minor, 1_500);
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox WHERE op_type='ticket_add_round'", [])?))
        .unwrap();

    // The feed then lists the round (a round fired after it was queued): not twice.
    let fed = serde_json::json!({"id": ticket, "branch_id": testkit::BRANCH, "status": "open", "subtotal": 1_800, "opened_at": "2026-09-13T09:00:00Z",
        "opened_by": testkit::TELLER, "items": [
            {"id": line, "line": {"name": "Tea", "qty": 1}, "line_total": 800, "round_number": 1, "round_fired_at": "2026-09-13T09:00:00Z", "voided": false},
            {"id": uid("line-2"), "menu_item_id": item, "line": {"name": "Latte", "qty": 2}, "line_total": 1_000, "round_number": 2,
             "round_fired_at": madar_time::OffsetDateTime::now_utc().rfc3339(), "voided": false}]});
    seed_rows(&core, &[("open_ticket", fed)]);
    let b = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == ticket)
        .unwrap();
    assert_eq!(b.lines.len(), 2, "the listed round is not overlaid again");
}

/// A board read carries its trust: the stream's freshness and this device's
/// own queued / failed changes to THAT board (a queued movement is not a bill's).
#[tokio::test]
async fn board_reads_carry_their_freshness_and_own_queue() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_rows(&core, &[]);
    core.open_till(0, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    core.record_cash_movement(100, "float".into(), Some("pay_in".into()), None)
        .await
        .unwrap();
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='dead' WHERE op_type='cash_movement'",
                [],
            )?)
        })
        .unwrap();

    let bills = core.list_open_tickets_synced().await.unwrap();
    assert!(bills.data.is_empty());
    assert_eq!(
        (bills.meta.pending, bills.meta.failed),
        (0, 0),
        "nothing of this device's touches the bills"
    );
    assert_eq!(bills.meta.freshness, core.sync_status().freshness);

    let report = core.till_report_synced().await.unwrap();
    assert_eq!(report.meta.failed, 1, "the refused movement");
    assert_eq!(report.meta.pending, 2, "the open and the sale still queued");
    let orders = core.list_till_orders_synced().await.unwrap();
    assert_eq!(orders.data.len(), 1);
    assert_eq!((orders.meta.pending, orders.meta.failed), (1, 0));
}

/// Parity finding: the feed's till rows carry no branch name (the feed is one
/// branch), so the history list named no branch where the server's list did.
#[tokio::test]
async fn the_till_list_names_the_branch_from_the_synced_settings() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    let till = core.open_till(0, None).await.unwrap().till.unwrap();
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({"id": testkit::BRANCH, "name": "Centrada"}),
        )],
    );
    let tills = core.list_tills().await.unwrap();
    let row = tills
        .iter()
        .find(|t| t.id == till.id)
        .expect("the open till is listed");
    assert_eq!(row.branch_name.as_deref(), Some("Centrada"));
}

/// Parity finding: a till's refunds list newest first and one sale's oldest
/// first, as the server lists them.
#[tokio::test]
async fn refunds_list_in_the_servers_order() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .with_tx(|tx| {
            crate::ledger::write_row(tx, crate::ledger::T_ORDER, "o-1", &serde_json::json!({
                "id": "o-1", "idempotency_key": "o-1", "order_ref": "REF-o-1", "branch_id": testkit::BRANCH,
                "till_id": "t-1", "status": "completed", "payment_method": "Cash", "total_amount": 5000,
                "created_at": "2026-09-14T09:00:00Z", "payment_legs": []}), crate::ledger::Origin::Feed(1), None)?;
            for (id, at) in [("r-early", "2026-09-14T10:00:00+00:00"), ("r-late", "2026-09-14T11:00:00Z")] {
                crate::ledger::write_row(tx, crate::ledger::T_REFUND, id, &serde_json::json!({
                    "id": id, "order_id": "o-1", "till_id": "t-1", "amount": 100, "method": "Cash",
                    "is_cash": true, "issued_at": at}), crate::ledger::Origin::Feed(2), None)?;
            }
            Ok(())
        })
        .unwrap();
    let till: Vec<String> = crate::ledger::views::till_refunds(&core.store, "t-1")
        .unwrap()
        .refunds
        .into_iter()
        .map(|r| r.id)
        .collect();
    assert_eq!(till, vec!["r-late", "r-early"]);
    let order: Vec<String> = crate::ledger::views::order_refunds(&core.store, "o-1")
        .unwrap()
        .unwrap()
        .refunds
        .into_iter()
        .map(|r| r.id)
        .collect();
    assert_eq!(order, vec!["r-early", "r-late"]);
}

/// A link that refuses at once until `hang` is set, then accepts and never
/// answers: a flaky link.
async fn hanging_server() -> (String, std::sync::Arc<std::sync::atomic::AtomicBool>) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let hang = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let h = hang.clone();
    tokio::spawn(async move {
        let mut held = Vec::new();
        while let Ok((sock, _)) = listener.accept().await {
            if h.load(Ordering::SeqCst) {
                held.push(sock);
            }
        }
    });
    (base, hang)
}

/// No read waits on the network. Online against a link that hangs, every
/// screen read of a till the device does not hold answers at once from the
/// rows (the background fill is what waits); a sale or bill never seen here is
/// refused after the short read timeout, never the client's 20 s.
#[tokio::test]
async fn reads_never_wait_on_a_hanging_link() {
    let (base, hang) = hanging_server().await;
    let core = testkit::online_core(&base, "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    hang.store(true, Ordering::SeqCst);
    core.set_online(true);
    let past = "00000000-0000-0000-0000-00000000fa57".to_string();
    let t0 = std::time::Instant::now();
    assert_eq!(core.list_till_orders().await.unwrap().len(), 1);
    assert!(core.till_report().await.is_ok());
    assert!(core.list_cash_movements().await.is_ok());
    assert!(core.close_till_preview().await.is_ok());
    assert!(core.list_tills().await.is_ok());
    assert!(core
        .list_orders_for_till(past.clone())
        .await
        .unwrap()
        .is_empty());
    assert!(core
        .list_till_refunds(past.clone())
        .await
        .unwrap()
        .refunds
        .is_empty());
    assert!(
        core.till_report_for(past.clone()).await.is_err(),
        "no row for the till at all yet"
    );
    assert!(core.list_open_tickets().await.is_ok());
    assert!(core.kds_list(None).await.is_ok());
    assert!(core.list_delivery_orders(None).await.is_ok());
    assert!(core.list_arrivals().is_ok());
    assert!(
        t0.elapsed() < Duration::from_millis(500),
        "the reads answered from the rows: {:?}",
        t0.elapsed()
    );

    let t0 = std::time::Instant::now();
    assert!(core
        .order_detail("00000000-0000-0000-0000-00000000dead".into())
        .await
        .is_err());
    assert!(core
        .get_ticket("00000000-0000-0000-0000-00000000beef".into())
        .await
        .is_err());
    let waited = t0.elapsed();
    assert!(
        waited < crate::ledger_ops::FETCH_TIMEOUT * 2 + Duration::from_secs(1),
        "{waited:?}"
    );
}

/// A till this device does not hold is filled in the background: the read
/// answers from the rows at once, the fill folds the server's sales and report
/// in, and a table change tells the screen to read again — which then serves
/// the server's report.
#[tokio::test]
async fn a_till_not_held_here_is_filled_in_the_background() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa57";
    let order = madar_api::models::Order {
        id: uuid::Uuid::parse_str("00000000-0000-0000-0000-0000000000e1").unwrap(),
        branch_id: uuid::Uuid::parse_str(testkit::BRANCH).unwrap(),
        total_amount: 900,
        status: "completed".into(),
        payment_method: "cash".into(),
        order_ref: Some(Some("REF-past-1".into())),
        ..Default::default()
    };
    let page = serde_json::to_value(madar_api::models::PaginatedOrders {
        data: vec![order],
        page: 1,
        per_page: 200,
        total: 1,
        total_pages: 1,
        ..Default::default()
    })
    .unwrap();
    let till = madar_api::models::Till {
        id: uuid::Uuid::parse_str(PAST).unwrap(),
        status: madar_api::models::TillStatus::Closed,
        ..Default::default()
    };
    let report = serde_json::to_value(madar_api::models::TillReportResponse {
        expected_cash: 1_900,
        till: Box::new(till),
        ..Default::default()
    })
    .unwrap();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/orders?") && r.path.contains(PAST) {
            Some(StubResponse::json(200, page.clone()))
        } else if r.path.starts_with(&format!("/tills/{PAST}/report")) {
            Some(StubResponse::json(200, report.clone()))
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    let mut changes = core.store.subscribe_changes();

    assert!(
        core.list_orders_for_till(PAST.into())
            .await
            .unwrap()
            .is_empty(),
        "nothing held yet, answered at once"
    );
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    while core
        .list_orders_for_till(PAST.into())
        .await
        .unwrap()
        .is_empty()
    {
        assert!(
            std::time::Instant::now() < deadline,
            "the fill never landed"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert!(
        changes.next(Duration::from_millis(50)).await.is_some(),
        "the screen is told to read again"
    );
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    loop {
        if let Ok(r) = core.till_report_for(PAST.into()).await {
            assert!(r.from_server);
            assert_eq!(r.expected_cash_minor, 1_900);
            break;
        }
        assert!(
            std::time::Instant::now() < deadline,
            "the report never landed"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(
        stub.requests("/orders").len(),
        1,
        "one fill, not one per read"
    );
}

/// A new tablet, its past tills listed by the history backfill: one closed till
/// whose sale of 100.00 and report answer `status`.
async fn past_till_without_its_sales(status: u16) -> (Stub, std::sync::Arc<crate::MadarCore>) {
    past_till_answering(status, true, withheld(false)).await
}

type Switch = std::sync::Arc<std::sync::atomic::AtomicBool>;

fn withheld(on: bool) -> Switch {
    std::sync::Arc::new(std::sync::atomic::AtomicBool::new(on))
}

/// The same, with or without that sale, its report sent or kept back.
async fn past_till_answering(
    status: u16,
    sales: bool,
    withheld: Switch,
) -> (Stub, std::sync::Arc<crate::MadarCore>) {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    let id = |s: &str| uuid::Uuid::parse_str(s).unwrap();
    let till = madar_api::models::Till {
        id: id(PAST),
        branch_id: id(testkit::BRANCH),
        status: madar_api::models::TillStatus::Closed,
        opening_cash: 20_000,
        ..Default::default()
    };
    let tills = serde_json::to_value(madar_api::models::PaginatedTills {
        data: vec![till.clone()],
        page: 1,
        per_page: 50,
        total: 1,
        total_pages: 1,
    })
    .unwrap();
    let mut orders = serde_json::to_value(madar_api::models::PaginatedOrders {
        data: vec![madar_api::models::Order {
            id: id("00000000-0000-0000-0000-00000000fa60"),
            branch_id: id(testkit::BRANCH),
            till_id: id(PAST),
            total_amount: 10_000,
            subtotal: 10_000,
            status: "completed".into(),
            payment_method: "Cash".into(),
            order_ref: Some(Some("REF-past-2".into())),
            created_at: "2026-12-14T09:00:00Z".into(),
            ..Default::default()
        }],
        page: 1,
        per_page: 200,
        total: 1,
        total_pages: 1,
        ..Default::default()
    })
    .unwrap();
    if !sales {
        orders["data"] = serde_json::json!([]);
    }
    let report = serde_json::to_value(madar_api::models::TillReportResponse {
        till: Box::new(till),
        total_payments: 10_000,
        ..Default::default()
    })
    .unwrap();
    let stub = Stub::start(move |r| {
        let answer = |v: &serde_json::Value| Some(StubResponse::json(status, v.clone()));
        if r.path.starts_with("/tills/branches/") {
            Some(StubResponse::json(200, tills.clone()))
        } else if r.path.starts_with("/orders?") && r.path.contains(PAST) {
            answer(&orders)
        } else if withheld.load(std::sync::atomic::Ordering::SeqCst)
            && r.path.starts_with(&format!("/tills/{PAST}/report"))
        {
            Some(figures_hidden())
        } else if r.path.starts_with(&format!("/tills/{PAST}/report")) {
            answer(&report)
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    core.backfill_till_history(testkit::BRANCH).await;
    assert_eq!(core.list_tills().await.unwrap()[0].id, PAST);
    (stub, core)
}

/// A past till whose sales never came to this device is never a till without
/// sales: online the first read brings them, offline or with a failing server
/// the read says so, and there is no Z report of zeros to print.
#[tokio::test]
async fn a_past_till_without_its_sales_here_is_not_a_till_without_sales() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    let (_stub, core) = past_till_without_its_sales(200).await;
    core.set_online(false);
    assert!(core.list_orders_for_till(PAST.into()).await.is_err());
    assert!(core.till_report_for(PAST.into()).await.is_err());

    core.set_online(true);
    let report = core.till_report_for(PAST.into()).await.unwrap();
    assert_eq!(report.total_payments_minor, 10_000);
    let orders = core.list_orders_for_till(PAST.into()).await.unwrap();
    assert_eq!(orders.len(), 1);

    // Once here, they are read offline too.
    core.set_online(false);
    assert!(core.till_report_for(PAST.into()).await.is_ok());
    assert_eq!(
        core.list_orders_for_till(PAST.into()).await.unwrap().len(),
        1
    );

    let (_stub, core) = past_till_without_its_sales(503).await;
    assert!(core.list_orders_for_till(PAST.into()).await.is_err());
    assert!(core.till_report_for(PAST.into()).await.is_err());
}

/// The shop hides a closed till's expected cash from the person signed in
/// (`till_close_report`, owner 2026-12-29): the server keeps the report back.
fn hide_till_close_report(core: &std::sync::Arc<crate::MadarCore>, on: bool) {
    let rule = if on { "hide" } else { "show" };
    seed_rows(
        core,
        &[(
            "teller",
            serde_json::json!({"id": testkit::TELLER, "till_close_report": rule}),
        )],
    );
}

fn figures_hidden() -> StubResponse {
    StubResponse::json(
        403,
        serde_json::json!({"error": "kept", "error_ar": "kept", "code": "TILL_FIGURES_HIDDEN"}),
    )
}

/// A report the server keeps from this person is asked for once, not at every
/// read or pull, though the till's sales go on arriving; the report stored for
/// somebody else stays, and whoever may see it still gets it.
#[tokio::test]
async fn a_report_kept_from_this_person_is_not_asked_for_again_and_again() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa5a";
    let shown = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let show = shown.clone();
    let report = serde_json::to_value(madar_api::models::TillReportResponse {
        till: Box::new(madar_api::models::Till {
            id: uuid::Uuid::parse_str(PAST).unwrap(),
            status: madar_api::models::TillStatus::Closed,
            ..Default::default()
        }),
        expected_cash: 1_000,
        ..Default::default()
    })
    .unwrap();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/orders?") {
            Some(StubResponse::json(
                200,
                serde_json::to_value(madar_api::models::PaginatedOrders::default()).unwrap(),
            ))
        } else if r.path.contains("/report") {
            Some(if show.load(std::sync::atomic::Ordering::SeqCst) {
                StubResponse::json(200, report.clone())
            } else {
                figures_hidden()
            })
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    hide_till_close_report(&core, true);
    let asked = || stub.requests("/tills/").len();

    // As after a fill by a person with "show" earlier in the run: the 30
    // seconds between fills no longer hold it back.
    core.branch_fills.mark_till_filled(PAST, -1);
    for _ in 0..5 {
        core.fill_till_soon(PAST);
        tokio::time::sleep(Duration::from_millis(60)).await;
    }
    assert_eq!(asked(), 1, "asked once");

    // Somebody who sees it asks for it.
    shown.store(true, std::sync::atomic::Ordering::SeqCst);
    hide_till_close_report(&core, false);
    core.fill_till_soon(PAST);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(asked(), 2, "show: asked again");
    let expected = |core: &crate::MadarCore| {
        crate::ledger::views::stored_till_report(&core.store, PAST).map(|r| r.expected_cash)
    };
    assert_eq!(expected(&core), Some(1_000));

    // Back to the first person: the stored report stays for the other.
    shown.store(false, std::sync::atomic::Ordering::SeqCst);
    hide_till_close_report(&core, true);
    core.fill_till(PAST).await;
    assert_eq!(expected(&core), Some(1_000));
}

/// The parity guard asks once for a report kept from this person, and leaves
/// the till to be checked for whoever may see it.
#[tokio::test]
async fn the_money_parity_guard_leaves_a_kept_report_to_who_may_see_it() {
    let stub = Stub::start(|r| r.path.contains("/report").then(figures_hidden)).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.open_till(1_000, None).await.unwrap().till.unwrap();
    core.store
        .with_conn(|c| {
            c.execute("UPDATE outbox SET status='acked'", [])?;
            c.execute("UPDATE ledger_tills SET acked=0", [])?;
            Ok(())
        })
        .unwrap();
    core.set_online(true);
    let reports = || {
        let seen = stub.requests("/tills/");
        seen.iter().filter(|r| r.path.contains("/report")).count()
    };
    for (hide, asked) in [(true, 1), (true, 1), (false, 2)] {
        hide_till_close_report(&core, hide);
        // As ten minutes later: the next check is due.
        core.store.kv_put("ledger:parity_checked_at", "0").unwrap();
        core.money_parity_check().await;
        assert_eq!(reports(), asked, "hide={hide}");
    }
}

/// Its sales came and only the report was kept back: the past till opens with
/// its orders, and one without sales says so instead of "not here yet".
#[tokio::test]
async fn a_past_till_opens_without_the_report_the_server_keeps_back() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    for sales in [true, false] {
        let (stub, core) = past_till_answering(200, sales, withheld(true)).await;
        hide_till_close_report(&core, true);
        let orders = core.list_orders_for_till(PAST.into()).await.unwrap();
        assert_eq!(orders.len(), usize::from(sales));
        core.list_orders_for_till(PAST.into()).await.unwrap();
        assert_eq!(stub.requests(&format!("/tills/{PAST}/report")).len(), 1);
    }
}

fn hidden_from_them(r: &Result<crate::till::TillReportView, crate::error::CoreError>) -> bool {
    matches!(r, Err(crate::error::CoreError::Forbidden { .. }))
}

/// The server keeps the report back while this device still says "show": its
/// sales are here, but no report is made of them, and the refusal is told.
#[tokio::test]
async fn a_report_the_server_keeps_back_is_not_made_up_from_the_sales() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    let (stub, core) = past_till_answering(200, true, withheld(true)).await;
    assert_eq!(core.till_close_report(), "show");
    let reports = || stub.requests(&format!("/tills/{PAST}/report")).len();
    let r = core.till_report_for(PAST.into()).await;
    assert!(hidden_from_them(&r), "{r:?}");
    assert_eq!(
        core.list_orders_for_till(PAST.into()).await.unwrap().len(),
        1
    );
    // One question per tap, none behind it.
    let asked = reports();
    let r = core.till_report_for(PAST.into()).await;
    assert!(hidden_from_them(&r), "{r:?}");
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert_eq!(reports(), asked + 1);
    // Without a network it is still refused, not half told.
    core.set_online(false);
    let r = core.till_report_for(PAST.into()).await;
    assert!(hidden_from_them(&r), "{r:?}");
}

/// A past till opened first by somebody its report is hidden from: the next
/// person, who sees it, reads "not here yet" offline, never a report of the
/// sales alone, and the server's own as soon as it is asked.
#[tokio::test]
async fn a_till_opened_under_hide_has_no_half_report_for_the_next_person() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    let kept = withheld(true);
    let (stub, core) = past_till_answering(200, true, kept.clone()).await;
    hide_till_close_report(&core, true);
    assert_eq!(
        core.list_orders_for_till(PAST.into()).await.unwrap().len(),
        1
    );
    let asked = stub.requests(&format!("/tills/{PAST}/report")).len();
    let r = core.till_report_for(PAST.into()).await;
    assert!(hidden_from_them(&r), "{r:?}");
    assert_eq!(
        stub.requests(&format!("/tills/{PAST}/report")).len(),
        asked,
        "known to be hidden: not asked again"
    );

    hide_till_close_report(&core, false);
    kept.store(false, std::sync::atomic::Ordering::SeqCst);
    core.set_online(false);
    let r = core.till_report_for(PAST.into()).await;
    assert!(
        matches!(r, Err(crate::error::CoreError::Validation { .. })),
        "{r:?}"
    );

    core.set_online(true);
    let r = core.till_report_for(PAST.into()).await.unwrap();
    assert!(r.from_server);
    assert_eq!(r.total_payments_minor, 10_000);
    // Kept for later, with no network.
    core.set_online(false);
    assert!(core.till_report_for(PAST.into()).await.is_ok());
}

/// The history list first fetched by a person the figures are kept from does
/// not leave them out for the next one, who sees them.
#[tokio::test]
async fn figures_kept_from_one_person_come_for_the_next() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa59";
    let till = |system: Option<i64>| madar_api::models::PaginatedTills {
        data: vec![madar_api::models::Till {
            id: uuid::Uuid::parse_str(PAST).unwrap(),
            branch_id: uuid::Uuid::parse_str(testkit::BRANCH).unwrap(),
            status: madar_api::models::TillStatus::Closed,
            opening_cash: 20_000,
            closing_cash_system: system.map(Some),
            cash_discrepancy: system.map(|_| Some(-34)),
            ..Default::default()
        }],
        page: 1,
        per_page: 50,
        total: 1,
        total_pages: 1,
    };
    let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let n = asked.clone();
    let stub = Stub::start(move |r| {
        r.path.starts_with("/tills/branches/").then(|| {
            let first = n.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0;
            let page = till((!first).then_some(30_000));
            StubResponse::json(200, serde_json::to_value(page).unwrap())
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    let held = || {
        crate::till::record(&core.store, PAST)
            .unwrap()
            .closing_cash_system
    };
    hide_till_close_report(&core, true);
    core.backfill_till_history(testkit::BRANCH).await;
    assert_eq!(held(), None);
    // The next person's session: its own one attempt.
    core.branch_fills.reset();
    hide_till_close_report(&core, false);
    core.backfill_till_history(testkit::BRANCH).await;
    assert_eq!(held(), Some(30_000));
}

/// The reads that are online by nature (a search across tills, a points
/// balance, a table's history) wait no longer than the read timeout on a
/// hanging link. Every screen read — the loyalty programme, the kitchen
/// stations, the routing mode, the delivery settings, the till reconcile, the
/// open-elsewhere check — answers at once from the rows, link or no link.
#[tokio::test]
async fn online_reads_are_bounded_and_remembered_reads_answer_at_once() {
    let (base, hang) = hanging_server().await;
    let core = testkit::online_core(&base, "").await;
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({"id": testkit::BRANCH, "kitchen_routing_effective": "kds", "kitchen_stations": [],
                "delivery": {"in_mall_enabled": true, "in_mall_override": "closed", "prep_time_minutes": 25},
                "loyalty": {"enabled": true, "mode": "visits", "program_name": "Club", "program_name_ar": null}}),
        )],
    );
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            "2026-09-14T10:00:00Z",
        )
        .unwrap();
    hang.store(true, Ordering::SeqCst);
    core.set_online(true);

    let t0 = std::time::Instant::now();
    let programme = core.loyalty_settings().await.unwrap();
    assert!(programme.enabled && programme.mode == "visits");
    assert!(core.kds_list_stations().await.unwrap().is_empty());
    assert_eq!(
        core.kitchen_routing_mode().await.unwrap().as_deref(),
        Some("kds")
    );
    let delivery = core.delivery_settings().await.unwrap();
    assert!(
        delivery.in_mall_enabled
            && delivery.in_mall_override == "closed"
            && delivery.prep_time_minutes == 25
    );
    assert!(
        core.refresh_till().await.is_ok(),
        "the reconcile reads the till rows"
    );
    assert!(core.check_till_elsewhere().await.unwrap().is_none());
    assert!(core.branch_open_tills().await.is_ok());
    assert!(
        t0.elapsed() < Duration::from_millis(300),
        "screen reads: {:?}",
        t0.elapsed()
    );

    let t0 = std::time::Instant::now();
    let (search, lookup, history) = tokio::join!(
        core.search_orders(None, None, None, None, None, 1),
        core.loyalty_lookup(Some("card".into()), None),
        core.table_history("00000000-0000-0000-0000-0000000000a1".into()),
    );
    let waited = t0.elapsed();
    assert!(search.is_err() && lookup.is_err() && history.is_err());
    assert!(
        waited < crate::ledger_ops::FETCH_TIMEOUT + Duration::from_secs(2),
        "{waited:?}"
    );
}

/// A backend whose settings row lacks the branch reads (before
/// `sync_feed_branch_reads`): each is filled ONCE from its legacy endpoint, in
/// the background; every later read answers from the fill and asks nothing.
/// Once the row carries the field, the row wins and nothing is fetched.
#[tokio::test]
async fn an_older_feed_fills_each_branch_read_once_and_never_polls() {
    let stub = Stub::start(|r| {
        let p = r.path.as_str();
        if p.starts_with("/kitchen/routing-mode") {
            Some(StubResponse::text(
                200,
                r#"{"mode":null,"effective":"both"}"#,
            ))
        } else if p.starts_with("/kitchen/stations") {
            Some(StubResponse::text(200, "[]"))
        } else if p.starts_with("/delivery/settings") {
            let mut s =
                serde_json::to_value(madar_api::models::BranchDeliverySettings::default()).unwrap();
            s["prep_time_minutes"] = serde_json::json!(40);
            s["outside_enabled"] = serde_json::json!(true);
            Some(StubResponse::json(200, s))
        } else if p.starts_with("/loyalty/settings") {
            let mut s =
                serde_json::to_value(madar_api::models::LoyaltySettings::default()).unwrap();
            s["enabled"] = serde_json::json!(true);
            s["program_name"] = serde_json::json!("Legacy club");
            Some(StubResponse::json(200, s))
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({"id": testkit::BRANCH, "name": "Old"}),
        )],
    );
    core.set_online(true);

    let legacy = [
        "/kitchen/routing-mode",
        "/kitchen/stations",
        "/delivery/settings",
        "/loyalty/settings",
    ];
    let asked = || legacy.iter().map(|p| stub.requests(p).len()).sum::<usize>();
    let read_all = || async {
        let _ = core.kitchen_routing_mode().await.unwrap();
        let _ = core.kds_list_stations().await.unwrap();
        let _ = core.delivery_settings().await.unwrap();
        let _ = core.loyalty_settings().await.unwrap();
    };
    read_all().await;
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    while core.kitchen_routing_mode().await.unwrap().is_none()
        || !core.loyalty_settings().await.unwrap().enabled
    {
        assert!(
            std::time::Instant::now() < deadline,
            "the fills never landed"
        );
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    tokio::time::sleep(Duration::from_millis(100)).await;
    for _ in 0..20 {
        read_all().await;
    }
    for p in legacy {
        assert_eq!(stub.requests(p).len(), 1, "{p}: one fill, never a poll");
    }
    assert_eq!(
        core.kitchen_routing_mode().await.unwrap().as_deref(),
        Some("both")
    );
    let d = core.delivery_settings().await.unwrap();
    assert!(d.outside_enabled && d.prep_time_minutes == 40);
    assert_eq!(
        core.loyalty_settings().await.unwrap().program_name,
        "Legacy club"
    );

    // The new backend's row carries the fields: the row answers, nothing is asked.
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({"id": testkit::BRANCH, "kitchen_routing_effective": "till",
            "kitchen_stations": [], "delivery": null, "loyalty": null}),
        )],
    );
    let before = asked();
    read_all().await;
    assert_eq!(
        core.kitchen_routing_mode().await.unwrap().as_deref(),
        Some("till")
    );
    assert!(
        !core.loyalty_settings().await.unwrap().enabled,
        "no programme at the branch"
    );
    assert_eq!(
        core.delivery_settings().await.unwrap().prep_time_minutes,
        20,
        "the server's defaults"
    );
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert_eq!(asked(), before);
}

/// A rate changed in the dashboard reaches the till with the feed's settings
/// row, and neither a floor refresh nor a manual sync then asks anything but
/// the changefeed.
#[tokio::test]
async fn the_tax_policy_rides_the_feed_and_refreshes_ask_only_the_feed() {
    let stub = Stub::start(|r| {
        (r.path.starts_with("/sync/pull") || r.path.starts_with("/sync/replay")).then(|| {
            StubResponse::text(200, r#"{"full":false,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","changes":[]}"#)
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({"id": testkit::BRANCH, "tax_policy": {"tax_rate": 0.05, "tax_inclusive": true,
                "service_charge_rate": 0.12, "service_charge_taxable": false}, "org_require_table_for_orders": true}),
        )],
    );
    core.set_online(true);
    core.project_pull_mirrors(testkit::BRANCH);
    let s = core
        .session
        .read()
        .unwrap()
        .as_ref()
        .unwrap()
        .snapshot
        .clone();
    assert_eq!(
        (
            s.tax_rate,
            s.tax_inclusive,
            s.service_charge_rate,
            s.service_charge_taxable
        ),
        (0.05, true, 0.12, false)
    );
    assert!(s.require_table_for_orders);

    let reads = || -> Vec<String> {
        stub.seen
            .lock()
            .unwrap()
            .iter()
            .filter(|r| {
                !r.path.starts_with("/sync/")
                    && !r.path.starts_with("/health")
                    && !r.path.starts_with("/auth/")
            })
            .map(|r| r.path.clone())
            .collect()
    };
    for _ in 0..3 {
        core.refresh_floor().await.unwrap();
        core.refresh_arrivals().await.unwrap();
        let _ = core.sync_now().await.unwrap();
    }
    tokio::time::sleep(Duration::from_millis(400)).await;
    let other = reads();
    // The one read allowed: the once-per-branch backfill of the past tills
    // older than the snapshot window (flagged, never repeated).
    assert!(
        other.len() <= 1
            && other
                .iter()
                .all(|p| p.starts_with(&format!("/tills/branches/{}", testkit::BRANCH))),
        "refreshes asked the server for reads: {other:?}"
    );
}

/// A connectivity check while already online only drains (an ack nudges its own
/// pull); the offline→online edge pulls once.
#[tokio::test]
async fn a_connectivity_check_pulls_only_on_reconnect() {
    let stub = Stub::start(|r| {
        if r.path.starts_with("/health") {
            Some(StubResponse::text(200, "{}"))
        } else {
            r.path.starts_with("/sync/pull").then(|| {
                StubResponse::text(200, r#"{"full":false,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","changes":[]}"#)
            })
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            "2026-09-14T08:00:00Z",
        )
        .unwrap();
    core.set_manual_scheduling(true);
    core.set_online(false);
    assert!(core.refresh_connectivity().await);
    assert_eq!(stub.requests("/sync/pull").len(), 1, "the reconnect pulls");
    // Online with a live stream (the poll would otherwise stand in for it).
    core.realtime_connected
        .store(true, std::sync::atomic::Ordering::Relaxed);
    for _ in 0..5 {
        assert!(core.refresh_connectivity().await);
    }
    assert_eq!(
        stub.requests("/sync/pull").len(),
        1,
        "checks while online only drain"
    );
}

/// A bill fired and settled while offline: the server gives the fire its own
/// id (the device's id is the idempotency key), and the queued settle — and a
/// round or void — must name THAT id on replay, or the paid sale dead-letters.
#[tokio::test]
async fn a_bill_fired_and_settled_offline_replays_under_the_servers_id() {
    const SERVER_TICKET: &str = "00000000-0000-0000-0000-00000000f00d";
    let up = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let env = r.json();
        Some(match env["op"].as_str().unwrap_or("") {
            "fire_open_ticket" => StubResponse::json(
                200,
                serde_json::json!({"id": SERVER_TICKET, "status": "open"}),
            ),
            "settle_open_ticket" | "add_ticket_round" | "void_open_ticket" | "void_ticket_line"
                if env["ticket_id"] != SERVER_TICKET =>
            {
                StubResponse::text(404, r#"{"error":"Not found: Open ticket not found"}"#)
            }
            "settle_open_ticket" => StubResponse::json(
                200,
                serde_json::json!({"id": "00000000-0000-0000-0000-00000000a11d"}),
            ),
            _ => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string()}),
            ),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    let fired = core
        .fire_ticket(None, Some("walk-in".into()), None, None, None, None)
        .await
        .unwrap();
    let settle = core
        .settle_ticket(
            fired.ticket_id.clone(),
            till.id.clone(),
            CASH.into(),
            Some(1_000),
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
        .await;
    assert!(settle.is_ok(), "{settle:?}");

    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    let settles: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .filter(|r| r.json()["op"] == "settle_open_ticket")
        .collect();
    assert!(!settles.is_empty(), "the settle was sent");
    assert!(
        settles
            .iter()
            .all(|r| r.json()["ticket_id"] == SERVER_TICKET),
        "under the server's id"
    );
    assert_eq!(core.sync_status().dead_outbox, 0, "nothing dead-letters");
    assert_eq!(core.sync_status().pending_outbox, 0);
}

/// A till not held here is filled once; reading it again asks nothing until
/// the FEED moves the till (a refund or drawer movement against it arrives),
/// and then it is filled exactly once more.
#[tokio::test]
async fn a_filled_till_is_filled_again_only_when_the_feed_moves_it() {
    const PAST: &str = "00000000-0000-0000-0000-00000000fa58";
    let till = madar_api::models::Till {
        id: uuid::Uuid::parse_str(PAST).unwrap(),
        status: madar_api::models::TillStatus::Closed,
        ..Default::default()
    };
    let report = serde_json::to_value(madar_api::models::TillReportResponse {
        expected_cash: 1_000,
        till: Box::new(till),
        ..Default::default()
    })
    .unwrap();
    let empty = serde_json::to_value(madar_api::models::PaginatedOrders {
        page: 1,
        per_page: 200,
        ..Default::default()
    })
    .unwrap();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/orders?") {
            Some(StubResponse::json(200, empty.clone()))
        } else if r.path.starts_with(&format!("/tills/{PAST}/report")) {
            Some(StubResponse::json(200, report.clone()))
        } else {
            None
        }
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    core.set_online(true);
    let reports = |stub: &Stub| stub.requests(&format!("/tills/{PAST}/report")).len();
    async fn read_until(core: &crate::MadarCore, stub: &Stub, n: usize) {
        const PAST: &str = "00000000-0000-0000-0000-00000000fa58";
        let deadline = std::time::Instant::now() + Duration::from_secs(5);
        while stub.requests(&format!("/tills/{PAST}/report")).len() < n {
            let _ = core.till_report_for(PAST.into()).await;
            assert!(
                std::time::Instant::now() < deadline,
                "fill {n} never happened: {:?}",
                stub.seen
                    .lock()
                    .unwrap()
                    .iter()
                    .map(|r| r.path.clone())
                    .collect::<Vec<_>>()
            );
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
    read_until(&core, &stub, 1).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    for _ in 0..20 {
        let _ = core.till_report_for(PAST.into()).await;
        let _ = core.list_orders_for_till(PAST.into()).await;
        let _ = core.list_till_refunds(PAST.into()).await;
    }
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(reports(&stub), 1, "an unchanged till is never asked twice");

    // The feed brings a refund against the till: its rows moved.
    core.store
        .with_tx(|tx| {
            crate::ledger::write_row(
                tx,
                crate::ledger::T_REFUND,
                "rf-1",
                &serde_json::json!({"id": "00000000-0000-0000-0000-0000000000f9", "till_id": PAST, "order_id": "o", "amount": 100}),
                crate::ledger::Origin::Feed(77),
                None,
            )?;
            Ok(())
        })
        .unwrap();
    read_until(&core, &stub, 2).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    for _ in 0..20 {
        let _ = core.till_report_for(PAST.into()).await;
    }
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(
        reports(&stub),
        2,
        "one more fill for the move, then quiet again"
    );
}

/// A bill fired OFFLINE lists its items as round 1 and carries a priced bill;
/// a second round queued offline shows as round 2 with the subtotal of both;
/// and a discount picked at Charge re-prices that bill while still offline.
/// (It used to show no lines for round 1, number the next round 1 too, and
/// ignore the discount until the server priced the bill.)
#[tokio::test]
async fn an_offline_bill_shows_its_rounds_and_reprices_a_discount() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let latte = uid("latte");
    let tea = uid("tea");
    core.store
        .kv_put(
            crate::menu::K_MENU_ITEMS,
            &serde_json::json!([
                {"id": latte, "org_id": testkit::ORG, "name": "Latte", "base_price": 500, "is_active": true,
                 "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"},
                {"id": tea, "org_id": testkit::ORG, "name": "Tea", "base_price": 300, "is_active": true,
                 "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"}
            ])
            .to_string(),
        )
        .unwrap();

    core.cart_add(None, latte.clone(), "Latte".into(), 500)
        .unwrap();
    let fired = core
        .fire_ticket(None, Some("walk-in".into()), None, None, None, None)
        .await
        .unwrap();
    let bill = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == fired.ticket_id)
        .expect("the offline bill");
    assert_eq!(bill.lines.len(), 1, "round 1's items are listed");
    assert_eq!(
        (bill.lines[0].name.as_str(), bill.lines[0].round_number),
        ("Latte", 1)
    );
    assert_eq!(bill.subtotal_minor, 500);
    assert!(
        bill.bill.is_some(),
        "priced locally, so Charge has a total to re-price"
    );

    core.cart_add(None, tea.clone(), "Tea".into(), 300).unwrap();
    core.cart_set_note(None, Some("nut allergy".into()))
        .unwrap();
    core.add_ticket_round(None, fired.ticket_id.clone())
        .await
        .unwrap();
    let round = &core
        .store
        .list_active_of_types(&["ticket_add_round"])
        .unwrap()[0];
    let round: serde_json::Value = serde_json::from_str(&round.payload).unwrap();
    assert_eq!(
        round["request"]["notes"], "nut allergy",
        "a later round takes the order's note along"
    );
    let bill = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == fired.ticket_id)
        .unwrap();
    let rounds: Vec<(i32, &str)> = bill
        .lines
        .iter()
        .map(|l| (l.round_number, l.name.as_str()))
        .collect();
    assert_eq!(
        rounds,
        vec![(1, "Latte"), (2, "Tea")],
        "the second round is round 2"
    );
    assert_eq!(bill.subtotal_minor, 800);
    assert_eq!(
        bill.lines.iter().map(|l| l.line_total_minor).sum::<i64>(),
        bill.subtotal_minor,
        "every counted line is shown"
    );

    let full = core
        .bill_with_rewards(fired.ticket_id.clone(), vec![], None, None, false)
        .unwrap()
        .expect("the offline bill re-prices");
    let discounted = core
        .bill_with_rewards(
            fired.ticket_id.clone(),
            vec![],
            Some("percentage".into()),
            Some(0.10),
            false,
        )
        .unwrap()
        .expect("the offline bill re-prices");
    assert_eq!(full.subtotal_minor, 800);
    assert_eq!(discounted.discount_minor, 80);
    assert!(
        discounted.total_minor < full.total_minor,
        "the discount moves the due offline"
    );
}

/// Phase 6: a customer added offline is usable at once, rides the queue ahead
/// of the sale that names it, and the sale carries its id.
#[tokio::test]
async fn a_customer_added_offline_rides_ahead_of_the_sale_that_names_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    assert!(
        !core.can("customers.create".into()),
        "unknown grants: customers stay hidden"
    );
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        let mut caps = vec![
            "customers.create".to_string(),
            "customers.attach".to_string(),
        ];
        caps.extend(["orders.create", "payments.create", "till.open"].map(String::from));
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: caps,
            ..Default::default()
        });
    }

    let c = core
        .create_customer("  Hana Adel ".into(), Some("+20 122 333 4444".into()))
        .unwrap();
    assert_eq!(c.name, "Hana Adel");
    assert!(c.pending);
    let found = core.search_customers("01223334444".into()).unwrap();
    assert_eq!(
        found.iter().map(|x| x.id.clone()).collect::<Vec<_>>(),
        vec![c.id.clone()]
    );
    assert_eq!(
        found[0].phone, None,
        "no customers.view: the phone stays hidden"
    );
    assert_eq!(found[0].phone_hint.as_deref(), Some("•••• 4444"));
    assert_eq!(core.search_customers("hana".into()).unwrap().len(), 1);

    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        1_000,
    )
    .unwrap();
    core.checkout(
        None,
        crate::checkout::CheckoutInput {
            sold_by: None,
            serve_split: None,
            payment_method_id: CASH.into(),
            amount_tendered_minor: 1_000,
            tip_minor: 0,
            tip_payment_method_id: None,
            customer_name: Some(c.name.clone()),
            notes: None,
            splits: vec![],
            loyalty_customer_id: None,
            dine_in: false,
            customer_id: Some(c.id.clone()),
            loyalty_redemptions: vec![],
        },
    )
    .await
    .unwrap();

    let ops = core.store.list_active().unwrap();
    let create = ops
        .iter()
        .find(|o| o.op_type == "create_customer")
        .expect("queued");
    let sale = ops
        .iter()
        .find(|o| o.op_type == "create_order")
        .expect("queued");
    let payload: serde_json::Value = serde_json::from_str(&sale.payload).unwrap();
    assert_eq!(payload["request"]["customer_id"], c.id.as_str());
    let till_open_pending = ops.iter().any(|o| o.op_type == "open_till");
    if !till_open_pending {
        assert_eq!(
            sale.depends_on_seq,
            Some(create.seq),
            "the sale waits for its customer"
        );
    }
}

/// Grants for the customer tests (unknown grants hide customers entirely).
#[cfg(test)]
fn grant_customers(core: &crate::MadarCore, extra: &[&str]) {
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        let mut caps: Vec<String> = ["orders.create", "payments.create", "till.open"]
            .map(String::from)
            .to_vec();
        caps.extend(extra.iter().map(|c| c.to_string()));
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: caps,
            ..Default::default()
        });
    }
}

/// The server says it takes a till's customer edit (`server_features`).
#[cfg(test)]
fn serve_edits(core: &crate::MadarCore) {
    core.store
        .kv_put(
            crate::sync_pull::K_SERVER_FEATURES,
            r#"["update_customer"]"#,
        )
        .unwrap();
}

/// The feed brings a customer row (the server's copy) at `seq`.
#[cfg(test)]
fn pull_customer(core: &crate::MadarCore, seq: i64, row: serde_json::Value) {
    let resp = madar_api::models::PullResponse {
        next: Some(Some(seq)),
        changes: Some(vec![madar_api::models::PullChange {
            seq,
            r#type: "customer".into(),
            id: uuid::Uuid::parse_str(row["id"].as_str().unwrap()).unwrap(),
            op: "upsert".into(),
            data: row,
        }]),
        ..Default::default()
    };
    crate::sync_pull::apply_page(
        &core.store,
        testkit::BRANCH,
        &resp,
        &crate::sync_pull::protected_rows(&core.store),
        true,
    )
    .unwrap();
}

/// The server's answer to a queued customer op, with the feed horizon it
/// came with, folded as the drain folds it.
#[cfg(test)]
fn ack_customer_op(
    core: &crate::MadarCore,
    op_id: &str,
    answer: serde_json::Value,
    sync_seq: Option<i64>,
) {
    let item = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.id == op_id)
        .expect("queued");
    core.store
        .with_conn(|c| {
            c.execute("DELETE FROM outbox WHERE seq=?1", [item.seq])?;
            crate::customer_sync::acked(c, &item, Some(&answer), sync_seq)?;
            Ok(())
        })
        .unwrap();
}

#[cfg(test)]
fn seed_customer(core: &crate::MadarCore, row: serde_json::Value) {
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('customer',?1,?2,5,?3)",
                rusqlite::params![
                    row["id"].as_str().unwrap(),
                    testkit::BRANCH,
                    row.to_string()
                ],
            )?;
            Ok(())
        })
        .unwrap();
}

#[cfg(test)]
fn sale_input(
    customer_id: Option<&str>,
    loyalty_customer_id: Option<&str>,
) -> crate::checkout::CheckoutInput {
    crate::checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: CASH.into(),
        amount_tendered_minor: 1_000,
        tip_minor: 0,
        tip_payment_method_id: None,
        customer_name: None,
        notes: None,
        splits: vec![],
        loyalty_customer_id: loyalty_customer_id.map(String::from),
        dine_in: false,
        customer_id: customer_id.map(String::from),
        loyalty_redemptions: vec![],
    }
}

/// One person per sale. The member decides who the customer is, and their id
/// goes out as `customer_id` only when this till's list holds that row — a
/// server that predates the shared key may know the member under an id
/// `customers` has never heard of.
#[tokio::test]
async fn a_sale_never_names_two_people() {
    const MEMBER: &str = "00000000-0000-0000-0000-0000000000a1"; // shared key: a customer row too
    const LINKED_MEMBER: &str = "00000000-0000-0000-0000-0000000000b1"; // old server: named by a row
    const LINKED_ROW: &str = "00000000-0000-0000-0000-0000000000b2";
    const STRANGER: &str = "00000000-0000-0000-0000-0000000000c1"; // a member this till has no row for
    const SOMEONE_ELSE: &str = "00000000-0000-0000-0000-0000000000d1";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    grant_customers(&core, &["customers.attach"]);
    seed_customer(
        &core,
        serde_json::json!({"id": MEMBER, "name": "Mona", "is_member": true, "loyalty_customer_id": MEMBER}),
    );
    seed_customer(
        &core,
        serde_json::json!({"id": LINKED_ROW, "name": "Omar", "loyalty_customer_id": LINKED_MEMBER}),
    );
    seed_customer(
        &core,
        serde_json::json!({"id": SOMEONE_ELSE, "name": "Sara"}),
    );

    assert_eq!(
        core.customer_for_member(MEMBER.into()).unwrap().unwrap().id,
        MEMBER
    );
    assert_eq!(
        core.customer_for_member(LINKED_MEMBER.into())
            .unwrap()
            .unwrap()
            .id,
        LINKED_ROW
    );
    assert!(core.customer_for_member(STRANGER.into()).unwrap().is_none());

    // (customer in, member in) → (customer out, member out)
    for (customer, member, want_customer, want_member) in [
        (None, Some(MEMBER), Some(MEMBER), Some(MEMBER)),
        (Some(MEMBER), Some(MEMBER), Some(MEMBER), Some(MEMBER)),
        (
            None,
            Some(LINKED_MEMBER),
            Some(LINKED_ROW),
            Some(LINKED_MEMBER),
        ),
        (None, Some(STRANGER), None, Some(STRANGER)),
        // Two people: the one whose balance is being spent stands.
        (Some(SOMEONE_ELSE), Some(MEMBER), Some(MEMBER), Some(MEMBER)),
        (Some(SOMEONE_ELSE), Some(STRANGER), None, Some(STRANGER)),
        // Nothing redeemed: the customer alone, as before.
        (Some(SOMEONE_ELSE), None, Some(SOMEONE_ELSE), None),
        (None, None, None, None),
    ] {
        core.cart_add(
            None,
            uuid::Uuid::new_v4().to_string(),
            "Latte".into(),
            1_000,
        )
        .unwrap();
        let receipt = core
            .checkout(None, sale_input(customer, member))
            .await
            .expect("a sale is never refused over its customer");
        let ops = core.store.list_active().unwrap();
        let sale = ops
            .iter()
            .find(|o| o.id == receipt.local_order_id.clone())
            .expect("queued");
        let request = &serde_json::from_str::<serde_json::Value>(&sale.payload).unwrap()["request"];
        let got = |k: &str| request.get(k).and_then(|v| v.as_str()).map(str::to_string);
        assert_eq!(
            got("customer_id").as_deref(),
            want_customer,
            "customer for ({customer:?}, {member:?})"
        );
        assert_eq!(
            got("loyalty_customer_id").as_deref(),
            want_member,
            "member for ({customer:?}, {member:?})"
        );
        // The sale's own row says who it is for, before any sync.
        let shown = core
            .order_customer(receipt.local_order_id.clone())
            .unwrap()
            .map(|c| c.id);
        assert_eq!(shown.as_deref(), want_customer);
    }
}

/// Attaching a customer to a sale already rung: queued behind the sale when
/// that has not synced, one op per sale with the latest choice, shown at once.
#[tokio::test]
async fn a_customer_is_attached_to_a_rung_sale_offline() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    const OMAR: &str = "00000000-0000-0000-0000-0000000000a2";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    seed_customer(&core, serde_json::json!({"id": OMAR, "name": "Omar"}));
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        1_000,
    )
    .unwrap();
    grant_customers(&core, &[]);
    let okey = core
        .checkout(None, sale_input(None, None))
        .await
        .unwrap()
        .local_order_id;

    assert!(
        matches!(
            core.attach_customer(okey.clone(), Some(MONA.into())),
            Err(crate::error::CoreError::Forbidden { .. })
        ),
        "gated on customers.attach"
    );
    grant_customers(&core, &["customers.attach"]);
    assert!(
        core.attach_customer(okey.clone(), Some(MONA.into()))
            .unwrap(),
        "queued"
    );
    assert!(
        core.attach_customer(okey.clone(), Some(OMAR.into()))
            .unwrap(),
        "chosen again"
    );

    let ops = core.store.list_active().unwrap();
    let sale = ops.iter().find(|o| o.id == okey).unwrap();
    let attaches: Vec<_> = ops
        .iter()
        .filter(|o| o.op_type == "attach_customer")
        .collect();
    assert_eq!(attaches.len(), 1, "one op per sale");
    assert_eq!(attaches[0].id, format!("attach:{okey}"));
    assert_eq!(attaches[0].idempotency_key, format!("attach:{okey}"));
    assert_eq!(
        attaches[0].depends_on_seq,
        Some(sale.seq),
        "behind the sale it names"
    );
    let payload: serde_json::Value = serde_json::from_str(&attaches[0].payload).unwrap();
    assert_eq!(
        (
            payload["order_id"].as_str(),
            payload["customer_id"].as_str()
        ),
        (Some(okey.as_str()), Some(OMAR)),
        "the latest choice"
    );
    assert_eq!(
        core.order_customer(okey.clone()).unwrap().unwrap().name,
        "Omar"
    );

    // Taking the customer off is the same op with nobody in it.
    core.attach_customer(okey.clone(), None).unwrap();
    assert!(core.order_customer(okey.clone()).unwrap().is_none());
    let ops = core.store.list_active().unwrap();
    let attach = ops.iter().find(|o| o.op_type == "attach_customer").unwrap();
    assert!(
        serde_json::from_str::<serde_json::Value>(&attach.payload).unwrap()["customer_id"]
            .is_null()
    );

    // A customer added on this till and not yet synced goes first too.
    grant_customers(&core, &["customers.attach", "customers.create"]);
    let hana = core.create_customer("Hana".into(), None).unwrap();
    core.attach_customer(okey.clone(), Some(hana.id.clone()))
        .unwrap();
    let ops = core.store.list_active().unwrap();
    let create = ops.iter().find(|o| o.op_type == "create_customer").unwrap();
    let attach = ops.iter().find(|o| o.op_type == "attach_customer").unwrap();
    assert_eq!(attach.depends_on_seq, Some(create.seq.max(sale.seq)));
}

/// A bill settled offline with a customer: the attach waits for the settle and
/// names the ORDER the server made of it — the till only ever knew the ticket.
#[tokio::test]
async fn a_customer_on_a_bill_settled_offline_reaches_the_servers_order() {
    const SERVER_ORDER: &str = "00000000-0000-0000-0000-00000000a11d";
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let up = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        Some(match r.json()["op"].as_str().unwrap_or("") {
            "settle_open_ticket" => {
                StubResponse::json(200, serde_json::json!({"id": SERVER_ORDER}))
            }
            _ => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string()}),
            ),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "tickets.settle", "orders.settle"],
    );
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    let fired = core
        .fire_ticket(None, Some("walk-in".into()), None, None, None, None)
        .await
        .unwrap();
    core.settle_ticket(
        fired.ticket_id.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
    .await
    .expect("settled offline");
    assert!(core
        .attach_customer(fired.ticket_id.clone(), Some(MONA.into()))
        .unwrap());
    let ops = core.store.list_active().unwrap();
    let settle = ops
        .iter()
        .find(|o| o.op_type == "settle_open_ticket")
        .unwrap();
    let attach = ops.iter().find(|o| o.op_type == "attach_customer").unwrap();
    assert_eq!(attach.depends_on_seq, Some(settle.seq));
    assert_eq!(
        core.order_customer(fired.ticket_id.clone())
            .unwrap()
            .unwrap()
            .name,
        "Mona"
    );

    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    let at = |op: &str| replayed.iter().position(|e| e["op"] == op);
    let attach = &replayed[at("attach_customer").expect("the attach was sent")];
    assert!(
        at("settle_open_ticket").unwrap() < at("attach_customer").unwrap(),
        "after the settle"
    );
    assert_eq!(
        (attach["order_id"].as_str(), attach["customer_id"].as_str()),
        (Some(SERVER_ORDER), Some(MONA))
    );
    assert_eq!(core.sync_status().dead_outbox, 0);
    // The server's order row has not come down yet; the choice still shows.
    assert_eq!(
        core.order_customer(SERVER_ORDER.into())
            .unwrap()
            .map(|c| c.name)
            .as_deref(),
        Some("Mona")
    );
}

/// Wave 2: the customer rides the fire and the settle THEMSELVES. The queued
/// attach is only for a choice made after the settle was queued, and it lands
/// after it — so the two can never fight, and the last choice wins.
#[tokio::test]
async fn a_bills_customer_rides_its_fire_and_settle_and_a_later_choice_follows_once() {
    const SERVER_ORDER: &str = "00000000-0000-0000-0000-00000000a11d";
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    const OMAR: &str = "00000000-0000-0000-0000-0000000000a2";
    let up = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let env = r.json();
        Some(match env["op"].as_str().unwrap_or("") {
            // A server that knows the field answers with who the sale is for.
            "settle_open_ticket" => {
                StubResponse::json(200, serde_json::json!({"id": SERVER_ORDER, "customer_id": env["request"]["customer_id"]}))
            }
            // … and an attach with who it is for NOW, as the backend does.
            "attach_customer" => {
                StubResponse::json(200, serde_json::json!({"order_id": env["order_id"], "customer_id": env["customer_id"]}))
            }
            _ => StubResponse::json(200, serde_json::json!({"id": uuid::Uuid::new_v4().to_string()})),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(&core, &["tickets.settle", "orders.settle"]);
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    seed_customer(&core, serde_json::json!({"id": OMAR, "name": "Omar"}));
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    // Without `customers.attach` a fire names nobody, and a bill cannot be given anyone.
    let fired = core
        .fire_ticket(
            None,
            Some("walk-in".into()),
            None,
            None,
            None,
            Some(MONA.into()),
        )
        .await
        .unwrap();
    let ticket = fired.ticket_id.clone();
    let fire_request = |core: &crate::MadarCore| {
        let op = core
            .store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "open_ticket")
            .unwrap();
        serde_json::from_str::<serde_json::Value>(&op.payload).unwrap()["request"].clone()
    };
    assert!(
        fire_request(&core).get("customer_id").is_none(),
        "not sent without the permission"
    );
    assert!(matches!(
        core.set_ticket_customer(ticket.clone(), Some(MONA.into())),
        Err(crate::error::CoreError::Forbidden { .. })
    ));

    grant_customers(
        &core,
        &["customers.attach", "tickets.settle", "orders.settle"],
    );
    // Chosen on the open bill: kept here, shown at once, and the waiting fire takes it.
    core.set_ticket_customer(ticket.clone(), Some(OMAR.into()))
        .unwrap();
    core.set_ticket_customer(ticket.clone(), Some(MONA.into()))
        .unwrap();
    assert_eq!(fire_request(&core)["customer_id"], MONA);
    let bill = core
        .list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .find(|t| t.id == ticket)
        .unwrap();
    assert_eq!(bill.customer_id.as_deref(), Some(MONA));
    assert_eq!(
        core.get_ticket(ticket.clone())
            .await
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA)
    );

    // The settle names nobody itself: the bill's standing choice rides it.
    core.settle_ticket(
        ticket.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
    .await
    .expect("settled offline");
    let ops = core.store.list_active().unwrap();
    let settle = ops
        .iter()
        .find(|o| o.op_type == "settle_open_ticket")
        .unwrap();
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&settle.payload).unwrap()["request"]
            ["customer_id"],
        MONA
    );
    assert!(
        ops.iter().all(|o| o.op_type != "attach_customer"),
        "the settle carries it; nothing is attached beside it"
    );
    assert_eq!(
        core.order_customer(ticket.clone()).unwrap().unwrap().name,
        "Mona"
    );
    assert_eq!(
        core.ticket_customer_choice(&ticket),
        None,
        "the open bill's choice is spent"
    );

    // A change of mind after the settle was queued is the one attach, behind it.
    assert!(core
        .attach_customer(ticket.clone(), Some(OMAR.into()))
        .unwrap());
    assert!(
        core.attach_customer(ticket.clone(), Some(OMAR.into()))
            .unwrap(),
        "idempotent"
    );
    assert_eq!(
        core.order_customer(ticket.clone()).unwrap().unwrap().name,
        "Omar"
    );

    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    let of = |op: &str| {
        replayed
            .iter()
            .filter(|e| e["op"] == op)
            .collect::<Vec<_>>()
    };
    assert_eq!(of("fire_open_ticket")[0]["request"]["customer_id"], MONA);
    assert_eq!(of("settle_open_ticket")[0]["request"]["customer_id"], MONA);
    let attaches = of("attach_customer");
    assert_eq!(
        attaches.len(),
        1,
        "one attach: the later choice, never a copy of the settle's"
    );
    assert_eq!(
        (
            attaches[0]["order_id"].as_str(),
            attaches[0]["customer_id"].as_str()
        ),
        (Some(SERVER_ORDER), Some(OMAR))
    );
    let at = |op: &str| replayed.iter().position(|e| e["op"] == op).unwrap();
    assert!(
        at("settle_open_ticket") < at("attach_customer"),
        "the last choice lands last"
    );
    assert_eq!(core.sync_status().dead_outbox, 0);
    assert_eq!(
        core.order_customer(SERVER_ORDER.into())
            .unwrap()
            .map(|c| c.name)
            .as_deref(),
        Some("Omar")
    );
}

/// New core, OLD server: it ignores `customer_id` on a settle and answers with
/// no customer. The choice then follows as the attach it always was — once.
#[tokio::test]
async fn a_settle_answered_by_an_older_server_is_followed_by_one_attach() {
    const SERVER_ORDER: &str = "00000000-0000-0000-0000-00000000a11d";
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        Some(match r.json()["op"].as_str().unwrap_or("") {
            "settle_open_ticket" => {
                StubResponse::json(200, serde_json::json!({"id": SERVER_ORDER}))
            }
            _ => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string()}),
            ),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "tickets.settle", "orders.settle"],
    );
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    let fired = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    core.settle_ticket(
        fired.ticket_id.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
        Some(MONA.into()),
        None,
    )
    .await
    .expect("settled");
    for _ in 0..6 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    let attaches: Vec<_> = replayed
        .iter()
        .filter(|e| e["op"] == "attach_customer")
        .collect();
    assert_eq!(attaches.len(), 1);
    assert_eq!(
        (
            attaches[0]["order_id"].as_str(),
            attaches[0]["customer_id"].as_str()
        ),
        (Some(SERVER_ORDER), Some(MONA))
    );
    assert_eq!(core.sync_status().dead_outbox, 0);
}

/// Taking the customer off a bill the SERVER gave one cannot ride the settle
/// (no customer there means "the bill's own"), so it follows it; on a bill
/// that names nobody it is nothing to send at all.
#[tokio::test]
async fn a_customer_taken_off_a_bill_is_removed_after_its_settle() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "tickets.settle", "orders.settle"],
    );
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    let bill = |id: &str, customer: Option<&str>| {
        let mut v = serde_json::json!({"id": id, "branch_id": testkit::BRANCH, "status": "open", "subtotal": 800,
            "opened_at": "2026-09-13T09:00:00Z", "opened_by": testkit::TELLER, "items": [],
            "bill": {"subtotal": 800, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": 0, "total": 800,
                     "tax_rate": 0.0, "service_charge_rate": 0.0, "tax_inclusive": false}});
        if let Some(c) = customer {
            v["customer_id"] = serde_json::json!(c);
        }
        v
    };
    let (hers, nobodys) = (uid("bill-hers"), uid("bill-nobodys"));
    // `nobodys` comes from a server that predates the field: no key at all.
    seed_rows(
        &core,
        &[
            ("open_ticket", bill(&hers, Some(MONA))),
            ("open_ticket", bill(&nobodys, None)),
        ],
    );
    let shown = core.list_open_tickets().await.unwrap();
    assert_eq!(
        shown
            .iter()
            .find(|t| t.id == hers)
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA),
        "another till's pick shows here"
    );
    assert_eq!(
        shown.iter().find(|t| t.id == nobodys).unwrap().customer_id,
        None
    );

    core.set_ticket_customer(hers.clone(), None).unwrap();
    core.set_ticket_customer(nobodys.clone(), None).unwrap();
    assert_eq!(
        core.get_ticket(hers.clone()).await.unwrap().customer_id,
        None,
        "off the bill at once"
    );
    assert_eq!(
        core.ticket_customer_choice(&nobodys),
        None,
        "nothing to remember"
    );
    for t in [&hers, &nobodys] {
        core.settle_ticket(
            t.clone(),
            till.id.clone(),
            CASH.into(),
            Some(1_000),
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
        .await
        .expect("settled offline");
    }
    let ops = core.store.list_active().unwrap();
    let payload = |o: &crate::store::OutboxItem| {
        serde_json::from_str::<serde_json::Value>(&o.payload).unwrap()
    };
    assert!(ops
        .iter()
        .filter(|o| o.op_type == "settle_open_ticket")
        .all(|o| payload(o)["request"].get("customer_id").is_none()));
    let attaches: Vec<_> = ops
        .iter()
        .filter(|o| o.op_type == "attach_customer")
        .collect();
    assert_eq!(attaches.len(), 1);
    assert_eq!(
        (
            payload(attaches[0])["order_id"].as_str(),
            payload(attaches[0])["customer_id"].is_null()
        ),
        (Some(hers.as_str()), true)
    );
    let settle = ops
        .iter()
        .find(|o| o.id == format!("{hers}:settle"))
        .unwrap();
    assert_eq!(attaches[0].depends_on_seq, Some(settle.seq));
    // The removal itself stays queued AHEAD of the settle (2026-12-13): the
    // server's bill names nobody when the settle lands, so the sale is never
    // hers, not even until the attach that follows it.
    let removal: Vec<_> = ops
        .iter()
        .filter(|o| o.op_type == "set_ticket_customer")
        .collect();
    assert_eq!(removal.len(), 1, "{removal:?}");
    assert_eq!(
        payload(removal[0])["ticket_id"].as_str(),
        Some(hers.as_str())
    );
    assert!(payload(removal[0])["customer_id"].is_null());
    assert!(removal[0].seq < settle.seq, "the removal goes first");
    assert!(core.order_customer(hers).unwrap().is_none());
}

/// The server was told of a pick and the feed has not brought the bill back
/// yet: taking them off is still an act to send, or the paid sale is theirs.
#[tokio::test]
async fn a_customer_taken_off_before_the_feed_shows_them_is_still_removed() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    grant_customers(&core, &["customers.attach"]);
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    let bill = uid("bill-stale");
    seed_rows(&core, &[("open_ticket", open_bill(&bill, Some(None)))]);
    let queued = || {
        let ops = core.store.list_active().unwrap();
        ops.into_iter()
            .filter(|o| o.op_type == "set_ticket_customer")
            .collect::<Vec<_>>()
    };

    // Never sent: nothing to take back.
    core.set_ticket_customer(bill.clone(), Some(MONA.into()))
        .unwrap();
    core.set_ticket_customer(bill.clone(), None).unwrap();
    assert!(queued().is_empty());
    assert_eq!(core.ticket_customer_choice(&bill), None);

    core.set_ticket_customer(bill.clone(), Some(MONA.into()))
        .unwrap();
    let pick = queued().remove(0);
    core.store.mark_acked(pick.seq, None).unwrap();
    core.note_ticket_customer_sent(&pick.payload, Some(9));
    core.set_ticket_customer(bill.clone(), None).unwrap();
    let removal = queued().remove(0);
    let body: serde_json::Value = serde_json::from_str(&removal.payload).unwrap();
    assert!(body["customer_id"].is_null(), "{body}");
    assert_eq!(core.ticket_customer_choice(&bill), Some(None));
}

/// A sale this till put on Mona and another till moved to Omar is Omar's visit
/// here too, once the feed says so.
#[tokio::test]
async fn a_sale_moved_to_another_customer_is_their_visit() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    const OMAR: &str = "00000000-0000-0000-0000-0000000000a2";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    grant_customers(&core, &["customers.attach"]);
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    seed_customer(&core, serde_json::json!({"id": OMAR, "name": "Omar"}));
    core.cart_add(None, uid("item-latte"), "Latte".into(), 1_000)
        .unwrap();
    let okey = core
        .checkout(None, sale_input(None, None))
        .await
        .unwrap()
        .local_order_id;
    core.attach_customer(okey.clone(), Some(MONA.into()))
        .unwrap();
    let visits = |who: &str| core.local_visits(None).get(who).map_or(0, Vec::len);
    assert_eq!((visits(MONA), visits(OMAR)), (1, 0), "still queued: hers");

    core.store
        .with_conn(|c| {
            c.execute("UPDATE outbox SET status='acked'", [])?;
            c.execute(
                "UPDATE ledger_orders SET raw=json_set(raw,'$.customer_id',?2) WHERE okey=?1",
                [okey.as_str(), OMAR],
            )?;
            Ok(())
        })
        .unwrap();
    assert_eq!((visits(MONA), visits(OMAR)), (0, 1));
}

/// The cart's customer, through the one core call every pick and the cart's
/// Remove go through: on, parked and resumed with the order, then off with
/// nothing of them left: no id, no name, nothing on the sale that follows.
#[tokio::test]
async fn a_customer_taken_off_the_cart_leaves_nothing_on_the_sale() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(1_000, None).await.unwrap();
    grant_customers(&core, &["customers.attach"]);
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    let m = core
        .cart_set_customer(None, Some(MONA.into()), Some("Mona".into()))
        .unwrap();
    assert_eq!(
        (m.customer_id.as_deref(), m.name.as_str()),
        (Some(MONA), "Mona")
    );

    // Parked and resumed: still hers.
    core.hold_cart(None, "Mona".into(), None, None).unwrap();
    assert_eq!(
        core.cart_meta(None).unwrap().customer_id,
        None,
        "the spent cart forgets her"
    );
    let draft = core.list_drafts().unwrap().into_iter().next().unwrap();
    core.switch_to_draft(None, draft.id, None, None).unwrap();
    let m = core.cart_meta(None).unwrap();
    assert_eq!(
        (m.customer_id.as_deref(), m.customer_name.as_deref()),
        (Some(MONA), Some("Mona"))
    );

    // Off: nothing of her is left on the order, and the sale names nobody.
    let m = core.cart_set_customer(None, None, None).unwrap();
    assert_eq!(
        (m.customer_id, m.customer_name, m.name.as_str()),
        (None, None, "")
    );
    assert_eq!(core.cart_meta(None).unwrap().customer_id, None);
    let mut input = sale_input(None, None);
    input.customer_id = core.cart_meta(None).unwrap().customer_id;
    let receipt = core.checkout(None, input).await.unwrap();
    assert_eq!(receipt.customer_name, None, "nothing of her on the receipt");
    let ops = core.store.list_active().unwrap();
    let sale = ops.iter().find(|o| o.op_type == "create_order").unwrap();
    let body: serde_json::Value = serde_json::from_str(&sale.payload).unwrap();
    assert!(
        body["request"]
            .get("customer_id")
            .is_none_or(|c| c.is_null()),
        "{body}"
    );
    assert!(
        body["request"]
            .get("loyalty_customer_id")
            .is_none_or(|c| c.is_null()),
        "{body}"
    );
    assert!(ops
        .iter()
        .all(|o| o.op_type != "attach_customer" && o.op_type != "award_loyalty_points"));
}

#[cfg(test)]
fn open_bill(id: &str, customer: Option<Option<&str>>) -> serde_json::Value {
    let mut v = serde_json::json!({"id": id, "branch_id": testkit::BRANCH, "status": "open", "subtotal": 800,
        "opened_at": "2026-09-13T09:00:00Z", "opened_by": testkit::TELLER, "items": [],
        "bill": {"subtotal": 800, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": 0, "total": 800,
                 "tax_rate": 0.0, "service_charge_rate": 0.0, "tax_inclusive": false}});
    // `None` is a server that predates the field; `Some(None)` names nobody.
    if let Some(c) = customer {
        v["customer_id"] = serde_json::json!(c);
    }
    v
}

#[cfg(test)]
fn pull_bill(core: &crate::MadarCore, seq: i64, bill: serde_json::Value) {
    let resp = madar_api::models::PullResponse {
        next: Some(Some(seq)),
        changes: Some(vec![madar_api::models::PullChange {
            seq,
            r#type: "open_ticket".into(),
            id: uuid::Uuid::parse_str(bill["id"].as_str().unwrap()).unwrap(),
            op: "upsert".into(),
            data: bill,
        }]),
        ..Default::default()
    };
    crate::sync_pull::apply_page(
        &core.store,
        testkit::BRANCH,
        &resp,
        &crate::sync_pull::protected_rows(&core.store),
        true,
    )
    .unwrap();
}

#[cfg(test)]
async fn drain(core: &crate::MadarCore) {
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
}

/// A customer picked on a bill that is ALREADY open is sent at once, so the
/// other tills show them before the settle. After the server's answer the
/// feed decides (another till's later pick wins here too), and the settle
/// that follows neither re-sends the choice nor attaches it a second time.
#[tokio::test]
async fn a_customer_picked_on_an_open_bill_reaches_the_other_tills() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    const OMAR: &str = "00000000-0000-0000-0000-0000000000a2";
    let stub = Stub::start(move |r| {
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let env = r.json();
        Some(match env["op"].as_str().unwrap_or("") {
            "set_ticket_customer" => StubResponse::json(
                200,
                serde_json::json!({"id": env["ticket_id"], "customer_id": env["customer_id"]}),
            ),
            "settle_open_ticket" => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string(), "customer_id": OMAR}),
            ),
            _ => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string()}),
            ),
        })
    })
    .await;
    let a = testkit::online_core(&stub.base, "").await;
    seed_methods(&a);
    let till = a.open_till(1_000, None).await.unwrap().till.unwrap();
    seed_customer(&a, serde_json::json!({"id": MONA, "name": "Mona"}));
    seed_customer(&a, serde_json::json!({"id": OMAR, "name": "Omar"}));
    let ticket = uid("bill-open");
    seed_rows(&a, &[("open_ticket", open_bill(&ticket, Some(None)))]);

    grant_customers(&a, &["tickets.settle", "orders.settle"]);
    assert!(matches!(
        a.set_ticket_customer(ticket.clone(), Some(MONA.into())),
        Err(crate::error::CoreError::Forbidden { .. })
    ));
    grant_customers(&a, &["customers.attach", "tickets.settle", "orders.settle"]);
    a.set_ticket_customer(ticket.clone(), Some(MONA.into()))
        .unwrap();
    assert_eq!(
        a.get_ticket(ticket.clone())
            .await
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA),
        "shown at once"
    );
    drain(&a).await;
    let sent: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .filter(|e| e["op"] == "set_ticket_customer")
        .collect();
    assert_eq!(sent.len(), 1);
    assert_eq!(
        sent[0],
        serde_json::json!({"op": "set_ticket_customer", "teller_id": testkit::TELLER, "ticket_id": ticket, "customer_id": MONA}),
        "the wire shape, beside attach_customer's"
    );
    assert_eq!(a.sync_status().pending_outbox, 0);
    // Answered, and the feed has not caught up: the choice still shows.
    assert_eq!(
        a.get_ticket(ticket.clone())
            .await
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA)
    );

    // A second device learns it from the pull alone.
    let b = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&b, &[("open_ticket", open_bill(&ticket, Some(None)))]);
    pull_bill(&b, 7, open_bill(&ticket, Some(Some(MONA))));
    let seen = b.list_open_tickets().await.unwrap();
    assert_eq!(
        seen.iter()
            .find(|t| t.id == ticket)
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA)
    );

    // The other till picks someone else: acknowledged here, the server wins.
    pull_bill(&a, 9, open_bill(&ticket, Some(Some(OMAR))));
    assert_eq!(
        a.get_ticket(ticket.clone())
            .await
            .unwrap()
            .customer_id
            .as_deref(),
        Some(OMAR)
    );
    assert_eq!(a.ticket_customer_choice(&ticket), None);

    // The settle says nothing of its own — the bill's customer is the server's
    // — and nothing is sent or attached beside it.
    a.settle_ticket(
        ticket.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
    .await
    .expect("settled");
    drain(&a).await;
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    let of = |op: &str| replayed.iter().filter(|e| e["op"] == op).count();
    assert_eq!(
        (
            of("set_ticket_customer"),
            of("attach_customer"),
            of("settle_open_ticket")
        ),
        (1, 0, 1)
    );
    assert_eq!(a.sync_status().dead_outbox, 0);
}

/// Picked offline and changed: ONE op, with the last choice, behind a customer
/// added here. A settle queued before it ever left carries the choice itself,
/// so the op is withdrawn. On a bill whose fire is still queued the fire
/// carries it, and the choice follows the bill to the server's id.
#[tokio::test]
async fn a_bills_customer_changed_offline_is_sent_once_with_the_last_choice() {
    const SERVER_TICKET: &str = "00000000-0000-0000-0000-00000000f00d";
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    const OMAR: &str = "00000000-0000-0000-0000-0000000000a2";
    let up = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        Some(match r.json()["op"].as_str().unwrap_or("") {
            "fire_open_ticket" => StubResponse::json(
                200,
                serde_json::json!({"id": SERVER_TICKET, "status": "open"}),
            ),
            _ => StubResponse::json(
                200,
                serde_json::json!({"id": uuid::Uuid::new_v4().to_string()}),
            ),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(
        &core,
        &[
            "customers.attach",
            "customers.create",
            "tickets.settle",
            "orders.settle",
        ],
    );
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    seed_customer(&core, serde_json::json!({"id": OMAR, "name": "Omar"}));
    let (first, second) = (uid("bill-one"), uid("bill-two"));
    seed_rows(
        &core,
        &[
            ("open_ticket", open_bill(&first, Some(None))),
            ("open_ticket", open_bill(&second, Some(None))),
        ],
    );

    core.set_ticket_customer(first.clone(), Some(OMAR.into()))
        .unwrap();
    core.set_ticket_customer(first.clone(), Some(MONA.into()))
        .unwrap();
    let hana = core.create_customer("Hana".into(), None).unwrap();
    core.set_ticket_customer(first.clone(), Some(hana.id.clone()))
        .unwrap();
    let ops = core.store.list_active().unwrap();
    let choices: Vec<_> = ops
        .iter()
        .filter(|o| o.op_type == "set_ticket_customer")
        .collect();
    assert_eq!(choices.len(), 1, "one op per bill");
    assert_eq!(choices[0].id, format!("ticket-customer:{first}"));
    assert_eq!(
        choices[0].idempotency_key,
        format!("ticket-customer:{first}")
    );
    let create = ops.iter().find(|o| o.op_type == "create_customer").unwrap();
    assert_eq!(
        choices[0].depends_on_seq,
        Some(create.seq),
        "behind the customer it names"
    );

    // Picked and then taken off a bill that names nobody: nothing to send.
    core.set_ticket_customer(second.clone(), Some(OMAR.into()))
        .unwrap();
    core.set_ticket_customer(second.clone(), None).unwrap();
    assert!(core
        .store
        .list_active()
        .unwrap()
        .iter()
        .all(|o| o.id != format!("ticket-customer:{second}")));
    // Picked, then settled before it left: the settle carries it, the op goes.
    core.set_ticket_customer(second.clone(), Some(OMAR.into()))
        .unwrap();
    core.settle_ticket(
        second.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
    .await
    .expect("settled offline");
    assert!(core
        .store
        .list_active()
        .unwrap()
        .iter()
        .all(|o| o.id != format!("ticket-customer:{second}")));

    // A bill fired here and not yet sent: its fire carries the choice — first
    // the one kept with the cart, then the one made on the bill.
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 500)
        .unwrap();
    crate::cart::set_meta(
        &core.store,
        None,
        &crate::cart::CartMeta {
            name: "Omar".into(),
            customer_id: Some(OMAR.into()),
            ..Default::default()
        },
    )
    .unwrap();
    let fired = core
        .fire_ticket(None, Some("Omar".into()), None, None, None, None)
        .await
        .unwrap();
    let fire = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.id == fired.ticket_id)
        .unwrap();
    assert_eq!(
        serde_json::from_str::<serde_json::Value>(&fire.payload).unwrap()["request"]["customer_id"],
        OMAR,
        "the cart's customer"
    );
    core.set_ticket_customer(fired.ticket_id.clone(), Some(MONA.into()))
        .unwrap();
    assert!(core
        .store
        .list_active()
        .unwrap()
        .iter()
        .all(|o| o.id != format!("ticket-customer:{}", fired.ticket_id)));

    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    drain(&core).await;
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    let sent: Vec<_> = replayed
        .iter()
        .filter(|e| e["op"] == "set_ticket_customer")
        .collect();
    assert_eq!(sent.len(), 1, "one op, the last choice");
    assert_eq!(
        (
            sent[0]["ticket_id"].as_str(),
            sent[0]["customer_id"].as_str()
        ),
        (Some(first.as_str()), Some(hana.id.as_str()))
    );
    let at = |op: &str| replayed.iter().position(|e| e["op"] == op).unwrap();
    assert!(at("create_customer") < at("set_ticket_customer"));
    let settle = replayed
        .iter()
        .find(|e| e["op"] == "settle_open_ticket")
        .unwrap();
    assert_eq!(settle["request"]["customer_id"], OMAR);
    assert_eq!(
        replayed
            .iter()
            .find(|e| e["op"] == "fire_open_ticket")
            .unwrap()["request"]["customer_id"],
        MONA
    );
    assert_eq!(core.ticket_customer_choice(&fired.ticket_id), None);
    assert_eq!(
        core.ticket_customer_choice(SERVER_TICKET),
        Some(Some(MONA.into())),
        "the choice follows the bill to the server's id"
    );
    assert_eq!(
        (
            core.sync_status().dead_outbox,
            core.sync_status().pending_outbox
        ),
        (0, 0)
    );

    // Changed again on the bill the server now has: sent under ITS id.
    core.set_ticket_customer(fired.ticket_id.clone(), Some(OMAR.into()))
        .unwrap();
    drain(&core).await;
    let last = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .rfind(|e| e["op"] == "set_ticket_customer")
        .unwrap();
    assert_eq!(
        (last["ticket_id"].as_str(), last["customer_id"].as_str()),
        (Some(SERVER_TICKET), Some(OMAR))
    );
}

/// New core, OLD server: it does not know the op and refuses it. The op is
/// dropped quietly — no stuck row, nothing behind it held — the bill keeps
/// showing the choice, and the settle carries the customer as it always did.
#[tokio::test]
async fn an_older_server_refusing_the_bills_customer_loses_nothing() {
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";
    let up = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        Some(match r.json()["op"].as_str().unwrap_or("") {
            "set_ticket_customer" => StubResponse::text(
                400,
                r#"{"error":"Bad request: Json deserialize error: unknown variant `set_ticket_customer`, expected one of `open_till`, `create_order`"}"#,
            ),
            _ => StubResponse::json(200, serde_json::json!({"id": uuid::Uuid::new_v4().to_string()})),
        })
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    let till = core.open_till(1_000, None).await.unwrap().till.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "tickets.settle", "orders.settle"],
    );
    seed_customer(&core, serde_json::json!({"id": MONA, "name": "Mona"}));
    let ticket = uid("bill-old-server");
    seed_rows(&core, &[("open_ticket", open_bill(&ticket, None))]);

    core.set_ticket_customer(ticket.clone(), Some(MONA.into()))
        .unwrap();
    let sale = ring(&core, 1_000, CASH, 1_000).await.local_order_id;
    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    drain(&core).await;
    let replayed: Vec<_> = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .collect();
    assert_eq!(
        replayed
            .iter()
            .filter(|e| e["op"] == "set_ticket_customer")
            .count(),
        1,
        "asked once, never retried"
    );
    assert!(
        replayed.iter().any(|e| e["op"] == "create_order"),
        "the sale queued behind it went out"
    );
    assert_eq!(
        (
            core.sync_status().dead_outbox,
            core.sync_status().pending_outbox
        ),
        (0, 0),
        "dropped, not stuck"
    );
    assert!(core
        .store
        .list_active()
        .unwrap()
        .iter()
        .all(|o| o.id != sale && o.op_type != "set_ticket_customer"));

    // The older server's row never names a customer: the choice stands…
    pull_bill(&core, 12, open_bill(&ticket, None));
    assert_eq!(
        core.get_ticket(ticket.clone())
            .await
            .unwrap()
            .customer_id
            .as_deref(),
        Some(MONA)
    );
    // … and rides the settle.
    core.settle_ticket(
        ticket.clone(),
        till.id.clone(),
        CASH.into(),
        Some(1_000),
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
    .await
    .expect("settled");
    let ops = core.store.list_active().unwrap();
    let settle = ops.iter().find(|o| o.op_type == "settle_open_ticket");
    let sent_settle = stub
        .requests("/sync/replay")
        .into_iter()
        .map(|r| r.json())
        .find(|e| e["op"] == "settle_open_ticket");
    let request = match (settle, sent_settle) {
        (Some(op), _) => {
            serde_json::from_str::<serde_json::Value>(&op.payload).unwrap()["request"].clone()
        }
        (None, Some(env)) => env["request"].clone(),
        _ => panic!("the settle is neither queued nor sent"),
    };
    assert_eq!(request["customer_id"], MONA);
}

/// Queue rule 8: a close with nothing parked warns about nothing.
#[tokio::test]
async fn a_close_with_nothing_held_has_no_warning() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    let p = core.close_preflight();
    assert_eq!((p.held_count, p.held_total_minor), (0, 0));
    assert!(p.held.is_empty());
    core.close_till_confirmed(0, None, vec![], false)
        .await
        .expect("nothing to warn about");
}

/// Queue rule 8: another person's parked order is listed by name, author and
/// total; the close refuses until the teller chooses to close anyway, and then
/// records it and leaves it parked (with the cart in hand parked beside it).
#[tokio::test]
async fn a_close_lists_someone_elses_held_order_and_closing_anyway_records_and_keeps_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    let line = serde_json::json!({ "lines": [{ "item_id": "i", "name": "Latte", "unit_price_minor": 4000,
        "qty": 2, "addons": [], "optionals": [] }] });
    crate::cart::set_cart_payload(&core.store, None, &line).unwrap();
    core.hold_cart(None, "Omar".into(), None, None).unwrap();
    let mut list = crate::held::load_held(&core.store).unwrap();
    list[0].created_by = Some("someone-else".into());
    list[0].created_by_name = Some("Ali".into());
    core.store
        .kv_put(
            crate::held::K_HELD_MIRROR,
            &serde_json::to_string(&list).unwrap(),
        )
        .unwrap();
    crate::cart::set_cart_payload(&core.store, None, &line).unwrap();

    let p = core.close_preflight();
    assert_eq!(p.held_count, 2, "{p:?}");
    let omar = p.held.iter().find(|h| !h.in_hand).unwrap();
    assert_eq!(omar.label, "Omar");
    assert_eq!(omar.started_by_name.as_deref(), Some("Ali"));
    assert_eq!(omar.total_minor, 8000);
    assert!(p
        .held
        .iter()
        .any(|h| h.in_hand && h.started_by_name.is_none()));
    assert_eq!(p.held_total_minor, 16000);
    assert!(p.title.contains('2'));

    let refused = core.close_till_confirmed(0, None, vec![], false).await;
    assert!(
        matches!(refused, Err(crate::error::CoreError::Validation { .. })),
        "{refused:?}"
    );
    assert!(
        core.current_till().unwrap().is_some_and(|t| t.is_open),
        "nothing closed"
    );

    core.close_till_confirmed(0, None, vec![], true)
        .await
        .expect("close anyway");
    let drafts = core.list_drafts().unwrap();
    assert_eq!(
        drafts.len(),
        2,
        "both stay parked for the next till: {drafts:?}"
    );
    assert!(core.cart_lines(None).unwrap().is_empty());
    let op = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .find(|i| i.op_type == "close_till")
        .unwrap();
    let payload: serde_json::Value = serde_json::from_str(&op.payload).unwrap();
    assert_eq!(payload["request"]["held_orders_left_open"], 2);
    assert_eq!(payload["request"]["held_orders_left_open_total"], 16000);
    let report = core
        .till_report_for(op.till_id.clone().unwrap())
        .await
        .unwrap();
    assert_eq!(
        report.held_orders_left_open,
        Some(2),
        "the Z report says so"
    );
    assert_eq!(report.held_orders_left_open_total_minor, Some(16000));
}

// ── cash spot (owner design 2026-09-16 item 5, corrected 2026-09-17) ───────

fn grant_spot(core: &crate::MadarCore, held: bool) {
    let mut g = core.session.write().unwrap();
    let s = g.as_mut().unwrap();
    s.authz = Some(crate::session::AuthzGrants {
        capabilities: if held {
            vec!["pos.sign_in".into(), crate::cash_spot::CAP_CASH_SPOT.into()]
        } else {
            vec!["pos.sign_in".into()]
        },
        ask_manager: vec![],
        limits: Default::default(),
        owner: false,
    });
}

#[tokio::test]
async fn without_the_grant_the_till_counts_blind_and_one_pin_unlocks_one_look() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_rows(&core, &[]);
    core.open_till(1_000, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    grant_spot(&core, false);

    assert!(!core.till_figures_visible());
    assert_eq!(
        core.cash_spot_access().outcome,
        "needs_approval",
        "the button stays, behind a PIN"
    );
    assert!(matches!(
        core.till_report_checked().await,
        Err(crate::error::CoreError::Forbidden { .. })
    ));
    let p = core.close_till_preview_checked().await.unwrap();
    assert!(p.figures_hidden);
    assert_eq!(p.expected_cash_minor, 0);
    assert!(p.methods.iter().all(|m| m.system_total_minor == 0));
    assert!(matches!(
        core.cash_spot_view(None).await,
        Err(crate::error::CoreError::Forbidden { .. })
    ));
    assert!(matches!(
        core.close_figures(None).await,
        Err(crate::error::CoreError::Forbidden { .. })
    ));
    let fake = crate::approvals::ApprovalView {
        id: "nope".into(),
        capability: crate::cash_spot::CAP_CASH_SPOT.into(),
        approver_id: "m".into(),
        approver_name: "M".into(),
        amount_minor: None,
        percent_bps: None,
        value_minor: None,
        token: None,
    };
    assert!(
        core.cash_spot_view(Some(fake.clone())).await.is_err(),
        "a made-up approval unlocks nothing"
    );
    let till_id = core.current_till().unwrap().unwrap().id;
    assert!(core
        .store
        .with_conn(|c| crate::ledger::spot::for_till(c, &till_id))
        .unwrap()
        .is_empty());

    // A minted approval unlocks ONE look (and its print), then is spent.
    let a = crate::approvals::ApprovalView {
        id: "ok".into(),
        ..fake
    };
    core.store
        .kv_put("cash_spot:approval:ok", &serde_json::to_string(&a).unwrap())
        .unwrap();
    let view = core.cash_spot_view(Some(a.clone())).await.unwrap();
    assert_eq!(view.expected_cash_minor, 1_456);
    assert_eq!(
        view.report.expected_cash_minor, 1_456,
        "the full live report"
    );
    assert_eq!(view.views.len(), 1);
    assert_eq!(view.views[0].approved_by_name.as_deref(), Some("M"));
    assert!(!view.views[0].printed);
    let printed = core
        .record_cash_spot_print(view.view_id.clone())
        .await
        .unwrap();
    assert!(printed.printed);
    assert!(core.cash_spot_view(Some(a)).await.is_err(), "one look only");

    // Both queued ops name the view and carry the unlock; no amounts anywhere.
    let ops = core.store.pending().unwrap();
    let spot: Vec<_> = ops
        .iter()
        .filter(|o| o.op_type == "spot_report_view")
        .collect();
    assert_eq!(spot.len(), 2);
    for op in spot {
        let Ok((env, _)) = core.replay_envelope(op) else {
            panic!("envelope")
        };
        assert_eq!(env["op"], "spot_report_view");
        assert_eq!(env["request"]["id"], view.view_id.as_str());
        assert_eq!(env["approval"]["approver_id"], "m");
        assert!(env["request"].get("counted_cash").is_none());
    }

    // The blind close: a card count that disagrees is sent disagreed with a note.
    let lines = crate::till::resolve_blind_counts(
        vec![crate::till::ReconciliationInput {
            method: "Card".into(),
            status: "counted".into(),
            declared_amount_minor: Some(5),
            note: None,
        }],
        &core.close_till_preview().await.unwrap().methods,
        "blind",
    );
    assert_eq!(lines[0].status, "disagreed");
}

#[tokio::test]
async fn with_the_grant_a_look_is_recorded_offline_and_shows_on_the_z_report() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_rows(&core, &[]);
    let till = core.open_till(1_000, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    grant_spot(&core, true);

    assert_eq!(core.cash_spot_access().outcome, "allow");
    let view = core.cash_spot_view(None).await.unwrap();
    assert_eq!(view.expected_cash_minor, 1_456);
    assert!(view.methods[0].is_cash);
    assert!(view.views[0].approved_by_name.is_none());
    core.record_cash_spot_print(view.view_id.clone())
        .await
        .unwrap();
    let report = core.till_report_checked().await.unwrap();
    assert_eq!(report.spot_views.len(), 1);
    assert!(report.spot_views[0].printed);
    assert!(report.spot_views[0].queued);
    assert_eq!(
        report.expected_cash_minor, 1_456,
        "a look never moves the drawer"
    );
    assert!(
        !core
            .close_till_preview_checked()
            .await
            .unwrap()
            .figures_hidden
    );
    assert!(core.close_figures(None).await.is_ok());

    // The feed brings the same look inside the till row: still one row.
    let id = view.view_id.clone();
    let till_id = till.till.map(|t| t.id).unwrap_or_default();
    core.store
        .with_tx(|tx| {
            crate::ledger::spot::from_till_row(tx, &serde_json::json!({"id": till_id, "spot_views": [
                {"id": id, "till_id": till_id, "viewed_by_name": "Sara", "printed": true, "viewed_at": "2026-09-17T09:00:00Z"}
            ]}))
        })
        .unwrap();
    assert_eq!(
        core.till_report_checked().await.unwrap().spot_views.len(),
        1
    );
}

/// `till.cash_spot_check` widened (owner, 2026-09-19): it is "may see this
/// till's money figures", so the Till section's SHIFT TOTALS go with the
/// report — and the past-orders screen still does not.
#[tokio::test]
async fn without_the_grant_the_shift_totals_are_hidden_but_past_orders_are_not() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_rows(&core, &[]);
    core.open_till(1_000, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    ring(&core, 700, CASH, 700).await;
    grant_spot(&core, false);

    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(orders.len(), 2, "the sales themselves are always listed");
    // Past orders: the list, and each sale's own total, are never gated.
    assert!(orders.iter().all(|o| o.total_minor > 0));
    let plain = core.till_stats(orders.clone());
    assert_eq!(
        plain.order_count, 2,
        "the past-orders header keeps its count"
    );
    assert!(plain.sales_minor > 0);

    // The Till section asks the checked one, and is refused.
    assert!(matches!(
        core.till_stats_checked(orders.clone()),
        Err(crate::error::CoreError::Forbidden { .. })
    ));
    // …and the close screen's per-method counts go too.
    let p = core.close_till_preview_checked().await.unwrap();
    assert!(p.figures_hidden);
    assert!(p
        .methods
        .iter()
        .all(|m| m.order_count == 0 && m.system_total_minor == 0));

    // One manager PIN unlocks one look at the same figures, unchanged.
    let a = crate::approvals::ApprovalView {
        id: "ok".into(),
        capability: crate::cash_spot::CAP_CASH_SPOT.into(),
        approver_id: "m".into(),
        approver_name: "M".into(),
        amount_minor: None,
        percent_bps: None,
        value_minor: None,
        token: None,
    };
    core.store
        .kv_put("cash_spot:approval:ok", &serde_json::to_string(&a).unwrap())
        .unwrap();
    let figures = core.close_figures(Some(a)).await.unwrap();
    assert!(!figures.figures_hidden);
    assert!(figures.expected_cash_minor > 0);

    // The blind close: after it, the finished report is still theirs to see
    // and to print (owner decision 1 — today's behaviour, unchanged).
    let till_id = core.current_till().unwrap().unwrap().id;
    core.close_till_confirmed(1_000, Some("blind".into()), vec![], false)
        .await
        .unwrap();
    let report = core.till_report_for_checked(till_id).await.unwrap();
    assert!(!report.is_open);
    assert!(
        report.expected_cash_minor > 0,
        "the closed report carries its figures"
    );
    // The past orders of that closed till are still listed with their totals.
    assert!(!core
        .till_stats(core.list_till_orders().await.unwrap_or_default())
        .sales_minor
        .is_negative());
}

/// With the grant nothing changes: the shift totals are the plain ones.
#[tokio::test]
async fn with_the_grant_the_shift_totals_are_the_plain_ones() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_rows(&core, &[]);
    core.open_till(1_000, None).await.unwrap();
    ring(&core, 400, CASH, 400).await;
    grant_spot(&core, true);

    let orders = core.list_till_orders().await.unwrap();
    assert_eq!(
        core.till_stats_checked(orders.clone()).unwrap(),
        core.till_stats(orders),
    );
    let p = core.close_till_preview_checked().await.unwrap();
    assert!(!p.figures_hidden);
    assert!(p.methods.iter().any(|m| m.order_count > 0));
}

// ── The Customers tab (owner, 2026-12-12) ───────────────────────────────────

/// A customer edited offline: the till shows it at once, the edit waits behind
/// the customer's own create, a number someone else holds is refused by name,
/// and a dead edit thrown away puts the server's row back.
#[tokio::test]
async fn a_customer_edited_offline_shows_at_once_and_queues_behind_their_create() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "customers.create", "customers.view"],
    );
    let omar = uid("cust-omar");
    seed_customer(
        &core,
        serde_json::json!({"id": omar, "name": "Omar", "phone": "01112223333", "phone_key": "201112223333",
                           "updated_at": "2026-09-01T08:00:00Z"}),
    );
    let hana = core.create_customer("Hana".into(), None).unwrap();
    assert!(
        matches!(
            core.update_customer(hana.id.clone(), Some("Hana A.".into()), None),
            Err(crate::error::CoreError::Forbidden { .. })
        ),
        "editing is customers.edit"
    );
    grant_customers(
        &core,
        &[
            "customers.attach",
            "customers.create",
            "customers.view",
            "customers.edit",
        ],
    );
    // A server that has not said it takes a till's edit: none is offered or
    // queued (an older one would dead-letter it, review U1 B1).
    assert!(
        !core
            .customer_profile(hana.id.clone())
            .unwrap()
            .unwrap()
            .may_edit
    );
    match core.update_customer(hana.id.clone(), Some("Hana A.".into()), None) {
        Err(crate::error::CoreError::Validation { detail, .. }) => {
            assert!(detail.contains("dashboard"), "{detail}")
        }
        other => panic!("an older server: {other:?}"),
    }
    serve_edits(&core);
    assert!(
        core.customer_profile(hana.id.clone())
            .unwrap()
            .unwrap()
            .may_edit
    );
    match core.update_customer(hana.id.clone(), None, Some("+201112223333".into())) {
        Err(crate::error::CoreError::Validation { field, detail }) => {
            assert_eq!(field, "phone");
            assert!(detail.contains("Omar"), "{detail}");
        }
        other => panic!("a number Omar holds: {other:?}"),
    }
    let v = core
        .update_customer(
            hana.id.clone(),
            Some(" Hana Adel ".into()),
            Some("0122 333 4444".into()),
        )
        .unwrap();
    assert_eq!(v.name, "Hana Adel");
    assert_eq!(
        core.customer_by_id(hana.id.clone()).unwrap().unwrap().name,
        "Hana Adel"
    );
    assert_eq!(
        core.search_customers("01223334444".into()).unwrap()[0].id,
        hana.id,
        "found by the new number"
    );

    let ops = core.store.list_active().unwrap();
    let create = ops.iter().find(|o| o.op_type == "create_customer").unwrap();
    let edit = ops.iter().find(|o| o.op_type == "update_customer").unwrap();
    assert_eq!(
        edit.depends_on_seq,
        Some(create.seq),
        "the edit waits for the create"
    );
    assert_eq!(edit.entity_id.as_deref(), Some(hana.id.as_str()));
    let (env, _) = core
        .replay_envelope(edit)
        .map_err(|_| "no envelope")
        .unwrap();
    assert_eq!(env["op"], "update_customer");
    assert_eq!(env["teller_id"], testkit::TELLER);
    assert_eq!(env["customer_id"], hana.id.as_str());
    assert_eq!(env["branch_id"], testkit::BRANCH);
    assert_eq!(
        env["request"],
        serde_json::json!({"name": "Hana Adel", "phone": "0122 333 4444"})
    );
    assert!(env["edit_id"]
        .as_str()
        .is_some_and(|e| uuid::Uuid::parse_str(e).is_ok()));
    assert!(env["edited_at"].as_str().is_some());

    // The same name and number, however typed, is no edit.
    let before = core.store.list_active().unwrap().len();
    core.update_customer(
        hana.id.clone(),
        Some("Hana Adel".into()),
        Some("+20 122 333 4444".into()),
    )
    .unwrap();
    assert_eq!(core.store.list_active().unwrap().len(), before);

    // An edit of a customer the server has: the row is the till's until it lands.
    core.update_customer(omar.clone(), Some("Omar K".into()), None)
        .unwrap();
    assert!(crate::sync_pull::protected_rows(&core.store)
        .contains(&("customer".to_string(), omar.clone())));
    assert_eq!(
        core.customer_by_id(omar.clone()).unwrap().unwrap().name,
        "Omar K"
    );
    // Refused for good and thrown away: the server's row comes back.
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='dead' WHERE op_type='update_customer' AND entity_id=?1",
                [&omar],
            )?)
        })
        .unwrap();
    let dead = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.entity_id.as_deref() == Some(omar.as_str()))
        .unwrap();
    assert!(core.discard_outbox_item(dead.id, None).unwrap());
    assert_eq!(
        core.customer_by_id(omar.clone()).unwrap().unwrap().name,
        "Omar"
    );
    // A create thrown away takes its row: the server never had them.
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status='dead' WHERE entity_id=?1",
                [&hana.id],
            )?)
        })
        .unwrap();
    for op in core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .filter(|o| o.entity_id.as_deref() == Some(hana.id.as_str()))
    {
        core.discard_outbox_item(op.id, None).unwrap();
    }
    assert!(core.customer_by_id(hana.id.clone()).unwrap().is_none());
}

/// The table is every customer, most recent first (a visit or being added),
/// searchable and paged; a sale rung here moves its customer to the top and
/// counts in their profile before it syncs.
#[tokio::test]
async fn the_customers_tab_is_most_recent_first_and_counts_this_tills_sale() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(0, None).await.unwrap();
    grant_customers(
        &core,
        &["customers.attach", "customers.create", "customers.view"],
    );
    let (mona, ali, latte) = (uid("cust-mona"), uid("cust-ali"), uid("item-latte"));
    seed_customer(
        &core,
        // The server's real shapes (MadarRust `customer_profile_compute`, v1).
        serde_json::json!({"id": mona, "name": "Mona", "created_at": "2026-01-01T08:00:00Z",
            "visit_count": 4, "total_spent": 4000, "last_visit_on": "2026-09-01",
            "profile": {"v": 1, "visits": 4, "spent": 4000, "avg": 1000,
                "first_on": "2026-08-01", "last_on": "2026-09-01",
                "window": 4, "lines": 4, "cadence_days": 10.3, "daypart": "morning",
                "items": [{"id": latte, "name": "Latte", "size": null, "n": 4, "qty": 4, "way": {"size": null, "addons": []}}],
                "addons": [], "usual": {"id": latte, "name": "Latte", "size": null, "addons": [], "n": 4},
                "last": [{"id": latte, "name": "Latte", "size": null, "addons": [], "qty": 1}],
                "modes": {"takeaway": 4}, "pay": {"cash": 4}}}),
    );
    seed_customer(
        &core,
        serde_json::json!({"id": ali, "name": "Ali", "created_at": "2026-05-01T08:00:00Z", "visit_count": 0}),
    );
    let hana = core.create_customer("Hana".into(), None).unwrap();

    let names = |p: &crate::customer_profile::CustomerPageView| -> Vec<String> {
        p.rows.iter().map(|r| r.customer.name.clone()).collect()
    };
    let page = core.customers_page(String::new(), 0, 10).unwrap();
    assert_eq!(
        names(&page),
        ["Hana", "Mona", "Ali"],
        "added now, visited in September, added in May"
    );
    assert_eq!(page.total, 3);
    assert!(!page.has_more);
    assert_eq!(page.rows[1].visits, 4);
    assert_eq!(page.rows[1].favorite.as_deref(), Some("Latte"));
    // Days only, never times (owner, 2026-12-12).
    assert_eq!(page.rows[1].last_visit_at.as_deref(), Some("2026-09-01"));
    // Ali never bought: the server says so (0), so the profile shows the real
    // empty state, never "history on its way" (re-check NB6).
    let ali_profile = core.customer_profile(ali.clone()).unwrap().unwrap();
    assert!(!ali_profile.history_pending && !ali_profile.has_history);
    assert_eq!(page.rows[0].customer.id, hana.id);

    core.cart_add(None, latte.clone(), "Latte".into(), 1_000)
        .unwrap();
    let receipt = core
        .checkout(None, sale_input(Some(&mona), None))
        .await
        .unwrap();
    let page = core.customers_page(String::new(), 0, 10).unwrap();
    assert_eq!(names(&page), ["Mona", "Hana", "Ali"], "served a moment ago");
    assert_eq!(page.rows[0].visits, 5);
    assert_eq!(page.rows[0].spent_minor, 4000 + receipt.total_minor);
    assert!(!page.rows[0].last_visit_label.is_empty());

    assert_eq!(
        names(&core.customers_page("ali".into(), 0, 10).unwrap()),
        ["Ali"]
    );
    let paged = core.customers_page(String::new(), 1, 1).unwrap();
    assert_eq!(names(&paged), ["Hana"]);
    assert!(paged.has_more);
    assert_eq!(paged.total, 3);

    let p = core.customer_profile(mona.clone()).unwrap().unwrap();
    assert!(p.has_history && p.includes_local);
    assert_eq!(p.row.visits, 5);
    assert_eq!(p.usual.as_ref().map(|u| u.name.as_str()), Some("Latte"));
    assert_eq!(p.usual_detail, "5 of 5 visits");
    assert_eq!(p.last_order.len(), 1, "today's sale is the last order");
    assert_eq!(
        p.last_order[0].name, "Latte",
        "named from the profile: the menu here does not hold it"
    );
    assert!(
        !p.last_order[0].available,
        "not on this till's menu: shown, not offered"
    );
    assert!(core.customer_profile(uid("nobody")).unwrap().is_none());
}

/// A LAN peer's customer, added or edited: shown here at once, held by a
/// backup until it lands, each create and each edit its own event, and an
/// older edit heard later never undoes a newer one.
#[tokio::test]
async fn a_peers_customer_create_and_edit_show_here_and_are_backed_up() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&core, &[]);
    grant_customers(&core, &["customers.attach", "customers.view"]);
    let id = uid("peer-customer");
    let create = serde_json::json!({"op": "create_customer", "teller_id": testkit::TELLER,
        "request": {"id": id, "name": "Peer Hana", "phone": "01223334444", "branch_id": testkit::BRANCH}});
    let mut sub = core.store.subscribe_changes();
    crate::mirror_replay_op(&core.store, &create.to_string());
    let got = sub.next(Duration::from_millis(5)).await.unwrap();
    assert!(got.contains(&changes::CUSTOMERS.to_string()), "{got:?}");
    assert_eq!(
        core.customer_by_id(id.clone()).unwrap().unwrap().name,
        "Peer Hana"
    );
    assert!(crate::sync_pull::protected_rows(&core.store)
        .contains(&("customer".to_string(), id.clone())));
    crate::mirror_replay_op(&core.store, &create.to_string());
    assert_eq!(
        core.store.pending().unwrap().len(),
        1,
        "heard twice, backed up once"
    );

    let later =
        (madar_time::OffsetDateTime::now_utc() + madar_time::Duration::minutes(1)).rfc3339();
    let edit = |edit_id: &str, at: &str, name: &str| {
        serde_json::json!({"op": "update_customer", "teller_id": testkit::TELLER, "customer_id": id,
            "edit_id": uid(edit_id), "branch_id": testkit::BRANCH, "edited_at": at, "request": {"name": name}})
    };
    crate::mirror_replay_op(&core.store, &edit("e1", &later, "Peer Hana A.").to_string());
    assert_eq!(
        core.customer_by_id(id.clone()).unwrap().unwrap().name,
        "Peer Hana A."
    );
    crate::mirror_replay_op(
        &core.store,
        &edit("e0", "2020-01-01T00:00:00Z", "Stale").to_string(),
    );
    assert_eq!(
        core.customer_by_id(id.clone()).unwrap().unwrap().name,
        "Peer Hana A.",
        "the older edit does not undo it"
    );
    assert_eq!(
        core.store.pending().unwrap().len(),
        3,
        "each edit its own backup (the server weighs them)"
    );
    // Their keys on the LAN: one event per customer and per edit.
    let k = |v: &serde_json::Value| crate::lan_sync::op_key(v).unwrap();
    assert_ne!(
        k(&create),
        k(&serde_json::json!({"op": "create_customer", "request": {"id": uid("other")}}))
    );
    assert_ne!(k(&edit("e1", &later, "x")), k(&edit("e2", &later, "x")));
}

/// A customer edited here is kept the ledger's way (review U1, S1): the feed's
/// copy of them becomes the base and the queued edit is laid over it again,
/// a discarded edit shows the server's LATEST copy, and an ack folds the edit
/// in as the server answered it (a field it kept is not).
#[tokio::test]
async fn a_customer_edit_rides_over_the_servers_latest_copy() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    grant_customers(
        &core,
        &[
            "customers.attach",
            "customers.create",
            "customers.view",
            "customers.edit",
        ],
    );
    serve_edits(&core);
    let omar = uid("cust-omar");
    let srv = |name: &str, phone: &str| {
        serde_json::json!({"id": omar, "name": name, "phone": phone, "phone_key": crate::phone::canonical(phone),
                           "updated_at": "2026-12-01T08:00:00Z", "visit_count": 2})
    };
    seed_customer(&core, srv("Omar", "01112223333"));
    let shown = |core: &crate::MadarCore| {
        let c = core.customer_by_id(omar.clone()).unwrap().unwrap();
        (c.name, c.phone.unwrap_or_default())
    };
    core.update_customer(omar.clone(), None, Some("01223334444".into()))
        .unwrap();
    // The dashboard renames him meanwhile: the feed's row is kept, the queued
    // number laid over it (it used to be dropped while the edit was queued).
    pull_customer(&core, 6, srv("Omar Khaled", "01112223333"));
    assert_eq!(shown(&core), ("Omar Khaled".into(), "01223334444".into()));
    assert!(
        core.customer_by_id(omar.clone()).unwrap().unwrap().pending,
        "not synced yet"
    );
    core.update_customer(omar.clone(), Some("Omar K.".into()), None)
        .unwrap();
    let ops: Vec<_> = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .filter(|o| o.op_type == "update_customer")
        .collect();
    assert_eq!(ops.len(), 2);
    assert_eq!(
        ops[1].depends_on_seq,
        Some(ops[0].seq),
        "two edits of one customer go in order (N4)"
    );
    // The number is refused for good and thrown away: the server's latest
    // copy, with the rename still queued over it.
    core.store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='dead' WHERE id=?1", [&ops[0].id])?))
        .unwrap();
    assert!(core.discard_outbox_item(ops[0].id.clone(), None).unwrap());
    assert_eq!(shown(&core), ("Omar K.".into(), "01112223333".into()));
    // The rename lands: folded in, nothing queued, the row is the server's.
    ack_customer_op(
        &core,
        &ops[1].id,
        serde_json::json!({"id": omar, "status": "updated", "kept": []}),
        None,
    );
    assert_eq!(shown(&core), ("Omar K.".into(), "01112223333".into()));
    assert!(!core.customer_by_id(omar.clone()).unwrap().unwrap().pending);
    assert!(!crate::sync_pull::protected_rows(&core.store)
        .contains(&("customer".to_string(), omar.clone())));
    // Another rename the server keeps its own newer name over: the ack shows
    // the server's, not the till's.
    core.update_customer(omar.clone(), Some("Till name".into()), None)
        .unwrap();
    pull_customer(&core, 8, srv("Dashboard name", "01112223333"));
    assert_eq!(shown(&core).0, "Till name");
    let op = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.op_type == "update_customer")
        .unwrap();
    ack_customer_op(
        &core,
        &op.id,
        serde_json::json!({"id": omar, "status": "updated", "kept": ["name_newer"]}),
        None,
    );
    assert_eq!(shown(&core).0, "Dashboard name");
    // The next feed row replaces the row as usual.
    pull_customer(&core, 9, srv("Omar Final", "01112223333"));
    assert_eq!(shown(&core).0, "Omar Final");
}

/// A customer another till added, heard over the LAN: this till's edit of
/// them waits behind the backup of the create, and a peer's edit behind the
/// last op on them (S2). A create counts from when its till made it, so an
/// edit made after it applies here however late it is heard (S3).
#[tokio::test]
async fn a_peers_customer_is_edited_in_order_and_dated_by_its_maker() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&core, &[]);
    grant_customers(
        &core,
        &[
            "customers.attach",
            "customers.create",
            "customers.view",
            "customers.edit",
        ],
    );
    serve_edits(&core);
    let id = uid("peer-hana");
    let made = (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::days(1)).rfc3339();
    let edited = (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::hours(1)).rfc3339();
    let create = serde_json::json!({"op": "create_customer", "teller_id": testkit::TELLER, "created_at": made,
        "request": {"id": id, "name": "Hana", "phone": null, "branch_id": testkit::BRANCH}});
    crate::mirror_replay_op(&core.store, &create.to_string());
    // The creator's own edit, made an hour ago, heard only now (a LAN catch-up).
    let peer_edit = serde_json::json!({"op": "update_customer", "teller_id": testkit::TELLER, "customer_id": id,
        "edit_id": uid("pe1"), "branch_id": testkit::BRANCH, "edited_at": edited, "request": {"name": "Hanaa"}});
    crate::mirror_replay_op(&core.store, &peer_edit.to_string());
    assert_eq!(
        core.customer_by_id(id.clone()).unwrap().unwrap().name,
        "Hanaa",
        "made after the create: applied"
    );
    let page = core.customers_page(String::new(), 0, 10).unwrap();
    assert_eq!(
        page.rows[0].added_at.as_deref().map(|a| &a[..10]),
        Some(&made[..10]),
        "added when its till added it"
    );
    let active = core.store.list_active().unwrap();
    let backup_create = active
        .iter()
        .find(|o| o.id.starts_with("lanmirror:create_customer"))
        .unwrap();
    let backup_edit = active
        .iter()
        .find(|o| o.id.starts_with("lanmirror:update_customer"))
        .unwrap();
    assert_eq!(
        backup_edit.depends_on_seq,
        Some(backup_create.seq),
        "the peer's edit waits for its create"
    );
    core.update_customer(id.clone(), None, Some("01223334444".into()))
        .unwrap();
    let mine = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.op_type == "update_customer")
        .unwrap();
    assert_eq!(
        mine.depends_on_seq,
        Some(backup_edit.seq),
        "this till's edit waits behind both"
    );
}

/// Two tills offline edit the same customer: one the number, the other the
/// name. Each hears the other's edit; both show the same customer, field by
/// field, the later edit winning, the server's own rule (S4).
#[tokio::test]
async fn two_tills_offline_agree_field_by_field() {
    let a = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = testkit::offline_core("http://127.0.0.1:1", "").await;
    let hana = uid("cust-hana");
    for core in [&a, &b] {
        grant_customers(
            core,
            &[
                "customers.attach",
                "customers.create",
                "customers.view",
                "customers.edit",
            ],
        );
        serve_edits(core);
        seed_customer(
            core,
            serde_json::json!({"id": hana, "name": "Hana", "phone": "01001112222", "phone_key": "201001112222",
                                                "updated_at": "2026-12-01T08:00:00Z"}),
        );
    }
    a.update_customer(hana.clone(), None, Some("01223334444".into()))
        .unwrap();
    tokio::time::sleep(Duration::from_millis(20)).await;
    b.update_customer(hana.clone(), Some("Hana Adel".into()), None)
        .unwrap();
    let envelope = |core: &crate::MadarCore| {
        let op = core
            .store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "update_customer")
            .unwrap();
        core.replay_envelope(&op)
            .map_err(|_| "no envelope")
            .unwrap()
            .0
            .to_string()
    };
    let (from_a, from_b) = (envelope(&a), envelope(&b));
    crate::mirror_replay_op(&a.store, &from_b);
    crate::mirror_replay_op(&b.store, &from_a);
    for core in [&a, &b] {
        let c = core.customer_by_id(hana.clone()).unwrap().unwrap();
        assert_eq!(
            (c.name.as_str(), c.phone.as_deref()),
            ("Hana Adel", Some("01223334444"))
        );
    }
}

/// A peer's customer change counts here only under the LAN rules a sale
/// meets: its author holds the act by this till's grants, it names this
/// branch, and it passes the till's own name and phone rules. Otherwise the
/// backup still goes to the server, and the row is left as it is (S5).
#[tokio::test]
async fn a_peers_customer_change_meets_the_lan_rules() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let (editor, waiter) = (uid("t-editor"), uid("t-waiter"));
    seed_rows(
        &core,
        &[
            (
                "teller",
                serde_json::json!({"id": editor, "name": "E", "capabilities": ["customers.edit", "customers.create"]}),
            ),
            (
                "teller",
                serde_json::json!({"id": waiter, "name": "W", "capabilities": ["orders.create"]}),
            ),
        ],
    );
    grant_customers(&core, &["customers.attach", "customers.view"]);
    let mona = uid("cust-mona");
    seed_customer(
        &core,
        serde_json::json!({"id": mona, "name": "Mona", "phone": "01001112222", "phone_key": "201001112222",
                                            "is_member": true, "updated_at": "2026-12-01T08:00:00Z"}),
    );
    let later =
        (madar_time::OffsetDateTime::now_utc() + madar_time::Duration::minutes(1)).rfc3339();
    let edit = |n: &str, by: &str, branch: &str, request: serde_json::Value| {
        serde_json::json!({"op": "update_customer", "teller_id": by, "customer_id": mona,
            "edit_id": uid(n), "branch_id": branch, "edited_at": later, "request": request})
        .to_string()
    };
    let shown = || {
        let c = core.customer_by_id(mona.clone()).unwrap().unwrap();
        (c.name, c.phone)
    };
    let before = shown();
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "w1",
            &waiter,
            testkit::BRANCH,
            serde_json::json!({"name": "Renamed"}),
        ),
    );
    assert_eq!(shown(), before, "a waiter without customers.edit");
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "w2",
            &uid("t-stranger"),
            testkit::BRANCH,
            serde_json::json!({"name": "Renamed"}),
        ),
    );
    assert_eq!(shown(), before, "someone this till does not know");
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "e1",
            &editor,
            &uid("other-branch"),
            serde_json::json!({"name": "Renamed"}),
        ),
    );
    assert_eq!(shown(), before, "another branch");
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "e2",
            &editor,
            testkit::BRANCH,
            serde_json::json!({"name": "x".repeat(121)}),
        ),
    );
    assert_eq!(shown(), before, "a name over the cap");
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "e3",
            &editor,
            testkit::BRANCH,
            serde_json::json!({"phone": ""}),
        ),
    );
    assert_eq!(shown(), before, "a member keeps their number");
    assert_eq!(
        core.store.pending().unwrap().len(),
        5,
        "every backup still goes to the server, which decides"
    );
    crate::mirror_replay_op(
        &core.store,
        &edit(
            "e4",
            &editor,
            testkit::BRANCH,
            serde_json::json!({"name": "Mona Adel"}),
        ),
    );
    assert_eq!(shown().0, "Mona Adel", "an editor's edit applies");
}

/// "New customer" with a number someone here already has: refused by name,
/// and the holder is offered instead of a second customer the server would
/// merge into them (S10).
#[tokio::test]
async fn a_new_customer_with_a_known_number_is_the_known_customer() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    grant_customers(
        &core,
        &["customers.attach", "customers.create", "customers.view"],
    );
    let omar = uid("cust-omar");
    seed_customer(
        &core,
        serde_json::json!({"id": omar, "name": "Omar", "phone": "01112223333", "phone_key": "201112223333"}),
    );
    match core.create_customer("Hana".into(), Some("+20 111 222 3333".into())) {
        Err(crate::error::CoreError::Validation { field, detail }) => {
            assert_eq!(field, "phone");
            assert!(detail.contains("Omar"), "{detail}");
        }
        other => panic!("a number Omar holds: {other:?}"),
    }
    assert_eq!(
        core.customer_with_phone("0111 222 3333".into())
            .unwrap()
            .unwrap()
            .id,
        omar
    );
    assert!(core
        .customer_with_phone("01229998888".into())
        .unwrap()
        .is_none());
    assert!(
        core.store.list_active().unwrap().is_empty(),
        "nothing queued"
    );
}

/// An older server never gets a till's customer edit: none is queued, a
/// backup a peer handed over waits, and once the server says it takes them
/// a refusal of the op as unknown (a rollback), or of a customer it has not
/// heard of yet, keeps it waiting rather than dead (B1, S2).
#[tokio::test]
async fn a_customer_edit_waits_for_a_server_that_takes_it() {
    use std::sync::atomic::{AtomicU8, Ordering as O};
    let mode = std::sync::Arc::new(AtomicU8::new(0));
    let m = mode.clone();
    let stub = Stub::start(move |r| {
        if r.path.starts_with("/sync/replay") {
            return Some(match m.load(O::SeqCst) {
                1 => StubResponse::text(400, r#"{"error":"Json deserialize error: unknown variant `update_customer`, expected one of `create_order`"}"#),
                2 => StubResponse::json(409, serde_json::json!({"error": "not yet", "code": "CUSTOMER_NOT_YET"})),
                _ => StubResponse::json(200, serde_json::json!({"id": r.json()["customer_id"], "status": "updated", "kept": []})),
            });
        }
        if r.path.starts_with("/sync/pull") {
            let features = if m.load(O::SeqCst) == 0 { "" } else { r#","server_features":["update_customer"]"# };
            return Some(StubResponse::text(
                200,
                &format!(r#"{{"full":true,"next":10,"has_more":false,"server_time":"2026-12-12T10:00:00Z","types":[],"data":{{}},"ledger_window":{{"from":"2020-01-01T00:00:00Z"}}{features}}}"#),
            ));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    grant_customers(
        &core,
        &["customers.attach", "customers.view", "customers.edit"],
    );
    core.set_online(true);
    let mona = uid("cust-mona");
    seed_customer(
        &core,
        serde_json::json!({"id": mona, "name": "Mona", "updated_at": "2026-12-01T08:00:00Z"}),
    );
    // The server as it is today: it does not say it takes edits.
    core.pull(false).await.unwrap();
    assert!(!core.server_takes("update_customer"));
    assert!(core
        .update_customer(mona.clone(), Some("Mona A.".into()), None)
        .is_err());
    // A peer that heard otherwise hands over its edit: kept, never sent.
    let later =
        (madar_time::OffsetDateTime::now_utc() + madar_time::Duration::minutes(1)).rfc3339();
    let peer = serde_json::json!({"op": "update_customer", "teller_id": testkit::TELLER, "customer_id": mona,
        "edit_id": uid("pe1"), "branch_id": testkit::BRANCH, "edited_at": later, "request": {"name": "Mona P."}});
    crate::mirror_replay_op(&core.store, &peer.to_string());
    drain(&core).await;
    let sent = || stub.requests("/sync/replay").len();
    assert_eq!(sent(), 0, "an older server is never sent an edit");
    let backup = || {
        core.store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "lan_mirror")
            .unwrap()
    };
    assert_eq!(
        (backup().status.as_str(), backup().attempts),
        ("pending", 0)
    );
    // The server says it takes them, but answers as an older one would (a
    // rollback), then as one that has not heard of the customer yet: held,
    // uncounted, never dead.
    mode.store(1, O::SeqCst);
    core.pull(false).await.unwrap();
    assert!(core.server_takes("update_customer"));
    drain(&core).await;
    assert!(sent() >= 1);
    assert_eq!(
        (backup().status.as_str(), backup().attempts),
        ("pending", 0)
    );
    mode.store(2, O::SeqCst);
    drain(&core).await;
    assert_eq!(
        (backup().status.as_str(), backup().attempts),
        ("pending", 0)
    );
    // Taken.
    mode.store(3, O::SeqCst);
    drain(&core).await;
    assert!(
        core.store.list_active().unwrap().is_empty(),
        "the edit landed"
    );
    assert_eq!(
        core.customer_by_id(mona.clone()).unwrap().unwrap().name,
        "Mona P."
    );
}

/// Thousands of customers and a busy day: the table pages past 200, and a
/// page, a search and the picker stay quick (S6, S7).
#[tokio::test]
async fn the_customers_tab_pages_and_stays_quick_with_thousands() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    grant_customers(&core, &["customers.attach", "customers.view"]);
    let profile = serde_json::json!({"v": 1, "visits": 30, "spent": 30000, "avg": 1000,
        "first_on": "2026-01-01", "last_on": "2026-12-01", "window": 30, "lines": 45,
        "cadence_days": 11.0, "daypart": "morning",
        "items": (0..5).map(|i| serde_json::json!({"id": format!("item-{i}"), "name": format!("Item {i}"), "size": "Large", "n": 10 - i, "qty": 12,
            "way": {"size": "Large", "addons": [{"id": "oat", "qty": 1}]}})).collect::<Vec<_>>(),
        "addons": (0..5).map(|i| serde_json::json!({"id": format!("addon-{i}"), "name": format!("Addon {i}"), "n": 8, "qty": 8})).collect::<Vec<_>>(),
        "usual": {"id": "item-0", "name": "Item 0", "size": "Large", "addons": [{"id": "oat", "qty": 1}], "n": 9},
        "last": (0..4).map(|i| serde_json::json!({"id": format!("item-{i}"), "name": format!("Item {i}"), "size": "Large", "addons": [], "qty": 1})).collect::<Vec<_>>(),
        "modes": {"takeaway": 30}, "pay": {"cash": 20, "card": 10}});
    const N: usize = 3000;
    core.store
        .with_conn(|c| {
            let tx = c.unchecked_transaction()?;
            for i in 0..N {
                let id = uid(&format!("bulk-{i}"));
                let row = serde_json::json!({"id": id, "name": format!("Customer {i:04}"), "phone": format!("0100{:07}", i),
                    "phone_key": format!("20100{:07}", i), "created_at": "2026-01-01T08:00:00Z",
                    "visit_count": 30, "total_spent": 30000, "last_visit_on": format!("2026-11-{:02}", 1 + i % 28),
                    "profile": profile});
                tx.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('customer',?1,?2,5,?3)",
                    rusqlite::params![id, testkit::BRANCH, row.to_string()],
                )?;
            }
            // A busy day: 1,500 sales rung here, most naming a customer.
            for i in 0..1500 {
                let okey = format!("okey-{i}");
                let raw = serde_json::json!({"customer_id": uid(&format!("bulk-{}", i % N)), "items": [
                    {"menu_item_id": "item-0", "item_name": "Item 0", "size_label": "Large", "quantity": 1}]});
                tx.execute(
                    "INSERT INTO ledger_orders(okey, branch_id, till_id, status, payment_method, total_amount, created_at, raw, origin, local_updated_at)
                     VALUES(?1, ?2, 'till', 'completed', 'cash', 1000, ?3, ?4, 'local', 0)",
                    rusqlite::params![okey, testkit::BRANCH, format!("2026-12-12T{:02}:{:02}:00Z", 6 + i / 120, i % 60), raw.to_string()],
                )?;
            }
            tx.commit()?;
            Ok(())
        })
        .unwrap();
    let clock = std::time::Instant::now();
    let first = core.customers_page(String::new(), 0, 60).unwrap();
    let page_ms = clock.elapsed().as_millis();
    assert_eq!(
        (first.total as usize, first.rows.len(), first.has_more),
        (N, 60, true)
    );
    // Past 200: the table pages by offset all the way down.
    let deep = core.customers_page(String::new(), 2_940, 60).unwrap();
    assert_eq!((deep.rows.len(), deep.has_more), (60, false));
    let mut seen = std::collections::HashSet::new();
    let mut offset = 0;
    loop {
        let p = core.customers_page(String::new(), offset, 200).unwrap();
        for r in &p.rows {
            assert!(seen.insert(r.customer.id.clone()), "no customer twice");
        }
        offset += p.rows.len() as u32;
        if !p.has_more {
            break;
        }
    }
    assert_eq!(seen.len(), N, "every customer reachable");
    let clock = std::time::Instant::now();
    let found = core.customers_page("customer 29".into(), 0, 60).unwrap();
    let search_ms = clock.elapsed().as_millis();
    assert!(found.total >= 1);
    let clock = std::time::Instant::now();
    let picker = core.search_customers("01000000123".into()).unwrap();
    let picker_ms = clock.elapsed().as_millis();
    assert_eq!(picker[0].name, "Customer 0123");
    let clock = std::time::Instant::now();
    let profile = core.customer_profile(uid("bulk-7")).unwrap().unwrap();
    let profile_ms = clock.elapsed().as_millis();
    assert_eq!(profile.top_items.len(), 5);
    eprintln!("{N} customers, 1500 sales: page {page_ms} ms, search {search_ms} ms, picker {picker_ms} ms, profile {profile_ms} ms");
    // Debug build on a shared box: generous bounds that still catch a scan
    // per row or a parse of every profile.
    assert!(
        page_ms < 3_000 && search_ms < 3_000,
        "page {page_ms} ms, search {search_ms} ms"
    );
    assert!(
        picker_ms < 1_500 && profile_ms < 1_500,
        "picker {picker_ms} ms, profile {profile_ms} ms"
    );
}

/// An edit's ack never folds over a newer server row: a change someone made
/// to the same field after the edit landed (the feed brought it before the
/// ack was read) is not undone by the ack (re-check NT1).
#[tokio::test]
async fn an_ack_never_folds_over_a_newer_server_row() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    grant_customers(
        &core,
        &["customers.attach", "customers.view", "customers.edit"],
    );
    serve_edits(&core);
    let omar = uid("cust-omar");
    let srv = |name: &str| serde_json::json!({"id": omar, "name": name, "updated_at": "2026-12-01T08:00:00Z", "visit_count": 2});
    seed_customer(&core, srv("Omar"));
    let name = |core: &crate::MadarCore| core.customer_by_id(omar.clone()).unwrap().unwrap().name;
    core.update_customer(omar.clone(), Some("Till name".into()), None)
        .unwrap();
    // The server took the edit (its feed then stood at 8), and the dashboard
    // renamed him after it (seq 9); the pull lands before the ack is read.
    pull_customer(&core, 9, srv("Dashboard name"));
    let op = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.op_type == "update_customer")
        .unwrap();
    ack_customer_op(
        &core,
        &op.id,
        serde_json::json!({"id": omar, "status": "updated", "kept": []}),
        Some(8),
    );
    assert_eq!(name(&core), "Dashboard name", "the later rename stands");
    // An ack from after the row the till holds is folded in as before.
    core.update_customer(omar.clone(), Some("Till again".into()), None)
        .unwrap();
    let op = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.op_type == "update_customer")
        .unwrap();
    ack_customer_op(
        &core,
        &op.id,
        serde_json::json!({"id": omar, "status": "updated", "kept": []}),
        Some(12),
    );
    assert_eq!(name(&core), "Till again");
}

/// A LAN peer's create that will never be sent from here, thrown away: the
/// customer it stood for goes from this till, as before this round (re-check
/// NT3).
#[tokio::test]
async fn a_discarded_peer_create_takes_its_customer_with_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(&core, &[]);
    grant_customers(&core, &["customers.attach", "customers.view"]);
    let id = uid("peer-ghost");
    let create = serde_json::json!({"op": "create_customer", "teller_id": testkit::TELLER,
        "request": {"id": id, "name": "Ghost", "phone": null, "branch_id": testkit::BRANCH}});
    crate::mirror_replay_op(&core.store, &create.to_string());
    assert!(core.customer_by_id(id.clone()).unwrap().is_some());
    let backup = core
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.op_type == "lan_mirror")
        .unwrap();
    core.store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='dead' WHERE seq=?1", [backup.seq])?))
        .unwrap();
    assert!(core.discard_outbox_item(backup.id, None).unwrap());
    assert!(
        core.customer_by_id(id.clone()).unwrap().is_none(),
        "the server never had them"
    );
}

/// An edit waiting for a customer whose create never reaches the server is
/// held for a while, then shown in the Sync list as stuck, with its reason
/// and the usual discard: never invisible, never forever (re-check NT4).
#[tokio::test]
async fn an_edit_waiting_for_a_customer_that_never_comes_is_shown() {
    let stub = Stub::start(|r| {
        if r.path.starts_with("/sync/replay") {
            return Some(StubResponse::json(
                409,
                serde_json::json!({"error": "not yet", "code": "CUSTOMER_NOT_YET"}),
            ));
        }
        None
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    grant_customers(
        &core,
        &["customers.attach", "customers.view", "customers.edit"],
    );
    serve_edits(&core);
    core.set_online(true);
    let mona = uid("cust-mona-elsewhere");
    seed_customer(
        &core,
        serde_json::json!({"id": mona, "name": "Mona", "updated_at": "2026-12-01T08:00:00Z"}),
    );
    core.update_customer(mona.clone(), Some("Mona A.".into()), None)
        .unwrap();
    drain(&core).await;
    let edit = || {
        core.store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "update_customer")
            .unwrap()
    };
    assert_eq!(
        (edit().status.as_str(), edit().attempts),
        ("pending", 0),
        "held while it may wait"
    );
    // Half an hour of waiting later: stuck, said why, discardable.
    let key = format!("{}{}", crate::customer_sync::WAIT_KV, edit().id);
    let long_ago = crate::now_ms() - crate::customer_sync::WAIT_MS - 1;
    core.store.kv_put(&key, &long_ago.to_string()).unwrap();
    drain(&core).await;
    let stuck = edit();
    assert_eq!(stuck.status, "dead");
    assert!(
        stuck
            .last_error
            .as_deref()
            .is_some_and(|e| e.contains("never reached the server")),
        "{:?}",
        stuck.last_error
    );
    assert!(core.discard_outbox_item(stuck.id.clone(), None).unwrap());
    assert!(core.store.kv_get(&key).unwrap().is_none());
    assert_eq!(
        core.customer_by_id(mona.clone()).unwrap().unwrap().name,
        "Mona",
        "back to the server's"
    );
}

// ── The profile from a real history (owner, 2026-12-12) ─────────────────────
//
// `fixtures/customer_history.json` is MadarRust's: raw sales for a café's
// regulars through the server's own profile compute, the feed rows it sends
// (customers_tests `a_seeded_history_is_consistent_and_feeds_the_till`).
// Here they go through the till's own analytics, and every number on every
// profile must agree with every other. `MADAR_WRITE_PROFILE_VIEWS=<path>`
// writes the views for the screenshots (`fixtures/customer_views.json`).

#[cfg(test)]
fn pick_json(p: &crate::customer_profile::ProfilePickView) -> serde_json::Value {
    serde_json::json!({"id": p.id, "name": p.name, "count": p.count, "share_pct": p.share_pct,
        "strength": p.strength, "strength_label": p.strength_label, "detail": p.detail,
        "line": p.line.as_ref().map(line_json)})
}

#[cfg(test)]
fn line_json(l: &crate::customer_profile::ProfileLineView) -> serde_json::Value {
    serde_json::json!({"item_id": l.item_id, "name": l.name, "size_label": l.size_label,
        "addons": l.addons.iter().map(|a| serde_json::json!({"addon_item_id": a.addon_item_id, "qty": a.qty})).collect::<Vec<_>>(),
        "optional_field_ids": l.optional_field_ids, "qty": l.qty, "words": l.words, "available": l.available})
}

#[cfg(test)]
fn row_json(key: &str, r: &crate::customer_profile::CustomerRowView) -> serde_json::Value {
    let c = &r.customer;
    serde_json::json!({"key": key,
        "customer": {"id": key, "name": c.name, "phone": c.phone, "phone_hint": c.phone_hint,
            "loyalty_customer_id": c.loyalty_customer_id.as_ref().map(|_| key), "pending": c.pending,
            "is_member": c.is_member, "balance_label": c.balance_label, "source": c.source},
        "visits": r.visits, "spent_minor": r.spent_minor, "last_visit_at": r.last_visit_at,
        "last_visit_label": r.last_visit_label, "added_at": r.added_at, "favorite": r.favorite,
        "tier": r.tier, "tier_label": r.tier_label, "visits_label": r.visits_label,
        "history_pending": r.history_pending})
}

#[cfg(test)]
fn profile_json(key: &str, p: &crate::customer_profile::CustomerProfileView) -> serde_json::Value {
    serde_json::json!({"row": row_json(key, &p.row), "has_history": p.has_history,
        "avg_ticket_minor": p.avg_ticket_minor, "since_label": p.since_label,
        "history_pending": p.history_pending, "history_note": p.history_note, "spend_visible": p.spend_visible,
        "last_visit_value": p.last_visit_value, "last_visit_caption": p.last_visit_caption,
        "last_visit_due": p.last_visit_due, "usual": p.usual.as_ref().map(line_json),
        "usual_detail": p.usual_detail, "usual_share_pct": p.usual_share_pct,
        "last_order": p.last_order.iter().map(line_json).collect::<Vec<_>>(),
        "last_order_label": p.last_order_label,
        "top_items": p.top_items.iter().map(pick_json).collect::<Vec<_>>(),
        "top_addons": p.top_addons.iter().map(pick_json).collect::<Vec<_>>(),
        "insights": p.insights.iter().map(|i| serde_json::json!({"key": i.key, "text": i.text, "tone": i.tone})).collect::<Vec<_>>(),
        "may_edit": p.may_edit, "includes_local": p.includes_local})
}

/// Every number on a profile agrees with every other: each share is of their
/// visits and within 0-100, each habit's word is its share's (and a higher
/// share never wears a lower word), the usual is on no more of their visits
/// than its item or any of its add-ons.
#[cfg(test)]
fn assert_profile_consistent(who: &str, p: &crate::customer_profile::CustomerProfileView) {
    let rank = |w: &str| {
        ["sometimes", "often", "always"]
            .iter()
            .position(|x| *x == w)
            .unwrap()
    };
    let mut seen: Vec<(u32, String)> = Vec::new();
    for pick in p.top_items.iter().chain(&p.top_addons) {
        assert!(
            pick.share_pct <= 100,
            "{who} {}: {}%",
            pick.name,
            pick.share_pct
        );
        assert_eq!(
            pick.strength,
            crate::customer_profile::strength_of(pick.share_pct),
            "{who} {}",
            pick.name
        );
        seen.push((pick.share_pct, pick.strength.clone()));
    }
    seen.sort();
    for w in seen.windows(2) {
        assert!(rank(&w[0].1) <= rank(&w[1].1), "{who}: {w:?}");
    }
    if let Some(u) = &p.usual {
        assert!(p.usual_share_pct <= 100);
        if let Some(item) = p.top_items.iter().find(|i| i.id == u.item_id) {
            assert!(
                item.share_pct >= p.usual_share_pct,
                "{who}: the usual above its item"
            );
        }
        for a in &u.addons {
            if let Some(addon) = p.top_addons.iter().find(|x| x.id == a.addon_item_id) {
                assert!(
                    addon.share_pct >= p.usual_share_pct,
                    "{who}: {} on {}% of visits, below the usual's {}%",
                    addon.name,
                    addon.share_pct,
                    p.usual_share_pct
                );
            }
        }
    }
}

#[tokio::test]
async fn the_profiles_of_a_real_history_agree_with_themselves() {
    let doc: serde_json::Value =
        serde_json::from_str(include_str!("fixtures/customer_history.json")).unwrap();
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    grant_customers(
        &core,
        &[
            "customers.attach",
            "customers.create",
            "customers.view",
            "customers.edit",
        ],
    );
    serve_edits(&core);
    let stamp = "2026-06-19T10:00:00Z";
    let items: Vec<serde_json::Value> = doc["menu"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| {
            let id = m["id"].as_str().unwrap();
            serde_json::json!({"base_price": m["price"], "created_at": stamp, "updated_at": stamp, "id": id,
                "org_id": testkit::ORG, "is_active": true, "name": m["name"], "name_translations": {},
                "description_translations": {}, "addon_slots": [], "allowed_addon_ids": [], "optional_fields": [],
                "recipes": [],
                "sizes": m["sizes"].as_array().unwrap().iter().enumerate().map(|(n, s)| serde_json::json!({
                    "id": uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, format!("{id}-{n}").as_bytes()),
                    "is_active": true, "label": s[0], "menu_item_id": id, "price_override": s[1]})).collect::<Vec<_>>()})
        })
        .collect();
    let addons: Vec<serde_json::Value> = doc["addons"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| {
            serde_json::json!({"addon_type": a["type"], "created_at": stamp, "updated_at": stamp,
            "default_price": a["price"], "id": a["id"], "is_active": true, "name": a["name"],
            "name_translations": {}, "org_id": testkit::ORG, "ingredients": []})
        })
        .collect();
    core.store
        .kv_put(menu::K_MENU_ITEMS, &serde_json::json!(items).to_string())
        .unwrap();
    core.store
        .kv_put(menu::K_ADDONS, &serde_json::json!(addons).to_string())
        .unwrap();
    let mut keys: Vec<(String, String)> = Vec::new();
    for c in doc["customers"].as_array().unwrap() {
        let row = &c["row"];
        seed_customer(&core, row.clone());
        keys.push((
            row["id"].as_str().unwrap().to_string(),
            c["key"].as_str().unwrap().to_string(),
        ));
    }
    // This till rang Mona's visit this morning (09:41, the server's own
    // record of it) and it has synced: the till knows its time.
    let mona_id = doc["customers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["key"] == "c-mona")
        .unwrap()["row"]["id"]
        .as_str()
        .unwrap()
        .to_string();
    let morning = madar_time::local_instant(
        madar_time::DEFAULT_ZONE,
        madar_time::wire::parse_date(doc["generated_on"].as_str().unwrap()).unwrap(),
        9,
        41,
    );
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT INTO ledger_orders(okey, branch_id, till_id, status, payment_method, total_amount, created_at, raw,
                                           srv_seq, origin, local_updated_at)
                 VALUES('okey-mona-morning', ?1, 'till', 'completed', 'card', 29000, ?2, ?3, 7, 'server', 0)",
                rusqlite::params![testkit::BRANCH, morning.rfc3339(), serde_json::json!({"customer_id": mona_id}).to_string()],
            )?;
            Ok(())
        })
        .unwrap();
    // Added at this till a minute ago: the server has not seen her.
    let hana = core
        .create_customer("Hana Sayed".into(), Some("01223450981".into()))
        .unwrap();
    keys.push((hana.id.clone(), "c-hana".into()));
    let key_of = |id: &str| {
        keys.iter()
            .find(|k| k.0 == id)
            .map(|k| k.1.clone())
            .unwrap()
    };

    let mut views = serde_json::Map::new();
    for locale in ["en", "ar"] {
        core.set_locale(locale.into());
        let page = core.customers_page(String::new(), 0, 60).unwrap();
        assert_eq!(page.total as usize, keys.len());
        let mut profiles = serde_json::Map::new();
        for row in &page.rows {
            let key = key_of(&row.customer.id);
            let p = core
                .customer_profile(row.customer.id.clone())
                .unwrap()
                .unwrap();
            assert_profile_consistent(&key, &p);
            // No sale rung here: the till's shares and words are the server's.
            let server = doc["customers"]
                .as_array()
                .unwrap()
                .iter()
                .find(|c| c["key"] == key.as_str());
            if let Some(srv) = server.and_then(|c| c["row"]["profile"].as_object()) {
                for (picks, list) in [(&p.top_items, "items"), (&p.top_addons, "addons")] {
                    for pick in picks.iter() {
                        let s = srv[list]
                            .as_array()
                            .unwrap()
                            .iter()
                            .find(|x| x["id"] == pick.id.as_str())
                            .unwrap();
                        assert_eq!(
                            serde_json::json!(pick.share_pct),
                            s["share"],
                            "{key} {}",
                            pick.name
                        );
                        assert_eq!(
                            serde_json::json!(pick.strength),
                            s["tier"],
                            "{key} {}",
                            pick.name
                        );
                    }
                }
                assert_eq!(
                    serde_json::json!(p.usual_share_pct),
                    srv["usual"]["share"],
                    "{key}"
                );
            }
            profiles.insert(key.clone(), profile_json(&key, &p));
        }
        // Mona: her usual and its extra shot on the same 14 of 23 visits.
        let mona = core
            .customer_profile(keys.iter().find(|k| k.1 == "c-mona").unwrap().0.clone())
            .unwrap()
            .unwrap();
        let shot = mona
            .top_addons
            .iter()
            .find(|a| a.name == "Extra shot")
            .unwrap();
        assert_eq!(
            (mona.usual_share_pct, shot.share_pct, shot.strength.as_str()),
            (61, 61, "always")
        );
        assert!(!mona.last_visit_caption.is_empty());
        assert!(
            mona.last_visit_value.contains("09:41"),
            "this till rang it: {}",
            mona.last_visit_value
        );
        assert_eq!(
            mona.row.visits, 23,
            "a synced sale of the server's day is not counted twice"
        );
        let youssef = core
            .customer_profile(keys.iter().find(|k| k.1 == "c-youssef").unwrap().0.clone())
            .unwrap()
            .unwrap();
        assert!(
            youssef.last_visit_due,
            "five weeks gone, every six days: due back"
        );
        views.insert(
            locale.into(),
            serde_json::json!({
                "rows": page.rows.iter().map(|r| row_json(&key_of(&r.customer.id), r)).collect::<Vec<_>>(),
                "profiles": profiles,
            }),
        );
    }
    if let Ok(path) = std::env::var("MADAR_WRITE_PROFILE_VIEWS") {
        let doc = serde_json::json!({
            "about": "Generated by madar-core offline_b_tests the_profiles_of_a_real_history_agree_with_themselves \
                      (MADAR_WRITE_PROFILE_VIEWS) from fixtures/customer_history.json: the server's compute, then \
                      the till's. The screenshots read it. Do not edit by hand.",
            "views": views,
        });
        std::fs::write(path, serde_json::to_string_pretty(&doc).unwrap() + "\n").unwrap();
    }
}

/// A round waiting here is on its bill until the server's bill has it: another
/// tablet's later round, even of the same item, does not stand for it.
#[tokio::test]
async fn a_waiting_round_stays_on_the_bill_when_another_tablet_adds_one() {
    const BILL: &str = "00000000-0000-0000-0000-0000000005f1";
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let latte = uuid::Uuid::new_v4().to_string();
    let put = |ty: &str, id: &str, data: serde_json::Value| {
        core.store
            .with_conn(|c| {
                Ok(c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                    rusqlite::params![ty, id, testkit::BRANCH, data.to_string()],
                )?)
            })
            .unwrap();
    };
    let later =
        (madar_time::OffsetDateTime::now_utc() + madar_time::Duration::seconds(5)).rfc3339();
    // The server's bill: a 200.00 dinner, then these rounds.
    let server_has = |rounds: &[(&str, i64)]| {
        let mut items = vec![("dinner", 20_000, "2026-06-19T10:00:00Z")];
        items.extend(
            rounds
                .iter()
                .map(|(id, total)| (*id, *total, later.as_str())),
        );
        let subtotal: i64 = items.iter().map(|i| i.1).sum();
        let items: Vec<serde_json::Value> = items
            .iter()
            .enumerate()
            .map(|(n, (id, total, at))| {
                serde_json::json!({
                    "id": uuid::Uuid::new_v4(), "menu_item_id": uuid::Uuid::parse_str(id).ok(),
                    "line": { "name": id, "qty": 1 }, "line_total": total,
                    "round_number": n + 1, "round_fired_at": at, "voided": false
                })
            })
            .collect();
        put(
            "open_ticket",
            BILL,
            serde_json::json!({
                "id": BILL, "branch_id": testkit::BRANCH, "status": "open", "ready": false,
                "opened_by": testkit::TELLER, "subtotal": subtotal,
                "opened_at": "2026-06-19T10:00:00Z", "items": items
            }),
        );
    };
    let owed = async || core.list_open_tickets().await.unwrap()[0].subtotal_minor;
    let round_two_is = |unit: String| {
        put(
            "order_flow",
            &unit,
            serde_json::json!({
                "id": unit, "kind": "round", "step": "preparing", "started_at": later,
                "open_ticket_id": BILL, "round_number": 2
            }),
        );
    };

    server_has(&[]);
    core.cart_add(None, latte.clone(), "Latte".into(), 7_000)
        .unwrap();
    core.add_ticket_round(None, BILL.into()).await.unwrap();
    assert_eq!(owed().await, 27_000);
    server_has(&[("tea", 3_000)]);
    assert_eq!(owed().await, 30_000, "200.00 + 30.00 + 70.00");
    // This till's round landed too; its answer is not here yet.
    server_has(&[("tea", 3_000), (&latte, 7_000)]);
    assert_eq!(owed().await, 30_000, "not twice");
    // The other tablet's round is a latte as well, and the flow says whose.
    server_has(&[(&latte, 7_000)]);
    round_two_is(uuid::Uuid::new_v4().to_string());
    assert_eq!(owed().await, 34_000, "two lattes were ordered");
}
