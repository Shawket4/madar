//! A booked table that is not free, on the till (phase B4): who is told, what
//! they are offered, and "They're here". The shared vectors cover the times.

use madar_time::ext::*;
use madar_time::Duration;
use serde_json::{json, Value};

use crate::clash::ClashAlertView;
use crate::held;
use crate::stay_tests::{booking, core, floor, put, table, view, NADINE, OMAR, T2, T4, T5};
use crate::MadarCore;

fn alerts(core: &MadarCore) -> Vec<ClashAlertView> {
    core.floor_layout().unwrap().clashes.unwrap_or_default()
}

fn kinds(a: &ClashAlertView) -> Vec<&str> {
    a.choices.iter().map(|c| c.kind.as_str()).collect()
}

fn ops(core: &MadarCore, ty: &str) -> Vec<Value> {
    core.store
        .pending()
        .unwrap()
        .iter()
        .filter(|i| i.op_type == ty)
        .map(|i| serde_json::from_str(&i.payload).unwrap())
        .collect()
}

/// T4 has a party of 30 minutes and Nadine's booking; T2 and T5 are free.
async fn clashing(starts_in: i64, more: Value) -> std::sync::Arc<MadarCore> {
    let core = core().await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", Some(30), json!({ "party_size": 3 })),
            table(&core, T2, "T2", None, json!({ "seats": 2 })),
            table(&core, T5, "T5", None, json!({})),
        ],
    );
    let starts = core.corrected_now() + Duration::minutes(starts_in);
    let mut b = booking(NADINE, "Nadine", starts, &[T4], "confirmed");
    for (k, v) in more.as_object().unwrap() {
        b[k] = v.clone();
    }
    put(&core, "booking", &b);
    core
}

#[tokio::test]
async fn staff_are_told_a_quarter_hour_before_and_offered_what_fits() {
    assert!(alerts(&*clashing(16, json!({})).await).is_empty());
    let core = clashing(14, json!({})).await;
    let told = alerts(&core);
    assert_eq!(told.len(), 1);
    let a = &told[0];
    assert!(!a.urgent && !a.waiting);
    assert_eq!((a.table_id.as_str(), a.guest_name.as_str()), (T4, "Nadine"));
    assert_eq!(kinds(a), ["move_booking", "move_party", "wait"]);
    // Nadine's two fit T2; the three who sit there need T5.
    assert_eq!(a.choices[0].table_id.as_deref(), Some(T2));
    assert_eq!(a.choices[1].table_id.as_deref(), Some(T5));
    assert_eq!(a.chosen, None);
}

#[tokio::test]
async fn a_guest_who_chose_the_table_is_asked_first() {
    let core = clashing(14, json!({ "table_chosen": true })).await;
    let a = alerts(&core).remove(0);
    assert_eq!(kinds(&a), ["move_party", "ask_then_move_booking", "wait"]);
    assert!(a.chosen.is_some());
    core.set_locale("ar".into());
    let ar = alerts(&core).remove(0);
    assert_ne!(ar.headline, a.headline);
    assert_ne!(ar.chosen, a.chosen);
}

/// A table somebody else has booked in their time is not offered, and the room
/// can be full: there is still something to press.
#[tokio::test]
async fn a_full_room_leaves_waiting() {
    let core = clashing(14, json!({})).await;
    let soon = core.corrected_now() + Duration::minutes(20);
    put(
        &core,
        "booking",
        &booking(OMAR, "Omar", soon, &[T2, T5], "confirmed"),
    );
    let a = alerts(&core).remove(0);
    assert_eq!(kinds(&a), ["wait"]);
    // Said once and seen; not again until it is worse.
    core.clash_wait(NADINE.into()).unwrap();
    assert!(alerts(&core)[0].waiting);
    core.booking_arrived(NADINE.into()).await.unwrap();
    let a = alerts(&core).remove(0);
    assert!(a.urgent && !a.waiting, "they are here now");
    core.clash_wait(NADINE.into()).unwrap();
    assert!(alerts(&core)[0].waiting);
    // Said for a booking with no alert, or none at all: nothing happens.
    core.clash_wait(OMAR.into()).unwrap();
    core.clash_wait("nobody".into()).unwrap();
    assert_eq!(alerts(&core).len(), 1);
}

