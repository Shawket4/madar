//! A guest's own notes and phone on the till, and the warning before a walk-in
//! takes a table that is booked soon (phase B1). Everything here is read from
//! what the till already holds: the floor mirror's next booking per table and
//! the synced `booking` rows. No request is made.

use std::sync::atomic::Ordering;

use madar_time::ext::*;
use serde_json::json;

use crate::held::{self, BookingHintWire};
use crate::testkit;

const T4: &str = "00000000-0000-0000-0000-00000000a004";
const T9: &str = "00000000-0000-0000-0000-00000000a009";
const NADINE: &str = "00000000-0000-0000-0000-0000000000c1";
const LATER: &str = "00000000-0000-0000-0000-0000000000c2";
const NOON: &str = "00000000-0000-0000-0000-0000000000c3";

/// The guest's own words, Arabic and an emoji kept, as the booking form took them.
const NOTES: &str = "Birthday, high chair 🎂 — حساسية من الفول السوداني";
const PHONE: &str = "+20 100 123 4567";

fn at(s: &str) -> madar_time::OffsetDateTime {
    crate::time_compat::api_instant(s).expect("an instant")
}

fn hint(status: &str, starts: &str, ends: &str, held_from: &str) -> BookingHintWire {
    BookingHintWire {
        booking_id: NADINE.into(),
        status: status.into(),
        guest_name: "Nadine".into(),
        party_size: 4,
        starts_at: starts.into(),
        ends_at: ends.into(),
        held_from: held_from.into(),
    }
}

/// Nadine's booking at 20:00 for 90 minutes, held from 19:45.
fn eight() -> BookingHintWire {
    hint(
        "confirmed",
        "2026-12-28T20:00:00Z",
        "2026-12-28T21:30:00Z",
        "2026-12-28T19:45:00Z",
    )
}

fn window() -> madar_time::Duration {
    madar_time::Duration::minutes(held::WALK_IN_WINDOW_MINUTES)
}

// ── the rule, by itself ──────────────────────────────────────────────────────

#[test]
fn the_window_is_ninety_minutes() {
    assert_eq!(held::WALK_IN_WINDOW_MINUTES, 90);
}

#[test]
fn a_walk_in_half_an_hour_before_a_booking_is_warned() {
    let w = held::walk_in_clash(Some(&eight()), at("2026-12-28T19:30:00Z"), window())
        .expect("a warning");
    assert_eq!(w.booking_id, NADINE);
    assert_eq!(w.guest_name, "Nadine");
    assert_eq!(w.starts_at, at("2026-12-28T20:00:00Z"));
    assert_eq!(w.free_minutes, 30);
    assert!(!w.reserved, "the hold begins at 19:45");
}

#[test]
fn a_booking_further_than_the_window_says_nothing() {
    let ten = hint(
        "confirmed",
        "2026-12-28T22:00:00Z",
        "2026-12-28T23:30:00Z",
        "2026-12-28T21:45:00Z",
    );
    assert_eq!(
        held::walk_in_clash(Some(&ten), at("2026-12-28T19:30:00Z"), window()),
        None
    );
    // The edge: exactly 90 minutes ahead still warns; a minute more does not.
    assert!(held::walk_in_clash(Some(&eight()), at("2026-12-28T18:30:00Z"), window()).is_some());
    assert_eq!(
        held::walk_in_clash(Some(&eight()), at("2026-12-28T18:29:00Z"), window()),
        None
    );
}

#[test]
fn a_reserved_table_is_warned_and_marked_reserved() {
    let w = held::walk_in_clash(Some(&eight()), at("2026-12-28T19:50:00Z"), window())
        .expect("a warning");
    assert!(
        w.reserved,
        "past held_from the table already reads Reserved"
    );
    assert_eq!(w.free_minutes, 10);
    // At the hold's own minute.
    assert!(
        held::walk_in_clash(Some(&eight()), at("2026-12-28T19:45:00Z"), window())
            .expect("a warning")
            .reserved
    );
}

#[test]
fn a_late_party_still_holds_the_table_with_no_free_minutes() {
    let w = held::walk_in_clash(Some(&eight()), at("2026-12-28T20:10:00Z"), window())
        .expect("still kept for them");
    assert_eq!(w.free_minutes, 0);
    assert!(w.reserved);
    // Once the booking's own time is over, it no longer keeps the table.
    assert_eq!(
        held::walk_in_clash(Some(&eight()), at("2026-12-28T21:30:00Z"), window()),
        None
    );
}

