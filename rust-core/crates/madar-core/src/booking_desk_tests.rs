//! Bookings from the till and the waiter's phone, and a booked table that is
//! taken when the party arrives (phase B2). Taking and moving a booking asks
//! the cloud, never the outbox; seating reads what the till holds.

use madar_time::ext::*;
use serde_json::{json, Value};

use crate::booking_desk::{NewBookingInput, SeatOptionView, BOOKED_TABLE_BUSY, BOOKING_NO_TABLE};
use crate::error::CoreError;
use crate::held;
use crate::testkit::{self, Stub, StubResponse};
use crate::MadarCore;

const T2: &str = "00000000-0000-0000-0000-00000000a002";
const T4: &str = "00000000-0000-0000-0000-00000000a004";
const T5: &str = "00000000-0000-0000-0000-00000000a005";
const T6: &str = "00000000-0000-0000-0000-00000000a006";
const NADINE: &str = "00000000-0000-0000-0000-0000000000c1";
const OMAR: &str = "00000000-0000-0000-0000-0000000000c2";
const KEY: &str = "00000000-0000-0000-0000-0000000000f1";

fn row(id: &str, name: &str, party: i32, tables: &[&str], status: &str, at: &str) -> Value {
    let starts = crate::time_compat::api_instant(at).unwrap();
    json!({
        "id": id, "branch_id": testkit::BRANCH, "status": status, "party_size": party,
        "starts_at": at,
        "ends_at": (starts + madar_time::Duration::minutes(90)).rfc3339(),
        "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(),
        "guest_name": name, "guest_phone": "01001234567", "notes": null,
        "created_at": at, "updated_at": at, "locale": "en",
        "needs_table": tables.is_empty(), "phone_verified": true, "source": "host",
        "table_ids": tables, "table_labels": tables.iter().map(|_| "T4").collect::<Vec<_>>()
    })
}

fn seed(core: &MadarCore, rows: &[Value]) {
    core.store
        .with_conn(|c| {
            for v in rows {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('booking',?1,?2,1,?3)",
                    rusqlite::params![v["id"].as_str().unwrap(), testkit::BRANCH, v.to_string()],
                )?;
            }
            Ok(())
        })
        .unwrap();
}

fn table(id: &str, label: &str, seats: i32, status: &str, next: Option<Value>) -> Value {
    json!({ "id": id, "label": label, "seats": seats, "status": status, "next_booking": next })
}

fn hint(id: &str, name: &str, starts: madar_time::OffsetDateTime) -> Value {
    json!({
        "booking_id": id, "status": "confirmed", "guest_name": name, "party_size": 2,
        "starts_at": starts.rfc3339(),
        "ends_at": (starts + madar_time::Duration::minutes(90)).rfc3339(),
        "held_from": (starts - madar_time::Duration::minutes(15)).rfc3339(),
    })
}

fn floor(core: &MadarCore, tables: &[Value]) {
    held::save_floor(&core.store, "[]", &json!(tables).to_string()).unwrap();
}

fn grant(core: &MadarCore, caps: &[&str]) {
    if let Some(sess) = core.session.write().unwrap().as_mut() {
        sess.authz = Some(crate::session::AuthzGrants {
            capabilities: caps.iter().map(|c| c.to_string()).collect(),
            ..Default::default()
        });
    }
}

fn words(core: &MadarCore, key: &str) -> String {
    crate::i18n::tr(&core.current_locale(), key)
}

fn labels(l: &[SeatOptionView]) -> Vec<&str> {
    l.iter().map(|o| o.label.as_str()).collect()
}