/// "They're here" shows at once, is queued once, and is not an answer: they
/// are still to be seated.
#[tokio::test]
async fn an_arrived_guest_stays_on_the_list() {
    let core = clashing(60, json!({})).await;
    assert!(alerts(&core).is_empty());
    for _ in 0..2 {
        core.booking_arrived(NADINE.into()).await.unwrap();
    }
    let sent = ops(&core, "booking_arrived");
    assert_eq!(sent.len(), 1);
    assert!(sent[0]["request"]["arrived_at"].is_string());
    let b = core.list_arrivals().unwrap().remove(0);
    assert_eq!(b.status, "confirmed");
    assert!(b.arrived_at.is_some());
    assert!(alerts(&core)[0].urgent, "somebody is at their table");

    // Seated: no alert, and the word again changes nothing.
    core.give_booking_table(NADINE.into(), T2.into())
        .await
        .unwrap();
    assert!(alerts(&core).is_empty());
    assert_eq!(view(&core, T2).status, "seated");
    let seat = ops(&core, "seat_booking").remove(0);
    assert_eq!(seat["request"]["table_ids"], json!([T2]));
    assert!(seat["request"]["seated_at"].is_string(), "its own time");
    core.booking_arrived(NADINE.into()).await.unwrap();
    assert_eq!(ops(&core, "booking_arrived").len(), 1);
    assert!(core.booking_arrived("nobody".into()).await.is_err());
}

/// The sheet stood open while the table went: nobody is sent to it. Offline a
/// booking that is not at the door stays where it is.
#[tokio::test]
async fn a_table_gone_meanwhile_is_not_given() {
    let core = clashing(14, json!({})).await;
    assert!(core
        .give_booking_table(NADINE.into(), T4.into())
        .await
        .is_err());
    assert!(core
        .give_booking_table(NADINE.into(), T2.into())
        .await
        .is_err());
    core.booking_arrived(NADINE.into()).await.unwrap();
    held::set_table_state_local(&core.store, T2, Some("seated"), None, false, None).unwrap();
    assert!(core
        .give_booking_table(NADINE.into(), T2.into())
        .await
        .is_err());
    assert!(ops(&core, "seat_booking").is_empty());
}

/// Plates only: somebody clears it, and there is no party to move.
#[tokio::test]
async fn plates_are_not_a_party() {
    let core = clashing(5, json!({})).await;
    floor(
        &core,
        &[
            table(&core, T4, "T4", None, json!({ "status": "dirty" })),
            table(&core, T5, "T5", None, json!({})),
        ],
    );
    let a = alerts(&core).remove(0);
    assert_eq!(kinds(&a), ["move_booking", "wait"]);
}

/// Who is on the way, and when they are due, reaches the arrivals list; an
/// older server says none of it.
#[tokio::test]
async fn the_arrivals_list_says_who_is_coming() {
    let core = clashing(20, json!({})).await;
    let b = core.list_arrivals().unwrap().remove(0);
    assert_eq!((b.chosen, b.arrived_at, b.on_the_way), (None, None, None));
    let due = (core.corrected_now() + Duration::minutes(25)).rfc3339();
    let core = clashing(
        20,
        json!({ "table_chosen": true, "on_the_way_at": due, "expected_at": due }),
    )
    .await;
    let b = core.list_arrivals().unwrap().remove(0);
    assert_eq!(b.chosen.as_deref(), Some("Chose this table"));
    let time = core.wall_time(&due);
    assert!(b.on_the_way.unwrap().contains(&time));
}

