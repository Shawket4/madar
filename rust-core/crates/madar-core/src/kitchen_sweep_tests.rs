//! Kitchen and LAN on the device (sweep 2026-12, track T6): LAN copies that
//! outlive their ticket (CORE-W2-1, CORE-W2-6), the cloud relay key
//! (CORE-W2-5), routed LAN projections (APPS-W2-5), counter sales on the
//! kitchen (APPS-U1), the kitchen board's Ready lane (APPS-W2-1), a deleted
//! station (APPS-U3), the mirror re-arm (CORE-U7) and routed round chits
//! (TILL-U2).

use std::sync::{Arc, Mutex};

use madar_time::ext::*;

use crate::testkit::{self, Stub, StubResponse};
use crate::{kds, lan, lan_sync, store, MadarCore};

const H: i64 = 3_600_000;

fn uid(label: &str) -> String {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, label.as_bytes()).to_string()
}

fn seed_rows(core: &MadarCore, rows: &[(&str, serde_json::Value)]) {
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
    core.store
        .kv_put(
            &format!("{}{}", crate::sync_pull::K_LAST_FULL, testkit::BRANCH),
            "2026-09-14T08:00:00Z",
        )
        .unwrap();
}

fn seed_methods(core: &MadarCore) {
    core.store
        .kv_put(
            crate::menu::K_PAYMENT_METHODS,
            r##"[{"id":"00000000-0000-0000-0000-0000000000e1","name":"Cash","is_cash":true,"is_active":true,"created_at":"2026-01-01T00:00:00Z"}]"##,
        )
        .unwrap();
}

fn station(id: &str, name: &str, default: bool, printer: Option<&str>) -> serde_json::Value {
    serde_json::json!({ "id": id, "org_id": testkit::ORG, "branch_id": testkit::BRANCH, "name": name,
        "is_default": default, "is_active": true, "sort_order": 0, "printer_ip": printer, "name_translations": {},
        "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z" })
}

/// Grill (not default, a printer at 10.0.0.50) takes the burger by its own
/// route; Bar is the default station, no printer.
fn seed_kitchen(core: &MadarCore, mode: &str) {
    seed_rows(
        core,
        &[(
            "branch_settings",
            serde_json::json!({ "id": testkit::BRANCH, "kitchen_routing_effective": mode,
                "kitchen_stations": [station(&uid("grill"), "Grill", false, Some("10.0.0.50")), station(&uid("bar"), "Bar", true, None)],
                "kitchen_routes": { "items": [{ "menu_item_id": uid("burger"), "station_id": uid("grill") }], "categories": [] } }),
        )],
    );
}

/// A kitchen screen registered at the branch (a synced `device` row of kind `kds`).
fn seed_kitchen_screen(core: &MadarCore) {
    seed_rows(
        core,
        &[(
            "device",
            serde_json::json!({ "id": uid("kds-1"), "code": "K1", "label": "Grill screen", "kind": "kds", "plan_inactive": false }),
        )],
    );
}

fn now_ms() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_millis()
}

fn rfc(ms: i64) -> String {
    madar_time::wire::from_unix_millis(ms).unwrap().rfc3339()
}

fn line(id: &str, bumped: bool) -> kds::KdsLineView {
    kds::KdsLineView {
        id: id.into(),
        name: "Latte".into(),
        qty: 1,
        size_label: None,
        modifiers: vec![],
        notes: None,
        station_id: None,
        station_name: None,
        bumped,
        combo: None,
    }
}

fn lan_ticket(id: &str, created_at_ms: i64, items: Vec<kds::KdsLineView>) -> kds::KdsTicketView {
    kds::KdsTicketView {
        id: id.into(),
        kitchen_ref: None,
        table_label: None,
        round_number: 1,
        source_type: "open_ticket".into(),
        status: "firing".into(),
        created_at: rfc(created_at_ms),
        items,
    }
}

/// Every event the board's listener heard.
#[derive(Default)]
struct Heard(Mutex<Vec<String>>);
impl crate::realtime::EventListener for Heard {
    fn on_event(&self, event: crate::realtime::RealtimeEvent) {
        self.0.lock().unwrap().push(event.event_type);
    }
    fn on_connection_changed(&self, _: bool) {}
}

fn bridge(core: &Arc<MadarCore>, heard: Arc<Heard>) -> crate::LanBridge {
    crate::LanBridge {
        listener: Arc::new(Mutex::new(Some(
            heard as Arc<dyn crate::realtime::EventListener>,
        ))),
        store: core.store.clone(),
        branch_id: testkit::BRANCH.into(),
        core: Arc::downgrade(core),
    }
}

fn offer(entries: Vec<lan_sync::LogEntry>) -> serde_json::Value {
    serde_json::to_value(lan_sync::SyncBody::Offer { entries }).unwrap()
}

fn fired_entry(key: &str, t: &kds::KdsTicketView, sent_at_ms: i64) -> lan_sync::LogEntry {
    lan_sync::LogEntry {
        key: key.into(),
        topic: "kitchen".into(),
        event_type: "kitchen.fired".into(),
        data: serde_json::to_string(t).unwrap(),
        replay_op: None,
        origin: "pos-1".into(),
        sent_at_ms,
    }
}

/// The LAN log entries this device holds of one event type.
fn logged(core: &MadarCore, event_type: &str) -> Vec<lan_sync::LogEntry> {
    core.store
        .with_conn(|c| {
            let mut st = c.prepare(
                "SELECT key, topic, event_type, data, replay_op, origin, sent_at_ms FROM lan_log WHERE event_type=?1 ORDER BY rowid",
            )?;
            let rows = st.query_map([event_type], |r| {
                Ok(lan_sync::LogEntry {
                    key: r.get(0)?,
                    topic: r.get(1)?,
                    event_type: r.get(2)?,
                    data: r.get(3)?,
                    replay_op: r.get(4)?,
                    origin: r.get(5)?,
                    sent_at_ms: r.get(6)?,
                })
            })?;
            Ok(rows.filter_map(Result::ok).collect())
        })
        .unwrap()
}

async fn board_ids(core: &MadarCore) -> Vec<String> {
    core.kds_list(None)
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id)
        .collect()
}

// ── CORE-W2-1: a LAN copy whose ticket has left the feed ────────────────────

/// A tablet switched on in the morning caught up 36 h of fires; every one
/// whose ticket closed more than 12 h ago had left the feed, so nothing ever
/// replaced it: a permanent "firing" ghost, and a chime for each. A fire older
/// than the feed's window is neither shown nor announced.
#[tokio::test]
async fn a_lan_fire_older_than_the_feed_window_never_shows_or_rings() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let heard = Arc::new(Heard::default());
    let b = bridge(&core, heard.clone());
    let now = now_ms();
    let old = lan_ticket(
        &uid("kt-yesterday"),
        now - 20 * H,
        vec![line(&uid("l-y"), false)],
    );
    let fresh = lan_ticket(&uid("kt-now"), now - 60_000, vec![line(&uid("l-n"), false)]);
    lan::LanInbound::lan_sync(
        &b,
        &offer(vec![
            fired_entry("m-old", &old, now - 20 * H),
            fired_entry("m-new", &fresh, now - 60_000),
        ]),
    );
    assert_eq!(
        board_ids(&core).await,
        vec![uid("kt-now")],
        "yesterday's fire is not on the board"
    );
    assert_eq!(
        heard
            .0
            .lock()
            .unwrap()
            .iter()
            .filter(|e| *e == "kitchen.fired")
            .count(),
        1,
        "and only today's is announced"
    );
    // A copy already stored ages out the same way.
    crate::lan_kds_write(
        &core.store,
        &[lan_ticket(
            &uid("kt-13h"),
            now - 13 * H,
            vec![line(&uid("l-13"), false)],
        )],
        now_ms(),
    );
    assert!(board_ids(&core).await.is_empty());
    assert!(
        crate::lan_kds_read(&core.store).is_empty(),
        "and is dropped from storage"
    );
}

/// A ticket the server retired leaves the feed at once (a delete the device
/// records as a tombstone): its LAN copy goes with it.
#[tokio::test]
async fn a_lan_copy_of_a_ticket_that_left_the_feed_gives_way() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let id = uid("kt-retired");
    crate::lan_kds_write(
        &core.store,
        &[lan_ticket(
            &id,
            now_ms() - 60_000,
            vec![line(&uid("l-r"), false)],
        )],
        now_ms(),
    );
    assert_eq!(board_ids(&core).await, vec![id.clone()]);
    core.store
        .with_conn(|c| lan_sync::record_tombstone(c, testkit::BRANCH, "kitchen_ticket", &id, 42))
        .unwrap();
    assert!(board_ids(&core).await.is_empty());
}

/// From madar #21: a LAN copy with every line done leaves the POS board, as a
/// server ticket does when its last bump closes it; it stays for the kitchen
/// screen's Ready lane and Recall (APPS-W2-1).
#[tokio::test]
async fn a_done_lan_copy_leaves_the_pos_board_and_stays_for_recall() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let id = uid("kt-done");
    let l = uid("l-done");
    crate::lan_kds_write(
        &core.store,
        &[lan_ticket(&id, now_ms() - 60_000, vec![line(&l, false)])],
        now_ms(),
    );
    crate::lan_kds_apply_bump(&core.store, &l, true, None, now_ms());
    assert!(
        board_ids(&core).await.is_empty(),
        "done is off the POS board"
    );
    let board = core.kds_board(None).await.unwrap();
    assert_eq!(board.len(), 1, "still on the kitchen screen's read");
    assert!(board[0].finished_at.is_some(), "with when it was finished");
    assert!(board[0].ticket.items.iter().all(|i| i.bumped));
}

/// From madar #21: the same ticket heard again keeps what the cook finished.
#[test]
fn a_resent_lan_ticket_keeps_its_finished_lines() {
    let s = Arc::new(store::Store::open("").unwrap());
    let now = now_ms();
    crate::lan_kds_merge_ticket(
        &s,
        lan_ticket("kt", now, vec![line("a", true), line("b", false)]),
        now,
    );
    crate::lan_kds_merge_ticket(
        &s,
        lan_ticket(
            "kt",
            now,
            vec![line("a", false), line("b", false), line("c", false)],
        ),
        now,
    );
    let v = crate::lan_kds_read(&s);
    assert_eq!(
        v[0].items.iter().map(|l| l.bumped).collect::<Vec<_>>(),
        vec![true, false, false]
    );
    // The finished dish comes off the cart: the next one takes its place, and
    // nobody has made it.
    let mut cola = line("a", false);
    cola.name = "Cola".into();
    crate::lan_kds_merge_ticket(&s, lan_ticket("kt", now, vec![cola]), now);
    assert!(!crate::lan_kds_read(&s)[0].items[0].bumped);
}

// ── CORE-W2-6: a fire the server refused ────────────────────────────────────

/// A round fired while the bill was being settled elsewhere is refused on
/// drain; its LAN copy stayed on every kitchen board for ever. The till that
/// fired it withdraws it (`kitchen.retracted`), and a board drops it whichever
/// of the two it hears first.
#[tokio::test]
async fn a_refused_fire_is_withdrawn_from_every_kitchen_board() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            StubResponse::json(
                422,
                serde_json::json!({ "error": "Cannot add a round to a settled ticket" }),
            )
        })
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let fired = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    for _ in 0..100 {
        let dead = waiter
            .store
            .list_active()
            .unwrap()
            .iter()
            .any(|o| o.id == fired.ticket_id && o.status == "dead");
        if dead {
            break;
        }
        let _ = waiter.drain_outbox().await;
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let fire = logged(&waiter, "kitchen.fired");
    assert_eq!(fire.len(), 1);
    let kt: kds::KdsTicketView = serde_json::from_str(&fire[0].data).unwrap();
    let withdrawn = logged(&waiter, "kitchen.retracted");
    assert_eq!(withdrawn.len(), 1, "the refusal is said on the LAN");
    assert_eq!(withdrawn[0].key, format!("kretract:{}", kt.id));

    // A kitchen screen that heard the fire, then the withdrawal…
    let kitchen = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&kitchen, Arc::new(Heard::default()));
    lan::LanInbound::lan_sync(&b, &offer(fire.clone()));
    assert_eq!(board_ids(&kitchen).await, vec![kt.id.clone()]);
    lan::LanInbound::lan_sync(&b, &offer(withdrawn.clone()));
    assert!(board_ids(&kitchen).await.is_empty(), "drops it");
    // …and one that hears them the other way round never shows it.
    let late = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b2 = bridge(&late, Arc::new(Heard::default()));
    lan::LanInbound::lan_sync(&b2, &offer(withdrawn));
    lan::LanInbound::lan_sync(&b2, &offer(fire));
    assert!(board_ids(&late).await.is_empty());
}

/// The waiter's screen says "Sent to kitchen" or "Not sent yet" by this: with
/// internet the round has gone by the time it answers, without it waits. The
/// server takes a moment here: an answer that did not wait for it fails.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_round_says_whether_it_has_gone() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            std::thread::sleep(std::time::Duration::from_millis(200));
            StubResponse::json(200, serde_json::json!({ "id": uuid::Uuid::new_v4() }))
        })
    })
    .await;
    for online in [true, false] {
        let waiter = if online {
            let core = testkit::online_core(&stub.base, "").await;
            // It signed in with no server: online is what the till believes.
            core.set_online(true);
            core
        } else {
            testkit::offline_core("http://127.0.0.1:1", "").await
        };
        waiter
            .cart_add(None, uid("burger"), "Burger".into(), 5_000)
            .unwrap();
        let fired = waiter
            .fire_ticket(None, None, None, None, None, None)
            .await
            .unwrap();
        assert_eq!(fired.queued_offline, !online, "online: {online}");
    }
}

/// A round the server refuses, and one on a bill it refused, never go by
/// themselves: the waiter is told so, not "Not sent yet".
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_round_the_server_refuses_says_so() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            std::thread::sleep(std::time::Duration::from_millis(200));
            StubResponse::json(
                409,
                serde_json::json!({ "error": "Conflict: Ticket is voided", "code": "TICKET_VOIDED" }),
            )
        })
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    waiter.set_online(true);
    let burger = || {
        waiter
            .cart_add(None, uid("burger"), "Burger".into(), 5_000)
            .unwrap();
    };
    burger();
    let round = waiter
        .add_ticket_round(None, uid("voided-bill"))
        .await
        .unwrap();
    assert!(
        round.refused && round.queued_offline,
        "{:?}",
        waiter.list_outbox()
    );
    burger();
    let fired = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    assert!(fired.refused);
    burger();
    let next = waiter
        .add_ticket_round(None, fired.ticket_id)
        .await
        .unwrap();
    assert!(next.refused, "held behind the refused bill");

    let away = testkit::offline_core("http://127.0.0.1:1", "").await;
    away.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let waits = away
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    assert!(waits.queued_offline && !waits.refused);
}

/// Throwing away a dead fire withdraws it too (the refusal may have come
/// before this build, or the op died while the relay was down).
#[tokio::test]
async fn discarding_a_dead_fire_withdraws_it() {
    let waiter = testkit::offline_core("http://127.0.0.1:1", "").await;
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let fired = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let seq = waiter
        .store
        .list_active()
        .unwrap()
        .iter()
        .find(|o| o.id == fired.ticket_id)
        .unwrap()
        .seq;
    waiter.store.mark_dead(seq, "refused").unwrap();
    assert!(waiter
        .discard_outbox_item(fired.ticket_id.clone(), None)
        .unwrap());
    assert_eq!(logged(&waiter, "kitchen.retracted").len(), 1);
}

// ── CORE-W2-5: the cloud relay key ──────────────────────────────────────────

fn cloud_msg(id: &str, event_type: &str, data: &str) -> lan::LanMessage {
    lan::LanMessage {
        msg_id: id.into(),
        branch_id: testkit::BRANCH.into(),
        topic: "bookings".into(),
        event_type: event_type.into(),
        data: data.into(),
        hop: 0,
        sender_id: "till-1".into(),
        sent_at_ms: now_ms(),
        replay_op: None,
    }
}