/// Nadine and her party of four, due now at T4; `t4` is how T4 stands.
/// T2 seats two, T5 and T6 four and six.
async fn nadine(base: &str, t4: &str) -> std::sync::Arc<MadarCore> {
    let core = testkit::offline_core(base, "").await;
    core.store
        .kv_put(crate::checkout::KEY_BRANCH_TZ, "UTC")
        .unwrap();
    grant(
        &core,
        &["bookings.read", "bookings.create", "bookings.edit"],
    );
    let now = core.corrected_now();
    seed(
        &core,
        &[row(NADINE, "Nadine", 4, &[T4], "confirmed", &now.rfc3339())],
    );
    floor(
        &core,
        &[
            table(T2, "T2", 2, "free", None),
            table(T4, "T4", 4, t4, Some(hint(NADINE, "Nadine", now))),
            table(T5, "T5", 4, "free", None),
            table(T6, "T6", 6, "free", None),
        ],
    );
    core
}

fn status_of(core: &MadarCore, id: &str) -> String {
    held::load_tables(&core.store)
        .unwrap()
        .into_iter()
        .find(|t| t.id == id)
        .unwrap()
        .status
}

fn queued(core: &MadarCore) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == "seat_booking")
        .map(|i| serde_json::from_str::<Value>(&i.payload).unwrap()["request"].clone())
        .collect()
}

// ── the booked table is taken ────────────────────────────────────────────────

#[tokio::test]
async fn a_free_booked_table_is_the_first_choice() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(o.busy, None);
    assert_eq!((o.guest_name.as_str(), o.party_size), ("Nadine", 4));
    assert_eq!(o.table_ids, vec![T4.to_string()]);
    // "Seat at another table" is always there, so the others are listed too.
    assert_eq!(labels(&o.options), ["T5", "T6", "T2"]);
    assert!(o.options[2].too_small && !o.options[0].too_small);
    core.seat_booking(NADINE.into(), Some(T4.into()))
        .await
        .unwrap();
    assert_eq!(status_of(&core, T4), "seated");
}

#[tokio::test]
async fn a_taken_booked_table_says_why_and_offers_the_best_fit_first() {
    for (status, key) in [
        ("seated", "tables.busy_seated"),
        ("dirty", "tables.busy_dirty"),
        ("held", "tables.busy_held"),
    ] {
        let core = nadine("http://127.0.0.1:1", status).await;
        let o = core.seat_options(NADINE.into()).unwrap();
        let why = words(&core, key).replace("{table}", "T4");
        assert_eq!(o.busy.as_deref(), Some(why.as_str()), "{status}");
        assert_eq!(labels(&o.options), ["T5", "T6", "T2"], "{status}");
        // Only a table with people at it can be "they're already here".
        let here: &[&str] = if status == "seated" { &["T4"] } else { &[] };
        assert_eq!(labels(&o.sitting), here, "{status}");
    }
}

/// Tapped anyway (an old screen, a double tap, the wrong row): nobody is put
/// on top of anybody, nothing is queued, and the booking still waits.
#[tokio::test]
async fn seating_onto_a_taken_table_is_refused_in_words_and_changes_nothing() {
    for status in ["seated", "dirty", "held"] {
        for named in [Some(T4.to_string()), None] {
            let core = nadine("http://127.0.0.1:1", status).await;
            let e = core.seat_booking(NADINE.into(), named).await.unwrap_err();
            let CoreError::Server { code, detail, .. } = e else {
                panic!("{status}: {e:?}")
            };
            assert_eq!(code, BOOKED_TABLE_BUSY);
            assert!(detail.contains("T4"), "{detail}");
            assert!(queued(&core).is_empty(), "{status}");
            assert_eq!(status_of(&core, T4), status);
            assert_eq!(core.list_arrivals().unwrap()[0].status, "confirmed");
        }
    }
}

