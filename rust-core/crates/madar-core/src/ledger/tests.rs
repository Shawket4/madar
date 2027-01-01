use serde_json::{json, Value};

use super::apply::{self, PageCtx};
use super::report::{self, Method};
use super::*;
use crate::store::{enqueue_on, NewOutboxOp, Store};

fn ctx_full(window_from: &str) -> PageCtx {
    PageCtx {
        full: true,
        window_from: madar_time::wire::parse_rfc3339(window_from)
            .map(|d| d.to_offset(madar_time::UtcOffset::UTC)),
        stream_window_from: None,
        now_ms: now_ms(),
        horizon: None,
    }
}

fn ctx_incr() -> PageCtx {
    PageCtx {
        full: false,
        window_from: None,
        stream_window_from: None,
        now_ms: now_ms(),
        horizon: None,
    }
}

fn methods_of(rows: &[Value]) -> Vec<Method> {
    rows.iter().filter_map(Method::from_json).collect()
}

/// Shared vectors: the backend's own figures for rows exactly as the feed
/// delivers them (MadarRust `tests/tills_report_vectors_tests.rs`), in
/// madar-shared (`madar_till::vectors`), through this device's ledger.
#[test]
fn till_report_matches_the_backend_vectors() {
    check_till_vectors(madar_till::vectors::TILL_REPORT, 11);
    let doc: Value = serde_json::from_str(madar_till::vectors::TILL_REPORT).unwrap();
    assert!(
        doc["scenarios"]
            .as_array()
            .unwrap()
            .iter()
            .any(|sc| sc["name"] == "picked_people_by_person"),
        "v0.14.0's picked-people scenario is in the vectors"
    );
}

/// The edges the fold takes the server's reading of (a method named with a
/// tab is a method; the fallback cash method's order).
#[test]
fn till_report_matches_the_backend_edge_vectors() {
    check_till_vectors(madar_till::vectors::TILL_EDGE, 3);
}

fn check_till_vectors(raw: &str, at_least: usize) {
    let doc: Value = serde_json::from_str(raw).unwrap();
    let scenarios = doc["scenarios"].as_array().unwrap();
    assert!(scenarios.len() >= at_least);
    for sc in scenarios {
        let name = sc["name"].as_str().unwrap();
        let store = Store::open("").unwrap();
        let ctx = ctx_full("2020-01-01T00:00:00Z");
        store
            .with_tx(|tx| {
                for ty in [T_TILL, T_ORDER, T_CASH, T_REFUND] {
                    for (n, row) in sc["rows"][ty].as_array().unwrap().iter().enumerate() {
                        apply::upsert(tx, ty, row, 100 + n as i64, &ctx)?;
                    }
                }
                Ok(())
            })
            .unwrap();
        let methods = methods_of(sc["rows"]["payment_method"].as_array().unwrap());
        for (till_id, want) in sc["expected"].as_object().unwrap() {
            let got = store
                .with_conn(|c| report::compute(c, till_id, &methods))
                .unwrap()
                .unwrap_or_else(|| panic!("{name}: till {till_id} present"));
            let ctxs = format!("{name} / {till_id}");
            assert_eq!(
                got.system_cash,
                want["system_cash"].as_i64().unwrap(),
                "{ctxs}: system_cash"
            );
            assert_eq!(
                got.expected_cash,
                want["expected_cash"].as_i64().unwrap(),
                "{ctxs}: expected_cash"
            );
            for (field, v) in [
                ("total_payments", got.total_payments),
                ("voided_amount", got.voided_amount),
                ("net_payments", got.net_payments),
                ("total_tips", got.total_tips),
                ("cash_tips", got.cash_tips),
                ("non_cash_tips", got.non_cash_tips),
                ("cash_movements_in", got.cash_movements_in),
                ("cash_movements_out", got.cash_movements_out),
                ("safe_drops", got.safe_drops),
                ("cash_adjustments", got.cash_adjustments),
                ("cash_movements_net", got.cash_movements_net),
                ("refunds_issued_count", got.refunds_issued_count),
                ("refunds_issued_amount", got.refunds_issued_amount),
                ("refunds_issued_cash", got.refunds_issued_cash),
                ("cash_in_refunded_sales", got.cash_in_refunded_sales),
                ("total_tax", got.total_tax),
                ("total_service_charge", got.total_service_charge),
                ("refunds_issued_tax", got.refunds_issued_tax),
                (
                    "refunds_issued_service_charge",
                    got.refunds_issued_service_charge,
                ),
                (
                    "service_charge_waived_count",
                    got.service_charge_waived_count,
                ),
                (
                    "service_charge_waived_amount",
                    got.service_charge_waived_amount,
                ),
            ] {
                assert_eq!(v, want[field].as_i64().unwrap(), "{ctxs}: {field}");
            }
            let summary: Vec<Value> = got
                .payment_summary
                .iter()
                .map(|p| json!({"payment_method": p.payment_method, "is_cash": p.is_cash, "total": p.total, "order_count": p.order_count}))
                .collect();
            assert_eq!(
                Value::Array(summary),
                want["payment_summary"],
                "{ctxs}: payment_summary"
            );
            let ids: Vec<String> = got.cash_movements.iter().map(|m| m.id.clone()).collect();
            assert_eq!(
                json!(ids),
                want["cash_movement_ids"],
                "{ctxs}: movement order"
            );
            let close: Vec<Value> = got
                .close_methods
                .iter()
                .map(|m| json!({"method": m.method, "is_cash": m.is_cash, "system_total": m.system_total,
                                "order_count": m.order_count, "payment_method_id": m.payment_method_id}))
                .collect();
            assert_eq!(
                Value::Array(close),
                want["close_methods"],
                "{ctxs}: close methods"
            );
            // The server omits `by_person` when nobody was picked on the till.
            let people: Vec<Value> = got
                .by_person
                .iter()
                .map(|p| json!({"person_id": p.person_id, "order_count": p.order_count, "total": p.total, "tips": p.tips}))
                .collect();
            assert_eq!(
                Value::Array(people),
                want.get("by_person").cloned().unwrap_or_else(|| json!([])),
                "{ctxs}: by_person"
            );
            let views: Vec<Value> = got
                .spot_views
                .iter()
                .map(|v| {
                    let at = madar_time::wire::parse_rfc3339(&v.viewed_at)
                        .unwrap()
                        .to_offset(madar_time::UtcOffset::UTC);
                    json!({"id": v.id, "printed": v.printed, "viewed_by_name": v.viewed_by_name,
                           "approved_by_name": v.approved_by_name, "viewed_at": at.rfc3339_z()})
                })
                .collect();
            assert_eq!(
                Value::Array(views),
                want["spot_views"],
                "{ctxs}: spot views"
            );
            assert_eq!(got.unsynced, 0);
            assert!(
                got.complete,
                "{ctxs}: an open (or in-window) till is complete"
            );
        }
    }
}

// ── the write path, protection, folding ────────────────────────────────────

const TILL: &str = "11111111-1111-1111-1111-111111111111";
const BRANCH: &str = "22222222-2222-2222-2222-222222222222";

fn open_till(store: &Store, opening: i64) {
    let rec = json!({"id": TILL, "branch_id": BRANCH, "teller_id": "t", "teller_name": "Sara", "status": "open",
                     "opening_cash": opening, "opened_at": "2026-09-14T08:00:00Z", "verification": "server"});
    store
        .with_tx(|tx| {
            local::commit_open_till(
                tx,
                &NewOutboxOp {
                    id: TILL.into(),
                    op_type: "open_till".into(),
                    idempotency_key: TILL.into(),
                    payload: "{}".into(),
                    event_at: "2026-09-14T08:00:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_TILL.into()),
                    entity_id: Some(TILL.into()),
                    ..Default::default()
                },
                &rec,
            )
        })
        .unwrap();
}

fn cash_sale(key: &str, total: i64) -> Value {
    json!({"id": key, "idempotency_key": key, "order_ref": format!("REF-{key}"), "branch_id": BRANCH, "till_id": TILL, "status": "completed",
           "payment_method": "Cash", "total_amount": total, "tip_amount": 0, "created_at": "2026-09-14T09:00:00Z",
           "payment_legs": [{"method": "Cash", "amount": total, "is_cash": true}]})
}

fn sell(store: &Store, key: &str, total: i64) -> i64 {
    store
        .with_tx(|tx| {
            local::commit_order(
                tx,
                &NewOutboxOp {
                    id: key.into(),
                    op_type: "create_order".into(),
                    idempotency_key: key.into(),
                    payload: "{}".into(),
                    event_at: "2026-09-14T09:00:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some(key.into()),
                    ..Default::default()
                },
                &cash_sale(key, total),
            )
        })
        .unwrap()
}

fn expected(store: &Store) -> i64 {
    store
        .with_conn(|c| report::compute(c, TILL, &[]))
        .unwrap()
        .unwrap()
        .expected_cash
}

fn order_rows(store: &Store) -> i64 {
    store
        .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM ledger_orders", [], |r| r.get(0))?))
        .unwrap()
}

