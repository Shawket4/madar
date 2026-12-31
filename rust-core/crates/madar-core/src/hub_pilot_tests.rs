//! What a first branch with real guests met (the fifth review): a sale voided
//! under the shop's own name for it, a clock nobody set, a void its till never
//! confirmed, and a device put in another branch.

use std::sync::atomic::{AtomicI64, Ordering::Relaxed};
use std::sync::Arc;

use madar_hub::cloud::HubAct;
use madar_hub::Act;
use madar_time::ext::*;
use serde_json::{json, Value};

use crate::branch_hub_tests::server;
use crate::hub_ask_tests::{alone, counter_sale, full, killed, may};
use crate::hub_run_tests::{
    open_till, pass, people_of, pin_hash, put_people, queued, refusal, shop, CASH,
};
use crate::hub_send_tests::{of, send, shop_server, waiting, Refuses};
use crate::offline_b_tests::ring;
use crate::testkit::{Stub, TELLER};
use crate::trust_tests::{approval, MANAGER};
use crate::MadarCore;

const HOUR: i64 = 3_600;

async fn void(c: &MadarCore, sale: &str) -> Result<(), crate::error::CoreError> {
    c.void_order_approved(sale.into(), "mistake".into(), None, false, None)
        .await
}

fn sales(c: &MadarCore) -> Vec<(String, Option<String>)> {
    let read = |c: &rusqlite::Connection| {
        let mut q = c.prepare("SELECT okey, server_id FROM ledger_orders ORDER BY rowid")?;
        let rows = q.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    };
    c.store.with_conn(read).unwrap()
}

/// This device's own pull brings the sale.
fn pulled(c: &MadarCore, okey: &str, id: &str) {
    let write = |c: &rusqlite::Connection| {
        let sql = "UPDATE ledger_orders SET server_id = ?2 WHERE okey = ?1";
        assert_eq!(c.execute(sql, [okey, id])?, 1);
        Ok(())
    };
    c.store.with_conn(write).unwrap();
}

// ── The sale's name ─────────────────────────────────────────────────────────

/// A sale booked through the main device, on a till that never pulled it since:
/// its void and its refund name it by the shop's own name, which the server
/// knows from a hub (`tests/hub_sync_tests.rs` there books these very
/// envelopes). Once the till knows the server's id, they go with that, also
/// when they were in the log before.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_and_a_refund_name_a_sale_this_till_never_pulled() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 2).await;
    pass(&[&shop[0], &shop[1]], 25).await;
    let main = usize::from(shop[1].hub_status().here);
    let (hub, b) = (&*shop[main], &*shop[1 - main]);
    for c in [hub, b] {
        may(c, TELLER, &[Act::VoidSale, Act::Refund]);
    }
    open_till(b).await;
    for price in [5_000, 6_000, 7_000, 8_000] {
        ring(b, price, CASH, price).await;
    }
    send(&[hub, b], 8).await;
    let sold = sales(b);
    assert_eq!(of(&stub, "create_order").len(), 4);
    assert!(sold.iter().all(|(_, id)| id.is_none()), "never pulled");
    assert!(waiting(b).is_empty(), "and booked");
    let back = |sale: &str| {
        b.refund_order(
            sale.to_string(),
            1_000,
            "cash".into(),
            "customer_request".into(),
            None,
        )
    };
    let named = |op: &str, field: fn(&Value) -> &Value| -> Vec<Value> {
        let all = of(&stub, op).into_iter();
        all.map(|a| field(&a.envelope).clone()).collect()
    };
    void(b, &sold[0].0).await.unwrap();
    back(&sold[1].0).await.unwrap();
    send(&[hub, b], 4).await;
    assert_eq!(named("void_order", |e| &e["order_id"]), [json!(sold[0].0)]);
    let of_refund: fn(&Value) -> &Value = |e| &e["request"]["order_id"];
    assert_eq!(named("refund_order", of_refund), [json!(sold[1].0)]);

    // In the log of both before the pull; it comes before they are sent.
    void(b, &sold[2].0).await.unwrap();
    back(&sold[3].0).await.unwrap();
    pass(&[hub, b], 2).await;
    let ids = [3u128, 4].map(|n| uuid::Uuid::from_u128(n).to_string());
    pulled(b, &sold[2].0, &ids[0]);
    pulled(b, &sold[3].0, &ids[1]);
    // One pass is enough: the names are put right before anything is posted.
    let mut report = madar_outbox::pump::PassReport::default();
    b.hub_pass(&mut report).await.unwrap();
    pass(&[hub, b], 2).await;
    send(&[hub, b], 4).await;
    assert!(named("void_order", |e| &e["order_id"]).contains(&json!(ids[0])));
    assert!(named("refund_order", of_refund).contains(&json!(ids[1])));
}

