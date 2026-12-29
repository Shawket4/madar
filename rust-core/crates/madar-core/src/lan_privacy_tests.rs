//! The privacy step (owner's answer 6, 2026-12-28): a guest's phone, the
//! guest's notes (allergies are written there) and a customer's phone never
//! cross the shop's Wi-Fi in LAN catch-up, nor in a cloud booking event a till
//! relays. Each device gets them from the cloud. A peer's copy never blanks
//! what a device holds, and an old peer's full row is still taken, without
//! its phone and notes.

use std::sync::{Arc, Mutex};

use madar_time::ext::*;
use serde_json::{json, Value};

use crate::lan::LanInbound;
use crate::lan_sync::{self, PeerRow, SyncBody};
use crate::store::Store;
use crate::testkit::{self, Stub, StubResponse};
use crate::MadarCore;

const B: &str = testkit::BRANCH;
const BOOKING: &str = "00000000-0000-0000-0000-0000000b0001";
const CUSTOMER: &str = "00000000-0000-0000-0000-0000000c0001";
/// As the guest typed it, and the digits any copy of it would show.
const PHONE: &str = "+20 100 123 4567";
const DIGITS: &str = "1001234567";
const NOTES: &str = "Nut allergy, birthday cake at nine";
/// What an old peer still sends: another phone and other words.
const OLD_PHONE: &str = "+20 122 333 4444";
const OLD_DIGITS: &str = "1223334444";
const OLD_NOTES: &str = "Window seat please";

/// A booking row as the feed sends it (the server's `BookingView`).
fn booking(
    now: madar_time::OffsetDateTime,
    status: &str,
    phone: &str,
    notes: Option<&str>,
) -> Value {
    let at = |m: i64| (now + madar_time::Duration::minutes(m)).rfc3339();
    json!({
        "id": BOOKING, "branch_id": B, "status": status, "party_size": 4,
        "starts_at": at(0), "ends_at": at(90), "held_from": at(-30),
        "customer_id": CUSTOMER, "guest_name": "Mona Adel", "guest_phone": phone,
        "phone_verified": true, "notes": notes, "source": "public", "locale": "en",
        "section_id": null, "open_ticket_id": null, "table_ids": [], "table_labels": [],
        "needs_table": true, "created_by": null, "cancel_reason": null, "cancelled_by": null,
        "seated_at": null, "completed_at": null, "cancelled_at": null, "no_show_at": null,
        "reminder_sent_at": null, "created_at": at(-600), "updated_at": at(-1),
    })
}

/// A customer row as the feed sends it.
fn customer(name: &str, phone: &str) -> Value {
    json!({
        "id": CUSTOMER, "name": name, "phone": phone,
        "phone_key": crate::customers::phone_key(phone),
        "loyalty_customer_id": null, "is_member": false, "source": "pos",
        "updated_at": "2026-12-28T10:00:00Z", "created_at": "2026-12-01T10:00:00Z",
        "visit_count": 3, "total_spent": 45000, "last_visit_on": "2026-12-20", "profile": null,
        "points_balance": null, "visits_balance": null, "track_balances": null,
    })
}

fn cloud_row(s: &Store, ty: &str, id: &str, seq: i64, v: &Value) {
    s.with_conn(|c| {
        c.execute(
            "INSERT OR REPLACE INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, ?2, ?3, ?4, ?5)",
            rusqlite::params![B, ty, id, seq, v.to_string()],
        )?;
        Ok(())
    })
    .unwrap();
}

fn set_cursor(s: &Store, n: i64) {
    s.kv_put(&format!("{}{B}", crate::sync_pull::K_NEXT), &n.to_string())
        .unwrap();
}

/// The one row of `ty` this device holds.
fn held(s: &Store, ty: &str) -> Value {
    let mut rows = crate::sync_pull::rows_of_type(s, B, ty);
    assert_eq!(rows.len(), 1, "{ty}: {rows:?}");
    rows.remove(0)
}

fn peer_row(ty: &str, id: &str, seq: i64, v: &Value) -> PeerRow {
    PeerRow {
        ty: ty.into(),
        id: id.into(),
        seq,
        data: v.to_string(),
    }
}

/// A booking row as a peer of this release serves it: no phone, no notes.
fn served(v: &Value) -> Value {
    let mut v = v.clone();
    let o = v.as_object_mut().unwrap();
    o.insert("guest_phone".into(), json!(""));
    o.remove("notes");
    v
}

