//! A cashier fixes and cancels their own pay-out, against the REAL backend.
//!
//! ```sh
//! MADAR_OB_TESTS=payout_fix_backend tool/offline_b_backend.sh
//! ```
//!
//! The cashier has a teller's default rights, so no `till.cash_spot_check`: the
//! server keeps their open till's report from them and its list of cash
//! movements says what they may fix.

mod common;

use common::*;
use madar_core::payout_fix::{PayoutFields, PayoutStateView};
use madar_core::MadarCore;

/// A build the server holds to the figures guard (>= 0.7.11).
const BUILD: Option<&str> = Some("pos/0.31.0");

async fn payouts(core: &MadarCore, till: &str) -> Vec<PayoutStateView> {
    core.refresh_payout_fixes(till.to_string(), true).await;
    core.list_cash_movements()
        .await
        .expect("the list")
        .into_iter()
        .filter_map(|m| m.payout)
        .collect()
}

async fn settled(core: &MadarCore) {
    for _ in 0..30 {
        if core.sync_status().pending_outbox == 0 {
            return;
        }
        let _ = core.sync_now().await;
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    }
    panic!("the queue did not drain");
}

#[tokio::test]
#[ignore]
async fn a_cashier_with_default_rights_fixes_and_cancels_their_own_pay_out() {
    let fx = fixture(1).await;
    let (_, teller) = fx.tellers[0].clone();
    let db = temp_db("payout_fix");
    let core = signed_in_pin_as(&fx.base, &db, &teller, &fx.branch, "1234", BUILD).await;
    assert!(!core.can("till.cash_spot_check".into()), "default rights");
    core.open_till(10_000, None).await.expect("open");
    settled(&core).await;
    let till = core.current_till().unwrap().expect("a till").id;
    let expected = || async {
        // The device's own figure: what the drawer should hold.
        core.till_report().await.unwrap().expected_cash_minor
    };

    let taxi = core
        .record_pay_out(5_000, "taxi".into(), "expense".into(), None, None)
        .await
        .expect("pay out");
    settled(&core).await;
    assert_eq!(expected().await, 5_000);
    let listed = payouts(&core, &till).await;
    println!("listed: {listed:#?}");
    let first = listed.first().expect("the pay-out").clone();
    assert_eq!(first.offer, "ready", "their own, on their open till");
    assert!(first.can_fix_amount && first.can_fix_labels);

    // Wrong amount and note, in one Save.
    let want = PayoutFields {
        amount_minor: 1_500,
        note: "taxi home".into(),
        ..first.fields.clone()
    };
    let out = core
        .fix_payout(till.clone(), first.movement_id.clone(), first.fields, want)
        .await
        .expect("fix");
    assert!(out.done, "{out:?}");
    assert_eq!(expected().await, 8_500, "at once, on this device");
    let listed = payouts(&core, &till).await;
    let old = listed.iter().find(|p| p.fields.note == "taxi").unwrap();
    assert!(old.struck && old.edited && old.offer == "none", "{old:?}");
    let new = listed
        .iter()
        .find(|p| p.fields.note == "taxi home")
        .unwrap()
        .clone();
    assert_eq!(
        (new.offer.as_str(), new.fields.amount_minor),
        ("ready", 1_500)
    );

    // Cancelled: the history tells both, the cash is back.
    let out = core
        .cancel_payout(till.clone(), new.movement_id.clone(), "never went".into())
        .await
        .expect("cancel");
    assert!(out.done, "{out:?}");
    assert_eq!(expected().await, 10_000);
    let edits = core
        .payout_history(till.clone(), new.movement_id.clone())
        .await
        .expect("history");
    println!("history: {edits:#?}");
    assert_eq!(edits.len(), 2);
    assert_eq!(edits[0].edited_by_name, teller);
    assert_eq!(edits[1].cancelled.as_deref(), Some("Cancelled: never went"));

    // Again on the same row: the list was old, said in words.
    let again = core
        .cancel_payout(till.clone(), new.movement_id, "twice".into())
        .await
        .expect("an answer");
    assert!(
        !again.done && again.message.contains("already"),
        "{again:?}"
    );

    // The feed agrees with what this device folded, and so does the server.
    core.sync_now().await.expect("sync");
    assert_eq!(expected().await, 10_000);
    let net: i64 = fx
        .db
        .query_one(
            "SELECT COALESCE(sum(amount), 0)::bigint FROM till_cash_movements WHERE till_id = $1",
            &[&uuid::Uuid::parse_str(&till).unwrap()],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(net, 0);
    let paid: uuid::Uuid = uuid::Uuid::parse_str(&taxi.id).unwrap();
    let kept: i64 = fx
        .db
        .query_one(
            "SELECT count(*) FROM till_cash_movements WHERE client_ref = $1",
            &[&paid],
        )
        .await
        .unwrap()
        .get(0);
    assert_eq!(kept, 1, "nothing is deleted");
}