fn outbox_item(store: &Store, id: &str) -> crate::store::OutboxItem {
    store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.id == id)
        .unwrap()
}

fn ack(store: &Store, id: &str, body: Option<Value>) {
    let item = outbox_item(store, id);
    store
        .with_tx(|tx| {
            tx.execute("UPDATE outbox SET status='acked' WHERE seq=?1", [item.seq])?;
            fold::fold(tx, &item, body.as_ref(), &[])?;
            Ok(())
        })
        .unwrap();
}

/// The answer to a close leaves the expected cash out for a person the shop
/// hides it from: it never blanks the figures the feed brought first, which
/// others at this device may see, and the close itself still lands.
#[test]
fn a_close_answered_without_its_figures_keeps_the_ones_held() {
    let row = |system: Value, difference: Value, status: Value| {
        json!({"id": TILL, "branch_id": BRANCH, "status": "closed", "opening_cash": 1000,
               "closing_cash_declared": 1450, "closed_at": "2026-09-14T09:00:00Z",
               "closing_cash_system": system, "cash_discrepancy": difference,
               "reconciliation_status": status, "disagreement_count": i64::from(difference.is_i64())})
    };
    let full = row(json!(1500), json!(-50), json!("disagreed"));
    let bare = row(Value::Null, Value::Null, Value::Null);
    // The feed's row lands before the answer, or after it.
    for feed_first in [true, false] {
        let store = Store::open("").unwrap();
        open_till(&store, 1000);
        let mut close = outbox_item(&store, TILL);
        close.op_type = "close_till".into();
        ack(&store, TILL, None);
        let feed = || {
            store
                .with_tx(|tx| {
                    write_row(tx, T_TILL, TILL, &full, Origin::Feed(5), Some(&full))?;
                    Ok(())
                })
                .unwrap()
        };
        if feed_first {
            feed();
        }
        store
            .with_tx(|tx| {
                fold::fold(
                    tx,
                    &close,
                    Some(&json!({"till": bare, "reconciliation": []})),
                    &[],
                )?;
                Ok(())
            })
            .unwrap();
        if !feed_first {
            feed();
        }
        let got = store
            .with_conn(|c| Ok(stored(c, T_TILL, TILL)?.unwrap().raw))
            .unwrap();
        assert_eq!(got["status"], "closed");
        assert_eq!(got["closing_cash_system"], 1500, "{feed_first}");
        assert_eq!(got["cash_discrepancy"], -50);
        assert_eq!(got["reconciliation_status"], "disagreed");
        assert_eq!(got["disagreement_count"], 1);
        assert_eq!(got["closing_cash_declared"], 1450);
    }
}

/// The audit's double count: the server applied the sale, the response was lost
/// (the op goes back to pending), the feed shows the sale, and the op is re-sent
/// and acked. One row, counted once, at every step.
#[test]
fn a_lost_response_never_counts_a_sale_twice() {
    let store = Store::open("").unwrap();
    open_till(&store, 1000);
    ack(&store, TILL, None);
    sell(&store, "sale-1", 500);
    assert_eq!(expected(&store), 1500, "queued: counted");
    store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='inflight' WHERE id='sale-1'", [])?))
        .unwrap();
    assert_eq!(
        expected(&store),
        1500,
        "inflight: still counted (the old report skipped it)"
    );
    // the feed arrives with the sale while the op is still unresolved
    let server = json!({"id": "srv-1", "idempotency_key": "sale-1", "branch_id": BRANCH, "till_id": TILL,
        "status": "completed", "payment_method": "Cash", "total_amount": 500, "tip_amount": 0,
        "created_at": "2026-09-14T09:00:01Z", "payment_legs": [{"method": "Cash", "amount": 500, "is_cash": true}]});
    store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &server, 50, &ctx_incr()))
        .unwrap();
    assert_eq!(order_rows(&store), 1);
    assert_eq!(expected(&store), 1500, "feed + queued copy: once");
    store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='pending' WHERE id='sale-1'", [])?))
        .unwrap();
    ack(&store, "sale-1", Some(server.clone()));
    assert_eq!(order_rows(&store), 1);
    assert_eq!(expected(&store), 1500, "acked: once");
}

/// The audit's vanished sale: acked, and the next pull is a snapshot taken a
/// moment before the ack committed — the sale must not disappear.
#[test]
fn an_acked_sale_survives_a_snapshot_that_does_not_list_it_yet() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    ack(&store, TILL, None);
    sell(&store, "sale-2", 700);
    ack(
        &store,
        "sale-2",
        Some(
            cash_sale("srv-2", 700)
                .as_object()
                .cloned()
                .map(|mut m| {
                    m.insert("idempotency_key".into(), json!("sale-2"));
                    Value::Object(m)
                })
                .unwrap(),
        ),
    );
    store
        .with_tx(|tx| {
            apply::sweep_absent(
                tx,
                BRANCH,
                T_ORDER,
                &Default::default(),
                &ctx_full("2026-09-13T00:00:00Z"),
            )
        })
        .unwrap();
    assert_eq!(order_rows(&store), 1, "inside the ack grace: kept");
    assert_eq!(expected(&store), 700);
    // Long after the ack, a snapshot that still does not list it is the truth.
    store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE ledger_orders SET local_updated_at = local_updated_at - 3600000",
                [],
            )?)
        })
        .unwrap();
    store
        .with_tx(|tx| {
            apply::sweep_absent(
                tx,
                BRANCH,
                T_ORDER,
                &Default::default(),
                &ctx_full("2026-09-13T00:00:00Z"),
            )
        })
        .unwrap();
    assert_eq!(order_rows(&store), 0);
}

#[test]
fn a_queued_sale_is_never_deleted_by_a_snapshot_or_a_tombstone() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    sell(&store, "sale-3", 100);
    store
        .with_tx(|tx| {
            apply::sweep_absent(
                tx,
                BRANCH,
                T_ORDER,
                &Default::default(),
                &ctx_full("2026-01-01T00:00:00Z"),
            )?;
            apply::delete(tx, T_ORDER, "sale-3", &ctx_incr())?;
            apply::sweep_absent(
                tx,
                BRANCH,
                T_TILL,
                &Default::default(),
                &ctx_full("2026-01-01T00:00:00Z"),
            )
        })
        .unwrap();
    assert_eq!(order_rows(&store), 1);
    assert_eq!(expected(&store), 100);
}

/// A void queued behind its sale keeps the sale voided when the sale's create
/// acks with the server's (not yet voided) body, and when the feed brings it.
#[test]
fn a_void_queued_behind_its_sale_survives_the_sales_ack_and_the_feed() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    sell(&store, "sale-4", 900);
    store
        .with_tx(|tx| {
            local::commit_void(
                tx,
                &NewOutboxOp {
                    id: "sale-4:void".into(),
                    op_type: "void_order".into(),
                    idempotency_key: "sale-4:void".into(),
                    payload: json!({"order_id": "sale-4", "request": {"reason": "wrong_order", "voided_at": "2026-09-14T09:30:00Z"}}).to_string(),
                    event_at: "2026-09-14T09:30:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some("sale-4".into()),
                    ..Default::default()
                },
                "2026-09-14T09:30:00Z",
                "wrong_order",
                None,
            )
        })
        .unwrap();
    assert_eq!(expected(&store), 0, "voided locally");
    let mut body = cash_sale("srv-4", 900);
    body["idempotency_key"] = json!("sale-4");
    ack(&store, "sale-4", Some(body.clone()));
    assert_eq!(expected(&store), 0, "the create's ack does not un-void");
    store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &body, 80, &ctx_incr()))
        .unwrap();
    assert_eq!(
        expected(&store),
        0,
        "nor does the feed while the void is queued"
    );
    let mut voided = body.clone();
    voided["status"] = json!("voided");
    ack(&store, "sale-4:void", Some(voided));
    assert_eq!(expected(&store), 0);
    let status: String = store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT status FROM ledger_orders WHERE okey='sale-4'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert_eq!(status, "voided");
}

#[test]
fn discarding_a_dead_op_removes_its_local_row_or_restores_the_server_version() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    ack(&store, TILL, None);
    sell(&store, "sale-5", 400);
    store
        .with_tx(|tx| {
            tx.execute("UPDATE outbox SET status='dead' WHERE id='sale-5'", [])?;
            tx.execute("DELETE FROM outbox WHERE id='sale-5'", [])?;
            local::discard(tx, T_ORDER, "sale-5")
        })
        .unwrap();
    assert_eq!(
        order_rows(&store),
        0,
        "a rejected sale that never reached the server is gone"
    );

    // A server sale voided locally, the void rejected and discarded: back to sold.
    let server = cash_sale("srv-6", 300);
    store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &server, 10, &ctx_incr()))
        .unwrap();
    store
        .with_tx(|tx| {
            local::commit_void(
                tx,
                &NewOutboxOp {
                    id: "srv-6:void".into(),
                    op_type: "void_order".into(),
                    idempotency_key: "srv-6:void".into(),
                    payload: "{}".into(),
                    event_at: "t".into(),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some("srv-6".into()),
                    ..Default::default()
                },
                "2026-09-14T10:00:00Z",
                "other",
                Some("x"),
            )
        })
        .unwrap();
    assert_eq!(expected(&store), 0);
    store
        .with_tx(|tx| {
            tx.execute("DELETE FROM outbox WHERE id='srv-6:void'", [])?;
            local::discard(tx, T_ORDER, "srv-6")
        })
        .unwrap();
    assert_eq!(expected(&store), 300, "the server's sold version is back");
}

