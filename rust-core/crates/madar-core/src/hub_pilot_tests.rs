//! What a first branch with real guests met (the fifth review): a sale voided
//! under the shop's own name for it, a clock nobody set, a void its till never
//! confirmed, and a device put in another branch.

use std::sync::atomic::{AtomicI64, Ordering::Relaxed};
use std::sync::Arc;

use madar_hub::cloud::HubAct;
use madar_hub::Act;
use madar_time::ext::*;
use serde_json::{json, Value};

use crate::branch_hub_tests::{bundle, list, server, server_with};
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
    // No hub: the same.
    let stub = server(Arc::default()).await;
    let c = crate::branch_hub_tests::till(&stub).await;
    c.set_manual_scheduling(true);
    crate::offline_b_tests::seed_methods(&c);
    open_till(&c).await;
    ring(&c, 5_000, CASH, 5_000).await;
    void(&c, &sales(&c)[0].0).await.unwrap();
    let sent = queued(&c, "void_order").remove(0);
    assert!(sent["till_id"].is_string() && sent["void_id"].is_string());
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

// ── A wrong clock, the two roads, and the hub switched meanwhile ────────────

/// The internet and the server's clock, as far as this device is concerned.
#[derive(Default)]
struct Web {
    down: std::sync::atomic::AtomicBool,
    /// The next `/health` is answered after a second and a half.
    slow: std::sync::atomic::AtomicBool,
    /// How many seconds the device's clock is behind.
    behind: AtomicI64,
    /// No answer says the time, and `/health` fails (1) or never answers in
    /// time (2).
    mute: std::sync::atomic::AtomicU8,
}

/// The server as it is: every answer says the time, and it takes what it is
/// sent by either road.
async fn web_server(web: &Arc<Web>) -> Stub {
    use crate::testkit::StubResponse;
    let web = web.clone();
    server_with(Arc::default(), move |req| {
        if web.down.load(Relaxed) {
            return Some(StubResponse::hangup());
        }
        let now = madar_time::OffsetDateTime::now_utc()
            + madar_time::Duration::seconds(web.behind.load(Relaxed));
        let (day, month) = (now.weekday().to_string(), now.month().to_string());
        let (h, m, s) = (now.hour(), now.minute(), now.second());
        let date = format!(
            "{}, {:02} {} {} {h:02}:{m:02}:{s:02} GMT",
            &day[..3],
            now.day(),
            &month[..3],
            now.year()
        );
        let mute = web.mute.load(Relaxed);
        let said = if req.path.starts_with("/health") && mute > 0 {
            let said = StubResponse::json(503, json!({}));
            Some(match mute {
                1 => said,
                _ => said.after_ms(30_000),
            })
        } else if req.path.starts_with("/health") {
            let said = StubResponse::json(200, json!({ "status": "ok" }));
            Some(match web.slow.swap(false, Relaxed) {
                true => said.after_ms(1_500),
                false => said,
            })
        } else if req.path.starts_with("/sync/replay") {
            let said = req.json();
            // A till opened, a sale or its like "in the future" is refused.
            let mut all = Vec::new();
            moments("", &said, &mut all);
            let soon = now.unix_millis() + 300_000;
            let ahead = said["op"] != "close_till" && all.iter().any(|(_, t)| *t > soon);
            let no =
                json!({ "error": "opened_at is too far in the future — check the device clock." });
            Some(match ahead {
                true => StubResponse::json(400, no),
                false => crate::pump_tests::takes(&said),
            })
        } else {
            crate::hub_send_tests::says(req, &Refuses::default())
        };
        match mute {
            0 => said.map(|r| r.with_header("date", &date)),
            _ => said,
        }
    })
    .await
}