// ── The clock ───────────────────────────────────────────────────────────────

/// Nobody can tell the time on `c`, and its clock is `off` seconds ahead.
fn lost(c: &MadarCore, off: i64) {
    c.api.forget_clock();
    c.clock_skew_secs.fetch_add(off, Relaxed);
}

fn found(c: &MadarCore, off: i64) {
    c.clock_skew_secs.fetch_sub(off, Relaxed);
    c.api.clock_as_it_is();
}

/// Every moment in an envelope.
fn moments(at: &str, v: &Value, out: &mut Vec<(String, i64)>) {
    match v {
        Value::Object(o) => o
            .iter()
            .for_each(|(k, v)| moments(&format!("{at}/{k}"), v, out)),
        Value::Array(a) => a.iter().for_each(|v| moments(at, v, out)),
        Value::String(s) if s.contains('T') => {
            if let Some(t) = madar_time::wire::parse_rfc3339(s) {
                out.push((at.to_string(), t.unix_millis()));
            }
        }
        _ => {}
    }
}

/// How many seconds off the acts the server heard are, at most, and how many
/// moments that was.
fn off(acts: &[HubAct], now_ms: i64) -> i64 {
    let mut all = Vec::new();
    for a in acts {
        moments("", &a.envelope, &mut all);
        all.push(("at_ms".into(), a.at_ms));
    }
    assert!(all.len() > 6, "{all:?}");
    all.retain(|(at, _)| !at.is_empty());
    let worst = all.iter().max_by_key(|(_, t)| (t - now_ms).abs()).unwrap();
    if (worst.1 - now_ms).abs() > 120_000 {
        eprintln!("{all:?} {now_ms}");
    }
    (worst.1 - now_ms) / 1_000
}

const DAY: [&str; 4] = ["open_till", "create_order", "cash_movement", "close_till"];

fn heard(stub: &Stub) -> Vec<HubAct> {
    DAY.iter().flat_map(|op| of(stub, op)).collect()
}

async fn a_days_work(c: &MadarCore) {
    open_till(c).await;
    ring(c, 5_000, CASH, 5_000).await;
    c.record_cash_movement(-500, "milk".into(), None, None)
        .await
        .unwrap();
    c.close_till(0, None, vec![]).await.unwrap();
}

/// The review's two cases and a restart between them: a clock hours ahead or
/// days behind while nobody could tell. The main device's own work waits for
/// the server's time and goes with it, as without a hub.
#[tokio::test(flavor = "multi_thread")]
async fn work_done_under_a_wrong_clock_is_booked_when_it_was() {
    for by in [2 * HOUR, -72 * HOUR] {
        for restarted in [false, true] {
            let stub = shop_server(&Refuses::default()).await;
            let a = shop(&stub, 1).await.remove(0);
            pass(&[&a], 25).await;
            lost(&a, by);
            pass(&[&a], 2).await;
            a_days_work(&a).await;
            pass(&[&a], 2).await;
            assert!(heard(&stub).is_empty());
            if restarted {
                killed(&a).await;
            }
            found(&a, by);
            send(&[&a], 8).await;
            let sent = heard(&stub);
            assert_eq!(sent.len(), 4, "{by} {restarted}");
            let off = off(&sent, a.corrected_now_ms());
            assert!(off.abs() < 120, "{by} {restarted}: {off}s");
            // And what is done from now on is not late either.
            open_till(&a).await;
            send(&[&a], 4).await;
            let next = of(&stub, "open_till");
            let last = next.iter().map(|a| a.at_ms).max().unwrap();
            assert!((last - a.corrected_now_ms()).abs() < 120_000);
        }
    }
}