/// Marked a no-show and an hour late: one tap brings them back, with their name,
/// notes and phone, from this till's own answer and from the server's.
#[tokio::test]
async fn a_no_show_is_brought_back_with_everything_they_told_us() {
    for (starts, ours) in [(-60, true), (-60, false), (-150, false)] {
        let core = core().await;
        if let Some(sess) = core.session.write().unwrap().as_mut() {
            sess.authz = Some(crate::session::AuthzGrants {
                capabilities: vec!["bookings.read".into()],
                ..Default::default()
            });
        }
        floor(&core, &[table(&core, T4, "T4", None, json!({}))]);
        let at = core.corrected_now() + Duration::minutes(starts);
        let mut b = booking(NADINE, "Nadine", at, &[T4], "confirmed");
        b["notes"] = json!("by the window");
        if !ours {
            b["status"] = json!("no_show");
        }
        put(&core, "booking", &b);
        if ours {
            core.no_show_booking(NADINE.into()).unwrap();
            core.no_show_booking(NADINE.into()).unwrap();
            assert_eq!(ops(&core, "no_show_booking").len(), 1);
        }
        let Some(gone) = core.list_arrivals().unwrap().pop() else {
            panic!("{starts}: the same day, wherever this runs");
        };
        assert_eq!(gone.status, "no_show");

        core.booking_arrived(NADINE.into()).await.unwrap();
        let back = core.list_arrivals().unwrap().remove(0);
        assert_eq!(back.status, "confirmed");
        assert_eq!(back.guest_name, "Nadine");
        assert_eq!(back.notes.as_deref(), Some("by the window"));
        assert_eq!(back.guest_phone, "+20 100 123 4567", "their number");
        assert!(back.arrived_at.is_some());
        assert!(alerts(&core).is_empty(), "their own table is free");
        // An older answer of the feed does not undo it before it is sent.
        b["status"] = json!("no_show");
        put(&core, "booking", &b);
        assert_eq!(core.list_arrivals().unwrap()[0].status, "confirmed");
        // Said twice, it is one tap.
        core.booking_arrived(NADINE.into()).await.unwrap();
        assert_eq!(ops(&core, "booking_arrived").len(), 1);
    }
}

/// They left again, and came back again: nothing is swallowed as a repeat.
#[tokio::test]
async fn a_guest_can_be_a_no_show_twice() {
    let core = clashing(-40, json!({})).await;
    for n in 1..=2 {
        core.no_show_booking(NADINE.into()).unwrap();
        assert_eq!(core.list_arrivals().unwrap()[0].status, "no_show");
        assert!(alerts(&core).is_empty());
        std::thread::sleep(std::time::Duration::from_millis(5));
        core.booking_arrived(NADINE.into()).await.unwrap();
        assert_eq!(core.list_arrivals().unwrap()[0].status, "confirmed");
        assert_eq!(ops(&core, "no_show_booking").len(), n);
        assert_eq!(ops(&core, "booking_arrived").len(), n);
    }
}

/// Brought back while a walk-in sits at their table: another one is offered at
/// once, a whole stay long, and taking it seats them.
#[tokio::test]
async fn a_guest_brought_back_to_a_taken_table_is_offered_another() {
    let core = clashing(-80, json!({ "status": "no_show" })).await;
    assert!(alerts(&core).is_empty());
    // T2 fits them better, but only until its own booking.
    let soon = core.corrected_now() + Duration::minutes(40);
    put(
        &core,
        "booking",
        &booking(OMAR, "Omar", soon, &[T2], "confirmed"),
    );
    core.booking_arrived(NADINE.into()).await.unwrap();
    let a = alerts(&core)
        .into_iter()
        .find(|a| a.booking_id == NADINE)
        .unwrap();
    assert!(a.urgent);
    assert_eq!(a.choices[0].kind, "move_booking");
    assert_eq!(a.choices[0].table_id.as_deref(), Some(T5));
    core.give_booking_table(NADINE.into(), T5.into())
        .await
        .unwrap();
    assert_eq!(view(&core, T5).status, "seated");
}