#[test]
fn only_a_confirmed_booking_warns() {
    let now = at("2026-12-28T19:30:00Z");
    for status in ["seated", "cancelled", "no_show", "completed", ""] {
        let mut h = eight();
        h.status = status.into();
        assert_eq!(
            held::walk_in_clash(Some(&h), now, window()),
            None,
            "{status}"
        );
    }
    assert_eq!(held::walk_in_clash(None, now, window()), None);
}

#[test]
fn a_booking_after_midnight_warns_across_the_day_line() {
    let late = hint(
        "confirmed",
        "2026-12-29T00:30:00Z",
        "2026-12-29T02:00:00Z",
        "2026-12-29T00:15:00Z",
    );
    let w =
        held::walk_in_clash(Some(&late), at("2026-12-28T23:30:00Z"), window()).expect("a warning");
    assert_eq!(w.free_minutes, 60);
    assert!(!w.reserved);
}

#[test]
fn minutes_are_whole_minutes_left_never_rounded_up() {
    let w = held::walk_in_clash(Some(&eight()), at("2026-12-28T19:30:40Z"), window())
        .expect("a warning");
    assert_eq!(w.free_minutes, 29, "29 min 20 s is 29 free minutes, not 30");
}

#[test]
fn a_hint_whose_times_do_not_read_says_nothing() {
    let broken = hint("confirmed", "", "", "");
    assert_eq!(
        held::walk_in_clash(Some(&broken), at("2026-12-28T19:30:00Z"), window()),
        None
    );
    // No hold time: warns, never reserved.
    let no_hold = hint(
        "confirmed",
        "2026-12-28T20:00:00Z",
        "2026-12-28T21:30:00Z",
        "",
    );
    let w = held::walk_in_clash(Some(&no_hold), at("2026-12-28T19:50:00Z"), window())
        .expect("a warning");
    assert!(!w.reserved);
}

// ── on the till ──────────────────────────────────────────────────────────────

/// The booking row the feed brings, as the server's `BookingView`.
fn booking_row(
    id: &str,
    name: &str,
    starts: madar_time::OffsetDateTime,
    notes: Option<&str>,
) -> serde_json::Value {
    json!({
        "id": id, "branch_id": testkit::BRANCH, "status": "confirmed", "party_size": 4,
        "starts_at": starts.rfc3339(),
        "ends_at": (starts + madar_time::Duration::minutes(90)).rfc3339(),
        "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(),
        "guest_name": name, "guest_phone": PHONE, "notes": notes,
        "created_at": starts.rfc3339(), "updated_at": starts.rfc3339(), "locale": "en",
        "needs_table": false, "phone_verified": true, "source": "public",
        "table_ids": [T4], "table_labels": ["T4"]
    })
}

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
}

/// The floor: T4 with `next` as its next booking, T9 with none.
fn floor(core: &crate::MadarCore, next: Option<serde_json::Value>) {
    held::save_floor(
        &core.store,
        "[]",
        &json!([
            { "id": T4, "label": "T4", "seats": 4, "status": "free", "next_booking": next },
            { "id": T9, "label": "T9", "seats": 2, "status": "free" },
        ])
        .to_string(),
    )
    .unwrap();
}

fn hint_json(id: &str, name: &str, starts: madar_time::OffsetDateTime) -> serde_json::Value {
    json!({
        "booking_id": id, "status": "confirmed", "guest_name": name, "party_size": 4,
        "starts_at": starts.rfc3339(),
        "ends_at": (starts + madar_time::Duration::minutes(90)).rfc3339(),
        "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(),
    })
}

/// The person may read bookings (tellers and waiters by default).
fn grant(core: &crate::MadarCore, caps: &[&str]) {
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: caps.iter().map(|c| c.to_string()).collect(),
            ..Default::default()
        });
    }
}

/// Nadine booked T4 for half an hour (and 30 s) from now on the corrected
/// clock. Mona booked for noon of the branch's today, so today's arrivals hold
/// her whatever the hour the test runs at.
async fn booked_soon() -> (std::sync::Arc<crate::MadarCore>, madar_time::OffsetDateTime) {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    grant(&core, &["bookings.read"]);
    let starts = core.corrected_now() + madar_time::Duration::seconds(30 * 60 + 30);
    let utc = crate::time_compat::testing::zone("UTC");
    let today = madar_time::today_in(utc, core.corrected_now());
    let noon = madar_time::testing::wall(utc, today, "12:00");
    seed_rows(
        &core,
        &[
            (
                "booking",
                booking_row(NADINE, "Nadine", starts, Some(NOTES)),
            ),
            ("booking", booking_row(NOON, "Mona", noon, Some(NOTES))),
        ],
    );
    floor(&core, Some(hint_json(NADINE, "Nadine", starts)));
    (core, starts)
}