/// The relay keyed a cloud event by the SSE id, which restarts at 1 with the
/// backend: after a deploy a new delivery order under an id a booking used
/// yesterday was dropped by every LAN-only tablet as "already seen". The key
/// is the event's content now, whoever relays it.
#[tokio::test]
async fn a_cloud_event_under_a_reused_sse_id_still_reaches_a_lan_only_tablet() {
    let tablet = testkit::offline_core("http://127.0.0.1:1", "").await;
    let heard = Arc::new(Heard::default());
    let b = bridge(&tablet, heard.clone());
    let old_key = format!("cloud:{}:7", testkit::BRANCH);
    lan::LanInbound::on_lan_message(
        &b,
        &cloud_msg(&old_key, "booking.created", r#"{"id":"booking-a"}"#),
    );
    lan::LanInbound::on_lan_message(
        &b,
        &cloud_msg(&old_key, "delivery.created", r#"{"id":"order-b"}"#),
    );
    assert_eq!(
        *heard.0.lock().unwrap(),
        vec!["booking.created", "delivery.created"]
    );

    // The till relaying side: two events under one reused id are two log rows,
    // and the same event relayed by two tills is one.
    let till = testkit::offline_core("http://127.0.0.1:1", "").await;
    let relay = crate::LanCloudRelay {
        lan: Arc::new(Mutex::new(None)),
        branch_id: testkit::BRANCH.into(),
        store: till.store.clone(),
        device_id: "till-1".into(),
        skew: till.clock_skew_secs.clone(),
        core: std::sync::Weak::new(),
    };
    let ev = |t: &str, d: &str| crate::realtime::RealtimeEvent {
        event_type: t.into(),
        data: d.into(),
    };
    crate::realtime::CloudRelay::relay(
        &relay,
        "7",
        &ev("booking.created", r#"{"id":"booking-a"}"#),
    );
    crate::realtime::CloudRelay::relay(&relay, "7", &ev("delivery.created", r#"{"id":"order-b"}"#));
    let keys: Vec<String> = logged(&till, "booking.created")
        .into_iter()
        .chain(logged(&till, "delivery.created"))
        .map(|e| e.key)
        .collect();
    assert_eq!(keys.len(), 2, "{keys:?}");
    // A new till's relay of the booking reaches the tablet under its content key:
    // the tablet has it already (from the old till's relay) and stays quiet.
    let booking = logged(&till, "booking.created").remove(0);
    lan::LanInbound::on_lan_message(
        &b,
        &cloud_msg(&booking.key, "booking.created", r#"{"id":"booking-a"}"#),
    );
    assert_eq!(
        heard.0.lock().unwrap().len(),
        2,
        "one event, one effect, whoever relayed it"
    );
}

// ── CORE-U7: the mirror backup re-arms ──────────────────────────────────────

/// A peer's later tap was not recorded when the earlier backup row for that
/// line had been sent (`acked`) or was being sent (`inflight`): if the peer
/// then died, the backup held the wrong direction.
#[test]
fn a_later_tap_rearms_a_mirror_backup_already_sent() {
    let s = store::Store::open("").unwrap();
    let op = |dir: &str| store::NewOutboxOp {
        id: "lanmirror:kline:L1".into(),
        op_type: "lan_mirror".into(),
        idempotency_key: "kline:L1".into(),
        payload: format!(r#"{{"op":"{dir}_kitchen_item","item_id":"L1"}}"#),
        event_at: "2026-12-12T10:00:00Z".into(),
        ..Default::default()
    };
    let row = |s: &store::Store| -> (String, String) {
        s.with_conn(|c| {
            Ok(c.query_row(
                "SELECT status, payload FROM outbox WHERE id='lanmirror:kline:L1'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )?)
        })
        .unwrap()
    };
    s.upsert_mirror(&op("bump")).unwrap();
    for sent in ["inflight", "acked"] {
        s.with_conn(|c| {
            Ok(c.execute(
                "UPDATE outbox SET status=?1 WHERE id='lanmirror:kline:L1'",
                [sent],
            )?)
        })
        .unwrap();
        let dir = if sent == "inflight" { "unbump" } else { "bump" };
        s.upsert_mirror(&op(dir)).unwrap();
        let (status, payload) = row(&s);
        assert_eq!(status, "pending", "after {sent}");
        assert!(
            payload.contains(&format!("\"{dir}_kitchen_item\"")),
            "after {sent}: {payload}"
        );
    }
}

// ── CORE-W2-1: own queue past the window ─────────────────────────────────────

/// A still-queued op older than the window is not put in the LAN log: every
/// peer would refuse it, and it would be pruned and logged again each digest.
#[tokio::test]
async fn an_own_queued_op_past_the_window_is_not_offered() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    for (id, age) in [("old", 40 * H), ("new", 60_000)] {
        core.store
            .enqueue(&store::NewOutboxOp {
                id: id.into(),
                op_type: "bump_kitchen".into(),
                idempotency_key: format!("{id}:bump"),
                payload: serde_json::json!({ "item_id": uid(id) }).to_string(),
                event_at: rfc(now_ms() - age),
                user_id: Some(testkit::TELLER.into()),
                ..Default::default()
            })
            .unwrap();
    }
    core.lan_log_own_queue();
    let keys: Vec<String> = logged(&core, "kitchen.item_bumped")
        .into_iter()
        .map(|e| e.key)
        .collect();
    assert_eq!(keys, vec![format!("{}{}", lan_sync::LINE_KEY, uid("new"))]);
}

// ── APPS-W2-5: routed LAN projections ───────────────────────────────────────

/// Every LAN fire carried no station and no table: a non-default kitchen
/// screen saw none of them and the default one got every line. Routed as the
/// server routes it now, with the table's name.
#[tokio::test]
async fn a_fired_round_reaches_the_lan_routed_and_with_its_table() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_kitchen(&core, "kds");
    let table = uid("t4");
    crate::held::save_floor(
        &core.store,
        "[]",
        &serde_json::json!([{ "id": table, "label": "T4" }]).to_string(),
    )
    .unwrap();
    core.cart_add(Some(table.clone()), uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.cart_add(Some(table.clone()), uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    core.fire_ticket(Some(table), None, None, None, None, None)
        .await
        .unwrap();
    let fire = logged(&core, "kitchen.fired");
    assert_eq!(fire.len(), 1);
    let t: kds::KdsTicketView = serde_json::from_str(&fire[0].data).unwrap();
    assert_eq!(t.table_label.as_deref(), Some("T4"));
    let by_name: Vec<(String, Option<String>, Option<String>)> = t
        .items
        .iter()
        .map(|l| (l.name.clone(), l.station_id.clone(), l.station_name.clone()))
        .collect();
    assert_eq!(
        by_name,
        vec![
            ("Burger".into(), Some(uid("grill")), Some("Grill".into())),
            ("Cola".into(), Some(uid("bar")), Some("Bar".into())),
        ]
    );
}

/// A round added while the internet is down reaches the kitchen screens
/// under the number the server will give it, so the cook sees an addition.
#[tokio::test]
async fn an_added_round_reaches_the_lan_under_its_number() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_kitchen(&core, "kds");
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    for _ in 0..2 {
        core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        core.add_ticket_round(None, bill.clone()).await.unwrap();
    }
    let rounds: Vec<i32> = logged(&core, "kitchen.fired")
        .iter()
        .map(|e| {
            serde_json::from_str::<kds::KdsTicketView>(&e.data)
                .unwrap()
                .round_number
        })
        .collect();
    assert_eq!(rounds, vec![1, 2, 3]);
}

// ── APPS-U1: a counter sale on the kitchen ──────────────────────────────────

/// A counter sale never reached a kitchen screen: the server skipped replayed
/// sales and the LAN carried waiter fires only. At a branch with kitchen
/// screens the till now puts the sale on the LAN at once, under the ids the
/// server derives from the sale's key; at a `till` branch nothing changes.
#[tokio::test]
async fn a_counter_sale_reaches_the_kitchen_screens_over_the_lan() {
    // Review S3: only where a kitchen screen is registered (a `kds` device),
    // not merely `kds` mode from printer stations.
    for (mode, screen, expect) in [
        ("kds", true, true),
        ("both", true, true),
        ("kds", false, false),
        ("till", true, false),
        ("off", true, false),
    ] {
        let mode_label = format!("{mode}/screen={screen}");
        let mode = mode_label.as_str();
        let core = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_methods(&core);
        seed_kitchen(&core, mode.split('/').next().unwrap());
        if screen {
            seed_kitchen_screen(&core);
        }
        core.open_till(0, None).await.unwrap();
        core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        let receipt = core
            .checkout(
                None,
                crate::checkout::CheckoutInput {
                    sold_by: None,
                    serve_split: None,
                    payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
                    amount_tendered_minor: 1_000,
                    tip_minor: 0,
                    tip_payment_method_id: None,
                    customer_name: None,
                    notes: None,
                    splits: vec![],
                    loyalty_customer_id: None,
                    dine_in: false,
                    customer_id: None,
                    loyalty_redemptions: vec![],
                },
            )
            .await
            .unwrap();
        let fire = logged(&core, "kitchen.fired");
        if !expect {
            assert!(fire.is_empty(), "{mode}: nothing on the LAN");
            continue;
        }
        assert_eq!(fire.len(), 1, "{mode}");
        let t: kds::KdsTicketView = serde_json::from_str(&fire[0].data).unwrap();
        assert_eq!(
            Some(t.id.clone()),
            kds::derive_kitchen_ticket_id(&receipt.local_order_id),
            "{mode}: the server's id"
        );
        assert_eq!(t.source_type, "order");
        assert_eq!(
            t.kitchen_ref,
            receipt.order_ref.clone().filter(|r| !r.is_empty()),
            "{mode}: the sale's ref, as the server's"
        );
        assert_eq!(
            t.items[0].station_id.as_deref(),
            Some(uid("bar").as_str()),
            "{mode}: routed"
        );
        assert!(
            fire[0].replay_op.is_none(),
            "the sale itself rides the LAN as its own op"
        );
    }
}

// ── APPS-W2-1: the kitchen screen's read ────────────────────────────────────

fn synced_ticket(
    label: &str,
    closed_ago_min: Option<i64>,
    reason: Option<&str>,
) -> serde_json::Value {
    let now = madar_time::OffsetDateTime::now_utc();
    let mut t = madar_api::models::KitchenTicketView {
        id: uuid::Uuid::parse_str(&uid(label)).unwrap(),
        status: if closed_ago_min.is_some() {
            "ready".into()
        } else {
            "firing".into()
        },
        created_at: (now - madar_time::Duration::minutes(40)).rfc3339_z(),
        items: vec![madar_api::models::KitchenTicketItemView {
            id: uuid::Uuid::parse_str(&uid(&format!("{label}-line"))).unwrap(),
            qty: 1,
            bumped: closed_ago_min.is_some(),
            ..Default::default()
        }],
        ..Default::default()
    };
    if let Some(m) = closed_ago_min {
        t.closed_at = Some(Some((now - madar_time::Duration::minutes(m)).rfc3339_z()));
        t.close_reason = Some(reason.map(str::to_string));
    }
    serde_json::to_value(&t).unwrap()
}

/// The Expo's Ready lane and Recall need a ticket the kitchen finished; the
/// only read dropped every closed ticket, and the server closes a ticket in
/// the same statement that makes it ready. The kitchen screen's read keeps
/// what the kitchen finished in the last half hour.
#[tokio::test]
async fn the_kitchen_read_keeps_what_the_kitchen_finished_for_half_an_hour() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(
        &core,
        &[
            ("kitchen_ticket", synced_ticket("open", None, None)),
            (
                "kitchen_ticket",
                synced_ticket("bumped-1", Some(1), Some("bumped")),
            ),
            (
                "kitchen_ticket",
                synced_ticket("bumped-31", Some(31), Some("bumped")),
            ),
            (
                "kitchen_ticket",
                synced_ticket("settled-1", Some(1), Some("settled")),
            ),
        ],
    );
    assert_eq!(
        board_ids(&core).await,
        vec![uid("open")],
        "the POS board is unchanged"
    );
    let board = core.kds_board(None).await.unwrap();
    let got: Vec<(String, bool)> = board
        .iter()
        .map(|b| (b.ticket.id.clone(), b.finished_at.is_some()))
        .collect();
    assert_eq!(got.len(), 2, "{got:?}");
    assert!(got.contains(&(uid("open"), false)));
    assert!(got.contains(&(uid("bumped-1"), true)));
}

// ── PR #21: an acked bump holds until the pull reaches it ───────────────────

/// Between a bump's ack and the pull that brings the closed ticket, the synced
/// row still showed the line open: a finished ticket flashed back. The ack's
/// `X-Madar-Sync-Seq` is kept, and the tap stays until the cursor reaches it.
#[tokio::test]
async fn an_acked_bump_stays_until_the_feed_reaches_it() {
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| StubResponse::text(204, "").with_header("x-madar-sync-seq", "100"))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_rows(
        &core,
        &[("kitchen_ticket", synced_ticket("open", None, None))],
    );
    let l = uid("open-line");
    let cursor_key = format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH);
    core.store.kv_put(&cursor_key, "50").unwrap();
    core.kds_bump(l.clone()).await.unwrap();
    for _ in 0..100 {
        let _ = core.drain_outbox().await;
        if core.store.pending().unwrap().is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let open = |v: Vec<kds::KdsTicketView>| {
        v.iter()
            .flat_map(|t| t.items.iter())
            .filter(|i| i.id == l && !i.bumped)
            .count()
    };
    assert_eq!(
        open(core.kds_list(None).await.unwrap()),
        0,
        "acked, the feed not there yet: still done"
    );
    core.store.kv_put(&cursor_key, "100").unwrap();
    assert_eq!(
        open(core.kds_list(None).await.unwrap()),
        1,
        "the feed reached it: the synced row decides"
    );
}

// ── APPS-U3: a line whose station was deleted ───────────────────────────────

/// A line routed to a station deleted since showed on no board. A board bound
/// to the default station takes it.
#[tokio::test]
async fn a_line_on_a_deleted_station_shows_on_the_default_station() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_kitchen(&core, "kds");
    let mut t = synced_ticket("orphan", None, None);
    t["items"][0]["station_id"] = serde_json::Value::String(uid("deleted-station"));
    seed_rows(&core, &[("kitchen_ticket", t)]);
    let at_bar: Vec<String> = core
        .kds_list(Some(uid("bar")))
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id)
        .collect();
    assert_eq!(at_bar, vec![uid("orphan")]);
    assert!(core.kds_list(Some(uid("grill"))).await.unwrap().is_empty());
}

// ── TILL-U2: a fired round's chits go to the station printers ───────────────

/// The automatic chit of a fired round went to the till's own printer for
/// every dish (and nowhere when the till had none), while the per-line button
/// routed. Each dish goes to its station's printer now, else the till's.
#[tokio::test]
async fn a_fired_rounds_chits_go_to_each_dishs_station_printer() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_kitchen(&core, "kds");
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    let lines = core.cart_lines(None).unwrap();
    let targets: Vec<Option<String>> = lines
        .into_iter()
        .flat_map(|l| {
            core.kitchen_round_chits(
                l,
                Some("T4".into()),
                None,
                42,
                crate::receipt::PrinterBrand::Epson,
                Some("Allergy: nuts".into()),
                Some(" ".into()),
            )
        })
        .map(|c| {
            assert_eq!(
                c.chit.top_notes,
                ["Allergy: nuts"],
                "each carries the order's note"
            );
            c.target.host
        })
        .collect();
    assert_eq!(
        targets,
        vec![Some("10.0.0.50".to_string()), None],
        "burger to the grill printer, cola to the till"
    );
}

/// A section's printer is a network one: 576 dots and a cutter, also when the
/// till itself prints on a 58 mm Bluetooth portable.
#[tokio::test]
async fn a_station_slip_is_drawn_for_the_stations_printer() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_kitchen(&core, "kds");
    core.set_device_printer_transport("bluetooth".into())
        .unwrap();
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    let drawn: Vec<(bool, bool, u32)> = core
        .cart_lines(None)
        .unwrap()
        .into_iter()
        .flat_map(|l| {
            let epson = crate::receipt::PrinterBrand::Epson;
            core.kitchen_round_chits(l, None, None, 42, epson, None, None)
        })
        .map(|c| {
            let b = &c.bytes;
            let across = (u32::from(b[6]) + (u32::from(b[7]) << 8)) * 8;
            let cut = b.ends_with(&[0x1D, b'V', 0x41, 0x05]);
            (c.target.is_till(), cut, across)
        })
        .collect();
    assert_eq!(drawn, [(false, true, 576), (true, false, 384)]);
}

// ── Review round 1 (2026-12-12) ─────────────────────────────────────────────

/// The `kretract:` keys this device logged.
fn withdrawn(core: &MadarCore) -> Vec<String> {
    logged(core, "kitchen.retracted")
        .into_iter()
        .map(|e| e.key)
        .collect()
}

/// Drain until the op is no longer pending (dead or acked), with the retry
/// budget all but spent so one more failure is the last: the count, and the
/// time it has been failing at the server (`K_DEAD_AFTER_MS`).
async fn drain_to_the_end(core: &Arc<MadarCore>, id: &str, spend_budget: bool) {
    if spend_budget {
        core.store
            .with_conn(|c| {
                Ok(c.execute(
                    "UPDATE outbox SET attempts = ?1, next_attempt_at = 0, failing_since = ?3 WHERE id = ?2",
                    rusqlite::params![
                        crate::K_MAX_RETRIES - 1,
                        id,
                        now_ms() - crate::K_DEAD_AFTER_MS - 1_000
                    ],
                )?)
            })
            .unwrap();
    }
    for _ in 0..100 {
        let _ = core.drain_outbox().await;
        let st = core
            .store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.id == id)
            .map(|o| o.status);
        if st.as_deref() != Some("pending") && st.as_deref() != Some("inflight") {
            return;
        }
        core.store
            .with_conn(|c| {
                Ok(c.execute("UPDATE outbox SET next_attempt_at = 0 WHERE id = ?1", [id])?)
            })
            .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
}

/// B1: a backend that answers 5xx for a few minutes made every queued fire
/// and counter sale exhaust its retries and withdraw itself from the kitchen
/// boards while the kitchen still had to make it. A transient failure says
/// nothing about whether the ticket will exist: nothing is withdrawn.
#[tokio::test]
async fn a_five_minute_5xx_spell_takes_nothing_off_the_boards() {
    let stub = Stub::start(|req| {
        req.path
            .starts_with("/sync/replay")
            .then(|| StubResponse::text(503, "busy"))
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    seed_methods(&waiter);
    seed_kitchen(&waiter, "kds");
    seed_kitchen_screen(&waiter);
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let fired = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    drain_to_the_end(&waiter, &fired.ticket_id, true).await;
    let st = waiter
        .store
        .list_active()
        .unwrap()
        .into_iter()
        .find(|o| o.id == fired.ticket_id)
        .map(|o| o.status);
    assert_eq!(st.as_deref(), Some("dead"), "the retries ran out");
    assert!(
        withdrawn(&waiter).is_empty(),
        "but the fire stays on the boards"
    );
}

/// B1: a counter sale is withdrawn only when the server definitively refused
/// it (a coded 4xx), never because the server was unreachable or erroring.
#[tokio::test]
async fn a_counter_sale_is_withdrawn_only_when_refused_outright() {
    for (status, expect) in [(422u16, 1usize), (503, 0)] {
        let stub = Stub::start(move |req| {
            req.path.starts_with("/sync/replay").then(|| {
                if req.body.contains("create_order") {
                    StubResponse::json(
                        status,
                        serde_json::json!({ "error": "refused", "code": "VALIDATION" }),
                    )
                } else {
                    StubResponse::json(
                        200,
                        serde_json::json!({ "id": uuid::Uuid::new_v4().to_string() }),
                    )
                }
            })
        })
        .await;
        let till = testkit::online_core(&stub.base, "").await;
        seed_methods(&till);
        seed_kitchen(&till, "kds");
        seed_kitchen_screen(&till);
        till.open_till(0, None).await.unwrap();
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        let receipt = till.checkout(None, cash_sale()).await.unwrap();
        assert_eq!(logged(&till, "kitchen.fired").len(), 1);
        drain_to_the_end(&till, &receipt.local_order_id, status >= 500).await;
        assert_eq!(withdrawn(&till).len(), expect, "status {status}");
    }
}

/// A counter sale voided while the internet is down leaves the kitchen
/// screens that heard it over the shop's network at once, as a voided bill
/// does; a sale that stands stays to be cooked.
#[tokio::test]
async fn a_sale_voided_offline_leaves_the_kitchen_screens() {
    for voided in [false, true] {
        let till = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_methods(&till);
        seed_kitchen(&till, "kds");
        seed_kitchen_screen(&till);
        till.open_till(0, None).await.unwrap();
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        let receipt = till.checkout(None, cash_sale()).await.unwrap();
        if voided {
            till.void_order_approved(
                receipt.local_order_id.clone(),
                "mistake".into(),
                None,
                true,
                Some(crate::trust_tests::approval("orders.void")),
            )
            .await
            .unwrap();
        }
        let kitchen = testkit::offline_core("http://127.0.0.1:1", "").await;
        let b = bridge(&kitchen, Arc::new(Heard::default()));
        lan::LanInbound::lan_sync(&b, &offer(logged(&till, "kitchen.fired")));
        lan::LanInbound::lan_sync(&b, &offer(logged(&till, "kitchen.retracted")));
        assert_eq!(
            board_ids(&kitchen).await.is_empty(),
            voided,
            "voided={voided}"
        );
    }
}

fn cash_sale() -> crate::checkout::CheckoutInput {
    crate::checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
        amount_tendered_minor: 1_000,
        tip_minor: 0,
        tip_payment_method_id: None,
        customer_name: None,
        notes: None,
        splits: vec![],
        loyalty_customer_id: None,
        dine_in: false,
        customer_id: None,
        loyalty_redemptions: vec![],
    }
}

/// S2 (coordinator): a counter sale replayed more than 30 min late is
/// recorded closed on the server, but its LAN copy stays on the board until a
/// cook bumps it (or it is 12 h old): never pull a ticket the kitchen may
/// still be making.
#[tokio::test]
async fn a_late_counter_sale_closed_on_the_server_stays_until_the_cook_bumps_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let id = uid("kt-late-sale");
    let l = uid("kt-late-sale-line");
    let mut copy = lan_ticket(&id, now_ms() - 40 * 60_000, vec![line(&l, false)]);
    copy.source_type = "order".into();
    crate::lan_kds_write(&core.store, &[copy], now_ms());
    let mut row = synced_ticket("kt-late-sale", Some(0), Some("settled"));
    row["id"] = serde_json::Value::String(id.clone());
    row["source_type"] = "order".into();
    row["items"][0]["id"] = serde_json::Value::String(l.clone());
    row["items"][0]["bumped"] = false.into();
    seed_rows(&core, &[("kitchen_ticket", row)]);
    assert_eq!(
        board_ids(&core).await,
        vec![id.clone()],
        "still on the board, unbumped"
    );
    crate::lan_kds_apply_bump(&core.store, &l, true, None, now_ms());
    assert!(
        board_ids(&core).await.is_empty(),
        "the cook bumped it: done"
    );
}

/// N10: a till published a LAN copy under its cached mode and routes; the
/// server, under newer ones, made no kitchen ticket. Once the feed has passed
/// the op's ack and holds no ticket for it, the copy is withdrawn.
#[tokio::test]
async fn a_lan_copy_the_server_made_no_ticket_for_is_withdrawn_once_the_feed_passes_it() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            StubResponse::json(
                201,
                serde_json::json!({ "id": uuid::Uuid::new_v4().to_string() }),
            )
            .with_header("x-madar-sync-seq", "100")
        })
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    seed_kitchen(&waiter, "kds");
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let fired = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    drain_to_the_end(&waiter, &fired.ticket_id, false).await;
    let cursor_key = format!("{}{}", crate::sync_pull::K_NEXT, testkit::BRANCH);
    waiter.store.kv_put(&cursor_key, "99").unwrap();
    waiter.settle_kitchen_watches();
    assert!(
        withdrawn(&waiter).is_empty(),
        "the feed has not reached the ack yet"
    );
    waiter.store.kv_put(&cursor_key, "100").unwrap();
    waiter.settle_kitchen_watches();
    assert_eq!(
        withdrawn(&waiter).len(),
        1,
        "past the ack and no ticket: withdrawn"
    );
}

