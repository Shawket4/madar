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
const STEAK: &str = "00000000-0000-0000-0000-0000000000e1";
const TEA: &str = "00000000-0000-0000-0000-0000000000e2";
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
        .map(|mut r| {
            // Its own time goes with every seating but one already there.
            let at = r.as_object_mut().unwrap().remove("seated_at");
            assert_eq!(at.is_none(), r["already_here"] == true, "{r}");
            r
        })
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
    core.seat_booking_at(NADINE.into(), vec![T5.into()], false, false)
        .await
        .unwrap();
    assert_eq!(status_of(&core, T5), "seated");
    assert_eq!(queued(&core), [json!({ "table_ids": [T5] })]);
    // Tapped twice: the same answer, once.
    core.seat_booking_at(NADINE.into(), vec![T5.into()], false, false)
        .await
        .unwrap();
    assert_eq!(queued(&core).len(), 1);
    // And a third table is not a second seating.
    let e = core
        .seat_booking_at(NADINE.into(), vec![T6.into()], false, false)
        .await
        .unwrap_err();
    assert!(matches!(e, CoreError::Validation { .. }), "{e:?}");
    assert_eq!(status_of(&core, T6), "free");
}

#[tokio::test]
async fn a_party_already_sitting_is_joined_not_refused() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    core.seat_booking_at(NADINE.into(), vec![T4.into()], true, false)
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
    core.seat_booking_at(NADINE.into(), o.options[0].table_ids.clone(), false, false)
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
    assert!(
        o.options
            .iter()
            .all(|t| t.note.is_none() == (t.table_ids.len() == 1)),
        "{:?}",
        o.options
    );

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

// ── the table is taken only on the screen ────────────────────────────────────

/// "They've left, seat here", with no connection: one tap, and everything the
/// last party left behind is kept. Their bill stays open at no table, what was
/// never sent is parked, and the booked party starts clean.
#[tokio::test]
async fn an_empty_table_is_given_and_an_unpaid_bill_is_kept() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    core.seat_table(T4.into(), Some(3)).await.unwrap();
    core.cart_add(Some(T4.into()), STEAK.into(), "Steak".into(), 15_000)
        .unwrap();
    let bill = core
        .fire_ticket(Some(T4.into()), None, None, Some(3), None, None)
        .await
        .unwrap()
        .ticket_id;
    core.cart_add(Some(T4.into()), TEA.into(), "Tea".into(), 2_000)
        .unwrap();
    let at = |id: &str| {
        core.overlay_bills(&core.bill_source())
            .unwrap()
            .into_iter()
            .find(|b| b.id == id)
            .expect("still an open bill")
            .table_id
    };
    assert_eq!(at(&bill).as_deref(), Some(T4));

    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(o.taken.len(), 1, "their own; others are free");
    assert_eq!(o.taken[0].table_ids, vec![T4.to_string()]);
    assert_eq!(o.taken[0].action, words(&core, "tables.they_left"));
    assert_eq!(o.taken[0].note, Some(words(&core, "tables.they_left_owed")));

    for _ in 0..2 {
        core.seat_booking_at(NADINE.into(), vec![T4.into()], false, true)
            .await
            .unwrap();
    }
    assert_eq!(
        queued(&core),
        [json!({ "table_ids": [T4], "they_left": true })],
        "once"
    );
    assert_eq!(at(&bill), None, "the next round is not theirs to pay");
    assert_eq!(status_of(&core, T4), "seated");
    assert!(core.cart_lines(Some(T4.into())).unwrap().is_empty());
    let parked = core.list_drafts().unwrap();
    assert_eq!(parked.len(), 1);
    assert_eq!(parked[0].table_id, None);
    assert!(core
        .store
        .pending()
        .unwrap()
        .iter()
        .all(|i| { !matches!(i.op_type.as_str(), "void_ticket" | "settle_open_ticket") }));
    let b = &core.list_arrivals().unwrap();
    assert!(b.iter().all(|b| b.status == "seated" && !b.needs_table));
}

