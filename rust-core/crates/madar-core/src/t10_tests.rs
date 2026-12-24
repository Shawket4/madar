//! Till core leftovers (sweep T10, 2026-12-12): TILL-U1 (the cart empties
//! inside the sale's transaction), CORE-U6 (a resume lands whole), SYNC-U1
//! (a wall-clock change between enqueue and drain), SYNC-U4 (a protected
//! row heals once its op is gone), SYNC-U5 (a fold error never starves the
//! drain), CORE-U5 (a stale catalog build is never cached), CORE-U8 (the
//! remote dump does not hold the store).

use std::sync::Arc;

use madar_time::ext::*;

use crate::testkit::{self, Stub, StubResponse};
use crate::{cart, held, menu, store, MadarCore};

const CASH: &str = "00000000-0000-0000-0000-0000000000e1";

fn seed_methods(core: &MadarCore) {
    core.store
        .kv_put(
            menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"##,
        )
        .unwrap();
}

fn cash(tendered: i64) -> crate::checkout::CheckoutInput {
    crate::checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: CASH.into(),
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
    }
}

fn queued_sales(core: &MadarCore) -> i64 {
    core.store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT COUNT(*) FROM outbox WHERE op_type='create_order'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap()
}

// ── TILL-U1 ──────────────────────────────────────────────────────────────────

/// The sale, its queued op and the emptied cart are one write. A cart that
/// cannot be emptied (a fault, a kill) used to leave a rung sale behind a
/// "failed" Charge with its cart still full, and the next tap rang it twice.
#[tokio::test]
async fn a_cart_that_cannot_be_emptied_leaves_no_sale_behind() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    core.open_till(10_000, None).await.unwrap();
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        1_000,
    )
    .unwrap();
    // The fault lands on the very last write of the charge: emptying the lines.
    core.store
        .with_conn(|c| {
            c.execute_batch(&format!(
                "CREATE TRIGGER t10_refuse_empty_cart BEFORE UPDATE ON kv \
                 WHEN NEW.k = '{}' AND NEW.v = '[]' BEGIN SELECT RAISE(ABORT, 'injected'); END;",
                cart::K_CART
            ))?;
            Ok(())
        })
        .unwrap();
    assert!(
        core.checkout(None, cash(1_000)).await.is_err(),
        "the charge did not complete"
    );
    assert_eq!(
        queued_sales(&core),
        0,
        "no sale was queued behind a failed charge"
    );
    assert!(
        core.list_till_orders().await.unwrap().is_empty(),
        "and none is on the till"
    );
    assert_eq!(
        cart::lines(&core.store, None).unwrap().len(),
        1,
        "the cart is still in hand"
    );

    // The fault clears; the next Charge is the first sale, not the second.
    core.store
        .with_conn(|c| {
            c.execute_batch("DROP TRIGGER t10_refuse_empty_cart;")?;
            Ok(())
        })
        .unwrap();
    let receipt = core.checkout(None, cash(1_000)).await.unwrap();
    assert!(receipt.queued_offline);
    assert_eq!(queued_sales(&core), 1);
    assert_eq!(core.list_till_orders().await.unwrap().len(), 1);
    assert!(
        cart::lines(&core.store, None).unwrap().is_empty(),
        "the cart is spent with the sale"
    );
}

// ── CORE-U6 ──────────────────────────────────────────────────────────────────