/// A closed till keeps its frozen drawer figure, plus the sales still on their
/// way (the server recomputes the snapshot when they land late) — and nothing
/// else.
#[test]
fn a_closed_till_is_its_snapshot_plus_sales_still_on_their_way() {
    let store = Store::open("").unwrap();
    let till = json!({"id": TILL, "branch_id": BRANCH, "teller_id": "t", "status": "closed", "opening_cash": 0,
                      "closing_cash_system": 5000, "opened_at": "2026-09-14T08:00:00Z", "closed_at": "2026-09-14T12:00:00Z"});
    store
        .with_tx(|tx| apply::upsert(tx, T_TILL, &till, 10, &ctx_incr()))
        .unwrap();
    store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &cash_sale("srv-7", 5000), 9, &ctx_incr()))
        .unwrap();
    assert_eq!(expected(&store), 5000);
    sell(&store, "late", 250);
    assert_eq!(
        expected(&store),
        5250,
        "a dead-then-retried sale for the closed till is added"
    );
    store
        .with_conn(|c| Ok(c.execute("UPDATE outbox SET status='acked'", [])?))
        .unwrap();
    store
        .with_conn(|c| Ok(c.execute("UPDATE ledger_orders SET acked=1 WHERE okey='late'", [])?))
        .unwrap();
    let r = store
        .with_conn(|c| report::compute(c, TILL, &[]))
        .unwrap()
        .unwrap();
    assert_eq!(
        r.expected_cash, 5000,
        "acked: the server's snapshot is the figure"
    );
    assert_eq!(
        r.unconfirmed, 1,
        "…until the feed confirms it, which the report says"
    );
}

#[test]
fn an_older_feed_row_never_regresses_a_newer_one() {
    let store = Store::open("").unwrap();
    let mut v = cash_sale("srv-8", 100);
    store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &v, 20, &ctx_incr()))
        .unwrap();
    v["total_amount"] = json!(999);
    assert!(!store
        .with_tx(|tx| apply::upsert(tx, T_ORDER, &v, 19, &ctx_incr()))
        .unwrap());
    let total: i64 = store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT total_amount FROM ledger_orders WHERE okey='srv-8'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert_eq!(total, 100);
}

#[test]
fn a_crash_between_enqueue_and_row_cannot_split_them() {
    let store = Store::open("").unwrap();
    let res: crate::error::CoreResult<()> = store.with_tx(|tx| {
        enqueue_on(
            tx,
            &NewOutboxOp {
                id: "crash".into(),
                op_type: "create_order".into(),
                idempotency_key: "crash".into(),
                payload: "{}".into(),
                event_at: "t".into(),
                entity_type: Some(T_ORDER.into()),
                entity_id: Some("crash".into()),
                ..Default::default()
            },
        )?;
        Err(crate::error::CoreError::Internal {
            detail: "killed before the row".into(),
        })
    });
    assert!(res.is_err());
    assert!(
        store.list_active().unwrap().is_empty(),
        "the op rolled back with the row"
    );
    assert_eq!(order_rows(&store), 0);
}

// ── store step 4: a pre-B device keeps every queued op, now as rows ────────

fn copy_fixture(tag: &str) -> std::path::PathBuf {
    let src =
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/store_v0_6_0.sqlite");
    let dst = std::env::temp_dir().join(format!(
        "madar_ledger_bf_{tag}_{}.sqlite",
        std::process::id()
    ));
    let _ = std::fs::remove_file(&dst);
    std::fs::copy(&src, &dst).unwrap();
    dst
}

/// The real v0.6.0 store (offline open, pay-in, close, open, pay-out, all
/// queued with `open_shift` / `shift_id`) opens as ledger rows: both tills, both
/// movements, the first till closed, every op naming its row — and the drawer
/// figures the teller reconciled against are the same numbers.
#[test]
fn a_v060_store_backfills_every_queued_op_as_a_row() {
    let path = copy_fixture("v060");
    let before: i64 = rusqlite::Connection::open(&path)
        .unwrap()
        .query_row("SELECT COUNT(*) FROM outbox", [], |r| r.get(0))
        .unwrap();
    let store = Store::open(path.to_str().unwrap()).unwrap();
    let ops = store.list_active().unwrap();
    assert_eq!(ops.len() as i64, before, "no op lost");
    for op in &ops {
        assert!(
            op.entity_type.is_some() && op.entity_id.is_some(),
            "{} names its row",
            op.op_type
        );
    }
    let tills: Vec<(String, String, i64, i64)> = store
        .with_conn(|c| {
            let mut st = c.prepare(
                "SELECT id, status, opening_cash, complete FROM ledger_tills ORDER BY opened_at",
            )?;
            let v = st
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(v)
        })
        .unwrap();
    assert_eq!(tills.len(), 2);
    assert_eq!(
        (tills[0].1.as_str(), tills[0].2, tills[0].3),
        ("closed", 50000, 1),
        "closed by its queued close"
    );
    assert_eq!(
        (tills[1].1.as_str(), tills[1].2, tills[1].3),
        ("open", 52000, 1)
    );
    let first = store
        .with_conn(|c| report::compute(c, &tills[0].0, &[]))
        .unwrap()
        .unwrap();
    assert_eq!(first.expected_cash, 52000, "50000 float + 2000 pay-in");
    let second = store
        .with_conn(|c| report::compute(c, &tills[1].0, &[]))
        .unwrap()
        .unwrap();
    assert_eq!(second.expected_cash, 50500, "52000 float − 1500 pay-out");
    assert_eq!(second.cash_movements_out, 1500);
    // Idempotent: opening again changes nothing.
    drop(store);
    let again = Store::open(path.to_str().unwrap()).unwrap();
    let n: i64 = again
        .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM ledger_cash", [], |r| r.get(0))?))
        .unwrap();
    assert_eq!(n, 2);
    drop(again);
    let _ = std::fs::remove_file(&path);
}

/// A pre-B store with the changefeed's ledger rows in `sync_rows`, a history
/// cache, a queued sale with a pre-rework `shift_id` payload and a queued void
/// of a synced sale.
#[test]
fn a_tills_era_store_moves_its_feed_rows_caches_and_queue() {
    let path = std::env::temp_dir().join(format!(
        "madar_ledger_bf_tills_{}.sqlite",
        std::process::id()
    ));
    let _ = std::fs::remove_file(&path);
    {
        // Build it with the store as it was before step 2 (user_version 1).
        let s = Store::open(path.to_str().unwrap()).unwrap();
        s.with_conn(|c| {
            c.execute_batch(
                "DROP TABLE ledger_payments; DROP TABLE ledger_orders; DROP TABLE ledger_tills; DROP TABLE ledger_cash;
                 DROP TABLE ledger_refunds; DROP TABLE order_details; DROP TABLE till_reports; PRAGMA user_version = 1;",
            )?;
            Ok(())
        })
        .unwrap();
    }
    {
        let c = rusqlite::Connection::open(&path).unwrap();
        let till = json!({"id": TILL, "branch_id": BRANCH, "teller_id": "t", "status": "open", "opening_cash": 100, "opened_at": "2026-09-14T08:00:00Z"});
        let synced = json!({"id": "srv-9", "idempotency_key": "k9", "branch_id": BRANCH, "till_id": TILL, "status": "completed",
            "payment_method": "Cash", "total_amount": 1000, "created_at": "2026-09-14T09:00:00Z",
            "payment_legs": [{"method": "Cash", "amount": 1000, "is_cash": true}]});
        c.execute(
            "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('till',?1,?2,5,?3)",
            params![TILL, BRANCH, till.to_string()],
        )
        .unwrap();
        c.execute(
            "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('order','srv-9',?1,6,?2)",
            params![BRANCH, synced.to_string()],
        )
        .unwrap();
        c.execute("INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('category','c1',?1,7,'{\"id\":\"c1\"}')", params![BRANCH]).unwrap();
        c.execute(
            "INSERT INTO kv(k,v,updated_at) VALUES('cache:cash:' || ?1, ?2, 't')",
            params![TILL, json!([{"id": "m-old", "kind": "pay_in", "amount_minor": 300, "note": "float", "moved_by_name": "Sara", "created_at": "2026-09-14T08:05:00Z"}]).to_string()],
        )
        .unwrap();
        c.execute(
            "INSERT INTO kv(k,v,updated_at) VALUES('catalog:payment_methods', ?1, 't')",
            [json!([{"id": "00000000-0000-0000-0000-00000000c001", "name": "Cash", "is_cash": true}]).to_string()],
        )
        .unwrap();
        let queued = json!({"request": {"branch_id": BRANCH, "shift_id": TILL, "items": [], "payment_method": "Cash",
            "total_amount": 250, "idempotency_key": "00000000-0000-0000-0000-0000000000f1", "created_at": "2026-09-14T09:30:00Z"}});
        c.execute(
            "INSERT INTO outbox(id,op_type,idempotency_key,payload,event_at,enqueued_at,status,user_id,till_id)
             VALUES('00000000-0000-0000-0000-0000000000f1','create_order','x',?1,'2026-09-14T09:30:00Z','t','pending','t',?2)",
            params![queued.to_string(), TILL],
        )
        .unwrap();
        let void = json!({"order_id": "srv-9", "request": {"reason": "wrong_order", "voided_at": "2026-09-14T09:40:00Z"}});
        c.execute(
            "INSERT INTO outbox(id,op_type,idempotency_key,payload,event_at,enqueued_at,status,user_id,till_id)
             VALUES('srv-9:void','void_order','srv-9:void',?1,'2026-09-14T09:40:00Z','t','dead','t',?2)",
            params![void.to_string(), TILL],
        )
        .unwrap();
    }
    let store = Store::open(path.to_str().unwrap()).unwrap();
    let r = store
        .with_conn(|c| report::compute(c, TILL, &[]))
        .unwrap()
        .unwrap();
    // 100 float + 300 cached pay-in + 250 queued cash sale; the synced 1000 sale
    // is voided by the (dead, not discarded) queued void.
    assert_eq!(r.expected_cash, 650);
    assert_eq!(r.voided_amount, 1000);
    let left: i64 = store
        .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM sync_rows WHERE type IN ('till','order','cash_movement','refund')", [], |r| r.get(0))?))
        .unwrap();
    assert_eq!(left, 0, "ledger types left sync_rows");
    let cats: i64 = store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT COUNT(*) FROM sync_rows WHERE type='category'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert_eq!(cats, 1, "state types stay");
    drop(store);
    let _ = std::fs::remove_file(&path);
}

