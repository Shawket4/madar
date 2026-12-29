//! How long a table is taken, on the till (phase B3): the shared rule over the
//! floor mirror and the bills, "Staying longer" offline, and who sits where.

use madar_time::ext::*;
use madar_time::{Duration, OffsetDateTime};
use serde_json::{json, Value};

use crate::held::{self, FloorTableStateView};
use crate::testkit;
use crate::MadarCore;

pub(crate) const T2: &str = "00000000-0000-0000-0000-00000000a002";
pub(crate) const T4: &str = "00000000-0000-0000-0000-00000000a004";
pub(crate) const T5: &str = "00000000-0000-0000-0000-00000000a005";
pub(crate) const NADINE: &str = "00000000-0000-0000-0000-0000000000c1";
pub(crate) const OMAR: &str = "00000000-0000-0000-0000-0000000000c2";
const PARTY: &str = "00000000-0000-0000-0000-0000000000d1";

pub(crate) fn put(core: &MadarCore, ty: &str, v: &Value) {
    core.store
        .with_conn(|c| {
            c.execute(
                "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                rusqlite::params![ty, v["id"].as_str().unwrap(), testkit::BRANCH, v.to_string()],
            )?;
            Ok(())
        })
        .unwrap();
}

pub(crate) fn booking(id: &str, name: &str, starts: OffsetDateTime, tables: &[&str], status: &str) -> Value {
    json!({
        "id": id, "branch_id": testkit::BRANCH, "status": status, "party_size": 2,
        "starts_at": starts.rfc3339(), "ends_at": (starts + Duration::minutes(90)).rfc3339(),
        "held_from": (starts - Duration::minutes(15)).rfc3339(),
        "guest_name": name, "guest_phone": "01001234567", "notes": null,
        "created_at": starts.rfc3339(), "updated_at": starts.rfc3339(), "locale": "en",
        "needs_table": tables.is_empty(), "phone_verified": true, "source": "host",
        "table_ids": tables, "table_labels": tables
    })
}

/// A table as the feed sends it; `seated` = minutes ago.
pub(crate) fn table(core: &MadarCore, id: &str, label: &str, seated: Option<i64>, more: Value) -> Value {
    let mut t = json!({ "id": id, "label": label, "seats": 4, "status": "free" });
    if let Some(m) = seated {
        t["status"] = json!("seated");
        t["seated_at"] = json!((core.corrected_now() - Duration::minutes(m)).rfc3339());
        t["party_id"] = json!(PARTY);
    }
    for (k, v) in more.as_object().cloned().unwrap_or_default() {
        t[k] = v;
    }
    t
}

pub(crate) fn floor(core: &MadarCore, tables: &[Value]) {
    held::save_floor(&core.store, "[]", &json!(tables).to_string()).unwrap();
}

pub(crate) fn view(core: &MadarCore, id: &str) -> FloorTableStateView {
    let f = core.floor_layout().unwrap();
    f.tables.into_iter().find(|t| t.id == id).unwrap()
}

pub(crate) async fn core() -> std::sync::Arc<MadarCore> {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, &testkit::morning_zone())
        .unwrap();
    core
}

fn minutes_from_now(core: &MadarCore, at: &str) -> i64 {
    let at = crate::time_compat::api_instant(at).unwrap();
    // Rounded: the clock runs while the test does.
    ((at - core.corrected_now()).as_seconds_f64() / 60.0).round() as i64
}

fn stays(core: &MadarCore) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == "set_table_stay")
        .map(|i| serde_json::from_str(&i.payload).unwrap())
        .collect()
}

/// The pinned cases, from a table as this till holds it.
#[test]
fn the_shared_vectors_hold_on_a_table_row() {
    let file: Value = serde_json::from_str(madar_stay::vectors::STAY).unwrap();
    let text = |ms: &Value| {
        ms.as_i64()
            .and_then(madar_time::wire::from_unix_millis)
            .map(|t| t.rfc3339())
    };
    let mut n = 0;
    for c in file["outlook"].as_array().unwrap() {
        let t = &c["table"];
        let status = match t["state"].as_str().unwrap() {
            "seated" => "seated",
            "needs_clearing" => "dirty",
            _ => "free",
        };
        let wire: held::TableWire = serde_json::from_value(json!({
            "id": T4, "label": "T4", "status": status, "seated_at": text(&t["seated_at"]),
            "staff_end_at": text(&t["staff_end_at"]), "staff_end_set_at": text(&t["staff_end_set_at"]),
        }))
        .unwrap();
        let last = text(&t["last_order_at"]);
        let rules = serde_json::from_value(c["rules"].clone()).unwrap();
        let now = c["now"].as_i64().unwrap();
        let got = madar_stay::outlook(&crate::stay::table_now(&wire, last.as_deref()), &rules, now);
        assert_eq!(json!(got), c["expected"], "{}", c["name"]);
        n += 1;
    }
    assert!(n >= 31);
}