/// Plates only: the words are about clearing, and nothing is owed.
#[tokio::test]
async fn a_table_not_marked_clean_is_cleared_and_given_in_one_tap() {
    let core = nadine("http://127.0.0.1:1", "dirty").await;
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(o.taken[0].action, words(&core, "tables.cleared_seat"));
    assert_eq!(o.taken[0].note, None);
    core.seat_booking_at(NADINE.into(), vec![T4.into()], false, true)
        .await
        .unwrap();
    assert_eq!(status_of(&core, T4), "seated");
    // A free table has nobody to have left.
    let core = nadine("http://127.0.0.1:1", "free").await;
    assert!(core.seat_options(NADINE.into()).unwrap().taken.is_empty());
}

/// Nothing is free: any table a party left can be given, not only their own.
#[tokio::test]
async fn in_a_full_room_every_taken_table_can_be_given() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    floor(
        &core,
        &[
            table(T4, "T4", 4, "seated", None),
            table(T5, "T5", 4, "seated", None),
            table(T6, "T6", 6, "dirty", None),
        ],
    );
    let o = core.seat_options(NADINE.into()).unwrap();
    let labels: Vec<&str> = o.taken.iter().map(|t| t.label.as_str()).collect();
    assert_eq!(labels, ["T4", "T5", "T6"]);
}

/// A queued seating named a table somebody else had: the server seated them
/// with none. The till lists them as needing a table, and gives them one.
#[tokio::test]
async fn a_party_seated_with_no_table_is_listed_and_given_one() {
    let core = nadine("http://127.0.0.1:1", "seated").await;
    let now = core.corrected_now();
    let mut b = row(NADINE, "Nadine", 4, &[], "seated", &now.rfc3339());
    b["needs_table"] = json!(true);
    seed(&core, &[b]);
    let l = core.list_arrivals().unwrap();
    assert!(l[0].needs_table && l[0].status == "seated");
    let o = core.seat_options(NADINE.into()).unwrap();
    assert_eq!(labels(&o.options), ["T5", "T6", "T2"]);
    core.seat_booking_at(NADINE.into(), vec![T5.into()], false, false)
        .await
        .unwrap();
    assert_eq!(status_of(&core, T5), "seated");
    assert_eq!(queued(&core), [json!({ "table_ids": [T5] })]);
}

/// Paid and gone while the server cannot be reached: their table is free and
/// the booking still reads seated. Nobody is asked where they are.
#[tokio::test]
async fn a_booked_party_that_paid_offline_is_not_asked_after() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    core.seat_booking(NADINE.into(), Some(T4.into()))
        .await
        .unwrap();
    core.unseat_table(T4.into()).await.unwrap();
    let nowhere = |core: &MadarCore| {
        core.list_arrivals()
            .unwrap()
            .iter()
            .any(|b| b.id == NADINE && b.needs_table)
    };
    assert!(
        nowhere(&core),
        "freed with nothing ordered: the wrong table"
    );
    let shown = |core: &MadarCore| {
        let floor = core.floor_layout().unwrap();
        let t = floor.tables.into_iter().find(|t| t.id == T4).unwrap();
        (t.status, t.booking_id, t.booking_status)
    };
    // The plan says what the table says: free, for anybody.
    assert_eq!(shown(&core), ("free".into(), None, None));
    // Somebody else sits down there: not under the first party's name.
    let said = |status, at| {
        held::set_table_state_local(&core.store, T4, Some(status), None, false, at).unwrap()
    };
    said("seated", Some("2099-12-31T18:00:00Z"));
    assert_eq!(shown(&core), ("seated".into(), None, None));
    said("free", None);
    core.cart_add(Some(T4.into()), STEAK.into(), "Steak".into(), 15_000)
        .unwrap();
    core.fire_ticket(
        Some(T4.into()),
        None,
        None,
        Some(4),
        Some(NADINE.into()),
        None,
    )
    .await
    .unwrap();
    core.clear_table(T4.into()).await.unwrap();
    assert!(!nowhere(&core));
}