/// The Z report's device order-number range: numbers only, the byte-wise
/// greatest device code, sales with neither ignored (the server's MIN/MAX).
#[test]
fn the_order_number_range_reads_numbers_and_the_greatest_code() {
    let store = Store::open("").unwrap();
    let ctx = ctx_full("2020-01-01T00:00:00Z");
    store
        .with_tx(|tx| {
            apply::upsert(tx, T_TILL, &json!({"id": "T", "branch_id": "B", "teller_id": "u", "status": "open",
                "opened_at": "2026-09-14T08:00:00Z", "opening_cash": 0}), 1, &ctx)?;
            for (n, (num, code)) in [(json!(12), json!("36B")), (json!(3), json!("36A")), (json!("7"), json!(null)),
                                     (json!(null), json!("36b")), (json!(40), json!(5))].iter().enumerate() {
                apply::upsert(tx, T_ORDER, &json!({"id": format!("o{n}"), "till_id": "T", "branch_id": "B", "status": "completed",
                    "payment_method": "cash", "total_amount": 100, "created_at": "2026-09-14T09:00:00Z",
                    "order_number": num, "device_code": code, "payment_legs": []}), 10 + n as i64, &ctx)?;
            }
            Ok(())
        })
        .unwrap();
    let r = views::till_report(&store, "T", &|m: &str| m.to_string())
        .unwrap()
        .expect("a complete till");
    assert_eq!(
        (r.order_number_first, r.order_number_last),
        (Some(3), Some(40))
    );
    assert_eq!(
        r.device_code.as_deref(),
        Some("36b"),
        "lowercase sorts after uppercase, as in C collation"
    );
}

/// Timing probe for a very large till:
/// `cargo test --release -p madar-core --features probes -- --ignored probe_report`.
#[cfg(feature = "probes")]
#[test]
#[ignore]
fn probe_report_on_34k_sales() {
    let store = Store::open("").unwrap();
    let ctx = ctx_full("2020-01-01T00:00:00Z");
    store
        .with_tx(|tx| {
            apply::upsert(tx, T_TILL, &json!({"id": "T", "branch_id": "B", "teller_id": "u", "status": "open",
                "opened_at": "2026-09-14T08:00:00Z", "opening_cash": 0}), 1, &ctx)?;
            for n in 0..34_000 {
                let m = if n % 3 == 0 { "card" } else { "cash" };
                apply::upsert(tx, T_ORDER, &json!({"id": format!("order-{n:08}-0000-0000-000000000000"), "till_id": "T", "branch_id": "B",
                    "status": if n % 50 == 0 { "voided" } else { "completed" }, "payment_method": m, "total_amount": 1000 + n % 7,
                    "tip_amount": n % 5, "created_at": "2026-09-14T09:00:00Z", "order_number": n, "device_code": "36B",
                    "payment_legs": [{"method": m, "amount": 1000 + n % 7, "is_cash": m == "cash"}]}), 10 + n as i64, &ctx)?;
            }
            Ok(())
        })
        .unwrap();
    for _ in 0..3 {
        let t = std::time::Instant::now();
        let f = store
            .with_conn(|c| report::compute(c, "T", &[]))
            .unwrap()
            .unwrap();
        let compute = t.elapsed();
        let t = std::time::Instant::now();
        let r = views::till_report(&store, "T", &|m: &str| m.to_string())
            .unwrap()
            .unwrap();
        eprintln!(
            "PROBE compute={compute:?} till_report={:?} total={} {}",
            t.elapsed(),
            f.total_payments,
            r.total_payments_minor
        );
    }
}

// ── Audit HIGH 1 + 2: one identity whatever order the writers arrive in ────

fn feed_full(store: &Store, rows: &[(&str, Value, i64)]) -> crate::error::CoreResult<()> {
    let ctx = ctx_full("2020-01-01T00:00:00Z");
    store.with_tx(|tx| {
        for (ty, row, seq) in rows {
            apply::upsert(tx, ty, row, *seq, &ctx)?;
        }
        Ok(())
    })
}

fn server_order(id: &str, key: Option<&str>, total: i64) -> Value {
    let mut v = json!({"id": id, "order_ref": format!("REF-{}", key.unwrap_or(id)), "branch_id": BRANCH, "till_id": TILL,
        "status": "completed", "payment_method": "Cash", "total_amount": total, "tip_amount": 0,
        "created_at": "2026-09-14T09:00:00Z", "payment_legs": [{"method": "Cash", "amount": total, "is_cash": true}]});
    if let Some(k) = key {
        v["idempotency_key"] = json!(k);
    }
    v
}

/// Probe 1: a history fetch (and a pre-B cache) stored the sale under its SERVER
/// id; the feed then sends it under its client key. It used to insert a second
/// row, fail UNIQUE(server_id), roll the page back and stick sync forever.
#[test]
fn a_row_stored_by_server_id_is_rekeyed_when_the_feed_brings_its_client_key() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    // A list read of an incomplete till: no client key on the wire.
    let listed = server_order("srv-1", None, 700);
    let mut listed = listed;
    listed["order_ref"] = json!("REF-k1");
    views::store_fetched_orders(&store, &[listed]).unwrap();
    // A pre-B OrderFull cache of another sale, migrated under its server id.
    store
        .kv_put(
            "cache:order:srv-2",
            &json!([server_order("srv-2", None, 300)]).to_string(),
        )
        .unwrap();
    store.with_tx(migrate::backfill).unwrap();
    assert_eq!(order_rows(&store), 2);

    feed_full(
        &store,
        &[
            (T_ORDER, server_order("srv-1", Some("k1"), 700), 50),
            (
                T_ORDER,
                {
                    let mut v = server_order("srv-2", Some("k2"), 300);
                    v["order_ref"] = json!("REF-srv-2");
                    v
                },
                51,
            ),
        ],
    )
    .expect("the page applies: no UNIQUE(server_id) failure");
    assert_eq!(order_rows(&store), 2, "re-keyed, not duplicated");
    let keys: Vec<(String, Option<String>, i64)> = store
        .with_conn(|c| {
            let mut st =
                c.prepare("SELECT okey, server_id, srv_seq FROM ledger_orders ORDER BY okey")?;
            let v = st
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(v)
        })
        .unwrap();
    assert_eq!(
        keys,
        vec![
            ("k1".into(), Some("srv-1".into()), 50),
            ("k2".into(), Some("srv-2".into()), 51)
        ]
    );
    assert_eq!(expected(&store), 1_000);
    // And the next page (and a repeat of it) still applies.
    feed_full(
        &store,
        &[(T_ORDER, server_order("srv-1", Some("k1"), 700), 60)],
    )
    .unwrap();
    feed_full(
        &store,
        &[(T_ORDER, server_order("srv-1", Some("k1"), 700), 60)],
    )
    .unwrap();
    assert_eq!(order_rows(&store), 2);
}