fn bridge(core: &Arc<MadarCore>, heard: Option<Arc<Heard>>) -> crate::LanBridge {
    crate::LanBridge {
        listener: Arc::new(Mutex::new(
            heard.map(|h| h as Arc<dyn crate::realtime::EventListener>),
        )),
        store: core.store.clone(),
        branch_id: B.into(),
        core: Arc::downgrade(core),
    }
}

#[derive(Default)]
struct Heard(Mutex<Vec<String>>);
impl crate::realtime::EventListener for Heard {
    fn on_event(&self, event: crate::realtime::RealtimeEvent) {
        self.0.lock().unwrap().push(event.event_type);
    }
    fn on_connection_changed(&self, _: bool) {}
}

/// A catch-up body as it goes on the Wi-Fi: the signed `SYNC` line the relay
/// writes (`lan.rs` `sync_line`).
fn on_the_wire(body: &Value) -> String {
    let env = crate::lan::SyncEnvelope {
        branch_id: B.into(),
        from: "giver".into(),
        to: Some("asker".into()),
        sent_at_ms: 0,
        body: body.clone(),
    };
    let key = crate::lan::branch_key(
        "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
        B,
    );
    let frame = crate::lan::sign_str(&key, serde_json::to_string(&env).unwrap());
    format!("SYNC {}", serde_json::to_string(&frame).unwrap())
}

/// The giver's digest reaches the asker, and the two answer each other until
/// nothing is left. Every body the GIVER sent, with its line on the wire.
fn catch_up(asker: &crate::LanBridge, giver: &crate::LanBridge) -> Vec<(Value, String)> {
    let mut sent = Vec::new();
    let digest = giver.lan_digest().expect("a digest");
    sent.push((digest.clone(), on_the_wire(&digest)));
    let mut to_giver = asker.lan_sync(&digest);
    for _ in 0..16 {
        let mut to_asker = Vec::new();
        for f in to_giver.drain(..) {
            for r in giver.lan_sync(&f) {
                sent.push((r.clone(), on_the_wire(&r)));
                to_asker.push(r);
            }
        }
        for f in to_asker {
            to_giver.extend(asker.lan_sync(&f));
        }
        if to_giver.is_empty() {
            break;
        }
    }
    sent
}

/// Nothing a person could be reached by, or the guest's own words, in `line`.
fn assert_private(line: &str) {
    for secret in [
        DIGITS,
        OLD_DIGITS,
        "201001234567",
        NOTES,
        OLD_NOTES,
        "allergy",
    ] {
        assert!(!line.contains(secret), "{secret:?} crossed the LAN: {line}");
    }
}

/// The rows a peer served, by type.
fn served_rows(sent: &[(Value, String)], ty: &str) -> Vec<Value> {
    sent.iter()
        .filter_map(
            |(b, _)| match serde_json::from_value::<SyncBody>(b.clone()) {
                Ok(SyncBody::Rows { rows, .. }) => Some(rows),
                _ => None,
            },
        )
        .flatten()
        .filter(|r| r.ty == ty)
        .map(|r| serde_json::from_str(&r.data).unwrap())
        .collect()
}

// ── sending ─────────────────────────────────────────────────────────────────