#[tokio::test]
async fn a_table_says_until_when_and_how_far_over() {
    let core = core().await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", Some(30), json!({})),
            table(&core, T5, "T5", Some(100), json!({})),
            table(&core, T2, "T2", None, json!({})),
        ],
    );
    let t = view(&core, T4);
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 60);
    assert_eq!(
        (t.over_by_minutes, t.over_by, t.needed_by),
        (None, None, None)
    );
    let t = view(&core, T5);
    assert_eq!(t.over_by_minutes, Some(10));
    assert_eq!(t.over_by.as_deref(), Some("Over by 10 min"));
    let t = view(&core, T2);
    assert_eq!((t.planned_end_at, t.over_by), (None, None));
    core.set_locale("ar".into());
    assert_eq!(
        view(&core, T5).over_by.as_deref(),
        Some("تجاوزوا الوقت بـ 10 دقائق")
    );
}

#[tokio::test]
async fn long_over_reads_in_hours() {
    let core = core().await;
    floor(&core, &[table(&core, T4, "T4", Some(170), json!({}))]);
    assert_eq!(
        view(&core, T4).over_by.as_deref(),
        Some("Over by 1 h 20 min")
    );
}

/// The branch's own numbers, from its settings row; without one, 90 and 10.
#[tokio::test]
async fn the_branchs_own_usual_stay_counts() {
    let core = core().await;
    put(
        &core,
        "branch_settings",
        &json!({ "id": testkit::BRANCH, "usual_stay_minutes": 120, "clearing_minutes": 5 }),
    );
    floor(&core, &[table(&core, T4, "T4", Some(100), json!({}))]);
    let t = view(&core, T4);
    assert_eq!(t.over_by_minutes, None);
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 20);
    // The walk-in is warned as far ahead as a usual stay.
    let at = core.corrected_now() + Duration::minutes(110);
    put(
        &core,
        "booking",
        &booking(NADINE, "Nadine", at, &[T5], "confirmed"),
    );
    floor(&core, &[table(&core, T5, "T5", None, json!({}))]);
    assert!(core.walk_in_check(T5.into()).is_some());
}

/// Offline: it shows at once, is queued with its own id and time, and a pull
/// that does not know it yet does not take it back.
#[tokio::test]
async fn staying_longer_shows_at_once_and_is_queued() {
    let core = core().await;
    let before = [
        table(&core, T4, "T4", Some(80), json!({})),
        table(&core, T5, "T5", Some(80), json!({})),
    ];
    floor(&core, &before);
    core.stay_longer(T4.into(), 30).await.unwrap();
    // T5 is joined to T4: one party, one end.
    for id in [T4, T5] {
        let t = view(&core, id);
        assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 40);
        assert!(t.stay_set_at.is_some());
    }
    let sent = stays(&core);
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0]["table_id"], T4);
    let req = &sent[0]["request"];
    assert!(uuid::Uuid::parse_str(req["id"].as_str().unwrap()).is_ok());
    assert!(req["set_at"].is_string() && req["end_at"].is_string());

    floor(&core, &before);
    core.reapply_pending_floor_ops();
    assert!(view(&core, T4).stay_set_at.is_some(), "kept over a pull");

    core.stay_usual(T4.into()).await.unwrap();
    let t = view(&core, T4);
    assert!(t.stay_set_at.is_none());
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 10);
    assert_eq!(stays(&core)[1]["request"]["end_at"], Value::Null);
}

/// The later word stands, here as on the server: a change made on another till
/// after this one's is not undone by this one's still being on its way.
#[tokio::test]
async fn an_older_queued_change_does_not_beat_a_newer_one() {
    let core = core().await;
    floor(&core, &[table(&core, T4, "T4", Some(60), json!({}))]);
    core.stay_longer(T4.into(), 30).await.unwrap();
    let now = core.corrected_now();
    let theirs = json!({
        "staff_end_at": (now + Duration::minutes(15)).rfc3339(),
        "staff_end_set_at": (now + Duration::seconds(5)).rfc3339(),
        "staff_end_id": "00000000-0000-0000-0000-0000000000e1"
    });
    floor(&core, &[table(&core, T4, "T4", Some(60), theirs)]);
    core.reapply_pending_floor_ops();
    let t = view(&core, T4);
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 15);
}