/// S13 / N3: the relay stamps and the done time use the server-corrected
/// clock, as every age rule here does, never the raw device clock.
#[tokio::test]
async fn relay_stamps_and_done_times_use_the_corrected_clock() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    core.clock_skew_secs
        .store(3 * 3600, std::sync::atomic::Ordering::Relaxed);
    let relay = crate::LanCloudRelay {
        lan: Arc::new(Mutex::new(None)),
        branch_id: testkit::BRANCH.into(),
        store: core.store.clone(),
        device_id: "till-1".into(),
        skew: core.clock_skew_secs.clone(),
        core: std::sync::Weak::new(),
    };
    let ev = crate::realtime::RealtimeEvent {
        event_type: "booking.created".into(),
        data: r#"{"id":"b"}"#.into(),
    };
    crate::realtime::CloudRelay::relay(&relay, "7", &ev);
    let stamp = logged(&core, "booking.created")[0].sent_at_ms;
    assert!(
        (stamp - core.corrected_now_ms()).abs() < 60_000,
        "stamped on the corrected clock"
    );
    // A LAN copy going done now is finished now, by the corrected clock.
    let id = uid("kt-skew");
    let l = uid("kt-skew-line");
    crate::lan_kds_write(
        &core.store,
        &[lan_ticket(
            &id,
            core.corrected_now_ms() - 60_000,
            vec![line(&l, false)],
        )],
        core.corrected_now_ms(),
    );
    crate::lan_kds_apply_bump(&core.store, &l, true, None, core.corrected_now_ms());
    let board = core.kds_board(None).await.unwrap();
    assert_eq!(board.len(), 1, "on the Ready lane, not already 3 h old");
}

// ── Review round 2 ──────────────────────────────────────────────────────────

/// The round op this device queued last.
fn round_op(core: &MadarCore) -> store::OutboxItem {
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .rfind(|o| o.op_type == "ticket_add_round")
        .expect("a queued round")
}

/// Blocker 1: a 404 on a round means the server lacks the bill YET (a peer's
/// bill not synced, or keyed as only the peer knew it), never "this ticket
/// will never exist". The round stays on every kitchen board.
#[tokio::test]
async fn a_round_the_server_answers_404_keeps_its_lan_copy() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            if req.body.contains("add_ticket_round") {
                StubResponse::json(404, serde_json::json!({ "error": "Open ticket not found" }))
            } else {
                StubResponse::json(
                    201,
                    serde_json::json!({ "id": uuid::Uuid::new_v4().to_string() }),
                )
            }
        })
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    drain_to_the_end(&waiter, &bill.ticket_id, false).await;
    waiter
        .cart_add(None, uid("fries"), "Fries".into(), 2_000)
        .unwrap();
    waiter
        .add_ticket_round(None, bill.ticket_id.clone())
        .await
        .unwrap();
    let round = round_op(&waiter);
    drain_to_the_end(&waiter, &round.id, false).await;
    assert_eq!(
        waiter
            .store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.id == round.id)
            .map(|o| o.status)
            .as_deref(),
        Some("dead"),
        "kept in the stuck list"
    );
    assert!(withdrawn(&waiter).is_empty(), "and on the boards");
}

/// Blocker 1 (the race): the round and a peer's backup of it pass the key
/// check together and the loser hits the key. The server says the round IS
/// there; the till acks it and withdraws nothing.
#[tokio::test]
async fn a_round_the_server_already_holds_is_acked() {
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            if req.body.contains("add_ticket_round") {
                StubResponse::json(
                    409,
                    serde_json::json!({ "error": "Database error: duplicate key", "code": "REPLAY_ALREADY_APPLIED" }),
                )
            } else {
                StubResponse::json(201, serde_json::json!({ "id": uuid::Uuid::new_v4().to_string() }))
            }
        })
    })
    .await;
    let waiter = testkit::online_core(&stub.base, "").await;
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    drain_to_the_end(&waiter, &bill.ticket_id, false).await;
    // Read while it waits: online, it goes before the call answers.
    waiter.set_online(false);
    waiter
        .cart_add(None, uid("fries"), "Fries".into(), 2_000)
        .unwrap();
    // Read while it waits: online, it goes before the call answers.
    waiter.set_online(false);
    waiter
        .add_ticket_round(None, bill.ticket_id.clone())
        .await
        .unwrap();
    let round = round_op(&waiter);
    waiter.set_online(true);
    drain_to_the_end(&waiter, &round.id, false).await;
    assert!(
        !waiter
            .store
            .list_active()
            .unwrap()
            .iter()
            .any(|o| o.id == round.id),
        "acked"
    );
    assert!(withdrawn(&waiter).is_empty());
}

/// Blocker 1 (the root bug): till B fires round 2 onto a bill till A opened
/// while the internet was down. B knows the bill only from A's LAN copy, so
/// the round names A's key, and it went out before the bill had landed: a
/// 404 for ever, and the sale lost. The round now waits for B's backup of
/// A's bill, and goes out under the id that backup was answered with.
#[tokio::test]
async fn a_round_on_a_peers_lan_only_bill_waits_for_that_bill() {
    let a = testkit::offline_core("http://127.0.0.1:1", "").await;
    a.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = a
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let fire_env = logged(&a, "kitchen.fired")[0]
        .replay_op
        .clone()
        .expect("the fire's envelope");

    // The first copy of the bill meets a busy server; everything else lands.
    let seen: Arc<Mutex<Vec<(String, u16)>>> = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    let stub = Stub::start(move |req| {
        req.path.starts_with("/sync/replay").then(|| {
            let mut log = log.lock().unwrap();
            let first_fire = req.body.contains("fire_open_ticket")
                && !log.iter().any(|(b, _)| b.contains("fire_open_ticket"));
            let status = if first_fire { 503 } else { 201 };
            log.push((req.body.clone(), status));
            if status == 503 {
                StubResponse::text(503, "busy")
            } else {
                StubResponse::json(201, serde_json::json!({ "id": uid("the server's id") }))
            }
        })
    })
    .await;
    let b = testkit::online_core(&stub.base, "").await;
    crate::mirror_replay_op(&b.store, &fire_env);
    b.cart_add(None, uid("fries"), "Fries".into(), 2_000)
        .unwrap();
    b.add_ticket_round(None, bill.ticket_id.clone())
        .await
        .unwrap();
    for _ in 0..100 {
        let _ = b.drain_outbox().await;
        if b.store.list_active().unwrap().is_empty() {
            break;
        }
        b.store
            .with_conn(|c| Ok(c.execute("UPDATE outbox SET next_attempt_at = 0", [])?))
            .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let log = seen.lock().unwrap().clone();
    let landed = log
        .iter()
        .position(|(b, st)| b.contains("fire_open_ticket") && *st == 201)
        .expect("the bill landed");
    let round = log
        .iter()
        .position(|(b, _)| b.contains("add_ticket_round"))
        .expect("the round was sent");
    assert!(
        landed < round,
        "the round went only after the bill: {log:?}"
    );
    assert!(
        log[round].0.contains(&uid("the server's id")),
        "under the id the bill landed with: {}",
        log[round].0
    );
}

/// S4 (nit): a fire or round that reaches the server late is aged from when
/// it was fired, so the queued op says when that was (additive).
#[tokio::test]
async fn a_queued_fire_and_round_say_when_they_were_fired() {
    let waiter = testkit::offline_core("http://127.0.0.1:1", "").await;
    waiter
        .cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = waiter
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    waiter
        .cart_add(None, uid("fries"), "Fries".into(), 2_000)
        .unwrap();
    waiter.add_ticket_round(None, bill.ticket_id).await.unwrap();
    let ops = waiter.store.list_active().unwrap();
    assert_eq!(ops.len(), 2);
    for item in ops {
        let Ok((env, _)) = waiter.replay_envelope(&item) else {
            panic!("{}: no envelope", item.op_type)
        };
        assert_eq!(
            env["occurred_at"].as_str(),
            Some(item.event_at.as_str()),
            "{}",
            item.op_type
        );
    }
}

// ── Review round 3 ──────────────────────────────────────────────────────────

/// A stub server for till B: the till's own ops land; a peer's fire is
/// answered `fire`, a settle `settle`; while `down`, everything is a 503.
fn till_server(
    down: Arc<std::sync::atomic::AtomicBool>,
    fire: u16,
    settle: u16,
    seen: Arc<Mutex<Vec<(String, u16)>>>,
) -> impl Fn(&testkit::SeenRequest) -> Option<StubResponse> + Send + Sync + 'static {
    move |r| {
        if !r.path.starts_with("/sync/replay") {
            return None;
        }
        let body = r.json();
        let op = body["op"].as_str().unwrap_or("").to_string();
        let status = match op.as_str() {
            _ if down.load(std::sync::atomic::Ordering::SeqCst) => 503,
            "fire_open_ticket" => fire,
            "settle_open_ticket" => settle,
            _ => 201,
        };
        seen.lock().unwrap().push((op.clone(), status));
        Some(match (op.as_str(), status) {
            (_, 503) => StubResponse::text(503, "busy"),
            (_, 404) => StubResponse::json(
                404,
                serde_json::json!({ "error": "Not found: Open ticket not found" }),
            ),
            (_, 409) => StubResponse::json(
                409,
                serde_json::json!({ "error": "Conflict: the table is taken" }),
            ),
            ("open_till", _) => StubResponse::json(
                201,
                serde_json::json!({
                    "id": body["request"]["id"], "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
                    "teller_name": "Sara", "status": "open", "opening_cash": body["request"]["opening_cash"],
                    "opened_at": body["request"]["opened_at"], "opening_cash_was_edited": false,
                    "verification": "unverified", "opened_while_another_open": false, "disagreement_count": 0
                }),
            ),
            ("create_order", _) => {
                let req = &body["request"];
                StubResponse::json(
                    201,
                    serde_json::json!({
                        "id": uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, req["idempotency_key"].as_str().unwrap().as_bytes()),
                        "branch_id": req["branch_id"], "till_id": req["till_id"], "shift_id": req["till_id"],
                        "teller_id": testkit::TELLER, "teller_name": "Sara", "order_number": 7, "order_ref": req["order_ref"],
                        "status": "completed", "order_type": "takeaway", "payment_method": req["payment_method"],
                        "payment_legs": [], "subtotal": req["subtotal"], "tax_amount": req["tax_amount"],
                        "total_amount": req["total_amount"], "discount_amount": 0, "discount_value": 0, "delivery_fee": 0,
                        "created_at": req["created_at"], "items": []
                    }),
                )
            }
            _ => StubResponse::json(
                status,
                serde_json::json!({ "id": uuid::Uuid::new_v4().to_string() }),
            ),
        })
    }
}