/// Their table went to another booking: they are here with none, which is said
/// and answered the same way. A full room can only wait.
#[tokio::test]
async fn a_guest_brought_back_with_no_table_is_offered_one() {
    let core = clashing(-60, json!({ "status": "no_show" })).await;
    let now = core.corrected_now();
    put(
        &core,
        "booking",
        &booking(
            OMAR,
            "Omar",
            now + Duration::minutes(10),
            &[T4],
            "confirmed",
        ),
    );
    core.booking_arrived(NADINE.into()).await.unwrap();
    assert!(core
        .list_arrivals()
        .unwrap()
        .iter()
        .any(|b| b.id == NADINE && b.table_ids.is_empty()));
    let hers = |core: &MadarCore| {
        alerts(core)
            .into_iter()
            .find(|a| a.booking_id == NADINE)
            .unwrap()
    };
    let a = hers(&core);
    assert!(a.urgent && a.table_id.is_empty() && a.headline.contains("Nadine"));
    assert_eq!(kinds(&a), ["move_booking", "wait"]);
    core.set_locale("ar".into());
    assert_ne!(hers(&core).headline, a.headline);
    assert_ne!(hers(&core).detail, a.detail);
    core.set_locale("en".into());

    for t in [T2, T5] {
        held::set_table_state_local(&core.store, t, Some("seated"), None, false, None).unwrap();
    }
    assert_eq!(kinds(&hers(&core)), ["wait"]);
    core.clash_wait(NADINE.into()).unwrap();
    assert!(hers(&core).waiting);
}

/// "Wait" is about one table: given another that is taken too, they are told.
#[tokio::test]
async fn waiting_for_one_table_does_not_hush_another() {
    let core = clashing(10, json!({})).await;
    core.clash_wait(NADINE.into()).unwrap();
    assert!(alerts(&core)[0].waiting);
    floor(
        &core,
        &[
            table(&core, T4, "T4", None, json!({})),
            table(&core, T5, "T5", Some(30), json!({})),
        ],
    );
    let at = core.corrected_now() + Duration::minutes(10);
    put(
        &core,
        "booking",
        &booking(NADINE, "Nadine", at, &[T5], "confirmed"),
    );
    let a = alerts(&core).remove(0);
    assert_eq!(a.table_id, T5);
    assert!(!a.waiting);
}

/// Seated by mistake and put back: they are waited for again, so the word that
/// they had come goes with the seating. Said after it, it counts; and each word
/// and each seating is its own op, or the outbox would drop the second.
#[tokio::test]
async fn an_arrival_from_before_a_mistaken_seating_is_not_kept() {
    let core = clashing(60, json!({})).await;
    let arrived = || core.list_arrivals().unwrap().remove(0).arrived_at;
    core.booking_arrived(NADINE.into()).await.unwrap();
    assert!(arrived().is_some());
    core.give_booking_table(NADINE.into(), T2.into())
        .await
        .unwrap();
    core.unseat_booking(NADINE.into(), false).await.unwrap();
    assert_eq!(arrived(), None, "nobody has come");
    assert!(alerts(&core).is_empty(), "and nobody is at the door");

    tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    core.booking_arrived(NADINE.into()).await.unwrap();
    assert!(arrived().is_some());
    assert!(alerts(&core)[0].urgent);
    core.give_booking_table(NADINE.into(), T2.into())
        .await
        .unwrap();
    assert_eq!(view(&core, T2).status, "seated");
    let mut ids: Vec<String> = core
        .store
        .pending()
        .unwrap()
        .into_iter()
        .filter(|i| ["booking_arrived", "seat_booking"].contains(&i.op_type.as_str()))
        .map(|i| i.id)
        .collect();
    assert_eq!(ids.len(), 4);
    ids.sort();
    ids.dedup();
    assert_eq!(ids.len(), 4, "one id each");
}