/// Two tills whose clocks differ, and the one that is wrong has no internet of
/// its own: the main device tells it the time, and waits for its word before it
/// sends what that till did.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_with_no_internet_is_told_the_time_by_the_main_device() {
    for by in [3 * HOUR, -400 * 24 * HOUR] {
        let stub = shop_server(&Refuses::default()).await;
        let shop = shop(&stub, 2).await;
        pass(&[&shop[0], &shop[1]], 25).await;
        let main = usize::from(shop[1].hub_status().here);
        let (hub, b) = (&*shop[main], &*shop[1 - main]);
        lost(b, by);
        a_days_work(b).await;
        for _ in 0..20 {
            pass(&[hub, b], 1).await;
            let _ = hub.drain_outbox().await;
        }
        assert!(b.api.clock_is_sure(), "told");
        let apart = b.corrected_now_ms() - hub.corrected_now_ms();
        assert!(apart.abs() < 2_500, "{apart}");
        let sent = heard(&stub);
        assert_eq!(sent.len(), 4, "{by}");
        let off = off(&sent, hub.corrected_now_ms());
        assert!(off.abs() < 120, "{by}: {off}s");
        assert!(sent.iter().all(|a| !a.unsure));
    }
}

/// The till is gone before it could say what time it was: a minute later its
/// work goes as it is, and holds nobody else's back.
#[tokio::test(flavor = "multi_thread")]
async fn a_till_that_is_gone_does_not_hold_the_others_back() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 2).await;
    pass(&[&shop[0], &shop[1]], 25).await;
    let main = usize::from(shop[1].hub_status().here);
    let (hub, b) = (&*shop[main], &*shop[1 - main]);
    for c in [hub, b] {
        lost(c, 0);
    }
    open_till(b).await;
    pass(&[hub, b], 2).await;
    b.hub_links_stop();
    b.hub_run_drop();
    found(hub, 0);
    let clock = hub.pump_manual_clock();
    send(&[hub], 4).await;
    clock.advance(50_000);
    send(&[hub], 4).await;
    assert!(heard(&stub).is_empty(), "it may still say");
    clock.advance(20_000);
    send(&[hub], 4).await;
    assert_eq!(heard(&stub).len(), 1);
}

/// An empty battery: the device starts years back, and its clock is set right
/// later, by the network or by hand. With a hub it is known that nothing was
/// restarted in between, so the whole jump counts; where that is not known, and
/// where there is no hub, all is as it was.
#[tokio::test(flavor = "multi_thread")]
async fn the_clock_of_an_empty_battery_is_put_right() {
    let years = 6 * 365 * 24 * HOUR * 1_000;
    let stub = server(Arc::default()).await;
    let (a, _) = alone(&stub).await;
    let now = 1_790_000_000_000i64;
    let mut row = a.store.queued_after(0, 100).unwrap().pop().unwrap();
    let at = madar_time::wire::from_unix_millis(now - years).unwrap();
    row.event_at = crate::time_compat::OwnOffset::rfc3339_own(&at);
    row.clock_offset_ms = Some(0);
    row.enq_wall_ms = Some(now - years);
    row.enq_boot_ms = Some(60_000);
    // An hour later, the clock right since.
    let (wall, boot) = (now + HOUR * 1_000, 60_000 + HOUR * 1_000);
    assert_eq!(crate::rebase_in(0, &row, wall, boot, true), years);
    assert_eq!(crate::rebase_in(0, &row, wall, boot, false), 0);
    assert_eq!(crate::rebase_delta(0, &row, wall, boot), 0);

    let since = |c: &MadarCore| {
        let rows = c.store.queued_after(0, 100).unwrap();
        rows.last().is_some_and(|r| c.hub_same_boot(r))
    };
    assert!(since(&a), "queued after the hub began to run");
    let none = crate::branch_hub_tests::till(&stub).await;
    none.set_manual_scheduling(true);
    crate::offline_b_tests::seed_methods(&none);
    open_till(&none).await;
    assert!(!since(&none), "no hub");
    assert!(none.store.kv_list_prefix("hub:").unwrap().is_empty());
}