/// Drain every op as far as it will go (backoffs skipped).
async fn drain_all(core: &Arc<MadarCore>) {
    for _ in 0..200 {
        let _ = core.drain_outbox().await;
        let live = core
            .store
            .list_active()
            .unwrap()
            .iter()
            .any(|o| o.status == "pending" || o.status == "inflight");
        if !live {
            return;
        }
        core.store
            .with_conn(|c| Ok(c.execute("UPDATE outbox SET next_attempt_at = 0", [])?))
            .unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(10)).await;
    }
}

/// Till A opens table 5 while the internet is down; till B hears it (its
/// backup of A's fire) and takes the payment for it, then rings on.
async fn till_b_settles_a_peers_bill(
    stub: &Stub,
    down: &Arc<std::sync::atomic::AtomicBool>,
) -> (Arc<MadarCore>, String, String) {
    let a = testkit::offline_core("http://127.0.0.1:1", "").await;
    a.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    let bill = a
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let fire_env = logged(&a, "kitchen.fired")[0].replay_op.clone().unwrap();
    let b = testkit::online_core(&stub.base, "").await;
    seed_methods(&b);
    let till = b.open_till(0, None).await.unwrap().till.unwrap();
    drain_all(&b).await;
    down.store(true, std::sync::atomic::Ordering::SeqCst);
    crate::mirror_replay_op(&b.store, &fire_env);
    b.settle_ticket(
        bill.ticket_id.clone(),
        till.id.clone(),
        "00000000-0000-0000-0000-0000000000e1".into(),
        Some(5_000),
        None,
        None,
        None,
        None,
        None,
        None,
        vec![],
        vec![],
        false,
        None,
        None,
        None,
    )
    .await
    .expect("settled on B");
    (b, bill.ticket_id, till.id)
}

fn status_of(core: &MadarCore, op_type: &str) -> Vec<String> {
    core.store
        .list_active()
        .unwrap()
        .into_iter()
        .filter(|o| o.op_type == op_type)
        .map(|o| o.status)
        .collect()
}

/// Round 3 blocker: the server refuses A's fire (a table race), so B's
/// backup of it goes dead. A dead backup holds nothing: B's settle gets the
/// server's own answer (here a 404: the bill is not there), and every later
/// op of B's till (a sale, a refund, cash, the close) drains.
#[tokio::test]
async fn a_dead_backup_of_a_peers_refused_fire_holds_nothing() {
    let down = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let seen = Arc::new(Mutex::new(Vec::new()));
    let stub = Stub::start(till_server(down.clone(), 409, 404, seen.clone())).await;
    let (b, _bill, _till) = till_b_settles_a_peers_bill(&stub, &down).await;
    b.cart_add(None, uid("cola"), "Cola".into(), 1_000).unwrap();
    let sale = b.checkout(None, cash_sale()).await.unwrap();
    b.refund_order(
        sale.local_order_id.clone(),
        500,
        "Cash".into(),
        "customer_request".into(),
        None,
    )
    .await
    .unwrap();
    b.record_cash_movement(-300, "change run".into(), Some("pay_out".into()), None)
        .await
        .unwrap();
    b.close_till(0, None, vec![]).await.unwrap();
    // The internet returns.
    down.store(false, std::sync::atomic::Ordering::SeqCst);
    drain_all(&b).await;
    assert_eq!(
        status_of(&b, "lan_mirror"),
        vec!["dead"],
        "the refused fire's backup"
    );
    assert_eq!(
        status_of(&b, "settle_open_ticket"),
        vec!["dead"],
        "the settle had its answer"
    );
    for op in [
        "create_order",
        "refund_order",
        "cash_movement",
        "close_till",
    ] {
        assert!(
            status_of(&b, op).is_empty(),
            "{op} drained: {:?}",
            b.store.list_active().unwrap()
        );
    }
    assert!(seen
        .lock()
        .unwrap()
        .iter()
        .any(|(op, st)| op == "settle_open_ticket" && *st == 404));
}

/// Round 3 blocker: A's fire landed, but B's backup ran out of retries first.
/// The dead backup holds nothing; B's settle lands under A's key (the server
/// resolves it).
#[tokio::test]
async fn a_settle_behind_a_backup_that_ran_out_of_retries_lands() {
    let down = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let seen = Arc::new(Mutex::new(Vec::new()));
    let stub = Stub::start(till_server(down.clone(), 503, 201, seen.clone())).await;
    let (b, bill, _till) = till_b_settles_a_peers_bill(&stub, &down).await;
    down.store(false, std::sync::atomic::Ordering::SeqCst);
    let backup = format!("lanmirror:fire_open_ticket:{bill}");
    drain_to_the_end(&b, &backup, true).await;
    assert_eq!(status_of(&b, "lan_mirror"), vec!["dead"], "retries used up");
    drain_all(&b).await;
    assert!(
        status_of(&b, "settle_open_ticket").is_empty(),
        "the settle landed"
    );
    let sent = stub.requests("/sync/replay");
    let settle = sent
        .iter()
        .map(|r| r.json())
        .find(|e| e["op"] == "settle_open_ticket")
        .unwrap();
    assert_eq!(settle["ticket_id"], bill.as_str(), "under A's key");
}

/// Round 3 (the small gap): the settle waited on whichever of its
/// dependencies was queued last, so with B's till open still queued the
/// backup was not waited for, and the settle could reach the server before
/// the bill. A bill op now waits at drain time for the bill's live backup,
/// whatever else it waits on, and also when the backup arrived after it.
#[tokio::test]
async fn a_bill_op_waits_for_the_bills_live_backup_at_drain_time() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let enqueue =
        |id: &str, op: &str, till: Option<&str>, payload: serde_json::Value, dep: Option<i64>| {
            core.store
                .enqueue(&store::NewOutboxOp {
                    id: id.into(),
                    op_type: op.into(),
                    idempotency_key: id.into(),
                    payload: payload.to_string(),
                    event_at: core.corrected_now().rfc3339(),
                    depends_on_seq: dep,
                    till_id: till.map(str::to_string),
                    ..Default::default()
                })
                .unwrap()
        };
    let backup = enqueue(
        "lanmirror:fire_open_ticket:K",
        "lan_mirror",
        None,
        serde_json::json!({ "op": "fire_open_ticket", "request": { "idempotency_key": "K" } }),
        None,
    );
    let open = enqueue(
        "till-b",
        "open_till",
        Some("till-b"),
        serde_json::json!({}),
        None,
    );
    let settle_seq = enqueue(
        "K:settle",
        "settle_open_ticket",
        Some("till-b"),
        serde_json::json!({ "ticket_id": "K", "request": {} }),
        Some(open),
    );
    let item = |seq: i64| {
        core.store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|o| o.seq == seq)
            .unwrap()
    };
    core.store.mark_acked(open, None).unwrap();
    assert!(
        core.store.must_wait(&item(settle_seq)).unwrap(),
        "the backup is still on its way"
    );
    core.store.mark_dead(backup, "409").unwrap();
    assert!(
        !core.store.must_wait(&item(settle_seq)).unwrap(),
        "a dead backup holds nothing"
    );
    // A round queued BEFORE its bill's backup arrived waits once it is here.
    let round = enqueue(
        "r2",
        "ticket_add_round",
        None,
        serde_json::json!({ "ticket_id": "K2", "round_id": "r2", "request": { "items": [] } }),
        None,
    );
    assert!(!core.store.must_wait(&item(round)).unwrap());
    enqueue(
        "lanmirror:fire_open_ticket:K2",
        "lan_mirror",
        None,
        serde_json::json!({ "op": "fire_open_ticket", "request": { "idempotency_key": "K2" } }),
        None,
    );
    assert!(
        core.store.must_wait(&item(round)).unwrap(),
        "behind the backup that came later"
    );
}

// ── "Send to kitchen" before payment (madar #21 by CompleteGlory, Release C.1) ──

fn checkout_input() -> crate::checkout::CheckoutInput {
    crate::checkout::CheckoutInput {
        sold_by: None,
        serve_split: None,
        payment_method_id: "00000000-0000-0000-0000-0000000000e1".into(),
        amount_tendered_minor: 100_000,
        tip_minor: 0,
        tip_payment_method_id: None,
        customer_name: None,
        notes: None,
        splits: vec![],
        loyalty_customer_id: None,
        dine_in: false,
        customer_id: None,
        loyalty_redemptions: vec![],
    }
}

/// The queued `send_cart_to_kitchen` requests, oldest first.
fn cart_sends(core: &MadarCore) -> Vec<serde_json::Value> {
    core.store
        .pending()
        .unwrap()
        .into_iter()
        .filter(|i| i.op_type == "send_cart_to_kitchen")
        .map(|i| serde_json::from_str(&i.payload).unwrap())
        .collect()
}

async fn kitchen_branch_core(mode: &str, screen: bool) -> Arc<MadarCore> {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_methods(&core);
    seed_kitchen(&core, mode);
    if screen {
        seed_kitchen_screen(&core);
    }
    core.open_till(0, None).await.unwrap();
    core
}

/// A counter cart sent to the kitchen before it is charged is ONE kitchen
/// ticket from the send to the sale: on the LAN at once and queued for the
/// server under the cart's key, with every dish numbered as the server
/// numbers a sale's lines; the sale is rung under that same key, so its
/// ticket is the one already on the board, and the next cart is a new order.
#[tokio::test]
async fn a_sent_cart_is_one_kitchen_ticket_through_its_sale() {
    let core = kitchen_branch_core("kds", true).await;
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert!(core.kitchen_send_cart(None).await.unwrap(), "sent");

    let sends = cart_sends(&core);
    assert_eq!(sends.len(), 1);
    let req: madar_sync::kitchen::SendCartRequest =
        serde_json::from_value(sends[0].clone()).expect("madar-shared's request");
    let key = req.cart_key.to_string();
    assert_eq!(req.branch_id.to_string(), testkit::BRANCH);
    assert_eq!(
        req.lines
            .iter()
            .map(|l| (
                l.menu_item_id.map(|m| m.to_string()),
                l.name.as_str(),
                l.qty
            ))
            .collect::<Vec<_>>(),
        vec![
            (Some(uid("burger")), "Burger", 1),
            (Some(uid("cola")), "Cola", 1)
        ],
        "every dish, in cart order"
    );
    assert!(req.sent_at.is_some(), "aged from when it was sent");

    let fired = logged(&core, "kitchen.fired");
    assert_eq!(fired.len(), 1);
    let t: kds::KdsTicketView = serde_json::from_str(&fired[0].data).unwrap();
    let kt = kds::derive_kitchen_ticket_id(&key).unwrap();
    assert_eq!(t.id, kt, "the id the server derives from the cart's key");
    assert_eq!(
        t.items.iter().map(|l| l.id.clone()).collect::<Vec<_>>(),
        vec![
            kds::derive_kitchen_item_id(&kt, 0),
            kds::derive_kitchen_item_id(&kt, 1)
        ]
    );
    assert!(
        fired[0].replay_op.is_none(),
        "the op stays this till's to send"
    );

    // Sent again: the same key, so the server updates the same ticket.
    assert!(core.kitchen_send_cart(None).await.unwrap());
    let sends = cart_sends(&core);
    assert_eq!(sends.len(), 2);
    assert_eq!(sends[1]["cart_key"].as_str(), Some(key.as_str()));

    let receipt = core.checkout(None, checkout_input()).await.unwrap();
    assert_eq!(
        receipt.local_order_id, key,
        "the sale is rung under the cart's key: the server takes its ticket over"
    );
    let fired = logged(&core, "kitchen.fired");
    assert!(
        fired
            .iter()
            .all(|e| serde_json::from_str::<kds::KdsTicketView>(&e.data)
                .unwrap()
                .id
                == kt),
        "the sale's LAN copy is the same ticket, never a second one"
    );

    // The next cart is a new order for the kitchen.
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert!(core.kitchen_send_cart(None).await.unwrap());
    let sends = cart_sends(&core);
    assert_ne!(
        sends.last().unwrap()["cart_key"].as_str(),
        Some(key.as_str())
    );
}

/// Only where a kitchen screen takes it (the server's rule for a counter
/// sale, review S3): nothing goes from a `till` branch, from `kds` stations
/// kept for printers only, or for a table's cart.
#[tokio::test]
async fn a_cart_goes_to_the_kitchen_only_where_a_screen_takes_it() {
    for (mode, screen, expect) in [
        ("both", true, true),
        ("kds", false, false),
        ("till", true, false),
        ("off", true, false),
    ] {
        let core = kitchen_branch_core(mode, screen).await;
        core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        assert_eq!(
            core.kitchen_send_cart(None).await.unwrap(),
            expect,
            "{mode}/screen={screen}"
        );
        assert_eq!(cart_sends(&core).len(), usize::from(expect));
        assert_eq!(logged(&core, "kitchen.fired").len(), usize::from(expect));
    }
    let core = kitchen_branch_core("kds", true).await;
    assert!(
        !core.kitchen_send_cart(None).await.unwrap(),
        "an empty cart sends nothing"
    );
    assert!(
        !core.kitchen_send_cart(Some(uid("t1"))).await.unwrap(),
        "a table's cart reaches the kitchen by its fire"
    );
}

/// Release B prints a counter sale's kitchen chits after the receipt. A line
/// the kitchen already had from "Send to kitchen" (the screen, or the
/// whole-cart chit) is not printed again; a line added or changed since is.
#[tokio::test]
async fn the_chits_after_the_receipt_leave_out_what_was_sent() {
    let core = kitchen_branch_core("both", true).await;
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert_eq!(core.cart_lines_unsent_to_kitchen(None).unwrap().len(), 2);
    assert!(core.kitchen_send_cart(None).await.unwrap());
    assert!(
        core.cart_lines_unsent_to_kitchen(None).unwrap().is_empty(),
        "all of it went"
    );
    // One more cola and a tea after the send.
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    core.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
    let left: Vec<(String, i64)> = core
        .cart_lines_unsent_to_kitchen(None)
        .unwrap()
        .into_iter()
        .map(|l| (l.name, l.qty))
        .collect();
    assert_eq!(left, vec![("Cola".into(), 1), ("Tea".into(), 1)]);
    // Back to the one that went, and up again: it was asked for already.
    assert!(core.kitchen_send_cart(None).await.unwrap());
    let cola = core.cart_lines(None).unwrap().remove(1).key;
    core.cart_set_qty(None, cola.clone(), 1).unwrap();
    assert!(core.kitchen_send_cart(None).await.unwrap());
    core.cart_set_qty(None, cola, 2).unwrap();
    assert!(core.cart_lines_unsent_to_kitchen(None).unwrap().is_empty());

    // The paper half alone (no screen at a `till` branch) counts as sent too.
    let core = kitchen_branch_core("till", false).await;
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    paper(&core);
    assert!(core.cart_lines_unsent_to_kitchen(None).unwrap().is_empty());
    // Charged: the next cart has nothing sent.
    core.checkout(None, checkout_input()).await.unwrap();
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert_eq!(core.cart_lines_unsent_to_kitchen(None).unwrap().len(), 1);
}