#[tokio::test]
async fn the_party_sits_at_the_other_table_picked() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    core.seat_booking_at(NADINE.into(), vec![T5.into()], false)
        .await
        .unwrap();
    assert_eq!(status_of(&core, T5), "seated");
    assert_eq!(queued(&core), [json!({ "table_ids": [T5] })]);
    // Tapped twice: the same answer, once.
    core.seat_booking_at(NADINE.into(), vec![T5.into()], false)
        .await
        .unwrap();
    assert_eq!(queued(&core).len(), 1);
    // And a third table is not a second seating.
    let e = core
        .seat_booking_at(NADINE.into(), vec![T6.into()], false)
        .await
        .unwrap_err();
    assert!(matches!(e, CoreError::Validation { .. }), "{e:?}");
    assert_eq!(status_of(&core, T6), "free");
}

#[tokio::test]
async fn a_party_already_sitting_is_joined_not_refused() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    core.seat_booking_at(NADINE.into(), vec![T4.into()], true)
        .await
        .unwrap();
    assert_eq!(
        queued(&core),
        [json!({ "table_ids": [T4], "already_here": true })]
    );
}

/// A big party gets a pair when no one table holds them, and both are taken.
#[tokio::test]
async fn a_big_party_is_offered_a_pair_and_takes_both() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    let now = core.corrected_now();
    seed(
        &core,
        &[row(NADINE, "Nadine", 8, &[T4], "confirmed", &now.rfc3339())],
    );
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(o.options[0].table_ids, vec![T2.to_string(), T6.to_string()]);
    assert_eq!(o.options[0].label, "T2 + T6");
    assert_eq!(o.options[0].seats, 8);
    core.seat_booking_at(NADINE.into(), o.options[0].table_ids.clone(), false)
        .await
        .unwrap();
    assert_eq!(status_of(&core, T2), "seated");
    assert_eq!(status_of(&core, T6), "seated");
}

/// Nobody has said which tables can be pushed together: the pair is offered as
/// it always was, and the host is told to look. Once the branch lists its
/// pairs, only those are offered, and nothing needs checking.
#[tokio::test]
async fn a_pair_nobody_confirmed_says_so_and_a_list_ends_the_guessing() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    let now = core.corrected_now();
    seed(
        &core,
        &[row(NADINE, "Nadine", 8, &[T4], "confirmed", &now.rfc3339())],
    );
    let check = core.tr("tables.check_pair".into());
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(o.options[0].note.as_deref(), Some(check.as_str()));
    // One table alone has nothing to push together.
    assert!(o.options[1..].iter().all(|t| t.note.is_none()));

    let listed = |id: &str, label: &str, with: &[&str]| {
        let mut t = table(id, label, 4, "free", None);
        t["joins_with"] = json!(with);
        t
    };
    floor(
        &core,
        &[
            listed(T2, "T2", &[T5]),
            listed(T5, "T5", &[T2]),
            listed(T6, "T6", &[]),
        ],
    );
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(labels(&o.options), ["T2 + T5", "T2", "T5", "T6"]);
    assert_eq!(o.options[0].note, None);
}

/// A free table that another party has booked soon is offered last, saying so.
#[tokio::test]
async fn a_table_booked_soon_by_someone_else_is_last_and_says_so() {
    let core = nadine("http://127.0.0.1:1", "dirty").await;
    let now = core.corrected_now();
    let soon = now + madar_time::Duration::minutes(30);
    floor(
        &core,
        &[
            table(T4, "T4", 4, "dirty", Some(hint(NADINE, "Nadine", now))),
            table(T5, "T5", 4, "free", Some(hint(OMAR, "Omar", soon))),
            table(T6, "T6", 6, "free", None),
        ],
    );
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(labels(&o.options), ["T6", "T5"]);
    assert_eq!(o.options[0].note, None);
    assert!(o.options[1].note.as_deref().unwrap().contains("Omar"));
}

/// Everything is taken: the list is empty, said as such, never an error.
#[tokio::test]
async fn a_full_room_still_answers() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    let now = core.corrected_now();
    floor(
        &core,
        &[table(
            T4,
            "T4",
            4,
            "seated",
            Some(hint(NADINE, "Nadine", now)),
        )],
    );
    let o = core.seat_options(NADINE.into()).unwrap();
    assert!(o.options.is_empty());
    assert_eq!(labels(&o.sitting), ["T4"]);
    // A booking this till never heard of has no options to give.
    assert!(core.seat_options(OMAR.into()).is_err());
}