/// A void queued against a sale this device held under its server id follows
/// the row when it is re-keyed.
#[test]
fn a_rekey_carries_the_live_ops_that_hold_the_row() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    views::store_fetched_orders(&store, &[server_order("srv-9", None, 500)]).unwrap();
    store
        .with_tx(|tx| {
            local::commit_void(
                tx,
                &NewOutboxOp {
                    id: "srv-9:void".into(),
                    op_type: "void_order".into(),
                    idempotency_key: "srv-9:void".into(),
                    payload: "{}".into(),
                    event_at: "2026-09-14T09:30:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some("srv-9".into()),
                    ..Default::default()
                },
                "2026-09-14T09:30:00Z",
                "other",
                Some("x"),
            )
            .map(|_| ())
        })
        .unwrap();
    let mut fed = server_order("srv-9", Some("k9"), 500);
    fed["order_ref"] = json!("REF-srv-9");
    feed_full(&store, &[(T_ORDER, fed, 70)]).unwrap();
    assert_eq!(order_rows(&store), 1);
    let (entity, status): (String, String) = store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT x.entity_id, o.status FROM outbox x JOIN ledger_orders o ON o.okey = x.entity_id WHERE x.id='srv-9:void'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )?)
        })
        .unwrap();
    assert_eq!(
        (entity.as_str(), status.as_str()),
        ("k9", "voided"),
        "the queued void still holds (and shows on) the row"
    );
}

/// Probe 2: an ack with no body leaves the row without a server id; a list read
/// of the till then brought the same sale as a second row and the drawer read
/// 1400 for a 700 sale. Matched by client key (the list now carries it) and, for
/// a server that does not send it, by order_ref.
#[test]
fn an_ack_without_a_body_and_a_list_read_count_the_sale_once() {
    for with_key in [true, false] {
        let store = Store::open("").unwrap();
        open_till(&store, 0);
        sell(&store, "k1", 700);
        ack(&store, "k1", None);
        assert_eq!(expected(&store), 700);
        let mut listed = server_order("srv-1", with_key.then_some("k1"), 700);
        // The sale's own reference, minted at the till (the one a list row
        // shares with the row rung here even when no client key is sent).
        listed["order_ref"] = json!("REF-k1");
        views::store_fetched_orders(&store, &[listed]).unwrap();
        assert_eq!(order_rows(&store), 1, "with_key={with_key}");
        let f = store
            .with_conn(|c| report::compute(c, TILL, &[]))
            .unwrap()
            .unwrap();
        assert_eq!(
            (f.system_cash, f.expected_cash),
            (700, 700),
            "with_key={with_key}"
        );
        // The feed then confirms it under its client key: still one row.
        feed_full(
            &store,
            &[(T_ORDER, server_order("srv-1", Some("k1"), 700), 80)],
        )
        .unwrap();
        assert_eq!(order_rows(&store), 1);
        assert_eq!(expected(&store), 700);
    }
}

/// A bill paid under this till's own id before the server's was known here. With
/// a main device in the shop no answer to its fire names the two: the sale says
/// itself which bill it was. It counted twice in the drawer, for good.
#[test]
fn a_bill_paid_before_it_had_the_servers_id_is_one_sale() {
    for feed_first in [false, true] {
        let store = Store::open("").unwrap();
        open_till(&store, 0);
        sell(&store, "mine", 700);
        let mut theirs = server_order("srv-1", Some("bill"), 700);
        theirs["open_ticket_id"] = json!("bill");
        theirs["open_ticket_key"] = json!("mine");
        let feed = || feed_full(&store, &[(T_ORDER, theirs.clone(), 80)]).unwrap();
        if feed_first {
            feed();
            ack(&store, "mine", None);
        } else {
            ack(&store, "mine", None);
            feed();
        }
        assert_eq!(order_rows(&store), 1, "feed first: {feed_first}");
        assert_eq!(expected(&store), 700, "feed first: {feed_first}");
        // Another bill of the same money stays its own sale.
        let mut other = server_order("srv-2", Some("bill-2"), 700);
        other["open_ticket_id"] = json!("bill-2");
        other["open_ticket_key"] = json!("not here");
        feed_full(&store, &[(T_ORDER, other, 81)]).unwrap();
        assert_eq!(order_rows(&store), 2);
    }
}

/// Money of a bill paid twice, given back: this till took its payment for the
/// second one, whose cash only leaves the drawer, and the server booked it as
/// the bill's sale, so this is a refund of it. One name, one row, whichever is
/// heard first, and on a till that kept both.
#[test]
fn a_payment_given_back_that_is_a_refund_after_all_is_counted_once() {
    let f = false;
    for (feed_first, kept_both, answered) in
        [(f, f, f), (f, f, true), (true, f, f), (true, true, f)]
    {
        let what = format!("feed first {feed_first}, kept both {kept_both}, {answered}");
        let store = Store::open("").unwrap();
        open_till(&store, 0);
        let sale = server_order("srv-1", Some("bill"), 700);
        feed_full(&store, &[(T_ORDER, sale.clone(), 80)]).unwrap();
        let back = || {
            let op = NewOutboxOp {
                id: "back".into(),
                op_type: "refund_order".into(),
                idempotency_key: "back".into(),
                payload: "{}".into(),
                event_at: "2026-09-14T10:00:00Z".into(),
                till_id: Some(TILL.into()),
                entity_type: Some(T_CASH.into()),
                entity_id: Some("back".into()),
                ..Default::default()
            };
            let row = json!({"id": "back", "client_ref": "back", "till_id": TILL, "amount": -700,
                             "kind": "pay_out", "created_at": "2026-09-14T10:00:00Z"});
            store
                .with_tx(|tx| {
                    local::commit_cash(tx, &op, &row)?;
                    if kept_both {
                        write_row(tx, T_CASH, "back", &row, Origin::Local, None)?;
                    }
                    Ok(())
                })
                .unwrap();
        };
        let refund = json!({"id": "srv-r", "client_ref": "back", "act_id": "back", "order_id": "srv-1",
                            "till_id": TILL, "amount": 700, "method": "Cash", "is_cash": true,
                            "issued_at": "2026-09-14T10:00:00Z"});
        let feed = || {
            let rows = [(T_ORDER, sale.clone(), 80), (T_REFUND, refund.clone(), 81)];
            feed_full(&store, &rows).unwrap();
        };
        if feed_first {
            feed();
            back();
        } else {
            back();
            assert_eq!(expected(&store), 0, "{what}: given back");
            if answered {
                ack(&store, "back", Some(refund.clone()));
                assert_eq!(expected(&store), 0, "{what}: answered first");
            }
            feed();
        }
        if kept_both {
            store.with_tx(|tx| fold::settle_told(tx)).unwrap();
        }
        assert_eq!(expected(&store), 0, "{what}");
        if !answered {
            ack(&store, "back", None);
        }
        feed();
        assert_eq!(expected(&store), 0, "{what}: answered");
    }
}

/// A past till's list brings its sales without their refunds: what went back
/// on one is then not known here (the server is asked), never "nothing". A
/// sale the feed brought, or one rung here, is known.
#[test]
fn a_sale_known_only_from_its_tills_list_does_not_say_what_went_back() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    views::store_fetched_orders(&store, &[server_order("srv-1", None, 6000)]).unwrap();
    assert!(views::order_refunds(&store, "srv-1").unwrap().is_none());
    feed_full(&store, &[(T_ORDER, server_order("srv-1", None, 6000), 80)]).unwrap();
    let known = views::order_refunds(&store, "srv-1").unwrap().unwrap();
    assert_eq!(known.refundable_remaining_minor, 6000);
    sell(&store, "k1", 700);
    assert!(views::order_refunds(&store, "k1").unwrap().is_some());
}

/// Movements and refunds: a server-id row meets its client_ref.
#[test]
fn movements_and_refunds_rekey_on_client_ref() {
    let store = Store::open("").unwrap();
    open_till(&store, 1_000);
    store
        .with_tx(|tx| {
            write_row(
                tx,
                T_CASH,
                "srv-c",
                &json!({"id": "srv-c", "till_id": TILL, "amount": 250, "kind": "pay_in",
                "created_at": "2026-09-14T09:00:00Z"}),
                Origin::Fetch,
                None,
            )?;
            write_row(
                tx,
                T_REFUND,
                "srv-r",
                &json!({"id": "srv-r", "order_id": "o", "till_id": TILL, "amount": 100,
                "method": "Cash", "is_cash": true, "issued_at": "2026-09-14T09:00:00Z"}),
                Origin::Fetch,
                None,
            )?;
            Ok(())
        })
        .unwrap();
    feed_full(
        &store,
        &[
            (T_CASH, json!({"id": "srv-c", "client_ref": "c1", "till_id": TILL, "amount": 250, "kind": "pay_in",
                "created_at": "2026-09-14T09:00:00Z"}), 90),
            (T_REFUND, json!({"id": "srv-r", "client_ref": "r1", "order_id": "o", "till_id": TILL, "amount": 100,
                "method": "Cash", "is_cash": true, "issued_at": "2026-09-14T09:00:00Z"}), 91),
        ],
    )
    .unwrap();
    let n = |q: &str| -> i64 {
        store
            .with_conn(|c| Ok(c.query_row(q, [], |r| r.get(0))?))
            .unwrap()
    };
    assert_eq!(
        n("SELECT COUNT(*) FROM ledger_cash WHERE ckey='c1' AND server_id='srv-c'"),
        1
    );
    assert_eq!(n("SELECT COUNT(*) FROM ledger_cash"), 1);
    assert_eq!(
        n("SELECT COUNT(*) FROM ledger_refunds WHERE rkey='r1' AND server_id='srv-r'"),
        1
    );
    assert_eq!(expected(&store), 1_000 + 250 - 100);
}