/// Who says the time, and who is believed: the server within two days of this
/// clock, else another device of the shop; and nobody is once the clock was set.
#[tokio::test(flavor = "multi_thread")]
async fn a_device_knows_whether_it_knows_the_time() {
    let years = 6 * 365 * 24 * HOUR;
    let says = Arc::new(AtomicI64::new(0));
    let said = says.clone();
    let stub = crate::testkit::Stub::start(move |_| {
        let at = madar_time::OffsetDateTime::now_utc().unix_timestamp() + said.load(Relaxed);
        let at = madar_time::OffsetDateTime::from_unix_timestamp(at).unwrap();
        let (day, month) = (at.weekday().to_string(), at.month().to_string());
        let date = format!(
            "{}, {:02} {} {} {:02}:{:02}:{:02} GMT",
            &day[..3],
            at.day(),
            &month[..3],
            at.year(),
            at.hour(),
            at.minute(),
            at.second()
        );
        Some(crate::testkit::StubResponse::json(200, json!({})).with_header("date", &date))
    })
    .await;
    let core = crate::testkit::offline_core(&stub.base, "").await;
    let skew = || core.clock_skew_secs.load(Relaxed);
    core.api.forget_clock();
    assert!(!core.api.clock_is_sure());
    says.store(3 * HOUR, Relaxed);
    assert!(core.probe_connectivity().await);
    assert!(core.api.clock_is_sure() && (skew() - 3 * HOUR).abs() < 3);
    // Years off: as before, two days of it at most, and nobody knows.
    core.api.forget_clock();
    says.store(years, Relaxed);
    core.probe_connectivity().await;
    assert_eq!(skew(), 48 * HOUR);
    assert!(!core.api.clock_is_sure());
    // A till of the shop said it: the server's word does not undo that.
    core.api.clock_from_peer(years);
    core.probe_connectivity().await;
    assert_eq!(skew(), years);
    assert!(core.api.clock_is_sure());
}

// ── A void its till never confirmed ─────────────────────────────────────────

const VOIDED: &str = "00000000-0000-0000-0000-0000000000f2";

/// The main device, and a till that died with its yes to void [`VOIDED`].
async fn its_till_is_gone(shop: &[Arc<MadarCore>]) -> (&MadarCore, &MadarCore) {
    pass(&[&shop[0], &shop[1]], 25).await;
    let main = usize::from(shop[1].hub_status().here);
    let (hub, b) = (&*shop[main], &*shop[1 - main]);
    for c in [hub, b] {
        may(c, TELLER, &[Act::VoidSale]);
    }
    counter_sale(hub, VOIDED);
    pass(&[hub, b], 2).await;
    full(b, true);
    assert!(void(b, VOIDED).await.is_err());
    pass(&[hub, b], 2).await;
    b.hub_links_stop();
    b.hub_run_drop();
    (hub, b)
}

/// The main device allowed a till to void a sale, and that till is gone: after
/// two minutes another one is asked about the guest, and may go on. The owner
/// is told. When the first comes back and its money went back too, both are
/// booked.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_a_dead_till_was_allowed_can_be_done_by_another() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 2).await;
    let (hub, b) = its_till_is_gone(&shop).await;
    let sale = VOIDED;
    assert_eq!(refusal(void(hub, sale).await).0, "HUB_SALE_VOIDED");
    send(&[hub], 125).await;
    for language in ["en", "ar"] {
        hub.set_locale(language.into());
        let (code, words) = refusal(void(hub, sale).await);
        assert_eq!(code, "HUB_VOID_UNCONFIRMED");
        assert!(
            !words.contains('{') && words.contains(['?', '؟']),
            "{words}"
        );
    }
    assert!(queued(hub, "void_order").is_empty());
    hub.set_locale("en".into());
    hub.hub_void_anyway(sale.into(), false);
    void(hub, sale).await.unwrap();
    let sent = queued(hub, "void_order");
    assert_eq!(sent.len(), 1);
    let past = &sent[0]["past_hub"];
    let reason = past["reason"].as_str().unwrap();
    assert!(reason.contains("did not get the money back"), "{past}");
    assert!(past["id"].is_string());
    send(&[hub], 4).await;
    assert_eq!(of(&stub, "void_order").len(), 1);

    // It comes back. It never wrote it down, so it asks whoever stands there.
    full(b, false);
    b.hub_run_sync();
    crate::hub_run_tests::link(&[hub, b]).await;
    pass(&[hub, b], 25).await;
    for q in b.hub_unfinished() {
        b.hub_finish(q.key, true).unwrap();
    }
    send(&[hub, b], 8).await;
    let both = of(&stub, "void_order");
    assert_eq!(both.len(), 2, "both are booked");
    assert_ne!(both[0].envelope["void_id"], both[1].envelope["void_id"]);
}