/// The party sat down, here or on another device, while the move sheet was
/// open: a sitting party is not coming later.
#[tokio::test]
async fn a_seated_party_is_not_moved_to_another_time() {
    let later = || Some("2099-12-31T18:00:00Z".to_string());
    // By this till's own queue: said without asking.
    let core = nadine("http://127.0.0.1:1", "free").await;
    core.seat_booking(NADINE.into(), Some(T4.into()))
        .await
        .unwrap();
    let e = core
        .move_booking(NADINE.into(), later(), None, vec![], false)
        .await
        .unwrap_err();
    let CoreError::Validation { detail, .. } = e else {
        panic!("{e:?}")
    };
    assert_eq!(detail, words(&core, "bookings.already_seated"));
    // By another device: the server's refusal, in the till's words.
    let (_stub, core) = desk(|_| {
        StubResponse::json(
            409,
            json!({ "error": "Conflict: The party is already seated", "code": "BOOKING_SEATED" }),
        )
    })
    .await;
    core.set_locale("ar".into());
    let e = core
        .move_booking(NADINE.into(), later(), None, vec![], false)
        .await
        .unwrap_err();
    let CoreError::Validation { detail, .. } = e else {
        panic!("{e:?}")
    };
    assert_eq!(detail, words(&core, "bookings.already_seated"));
}

// ── "Not here yet" ───────────────────────────────────────────────────────────

fn undone(core: &MadarCore) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == "unseat_booking")
        .map(|i| serde_json::from_str::<Value>(&i.payload).unwrap())
        .collect()
}

/// Seated at T5 by mistake, booked at T4: one tap and she is waited for again
/// at T4, twice is once, and she can be seated when she comes.
#[tokio::test]
async fn a_party_seated_by_mistake_waits_again() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    // Nobody sat yet: nothing to take back.
    assert!(core.unseat_booking(NADINE.into(), false).await.unwrap());
    core.seat_booking(NADINE.into(), Some(T5.into()))
        .await
        .unwrap();
    let said = core.unseat_check(NADINE.into()).unwrap();
    assert_eq!((said.table_label.as_str(), said.owed), ("T5", None));
    for _ in 0..2 {
        assert!(core.unseat_booking(NADINE.into(), false).await.unwrap());
    }
    let ops = undone(&core);
    assert_eq!(ops.len(), 1, "once");
    assert_eq!(ops[0]["request"], json!({}));
    assert_eq!(status_of(&core, T5), "free");
    let b = core.list_arrivals().unwrap().remove(0);
    assert_eq!((b.status.as_str(), b.needs_table), ("confirmed", false));
    assert_eq!(b.table_ids, vec![T4.to_string()]);
    let reserved = |id: &str| {
        let t = core.floor_layout().unwrap().tables;
        let t = t.into_iter().find(|t| t.id == id).unwrap();
        (t.booking_id, t.booking_status)
    };
    assert_eq!(
        reserved(T4),
        (Some(NADINE.into()), Some("confirmed".into()))
    );
    assert_eq!(reserved(T5).0, None);
    // A pull in between shows the same.
    core.reapply_pending_floor_ops();
    assert_eq!(status_of(&core, T5), "free");
    core.seat_booking(NADINE.into(), None).await.unwrap();
    assert_eq!(status_of(&core, T4), "seated");
    assert_eq!(core.list_arrivals().unwrap()[0].status, "seated");
    assert_eq!(queued(&core).len(), 2);
}