/// A sent cart parked and resumed keeps its kitchen key and what it sent:
/// its sale still takes over the ticket on the board, and the chits after the
/// receipt still leave out what the kitchen had.
#[tokio::test]
async fn a_parked_sent_cart_keeps_its_kitchen_ticket() {
    let core = kitchen_branch_core("kds", true).await;
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert!(core.kitchen_send_cart(None).await.unwrap());
    let key = cart_sends(&core)[0]["cart_key"]
        .as_str()
        .unwrap()
        .to_string();
    core.hold_cart(None, "Sara".into(), None, None).unwrap();
    assert!(
        core.cart_lines(None).unwrap().is_empty(),
        "parked: the cart is empty"
    );
    let id = core
        .list_drafts()
        .unwrap()
        .into_iter()
        .find(|d| d.name == "Sara")
        .unwrap()
        .id;
    core.restore_draft(None, id).unwrap();
    assert!(core.cart_lines_unsent_to_kitchen(None).unwrap().is_empty());
    let receipt = core.checkout(None, checkout_input()).await.unwrap();
    assert_eq!(receipt.local_order_id, key);
}

// ── The latest tap on a dish, whichever screen made it ──────────────────────

/// A tap made on the pass screen at `at`, as a peer offers it.
fn pass_tap(line: &str, bumped: bool, at: i64) -> serde_json::Value {
    offer(vec![lan_sync::LogEntry {
        key: format!("{}{line}", lan_sync::LINE_KEY),
        topic: "kitchen".into(),
        event_type: if bumped {
            "kitchen.item_bumped"
        } else {
            "kitchen.item_unbumped"
        }
        .into(),
        data: serde_json::json!({ "item_id": line }).to_string(),
        replay_op: None,
        origin: "pass".into(),
        sent_at_ms: at,
    }])
}

/// Whether this device's kitchen screen shows the dish finished.
async fn finished_here(core: &MadarCore, line: &str) -> bool {
    core.kds_board(None)
        .await
        .unwrap()
        .into_iter()
        .flat_map(|t| t.ticket.items)
        .find(|l| l.id == line)
        .expect("the dish is on the board")
        .bumped
}

/// A dish finished (or taken back) on another screen showed so only on a
/// round heard over the LAN: over a ticket the feed had brought, the tap was
/// dropped, and this device's own older tap hid it. The latest tap shows,
/// until the server's row of the ticket is newer.
#[tokio::test]
async fn the_latest_tap_shows_whichever_screen_made_it() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    seed_rows(
        &core,
        &[("kitchen_ticket", synced_ticket("open", None, None))],
    );
    let l = uid("open-line");
    let b = bridge(&core, Arc::new(Heard::default()));
    let hear = |bumped: bool, at: i64| {
        lan::LanInbound::lan_sync(&b, &pass_tap(&l, bumped, at));
    };
    hear(true, now_ms() - 5_000);
    assert!(finished_here(&core, &l).await, "finished on the pass");

    core.kds_unbump(l.clone()).await.unwrap();
    assert!(!finished_here(&core, &l).await, "taken back here, later");
    core.kds_bump(l.clone()).await.unwrap();
    assert!(finished_here(&core, &l).await, "and finished again here");
    hear(false, now_ms() + 1_000);
    assert!(
        !finished_here(&core, &l).await,
        "taken back on the pass after that"
    );

    // A newer row knows better than a tap heard before it.
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE sync_rows SET seq=9, data=replace(data, '\"bumped\":false', '\"bumped\":true') WHERE type='kitchen_ticket'",
                [],
            )?)
        })
        .unwrap();
    assert!(finished_here(&core, &l).await);
}

/// The server keeps the last tap it is SENT. One that waited here for the
/// internet no longer undoes a newer one made on another screen.
#[tokio::test]
async fn a_tap_that_waited_goes_as_the_dish_stands_now() {
    let stub = Stub::start(|r| {
        r.path
            .starts_with("/sync/replay")
            .then(|| StubResponse::text(204, ""))
    })
    .await;
    let core = testkit::online_core(&stub.base, "").await;
    seed_rows(
        &core,
        &[("kitchen_ticket", synced_ticket("open", None, None))],
    );
    let l = uid("open-line");
    let b = bridge(&core, Arc::new(Heard::default()));
    lan::LanInbound::lan_sync(&b, &pass_tap(&l, true, now_ms()));
    core.store
        .enqueue(&store::NewOutboxOp {
            id: "waited".into(),
            op_type: "unbump_kitchen".into(),
            idempotency_key: "waited".into(),
            payload: serde_json::json!({ "item_id": l }).to_string(),
            event_at: rfc(now_ms() - 60_000),
            user_id: Some(testkit::TELLER.into()),
            ..Default::default()
        })
        .unwrap();
    drain_all(&core).await;
    let sent = stub.requests("/sync/replay");
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].json()["op"], "bump_kitchen_item");
}

/// A shop that watches the kitchen at the counter: with the internet down, a
/// round fired on this till is on this till's own board, not only its peers'.
#[tokio::test]
async fn a_round_fired_here_offline_is_on_this_tills_own_board() {
    let core = kitchen_branch_core("till", false).await;
    core.cart_add(None, uid("burger"), "Burger".into(), 5_000)
        .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let board = core.kds_list(None).await.unwrap();
    let dishes: Vec<&str> = board
        .iter()
        .flat_map(|t| t.items.iter())
        .map(|l| l.name.as_str())
        .collect();
    assert_eq!(dishes, ["Burger"]);
}

// ── Voided with the internet down, after the server had sent it ─────────────

/// A cola and a tea the server has on the kitchen board: a bill's round, or
/// the sale `id` was rung under.
fn sent_by_the_server(id: &str, source_type: &str) -> serde_json::Value {
    let kt = kds::derive_kitchen_ticket_id(id).unwrap();
    let dish = |i: usize, name: &str| {
        serde_json::json!({ "id": kds::derive_kitchen_item_id(&kt, i), "qty": 1, "bumped": false,
            "open_ticket_item_id": uid(&format!("bill-{name}")), "line": { "name": name, "qty": 1 } })
    };
    serde_json::json!({ "id": kt, "branch_id": testkit::BRANCH, "status": "firing", "source_type": source_type,
        "source_id": id, "round_number": 1, "created_at": rfc(now_ms()), "items": [dish(0, "Cola"), dish(1, "Tea")] })
}

/// The dishes a cook is still asked to make.
async fn to_make(core: &MadarCore) -> Vec<String> {
    core.kds_board(None)
        .await
        .unwrap()
        .into_iter()
        .flat_map(|t| t.ticket.items)
        .filter(|l| !l.bumped)
        .map(|l| l.name)
        .collect()
}

/// Everything a till said on the shop's network about a void. `old_till`: one
/// that sends its void and no word to the kitchen screens.
fn said_of_a_void(till: &MadarCore, old_till: bool) -> Vec<lan_sync::LogEntry> {
    till.lan_log_own_queue();
    let mut said = Vec::new();
    for event in ["order.voided", "ticket.voided", "ticket.line_voided"] {
        said.extend(logged(till, event));
    }
    if !old_till {
        said.extend(logged(till, "kitchen.retracted"));
    }
    said
}

/// A void made with the internet down takes off every board what the SERVER
/// had already sent there: a whole sale or bill, or the one dish; from an old
/// till too. The rest of the bill is still made, and so is a dish on a row the
/// server changed since.
#[tokio::test]
async fn a_void_made_offline_takes_the_servers_ticket_off_the_kitchen_screens() {
    let id = uid("the-bill");
    for (void, left) in [
        ("sale", vec![]),
        ("bill", vec![]),
        ("dish", vec!["Tea".to_string()]),
    ] {
        for old_till in [false, true] {
            let source = if void == "sale" {
                "order"
            } else {
                "open_ticket"
            };
            let till = testkit::offline_core("http://127.0.0.1:1", "").await;
            let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
            for core in [&till, &screen] {
                seed_rows(core, &[("kitchen_ticket", sent_by_the_server(&id, source))]);
            }
            let reason = "mistake".to_string();
            let ok = |cap| Some(crate::trust_tests::approval(cap));
            match void {
                "sale" => till
                    .void_order_approved(id.clone(), reason, None, true, ok("orders.void"))
                    .await
                    .unwrap(),
                "bill" => {
                    till.void_ticket(id.clone(), Some(reason), ok("tickets.void"))
                        .await
                        .unwrap();
                }
                _ => {
                    let cola = uid("bill-Cola");
                    till.void_ticket_line(id.clone(), cola, Some(reason), ok("tickets.void"))
                        .await
                        .unwrap();
                }
            }
            assert_eq!(to_make(&till).await, left, "{void}: the till's own board");
            let b = bridge(&screen, Arc::new(Heard::default()));
            assert_eq!(to_make(&screen).await, ["Cola", "Tea"]);
            lan::LanInbound::lan_sync(&b, &offer(said_of_a_void(&till, old_till)));
            assert_eq!(to_make(&screen).await, left, "{void}, old till: {old_till}");
            screen
                .store
                .with_conn(|c| Ok(c.execute("UPDATE sync_rows SET seq=9", [])?))
                .unwrap();
            assert_eq!(to_make(&screen).await, ["Cola", "Tea"], "a newer row");
        }
    }
}

/// A void the server refuses (the bill was paid meanwhile) puts the food back
/// on every board, whichever word a board hears first; one the server never
/// answered does not.
#[tokio::test]
async fn a_refused_void_puts_the_food_back_on_the_kitchen_screens() {
    let id = uid("the-bill");
    let stub = Stub::start(|req| {
        req.path.starts_with("/sync/replay").then(|| {
            StubResponse::json(
                409,
                serde_json::json!({ "error": "This bill is paid", "code": "TICKET_SETTLED" }),
            )
        })
    })
    .await;
    let mut said = Vec::new();
    for refused in [false, true] {
        let till = if refused {
            testkit::online_core(&stub.base, "").await
        } else {
            testkit::offline_core("http://127.0.0.1:1", "").await
        };
        seed_rows(
            &till,
            &[("kitchen_ticket", sent_by_the_server(&id, "open_ticket"))],
        );
        let approval = Some(crate::trust_tests::approval("tickets.void"));
        till.void_ticket(id.clone(), Some("mistake".into()), approval)
            .await
            .unwrap();
        if refused {
            drain_to_the_end(&till, &format!("{id}:void"), false).await;
            assert_eq!(to_make(&till).await, ["Cola", "Tea"]);
            said.push(logged(&till, "kitchen.restored"));
            assert_eq!(said[1].len(), 1);
        } else {
            assert!(to_make(&till).await.is_empty());
            said.push(said_of_a_void(&till, false));
        }
    }
    for back_first in [false, true] {
        let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
        seed_rows(
            &screen,
            &[("kitchen_ticket", sent_by_the_server(&id, "open_ticket"))],
        );
        let b = bridge(&screen, Arc::new(Heard::default()));
        let mut words = said.clone();
        if back_first {
            words.reverse();
        }
        for w in words {
            lan::LanInbound::lan_sync(&b, &offer(w));
        }
        assert_eq!(to_make(&screen).await, ["Cola", "Tea"]);
    }
}

// ── A cart changed after it was sent ────────────────────────────────────────

/// The internet is down. A cola and a burger are sent ahead, the cook finishes
/// one, the guest drops the cola for a tea and the cart is sent again: the
/// burger takes the cola's place. Only what the cook made is finished, on their
/// own screen, on another one that heard the tap (from an older screen too,
/// which names no dish), and the queued tap names its dish to the server.
#[tokio::test]
async fn a_finished_dish_stays_finished_and_no_other_when_a_sent_cart_changes() {
    let board = |core: Arc<MadarCore>| async move {
        let tickets = core.kds_board(None).await.unwrap();
        let dishes = tickets.into_iter().flat_map(|t| t.ticket.items);
        dishes.map(|l| (l.name, l.bumped)).collect::<Vec<_>>()
    };
    for (made, burger_done) in [("Cola", false), ("Burger", true)] {
        let till = kitchen_branch_core("kds", true).await;
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        till.cart_add(None, uid("burger"), "Burger".into(), 5_000)
            .unwrap();
        assert!(till.kitchen_send_cart(None).await.unwrap());
        let cook = testkit::offline_core("http://127.0.0.1:1", "").await;
        let hears = |core: &Arc<MadarCore>, entries: Vec<lan_sync::LogEntry>| {
            let b = bridge(core, Arc::new(Heard::default()));
            lan::LanInbound::lan_sync(&b, &offer(entries));
        };
        hears(&cook, logged(&till, "kitchen.fired"));
        let ticket = cook.kds_list(None).await.unwrap().remove(0);
        let dish = ticket.items.iter().find(|l| l.name == made).unwrap();
        cook.kds_bump(dish.id.clone()).await.unwrap();
        let tap = logged(&cook, "kitchen.item_bumped");
        let sent: serde_json::Value =
            serde_json::from_str(tap[0].replay_op.as_deref().unwrap()).unwrap();
        assert_eq!(sent["dish"]["name"], made);

        let mut old_tap = tap.clone();
        old_tap[0].data = serde_json::json!({ "item_id": dish.id }).to_string();
        let pass = testkit::offline_core("http://127.0.0.1:1", "").await;
        let pass_of_old = testkit::offline_core("http://127.0.0.1:1", "").await;
        for (core, tap) in [(&pass, tap), (&pass_of_old, old_tap)] {
            hears(core, logged(&till, "kitchen.fired"));
            hears(core, tap);
        }

        let first = till.cart_lines(None).unwrap().remove(0);
        till.cart_remove(None, first.key).unwrap();
        till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
        assert!(till.kitchen_send_cart(None).await.unwrap());
        let again = logged(&till, "kitchen.fired").pop().unwrap();
        for core in [&cook, &pass, &pass_of_old] {
            hears(core, vec![again.clone()]);
            assert_eq!(
                board(core.clone()).await,
                [
                    ("Burger".to_string(), burger_done),
                    ("Tea".to_string(), false)
                ],
                "{made} was made"
            );
        }
    }
}

// ── A cart changed over the shop's network, after the server had it ─────────

/// A send of the cart `the-cart`: its dishes as (name, amount, option).
fn cart_sent(at: i64, dishes: &[(&str, i32, &str)]) -> kds::KdsTicketView {
    let kt = kds::derive_kitchen_ticket_id(&uid("the-cart")).unwrap();
    let items = dishes.iter().enumerate().map(|(i, (name, qty, option))| {
        let mut l = line(&kds::derive_kitchen_item_id(&kt, i), false);
        l.name = name.to_string();
        l.qty = *qty;
        l.modifiers = [*option]
            .iter()
            .filter(|o| !o.is_empty())
            .map(|o| o.to_string())
            .collect();
        l
    });
    let mut t = lan_ticket(&kt, at, items.collect());
    t.source_type = "order".into();
    t
}

/// The server's row of that cart as `sent` left it, first sent at `first`, with
/// the dishes at `made` finished. `source`: `cart`, or `order` once it is sold.
fn cart_row(
    sent: &kds::KdsTicketView,
    first: i64,
    source: &str,
    made: &[usize],
) -> serde_json::Value {
    let items = sent.items.iter().enumerate().map(|(i, l)| {
        serde_json::json!({ "id": l.id, "qty": l.qty, "bumped": made.contains(&i),
            "line": { "name": l.name, "qty": l.qty, "modifiers": l.modifiers, "notes": l.notes } })
    });
    serde_json::json!({ "id": sent.id, "branch_id": testkit::BRANCH, "status": "firing", "source_type": source,
        "source_id": uid("the-cart"), "round_number": 1, "created_at": rfc(first), "items": items.collect::<Vec<_>>() })
}