/// With the replay answer's feed horizon on the ack, the snapshot decides by
/// seq: a page below the horizon cannot remove the row (however long ago the
/// ack was), a page at or past it that still lacks the row can (however recent).
/// And the report counts the row unconfirmed only while the cursor is below it.
#[test]
fn an_acks_feed_horizon_decides_when_an_unseen_row_is_gone() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    ack(&store, TILL, None);
    store
        .with_tx(|tx| {
            tx.execute("UPDATE ledger_tills SET srv_seq=5, acked=0", [])
                .map_err(Into::into)
        })
        .unwrap();
    sell(&store, "sale-h", 700);
    ack(
        &store,
        "sale-h",
        Some(
            cash_sale("srv-h", 700)
                .as_object()
                .cloned()
                .map(|mut m| {
                    m.insert("idempotency_key".into(), json!("sale-h"));
                    Value::Object(m)
                })
                .unwrap(),
        ),
    );
    store
        .with_tx(|tx| set_ack_seq(tx, T_ORDER, "sale-h", 50))
        .unwrap();
    let f = |cursor: &str| {
        store
            .kv_put(&format!("{}{BRANCH}", crate::sync_pull::K_NEXT), cursor)
            .unwrap();
        store
            .with_conn(|c| report::compute(c, TILL, &[]))
            .unwrap()
            .unwrap()
    };
    assert_eq!(
        f("40").unconfirmed,
        1,
        "the feed has not reached the op yet"
    );
    assert_eq!(
        f("50").unconfirmed,
        0,
        "past the op's horizon it is not waiting for confirmation"
    );

    let page = |horizon| {
        let mut c = ctx_full("2026-09-13T00:00:00Z");
        c.horizon = Some(horizon);
        c
    };
    // Old ack, but the page is below the horizon: kept.
    store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE ledger_orders SET local_updated_at = local_updated_at - 3600000",
                [],
            )?)
        })
        .unwrap();
    store
        .with_tx(|tx| apply::sweep_absent(tx, BRANCH, T_ORDER, &Default::default(), &page(49)))
        .unwrap();
    assert_eq!(
        order_rows(&store),
        1,
        "a page below the op's horizon says nothing about it"
    );
    // Fresh ack, page past the horizon, row absent: gone.
    store
        .with_conn(|c| Ok(c.execute("UPDATE ledger_orders SET local_updated_at = ?1", [now_ms()])?))
        .unwrap();
    store
        .with_tx(|tx| apply::sweep_absent(tx, BRANCH, T_ORDER, &Default::default(), &page(50)))
        .unwrap();
    assert_eq!(
        order_rows(&store),
        0,
        "the snapshot includes the op and does not list the row"
    );
}

/// A partial refund queued on this device (no server split yet) takes its
/// pro-rata tax and service charge off the till's figures, split by the shared
/// engine exactly as the server's trigger will; a synced refund's own split is
/// used as delivered.
#[test]
fn a_queued_partial_refund_takes_its_share_of_tax_and_service_off_the_z() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    store
        .with_tx(|tx| {
            let mut sale = cash_sale("srv-t", 12540);
            let m = sale.as_object_mut().unwrap();
            m.insert("subtotal".into(), json!(10000));
            m.insert("service_charge_amount".into(), json!(1000));
            m.insert("tax_amount".into(), json!(1540));
            m.insert("order_type".into(), json!("dine_in"));
            write_row(tx, T_ORDER, "srv-t", &sale, Origin::Fetch, None)?;
            // Synced, with the server's split.
            write_row(
                tx,
                T_REFUND,
                "srv-r1",
                &json!({"id": "srv-r1", "order_id": "srv-t", "till_id": TILL, "amount": 2508,
                "method": "Cash", "is_cash": true, "issued_at": "2026-09-14T10:00:00Z",
                "tax_amount": 308, "service_charge_amount": 200}),
                Origin::Fetch,
                None,
            )?;
            // Queued here: no split on the row.
            write_row(
                tx,
                T_REFUND,
                "r-local",
                &json!({"id": "r-local", "order_id": "srv-t", "till_id": TILL, "amount": 1001,
                "method": "Cash", "is_cash": true, "issued_at": "2026-09-14T10:30:00Z"}),
                Origin::Local,
                None,
            )?;
            Ok(())
        })
        .unwrap();
    let f = store
        .with_conn(|c| report::compute(c, TILL, &[]))
        .unwrap()
        .unwrap();
    // The server's vector for the same bill: 1540 − 431, 1000 − 280.
    assert_eq!((f.total_tax, f.total_service_charge), (1109, 720));
    assert_eq!(
        (f.refunds_issued_tax, f.refunds_issued_service_charge),
        (431, 280)
    );
}

/// The drawer's lines add up to its expected cash with a cash tip and a cash
/// refund in it, and "cash sales" is the sales alone.
#[test]
fn a_cash_tip_and_a_refund_are_their_own_lines_of_the_drawer() {
    let store = Store::open("").unwrap();
    open_till(&store, 1000);
    store
        .with_tx(|tx| {
            let mut sale = cash_sale("srv-t", 700);
            sale["tip_amount"] = json!(300);
            sale["tip_is_cash"] = json!(true);
            write_row(tx, T_ORDER, "srv-t", &sale, Origin::Fetch, None)?;
            write_row(
                tx,
                T_REFUND,
                "srv-r",
                &json!({"id": "srv-r", "order_id": "srv-t", "till_id": TILL, "amount": 200,
                "method": "Cash", "is_cash": true, "issued_at": "2026-09-14T10:00:00Z"}),
                Origin::Fetch,
                None,
            )?;
            Ok(())
        })
        .unwrap();
    let r = views::till_report_rows(&store, TILL, &|m| m.to_string())
        .unwrap()
        .unwrap();
    assert_eq!(r.expected_cash_minor, 1800);
    assert_eq!((r.cash_tips_minor, r.refunds_issued_cash_minor), (300, 200));
    assert_eq!(crate::till_views::cash_sales_minor(&r), 700);
}

// ── A receipt must be previewable offline (owner bug 2) ────────────────────
//
// The failing case: a sale rung with no network has no server record and its
// local row carries `"items": []` (the command names no item NAMES), so
// `order_full` could not rebuild it and the preview fell through to the network
// and refused. The receipt the printer was handed now rides on the row.

fn arabic_receipt(order_id: &str) -> crate::checkout::ReceiptView {
    crate::checkout::ReceiptView {
        local_order_id: order_id.into(),
        display_number: "36B-12".into(),
        lines: vec![crate::checkout::ReceiptLineView {
            name: "شاورما".into(),
            qty: 2,
            line_total_minor: 9000,
            ..Default::default()
        }],
        payment_label: "نقدي".into(),
        subtotal_minor: 9000,
        // The bill's OWN frozen rate — a reprint must show what applied to it.
        tax_rate: 0.14,
        tax_minor: 1260,
        tax_inclusive: true,
        total_minor: 10260,
        is_cash: true,
        teller_name: Some("سارة".into()),
        ..Default::default()
    }
}

/// A sale rung OFFLINE previews before it syncs, from the device's own row,
/// with its Arabic lines and its frozen VAT rate intact.
#[test]
fn a_queued_sale_previews_from_its_own_row_before_it_syncs() {
    let store = Store::open("").unwrap();
    let key = "11111111-1111-1111-1111-111111111111";
    let printed = arabic_receipt(key);

    let mut row = cash_sale(key, 10260);
    local::stash_receipt(&mut row, &printed);
    store
        .with_tx(|tx| {
            local::commit_order(
                tx,
                &NewOutboxOp {
                    id: key.into(),
                    op_type: "create_order".into(),
                    idempotency_key: key.into(),
                    payload: "{}".into(),
                    event_at: "2026-09-14T09:00:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some(key.into()),
                    ..Default::default()
                },
                &row,
            )
        })
        .unwrap();

    // The row alone cannot rebuild the sale — that is the bug's shape.
    assert!(
        views::order_full(&store, key).unwrap().is_none(),
        "a queued sale has no items to project; the stash is the only record"
    );

    // ...but the receipt it printed is right there, unchanged.
    let back = local::queued_receipt(&store, key)
        .unwrap()
        .expect("queued receipt");
    assert_eq!(back, printed, "the preview is what came out of the printer");
    assert_eq!(
        back.lines[0].name, "شاورما",
        "Arabic survives the round trip"
    );
    assert_eq!(back.tax_rate, 0.14, "the bill's frozen VAT rate is kept");
    assert!(back.tax_inclusive);
    assert_eq!(back.total_minor, 10260);
    assert!(!back.is_voided);
}