// ── taking a booking ─────────────────────────────────────────────────────────

fn input() -> NewBookingInput {
    NewBookingInput {
        client_ref: KEY.into(),
        guest_name: " Laila ".into(),
        guest_phone: "0100 123 4567".into(),
        party_size: 4,
        starts_at: "2026-12-29T18:00:00Z".into(),
        table_ids: Vec::new(),
        notes: Some("Window".into()),
        force: false,
    }
}

async fn desk(
    answer: fn(&testkit::SeenRequest) -> StubResponse,
) -> (Stub, std::sync::Arc<MadarCore>) {
    let stub = Stub::start(move |r| r.path.starts_with("/bookings").then(|| answer(r))).await;
    let core = nadine(&stub.base, "free").await;
    core.api.set_bearer(Some("test-token".into()));
    (stub, core)
}

fn made(_: &testkit::SeenRequest) -> StubResponse {
    StubResponse::json(
        201,
        row(OMAR, "Laila", 4, &[T5], "confirmed", "2026-12-29T18:00:00Z"),
    )
}

#[tokio::test]
async fn a_booking_is_asked_of_the_cloud_and_never_queued() {
    let (stub, core) = desk(made).await;
    let b = core.create_booking(input()).await.unwrap();
    assert_eq!(b.id, OMAR);
    assert_eq!(b.guest_phone, "+20 100 123 4567");
    let sent = stub.requests("/bookings");
    let sent = sent.iter().find(|r| r.method == "POST").unwrap().json();
    assert_eq!(sent["client_ref"], KEY);
    assert_eq!(sent["guest_name"], "Laila");
    assert_eq!(sent["force"], false);
    assert!(
        sent.get("table_ids").is_none(),
        "the server picks the best fit"
    );
    assert!(core.store.pending().unwrap().is_empty());
    let mut picked = input();
    picked.table_ids = vec![T5.into()];
    core.create_booking(picked).await.unwrap();
    let sent = stub.requests("/bookings");
    assert_eq!(sent.last().unwrap().json()["table_ids"], json!([T5]));
}

/// No answer: no booking is taken, nothing waits in the queue, and the words
/// say so. Sent again with the same key it is one booking.
#[tokio::test]
async fn offline_says_so_and_takes_no_booking() {
    for locale in ["en", "ar"] {
        let core = nadine("http://127.0.0.1:1", "free").await;
        core.set_locale(locale.into());
        let e = core.create_booking(input()).await.unwrap_err();
        let CoreError::Validation { field, detail } = e else {
            panic!("{e:?}")
        };
        assert_eq!(field, "");
        assert_eq!(detail, words(&core, "bookings.not_taken"));
        let e = core
            .move_booking(
                NADINE.into(),
                Some("2026-12-29T18:00:00Z".into()),
                None,
                vec![],
                false,
            )
            .await
            .unwrap_err();
        let CoreError::Validation { detail, .. } = e else {
            panic!("{e:?}")
        };
        assert_eq!(detail, words(&core, "bookings.not_moved"));
        assert!(core.booking_times(None, 4, None).await.is_err());
        assert!(core.store.pending().unwrap().is_empty());
        assert_eq!(core.list_arrivals().unwrap()[0].status, "confirmed");
    }
}