/// A server released before the undo does not know the op, nor the arrival. It
/// is kept and shown among the refused, never dropped, and what was queued
/// behind it goes: the sale, and the party seated again.
#[tokio::test]
async fn an_older_server_loses_nothing_and_blocks_nothing() {
    use std::sync::atomic::{AtomicBool, Ordering};
    let up = std::sync::Arc::new(AtomicBool::new(false));
    let link = up.clone();
    let stub = Stub::start(move |r| {
        if !link.load(Ordering::SeqCst) {
            return Some(StubResponse::hangup());
        }
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let op = r.json()["op"].as_str().unwrap_or("").to_string();
        Some(match op.as_str() {
            "unseat_booking" | "booking_arrived" => StubResponse::text(
                400,
                &format!(r#"{{"error":"Bad request: Json deserialize error: unknown variant `{op}`, expected one of `open_till`, `create_order`"}}"#),
            ),
            _ => StubResponse::json(200, json!({ "id": uuid::Uuid::new_v4().to_string() })),
        })
    })
    .await;
    let core = nadine(&stub.base, "free").await;
    core.api.set_bearer(Some("test-token".into()));
    crate::offline_b_tests::seed_methods(&core);
    grant(
        &core,
        &[
            "bookings.read",
            "bookings.edit",
            "till.open",
            "orders.create",
            "payments.take",
        ],
    );
    core.open_till(1_000, None).await.unwrap();
    core.booking_arrived(NADINE.into()).await.unwrap();
    core.seat_booking(NADINE.into(), Some(T5.into()))
        .await
        .unwrap();
    core.unseat_booking(NADINE.into(), false).await.unwrap();
    core.seat_booking(NADINE.into(), None).await.unwrap();
    crate::offline_b_tests::ring(&core, 1_000, "00000000-0000-0000-0000-0000000000e1", 1_000).await;
    up.store(true, Ordering::SeqCst);
    core.set_online(true);
    for _ in 0..8 {
        let _ = core.store.clear_network_backoff();
        let _ = core.drain_outbox().await;
    }
    let sent: Vec<String> = stub
        .requests("/sync/replay")
        .iter()
        .map(|r| r.json()["op"].as_str().unwrap().to_string())
        .collect();
    let times = |op: &str| sent.iter().filter(|o| *o == op).count();
    assert_eq!(times("seat_booking"), 2, "{sent:?}");
    assert_eq!(times("create_order"), 1, "{sent:?}");
    assert_eq!(times("unseat_booking"), 1, "asked once: {sent:?}");
    let s = core.sync_status();
    assert_eq!(
        (s.pending_outbox, s.dead_outbox),
        (0, 2),
        "nothing waits, and both are kept to be sent again"
    );
}

/// The table has a bill and a cart by now. It is said first; then either
/// nobody is there (the bill stays open, the cart is parked) or somebody else
/// is, and they keep the table and all that is on it.
#[tokio::test]
async fn what_was_ordered_at_a_mistaken_table_is_kept() {
    for keep in [false, true] {
        let core = nadine("http://127.0.0.1:1", "free").await;
        core.seat_booking(NADINE.into(), None).await.unwrap();
        core.cart_add(Some(T4.into()), STEAK.into(), "Steak".into(), 15_000)
            .unwrap();
        let bill = core
            .fire_ticket(
                Some(T4.into()),
                None,
                None,
                Some(4),
                Some(NADINE.into()),
                None,
            )
            .await
            .unwrap()
            .ticket_id;
        core.cart_add(Some(T4.into()), TEA.into(), "Tea".into(), 2_000)
            .unwrap();
        let mut meta = core.cart_meta(Some(T4.into())).unwrap();
        meta.booking_id = Some(NADINE.into());
        core.cart_set_meta(Some(T4.into()), meta).unwrap();
        assert_eq!(
            core.unseat_check(NADINE.into()).unwrap().owed,
            Some(words(&core, "tables.not_here_owed").replace("{table}", "T4"))
        );
        let has_table = core.unseat_booking(NADINE.into(), keep).await.unwrap();
        // She is due and others sit there: hers is to be picked again.
        assert_eq!(has_table, !keep);
        let bills = core.overlay_bills(&core.bill_source()).unwrap();
        let bill = bills.iter().find(|b| b.id == bill).expect("still open");
        let cart = core.cart_lines(Some(T4.into())).unwrap().len();
        let parked = core.list_drafts().unwrap().len();
        assert_eq!(core.cart_meta(Some(T4.into())).unwrap().booking_id, None);
        let b = core.list_arrivals().unwrap().remove(0);
        assert_eq!((b.status.as_str(), b.needs_table), ("confirmed", keep));
        if keep {
            assert_eq!(bill.table_id.as_deref(), Some(T4));
            assert_eq!((cart, parked), (1, 0));
            assert_eq!(undone(&core)[0]["request"], json!({ "keep_table": true }));
            assert_eq!(status_of(&core, T4), "seated");
        } else {
            assert_eq!(bill.table_id, None);
            assert_eq!((cart, parked), (0, 1));
            assert_eq!(status_of(&core, T4), "free");
        }
    }
}

/// Another booking has her table by now: she waits with none, and it is said.
#[tokio::test]
async fn a_table_taken_meanwhile_is_not_promised_again() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    let now = core.corrected_now().rfc3339();
    let mut b = row(NADINE, "Nadine", 4, &[T5], "seated", &now);
    b["seated_at"] = json!(now);
    b["booked_table_ids"] = json!([T4]);
    seed(&core, &[b, row(OMAR, "Omar", 2, &[T4], "confirmed", &now)]);
    held::set_table_state_local(&core.store, T5, Some("seated"), None, false, Some(&now)).unwrap();
    assert!(!core.unseat_booking(NADINE.into(), false).await.unwrap());
    let l = core.list_arrivals().unwrap();
    let nadine = l.iter().find(|b| b.id == NADINE).unwrap();
    assert!(nadine.needs_table && nadine.status == "confirmed");
    assert_eq!(status_of(&core, T5), "free");
    // "Seat at another table" when she comes.
    assert!(!core.seat_options(NADINE.into()).unwrap().options.is_empty());
}