/// A resume is the claim, the cart and its meta: three writes. Cut short
/// after the claim (power, a kill, a full disk), the order was "resumed here,
/// in no cart", and the next boot's repair discarded the customer's parked,
/// unpaid order. Now the three land together or not at all.
#[tokio::test]
async fn a_resume_cut_short_leaves_the_order_parked() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        6_500,
    )
    .unwrap();
    core.hold_cart(None, "Window".into(), None, None).unwrap();
    let id = held::load_held(&core.store).unwrap()[0].id.clone();
    // The cut lands on filling the cart, after the claim.
    core.store
        .with_conn(|c| {
            for when in ["INSERT", "UPDATE"] {
                c.execute_batch(&format!(
                    "CREATE TRIGGER t10_cut_{when} BEFORE {when} ON kv \
                     WHEN NEW.k = '{}' AND NEW.v <> '[]' BEGIN SELECT RAISE(ABORT, 'power cut'); END;",
                    cart::K_CART
                ))?;
            }
            Ok(())
        })
        .unwrap();
    assert!(core.switch_to_draft(None, id.clone(), None, None).is_err());
    core.store
        .with_conn(|c| {
            c.execute_batch("DROP TRIGGER t10_cut_INSERT; DROP TRIGGER t10_cut_UPDATE;")?;
            Ok(())
        })
        .unwrap();
    // The next look at the strip runs the boot repair.
    let strip: Vec<String> = core
        .list_drafts()
        .unwrap()
        .into_iter()
        .map(|d| d.name)
        .collect();
    assert_eq!(
        strip,
        vec!["Window".to_string()],
        "still parked, not discarded"
    );
    assert_eq!(held::get(&core.store, &id).unwrap().unwrap().status, "held");
    // And it resumes whole once nothing is in the way.
    let view = core.switch_to_draft(None, id.clone(), None, None).unwrap();
    assert_eq!(view.lines.len(), 1);
    assert_eq!(
        cart::draft_in_hand(&core.store, None).as_deref(),
        Some(id.as_str())
    );
    assert_eq!(
        held::get(&core.store, &id).unwrap().unwrap().status,
        "resumed"
    );
}

// ── SYNC-U5 ──────────────────────────────────────────────────────────────────

fn stub_till_server(
) -> impl Fn(&testkit::SeenRequest) -> Option<StubResponse> + Send + Sync + 'static {
    |r| {
        if r.path.starts_with("/sync/replay") {
            let body = r.json();
            return Some(match body["op"].as_str().unwrap_or("") {
                "open_till" => StubResponse::json(
                    201,
                    serde_json::json!({
                    "id": body["request"]["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
                    "teller_name": "Sara", "status": "open", "opening_cash": body["request"]["opening_cash"],
                    "opened_at": body["request"]["opened_at"], "opening_cash_was_edited": false,
                    "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0}),
                ),
                "create_order" => {
                    let req = &body["request"];
                    StubResponse::json(
                        201,
                        serde_json::json!({
                        "id": uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, req["idempotency_key"].as_str().unwrap().as_bytes()),
                        "idempotency_key": req["idempotency_key"],
                        "branch_id": req["branch_id"], "till_id": req["till_id"], "shift_id": req["till_id"],
                        "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": req["order_ref"],
                        "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
                        "payment_legs": [], "subtotal": req["subtotal"], "tax_amount": req["tax_amount"],
                        "total_amount": req["total_amount"], "discount_amount": 0, "discount_value": 0, "delivery_fee": 0,
                        "created_at": req["created_at"], "items": []}),
                    )
                }
                _ => StubResponse::json(200, serde_json::json!({"id": uuid::Uuid::new_v4()})),
            });
        }
        if r.path.starts_with("/sync/pull") {
            return Some(StubResponse::text(
                200,
                r#"{"full":true,"next":5,"has_more":false,"server_time":"2026-09-14T10:00:00Z","types":[],"data":{}}"#,
            ));
        }
        None
    }
}

fn sends_of(stub: &Stub, op: &str) -> usize {
    stub.requests("/sync/replay")
        .iter()
        .filter(|r| r.json()["op"] == op)
        .count()
}

/// The server took the sale, but folding its answer into the local row
/// fails every time (a body this build cannot store). The drain used to stop
/// with the op in flight, re-send it on every pass and never reach what was
/// queued behind it. Now the op is acked (the server has it), the failure is
/// logged, and the drain carries on.
#[tokio::test]
async fn a_fold_that_always_fails_never_starves_the_drain() {
    let stub = Stub::start(stub_till_server()).await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_methods(&core);
    core.set_online(true);
    core.open_till(1_000, None).await.unwrap();
    let _ = core.drain_outbox().await;
    core.store
        .with_conn(|c| {
            c.execute_batch(
                "CREATE TRIGGER t10_fold_fails BEFORE UPDATE ON ledger_orders \
                 WHEN NEW.server_id IS NOT NULL BEGIN SELECT RAISE(ABORT, 'cannot store this answer'); END;",
            )?;
            Ok(())
        })
        .unwrap();
    core.cart_add(None, uuid::Uuid::new_v4().to_string(), "Latte".into(), 700)
        .unwrap();
    core.checkout(None, cash(700)).await.unwrap();
    core.record_cash_movement(-500, "milk".into(), Some("pay_out".into()), None)
        .await
        .unwrap();
    let _ = core.drain_outbox().await;
    let _ = core.drain_outbox().await;
    assert_eq!(
        sends_of(&stub, "create_order"),
        1,
        "sent once, not on every pass"
    );
    assert_eq!(
        sends_of(&stub, "cash_movement"),
        1,
        "what was queued behind it went"
    );
    let s = core.sync_status();
    assert_eq!((s.pending_outbox, s.dead_outbox), (0, 0), "{s:?}");
    let inflight: i64 = core
        .store
        .with_conn(|c| {
            Ok(c.query_row(
                "SELECT COUNT(*) FROM outbox WHERE status='inflight'",
                [],
                |r| r.get(0),
            )?)
        })
        .unwrap();
    assert_eq!(inflight, 0);
    assert_eq!(
        core.list_till_orders().await.unwrap().len(),
        1,
        "the sale stays on the till"
    );
}

// ── SYNC-U1 ──────────────────────────────────────────────────────────────────

const HOUR_MS: i64 = 3_600_000;

fn now_ms() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_millis()
}