/// How many seconds off the moments of what the server got are, by each road in
/// the order it came, at most.
fn roads(stub: &Stub, truth: i64) -> Vec<(String, String, i64)> {
    let mut out = Vec::new();
    for req in stub.seen.lock().unwrap().iter() {
        let mut said = |road: &str, e: &Value, at: Option<i64>| {
            let mut all = Vec::new();
            moments("", e, &mut all);
            let all = all.into_iter().map(|(_, t)| t).chain(at);
            let worst = all.map(|t| (t - truth) / 1_000).max_by_key(|t| t.abs());
            let op = e["op"].as_str().unwrap_or_default().to_string();
            out.push((road.to_string(), op, worst.unwrap_or_default()));
        };
        if req.path.starts_with("/sync/replay") {
            said("own", &req.json(), None);
        } else if req.path.starts_with("/sync/hub") {
            let push: madar_hub::cloud::HubPush = serde_json::from_value(req.json()).unwrap();
            for act in push.ops.iter().filter_map(|op| HubAct::of(&op.body)) {
                said("hub", &act.envelope, Some(act.at_ms));
            }
        }
    }
    out
}

/// The hub is switched off while the app lives on, in every way there is, with
/// work in its log that was done under a wrong clock: whichever road goes
/// first, the server never gets a time the till knows to be wrong, and nothing
/// waits for a word that nobody will say.
#[tokio::test(flavor = "multi_thread")]
async fn no_road_says_a_time_the_till_knows_to_be_wrong() {
    let mut wrong = Vec::new();
    for behind in [-2 * HOUR, 2 * HOUR] {
        if day_turns(behind) {
            continue;
        }
        for how in [
            "off",
            "off half an hour",
            "off and on",
            "in a pass",
            "in a pass, on",
        ] {
            let web = Arc::new(Web::default());
            let stub = web_server(&web).await;
            let a = shop(&stub, 1).await.remove(0);
            pass(&[&a], 25).await;
            a.api.forget_clock();
            web.behind.store(behind, Relaxed);
            web.down.store(true, Relaxed);
            stub.seen.lock().unwrap().clear();
            a_days_work(&a).await;
            pass(&[&a], 2).await;
            stub.seen.lock().unwrap().clear();
            let key = || Some(a.hub_own().unwrap().key().unwrap().public());
            let mut going = None;
            if how.starts_with("in a pass") {
                web.slow.store(true, Relaxed);
                web.down.store(false, Relaxed);
                a.store.clear_network_backoff().unwrap();
                let (b, w) = (a.clone(), web.clone());
                going = Some(tokio::spawn(async move {
                    for _ in 0..90 {
                        pass(&[&b], 1).await;
                        b.store.clear_network_backoff().unwrap();
                        let _ = b.drain_outbox().await;
                        if !w.slow.load(Relaxed) {
                            break;
                        }
                    }
                }));
                // Until it waits for an answer.
                for _ in 0..1_000 {
                    if !web.slow.load(Relaxed) {
                        break;
                    }
                    tokio::time::sleep(std::time::Duration::from_millis(10)).await;
                }
                assert!(!web.slow.load(Relaxed), "{behind} {how}: nothing asked");
            }
            bundle(&a, Some(list(50, false, &[(&a, key())]))).await;
            assert!(a.hub_running().is_none());
            if let Some(going) = going {
                going.await.unwrap();
            }
            if how == "off half an hour" {
                let kept = a.store.kv_get(crate::hub_send::K_AFTER).unwrap().unwrap();
                let mut since: Value = serde_json::from_str(&kept).unwrap();
                since["since_ms"] = json!(since["since_ms"].as_i64().unwrap() - 1_800_000);
                let key = crate::hub_send::K_AFTER;
                a.store.kv_put(key, &since.to_string()).unwrap();
            }
            web.down.store(false, Relaxed);
            for _ in 0..8 {
                a.store.clear_network_backoff().unwrap();
                let _ = a.drain_outbox().await;
            }
            if how.ends_with("on") {
                bundle(&a, Some(list(51, true, &[(&a, key())]))).await;
                a.hub_run_ensure();
                pass(&[&a], 30).await;
                send(&[&a], 8).await;
            }
            let truth = madar_time::OffsetDateTime::now_utc().unix_millis() + behind * 1_000;
            let said = roads(&stub, truth);
            let left = waiting(&a);
            let held = a.hub_running().map_or(0, |h| {
                h.with(|r| {
                    let saved = r.node().saved();
                    let acts = saved
                        .ledger
                        .ops()
                        .filter(|op| HubAct::of(&op.body).is_some());
                    acts.filter(|op| !saved.cloud_confirmed.contains_key(&op.id()))
                        .count()
                })
            });
            let off = said.iter().any(|(_, _, off)| off.abs() > 120);
            if off || !left.is_empty() || held > 0 || said.len() < 4 {
                wrong.push(format!(
                    "{behind} {how}: {said:?} left {left:?} held {held}"
                ));
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

/// The app on `db`, started.
async fn started(stub: &Stub, db: &str) -> Arc<MadarCore> {
    let c = crate::testkit::online_core(&stub.base, db).await;
    c.set_manual_scheduling(true);
    c.set_device_branch(crate::testkit::BRANCH.into(), Some("Garden".into()))
        .unwrap();
    c
}

/// A branch with no hub: a day's work with no internet and the clock `behind`,
/// then the app is ended and started again.
async fn worked_and_restarted(web: &Arc<Web>, stub: &Stub, behind: i64) -> Arc<MadarCore> {
    let file = std::env::temp_dir().join(format!("clock-{}.db", uuid::Uuid::new_v4()));
    let db = file.to_string_lossy().to_string();
    web.behind.store(behind, Relaxed);
    web.down.store(true, Relaxed);
    let a = started(stub, &db).await;
    crate::offline_b_tests::seed_methods(&a);
    a_days_work(&a).await;
    drop(a);
    let a = started(stub, &db).await;
    stub.seen.lock().unwrap().clear();
    a
}

async fn passes(a: &MadarCore) {
    for _ in 0..8 {
        a.store.clear_network_backoff().unwrap();
        let _ = a.drain_outbox().await;
    }
}

/// A sale keeps the day on its receipt (`crosses_branch_day`), so near midnight
/// its moment is not put right; these tests are of the other hours.
fn day_turns(behind: i64) -> bool {
    let day = |at| madar_time::business_date_of(madar_time::DEFAULT_ZONE, at);
    let now = madar_time::OffsetDateTime::now_utc();
    let by = madar_time::Duration::seconds(behind);
    day(now) != day(now - by) || day(now) != day(now + by)
}

const WORK: [&str; 4] = ["open_till", "create_order", "cash_movement", "close_till"];

/// The acts the server took, in their order, and how far off the worst moment of
/// them is.
fn took(stub: &Stub, web: &Web) -> (Vec<String>, i64) {
    let truth =
        madar_time::OffsetDateTime::now_utc().unix_millis() + web.behind.load(Relaxed) * 1_000;
    let all = roads(stub, truth);
    let off = all.iter().map(|(_, _, off)| off.abs()).max();
    (
        all.into_iter().map(|(_, op, _)| op).collect(),
        off.unwrap_or(0),
    )
}

/// The till's clock is wrong and nobody has said the time since it started: it
/// asks before its first row goes, so nothing is refused, nobody presses Retry,
/// and no act is in the books at a wrong time.
#[tokio::test(flavor = "multi_thread")]
async fn without_a_hub_the_first_row_knows_the_time() {
    let mut wrong = Vec::new();
    for behind in [-2 * HOUR, 2 * HOUR] {
        if day_turns(behind) {
            continue;
        }
        for passes_offline in [0, 2] {
            let web = Arc::new(Web::default());
            let stub = web_server(&web).await;
            let a = worked_and_restarted(&web, &stub, behind).await;
            for _ in 0..passes_offline {
                let _ = a.drain_outbox().await;
            }
            stub.seen.lock().unwrap().clear();
            web.down.store(false, Relaxed);
            passes(&a).await;
            let (acts, off) = took(&stub, &web);
            if acts != WORK || off > 120 || !waiting(&a).is_empty() {
                wrong.push(format!("{behind} {passes_offline}: {acts:?} {off} s off"));
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

/// The server does not say the time, for good: not at all, or never in time. The
/// rows go as they did, and no pass waits for long.
#[tokio::test(flavor = "multi_thread")]
async fn no_time_is_no_reason_to_keep_a_row() {
    for mute in [1, 2] {
        let web = Arc::new(Web::default());
        let stub = web_server(&web).await;
        let a = worked_and_restarted(&web, &stub, 0).await;
        web.mute.store(mute, Relaxed);
        web.down.store(false, Relaxed);
        for _ in 0..4 {
            a.store.clear_network_backoff().unwrap();
            let began = std::time::Instant::now();
            let _ = a.drain_outbox().await;
            assert!(began.elapsed().as_secs() < 5, "{:?}", began.elapsed());
        }
        assert_eq!(took(&stub, &web).0, WORK, "{mute}");
        assert!(waiting(&a).is_empty(), "{mute}");
    }
}

/// An app before this one sent the opening with a time ahead of the server's: it
/// was refused, and holds the rest. Pressed Retry on this one, all of it goes.
#[tokio::test(flavor = "multi_thread")]
async fn an_opening_refused_before_the_update_goes_on_retry() {
    let web = Arc::new(Web::default());
    let stub = web_server(&web).await;
    let a = worked_and_restarted(&web, &stub, -2 * HOUR).await;
    let rows = a.store.list_active().unwrap();
    let open = rows.iter().find(|r| r.op_type == "open_till").unwrap();
    a.store
        .mark_dead(open.seq, "opened_at is too far in the future")
        .unwrap();
    web.down.store(false, Relaxed);
    passes(&a).await;
    assert_eq!(took(&stub, &web).0.len(), 0, "the rest waits for it");
    a.retry_outbox().await.unwrap();
    passes(&a).await;
    let (acts, off) = took(&stub, &web);
    assert_eq!(acts, WORK);
    assert!(off < 120, "{off}");
    assert!(waiting(&a).is_empty());
}

// ── The timer ───────────────────────────────────────────────────────────────

fn ticked(c: &MadarCore) -> u32 {
    c.hub.running.ticks[0].load(Relaxed)
}

/// Whether time moves on `c` by itself, within `seconds`.
async fn time_moves(c: &MadarCore, seconds: u64) -> bool {
    let (was, until) = (ticked(c), std::time::Instant::now());
    while until.elapsed().as_secs() < seconds {
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        if ticked(c) > was + 2 {
            return true;
        }
    }
    false
}

/// A fault in one tick of the hub's timer: it goes on by itself, not at once
/// again and again, and it can be read what happened.
#[tokio::test(flavor = "multi_thread")]
async fn the_hubs_timer_goes_on_after_a_panic() {
    let stub = server(Arc::default()).await;
    let a = shop(&stub, 1).await.remove(0);
    a.set_manual_scheduling(false);
    let key = || Some(a.hub_own().unwrap().key().unwrap().public());
    bundle(&a, Some(list(50, false, &[(&a, key())]))).await;
    bundle(&a, Some(list(51, true, &[(&a, key())]))).await;
    a.hub_run_ensure();
    assert!(time_moves(&a, 20).await, "off and on");
    a.hub.running.ticks[1].store(2, Relaxed);
    let until = std::time::Instant::now();
    while a.hub.running.ticks[1].load(Relaxed) > 0 && until.elapsed().as_secs() < 30 {
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    let second = until.elapsed();
    assert!(second.as_millis() >= 1_000, "not at once again: {second:?}");
    assert!(time_moves(&a, 30).await, "it goes on");
    let lines = a.recent_logs();
    let said = lines.iter().filter(|d| d.message.contains("a tick fails"));
    assert_eq!(said.count(), 2);
    // Switched off and on, time moves too.
    bundle(&a, Some(list(52, false, &[(&a, key())]))).await;
    assert!(a.hub_running().is_none());
    bundle(&a, Some(list(53, true, &[(&a, key())]))).await;
    a.hub_run_ensure();
    assert!(time_moves(&a, 20).await, "off and on after it");
}

/// The hub's timer went with the runtime it ran on, or the hub was started
/// where there is none: the next pass over the queue gives it one.
#[tokio::test(flavor = "multi_thread")]
async fn a_hub_whose_timer_is_gone_gets_another() {
    let stub = server(Arc::default()).await;
    let a = shop(&stub, 1).await.remove(0);
    a.set_manual_scheduling(false);
    let c = a.clone();
    std::thread::spawn(move || {
        let other = tokio::runtime::Runtime::new().unwrap();
        other.block_on(async { c.hub_run_ensure() });
    })
    .join()
    .unwrap();
    assert!(!time_moves(&a, 2).await);
    let _ = a.drain_outbox().await;
    assert!(time_moves(&a, 20).await);
}