/// The feed brings the row, at a later place than any before.
fn land(core: &MadarCore, row: serde_json::Value, seq: i64) {
    seed_rows(core, &[("kitchen_ticket", row)]);
    core.store
        .with_conn(|c| {
            Ok(c.execute(
                "UPDATE sync_rows SET seq=?1 WHERE type='kitchen_ticket'",
                [seq],
            )?)
        })
        .unwrap();
}

/// The board's dishes: name, amount, option, finished.
async fn plates(core: &MadarCore) -> Vec<(String, i32, String, bool)> {
    let tickets = core.kds_board(None).await.unwrap();
    assert!(tickets.len() <= 1, "one order is one ticket");
    let dishes = tickets.into_iter().flat_map(|t| t.ticket.items);
    dishes
        .map(|l| (l.name, l.qty, l.modifiers.join(","), l.bumped))
        .collect()
}

fn dish(name: &str, qty: i32, option: &str, made: bool) -> (String, i32, String, bool) {
    (name.into(), qty, option.into(), made)
}

/// A screen that has the server's copy of a cart, the internet then down.
async fn screen_with(row: serde_json::Value) -> (Arc<MadarCore>, Arc<Heard>, crate::LanBridge) {
    let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
    land(&screen, row, 5);
    let heard = Arc::new(Heard::default());
    let b = bridge(&screen, heard.clone());
    (screen, heard, b)
}

fn rung(heard: &Heard) -> usize {
    let events = heard.0.lock().unwrap();
    events.iter().filter(|e| *e == "kitchen.fired").count()
}

/// The internet drops after the server's copy of a sent cart is on the screen,
/// and the cart is changed and sent again over the shop's network: the change
/// shows, whether or not the screen heard the first send, also when a press
/// made the server's row newer without the change. The first send arriving late
/// changes nothing and rings nothing; the row that has the change takes over.
#[tokio::test]
async fn a_cart_changed_offline_shows_changed_over_the_servers_older_copy() {
    let before = [("Cola", 1, ""), ("Latte", 1, "Oat"), ("Latte", 1, "")];
    let changes: [&[(&str, i32, &str)]; 4] = [
        // A dish added, one taken off, an amount, one of two alike taken off.
        &[
            ("Cola", 1, ""),
            ("Latte", 1, "Oat"),
            ("Latte", 1, ""),
            ("Tea", 1, ""),
        ],
        &[("Latte", 1, "Oat"), ("Latte", 1, "")],
        &[("Cola", 3, ""), ("Latte", 1, "Oat"), ("Latte", 1, "")],
        &[("Cola", 1, ""), ("Latte", 1, "")],
    ];
    let t0 = now_ms() - 60_000;
    for after in changes {
        for heard_first in [false, true] {
            let (one, two) = (cart_sent(t0, &before), cart_sent(t0 + 20_000, after));
            // The oat latte is made, as the server knows.
            let (screen, heard, b) = screen_with(cart_row(&one, t0, "cart", &[1])).await;
            if heard_first {
                lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-1", &one, t0)]));
                assert_eq!(rung(&heard), 0, "on the board already");
            }
            lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-2", &two, t0 + 20_000)]));
            let now: Vec<_> = after
                .iter()
                .map(|(n, q, o)| dish(n, *q, o, *o == "Oat"))
                .collect();
            assert_eq!(plates(&screen).await, now, "heard first: {heard_first}");
            assert_eq!(rung(&heard), 1);

            // Someone finishes the plain latte on a screen that has internet.
            land(&screen, cart_row(&one, t0, "cart", &[1, 2]), 8);
            let pressed: Vec<_> = after
                .iter()
                .map(|(n, q, o)| dish(n, *q, o, *n == "Latte"))
                .collect();
            assert_eq!(
                plates(&screen).await,
                pressed,
                "a newer row, an older order"
            );

            if !heard_first {
                lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-1", &one, t0)]));
                assert_eq!(plates(&screen).await, pressed, "the first send, late");
            }
            let made: Vec<usize> = (0..after.len())
                .filter(|i| after[*i].0 == "Latte")
                .collect();
            land(&screen, cart_row(&two, t0, "cart", &made), 9);
            assert_eq!(plates(&screen).await, pressed, "the row with the change");
            assert!(crate::lan_kds_read(&screen.store).is_empty(), "alone again");
            assert_eq!(rung(&heard), 1, "and nothing rang twice");
        }
    }
}

/// A row with dishes no send heard here asked for is the server's news; and a
/// send heard late, that the row already has, is not laid over it.
#[tokio::test]
async fn the_servers_row_wins_over_a_send_it_already_has() {
    let t0 = now_ms() - 60_000;
    let one = cart_sent(t0, &[("Cola", 1, "")]);
    let two = cart_sent(t0 + 10_000, &[("Tea", 1, "")]);
    let three = cart_sent(t0 + 20_000, &[("Juice", 1, "")]);
    let (screen, heard, b) = screen_with(cart_row(&two, t0, "cart", &[])).await;
    lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-1", &one, t0)]));
    assert_eq!(plates(&screen).await, [dish("Tea", 1, "", false)]);
    assert_eq!(rung(&heard), 0);

    let (screen, _, b) = screen_with(cart_row(&one, t0, "cart", &[])).await;
    lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-2", &two, t0 + 10_000)]));
    assert_eq!(plates(&screen).await, [dish("Tea", 1, "", false)]);
    land(&screen, cart_row(&three, t0, "cart", &[]), 9);
    assert_eq!(plates(&screen).await, [dish("Juice", 1, "", false)]);
}

/// Of two alike, the one a cook finished is the one that stays finished: here,
/// and pressed on an older screen, which names no dish and shows the server's
/// copy, so its places are that copy's.
#[tokio::test]
async fn a_press_is_for_the_dish_the_cook_saw_when_a_cart_changes() {
    let t0 = now_ms() - 60_000;
    let one = cart_sent(
        t0,
        &[("Latte", 1, "Oat"), ("Latte", 1, ""), ("Cola", 1, "")],
    );
    let two = cart_sent(
        t0 + 20_000,
        &[("Latte", 1, ""), ("Cola", 1, ""), ("Tea", 1, "")],
    );
    let again = |b: &crate::LanBridge| {
        lan::LanInbound::lan_sync(b, &offer(vec![fired_entry("m-2", &two, t0 + 20_000)]));
    };
    let left = |cola: bool| {
        [
            dish("Latte", 1, "", false),
            dish("Cola", 1, "", cola),
            dish("Tea", 1, "", false),
        ]
    };

    // The oat latte finished here, then taken off the order.
    let (screen, _, b) = screen_with(cart_row(&one, t0, "cart", &[])).await;
    screen.kds_bump(one.items[0].id.clone()).await.unwrap();
    again(&b);
    assert_eq!(plates(&screen).await, left(false));
    // A press after the change, and one taken back.
    screen.kds_bump(two.items[1].id.clone()).await.unwrap();
    assert_eq!(plates(&screen).await, left(true));
    screen.kds_unbump(two.items[1].id.clone()).await.unwrap();
    assert_eq!(plates(&screen).await, left(false));

    // The same with the server's copy never here.
    let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&screen, Arc::new(Heard::default()));
    lan::LanInbound::lan_sync(&b, &offer(vec![fired_entry("m-1", &one, t0)]));
    screen.kds_bump(one.items[0].id.clone()).await.unwrap();
    again(&b);
    assert_eq!(plates(&screen).await, left(false));

    // An older screen: its third place is the cola, not the tea.
    for press_first in [false, true] {
        let (screen, _, b) = screen_with(cart_row(&one, t0, "cart", &[])).await;
        let press = pass_tap(&one.items[2].id, true, now_ms());
        if press_first {
            lan::LanInbound::lan_sync(&b, &press);
        }
        again(&b);
        if !press_first {
            lan::LanInbound::lan_sync(&b, &press);
        }
        assert_eq!(plates(&screen).await, left(true), "first: {press_first}");
    }

    // Taken back on a screen that has internet.
    let (screen, _, b) = screen_with(cart_row(&one, t0, "cart", &[2])).await;
    again(&b);
    assert_eq!(plates(&screen).await, left(true));
    land(&screen, cart_row(&one, t0, "cart", &[]), 9);
    assert_eq!(plates(&screen).await, left(false));
}

/// An order that is sold, finished or voided never comes back, or rings,
/// because of a send that arrives late; and a sale rung offline shows as sold
/// over the server's copy of its cart.
#[tokio::test]
async fn a_late_send_brings_back_no_order_that_is_over() {
    let t0 = now_ms() - 60_000;
    let one = cart_sent(t0, &[("Cola", 1, "")]);
    let two = cart_sent(t0 + 20_000, &[("Cola", 1, ""), ("Tea", 1, "")]);
    let late = || {
        offer(vec![
            fired_entry("m-2", &two, t0 + 20_000),
            fired_entry("m-1", &one, t0),
        ])
    };
    let mut finished = cart_row(&one, t0, "order", &[0]);
    finished["status"] = "ready".into();
    finished["closed_at"] = rfc(now_ms() - 3 * H).into();
    finished["close_reason"] = "bumped".into();
    let mut voided = cart_row(&one, t0, "order", &[]);
    voided["status"] = "voided".into();
    voided["closed_at"] = rfc(t0).into();
    voided["close_reason"] = "voided".into();
    for (row, left) in [
        (cart_row(&one, t0, "order", &[]), vec!["Cola".to_string()]),
        (finished, vec![]),
        (voided, vec![]),
    ] {
        let (screen, heard, b) = screen_with(row).await;
        lan::LanInbound::lan_sync(&b, &late());
        assert_eq!(to_make(&screen).await, left);
        assert_eq!(rung(&heard), 0);
    }

    // Voided offline, by an old till too: before the late sends or after them,
    // and still when a press moves the server's row of the cart.
    let op = serde_json::json!({ "op": "void_order", "teller_id": testkit::TELLER, "order_id": uid("the-cart") });
    let void = || {
        let op = op.to_string();
        offer(vec![lan_sync::LogEntry {
            key: lan_sync::event_key("m-void", Some(&op)),
            topic: "orders".into(),
            event_type: "order.voided".into(),
            data: "{}".into(),
            replay_op: Some(op),
            origin: "pos-1".into(),
            sent_at_ms: t0 + 30_000,
        }])
    };
    for void_first in [false, true] {
        let (screen, heard, b) = screen_with(cart_row(&one, t0, "cart", &[])).await;
        let mut words = vec![late(), void()];
        if void_first {
            words.reverse();
        }
        for w in &words {
            lan::LanInbound::lan_sync(&b, w);
        }
        assert!(to_make(&screen).await.is_empty(), "first: {void_first}");
        assert_eq!(rung(&heard), usize::from(!void_first));
        land(&screen, cart_row(&one, t0, "cart", &[]), 9);
        assert!(to_make(&screen).await.is_empty(), "the row moved");
    }
}

/// The till's side: a later send is never stamped before the one it changes,
/// even with the clock put back between them; its own board shows the change;
/// and no till has a second paper for dishes the kitchen has.
#[tokio::test]
async fn a_till_that_sends_a_cart_again_says_it_is_later_and_prints_nothing_twice() {
    let till = kitchen_branch_core("both", true).await;
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    assert!(till.kitchen_send_cart(None).await.unwrap());
    let fire = |n: usize| -> kds::KdsTicketView {
        serde_json::from_str(&logged(&till, "kitchen.fired")[n].data).unwrap()
    };
    // The clock was an hour fast for the first send.
    let mut first = fire(0);
    let at = kds::sent_ms(&first) + H;
    first.created_at = rfc(at);
    till.store
        .kv_put(
            &format!("{}{}", crate::LAN_KDS_SENDS, first.id),
            &serde_json::to_string(&[&first]).unwrap(),
        )
        .unwrap();
    land(&till, cart_row(&first, at, "cart", &[]), 5);
    till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
    assert!(till.kitchen_send_cart(None).await.unwrap());
    let second = fire(1);
    assert!(kds::sent_ms(&second) > at);
    assert_eq!(to_make(&till).await, ["Cola", "Tea"]);

    let peer = kitchen_branch_core("both", true).await;
    land(&peer, cart_row(&first, at, "cart", &[]), 5);
    let b = bridge(&peer, Arc::new(Heard::default()));
    lan::LanInbound::lan_sync(&b, &offer(logged(&till, "kitchen.fired").split_off(1)));
    assert_eq!(to_make(&peer).await, ["Cola", "Tea"]);
    assert!(till.cart_lines_unsent_to_kitchen(None).unwrap().is_empty());
    for core in [&till, &peer] {
        let papers = core.kitchen_papers_to_print(42, crate::receipt::PrinterBrand::Epson, true);
        assert!(papers.is_empty());
    }
}

// ── More of a dish that was made ────────────────────────────────────────────

/// The whole-cart kitchen paper, printed.
fn paper(core: &MadarCore) -> crate::receipt::KitchenSlip {
    let brand = crate::receipt::PrinterBrand::Epson;
    let chit = core.cart_kitchen_chit(None, None, None, false, 42, brand, None);
    core.cart_mark_kitchen_sent(None).unwrap();
    chit.unwrap().slip
}

fn hears(b: &crate::LanBridge, key: &str, t: &kds::KdsTicketView) {
    let entry = fired_entry(key, t, kds::sent_ms(t));
    lan::LanInbound::lan_sync(b, &offer(vec![entry]));
}

/// The notes on the lines still to be made.
async fn notes(core: &MadarCore) -> Vec<Option<String>> {
    let tickets = core.kds_board(None).await.unwrap();
    let dishes = tickets.into_iter().flat_map(|t| t.ticket.items);
    dishes.filter(|l| !l.bumped).map(|l| l.notes).collect()
}

/// One latte is made, then the order becomes two, and three: the kitchen is
/// asked for the difference only, with the internet or without, sent twice or
/// late. Fewer asks for nothing.
#[tokio::test]
async fn more_of_a_made_dish_asks_for_the_difference_only() {
    let t0 = now_ms() - 60_000;
    let sent = |step: i64, qty: i32| cart_sent(t0 + step * 1_000, &[("Latte", qty, "Oat")]);
    let latte = |qty: i32, made: bool| dish("Latte", qty, "Oat", made);
    let (one, two, three) = (sent(0, 1), sent(1, 2), sent(2, 3));
    for with_row in [false, true] {
        let row = cart_row(&one, t0, "cart", &[]);
        let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
        let b = bridge(&screen, Arc::new(Heard::default()));
        if with_row {
            land(&screen, row, 5);
        }
        hears(&b, "m-1", &one);
        screen.kds_bump(one.items[0].id.clone()).await.unwrap();
        hears(&b, "m-2", &two);
        assert_eq!(plates(&screen).await, [latte(1, true), latte(1, false)]);
        assert_eq!(notes(&screen).await, [Some("1 more".to_string())]);
        // Sent twice, and the first one late.
        hears(&b, "m-2b", &two);
        hears(&b, "m-1b", &one);
        assert_eq!(plates(&screen).await, [latte(1, true), latte(1, false)]);
        hears(&b, "m-3", &three);
        assert_eq!(plates(&screen).await, [latte(1, true), latte(2, false)]);
        // The extra ones made; then one fewer, and back.
        let more = kds::more_id(&one.items[0].id).unwrap();
        screen.kds_bump(more).await.unwrap();
        let all = [latte(1, true), latte(2, true)];
        assert_eq!(plates(&screen).await, all);
        hears(&b, "m-4", &sent(3, 2));
        assert_eq!(plates(&screen).await, all, "with the row: {with_row}");
        hears(&b, "m-5", &sent(4, 3));
        assert_eq!(plates(&screen).await, all);
    }

    // The sends the other way round.
    let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&screen, Arc::new(Heard::default()));
    for (key, t) in [("m-3", &three), ("m-1", &one), ("m-2", &two)] {
        hears(&b, key, t);
    }
    assert_eq!(plates(&screen).await, [latte(3, false)]);
}