fn ms_text(ms: i64) -> String {
    madar_time::OffsetDateTime::from_unix_timestamp_nanos(i128::from(ms) * 1_000_000)
        .unwrap()
        .rfc3339()
}

/// One queued op as a row looks after enqueue: stamped `stamp_ms` under
/// skew `offset_ms`, its clocks read `wall_ms` / `boot_ms` (None: an older
/// build's row, which recorded neither).
fn queued(
    core: &MadarCore,
    stamp_ms: i64,
    offset_ms: i64,
    clocks: Option<(i64, i64)>,
) -> store::OutboxItem {
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "op".into(),
            op_type: "cash_movement".into(),
            idempotency_key: "op".into(),
            payload: "{}".into(),
            event_at: ms_text(stamp_ms),
            clock_offset_ms: Some(offset_ms),
            ..Default::default()
        })
        .unwrap();
    let (wall, boot) = clocks.map_or((None, None), |(w, b)| (Some(w), Some(b)));
    core.store
        .with_conn(|c| {
            c.execute(
                "UPDATE outbox SET enq_wall_ms=?1, enq_boot_ms=?2 WHERE id='op'",
                rusqlite::params![wall, boot],
            )?;
            Ok(())
        })
        .unwrap();
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|i| i.id == "op")
        .unwrap()
}

/// Offline, the device clock was set two hours AHEAD (the skew it knew
/// stayed 0) and fixed again before the drain: the op was stamped two hours
/// in the server's future and the server refused it (dead). The boot clock
/// saw the wall clock move, so the stamp comes back by those two hours.
#[tokio::test]
async fn a_clock_set_ahead_then_fixed_does_not_date_queued_ops_in_the_future() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let (wall, boot) = (now_ms(), crate::dawam::boot_ms());
    // A minute ago on the boot clock, the wall clock read two hours ahead.
    let item = queued(
        &core,
        wall + 2 * HOUR_MS - 60_000,
        0,
        Some((wall + 2 * HOUR_MS - 60_000, boot - 60_000)),
    );
    let delta = core.rebase_delta_ms(&item);
    assert!(
        (delta + 2 * HOUR_MS).abs() < 5_000,
        "pulled back by the two hours: {delta}"
    );
}

/// The device clock was two hours fast and the till KNEW (skew −2 h), then
/// the OS fixed the clock while offline. The op was stamped right; the old
/// rule added the change of skew (+2 h) and dated it in the future.
#[tokio::test]
async fn a_clock_fixed_while_offline_leaves_a_right_stamp_right() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let (wall, boot) = (now_ms(), crate::dawam::boot_ms());
    let item = queued(
        &core,
        wall - 60_000,
        -2 * HOUR_MS,
        Some((wall + 2 * HOUR_MS - 60_000, boot - 60_000)),
    );
    // The fresh skew after the fix: 0.
    let delta = core.rebase_delta_ms(&item);
    assert!(delta.abs() < 5_000, "already right: {delta}");
}