/// A manager's PIN given for the void that was refused is good for the same one
/// over the no: nobody types it twice.
#[tokio::test(flavor = "multi_thread")]
async fn a_managers_word_is_good_for_the_void_over_the_no() {
    let stub = shop_server(&Refuses::default()).await;
    let shop = shop(&stub, 2).await;
    let (a, _) = its_till_is_gone(&shop).await;
    let sale = VOIDED;
    let mut people = people_of(a);
    let mut manager = people[0].clone();
    manager["user_id"] = MANAGER.into();
    manager["offline_pin_hash"] = pin_hash("4321").into();
    people.as_array_mut().unwrap().push(manager);
    put_people(a, people);
    a.hub.running.stop_reading_people();
    let people = a.hub_people();
    let hub = a.hub_running().unwrap();
    hub.with(|r| r.set_people(people));
    may(a, MANAGER, &[Act::VoidSale]);
    send(&[a], 125).await;
    assert_eq!(
        refusal(void(a, sale).await).0,
        "approval",
        "needs a manager"
    );
    let ok = approval("orders.void");
    let press =
        || a.void_order_approved(sale.into(), "mistake".into(), None, false, Some(ok.clone()));
    a.hub_keep_pin(&ok.id, "4321");
    let first = refusal(press().await).0;
    assert_eq!(first, "HUB_VOID_UNCONFIRMED");
    a.hub_void_anyway(sale.into(), true);
    press().await.unwrap();
    let sent = queued(a, "void_order");
    let reason = sent[0]["past_hub"]["reason"].as_str().unwrap();
    assert!(reason.contains("said they had the money back"), "{reason}");
}