#[tokio::test]
async fn a_missing_name_or_a_bad_phone_is_said_before_asking() {
    let (stub, core) = desk(made).await;
    for (name, phone, party, key) in [
        (" ", "01001234567", 4, "bookings.need_name"),
        ("Laila", "12", 4, "bookings.bad_phone"),
        ("Laila", "01001234567", 0, "bookings.need_party"),
    ] {
        let mut i = input();
        i.guest_name = name.into();
        i.guest_phone = phone.into();
        i.party_size = party;
        let CoreError::Validation { detail, .. } = core.create_booking(i).await.unwrap_err() else {
            panic!("{key}")
        };
        assert_eq!(detail, words(&core, key));
    }
    assert!(stub.requests("/bookings").is_empty());
}

/// No table fits: a code the screen can act on ("Book anyway" for whoever may)
/// and the till's own words.
#[tokio::test]
async fn no_table_keeps_its_code_and_is_worded_here() {
    let (_stub, core) = desk(|_| {
        StubResponse::json(
            409,
            json!({ "error": "Conflict: No table seats 4 at that time", "code": "BOOKING_NO_TABLE" }),
        )
    })
    .await;
    for locale in ["en", "ar"] {
        core.set_locale(locale.into());
        let CoreError::Server { code, detail, .. } =
            core.create_booking(input()).await.unwrap_err()
        else {
            panic!()
        };
        assert_eq!(code, BOOKING_NO_TABLE);
        assert_eq!(
            detail,
            words(&core, "bookings.no_table").replace("{party}", "4")
        );
    }
}

#[tokio::test]
async fn the_free_times_are_the_servers() {
    let (stub, core) = desk(|_| {
        StubResponse::json(
            200,
            json!({ "date": "2026-12-29", "timezone": "UTC", "slots": [
                { "starts_at": "2026-12-29T18:00:00Z", "ends_at": "2026-12-29T19:30:00Z", "available": true, "table_ids": [T2, T6] },
                { "starts_at": "2026-12-29T18:30:00Z", "ends_at": "2026-12-29T20:00:00Z", "available": false, "table_ids": [] },
            ]}),
        )
    })
    .await;
    let day = core
        .booking_times(Some("2026-12-29".into()), 8, Some(NADINE.into()))
        .await
        .unwrap();
    assert_eq!(day.date, "2026-12-29");
    assert_eq!(day.times[0].table_label, "T2 + T6");
    assert_eq!(day.times[0].label, "06:00 PM");
    assert!(day.times[0].available && !day.times[1].available);
    let path = &stub.requests("/bookings/availability")[0].path;
    assert!(
        path.contains("party_size=8") && path.contains(&format!("exclude_booking_id={NADINE}"))
    );
}

/// A move shows on this till at once, from the server's own answer.
#[tokio::test]
async fn a_moved_booking_reads_moved_here_at_once() {
    let (stub, core) = desk(|_| {
        StubResponse::json(
            200,
            row(
                NADINE,
                "Nadine",
                4,
                &[T6],
                "confirmed",
                "2026-12-31T18:00:00Z",
            ),
        )
    })
    .await;
    core.move_booking(
        NADINE.into(),
        Some("2026-12-31T18:00:00Z".into()),
        None,
        vec![T6.into()],
        false,
    )
    .await
    .unwrap();
    let sent = stub.requests("/bookings").pop().unwrap();
    assert_eq!(sent.method, "PATCH");
    assert_eq!(
        sent.json(),
        json!({ "starts_at": "2026-12-31T18:00:00Z", "table_ids": [T6], "force": false })
    );
    assert_eq!(
        core.seat_options(NADINE.into()).unwrap().table_ids,
        vec![T6.to_string()]
    );
}

/// The number reads the same everywhere on the till.
#[tokio::test]
async fn a_guests_phone_reads_with_its_country_code() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    assert_eq!(
        core.list_arrivals().unwrap()[0].guest_phone,
        "+20 100 123 4567"
    );
    let t4 = core
        .floor_layout()
        .unwrap()
        .tables
        .into_iter()
        .find(|t| t.id == T4)
        .unwrap();
    assert_eq!(t4.booking_phone.as_deref(), Some("+20 100 123 4567"));
}