/// The clock was set BACK while offline and fixed later: the op is moved
/// forward by the change, but only when the boot clock proves no reboot came
/// between (a reboot reads as a forward move at least as large as the uptime
/// at enqueue). Otherwise today's rule stands.
#[tokio::test]
async fn a_clock_set_back_moves_forward_only_when_no_reboot_can_explain_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let (wall, boot) = (now_ms(), crate::dawam::boot_ms());
    if boot < 3 * HOUR_MS {
        return; // this machine booted too recently to stage a long uptime
    }
    let item = queued(
        &core,
        wall - 2 * HOUR_MS - 60_000,
        0,
        Some((wall - 2 * HOUR_MS - 60_000, boot - 60_000)),
    );
    let delta = core.rebase_delta_ms(&item);
    assert!(
        (delta - 2 * HOUR_MS).abs() < 5_000,
        "moved forward by the two hours: {delta}"
    );
}

/// The same rule with the clocks given: a reboot reads as the wall clock
/// moving FORWARD by at least the uptime at enqueue, so such a move is left to
/// today's rule; a smaller one, or any backward one, is the clock changed.
#[tokio::test]
async fn the_wall_clock_change_is_told_from_a_reboot() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let w = now_ms();
    let enq_wall = w - 2 * HOUR_MS;
    // Queued five minutes after a boot, stamped on a right clock.
    let early = queued(&core, enq_wall, 0, Some((enq_wall, 5 * 60_000)));
    // Rebooted since, up a minute now: no shared origin.
    assert_eq!(crate::rebase_delta(0, &early, w, 60_000), 0);
    // Rebooted since, up twenty minutes: reads as a forward move of 1 h 45.
    assert_eq!(
        crate::rebase_delta(0, &early, w, 20 * 60_000),
        0,
        "a reboot explains it"
    );
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox", [])?))
        .unwrap();
    // Queued ten hours into the boot, the clock then two hours BEHIND.
    let late = queued(
        &core,
        enq_wall - 2 * HOUR_MS,
        0,
        Some((enq_wall - 2 * HOUR_MS, 10 * HOUR_MS)),
    );
    let delta = crate::rebase_delta(0, &late, w, 12 * HOUR_MS);
    assert_eq!(
        delta,
        2 * HOUR_MS,
        "no reboot can explain it: the clock was set back"
    );
    // A second of drift between the two clocks is noise.
    core.store
        .with_conn(|c| Ok(c.execute("DELETE FROM outbox", [])?))
        .unwrap();
    let steady = queued(&core, enq_wall, 0, Some((enq_wall, 10 * HOUR_MS)));
    let drift = crate::rebase_delta(0, &steady, w + 1_000, 12 * HOUR_MS);
    assert_eq!(drift, 0, "{drift}");
}

/// Whatever the clocks did, a queued op is never sent stamped later than the
/// moment it is sent (an older build's row, with no clock record, included).
#[tokio::test]
async fn a_queued_op_is_never_stamped_after_it_is_sent() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let wall = now_ms();
    let item = queued(&core, wall + 3 * HOUR_MS, 0, None);
    let delta = core.rebase_delta_ms(&item);
    assert!(
        (wall + 3 * HOUR_MS + delta - now_ms()).abs() < 5_000,
        "capped at now: {delta}"
    );
}

// ── CORE-U5 ──────────────────────────────────────────────────────────────────

fn seed_menu(core: &MadarCore, name: &str) {
    core.store
        .kv_put(
            menu::K_MENU_ITEMS,
            &serde_json::json!([{ "id": "00000000-0000-0000-0000-00000000c0f1", "org_id": testkit::ORG, "name": name,
                "name_translations": {}, "description_translations": {}, "base_price": 5_000, "is_active": true,
                "sizes": [], "addon_slots": [], "allowed_addon_ids": [], "optional_fields": [], "recipes": [] }])
            .to_string(),
        )
        .unwrap();
}

