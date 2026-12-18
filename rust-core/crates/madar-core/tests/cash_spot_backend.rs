//! Cash spot check (owner design 2026-09-16 evening, item 5): the REAL
//! `MadarCore` against the REAL backend.
//!
//! ```sh
//! MADAR_OB_TESTS=cash_spot_backend tool/offline_b_backend.sh
//! ```
//!
//! * a manager opens and prints the cash spot report OFFLINE; the look lands
//!   once (printed) when back online and the Z report lists it;
//! * a teller without the grant gets a manager's one-time PIN for one look; the
//!   server stores who unlocked it and records a verified approval;
//! * a teller on a 0.7.11 build unlocks the live figures ONLINE with a
//!   manager's PIN: the core carries the approval on `GET /tills/{id}/report`
//!   (`X-Madar-Approval`) and the look completes, exactly as it does offline;
//! * a teller without the grant closes BLIND with a short drawer; the till lands
//!   in the owner's review queue (reconciliation disagreed). The widened rule
//!   (owner 2026-09-19) rides along: no shift totals before the close, past
//!   orders untouched, and the finished report shown AND printed after it.

mod common;

use common::*;

async fn org_of(fx: &Fixture) -> uuid::Uuid {
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .query_one("SELECT org_id FROM branches WHERE id = $1", &[&branch])
        .await
        .unwrap()
        .get(0)
}

/// A branch manager at the fixture's branch with their own PIN.
async fn manager(fx: &Fixture, pin: &str) -> (uuid::Uuid, String) {
    let id = uuid::Uuid::new_v4();
    let name = format!("SPOT-mgr-{}", &id.simple().to_string()[..6]);
    let org = org_of(fx).await;
    let branch = uuid::Uuid::parse_str(&fx.branch).unwrap();
    fx.db
        .execute(
            "INSERT INTO users (id, org_id, name, role, pin_hash)
             VALUES ($1, $2, $3, 'branch_manager'::public.user_role, crypt($4, gen_salt('bf', 4)))",
            &[&id, &org, &name, &pin],
        )
        .await
        .unwrap();
    fx.db
        .execute(
            "INSERT INTO user_branch_assignments (user_id, branch_id) VALUES ($1, $2) ON CONFLICT DO NOTHING",
            &[&id, &branch],
        )
        .await
        .unwrap();
    (id, name)
}

async fn drain(core: &madar_core::MadarCore) {
    for _ in 0..40 {
        if core.sync_status().pending_outbox == 0 {
            break;
        }
        let _ = core.sync_now().await;
        tokio::time::sleep(std::time::Duration::from_secs(2)).await;
    }
    let left = core.list_outbox().unwrap_or_default();
    assert!(left.is_empty(), "everything landed: {left:?}");
}