/// Not made yet: the new amount, marked with the one before it; never two lines.
#[tokio::test]
async fn a_dish_not_made_yet_shows_its_new_amount_as_changed() {
    let t0 = now_ms() - 60_000;
    let screen = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&screen, Arc::new(Heard::default()));
    hears(&b, "m-1", &cart_sent(t0, &[("Latte", 2, "")]));
    assert_eq!(notes(&screen).await, [None]);
    hears(&b, "m-2", &cart_sent(t0 + 1_000, &[("Latte", 1, "")]));
    assert_eq!(plates(&screen).await, [dish("Latte", 1, "", false)]);
    let changed = Some("Changed, was 2".to_string());
    assert_eq!(notes(&screen).await, std::slice::from_ref(&changed));
    hears(&b, "m-3", &cart_sent(t0 + 2_000, &[("Latte", 1, "")]));
    assert_eq!(notes(&screen).await, [changed], "sent twice");

    // The server's row says so too.
    let mut row = cart_row(&cart_sent(t0, &[("Latte", 2, "")]), t0, "order", &[]);
    row["items"][0]["line"]["was_qty"] = 1.into();
    let (screen, _, _) = screen_with(row).await;
    assert_eq!(notes(&screen).await, [Some("Changed, was 1".to_string())]);
}

/// A press made on one latte is for one, also where the order was two already
/// when it was heard: on a copy, and on the server's row. An older screen's says
/// no amount: all of the line.
#[tokio::test]
async fn a_press_on_one_does_not_finish_two() {
    let t0 = now_ms() - 60_000;
    let one = cart_sent(t0, &[("Latte", 1, "")]);
    let two = cart_sent(t0 + 1_000, &[("Latte", 2, "")]);
    let cook = testkit::offline_core("http://127.0.0.1:1", "").await;
    hears(&bridge(&cook, Arc::new(Heard::default())), "m-1", &one);
    cook.kds_bump(one.items[0].id.clone()).await.unwrap();
    let tap = logged(&cook, "kitchen.item_bumped");
    let split = [dish("Latte", 1, "", true), dish("Latte", 1, "", false)];

    let pass = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&pass, Arc::new(Heard::default()));
    hears(&b, "m-2", &two);
    lan::LanInbound::lan_sync(&b, &offer(tap.clone()));
    assert_eq!(plates(&pass).await, split);

    let (pass, _, b) = screen_with(cart_row(&two, t0, "cart", &[])).await;
    lan::LanInbound::lan_sync(&b, &offer(tap));
    assert_eq!(plates(&pass).await, split);

    // Finished on a screen with internet, whose row had one.
    let (pass, _, b) = screen_with(cart_row(&one, t0, "cart", &[])).await;
    hears(&b, "m-2", &two);
    land(&pass, cart_row(&one, t0, "cart", &[0]), 8);
    assert_eq!(plates(&pass).await, split);
    // The row with the change takes over, as the server split it.
    let mut laid = two.clone();
    let mut made = one.clone();
    made.items[0].bumped = true;
    kds::change_order(&made.items, &Default::default(), &mut laid);
    land(&pass, cart_row(&laid, t0, "cart", &[0]), 9);
    assert_eq!(plates(&pass).await, split);
    assert!(crate::lan_kds_read(&pass.store).is_empty());

    let pass = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&pass, Arc::new(Heard::default()));
    hears(&b, "m-2", &two);
    lan::LanInbound::lan_sync(&b, &pass_tap(&two.items[0].id, true, now_ms()));
    assert_eq!(plates(&pass).await, [dish("Latte", 2, "", true)]);
}

/// The whole-cart paper after a change has what was added only, also when the
/// kitchen screen had it first; asked for again with nothing new, it says that
/// it is a copy. A parked cart remembers.
#[tokio::test]
async fn a_second_paper_has_only_what_was_added() {
    let till = kitchen_branch_core("both", true).await;
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    let press = || async {
        till.kitchen_send_cart(None).await.unwrap();
        let slip = paper(&till);
        let items = slip.items.into_iter().map(|i| (i.item, i.qty));
        (items.collect::<Vec<_>>(), slip.mark.is_some())
    };
    let cola = |qty: i64| vec![("Cola".to_string(), qty)];
    assert_eq!(press().await, (cola(1), false));
    let key = till.cart_lines(None).unwrap().remove(0).key;
    till.cart_set_qty(None, key.clone(), 3).unwrap();
    till.hold_cart(None, "Sara".into(), None, None).unwrap();
    let parked = till.list_drafts().unwrap().remove(0).id;
    till.restore_draft(None, parked).unwrap();
    assert_eq!(press().await, (cola(2), false));
    assert_eq!(press().await, (cola(3), true), "a copy, and it says so");
    till.cart_set_qty(None, key, 2).unwrap();
    assert_eq!(press().await, (cola(2), true), "fewer asks for nothing");
}

/// One, two, three, each made as it was asked for on one screen: another that
/// hears the presses late and in any order shows the same, on a copy and on the
/// server's row.
#[tokio::test]
async fn presses_heard_the_wrong_way_round_show_the_same() {
    let t0 = now_ms() - 60_000;
    let sent = |step: i64, qty: i32| cart_sent(t0 + step * 1_000, &[("Latte", qty, "")]);
    let cook = testkit::offline_core("http://127.0.0.1:1", "").await;
    let b = bridge(&cook, Arc::new(Heard::default()));
    let mut id = sent(0, 1).items[0].id.clone();
    for step in 0..3 {
        hears(&b, &format!("m-{step}"), &sent(step, step as i32 + 1));
        cook.kds_bump(id.clone()).await.unwrap();
        id = kds::more_id(&id).unwrap();
    }
    let made = vec![dish("Latte", 1, "", true); 3];
    assert_eq!(plates(&cook).await, made);
    let mut taps = logged(&cook, "kitchen.item_bumped");
    assert_eq!(taps.len(), 3);
    taps.reverse();
    for with_row in [false, true] {
        let pass = testkit::offline_core("http://127.0.0.1:1", "").await;
        let b = bridge(&pass, Arc::new(Heard::default()));
        if with_row {
            land(&pass, cart_row(&sent(2, 3), t0, "cart", &[]), 5);
        } else {
            hears(&b, "m-2", &sent(2, 3));
        }
        for tap in &taps {
            lan::LanInbound::lan_sync(&b, &offer(vec![tap.clone()]));
        }
        assert_eq!(plates(&pass).await, made, "with the row: {with_row}");
    }
}

/// A dish made, taken off the order and put on again is to be made again, on the
/// screen that made it and on one that only heard the press.
#[tokio::test]
async fn a_dish_put_on_again_is_made_again() {
    let tea = ("Tea", 1, "");
    let latte = ("Latte", 1, "");
    let cook = testkit::offline_core("http://127.0.0.1:1", "").await;
    let pass = testkit::offline_core("http://127.0.0.1:1", "").await;
    let on_cook = bridge(&cook, Arc::new(Heard::default()));
    let on_pass = bridge(&pass, Arc::new(Heard::default()));
    let first = cart_sent(now_ms() - 60_000, &[tea, latte]);
    hears(&on_cook, "m-1", &first);
    hears(&on_pass, "m-1", &first);
    cook.kds_bump(first.items[1].id.clone()).await.unwrap();
    let tap = offer(logged(&cook, "kitchen.item_bumped"));
    lan::LanInbound::lan_sync(&on_pass, &tap);
    let t0 = now_ms() + 1_000;
    for (screen, b) in [(&cook, &on_cook), (&pass, &on_pass)] {
        hears(b, "m-2", &cart_sent(t0, &[tea]));
        hears(b, "m-3", &cart_sent(t0 + 1_000, &[tea, latte]));
        let both = [dish("Tea", 1, "", false), dish("Latte", 1, "", false)];
        assert_eq!(plates(screen).await, both);
    }
}

// ── The kitchen's notes ─────────────────────────────────────────────────────

/// "Send to kitchen": the screens and the paper. What each says of every dish:
/// the paper's big word, its notes for the whole order, and (dish, amount, note);
/// the screens' (dish, note).
#[allow(clippy::type_complexity)]
async fn to_kitchen(
    till: &MadarCore,
) -> (
    Option<String>,
    Vec<String>,
    Vec<(String, i64, String)>,
    Vec<(String, String)>,
) {
    assert!(till.kitchen_send_cart(None).await.unwrap());
    let sent = cart_sends(till).pop().unwrap();
    let on_screen = sent["lines"].as_array().unwrap().iter().map(|l| {
        let said = |k: &str| l[k].as_str().unwrap_or_default().to_string();
        (said("name"), said("notes"))
    });
    let slip = paper(till);
    let items = slip.items.into_iter();
    (
        slip.mark,
        slip.top_notes,
        items
            .map(|i| (i.item, i.qty, i.note.unwrap_or_default()))
            .collect(),
        on_screen.collect(),
    )
}

fn write_on(till: &MadarCore, dish: &str, note: Option<&str>) {
    let lines = till.cart_lines(None).unwrap();
    let key = lines.into_iter().find(|l| l.name == dish).unwrap().key;
    till.cart_set_line_kitchen_note(None, key, note.map(Into::into))
        .unwrap();
}

/// An allergy is written in a kitchen note: it is on every paper and every send
/// of the order, printed before or not, parked and brought back, or with the till
/// started again in between; never on the next order. All of it with the internet
/// off. A changed one prints again and says so; a deleted one is gone.
#[tokio::test]
async fn a_kitchen_note_stays_with_its_order_until_it_is_over() {
    for between in ["nothing", "parked", "restarted"] {
        let db = std::env::temp_dir().join(format!("madar_notes_{}.sqlite", uuid::Uuid::new_v4()));
        let db = db.to_string_lossy().to_string();
        let open = || testkit::offline_core("http://127.0.0.1:1", &db);
        let mut till = open().await;
        seed_methods(&till);
        seed_kitchen(&till, "both");
        seed_kitchen_screen(&till);
        till.open_till(0, None).await.unwrap();
        let cola = |qty: i64, note: &str| ("Cola".to_string(), qty, note.to_string());
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        write_on(&till, "Cola", Some("no ice"));
        till.cart_set_kitchen_note(None, Some("nuts".into()))
            .unwrap();
        let (mark, top, dishes, screen) = to_kitchen(&till).await;
        assert_eq!((mark, top), (None, vec!["nuts".to_string()]));
        assert_eq!(dishes, [cola(1, "no ice")]);
        assert!(screen[0].1.contains("no ice") && screen[0].1.contains("nuts"));

        match between {
            "parked" => {
                till.hold_cart(None, "Sara".into(), None, None).unwrap();
                till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
                    .unwrap();
                assert_eq!(till.cart_lines(None).unwrap()[0].kitchen_note, None);
                assert_eq!(till.cart_kitchen_note(None).unwrap(), None);
                till.cart_clear(None).unwrap();
                let id = till.list_drafts().unwrap().remove(0).id;
                till.restore_draft(None, id).unwrap();
            }
            "restarted" => {
                drop(till);
                till = open().await;
            }
            _ => {}
        }

        // A dish added: the paper has it alone, the screens have every note.
        till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
        let (mark, top, dishes, screen) = to_kitchen(&till).await;
        assert_eq!((mark, top), (None, vec!["nuts".to_string()]), "{between}");
        assert_eq!(dishes, [("Tea".to_string(), 1, String::new())], "{between}");
        assert!(screen[0].1.contains("no ice"), "{between}");
        assert!(screen.iter().all(|d| d.1.contains("nuts")), "{between}");

        // Printed again: the whole order, a copy, its notes as they were.
        let (mark, top, dishes, _) = to_kitchen(&till).await;
        assert!(mark.unwrap().starts_with("REPRINT"));
        assert_eq!((top.len(), dishes.len()), (1, 2));
        assert_eq!(dishes[0], cola(1, "no ice"));

        // Changed after printing, on one dish; then the order's.
        write_on(&till, "Cola", Some("no ice, no sugar"));
        let (mark, _, dishes, screen) = to_kitchen(&till).await;
        assert!(mark.unwrap().starts_with("NOTE CHANGED"));
        assert_eq!(dishes.len(), 1, "that dish alone");
        assert!(dishes[0].2.starts_with("REPRINT"));
        assert!(dishes[0].2.ends_with("Note changed: no ice, no sugar"));
        assert!(screen[0].1.ends_with("Note changed: no ice, no sugar"));
        assert!(!screen[1].1.contains("changed"), "the other dish's is not");
        till.cart_set_kitchen_note(None, Some("nuts, milk".into()))
            .unwrap();
        let (mark, top, dishes, _) = to_kitchen(&till).await;
        assert!(mark.unwrap().starts_with("NOTE CHANGED"));
        assert_eq!((top, dishes.len()), (vec!["nuts, milk".to_string()], 2));
        assert!(dishes[0].2.ends_with("nuts, milk · no ice, no sugar"));

        // Changed with one more of the dish: the new one is food, the other not.
        write_on(&till, "Cola", Some("extra ice"));
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        let (mark, _, dishes, _) = to_kitchen(&till).await;
        assert_eq!((mark, &dishes[0]), (None, &cola(1, "extra ice")));
        assert_eq!((dishes.len(), dishes[1].1), (2, 1));
        assert!(dishes[1].2.starts_with("REPRINT"));

        // Deleted: gone everywhere, and the paper that has it is put right.
        write_on(&till, "Cola", None);
        let (_, _, dishes, screen) = to_kitchen(&till).await;
        assert!(dishes[0].2.ends_with("Note removed"));
        assert!(!format!("{dishes:?}{screen:?}").contains("ice"));
        let (_, _, dishes, _) = to_kitchen(&till).await;
        assert_eq!(dishes[0], cola(2, ""));

        // Changed and charged at once: the papers after the receipt carry it.
        write_on(&till, "Tea", Some("oat milk"));
        let left = till.cart_lines_unsent_to_kitchen(None).unwrap();
        assert_eq!(left.len(), 1);
        assert!(left[0]
            .kitchen_note
            .as_deref()
            .unwrap()
            .contains("oat milk"));
        till.checkout(None, checkout_input()).await.unwrap();
        till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
        let (mark, top, dishes, screen) = to_kitchen(&till).await;
        assert_eq!((mark, top), (None, vec![]), "the next customer's");
        assert_eq!(dishes, [("Tea".to_string(), 1, String::new())]);
        assert_eq!(screen, [("Tea".to_string(), String::new())]);
        drop(till);
        let _ = std::fs::remove_file(&db);
    }
}

/// What is typed while the printer works is not on that paper: it goes next. And
/// an order that took the place of the printed one is not on paper at all.
#[tokio::test]
async fn a_note_written_while_the_printer_works_is_not_taken_as_printed() {
    let till = kitchen_branch_core("both", true).await;
    let brand = crate::receipt::PrinterBrand::Epson;
    let build = || till.cart_kitchen_chit(None, None, None, false, 42, brand, None);
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    build().unwrap();
    write_on(&till, "Cola", Some("nuts"));
    till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
    till.cart_mark_kitchen_sent(None).unwrap();
    let slip = build().unwrap().slip;
    let dishes: Vec<_> = slip.items.iter().map(|i| i.item.as_str()).collect();
    assert_eq!(dishes, ["Tea", "Cola"]);
    assert!(slip.items[1].note.as_deref().unwrap().contains("nuts"));

    till.cart_clear(None).unwrap();
    till.cart_add(None, uid("tea"), "Tea".into(), 800).unwrap();
    till.cart_mark_kitchen_sent(None).unwrap();
    let slip = build().unwrap().slip;
    assert_eq!((slip.mark, slip.items.len()), (None, 1));

    // Parked while it prints, with another rung meanwhile: the parked one is on
    // paper when it is back, and the other never was.
    till.hold_cart(None, "Sara".into(), None, None).unwrap();
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    till.cart_mark_kitchen_sent(None).unwrap();
    assert_eq!(till.cart_lines_unsent_to_kitchen(None).unwrap().len(), 1);
    assert_eq!(build().unwrap().slip.mark, None);
    till.cart_clear(None).unwrap();
    let id = till.list_drafts().unwrap().remove(0).id;
    till.restore_draft(None, id).unwrap();
    assert!(till.cart_lines_unsent_to_kitchen(None).unwrap().is_empty());
    assert!(build().unwrap().slip.mark.unwrap().starts_with("REPRINT"));
}