/// Voiding a queued sale must move its preview too: the stash is frozen at the
/// moment of printing, the ROW keeps moving, and the two must not disagree.
#[test]
fn voiding_a_queued_sale_stamps_its_offline_preview() {
    let store = Store::open("").unwrap();
    let key = "22222222-2222-2222-2222-222222222222";
    let mut row = cash_sale(key, 10260);
    local::stash_receipt(&mut row, &arabic_receipt(key));
    row["status"] = json!("voided");
    store
        .with_tx(|tx| {
            local::commit_order(
                tx,
                &NewOutboxOp {
                    id: key.into(),
                    op_type: "create_order".into(),
                    idempotency_key: key.into(),
                    payload: "{}".into(),
                    event_at: "2026-09-14T09:00:00Z".into(),
                    till_id: Some(TILL.into()),
                    entity_type: Some(T_ORDER.into()),
                    entity_id: Some(key.into()),
                    ..Default::default()
                },
                &row,
            )
        })
        .unwrap();
    let back = local::queued_receipt(&store, key)
        .unwrap()
        .expect("queued receipt");
    assert!(
        back.is_voided,
        "a voided sale previews with its VOIDED stamp"
    );
}

/// A sale with no stash (one this device never rang) returns None rather than
/// an empty receipt — the caller then goes to the server, and says so offline.
#[test]
fn a_sale_this_device_never_rang_has_no_stashed_receipt() {
    let store = Store::open("").unwrap();
    let key = "33333333-3333-3333-3333-333333333333";
    sell(&store, key, 5000);
    assert!(local::queued_receipt(&store, key).unwrap().is_none());
    assert!(local::queued_receipt(&store, "nobody").unwrap().is_none());
}

/// A reprint after the sale's feed row arrived reads the feed's lines, not the
/// create's answer kept as the detail (which has no `reward_track` /
/// `reward_source`: the server fills those in after answering).
#[test]
fn the_feeds_order_row_refreshes_the_kept_detail() {
    let store = Store::open("").unwrap();
    let id = "00000000-0000-0000-0000-0000000000a1";
    // A sale in the server's own shape (the generated model), one covered line.
    let order = |track: Option<i32>, source: Option<&str>| {
        let mut it = madar_api::models::OrderItemFull {
            id: uuid::Uuid::from_u128(0xb1),
            item_name: "Sandwich".into(),
            quantity: 1,
            is_reward: Some(true),
            reward_units: Some(1),
            reward_track: track.map(Some),
            ..Default::default()
        };
        it.reward_source = source.map(|s| Some(s.to_string()));
        let o = madar_api::models::OrderFull {
            id: uuid::Uuid::parse_str(id).unwrap(),
            items: vec![it],
            ..Default::default()
        };
        serde_json::to_value(o).unwrap()
    };
    store
        .with_conn(|c| fold::put_order_detail(c, id, &order(None, None)))
        .unwrap();
    store
        .with_tx(|tx| {
            apply::upsert(
                tx,
                T_ORDER,
                &order(Some(2), Some("reward")),
                50,
                &ctx_incr(),
            )
        })
        .unwrap();
    let full = views::order_full(&store, id).unwrap().expect("the sale");
    assert_eq!(full.items[0].reward_track, Some(Some(2)));
    assert_eq!(full.items[0].reward_source, Some(Some("reward".into())));
}

/// The feed sends a sale's lines without the cost fields and without the stock
/// snapshot. A sale that came only by the feed must still open offline: the
/// missing snapshot used to fail the whole decode, and the detail read "not on
/// this device".
#[test]
fn a_sale_from_the_feed_decodes_without_its_stock_snapshot() {
    let it = madar_api::models::OrderItemFull {
        quantity: 2,
        item_name: "Latte".into(),
        ..Default::default()
    };
    let o = madar_api::models::OrderFull {
        items: vec![it],
        ..Default::default()
    };
    let mut v = serde_json::to_value(o).unwrap();
    for k in [
        "deductions_snapshot",
        "cost_missing",
        "line_cost",
        "unit_cost",
        "addons",
        "optionals",
    ] {
        v["items"][0].as_object_mut().unwrap().remove(k);
    }
    let full = views::decode_order_full(&v).expect("a feed row decodes");
    assert_eq!((full.items.len(), full.items[0].quantity), (1, 2));
}

/// SYNC-U6-till: a till restored from an old copy (or two cloned tills) reuses
/// a receipt number. When the OLD sale's server row reaches the till by the
/// feed before the NEW sale acks, the new sale's pending row used to be folded
/// into it by `order_ref` (its queued op re-pointed, its cash gone from the
/// drawer). Two different client keys are two sales: the receipt number joins
/// rows only when one side has no key.
#[test]
fn a_reused_receipt_number_never_folds_a_pending_sale_into_another() {
    let store = Store::open("").unwrap();
    open_till(&store, 0);
    sell(&store, "k-new", 700); // order_ref REF-k-new, queued
    let mut old = server_order("srv-old", Some("k-old"), 300);
    old["order_ref"] = json!("REF-k-new");
    feed_full(&store, &[(T_ORDER, old.clone(), 90)]).unwrap();
    assert_eq!(order_rows(&store), 2, "two sales, two rows");
    let held_by: String = store
        .with_conn(|c| {
            Ok(
                c.query_row("SELECT entity_id FROM outbox WHERE id='k-new'", [], |r| {
                    r.get(0)
                })?,
            )
        })
        .unwrap();
    assert_eq!(
        held_by, "k-new",
        "the new sale's op still holds its own row"
    );
    assert_eq!(expected(&store), 1_000, "both sales in the drawer");
    // The new sale acks (the server booked it under a suffixed number) and
    // the feed confirms both: still two rows, each its own.
    ack(
        &store,
        "k-new",
        Some({
            let mut v = server_order("srv-new", Some("k-new"), 700);
            v["order_ref"] = json!("REF-k-new-2");
            v
        }),
    );
    let mut new = server_order("srv-new", Some("k-new"), 700);
    new["order_ref"] = json!("REF-k-new-2");
    feed_full(&store, &[(T_ORDER, old, 90), (T_ORDER, new, 91)]).unwrap();
    assert_eq!(order_rows(&store), 2);
    let keys: Vec<(String, Option<String>)> = store
        .with_conn(|c| {
            let mut st = c.prepare("SELECT okey, server_id FROM ledger_orders ORDER BY okey")?;
            let v = st
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(v)
        })
        .unwrap();
    assert_eq!(
        keys,
        vec![
            ("k-new".into(), Some("srv-new".into())),
            ("k-old".into(), Some("srv-old".into()))
        ]
    );
    assert_eq!(expected(&store), 1_000);
}