/// The times offered are quarter hours still to come; one that has gone by
/// while the sheet stood open is refused, and nothing is queued.
#[tokio::test]
async fn a_set_time_is_one_still_to_come() {
    let core = core().await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", Some(5), json!({})),
            table(&core, T2, "T2", None, json!({})),
        ],
    );
    let times = core.stay_times(T4.into());
    assert_eq!(times.len(), 24);
    let first = crate::time_compat::api_instant(&times[0].at).unwrap();
    assert!(first > core.corrected_now());
    assert!(first <= core.corrected_now() + Duration::minutes(15));
    assert_eq!(crate::stay::ms(first) % (15 * 60_000), 0);
    assert!(core.stay_times(T2.into()).is_empty(), "nobody there");
    let gone = (core.corrected_now() - Duration::minutes(1)).rfc3339();
    for bad in [gone.as_str(), "", "half past eight"] {
        assert!(core.stay_until(T4.into(), bad.into()).await.is_err());
    }
    assert!(stays(&core).is_empty());
    core.stay_until(T4.into(), times[3].at.clone())
        .await
        .unwrap();
    let end = view(&core, T4).planned_end_at.unwrap();
    assert_eq!(
        crate::time_compat::api_instant(&end),
        crate::time_compat::api_instant(&times[3].at)
    );
}

/// Nobody there, plates on it, or a table this till never heard of: said, and
/// nothing is queued.
#[tokio::test]
async fn staying_longer_needs_a_party() {
    let core = core().await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", None, json!({})),
            table(&core, T5, "T5", None, json!({ "status": "dirty" })),
        ],
    );
    for id in [T4, T5, "no-such-table"] {
        assert!(core.stay_longer(id.into(), 30).await.is_err(), "{id}");
    }
    assert!(core.stay_longer(T4.into(), 0).await.is_err());
    assert!(stays(&core).is_empty());
}

/// Moved, they keep when they sat and what staff said; the table they left
/// keeps neither.
#[tokio::test]
async fn a_moved_party_keeps_its_clock_and_its_end() {
    let core = core().await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", Some(60), json!({})),
            table(&core, T2, "T2", None, json!({})),
        ],
    );
    core.stay_longer(T4.into(), 60).await.unwrap();
    core.swap_tables(T4.into(), T2.into()).await.unwrap();
    let t = view(&core, T2);
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 90);
    assert!(t.stay_set_at.is_some());
    let t = view(&core, T4);
    assert_eq!((t.planned_end_at, t.stay_set_at), (None, None));
    // The next party there starts afresh.
    core.seat_table(T4.into(), Some(2)).await.unwrap();
    let t = view(&core, T4);
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 90);
}

/// Another party has it soon: "Needed by", while the estimate stays honest.
/// A booked party's own booking is never in its own way, and the booking after
/// theirs is seen past it.
#[tokio::test]
async fn needed_by_names_the_next_party_never_their_own() {
    let core = core().await;
    let now = core.corrected_now();
    let own = booking(OMAR, "Omar", now - Duration::minutes(30), &[T4], "seated");
    put(&core, "booking", &own);
    let hint = json!({ "next_booking": { "booking_id": OMAR, "status": "seated", "guest_name": "Omar",
        "party_size": 2, "starts_at": own["starts_at"], "ends_at": own["ends_at"], "held_from": own["held_from"] } });
    floor(&core, &[table(&core, T4, "T4", Some(30), hint)]);
    assert_eq!(view(&core, T4).needed_by, None);
    let at = now + Duration::minutes(60);
    put(
        &core,
        "booking",
        &booking(NADINE, "Nadine", at, &[T4], "confirmed"),
    );
    let t = view(&core, T4);
    let time = crate::timefmt::format(
        &core.store,
        &at.rfc3339(),
        crate::timefmt::TimeStyle::Time,
        "en",
    );
    assert_eq!(t.needed_by, Some(format!("Needed by {time}")));
    assert_eq!(minutes_from_now(&core, &t.planned_end_at.unwrap()), 60);
    core.no_show_booking(NADINE.into()).unwrap();
    assert_eq!(view(&core, T4).needed_by, None, "they are not coming");
}

/// A booked party put at another table: warned of that table's next booking,
/// never of their own; and the warning names a table that would do.
#[tokio::test]
async fn a_booked_party_at_another_table_is_warned_of_its_booking() {
    let core = core().await;
    let now = core.corrected_now();
    put(
        &core,
        "booking",
        &booking(OMAR, "Omar", now, &[T4], "confirmed"),
    );
    let soon = now + Duration::seconds(30 * 60 + 30);
    put(
        &core,
        "booking",
        &booking(NADINE, "Nadine", soon, &[T5], "confirmed"),
    );
    floor(
        &core,
        &[
            table(&core, T4, "T4", Some(10), json!({})),
            table(&core, T5, "T5", None, json!({})),
            table(&core, T2, "T2", None, json!({})),
        ],
    );
    let w = core
        .seating_check(T5.into(), Some(2), Some(OMAR.into()))
        .expect("a warning");
    assert_eq!((w.booking_id.as_str(), w.free_minutes), (NADINE, 30));
    assert_eq!(w.suggested_table_label.as_deref(), Some("T2"));
    assert_eq!(
        core.seating_check(T4.into(), Some(2), Some(OMAR.into())),
        None,
        "their own booking"
    );
    // Nothing else seats five: no table is suggested.
    let w = core.seating_check(T5.into(), Some(5), None).unwrap();
    assert_eq!(w.suggested_table_id, None);
}