fn menu_names(core: &MadarCore) -> Vec<String> {
    core.list_menu_items()
        .unwrap()
        .into_iter()
        .map(|i| i.name)
        .collect()
}

/// A pull rewrote the menu and dropped the cache while a read was building
/// its snapshot; the read then stored its (old) build, and the till sold
/// from the old menu until the next feed change.
#[tokio::test]
async fn a_menu_change_during_a_catalog_build_is_not_lost() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_menu(&core, "Latte");
    core.invalidate_catalog_cache();
    *core.catalog_build_hook.lock().unwrap() = Some(Box::new(|c: &MadarCore| {
        seed_menu(c, "Flat white");
        c.invalidate_catalog_cache();
    }));
    assert_eq!(
        menu_names(&core),
        vec!["Latte".to_string()],
        "the read in flight saw the old menu"
    );
    assert_eq!(
        menu_names(&core),
        vec!["Flat white".to_string()],
        "the next read sees the new one"
    );
}

// ── CORE-U8 ──────────────────────────────────────────────────────────────────

/// The remote dump copied the whole store with its connection held: every
/// core call (a sale included) waited for the copy. Staging it no longer
/// needs the store's connection at all.
#[test]
fn staging_the_dump_does_not_hold_the_store() {
    let dir = std::env::temp_dir().join(format!("madar-t10-diag-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("madar.db");
    let s = Arc::new(store::Store::open(db.to_str().unwrap()).unwrap());
    s.kv_put("a", "kept in the dump").unwrap();
    let staged = dir.join("staged");
    let (tx, rx) = std::sync::mpsc::channel();
    // The till is mid-write for the whole of the staging.
    let finished = s.while_quiet(|| {
        let (s2, dir2, staged2) = (s.clone(), dir.clone(), staged.clone());
        std::thread::spawn(move || {
            let _ = tx.send(crate::diag::stage_store(&s2, &dir2, &staged2).is_ok());
        });
        rx.recv_timeout(std::time::Duration::from_secs(10))
    });
    assert_eq!(finished, Ok(true), "staged while the store was busy");
    let copy = rusqlite::Connection::open(staged.join("madar.db")).unwrap();
    let v: String = copy
        .query_row("SELECT v FROM kv WHERE k='a'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(v, "kept in the dump");
    let _ = std::fs::remove_dir_all(&dir);
}

/// Send to kitchen is one write too: cut short before the cart was emptied, it
/// left the order queued with its items still in hand, and the next press made
/// a second order (or put the round on the bill twice).
#[tokio::test]
async fn a_send_to_the_kitchen_cut_short_and_pressed_again_is_one_order() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let latte = |price| {
        core.cart_add(
            None,
            uuid::Uuid::new_v4().to_string(),
            "Latte".into(),
            price,
        )
        .unwrap()
    };
    let cut = |on: bool| {
        let sql = if on {
            format!(
                "CREATE TRIGGER cut BEFORE UPDATE ON kv WHEN NEW.k = '{}' AND NEW.v = '[]' \
                 BEGIN SELECT RAISE(ABORT, 'injected'); END;",
                cart::K_CART
            )
        } else {
            "DROP TRIGGER cut;".into()
        };
        core.store
            .with_conn(|c| Ok(c.execute_batch(&sql)?))
            .unwrap();
    };
    let fire = || core.fire_ticket(None, Some("Table 3".into()), None, None, None, None);
    latte(5_000);
    cut(true);
    assert!(fire().await.is_err());
    assert_eq!(core.store.pending_count().unwrap(), 0, "nothing was sent");
    cut(false);
    let bill = fire().await.unwrap().ticket_id;

    latte(7_000);
    cut(true);
    assert!(core.add_ticket_round(None, bill.clone()).await.is_err());
    cut(false);
    core.add_ticket_round(None, bill).await.unwrap();
    let bills = core.list_open_tickets().await.unwrap();
    assert_eq!(bills.len(), 1);
    assert_eq!(bills[0].subtotal_minor, 12_000, "50.00, then 70.00 once");
}