#[tokio::test]
async fn the_check_says_who_when_and_for_how_long() {
    let (core, starts) = booked_soon().await;
    let w = core.walk_in_check(T4.into()).expect("a warning");
    let time = crate::timefmt::format(
        &core.store,
        &starts.rfc3339(),
        crate::timefmt::TimeStyle::Time,
        "en",
    );
    assert_eq!(w.table_id, T4);
    assert_eq!(w.booking_id, NADINE);
    assert_eq!(w.guest_name, "Nadine");
    assert_eq!(w.free_minutes, 30);
    assert!(!w.reserved);
    assert_eq!(w.headline, format!("Booked at {time} for Nadine."));
    assert_eq!(w.detail, "Free for 30 min.");
    assert_eq!(w.notes.as_deref(), Some(NOTES), "as typed");
    assert_eq!(w.guest_phone.as_deref(), Some(PHONE));
    // A table with no booking soon: nothing, exactly as today.
    assert_eq!(core.walk_in_check(T9.into()), None);
    assert_eq!(core.walk_in_check("no-such-table".into()), None);
}

#[tokio::test]
async fn the_check_speaks_the_tills_language() {
    let (core, starts) = booked_soon().await;
    core.set_locale("ar".into());
    let w = core.walk_in_check(T4.into()).expect("a warning");
    let time = crate::timefmt::format(
        &core.store,
        &starts.rfc3339(),
        crate::timefmt::TimeStyle::Time,
        "ar",
    );
    assert_eq!(w.headline, format!("محجوزة الساعة {time} باسم Nadine."));
    assert_eq!(w.detail, "متاحة لمدة 30 دقيقة.");
    assert_eq!(w.notes.as_deref(), Some(NOTES), "never translated");
}

#[tokio::test]
async fn a_reserved_table_and_a_late_party_say_so() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    // Ten minutes to go: the hold began five minutes ago.
    let starts = core.corrected_now() + madar_time::Duration::seconds(10 * 60 + 30);
    floor(&core, Some(hint_json(NADINE, "Nadine", starts)));
    let w = core.walk_in_check(T4.into()).expect("a warning");
    assert!(w.reserved);
    assert_eq!(w.free_minutes, 10);
    // Their time has come and gone, and they are still expected.
    let late = core.corrected_now() - madar_time::Duration::minutes(5);
    floor(&core, Some(hint_json(NADINE, "Nadine", late)));
    let w = core.walk_in_check(T4.into()).expect("a warning");
    assert_eq!((w.free_minutes, w.reserved), (0, true));
    assert_eq!(w.detail, "Due now.");
}

/// The answer follows the server-corrected clock, never the device's own: a
/// device two hours behind still warns of a booking half an hour away on the
/// branch's clock, and does not warn of one that is really hours away.
#[tokio::test]
async fn the_check_runs_on_the_corrected_clock_not_the_devices() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    // The device's own clock is two hours behind the server's.
    core.clock_skew_secs.store(2 * 3_600, Ordering::Relaxed);
    let device_now = madar_time::OffsetDateTime::now_utc();
    // Half an hour from now on the branch's clock: 2 h 30 on the device's.
    let soon = device_now + madar_time::Duration::seconds(2 * 3_600 + 30 * 60 + 30);
    floor(&core, Some(hint_json(NADINE, "Nadine", soon)));
    let w = core
        .walk_in_check(T4.into())
        .expect("warned on the branch's clock");
    assert_eq!(w.free_minutes, 30);
    // Half an hour away on the device's clock is already over on the branch's.
    let device_soon = device_now + madar_time::Duration::minutes(30);
    floor(&core, Some(hint_json(NADINE, "Nadine", device_soon)));
    assert_eq!(core.walk_in_check(T4.into()), None);
}

