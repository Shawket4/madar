//! Release D live till checks: the REAL `MadarCore` against the REAL backend.
//!
//! Ignored by `cargo test`. Run through `tool/till_live_checks.sh`, or:
//!
//! ```sh
//! MADAR_OB_TESTS=outbox_pump_backend tool/offline_b_backend.sh
//! ```
//!
//! What it proves:
//! 1. A customer edit made on the till from a plain `std::thread` (no tokio
//!    runtime, the way an FRB `#[frb(sync)]` call runs) reaches the server on its
//!    own: the test never sells, syncs or drains; it only waits and reads the
//!    server's database.
//! 2. A till-open sync that failed (the link was down when the till opened) is
//!    answered by a later good pull: the strip the Flutter app reads
//!    (`sync_on_till_open_status`) goes from `stale` to `done` by itself.

mod common;

use std::time::{Duration, Instant};

use common::*;

async fn server_name(fx: &Fixture, id: uuid::Uuid) -> Option<String> {
    fx.db
        .query_opt("SELECT name FROM customers WHERE id = $1", &[&id])
        .await
        .unwrap()
        .map(|r| r.get(0))
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_customer_edit_from_a_plain_thread_flushes_on_its_own() {
    let fx = fixture(1).await;
    let teller = fx.tellers[0].1.clone();
    // Editing a customer is a manager capability (`customers.edit`): the person at the till is one.
    fx.db
        .execute(
            "UPDATE users SET role = 'branch_manager'::public.user_role WHERE id = $1",
            &[&fx.tellers[0].0],
        )
        .await
        .unwrap();
    fx.db
        .execute(
            "INSERT INTO user_branch_assignments (user_id, branch_id) VALUES ($1, $2) ON CONFLICT DO NOTHING",
            &[&fx.tellers[0].0, &uuid::Uuid::parse_str(&fx.branch).unwrap()],
        )
        .await
        .unwrap();
    let tag = uuid::Uuid::new_v4().simple().to_string()[..6].to_string();
    let db = temp_db("pump_edit");
    let core = core_at(&fx.base, &db, &teller, &fx.branch).await;
    // Whatever the sign-in queued is drained before the clock starts, so the
    // only thing left to send is the edit.
    let quiet = Instant::now() + Duration::from_secs(20);
    while core.pending_outbox_count().unwrap() != 0 {
        assert!(Instant::now() < quiet, "outbox did not quiet after sign-in");
        tokio::time::sleep(Duration::from_millis(250)).await;
    }

    // The till's Customers profile: add, then edit, on a thread with no runtime.
    let (c, name) = (core.clone(), format!("PUMP-create-{tag}"));
    let created = std::thread::spawn(move || {
        assert!(
            tokio::runtime::Handle::try_current().is_err(),
            "this thread has no tokio runtime"
        );
        c.create_customer(name, None).expect("create on the till")
    })
    .join()
    .unwrap();
    let id = uuid::Uuid::parse_str(&created.id).unwrap();

    // Created customer reaches the server by itself.
    let t0 = Instant::now();
    let renamed = format!("PUMP-edit-{tag}");
    let (c, cid, newname) = (core.clone(), created.id.clone(), renamed.clone());
    let edit_started = std::thread::spawn(move || {
        assert!(tokio::runtime::Handle::try_current().is_err());
        c.update_customer(cid, Some(newname), None)
            .expect("edit on the till");
        Instant::now()
    })
    .join()
    .unwrap();

    // Do nothing but wait and read the server (no sync, no drain, no sale).
    let deadline = edit_started + Duration::from_secs(15);
    let landed_ms = loop {
        if server_name(&fx, id).await.as_deref() == Some(renamed.as_str()) {
            break edit_started.elapsed().as_millis();
        }
        assert!(
            Instant::now() < deadline,
            "the edit never reached the server in 15 s (queued: {}, server name: {:?})",
            core.pending_outbox_count().unwrap(),
            server_name(&fx, id).await
        );
        tokio::time::sleep(Duration::from_millis(250)).await;
    };
    // The queue empties by itself too (the ack lands after the server write).
    let empty = Instant::now() + Duration::from_secs(10);
    while core.pending_outbox_count().unwrap() != 0 {
        assert!(
            Instant::now() < empty,
            "outbox still holds an op after the edit landed"
        );
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    eprintln!(
        "CHECK1 PASS: edit -> server in {landed_ms} ms; outbox empty {} ms after the edit (create+edit total {} ms)",
        edit_started.elapsed().as_millis(),
        t0.elapsed().as_millis()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
#[ignore]
async fn a_failed_till_open_sync_clears_after_a_later_good_pull() {
    let fx = fixture(1).await;
    let teller = fx.tellers[0].1.clone();
    let proxy = Proxy::start(&fx.base).await;
    let db = temp_db("pump_tillopen");
    let core = core_at(&proxy.base, &db, &teller, &fx.branch).await;

    // The link is down when the till opens: the open is kept, and the sync it
    // starts fails.
    proxy.offline();
    core.open_till(10_000, None).await.expect("open offline");
    let t0 = Instant::now();
    let stale = loop {
        let v = core.sync_on_till_open_status();
        if v.state == "stale" {
            break v;
        }
        assert!(
            t0.elapsed() < Duration::from_secs(30),
            "the till-open sync never went stale: {v:?}"
        );
        tokio::time::sleep(Duration::from_millis(250)).await;
    };
    eprintln!(
        "stale after {} ms: state={} reason={:?} pending_outbox={}",
        t0.elapsed().as_millis(),
        stale.state,
        stale.stale_reason,
        stale.pending_outbox
    );
    assert!(stale.stale_reason.is_some(), "stale says why: {stale:?}");

    // The link comes back; a later good pull happens (the sync a teller or the
    // 60 s timer would run). Then the strip must clear on its own.
    proxy.online();
    let back = Instant::now();
    let mut last_kick = Instant::now() - Duration::from_secs(10);
    let cleared = loop {
        if last_kick.elapsed() > Duration::from_secs(3) {
            let _ = core.sync_now().await;
            last_kick = Instant::now();
        }
        let v = core.sync_on_till_open_status();
        if v.state == "done" {
            break v;
        }
        assert!(
            back.elapsed() < Duration::from_secs(30),
            "the strip never cleared after a good pull: {v:?}"
        );
        tokio::time::sleep(Duration::from_millis(250)).await;
    };
    assert_eq!(cleared.stale_reason, None, "{cleared:?}");
    eprintln!(
        "CHECK2 PASS: stale (offline) -> done {} ms after the link returned; reason cleared",
        back.elapsed().as_millis()
    );
}