/// A refund that names a payment and is more than the sale has left: the server
/// books it as cash that left the drawer, under the refund's own key, and
/// answers with no refund. The money is out of the drawer once, in whatever
/// order this device hears of it: its own answer first; the feed first, while
/// this device was offline with the refund still queued; or a peer's copy of
/// the refund after both.
#[test]
fn a_refund_booked_as_cash_leaves_the_drawer_once() {
    const R: &str = "33333333-3333-3333-3333-333333333333";
    const SALE: &str = "44444444-4444-4444-4444-444444444444";
    let payload = json!({"request": {"amount": 500, "method": "cash", "order_id": SALE, "client_ref": R,
        "reason": "other"}, "payment_id": "p-1"});
    let refund = |store: &Store| {
        let row = json!({"id": R, "client_ref": R, "order_id": SALE, "till_id": TILL, "amount": 500,
            "method": "cash", "is_cash": true, "issued_at": "2026-09-14T10:00:00Z"});
        let op = NewOutboxOp {
            id: format!("{SALE}:refund:{R}"),
            op_type: "refund_order".into(),
            idempotency_key: R.into(),
            payload: payload.to_string(),
            event_at: "2026-09-14T10:00:00Z".into(),
            till_id: Some(TILL.into()),
            entity_type: Some(T_REFUND.into()),
            entity_id: Some(R.into()),
            ..Default::default()
        };
        store
            .with_tx(|tx| local::commit_refund(tx, &op, &row))
            .unwrap();
    };
    let cash = |store: &Store| {
        let row = json!({"id": "srv-cash", "client_ref": R, "till_id": TILL, "amount": -500,
            "kind": "pay_out", "created_at": "2026-09-14T10:00:00Z"});
        feed_full(store, &[(T_CASH, row, 40)]).unwrap();
    };
    let answer = |store: &Store| {
        ack(
            store,
            &format!("{SALE}:refund:{R}"),
            Some(json!({"ok": true})),
        )
    };
    let rows = |store: &Store, ty: &str| {
        store
            .with_conn(|c| Ok(stored(c, ty, R)?.is_some()))
            .unwrap()
    };
    let listed = |store: &Store| {
        crate::orders::pending_refunds(store, SALE, "Sara")
            .unwrap()
            .len()
    };
    type Step<'a> = (&'a str, &'a dyn Fn(&Store));
    let orders: [&[Step<'_>]; 4] = [
        &[("made", &refund), ("answer", &answer), ("feed", &cash)],
        &[("made", &refund), ("feed", &cash), ("answer", &answer)],
        &[("feed", &cash), ("copy", &refund), ("feed again", &cash)],
        &[("feed", &cash), ("copy", &refund), ("answer", &answer)],
    ];
    for steps in orders {
        let store = Store::open("").unwrap();
        open_till(&store, 1_000);
        let mut done = Vec::new();
        for (name, step) in steps {
            step(&store);
            done.push(*name);
            assert_eq!(expected(&store), 500, "{done:?}");
            assert!(
                !(rows(&store, T_REFUND) && rows(&store, T_CASH)),
                "{done:?}"
            );
        }
        assert!(rows(&store, T_CASH), "{done:?}");
        assert_eq!(listed(&store), 0, "{done:?}: no refund of the sale");
    }
    // A refund the server took as one stays one, and so does a shop's with no
    // main device, whatever the answer looks like.
    let store = Store::open("").unwrap();
    open_till(&store, 1_000);
    refund(&store);
    let row = json!({"id": "srv-r", "client_ref": R, "order_id": SALE, "till_id": TILL, "amount": 500,
        "method": "cash", "is_cash": true, "issued_at": "2026-09-14T10:00:00Z"});
    ack(&store, &format!("{SALE}:refund:{R}"), Some(row));
    assert!(rows(&store, T_REFUND) && !rows(&store, T_CASH));
    assert_eq!(expected(&store), 500);
}

/// A till of 0.32.0 kept the server's version aside when the feed was first and
/// the queue row settled without a row in its answer (another till's act it
/// backed up). It starts with this version: the rows are put in place, and a
/// sale that stands otherwise here waits for the feed.
#[test]
fn what_an_older_till_left_aside_is_put_in_place_when_it_starts() {
    let dir = std::env::temp_dir().join(format!("madar-aside-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("till.db");
    let open = || Store::open(path.to_str().unwrap()).unwrap();
    let cash = json!({
        "client_ref": "pay-1", "till_id": TILL, "amount": -5000, "kind": "pay_out", "note": "ice",
        "created_at": "2026-12-30T10:00:00Z",
    });
    let refund = json!({
        "client_ref": "ref-1", "till_id": TILL, "order_id": "sale-1", "amount": 1000,
        "method": "cash", "is_cash": true, "issued_at": "2026-12-30T10:00:00Z",
    });
    let voided = |status: &str| {
        let mut v = cash_sale("sale-2", 2000);
        v["status"] = json!(status);
        v
    };
    let rows = [
        (T_ORDER, "sale-1", cash_sale("sale-1", 3000), cash_sale("sale-1", 3000)),
        (T_ORDER, "sale-2", voided("voided"), voided("completed")),
        (T_CASH, "pay-1", cash.clone(), cash.clone()),
        (T_CASH, "pay-2", cash.clone(), cash),
        (T_REFUND, "ref-1", refund.clone(), refund),
    ];
    let store = open();
    store
        .with_tx(|tx| {
            for (n, (ty, key, here, there)) in rows.iter().enumerate() {
                let (mut here, mut there) = (here.clone(), there.clone());
                if *key == "pay-2" {
                    here["client_ref"] = json!(key);
                    there["client_ref"] = json!(key);
                }
                here.as_object_mut().unwrap().remove("id");
                there["id"] = json!(format!("server-{key}"));
                write_row(tx, ty, key, &here, Origin::Local, None)?;
                shadow(tx, ty, key, &there, 10 + n as i64)?;
            }
            // Still on its way: the person's own act is not touched.
            tx.execute(
                "INSERT INTO outbox(id, op_type, idempotency_key, payload, event_at, enqueued_at, status, entity_type, entity_id)
                 VALUES('pay-2', 'cash_movement', 'pay-2', '{}', '', '', 'dead', ?1, 'pay-2')",
                [T_CASH],
            )?;
            Ok(())
        })
        .unwrap();
    drop(store);
    for start in 1..=2 {
        let store = open();
        for (ty, key, _, _) in &rows {
            let named: Option<String> = store
                .with_conn(|c| {
                    let (table, kcol) = table_of(ty).unwrap();
                    let sql = format!("SELECT server_id FROM {table} WHERE {kcol}=?1");
                    Ok(c.query_row(&sql, [key], |r| r.get(0))?)
                })
                .unwrap();
            let held = ["sale-2", "pay-2"].contains(key);
            let want = (!held).then(|| format!("server-{key}"));
            assert_eq!(named, want, "{key}, start {start}");
        }
    }
    let _ = std::fs::remove_dir_all(&dir);
}

/// Months of sales, all told by the server, and one left aside: the start reads
/// the unnamed rows alone, by the index the table always had.
#[test]
fn the_repair_at_start_does_not_read_the_months_of_sales() {
    const SALES: i64 = 30_000;
    let store = Store::open("").unwrap();
    let (took, again) = store
        .with_tx(|tx| {
            let raw = json!({ "id": "x", "lines": "x".repeat(2_000) }).to_string();
            {
                let mut put = tx.prepare(
                    "INSERT INTO ledger_orders(okey, server_id, branch_id, till_id, status, payment_method, \
                         created_at, raw, srv_seq, origin, local_updated_at) \
                     VALUES('k' || ?1, 's' || ?1, 'b', 't', 'completed', 'cash', '', ?2, ?1, ?3, 0)",
                )?;
                for n in 1..=SALES {
                    // Half rung here, half brought by the feed.
                    put.execute(rusqlite::params![n, raw, if n % 2 == 0 { "local" } else { "server" }])?;
                }
            }
            write_row(tx, T_ORDER, "mine", &cash_sale("mine", 3000), Origin::Local, None)?;
            shadow(tx, T_ORDER, "mine", &cash_sale("mine", 3000), 7)?;
            tx.execute("UPDATE ledger_orders SET server_id=NULL WHERE okey='mine'", [])?;
            let t = std::time::Instant::now();
            assert_eq!(fold::settle_told(tx)?, (1, 0));
            let took = t.elapsed();
            let t = std::time::Instant::now();
            assert_eq!(fold::settle_told(tx)?, (0, 0));
            Ok((took, t.elapsed()))
        })
        .unwrap();
    println!("settle_told over {SALES} sales: {took:?}, again {again:?}");
    store
        .with_conn(|c| {
            for ty in [T_ORDER, T_CASH, T_REFUND, T_PAYOUT] {
                let plan: String = c.query_row(
                    &format!("EXPLAIN QUERY PLAN {}", fold::told_first_rows(ty)),
                    [],
                    |r| r.get(3),
                )?;
                assert!(plan.contains("(server_id=?)"), "{ty}: {plan}");
            }
            Ok(())
        })
        .unwrap();
    assert!(took.as_millis() < 250, "{took:?}");
}

/// One row that will not be put in place keeps none of the others waiting, and
/// the diagnostics say how many.
#[test]
fn the_repair_at_start_goes_on_past_a_row_that_fails() {
    let dir = std::env::temp_dir().join(format!("madar-aside-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("till.db").to_str().unwrap().to_string();
    let row = |key: &str| {
        json!({ "client_ref": key, "till_id": TILL, "amount": -5000, "kind": "pay_out",
                "note": "ice", "created_at": "2026-12-30T10:00:00Z" })
    };
    let store = Store::open(&path).unwrap();
    store
        .with_tx(|tx| {
            for (n, key) in ["pay-1", "pay-2", "pay-3"].into_iter().enumerate() {
                let mut there = row(key);
                there["id"] = json!(format!("server-{key}"));
                write_row(tx, T_CASH, key, &row(key), Origin::Local, None)?;
                shadow(tx, T_CASH, key, &there, 10 + n as i64)?;
            }
            tx.execute_batch(
                "CREATE TRIGGER broken BEFORE UPDATE ON ledger_cash WHEN OLD.ckey='pay-2'
                 BEGIN SELECT RAISE(ABORT, 'broken'); END;",
            )?;
            Ok(())
        })
        .unwrap();
    drop(store);
    let core = crate::MadarCore::new(crate::MadarConfig {
        db_path: path,
        ..crate::MadarConfig::from_env()
    })
    .unwrap();
    let named: Vec<Option<String>> = core
        .store
        .with_conn(|c| {
            let mut q = c.prepare("SELECT server_id FROM ledger_cash ORDER BY ckey")?;
            let rows = q.query_map([], |r| r.get(0))?.collect::<Result<_, _>>()?;
            Ok(rows)
        })
        .unwrap();
    assert_eq!(named, [Some("server-pay-1".into()), None, Some("server-pay-3".into())]);
    let said: Vec<String> = core.recent_logs().into_iter().map(|l| l.message).collect();
    assert!(said.iter().any(|m| m.contains("2 put in place, 1 left")), "{said:?}");
    drop(core);
    let _ = std::fs::remove_dir_all(&dir);
}
