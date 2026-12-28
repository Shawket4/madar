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