/// A served booking row and a served customer row carry none of the guest's
/// or customer's contact fields: checked on the signed bytes that cross the
/// Wi-Fi. The rows still travel (name, party, time, status), and land.
#[tokio::test]
async fn a_served_booking_and_customer_row_carry_no_phone_or_notes_on_the_wire() {
    let now = madar_time::OffsetDateTime::now_utc();
    let giver = testkit::offline_core("http://127.0.0.1:1", "").await;
    let asker = testkit::offline_core("http://127.0.0.1:1", "").await;
    cloud_row(
        &giver.store,
        "booking",
        BOOKING,
        11,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    cloud_row(
        &giver.store,
        "customer",
        CUSTOMER,
        12,
        &customer("Mona Adel", PHONE),
    );
    set_cursor(&giver.store, 12);
    set_cursor(&asker.store, 10);

    let sent = catch_up(&bridge(&asker, None), &bridge(&giver, None));
    for (_, line) in &sent {
        assert_private(line);
    }
    let b = served_rows(&sent, "booking");
    assert_eq!(b.len(), 1, "the booking still travels");
    assert_eq!(b[0]["guest_name"], "Mona Adel");
    assert_eq!(b[0]["party_size"], 4);
    assert_eq!(
        b[0]["guest_phone"], "",
        "the one field every till requires: empty"
    );
    assert!(b[0].get("notes").is_none(), "{:?}", b[0]);
    let c = served_rows(&sent, "customer");
    assert_eq!(c.len(), 1, "the customer still travels");
    assert_eq!(c[0]["name"], "Mona Adel");
    assert!(
        c[0].get("phone").is_none() && c[0].get("phone_key").is_none(),
        "{:?}",
        c[0]
    );

    // Both land on the device that was behind.
    assert_eq!(held(&asker.store, "booking")["guest_name"], "Mona Adel");
    assert_eq!(held(&asker.store, "customer")["name"], "Mona Adel");
}

/// A device that served a peer's copy on (its own row, with the phone and
/// notes it kept from the cloud) strips it too: every row leaves through the
/// one function.
#[test]
fn a_peer_copy_served_on_is_stripped_too() {
    let now = madar_time::OffsetDateTime::now_utc();
    let s = Store::open("").unwrap();
    // Held from the cloud, then a peer's newer version over it (seq 0, the
    // seq the peer claimed), keeping this device's phone and notes.
    cloud_row(
        &s,
        "booking",
        BOOKING,
        9,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    s.with_conn(|c| {
        let row = peer_row(
            "booking",
            BOOKING,
            11,
            &served(&booking(now, "seated", PHONE, Some(NOTES))),
        );
        assert_eq!(lan_sync::apply_peer_row(c, B, &row)?, Ok(()));
        let (rows, _, _, _) = lan_sync::rows_page(c, B, 0, 100)?;
        assert_eq!(rows.len(), 1);
        assert_private(&rows[0].data);
        Ok(())
    })
    .unwrap();
}

// ── receiving ───────────────────────────────────────────────────────────────

/// A stripped peer row (this release's) over the cloud copy: the peer's newer
/// status lands, the notes and phone this device holds stay.
#[test]
fn a_stripped_peer_row_never_blanks_the_notes_and_phone_held_from_the_cloud() {
    let now = madar_time::OffsetDateTime::now_utc();
    let s = Store::open("").unwrap();
    cloud_row(
        &s,
        "booking",
        BOOKING,
        9,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    cloud_row(&s, "customer", CUSTOMER, 9, &customer("Mona", PHONE));
    let mut stripped_customer = customer("Mona Adel", PHONE);
    let o = stripped_customer.as_object_mut().unwrap();
    o.remove("phone");
    o.remove("phone_key");
    s.with_conn(|c| {
        let b = peer_row(
            "booking",
            BOOKING,
            11,
            &served(&booking(now, "seated", PHONE, Some(NOTES))),
        );
        assert_eq!(lan_sync::apply_peer_row(c, B, &b)?, Ok(()));
        let cu = peer_row("customer", CUSTOMER, 12, &stripped_customer);
        assert_eq!(lan_sync::apply_peer_row(c, B, &cu)?, Ok(()));
        Ok(())
    })
    .unwrap();
    let b = held(&s, "booking");
    assert_eq!(b["status"], "seated", "the peer's newer version lands");
    assert_eq!(
        (b["guest_phone"].as_str(), b["notes"].as_str()),
        (Some(PHONE), Some(NOTES))
    );
    let c = held(&s, "customer");
    assert_eq!(c["name"], "Mona Adel");
    assert_eq!(c["phone"], PHONE);
    assert_eq!(c["phone_key"], "201001234567");
    assert_eq!(
        crate::customers::search_rows(&[c], "0100 123 4567").len(),
        1,
        "still found by phone"
    );
}

/// An old peer still sends the full row. It is taken (never refused, never
/// dropped), and its phone and notes never overwrite the cloud copy's. A
/// device with no copy takes the row without them: they come from the cloud.
#[test]
fn an_old_peers_full_row_is_taken_but_its_phone_and_notes_are_not() {
    let now = madar_time::OffsetDateTime::now_utc();
    let s = Store::open("").unwrap();
    cloud_row(
        &s,
        "booking",
        BOOKING,
        9,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    cloud_row(&s, "customer", CUSTOMER, 9, &customer("Mona", PHONE));
    s.with_conn(|c| {
        let b = peer_row(
            "booking",
            BOOKING,
            11,
            &booking(now, "seated", OLD_PHONE, Some(OLD_NOTES)),
        );
        assert_eq!(lan_sync::apply_peer_row(c, B, &b)?, Ok(()));
        let cu = peer_row("customer", CUSTOMER, 12, &customer("Mona Adel", OLD_PHONE));
        assert_eq!(lan_sync::apply_peer_row(c, B, &cu)?, Ok(()));
        Ok(())
    })
    .unwrap();
    let b = held(&s, "booking");
    assert_eq!(b["status"], "seated");
    assert_eq!(
        (b["guest_phone"].as_str(), b["notes"].as_str()),
        (Some(PHONE), Some(NOTES))
    );
    let c = held(&s, "customer");
    assert_eq!(
        (c["name"].as_str(), c["phone"].as_str()),
        (Some("Mona Adel"), Some(PHONE))
    );
    assert_eq!(c["phone_key"], "201001234567");

    // No copy here: the row lands, readable, without the peer's phone and notes.
    let fresh = Store::open("").unwrap();
    fresh
        .with_conn(|c| {
            let b = peer_row(
                "booking",
                BOOKING,
                11,
                &booking(now, "confirmed", OLD_PHONE, Some(OLD_NOTES)),
            );
            assert_eq!(lan_sync::apply_peer_row(c, B, &b)?, Ok(()));
            let cu = peer_row("customer", CUSTOMER, 12, &customer("Mona Adel", OLD_PHONE));
            assert_eq!(lan_sync::apply_peer_row(c, B, &cu)?, Ok(()));
            Ok(())
        })
        .unwrap();
    let b = held(&fresh, "booking");
    assert_private(&b.to_string());
    assert_eq!(b["guest_name"], "Mona Adel");
    serde_json::from_value::<madar_api::models::BookingView>(b).expect("every till reads it");
    let c = held(&fresh, "customer");
    assert_private(&c.to_string());
    assert_eq!(c["name"], "Mona Adel");
}

// ── the cloud gives them back ───────────────────────────────────────────────

fn people() -> Value {
    json!([{"id": testkit::TELLER, "user_id": testkit::TELLER, "name": "Sara", "role": "teller",
            "is_active": true, "permissions": ["orders:create"], "capabilities": ["bookings.read"],
            "authz_epoch": 1, "seq": 1}])
}

fn since_of(path: &str) -> Option<i64> {
    path.split("since=")
        .nth(1)
        .and_then(|v| v.split('&').next())
        .and_then(|v| v.parse().ok())
}

/// A server whose snapshot stops at 10 and whose feed then has the booking
/// (11) and the customer (12), in full.
async fn server(now: madar_time::OffsetDateTime) -> Stub {
    let at = (now - madar_time::Duration::days(2)).rfc3339();
    Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let body = match since_of(&r.path) {
            None => {
                let mut data = serde_json::Map::new();
                for t in madar_sync::REQUIRED_TYPES {
                    data.insert(t.to_string(), json!([]));
                }
                data.insert("teller".into(), people());
                json!({"full": true, "next": 10, "has_more": false, "server_time": now.rfc3339(),
                       "types": madar_sync::REQUIRED_TYPES, "data": data, "ledger_window": {"from": at},
                       "protocol": 2, "ledger_retention_hours": 384})
            }
            Some(s) => {
                let changes = if s < 12 {
                    json!([
                        {"seq": 11, "type": "booking", "id": BOOKING, "op": "upsert",
                         "data": booking(now, "confirmed", PHONE, Some(NOTES))},
                        {"seq": 12, "type": "customer", "id": CUSTOMER, "op": "upsert",
                         "data": customer("Mona Adel", PHONE)},
                    ])
                } else {
                    json!([])
                };
                json!({"full": false, "since": s, "next": 12, "has_more": false,
                       "server_time": now.rfc3339(), "protocol": 2, "ledger_retention_hours": 384,
                       "changes": changes})
            }
        };
        Some(StubResponse::json(200, body))
    })
    .await
}

/// A device that only has the stripped peer copy shows the booking at once,
/// with nothing for the phone and notes (never "null"), and is found by name.
/// Its next cloud pull fills them in: the peer's copy (seq 0, its claimed seq
/// beside it) never stops the cloud's row.
#[tokio::test]
async fn a_device_with_only_the_stripped_row_gets_notes_and_phone_from_its_cloud_pull() {
    let now = madar_time::OffsetDateTime::now_utc();
    let s = server(now).await;
    let asker = testkit::online_core(&s.base, "").await;
    asker.pull(true).await.unwrap();
    assert_eq!(
        asker
            .store
            .with_conn(|c| crate::ledger::cursor_of(c, B))
            .unwrap(),
        10
    );

    let giver = testkit::offline_core("http://127.0.0.1:1", "").await;
    cloud_row(
        &giver.store,
        "booking",
        BOOKING,
        11,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    cloud_row(
        &giver.store,
        "customer",
        CUSTOMER,
        12,
        &customer("Mona Adel", PHONE),
    );
    set_cursor(&giver.store, 12);
    catch_up(&bridge(&asker, None), &bridge(&giver, None));

    let arrivals = asker.list_arrivals().unwrap();
    assert_eq!(arrivals.len(), 1, "the booking shows from the LAN copy");
    assert_eq!(arrivals[0].guest_name, "Mona Adel");
    assert_eq!(arrivals[0].guest_phone, "");
    assert_eq!(arrivals[0].notes, None);
    // The floor reads the same row: nothing to show, not an empty note.
    assert_eq!(
        asker.booking_guests().get(BOOKING),
        Some(&crate::held::GuestDetails::default())
    );
    let rows = crate::sync_pull::rows_of_type(&asker.store, B, "customer");
    assert_eq!(
        crate::customers::search_rows(&rows, "Mona").len(),
        1,
        "found by name"
    );
    assert!(crate::customers::search_rows(&rows, "0100 123 4567").is_empty());

    asker.pull(false).await.unwrap();
    let arrivals = asker.list_arrivals().unwrap();
    assert_eq!(arrivals.len(), 1);
    assert_eq!(
        arrivals[0].guest_phone, PHONE,
        "the cloud gives the phone back"
    );
    assert_eq!(arrivals[0].notes.as_deref(), Some(NOTES), "and the notes");
    let floor = asker.booking_guests().remove(BOOKING).unwrap();
    assert_eq!(
        (floor.phone.as_deref(), floor.notes.as_deref()),
        (Some(PHONE), Some(NOTES)),
        "on the floor too"
    );
    let rows = crate::sync_pull::rows_of_type(&asker.store, B, "customer");
    assert_eq!(
        crate::customers::search_rows(&rows, "0100 123 4567").len(),
        1
    );
}

// ── real life (owner, 2026-12-28: the floor and the staff won't match) ──────

/// A device whose cloud pull never comes (left offline all service, its
/// internet never back) works on the stripped LAN rows alone: the booking is
/// listed with nothing for the phone and notes (never "null"), it is updated
/// by a later catch-up, a customer is found by name, and nothing fails.
#[tokio::test]
async fn a_device_whose_cloud_pull_never_comes_still_works_on_the_lan_rows() {
    let now = madar_time::OffsetDateTime::now_utc();
    let lone = testkit::offline_core("http://127.0.0.1:1", "").await;
    let giver = testkit::offline_core("http://127.0.0.1:1", "").await;
    set_cursor(&lone.store, 10);
    cloud_row(
        &giver.store,
        "booking",
        BOOKING,
        11,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    cloud_row(
        &giver.store,
        "customer",
        CUSTOMER,
        12,
        &customer("Mona Adel", PHONE),
    );
    set_cursor(&giver.store, 12);
    for round in 0..3 {
        // The giver hears a newer version from its cloud between rounds.
        if round == 2 {
            let mut later = booking(now, "confirmed", PHONE, Some(NOTES));
            later["party_size"] = json!(6);
            cloud_row(&giver.store, "booking", BOOKING, 13, &later);
            set_cursor(&giver.store, 13);
        }
        catch_up(&bridge(&lone, None), &bridge(&giver, None));
        let arrivals = lone.list_arrivals().expect("Arrivals reads");
        assert_eq!(arrivals.len(), 1, "round {round}");
        let a = &arrivals[0];
        assert_eq!(a.guest_name, "Mona Adel");
        assert_eq!(a.guest_phone, "");
        assert_eq!(a.notes, None);
        let shown = serde_json::to_string(a).unwrap();
        assert!(
            !shown.contains("null\"") && !shown.contains("\"null"),
            "{shown}"
        );
        assert_private(&shown);
    }
    assert_eq!(
        lone.list_arrivals().unwrap()[0].party_size,
        6,
        "the later catch-up lands"
    );
    let rows = crate::sync_pull::rows_of_type(&lone.store, B, "customer");
    assert_eq!(crate::customers::search_rows(&rows, "Mona").len(), 1);
    // A pull that never answers changes nothing either.
    let _ = lone.pull(false).await;
    assert_eq!(lone.list_arrivals().unwrap().len(), 1);
}

/// A branch of old and new devices, in every order: the cloud's copy, an old
/// peer's full row, a new peer's stripped row, and an old device passing on a
/// new peer's copy (stripped, as it stored it). Whatever comes first, the row
/// is readable, a peer's phone or notes are never taken, and once the cloud's
/// copy is here its phone and notes are what the device shows.
#[test]
fn a_mixed_branch_of_old_and_new_devices_works_in_any_order() {
    let now = madar_time::OffsetDateTime::now_utc();
    // (name, seq, data, from the cloud?)
    let steps: Vec<(&str, i64, Value, bool)> = vec![
        (
            "cloud",
            9,
            booking(now, "confirmed", PHONE, Some(NOTES)),
            true,
        ),
        (
            "old peer",
            11,
            booking(now, "seated", OLD_PHONE, Some(OLD_NOTES)),
            false,
        ),
        (
            "new peer",
            12,
            served(&booking(now, "seated", PHONE, Some(NOTES))),
            false,
        ),
        (
            "old relaying new",
            13,
            served(&booking(now, "seated", PHONE, Some(NOTES))),
            false,
        ),
    ];
    let mut orders: Vec<Vec<usize>> = vec![vec![]];
    for _ in 0..steps.len() {
        orders = orders
            .into_iter()
            .flat_map(|o| {
                (0..steps.len())
                    .filter(|i| !o.contains(i))
                    .map(|i| {
                        let mut n = o.clone();
                        n.push(i);
                        n
                    })
                    .collect::<Vec<_>>()
            })
            .collect();
    }
    assert_eq!(orders.len(), 24);
    for order in orders {
        let s = Store::open("").unwrap();
        let mut cloud_seen = false;
        for &i in &order {
            let (_, seq, data, cloud) = &steps[i];
            s.with_conn(|c| {
                if *cloud {
                    crate::sync_pull::upsert_row(c, B, "booking", BOOKING, *seq, data, false)?;
                } else {
                    // Taken, or not newer than what is held: never an error.
                    let _ =
                        lan_sync::apply_peer_row(c, B, &peer_row("booking", BOOKING, *seq, data))?;
                }
                Ok(())
            })
            .unwrap();
            cloud_seen |= *cloud;
            let names: Vec<&str> = order.iter().map(|i| steps[*i].0).collect();
            let b = held(&s, "booking");
            let text = b.to_string();
            assert!(
                !text.contains(OLD_DIGITS) && !text.contains(OLD_NOTES),
                "{names:?}: a peer's phone or notes were taken: {text}"
            );
            if cloud_seen {
                assert_eq!(
                    (b["guest_phone"].as_str(), b["notes"].as_str()),
                    (Some(PHONE), Some(NOTES)),
                    "{names:?}"
                );
            } else {
                assert_eq!(b["guest_phone"], "", "{names:?}");
                assert!(b.get("notes").is_none(), "{names:?}");
            }
            serde_json::from_value::<madar_api::models::BookingView>(b)
                .unwrap_or_else(|e| panic!("{names:?}: unreadable: {e}"));
        }
    }
}

// ── old tills, both ways ────────────────────────────────────────────────────

/// New to old: what this release serves is a `Rows` frame of the same shape,
/// and the booking in it reads with the model every till's Arrivals uses
/// (`guest_phone` is required there, so it is sent empty, never left out).
/// Old to new: an old till's frame, word for word, is read and applied.
#[test]
fn the_rows_frame_reads_both_ways_between_old_and_new_tills() {
    let now = madar_time::OffsetDateTime::now_utc();
    let s = Store::open("").unwrap();
    cloud_row(
        &s,
        "booking",
        BOOKING,
        11,
        &booking(now, "confirmed", PHONE, Some(NOTES)),
    );
    let (rows, tombstones, next_since, done) =
        s.with_conn(|c| lan_sync::rows_page(c, B, 10, 11)).unwrap();
    let frame = serde_json::to_string(&SyncBody::Rows {
        from: 10,
        since: 10,
        until: 11,
        rows,
        tombstones,
        next_since,
        done,
    })
    .unwrap();
    assert_private(&frame);
    // The frame's keys are the ones every till has read since catch-up began.
    let v: Value = serde_json::from_str(&frame).unwrap();
    let mut keys: Vec<&str> = v.as_object().unwrap().keys().map(String::as_str).collect();
    keys.sort_unstable();
    assert_eq!(
        keys,
        [
            "done",
            "from",
            "kind",
            "next_since",
            "rows",
            "since",
            "tombstones",
            "until"
        ]
    );
    let row = &v["rows"][0];
    let mut row_keys: Vec<&str> = row
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    row_keys.sort_unstable();
    assert_eq!(row_keys, ["data", "id", "seq", "type"]);
    let data: Value = serde_json::from_str(row["data"].as_str().unwrap()).unwrap();
    serde_json::from_value::<madar_api::models::BookingView>(data)
        .expect("an old till's Arrivals reads it");

    // An old till's frame, as it sends it: the full row.
    let old = json!({
        "kind": "rows", "from": 10, "since": 10, "until": 11, "next_since": 11, "done": true,
        "tombstones": [],
        "rows": [{"type": "booking", "id": BOOKING, "seq": 11,
                  "data": booking(now, "confirmed", OLD_PHONE, Some(OLD_NOTES)).to_string()}],
    })
    .to_string();
    let body: SyncBody = serde_json::from_str(&old).expect("a new till reads an old till's frame");
    let fresh = Store::open("").unwrap();
    let out = lan_sync::handle(&fresh, B, &body, now.unix_millis()).unwrap();
    assert_eq!(
        (out.rows_applied, out.refused),
        (1, 0),
        "taken, never refused"
    );
    let b = held(&fresh, "booking");
    assert_eq!(b["guest_name"], "Mona Adel");
    assert_private(&b.to_string());
}

// ── cloud booking events a till relays ──────────────────────────────────────

fn relay_of(core: &Arc<MadarCore>, device: &str) -> crate::LanCloudRelay {
    crate::LanCloudRelay {
        lan: Arc::new(Mutex::new(None)),
        branch_id: B.into(),
        store: core.store.clone(),
        device_id: device.into(),
        skew: core.clock_skew_secs.clone(),
        core: std::sync::Weak::new(),
    }
}

/// `(key, data)` of every logged event of `event_type`.
fn logged(core: &MadarCore, event_type: &str) -> Vec<(String, String)> {
    core.store
        .with_conn(|c| {
            let mut st =
                c.prepare("SELECT key, data FROM lan_log WHERE event_type=?1 ORDER BY rowid")?;
            let rows = st
                .query_map([event_type], |r| Ok((r.get(0)?, r.get(1)?)))?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(rows)
        })
        .unwrap()
}

fn cloud_msg(id: &str, data: &str) -> crate::lan::LanMessage {
    crate::lan::LanMessage {
        msg_id: id.into(),
        branch_id: B.into(),
        topic: "bookings".into(),
        event_type: "booking.created".into(),
        data: data.into(),
        hop: 0,
        sender_id: "till-1".into(),
        sent_at_ms: madar_time::OffsetDateTime::now_utc().unix_millis(),
        replay_op: None,
    }
}

/// The key a till before this release files a relayed cloud event under:
/// its content, as heard.
fn old_cloud_key(event_type: &str, data: &str) -> String {
    use sha2::{Digest as _, Sha256};
    let d = Sha256::digest(format!("{event_type}\0{data}").as_bytes());
    let hex: String = d.iter().take(16).map(|b| format!("{b:02x}")).collect();
    format!("cloud:{B}:h{hex}")
}

/// The server's booking event is the full booking. A till that relays it on
/// the LAN relays it, logs it and offers it in catch-up without the phone and
/// notes; the alert's words (who, how many, when) are still there.
#[tokio::test]
async fn a_relayed_cloud_booking_event_carries_no_phone_or_notes() {
    let now = madar_time::OffsetDateTime::now_utc();
    let till = testkit::offline_core("http://127.0.0.1:1", "").await;
    let full = booking(now, "confirmed", PHONE, Some(NOTES)).to_string();
    crate::realtime::CloudRelay::relay(
        &relay_of(&till, "till-1"),
        "7",
        &crate::realtime::RealtimeEvent {
            event_type: "booking.created".into(),
            data: full.clone(),
        },
    );
    let mine = logged(&till, "booking.created");
    assert_eq!(mine.len(), 1);
    assert_private(&mine[0].1);
    let v: Value = serde_json::from_str(&mine[0].1).unwrap();
    assert_eq!(
        (v["guest_name"].as_str(), v["party_size"].as_i64()),
        (Some("Mona Adel"), Some(4))
    );

    // One logged before this release (the full event) is offered without them too.
    let older = lan_sync::LogEntry {
        key: old_cloud_key("booking.changed", &full),
        topic: "bookings".into(),
        event_type: "booking.changed".into(),
        data: full.clone(),
        replay_op: None,
        origin: "till-1".into(),
        sent_at_ms: now.unix_millis(),
    };
    till.store
        .with_conn(|c| lan_sync::log_insert(c, B, &older, now.unix_millis()))
        .unwrap();
    let tablet = testkit::offline_core("http://127.0.0.1:1", "").await;
    let heard = Arc::new(Heard::default());
    let sent = catch_up(&bridge(&tablet, Some(heard.clone())), &bridge(&till, None));
    assert!(
        sent.iter().any(|(b, _)| b["kind"] == "offer"),
        "the events were offered"
    );
    for (_, line) in &sent {
        assert_private(line);
    }
    // Each event once (the older one is also filed under the key it was
    // offered with, as an alias with no effect, so the digests agree).
    let mut got = heard.0.lock().unwrap().clone();
    got.sort();
    assert_eq!(got, ["booking.changed", "booking.created"]);
    for (_, data) in logged(&tablet, "booking.changed")
        .into_iter()
        .chain(logged(&tablet, "booking.created"))
    {
        assert_private(&data);
    }
}

/// One booking event, relayed by an old till (full) and by a new till
/// (stripped), is ONE event on a new tablet, and the tablet keeps no phone or
/// notes of it.
#[tokio::test]
async fn an_old_tills_full_event_and_a_new_tills_copy_are_one_event() {
    let now = madar_time::OffsetDateTime::now_utc();
    let full = booking(now, "confirmed", PHONE, Some(NOTES)).to_string();
    let new_till = testkit::offline_core("http://127.0.0.1:1", "").await;
    crate::realtime::CloudRelay::relay(
        &relay_of(&new_till, "till-2"),
        "7",
        &crate::realtime::RealtimeEvent {
            event_type: "booking.created".into(),
            data: full.clone(),
        },
    );
    let (new_key, new_data) = logged(&new_till, "booking.created").remove(0);

    for new_first in [false, true] {
        let tablet = testkit::offline_core("http://127.0.0.1:1", "").await;
        let heard = Arc::new(Heard::default());
        let b = bridge(&tablet, Some(heard.clone()));
        let old = cloud_msg(&old_cloud_key("booking.created", &full), &full);
        let new = cloud_msg(&new_key, &new_data);
        let (one, two) = if new_first { (new, old) } else { (old, new) };
        b.on_lan_message(&one);
        b.on_lan_message(&two);
        assert_eq!(heard.0.lock().unwrap().len(), 1, "new first: {new_first}");
        for (_, data) in logged(&tablet, "booking.created") {
            assert_private(&data);
        }
    }
}

/// A frame gossiped one hop on carries the LAN copy, whoever sent it first.
#[test]
fn a_gossiped_cloud_booking_event_is_passed_on_without_phone_or_notes() {
    let now = madar_time::OffsetDateTime::now_utc();
    let full = booking(now, "confirmed", PHONE, Some(NOTES)).to_string();
    let msg = cloud_msg(&old_cloud_key("booking.created", &full), &full);
    let on = msg.relayed().expect("one hop more");
    assert_private(&on.data);
    assert_eq!(on.hop, 1);
    let v: Value = serde_json::from_str(&on.data).unwrap();
    assert_eq!(v["guest_name"], "Mona Adel");
}
