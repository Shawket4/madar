//! Release D, A1: what the till shows after a close. The person who closes
//! decides: their own `teller` row key, else the branch's effective rule, else
//! `show`; an unknown value counts as absent.

use super::*;
use serde_json::json;

fn put(core: &MadarCore, ty: &str, id: &str, row: serde_json::Value) {
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                rusqlite::params![ty, id, testkit::BRANCH, row.to_string()],
            )?;
            Ok(())
        })
        .unwrap();
}

fn branch(core: &MadarCore, v: Option<serde_json::Value>) {
    let mut row = json!({ "id": testkit::BRANCH });
    if let Some(v) = v {
        row["till_close_report"] = v;
    }
    put(core, "branch_settings", testkit::BRANCH, row);
}

fn teller(core: &MadarCore, v: Option<serde_json::Value>) {
    let mut row = json!({ "id": testkit::TELLER });
    if let Some(v) = v {
        row["till_close_report"] = v;
    }
    put(core, "teller", testkit::TELLER, row);
}

#[tokio::test]
async fn till_close_report_follows_the_person_then_the_branch_then_show() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;

    // An old backend: no keys at all (and no rows): show.
    assert_eq!(core.till_close_report(), "show");
    branch(&core, None);
    teller(&core, None);
    assert_eq!(core.till_close_report(), "show");

    // The person's own value beats the branch's, both ways.
    branch(&core, Some(json!("show")));
    teller(&core, Some(json!("hide")));
    assert_eq!(core.till_close_report(), "hide");
    branch(&core, Some(json!("hide")));
    teller(&core, Some(json!("show")));
    assert_eq!(core.till_close_report(), "show");

    // Null on the person follows the branch.
    teller(&core, Some(json!(null)));
    assert_eq!(core.till_close_report(), "hide");
    branch(&core, Some(json!("show")));
    assert_eq!(core.till_close_report(), "show");

    // An unknown value counts as absent and falls through.
    branch(&core, Some(json!("hide")));
    teller(&core, Some(json!("blind")));
    assert_eq!(core.till_close_report(), "hide");
    branch(&core, Some(json!(7)));
    assert_eq!(core.till_close_report(), "show");
}

#[tokio::test]
async fn till_close_report_without_a_session_is_show() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    branch(&core, Some(json!("hide")));
    assert_eq!(core.till_close_report(), "hide");
    core.logout(false).unwrap();
    assert_eq!(core.till_close_report(), "show");
}