/// Her table was freed on the floor and a walk-in sat down there: taking her
/// seating back is not about them.
#[tokio::test]
async fn a_later_walk_in_keeps_the_table() {
    let core = nadine("http://127.0.0.1:1", "free").await;
    let sat = core.corrected_now() - madar_time::Duration::minutes(40);
    let mut b = row(NADINE, "Nadine", 4, &[T4], "seated", &sat.rfc3339());
    b["seated_at"] = json!(sat.rfc3339());
    seed(&core, &[b]);
    core.seat_table(T4.into(), Some(2)).await.unwrap();
    core.cart_add(Some(T4.into()), TEA.into(), "Tea".into(), 2_000)
        .unwrap();
    assert_eq!(core.unseat_check(NADINE.into()).unwrap().owed, None);
    core.unseat_booking(NADINE.into(), false).await.unwrap();
    assert_eq!(status_of(&core, T4), "seated");
    assert_eq!(core.cart_lines(Some(T4.into())).unwrap().len(), 1);
}

/// Waiting again, so a later time is asked of the server like for any other.
#[tokio::test]
async fn once_waiting_again_the_booking_can_move() {
    let (_stub, core) = desk(|_| {
        StubResponse::json(
            409,
            json!({ "error": "Conflict: x", "code": "BOOKING_TABLE_TAKEN" }),
        )
    })
    .await;
    core.set_online(false);
    core.seat_booking(NADINE.into(), None).await.unwrap();
    core.unseat_booking(NADINE.into(), false).await.unwrap();
    let e = core
        .move_booking(
            NADINE.into(),
            Some("2099-12-31T18:00:00Z".into()),
            None,
            vec![],
            false,
        )
        .await
        .unwrap_err();
    let CoreError::Server { code, .. } = e else {
        panic!("asked, not refused here: {e:?}")
    };
    assert_eq!(code, "BOOKING_TABLE_TAKEN");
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