#[tokio::test]
async fn a_booking_seated_or_marked_no_show_here_stops_warning() {
    let (core, _) = booked_soon().await;
    assert!(core.walk_in_check(T4.into()).is_some());
    core.no_show_booking(NADINE.into()).unwrap();
    assert_eq!(
        core.walk_in_check(T4.into()),
        None,
        "the queued no-show frees the table at once"
    );
}

#[tokio::test]
async fn the_floor_carries_the_guests_notes_and_phone_as_typed() {
    let (core, _) = booked_soon().await;
    let layout = core.floor_layout().unwrap();
    let t4 = layout.tables.iter().find(|t| t.id == T4).unwrap();
    assert_eq!(t4.booking_notes.as_deref(), Some(NOTES));
    assert_eq!(t4.booking_phone.as_deref(), Some(PHONE));
    let t9 = layout.tables.iter().find(|t| t.id == T9).unwrap();
    assert_eq!(
        (t9.booking_notes.clone(), t9.booking_phone.clone()),
        (None, None)
    );
    // The arrivals list too.
    let arrivals = core.list_arrivals().unwrap();
    let mona = arrivals.iter().find(|b| b.id == NOON).expect("today's");
    assert_eq!(mona.notes.as_deref(), Some(NOTES));
    assert_eq!(mona.guest_phone, PHONE);
}

/// Notes and phone are seen only by a person with `bookings.read` (owner,
/// 2026-12-28): someone without it still sees the warning and the guest's
/// name, never their phone or their words.
#[tokio::test]
async fn without_bookings_read_there_is_no_phone_and_no_notes() {
    let (core, _) = booked_soon().await;
    grant(&core, &["orders.create"]);
    let w = core.walk_in_check(T4.into()).expect("still warned");
    assert_eq!(w.guest_name, "Nadine");
    assert_eq!((w.notes, w.guest_phone), (None, None));
    let layout = core.floor_layout().unwrap();
    let t4 = layout.tables.iter().find(|t| t.id == T4).unwrap();
    assert_eq!(t4.booking_guest.as_deref(), Some("Nadine"));
    assert_eq!(
        (t4.booking_notes.clone(), t4.booking_phone.clone()),
        (None, None)
    );
    let arrivals = core.list_arrivals().unwrap();
    let mona = arrivals
        .iter()
        .find(|b| b.id == NOON)
        .expect("still listed");
    assert_eq!(mona.guest_name, "Mona");
    assert_eq!((mona.notes.clone(), mona.guest_phone.as_str()), (None, ""));
    assert!(arrivals
        .iter()
        .all(|b| b.notes.is_none() && b.guest_phone.is_empty()));
}

#[tokio::test]
async fn a_table_whose_booking_row_is_missing_shows_no_notes_and_still_warns() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    grant(&core, &["bookings.read"]);
    let starts = core.corrected_now() + madar_time::Duration::minutes(45);
    // The floor knows of a booking the till holds no row for (yet).
    floor(&core, Some(hint_json(LATER, "Omar", starts)));
    let layout = core.floor_layout().unwrap();
    let t4 = layout.tables.iter().find(|t| t.id == T4).unwrap();
    assert_eq!(t4.booking_guest.as_deref(), Some("Omar"));
    assert_eq!(
        (t4.booking_notes.clone(), t4.booking_phone.clone()),
        (None, None)
    );
    let w = core.walk_in_check(T4.into()).expect("a warning");
    assert_eq!(
        (w.guest_name.as_str(), w.notes, w.guest_phone),
        ("Omar", None, None)
    );
}

#[tokio::test]
async fn blank_notes_and_phone_are_none_and_words_are_never_trimmed() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    grant(&core, &["bookings.read"]);
    let starts = core.corrected_now() + madar_time::Duration::minutes(45);
    let mut blank = booking_row(NADINE, "Nadine", starts, Some("   "));
    blank["guest_phone"] = json!("");
    let spaced = "  window seat\nplease ";
    seed_rows(
        &core,
        &[
            ("booking", blank),
            ("booking", booking_row(LATER, "Omar", starts, Some(spaced))),
        ],
    );
    floor(&core, Some(hint_json(NADINE, "Nadine", starts)));
    let w = core.walk_in_check(T4.into()).expect("a warning");
    assert_eq!((w.notes, w.guest_phone), (None, None));
    floor(&core, Some(hint_json(LATER, "Omar", starts)));
    let w = core.walk_in_check(T4.into()).expect("a warning");
    assert_eq!(w.notes.as_deref(), Some(spaced), "kept as typed");
}