/// A note changed after the dish went to the screens says so there, and still
/// does when the order is charged: the sale's words replace the ones sent ahead.
#[tokio::test]
async fn a_changed_note_says_so_on_the_screens_until_the_order_is_over() {
    let till = kitchen_branch_core("kds", true).await;
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    write_on(&till, "Cola", Some("nuts"));
    assert!(till.kitchen_send_cart(None).await.unwrap());
    write_on(&till, "Cola", Some("milk"));
    assert!(till.kitchen_send_cart(None).await.unwrap());
    let sent: Vec<_> = cart_sends(&till)
        .iter()
        .map(|s| s["lines"][0]["notes"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(sent, ["nuts", "Note changed: milk"]);
    till.checkout(None, checkout_input()).await.unwrap();
    let sold = logged(&till, "kitchen.fired").pop().unwrap().data;
    let sold: kds::KdsTicketView = serde_json::from_str(&sold).unwrap();
    assert_eq!(sold.items[0].notes.as_deref(), Some("Note changed: milk"));
}

/// A cart that printed and becomes a table's bill takes its notes along: to the
/// server, to the screens and on the round's papers.
#[tokio::test]
async fn a_tables_bill_has_the_kitchen_notes_that_printed_before() {
    let till = kitchen_branch_core("both", true).await;
    till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    write_on(&till, "Cola", Some("no ice"));
    till.cart_set_kitchen_note(None, Some("nuts".into()))
        .unwrap();
    paper(&till);
    write_on(&till, "Cola", Some("no ice, no sugar"));
    till.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let pending = till.store.pending().unwrap();
    let fire = pending.iter().find(|i| i.op_type == "open_ticket").unwrap();
    let cmd: serde_json::Value = serde_json::from_str(&fire.payload).unwrap();
    let screen = logged(&till, "kitchen.fired").pop().unwrap().data;
    let papers = till.kitchen_papers_to_print(42, crate::receipt::PrinterBrand::Epson, true);
    let paper = format!("{:?}", papers[0].chit.chit);
    for said in [cmd["request"]["kitchen_notes"].to_string(), screen, paper] {
        assert!(said.contains("no ice") && said.contains("nuts"), "{said}");
    }
    assert_eq!(till.cart_kitchen_note(None).unwrap(), None);
}

// ── Food sent ahead, then put on a table's bill ─────────────────────────────

/// Table 5 of the floor, as this till knows it.
fn seat_table_5(core: &MadarCore) -> String {
    let table = uid("table-5");
    let tables = serde_json::json!([{ "id": table, "branch_id": testkit::BRANCH, "label": "5" }]);
    core.store
        .kv_put(crate::held::K_FLOOR_TABLES, &tables.to_string())
        .unwrap();
    assert_eq!(
        crate::held::table_label(&core.store, Some(&table)).as_deref(),
        Some("5")
    );
    table
}

/// The counter's cart goes to `table`, and onto its bill: a new one, or `bill`.
async fn onto_the_bill(till: &MadarCore, table: &str, bill: Option<String>) -> String {
    let onto = Some(table.to_string());
    till.hold_cart_on_table(None, "Sara".into(), None, None, onto)
        .unwrap();
    let id = till.list_drafts().unwrap().remove(0).id;
    till.restore_draft(None, id).unwrap();
    let table = Some(table.to_string());
    match bill {
        Some(id) => till.add_ticket_round(table, id).await.unwrap(),
        None => till
            .fire_ticket(table, None, None, None, None, None)
            .await
            .unwrap(),
    }
    .ticket_id
}

/// The last ticket this till put on the screens, and the round behind it.
fn last_fire(till: &MadarCore) -> (kds::KdsTicketView, serde_json::Value) {
    let e = logged(till, "kitchen.fired").pop().unwrap();
    let op = serde_json::from_str(&e.replay_op.expect("the round goes along")).unwrap();
    (serde_json::from_str(&e.data).unwrap(), op)
}

/// Sent ahead, one of it made, one more dish added, and put on a bill: on every
/// screen it is the ticket they have, at its table now, with the made dish made
/// and only the new one asked for; whether the server's row of the cart came
/// before, after or never. An older till's or screen's send of it that comes
/// late changes nothing.
#[tokio::test]
async fn a_sent_cart_put_on_a_bill_is_the_ticket_the_screens_have() {
    for open_already in [false, true] {
        for row in ["never", "before", "after"] {
            let case = format!("open already: {open_already}, row: {row}");
            let till = kitchen_branch_core("kds", true).await;
            let table = seat_table_5(&till);
            let bill = if open_already {
                till.cart_add(None, uid("fries"), "Fries".into(), 900)
                    .unwrap();
                let first = onto_the_bill(&till, &table, None).await;
                Some(first)
            } else {
                None
            };
            for d in ["Cola", "Tea"] {
                till.cart_add(None, uid(&d.to_lowercase()), d.into(), 1_000)
                    .unwrap();
            }
            write_on(&till, "Cola", Some("nuts"));
            assert!(till.kitchen_send_cart(None).await.unwrap());
            let sent: kds::KdsTicketView =
                serde_json::from_str(&logged(&till, "kitchen.fired").pop().unwrap().data).unwrap();

            let screen = kitchen_branch_core("kds", true).await;
            let b = bridge(&screen, Arc::new(Heard::default()));
            let at = kds::sent_ms(&sent);
            hears(&b, "m-sent", &sent);
            if row == "before" {
                land(&screen, cart_row(&sent, at, "cart", &[]), 5);
            }
            screen.kds_bump(sent.items[0].id.clone()).await.unwrap();

            till.cart_add(None, uid("cake"), "Cake".into(), 2_000)
                .unwrap();
            write_on(&till, "Tea", Some("milk"));
            onto_the_bill(&till, &table, bill).await;
            let (fired, op) = last_fire(&till);
            assert_eq!(fired.id, sent.id, "{case}");
            assert_eq!(fired.table_label.as_deref(), Some("5"), "{case}");
            let key = op["request"]["round_idempotency_key"]
                .as_str()
                .or(op["request"]["idempotency_key"].as_str());
            assert_eq!(key, cart_sends(&till)[0]["cart_key"].as_str(), "{case}");
            let entry = logged(&till, "kitchen.fired").pop().unwrap();
            lan::LanInbound::lan_sync(&b, &offer(vec![entry]));
            if row == "after" {
                land(&screen, cart_row(&sent, at, "cart", &[]), 5);
            }
            for late in [false, true] {
                if late {
                    hears(&b, "m-sent-late", &sent);
                }
                let shown = screen.board_ticket(&sent.id).unwrap();
                assert_eq!(shown.table_label.as_deref(), Some("5"), "{case}");
                let dishes: Vec<_> = shown
                    .items
                    .iter()
                    .map(|l| (l.name.as_str(), l.qty, l.bumped))
                    .collect();
                let all = [("Cola", 1, true), ("Tea", 1, false), ("Cake", 1, false)];
                assert_eq!(dishes, all, "{case}, late: {late}");
                let tea = shown.items[1].notes.clone().unwrap();
                assert_eq!(tea.matches("milk").count(), 1, "{case}: {tea}");
            }
            // The server made it the bill's: the row is the word from here.
            let mut row = cart_row(&fired, now_ms(), "open_ticket", &[0]);
            row["table_label"] = "5".into();
            land(&screen, row, 9);
            assert_eq!(to_make(&screen).await, ["Tea", "Cake"], "{case}");
        }
    }
}

/// The bill is called off with the internet down: the food sent ahead for it
/// comes off this till's screen and another's, which have the server's row of the
/// cart, or only heard of it.
#[tokio::test]
async fn a_voided_bill_calls_off_the_food_that_was_sent_ahead_of_it() {
    for with_row in [false, true] {
        let till = kitchen_branch_core("kds", true).await;
        let table = seat_table_5(&till);
        till.cart_add(None, uid("cola"), "Cola".into(), 1_000)
            .unwrap();
        assert!(till.kitchen_send_cart(None).await.unwrap());
        let sent: kds::KdsTicketView =
            serde_json::from_str(&logged(&till, "kitchen.fired")[0].data).unwrap();
        let screen = kitchen_branch_core("kds", true).await;
        let b = bridge(&screen, Arc::new(Heard::default()));
        if with_row {
            for core in [&till, &screen] {
                land(core, cart_row(&sent, kds::sent_ms(&sent), "cart", &[]), 5);
            }
        }
        let bill = onto_the_bill(&till, &table, None).await;
        lan::LanInbound::lan_sync(&b, &offer(logged(&till, "kitchen.fired")));
        assert_eq!(to_make(&screen).await, ["Cola"], "with the row: {with_row}");
        till.session.write().unwrap().as_mut().unwrap().authz = Some(crate::session::AuthzGrants {
            capabilities: vec!["tickets.void".into()],
            ..Default::default()
        });
        till.void_ticket(bill, None, None).await.unwrap();
        lan::LanInbound::lan_sync(&b, &offer(said_of_a_void(&till, false)));
        for core in [&till, &screen] {
            assert!(to_make(core).await.is_empty(), "with the row: {with_row}");
        }
    }
}

/// One line taken off such a bill. Before the server has heard of the bill the
/// till says that it cannot yet, queues nothing and leaves the food with the cook;
/// once it has, the dish comes off every screen, and the rest is still made.
#[tokio::test]
async fn a_line_taken_off_a_bill_calls_off_the_food_that_was_sent_ahead_of_it() {
    let till = kitchen_branch_core("kds", true).await;
    let table = seat_table_5(&till);
    for d in ["Cola", "Tea"] {
        till.cart_add(None, uid(&d.to_lowercase()), d.into(), 1_000)
            .unwrap();
    }
    assert!(till.kitchen_send_cart(None).await.unwrap());
    let screen = kitchen_branch_core("kds", true).await;
    let b = bridge(&screen, Arc::new(Heard::default()));
    let bill = onto_the_bill(&till, &table, None).await;
    lan::LanInbound::lan_sync(&b, &offer(logged(&till, "kitchen.fired")));
    let ok = || Some(crate::trust_tests::approval("tickets.void"));
    let line = till.get_ticket(bill.clone()).await.unwrap().lines[0]
        .id
        .clone();
    let said = till
        .void_ticket_line(bill.clone(), line, Some("mistake".into()), ok())
        .await;
    assert!(matches!(said, Err(crate::CoreError::Validation { .. })));
    let queued = till.store.pending().unwrap();
    assert!(queued.iter().all(|o| o.op_type != "void_ticket_line"));
    for core in [&till, &screen] {
        assert_eq!(to_make(core).await, ["Cola", "Tea"]);
    }

    // The bill has landed: its lines have names at the server.
    let (fired, _) = last_fire(&till);
    let mut row = cart_row(&fired, now_ms(), "open_ticket", &[]);
    row["source_id"] = bill.clone().into();
    for (i, name) in ["Cola", "Tea"].into_iter().enumerate() {
        row["items"][i]["open_ticket_item_id"] = uid(&format!("bill-{name}")).into();
    }
    for core in [&till, &screen] {
        land(core, row.clone(), 9);
    }
    till.void_ticket_line(bill, uid("bill-Cola"), Some("mistake".into()), ok())
        .await
        .unwrap();
    lan::LanInbound::lan_sync(&b, &offer(said_of_a_void(&till, false)));
    for core in [&till, &screen] {
        assert_eq!(to_make(core).await, ["Tea"]);
    }
}

// ── A combo's chits after its receipt ───────────────────────────────────────

/// A combo sold at the counter printed one chit, where its FIRST dish goes:
/// the other kitchen got nothing, and a combo opening with a drink nobody
/// makes printed none. Each dish goes to its own printer, as on a round.
#[tokio::test]
async fn a_combos_dishes_each_print_at_their_own_station() {
    let core = testkit::offline_core("http://127.0.0.1:1", "").await;
    let mut bar = station(&uid("bar"), "Bar", false, Some("10.0.0.60"));
    bar["sort_order"] = 1.into();
    seed_rows(
        &core,
        &[(
            "branch_settings",
            serde_json::json!({ "id": testkit::BRANCH, "kitchen_routing_effective": "till",
                "kitchen_chit_print": "auto_after_receipt",
                "kitchen_stations": [station(&uid("grill"), "Grill", false, Some("10.0.0.50")), bar],
                "kitchen_routes": { "categories": [], "items": [
                    { "menu_item_id": uid("burger"), "station_id": uid("grill") },
                    { "menu_item_id": uid("fries"), "station_id": uid("grill") },
                    { "menu_item_id": uid("shake"), "station_id": uid("bar") } ] } }),
        )],
    );
    core.cart_add(None, uid("meal"), "Meal".into(), 15_000)
        .unwrap();
    let mut meal = core.cart_lines(None).unwrap().remove(0);
    meal.kind = crate::menu::KIND_COMBO.into();
    // The cola is nobody's to make.
    meal.parts = ["cola", "burger", "shake", "fries"]
        .into_iter()
        .map(|id| crate::cart::CartPartView {
            item_id: uid(id),
            item_name: id.into(),
            qty: 1,
            ..Default::default()
        })
        .collect();
    let chits = core
        .auto_kitchen_chits(
            vec![meal],
            None,
            None,
            false,
            None,
            None,
            42,
            crate::receipt::PrinterBrand::Epson,
            None,
            false,
        )
        .unwrap();
    let papers: Vec<(Option<String>, Vec<String>)> = chits
        .into_iter()
        .map(|c| {
            (
                c.target.host,
                c.chit.items.into_iter().map(|i| i.item).collect(),
            )
        })
        .collect();
    assert_eq!(
        papers,
        vec![
            (
                Some("10.0.0.50".into()),
                vec!["burger".into(), "fries".into()]
            ),
            (Some("10.0.0.60".into()), vec!["shake".into()]),
        ]
    );
}

/// "Allergy: nuts", written for the whole order, is on every dish of every
/// screen: the copy the shop's network carries, the copy a screen makes later
/// from the envelope, and what the server is sent to word its own from. A
/// section's screen shows only its own dishes, so once on the card is not enough.
#[tokio::test]
async fn the_orders_notes_are_on_every_dish_a_screen_shows() {
    let core = kitchen_branch_core("kds", true).await;
    let ring = || {
        for (d, name) in [("burger", "Burger"), ("cola", "Cola")] {
            core.cart_add(None, uid(d), name.into(), 5_000).unwrap();
        }
        core.cart_set_note(None, Some("Allergy: nuts".into()))
            .unwrap();
        core.cart_set_kitchen_note(None, Some("Together".into()))
            .unwrap();
        let cola = core.cart_lines(None).unwrap()[1].key.clone();
        core.cart_set_line_kitchen_note(None, cola, Some("No ice".into()))
            .unwrap();
    };
    let on = |t: &kds::KdsTicketView| -> Vec<String> {
        t.items
            .iter()
            .map(|l| l.notes.clone().unwrap_or_default())
            .collect()
    };
    let want = [
        "Allergy: nuts — Together",
        "Allergy: nuts — Together — No ice",
    ];

    // A bill's first round, and one added to it.
    ring();
    let bill = core
        .fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    ring();
    core.add_ticket_round(None, bill).await.unwrap();
    let fired = logged(&core, "kitchen.fired");
    assert_eq!(fired.len(), 2);
    for e in fired {
        assert_eq!(on(&serde_json::from_str(&e.data).unwrap()), want);
        let env: serde_json::Value = serde_json::from_str(&e.replay_op.unwrap()).unwrap();
        assert_eq!(
            env["request"]["kitchen_notes"],
            serde_json::json!(["Together", "Together — No ice"])
        );
        let later = kds::projection_from_envelope(
            &env,
            &Default::default(),
            "now",
            &kds::ProjectionRouting::default(),
        )
        .unwrap();
        assert_eq!(on(&later), want, "made later from the envelope");
        // The kitchen's words are never the bill's.
        assert_eq!(env["request"]["notes"], "Allergy: nuts");
    }

    // A counter cart sent ahead, then sold: the same words both times.
    ring();
    assert!(core.kitchen_send_cart(None).await.unwrap());
    let sent = cart_sends(&core).remove(0);
    assert_eq!(sent["lines"][0]["notes"], want[0]);
    assert_eq!(sent["lines"][1]["notes"], want[1]);
    core.checkout(None, checkout_input()).await.unwrap();
    let fired = logged(&core, "kitchen.fired");
    assert_eq!(fired.len(), 4);
    for e in &fired[2..] {
        assert_eq!(on(&serde_json::from_str(&e.data).unwrap()), want);
    }

    // Nothing written: the request is the one it always was.
    core.cart_add(None, uid("cola"), "Cola".into(), 1_000)
        .unwrap();
    core.fire_ticket(None, None, None, None, None, None)
        .await
        .unwrap();
    let env = logged(&core, "kitchen.fired").pop().unwrap();
    assert!(!env.replay_op.unwrap().contains("kitchen_notes"));
    let t: kds::KdsTicketView = serde_json::from_str(&env.data).unwrap();
    assert_eq!(t.items[0].notes, None);
}