/// The money of a void comes out of the drawer of whoever hands it over. The
/// server hears which that was, and both drawers show it at once: the void took
/// the cash out of the sale's, where it still is.
#[tokio::test(flavor = "multi_thread")]
async fn a_void_says_which_drawer_paid() {
    for (sales_till, expected) in [("open", 2), ("closed", 1), ("own", 0)] {
        let stub = server(Arc::default()).await;
        let (a, t) = alone(&stub).await;
        may(&a, TELLER, &[Act::VoidSale]);
        ring(&a, 5_000, CASH, 5_000).await;
        let sale = sales(&a).remove(0).0;
        let other = "00000000-0000-0000-0000-0000000000d1";
        if sales_till != "own" {
            let row = json!({ "id": other, "branch_id": crate::testkit::BRANCH, "teller_id": "x",
                "teller_name": "Mona", "status": sales_till, "opening_cash": 0,
                "opened_at": "2026-12-01T08:00:00Z" });
            let write = |c: &rusqlite::Connection| {
                use crate::ledger::{write_row, Origin, T_TILL};
                write_row(c, T_TILL, other, &row, Origin::Local, None)?;
                c.execute("UPDATE ledger_orders SET till_id = ?1", [other])?;
                Ok(())
            };
            a.store.with_conn(write).unwrap();
        }
        void(&a, &sale).await.unwrap();
        let sent = queued(&a, "void_order").remove(0);
        assert_eq!(sent["till_id"], json!(t));
        let id = uuid::Uuid::parse_str(sent["void_id"].as_str().unwrap()).unwrap();
        let read = |c: &rusqlite::Connection| {
            let mut q =
                c.prepare("SELECT ckey, till_id, amount FROM ledger_cash ORDER BY amount")?;
            let rows = q.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
            Ok(rows.collect::<Result<Vec<(String, String, i64)>, _>>()?)
        };
        let cash = a.store.with_conn(read).unwrap();
        // The server's own keys (MadarRust `refunds::named`).
        let key = |leg: &str| uuid::Uuid::new_v5(&id, leg.as_bytes()).to_string();
        let both = [
            (key("paid_from"), t.clone(), -5_700),
            (key("still_in"), other.to_string(), 5_700),
        ];
        assert_eq!(cash, both[..expected], "{sales_till}");
        // Thrown away, it moved nothing.
        let dead = "UPDATE outbox SET status = 'dead' WHERE op_type = 'void_order' RETURNING id";
        let op: String = a
            .store
            .with_conn(|c| Ok(c.query_row(dead, [], |r| r.get(0))?))
            .unwrap();
        may(&a, TELLER, &[Act::VoidSale]);
        a.discard_outbox_item(op, Some(crate::trust_tests::approval("approvals.review")))
            .unwrap();
        assert!(a.store.with_conn(read).unwrap().is_empty(), "{sales_till}");
    }
    // No hub: as ever.
    let stub = server(Arc::default()).await;
    let c = crate::branch_hub_tests::till(&stub).await;
    c.set_manual_scheduling(true);
    crate::offline_b_tests::seed_methods(&c);
    open_till(&c).await;
    ring(&c, 5_000, CASH, 5_000).await;
    void(&c, &sales(&c)[0].0).await.unwrap();
    let sent = queued(&c, "void_order").remove(0);
    assert!(sent.get("till_id").is_none() && sent.get("void_id").is_none());
}

// ── Another branch ──────────────────────────────────────────────────────────

/// Every key of the hub is either wiped when the device goes to another branch,
/// or on the list of those that stay.
#[test]
fn no_key_of_the_hub_is_forgotten_when_a_device_moves() {
    let src = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
    let mut seen = 0;
    for file in std::fs::read_dir(src).unwrap() {
        let path = file.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy().to_string();
        if !name.ends_with(".rs") || name.ends_with("_tests.rs") {
            continue;
        }
        let text = std::fs::read_to_string(&path).unwrap();
        for part in text.split("\"hub:").skip(1) {
            // A line of the device's log.
            if part.starts_with(' ') {
                continue;
            }
            let end = part.find(['"', '{']).unwrap();
            let key = format!("hub:{}", &part[..end]);
            assert!(crate::hub_run::is_key_dealt_with(&key), "{key} in {name}");
            seen += 1;
        }
    }
    assert!(seen >= 18, "{seen}");
}

/// A question about money left open, and the device is put in another branch:
/// a yes there would book it in the wrong one. Whether that branch has a hub or
/// not.
#[tokio::test(flavor = "multi_thread")]
async fn a_question_does_not_go_along_to_another_branch() {
    for has_hub in [true, false] {
        let stub = server(Arc::default()).await;
        let (a, _) = alone(&stub).await;
        may(&a, TELLER, &[Act::VoidSale]);
        let sale = "00000000-0000-0000-0000-0000000000f4";
        counter_sale(&a, sale);
        full(&a, true);
        assert!(void(&a, sale).await.is_err());
        full(&a, false);
        killed(&a).await;
        assert_eq!(a.hub_unfinished().len(), 1);
        assert!(a.hub_keep_questions());
        a.hub_run_drop();
        assert_eq!(a.hub_unfinished().len(), 1, "asked with the hub off too");
        // Where its log is from is not where it is now.
        a.store
            .kv_put(crate::hub_run::K_BRANCH, "elsewhere")
            .unwrap();
        if has_hub {
            a.hub_run_sync();
            assert!(a.hub_running().is_some());
        }
        assert!(a.hub_unfinished().is_empty(), "{has_hub}");
        assert!(a.store.kv_list_prefix("hub:asking:").unwrap().is_empty());
        assert!(queued(&a, "void_order").is_empty());
    }
}