#[tokio::test]
#[ignore]
async fn a_manager_views_and_prints_the_spot_report_offline_and_it_lands_once() {
    let fx = fixture(1).await;
    let (_, mgr) = manager(&fx, "864213").await;
    let proxy = Proxy::start(&fx.base).await;
    let db = temp_db("spot-mgr");
    {
        let core = signed_in_pin(&fx.base, &db, &mgr, &fx.branch, "864213").await;
        core.logout(false).ok();
    }
    let core = signed_in_pin(&proxy.base, &db, &mgr, &fx.branch, "864213").await;
    core.refresh_connectivity().await;
    core.refresh_catalog().await.expect("catalog");
    core.sync_full().await.expect("snapshot");
    assert!(
        core.till_figures_visible(),
        "managers hold till.cash_spot_check by default"
    );
    assert_eq!(core.cash_spot_access().outcome, "allow");

    let till_id = core
        .open_till(5_000, None)
        .await
        .expect("open")
        .till
        .expect("till")
        .id;
    let cash = method(&core, true).expect("cash");
    sell(&core, 1, &cash, 1_000_000).await;
    settle(&core, 60).await;

    proxy.offline();
    for _ in 0..3 {
        core.refresh_connectivity().await;
    }
    let view = core
        .cash_spot_view(None)
        .await
        .expect("live report offline");
    assert!(view.report.is_open);
    core.record_cash_spot_print(view.view_id.clone())
        .await
        .expect("print recorded offline");

    proxy.online();
    core.refresh_connectivity().await;
    drain(&core).await;

    let till = uuid::Uuid::parse_str(&till_id).unwrap();
    let rows = fx
        .db
        .query(
            "SELECT id, printed, approved_by FROM till_spot_views WHERE till_id = $1",
            &[&till],
        )
        .await
        .unwrap();
    assert_eq!(rows.len(), 1, "one look, landed once");
    assert!(rows[0].get::<_, bool>(1), "printed");
    assert!(rows[0].get::<_, Option<uuid::Uuid>>(2).is_none());
    let flags: i64 = fx
        .db
        .query_one(
            "SELECT COUNT(*) FROM authz_replay_flags WHERE op = 'SpotReportView'",
            &[],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(flags, 0, "a manager's look is not flagged");
    // The feed brings the till back with the check inside it: still one.
    let _ = core.sync_now().await;
    let report = core
        .till_report_for_checked(till_id.clone())
        .await
        .expect("report");
    assert_eq!(report.spot_views.len(), 1, "the Z report lists it once");
    assert!(report.spot_views[0].printed);
    assert!(!report.spot_views[0].queued);
}

#[tokio::test]
#[ignore]
async fn a_tellers_one_time_pin_unlocks_one_spot_report_look() {
    let fx = fixture(1).await;
    let (teller_id, teller) = fx.tellers[0].clone();
    let (mgr_id, mgr) = manager(&fx, "864211").await;
    let db = temp_db("spot-pin");
    {
        // The manager signs in once here, so the bundle carries their verifier.
        let core = signed_in_pin(&fx.base, &db, &mgr, &fx.branch, "864211").await;
        core.logout(false).ok();
    }
    let core = core_at(&fx.base, &db, &teller, &fx.branch).await;
    let till_id = core
        .open_till(5_000, None)
        .await
        .expect("open")
        .till
        .expect("till")
        .id;
    let cash = method(&core, true).expect("cash");
    sell(&core, 1, &cash, 1_000_000).await;
    settle(&core, 60).await;

    assert!(
        !core.till_figures_visible(),
        "a teller counts blind by default"
    );
    assert_eq!(core.cash_spot_access().outcome, "needs_approval");
    assert!(core.cash_spot_view(None).await.is_err());
    assert!(
        core.approve_cash_spot("1234".into()).is_err(),
        "the teller cannot unlock it"
    );
    let approval = core
        .approve_cash_spot("864211".into())
        .expect("the manager's PIN");
    assert_eq!(approval.approver_name, mgr);
    assert_eq!(
        core.current_session().expect("session").user_id,
        teller_id.to_string(),
        "the person did not change"
    );

    let view = core
        .cash_spot_view(Some(approval.clone()))
        .await
        .expect("unlocked look");
    assert!(
        core.cash_spot_view(Some(approval)).await.is_err(),
        "one look only"
    );
    drain(&core).await;

    let till = uuid::Uuid::parse_str(&till_id).unwrap();
    let row = fx
        .db
        .query_one(
            "SELECT id, viewed_by, approved_by, printed FROM till_spot_views WHERE till_id = $1",
            &[&till],
        )
        .await
        .unwrap();
    assert_eq!(row.get::<_, uuid::Uuid>(0).to_string(), view.view_id);
    assert_eq!(row.get::<_, uuid::Uuid>(1), teller_id);
    assert_eq!(row.get::<_, Option<uuid::Uuid>>(2), Some(mgr_id));
    assert!(!row.get::<_, bool>(3));
    let verified: bool = fx
        .db
        .query_one(
            "SELECT verified FROM approvals WHERE subject_user_id = $1 AND op = 'SpotReportView'",
            &[&teller_id],
        )
        .await
        .unwrap()
        .get(0);
    assert!(verified);
    let flags: i64 = fx
        .db
        .query_one(
            "SELECT COUNT(*) FROM authz_replay_flags WHERE author_id = $1 AND op = 'SpotReportView'",
            &[&teller_id],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(flags, 0, "a verified approval is not a flag");
}

#[tokio::test]
#[ignore]
async fn a_blind_close_without_the_grant_flags_its_discrepancy() {
    let fx = fixture(1).await;
    let (_, teller) = fx.tellers[0].clone();
    let db = temp_db("spot-blind");
    let core = core_at(&fx.base, &db, &teller, &fx.branch).await;
    let till_id = core
        .open_till(5_000, None)
        .await
        .expect("open")
        .till
        .expect("till")
        .id;
    let cash = method(&core, true).expect("cash");
    sell(&core, 1, &cash, 1_000_000).await;
    settle(&core, 60).await;

    assert!(!core.till_figures_visible());
    assert!(
        core.till_report_checked().await.is_err(),
        "no figures before the close"
    );
    let preview = core.close_till_preview_checked().await.expect("preview");
    assert!(preview.figures_hidden);
    assert_eq!(preview.expected_cash_minor, 0);
    assert!(preview
        .methods
        .iter()
        .all(|m| m.system_total_minor == 0 && m.order_count == 0));

    // Widened 2026-09-19: the SHIFT TOTALS go with the figures — and the past
    // orders do not (owner decision 3).
    let orders = core
        .list_till_orders()
        .await
        .expect("the sales are always listed");
    assert!(!orders.is_empty());
    assert!(
        orders.iter().all(|o| o.total_minor > 0),
        "each sale keeps its own total"
    );
    assert!(
        core.till_stats_checked(orders.clone()).is_err(),
        "no shift totals"
    );
    // Widened again 2026-09-19: the past-orders HEADER's aggregate is a till
    // money figure and goes through the same gate; the sales and their own
    // totals (asserted just above) are what decision 3 protects.
    assert!(
        core.till_stats(orders).sales_minor > 0,
        "the plain sum still exists in the core"
    );

    // What the drawer really holds, known only to the test.
    let expected = core
        .close_till_preview()
        .await
        .expect("truth")
        .expected_cash_minor;
    let counts = preview
        .methods
        .iter()
        .filter(|m| !m.is_cash)
        .map(|m| madar_core::till::ReconciliationInput {
            method: m.method.clone(),
            status: "counted".into(),
            declared_amount_minor: Some(0),
            note: None,
        })
        .collect();
    core.close_till(expected - 700, None, counts)
        .await
        .expect("blind close");
    // Owner decision 1: after the close the teller still gets the finished
    // report on screen AND on paper, with no grant and no PIN.
    let after = core
        .till_report_checked()
        .await
        .expect("the finished report after the close");
    assert!(!after.is_open);
    assert!(after.expected_cash_minor > 0, "it carries its figures");
    let paper = core.render_till_report(
        after.clone(),
        "Rue Zamalek".into(),
        "EGP".into(),
        32,
        madar_core::receipt::PrinterBrand::Epson,
        vec![],
    );
    assert!(!paper.is_empty(), "the finished report still prints");
    drain(&core).await;

    let till = uuid::Uuid::parse_str(&till_id).unwrap();
    let row = fx
        .db
        .query_one(
            "SELECT reconciliation_status, cash_discrepancy FROM tills WHERE id = $1",
            &[&till],
        )
        .await
        .unwrap();
    assert_eq!(
        row.get::<_, Option<String>>(0).as_deref(),
        Some("disagreed"),
        "in the review queue"
    );
    assert_eq!(row.get::<_, Option<i32>>(1), Some(-700));
}

/// The unlock works ONLINE exactly as it does offline (owner, 2026-09-19).
///
/// Since the server enforces the widened rule for `pos` builds >= 0.7.11, this
/// core reports that build. A blind teller is refused the live figures, a
/// manager's one-time PIN opens them, and the approval the core carries on
/// `GET /tills/{id}/report` is the same one the spot view is recorded with.
#[tokio::test]
#[ignore]
async fn a_new_build_carries_the_unlock_online_and_the_look_completes() {
    let fx = fixture(1).await;
    let (teller_id, teller) = fx.tellers[0].clone();
    let (mgr_id, mgr) = manager(&fx, "864215").await;
    let db = temp_db("spot-online");
    {
        // The manager signs in once here, so the bundle carries their verifier.
        let core =
            signed_in_pin_as(&fx.base, &db, &mgr, &fx.branch, "864215", Some("0.7.11")).await;
        core.logout(false).ok();
    }
    let core = signed_in_pin_as(&fx.base, &db, &teller, &fx.branch, "1234", Some("0.7.11")).await;
    core.refresh_connectivity().await;
    core.refresh_catalog().await.expect("catalog");
    core.sync_full().await.expect("snapshot");
    assert!(core.sync_status().online, "this one runs ONLINE");

    let till_id = core
        .open_till(5_000, None)
        .await
        .expect("open")
        .till
        .expect("till")
        .id;
    let cash = method(&core, true).expect("cash");
    sell(&core, 1, &cash, 1_000_000).await;
    settle(&core, 60).await;

    assert!(
        !core.till_figures_visible(),
        "a teller counts blind by default"
    );
    assert!(
        core.cash_spot_view(None).await.is_err(),
        "no grant, no PIN, no figures"
    );
    assert!(
        core.till_report_checked().await.is_err(),
        "and no live report"
    );

    let approval = core
        .approve_cash_spot("864215".into())
        .expect("the manager's PIN");
    let view = core
        .cash_spot_view(Some(approval))
        .await
        .expect("the unlocked look, online");
    assert!(view.report.is_open, "the LIVE report");
    assert!(view.expected_cash_minor > 0, "with its figures");
    core.record_cash_spot_print(view.view_id.clone())
        .await
        .expect("and it prints");
    drain(&core).await;

    let till = uuid::Uuid::parse_str(&till_id).unwrap();
    let row = fx
        .db
        .query_one(
            "SELECT viewed_by, approved_by, printed FROM till_spot_views WHERE till_id = $1",
            &[&till],
        )
        .await
        .unwrap();
    assert_eq!(
        row.get::<_, uuid::Uuid>(0),
        teller_id,
        "the person did not change"
    );
    assert_eq!(
        row.get::<_, Option<uuid::Uuid>>(1),
        Some(mgr_id),
        "whose PIN opened it"
    );
    assert!(row.get::<_, bool>(2), "printed");

    // The approval the core carried is a verified one, not a flag.
    let verified: bool = fx
        .db
        .query_one(
            "SELECT bool_and(verified) FROM approvals WHERE subject_user_id = $1 AND approver_user_id = $2",
            &[&teller_id, &mgr_id],
        )
        .await
        .unwrap()
        .get(0);
    assert!(verified);
}
