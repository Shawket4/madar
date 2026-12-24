//! What a till shows after it was away, moved or wiped: the feed's rows, the past
//! tills, the logo, and nothing of a branch it left.

use madar_sync::{checksum_of, REQUIRED_TYPES};
use serde_json::{json, Value};

use crate::testkit::{self, Stub, StubResponse};
use crate::{menu, MadarCore};

/// The instant `days` days before now, as the server writes it.
fn ago(days: i64) -> String {
    use madar_time::ext::*;
    (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::days(days)).rfc3339()
}

const CROISSANT: &str = "00000000-0000-0000-0000-00000000b004";
const DEAL: &str = "00000000-0000-0000-0000-00000000de01";

const MANAGER: &str = "00000000-0000-0000-0000-0000000000ee";

/// The branch's people, as every snapshot lists them: Sara sells, Mona manages.
fn people() -> Value {
    let cells = [
        "orders:create",
        "orders:read",
        "tills:create",
        "tills:read",
        "tills:update",
    ];
    let own = [
        "orders.create",
        "orders.read",
        "payments.take",
        "pos.sign_in",
        "till.open",
        "till.operate",
        "till.read",
    ];
    let mut all = own.to_vec();
    all.extend(["till.force_close", "till.read.branch"]);
    json!([
        {"id": testkit::TELLER, "user_id": testkit::TELLER, "name": "Sara", "role": "teller", "is_active": true,
         "permissions": cells, "capabilities": own, "authz_epoch": 1, "seq": 1},
        {"id": MANAGER, "user_id": MANAGER, "name": "Mona", "role": "branch_manager", "is_active": true,
         "permissions": cells, "capabilities": all, "authz_epoch": 1, "seq": 2}
    ])
}

fn snapshot(next: i64, types: &[&str], rows: Value) -> Value {
    let mut data = serde_json::Map::new();
    for t in types {
        data.insert(t.to_string(), json!([]));
    }
    data.insert("teller".into(), people());
    data.extend(rows.as_object().unwrap().clone());
    json!({"full": true, "next": next, "has_more": false, "server_time": ago(0),
           "types": types, "data": data, "ledger_window": {"from": ago(2)},
           "protocol": 2, "ledger_retention_hours": 384})
}

fn since_of(path: &str) -> Option<i64> {
    path.split("since=")
        .nth(1)
        .and_then(|v| v.split('&').next())
        .and_then(|v| v.parse().ok())
}

/// `full` for a snapshot, `incr(since)` for the changes after a cursor.
async fn server(full: Value, incr: impl Fn(i64) -> Value + Send + Sync + 'static) -> Stub {
    Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        Some(StubResponse::json(
            200,
            match since_of(&r.path) {
                Some(s) => incr(s),
                None => full.clone(),
            },
        ))
    })
    .await
}

// ── a type the server started sending after the till's last snapshot ───────

fn croissant() -> Value {
    json!([{ "base_price": 5500, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
        "id": CROISSANT, "org_id": testkit::ORG, "is_active": true, "name": "Croissant", "category_id": null,
        "name_translations": {}, "description_translations": {}, "addon_slots": [], "allowed_addon_ids": [],
        "optional_fields": [], "recipes": [], "kind": "item", "sizes": [] }])
}

fn deal_row(seq: i64) -> Value {
    json!({ "id": DEAL, "seq": seq, "name": "Any 2 for 90", "name_translations": {}, "kind": "n_for_price",
            "qty": 2, "price": 9000, "sort": 0, "is_active": true, "pool": [{ "menu_item_id": CROISSANT }] })
}

/// The deals two croissants in the cart qualify for.
fn suggested(core: &MadarCore) -> Vec<String> {
    core.store
        .kv_put(menu::K_MENU_ITEMS, &croissant().to_string())
        .unwrap();
    core.invalidate_catalog_cache();
    for _ in 0..2 {
        core.cart_add(None, CROISSANT.into(), "Croissant".into(), 5500)
            .unwrap();
    }
    core.cart_deal_suggestions(None)
        .into_iter()
        .map(|s| s.name)
        .collect()
}

/// A till whose one full snapshot came from `first_types`, then an ordinary
/// pull that brings the shop's first deal (feed and checksums as the server
/// sends them).
async fn till_after_the_first_deal(first_types: &[&str]) -> Vec<String> {
    let s = server(snapshot(10, first_types, json!({})), |since| {
        let changes = if since < 11 {
            json!([{ "seq": 11, "type": "deal_rule", "id": DEAL, "op": "upsert", "data": deal_row(11) }])
        } else {
            json!([])
        };
        json!({"full": false, "since": since, "next": 11, "has_more": false,
               "server_time": "2026-12-24T10:00:00Z", "protocol": 2, "ledger_retention_hours": 384,
               "changes": changes,
               "checksums": {"deal_rule": {"count": 1, "checksum": checksum_of(&[(DEAL.to_string(), 11)])}}})
    })
    .await;
    let core = testkit::online_core(&s.base, "").await;
    core.pull(true).await.unwrap();
    core.sync_now().await.unwrap();
    // The row is on the till: the feed delivered it.
    assert!(crate::sync_pull::has_row(
        &core.store,
        testkit::BRANCH,
        "deal_rule",
        DEAL
    ));
    suggested(&core)
}

#[tokio::test]
async fn a_deal_reaches_a_till_set_up_before_the_server_knew_deals() {
    assert_eq!(
        till_after_the_first_deal(REQUIRED_TYPES).await,
        ["Any 2 for 90"],
        "the deal arrived on the feed and the till never offers it"
    );
}

// ── "Rebuild from server" pressed while a pull is on the wire ──────────────

async fn rebuild_while(pulling: bool) -> usize {
    let s = Stub::start(|r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        Some(match since_of(&r.path) {
            Some(s) => StubResponse::json(
                200,
                json!({"full": false, "since": s, "next": s, "has_more": false,
                       "server_time": "2026-12-24T10:00:00Z"}),
            )
            .after_ms(1500),
            None => StubResponse::json(200, snapshot(10, REQUIRED_TYPES, json!({}))),
        })
    })
    .await;
    let core = testkit::online_core(&s.base, "").await;
    core.pull(true).await.unwrap();
    let fulls = |s: &Stub| {
        s.requests("/sync/pull")
            .iter()
            .filter(|r| since_of(&r.path).is_none())
            .count()
    };
    let before = fulls(&s);
    let bg = pulling.then(|| {
        let core = core.clone();
        tokio::spawn(async move { core.pull(false).await })
    });
    if pulling {
        // The ordinary pull is on the wire.
        while s.requests("/sync/pull").len() == before {
            tokio::time::sleep(std::time::Duration::from_millis(5)).await;
        }
    }
    let _ = core.sync_full().await;
    if let Some(bg) = bg {
        bg.await.unwrap().unwrap();
    }
    fulls(&s) - before
}

#[tokio::test]
async fn rebuild_downloads_everything_while_an_ordinary_pull_runs() {
    assert_eq!(
        rebuild_while(true).await,
        1,
        "Rebuild from server asked for no snapshot"
    );
}

// ── the shop's logo, removed on the dashboard ──────────────────────────────

/// A black square as a PNG file.
fn logo_png() -> Vec<u8> {
    let mut out = std::io::Cursor::new(Vec::new());
    image::DynamicImage::ImageRgba8(image::RgbaImage::from_pixel(
        40,
        40,
        image::Rgba([0, 0, 0, 255]),
    ))
    .write_to(&mut out, image::ImageFormat::Png)
    .unwrap();
    out.into_inner()
}

/// Serves `bytes` at any path (the test stub's bodies are text).
async fn file_host(bytes: Vec<u8>) -> String {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = l.local_addr().unwrap();
    tokio::spawn(async move {
        while let Ok((mut s, _)) = l.accept().await {
            let mut buf = [0u8; 8192];
            let _ = s.read(&mut buf).await;
            let head = format!(
                "HTTP/1.1 200 OK\r\ncontent-type: image/png\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                bytes.len()
            );
            let _ = s.write_all(head.as_bytes()).await;
            let _ = s.write_all(&bytes).await;
        }
    });
    format!("http://{addr}/logo.png")
}

fn printed(core: &MadarCore) -> Vec<u8> {
    core.render_receipt(
        crate::checkout::ReceiptView {
            total_minor: 5500,
            payment_label: "Cash".into(),
            created_at: "2026-12-24T12:00:00+02:00".into(),
            ..Default::default()
        },
        "Cafe".into(),
        "EGP".into(),
        48,
        crate::receipt::PrinterBrand::Epson,
    )
}

/// The till syncs its data with the branch as `first`, then as `then`.
/// Answers (the logo the app shows, the receipt it prints, the footer).
async fn after_branch_change(first: Value, then: Value) -> (Option<String>, Vec<u8>, String) {
    let now = std::sync::Arc::new(std::sync::Mutex::new(first));
    let branch = now.clone();
    let s = Stub::start(move |r| {
        let p = r.path.as_str();
        if p.starts_with(&format!("/branches/{}", testkit::BRANCH)) {
            let mut b = json!({"id": testkit::BRANCH, "org_id": testkit::ORG, "name": "Cafe", "code": "CAF",
                "timezone": "Africa/Cairo", "is_active": true, "kind": "branch", "old_bill_hours": 3,
                "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z"});
            b.as_object_mut()
                .unwrap()
                .extend(branch.lock().unwrap().as_object().unwrap().clone());
            return Some(StubResponse::json(200, b));
        }
        ["/menu-items", "/addon-items", "/categories", "/discounts", "/payment-methods"]
            .iter()
            .any(|x| p.starts_with(x))
            .then(|| StubResponse::json(200, json!([])))
    })
    .await;
    let core = testkit::online_core(&s.base, "").await;
    core.refresh_catalog().await.unwrap();
    *now.lock().unwrap() = then;
    core.refresh_catalog().await.unwrap();
    (core.org_logo_url(), printed(&core), core.receipt_footer())
}

#[tokio::test]
async fn the_logo_and_the_footer_reach_the_till() {
    let url = file_host(logo_png()).await;
    let with = json!({"org_logo_url": url, "org_receipt_footer": "See you soon"});
    let without = json!({"org_logo_url": null, "org_receipt_footer": null});
    let (shown, paper, footer) = after_branch_change(with.clone(), with.clone()).await;
    assert_eq!((shown, footer.as_str()), (Some(url), "See you soon"));
    // The logo is on the paper, and a removed FOOTER does leave the till.
    let (none, bare, thanks) = after_branch_change(without.clone(), without.clone()).await;
    assert_eq!((none, thanks.as_str()), (None, "Thank you!"));
    assert!(paper.len() > bare.len());
    assert_eq!(after_branch_change(with, without).await.2, "Thank you!");
}

#[tokio::test]
async fn a_logo_removed_on_the_dashboard_leaves_the_receipts() {
    let url = file_host(logo_png()).await;
    let with = json!({"org_logo_url": url, "org_receipt_footer": null});
    let without = json!({"org_logo_url": null, "org_receipt_footer": null});
    let never = after_branch_change(without.clone(), without.clone()).await;
    let removed = after_branch_change(with, without).await;
    assert_eq!(removed.0, never.0, "the app still shows the removed logo");
    assert!(
        removed.1 == never.1,
        "the receipt still prints the removed logo"
    );
}

// ── a till closed while this device was put away ───────────────────────────
//
// The server's rules (MadarRust src/sync/pull): a full snapshot holds the tills
// that are open now and those of the last 48 hours; a cursor older than 16 days
// (48 h + 14 days) is answered `resync_required`, and the snapshot follows.

const TILL: &str = "00000000-0000-0000-0000-0000000071a1";
const OTHER_DEVICE: &str = "00000000-0000-0000-0000-00000000dddd";

/// Sara's till, opened on `device` 25 days ago.
fn till_row(seq: i64, device: &str, closed: Option<String>) -> Value {
    json!({ "id": TILL, "seq": seq, "branch_id": testkit::BRANCH, "teller_id": testkit::TELLER,
            "teller_name": "Sara", "status": if closed.is_some() { "force_closed" } else { "open" },
            "opening_cash": 20000, "opened_at": ago(25), "closed_at": closed,
            "device_id": device, "device_code": "T9", "verification": "server",
            "opening_cash_was_edited": false, "opened_while_another_open": false })
}

/// How long the device slept after it last saw Sara's till open.
#[derive(Clone, Copy, PartialEq)]
enum Slept {
    /// The close (24 days ago) is still on the feed.
    ADay,
    /// Past the feed's 16 days: the server answers with a new snapshot.
    ThreeWeeks,
}

/// A device that synced while Sara's till was open (on another device, or
/// `here`), slept while the till was closed, and pulled again.
async fn woken(here: bool, slept: Slept) -> std::sync::Arc<MadarCore> {
    use std::sync::atomic::{AtomicU32, Ordering::SeqCst};
    // The device's own id is minted by the device: the stub learns it.
    let device = std::sync::Arc::new(std::sync::Mutex::new(OTHER_DEVICE.to_string()));
    let fulls = AtomicU32::new(0);
    let d = device.clone();
    let s = Stub::start(move |r| {
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        let dev = d.lock().unwrap().clone();
        Some(StubResponse::json(
            200,
            match since_of(&r.path) {
                None if fulls.fetch_add(1, SeqCst) == 0 => {
                    let mut b = snapshot(
                        10,
                        REQUIRED_TYPES,
                        json!({"till": [till_row(5, &dev, None)]}),
                    );
                    b["ledger_window"]["from"] = json!(ago(27));
                    b
                }
                // Now: Sara's till is neither open nor of the last 48 hours.
                None => snapshot(900, REQUIRED_TYPES, json!({})),
                Some(since) if slept == Slept::ThreeWeeks => {
                    json!({"full": false, "resync_required": true,
                    "since": since, "has_more": false, "server_time": ago(0)})
                }
                Some(since) => json!({"full": false, "since": since, "next": 11, "has_more": false,
                    "server_time": ago(0),
                    "changes": [{"seq": 11, "type": "till", "id": TILL, "op": "upsert",
                                 "data": till_row(11, &dev, Some(ago(24)))}]}),
            },
        ))
    })
    .await;
    let core = testkit::online_core(&s.base, "").await;
    core.set_device_branch(testkit::BRANCH.into(), None)
        .unwrap();
    if here {
        *device.lock().unwrap() = core.lan_device_id();
    }
    core.pull(true).await.unwrap();
    core.refresh_till().await.unwrap();
    // Before the sleep the device knows the till is open, there or here.
    assert_eq!(core.own_open_till().is_some(), here);
    assert_eq!(core.check_till_elsewhere().await.unwrap().is_some(), !here);

    core.pull(false).await.unwrap();
    core.refresh_till().await.unwrap();
    core
}

#[tokio::test]
async fn a_till_closed_elsewhere_yesterday_no_longer_locks_this_device() {
    let lock = woken(false, Slept::ADay).await.till_lock();
    assert_eq!((lock.reason.as_str(), lock.can_open), ("no_till", true));
}

#[tokio::test]
async fn a_till_closed_elsewhere_weeks_ago_no_longer_locks_this_device() {
    let lock = woken(false, Slept::ThreeWeeks).await.till_lock();
    assert_eq!(
        (lock.reason.as_str(), lock.can_open),
        ("no_till", true),
        "Sara has no till open anywhere, and cannot open one here: {} / {}",
        lock.title,
        lock.body
    );
}

#[tokio::test]
async fn rebuild_from_server_lets_go_of_a_till_closed_weeks_ago() {
    let core = woken(false, Slept::ThreeWeeks).await;
    // Settings > "Rebuild from server" > "Download everything again?". The
    // catalogue half fails here (the stub serves none); the tills are the pull.
    let _ = core.sync_full().await;
    assert_eq!(core.till_lock().reason, "no_till");
}

#[tokio::test]
async fn a_till_force_closed_weeks_ago_is_closed_on_its_own_device() {
    let core = woken(true, Slept::ThreeWeeks).await;
    assert_eq!(
        core.own_open_till().map(|t| t.id),
        None,
        "the device still sells on the till a manager closed weeks ago"
    );
}

// ── the past tills list ───────────────────────────────────────────────────

/// A till of `days` days ago as the server's `Till` (the list and the feed alike).
fn past_till(teller: (&str, &str), days: i64) -> Value {
    json!({ "id": format!("00000000-0000-0000-0000-0000000090{days:02}"), "seq": 1000 - days,
            "branch_id": testkit::BRANCH, "teller_id": teller.0, "teller_name": teller.1,
            "status": "closed", "opening_cash": 20000, "opening_cash_was_edited": false,
            "closing_cash_declared": 90000, "closing_cash_system": 90000, "disagreement_count": 0,
            "opened_while_another_open": false, "verification": "server",
            "opened_at": ago(days), "closed_at": ago(days) })
}

fn till_list(rows: &[Value]) -> Value {
    json!({"data": rows, "page": 1, "per_page": rows.len().max(1), "total": rows.len(), "total_pages": 1})
}

/// Past tills, newest first: whose, and how many days ago.
async fn past_tills(core: &MadarCore) -> Vec<String> {
    use madar_time::ext::*;
    let now = madar_time::OffsetDateTime::now_utc().unix_millis();
    let days = |at: &str| {
        let t = madar_time::wire::parse_rfc3339(at).unwrap();
        (now - t.unix_millis() + 3_600_000) / 86_400_000
    };
    core.list_tills()
        .await
        .unwrap()
        .iter()
        .map(|t| {
            format!(
                "{} {}d",
                t.teller_name.clone().unwrap_or_default(),
                days(&t.opened_at)
            )
        })
        .collect()
}

const SARA: (&str, &str) = (testkit::TELLER, "Sara");
const OMAR: (&str, &str) = ("00000000-0000-0000-0000-0000000000cc", "Omar");

/// A branch with a till 22, 10 and 1 days ago, and a device that first synced
/// 20 days ago and slept until now (or, `new`, is set up now).
async fn past_tills_now(new: bool) -> Vec<String> {
    use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
    let awake = std::sync::Arc::new(AtomicBool::new(new));
    let now = awake.clone();
    let s = Stub::start(move |r| {
        let now = now.load(SeqCst);
        let (first, middle, last) = (past_till(SARA, 22), past_till(SARA, 10), past_till(SARA, 1));
        if r.path
            .starts_with(&format!("/tills/branches/{}", testkit::BRANCH))
        {
            let all = if now {
                vec![last, middle, first]
            } else {
                vec![first]
            };
            return Some(StubResponse::json(200, till_list(&all)));
        }
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        Some(StubResponse::json(
            200,
            match since_of(&r.path) {
                Some(since) if now => {
                    json!({"full": false, "resync_required": true, "since": since,
                    "has_more": false, "server_time": ago(0)})
                }
                Some(since) => {
                    json!({"full": false, "since": since, "next": since, "has_more": false,
                    "server_time": ago(0), "changes": []})
                }
                None if now => snapshot(1000, REQUIRED_TYPES, json!({"till": [last]})),
                // 20 days ago: the till closed two days before is in the window.
                None => {
                    let mut b = snapshot(980, REQUIRED_TYPES, json!({"till": [first]}));
                    b["ledger_window"]["from"] = json!(ago(23));
                    b
                }
            },
        ))
    })
    .await;
    let dir = std::env::temp_dir().join(format!("madar-feed-catch-up-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("madar.db").to_string_lossy().into_owned();
    if !new {
        let core = testkit::online_core(&s.base, &db).await;
        core.pull(true).await.unwrap();
        assert_eq!(past_tills(&core).await, ["Sara 22d"]);
        drop(core);
        awake.store(true, SeqCst);
    }
    // Now: the app is started (again).
    let core = testkit::online_core(&s.base, &db).await;
    core.pull(new).await.unwrap();
    core.pull(true).await.unwrap(); // and "Rebuild from server" on top
    past_tills(&core).await
}

#[tokio::test]
async fn a_tablet_that_slept_three_weeks_lists_every_past_till() {
    assert_eq!(
        past_tills_now(false).await,
        ["Sara 1d", "Sara 10d", "Sara 22d"],
        "the tills of the weeks it slept are missing"
    );
}

/// A new tablet: Sara signs in and it syncs (or not), then the manager signs in
/// and it syncs. The server lists every till for the manager and only her own
/// for Sara, a teller (`till.read.branch`, MadarRust src/tills/handlers.rs).
async fn what_the_manager_lists(sara_first: bool) -> Vec<String> {
    let s = Stub::start(move |r| {
        if r.path
            .starts_with(&format!("/tills/branches/{}", testkit::BRANCH))
        {
            let (sara, omar) = (past_till(SARA, 11), past_till(OMAR, 10));
            let manager = r
                .header("authorization")
                .is_some_and(|h| h.ends_with("manager"));
            return Some(StubResponse::json(
                200,
                till_list(&if manager {
                    vec![omar, sara]
                } else {
                    vec![sara]
                }),
            ));
        }
        if !r.path.starts_with("/sync/pull") {
            return None;
        }
        Some(StubResponse::json(
            200,
            match since_of(&r.path) {
                Some(since) => {
                    json!({"full": false, "since": since, "next": since, "has_more": false,
                    "server_time": ago(0), "changes": []})
                }
                None => snapshot(900, REQUIRED_TYPES, json!({})),
            },
        ))
    })
    .await;
    let dir = std::env::temp_dir().join(format!("madar-feed-catch-up-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("madar.db").to_string_lossy().into_owned();
    let mut core = testkit::online_core(&s.base, &db).await;
    if sara_first {
        core.pull(true).await.unwrap();
        assert_eq!(past_tills(&core).await, ["Sara 11d"]);
        drop(core);
        // The app is started again.
        core = testkit::online_core(&s.base, &db).await;
    }
    // Mona signs in, with the PIN hash the test core gave Sara.
    let raw = core
        .store
        .kv_get(crate::session::BUNDLE_KEY)
        .unwrap()
        .unwrap();
    let mut bundle: Value = serde_json::from_str(&raw).unwrap();
    let mut mona = bundle["tellers"][0].clone();
    mona["user_id"] = json!(MANAGER);
    mona["name"] = json!("Mona");
    mona["role"] = json!("branch_manager");
    bundle["tellers"].as_array_mut().unwrap().push(mona);
    core.store
        .kv_put(crate::session::BUNDLE_KEY, &bundle.to_string())
        .unwrap();
    core.sign_in(crate::session::LoginRequest {
        mode: crate::session::LoginMode::Pin,
        name: Some("Mona".into()),
        pin: Some("1234".into()),
        branch_id: Some(testkit::BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    })
    .await
    .unwrap();
    core.api.set_bearer(Some("manager".into()));
    core.pull(!sara_first).await.unwrap();
    assert_eq!(core.current_session().unwrap().user_id, MANAGER);
    past_tills(&core).await
}

#[tokio::test]
async fn a_manager_after_a_teller_on_a_new_tablet_lists_every_past_till() {
    assert_eq!(
        what_the_manager_lists(true).await,
        ["Omar 10d", "Sara 11d"],
        "the manager never sees the others' tills from before this tablet"
    );
}

// ── a till moved to another branch ─────────────────────────────────────────
//
// The shop (one organisation) has two branches; the latte is 50.00 at Maadi
// and 60.00 at Zamalek (Menu > Pricing & availability, per branch).

const MAADI: &str = testkit::BRANCH;
const ZAMALEK: &str = "00000000-0000-0000-0000-000000000002";
const LATTE: &str = "00000000-0000-0000-0000-00000000b005";

/// How the manager moves the tablet out of Maadi.
#[derive(Clone, Copy, PartialEq)]
enum Move {
    /// Settings > Reconfigure on the tablet.
    Reconfigure,
    /// "Retired" on the dashboard (Maadi > Devices); the tablet then says
    /// "This tablet was removed in the dashboard. Ask for a new code to set it
    /// up again." and shows the code form.
    Removed,
}

/// The server, as this tablet meets it.
#[derive(Default)]
struct Shop {
    /// Retired on the dashboard; a new code clears it (`devices/activation.rs`).
    removed: std::sync::atomic::AtomicBool,
    /// No connection: what the till rings waits on the till.
    offline: std::sync::atomic::AtomicBool,
    /// The branch of the PIN session (`claims.branch_id`).
    bound_to: std::sync::Mutex<String>,
    /// The sales it booked: `(branch, total)`.
    booked: std::sync::Mutex<Vec<(String, i64)>>,
    /// The one route that answers late (1.5 s): a slow line.
    slow: std::sync::Mutex<Option<&'static str>>,
}

impl Shop {
    fn answer(&self, r: &testkit::SeenRequest, code_for: &str) -> Option<StubResponse> {
        use std::sync::atomic::Ordering::SeqCst;
        let p = r.path.as_str();
        let b = r.json();
        let answer = if p.starts_with("/auth/login") {
            if self.removed.load(SeqCst) {
                StubResponse::json(403, json!({"error": "removed", "code": "DEVICE_RETIRED"}))
            } else {
                *self.bound_to.lock().unwrap() = b["branch_id"].as_str().unwrap().into();
                StubResponse::json(
                    200,
                    json!({"token": "jwt.abc.def", "currency_code": "EGP", "tax_rate": 0.0,
                    "tax_policy": {"tax_rate": 0.0, "tax_inclusive": false, "service_charge_rate": 0.0, "service_charge_taxable": false},
                    "user": {"id": testkit::TELLER, "is_active": true, "name": "Sara", "role": "teller", "org_id": testkit::ORG}}),
                )
            }
        } else if p.starts_with("/auth/activate-device") {
            self.removed.store(false, SeqCst);
            StubResponse::json(
                200,
                json!({"org_id": testkit::ORG, "org_name": "Cafe", "branch_id": code_for,
                "branch_name": "The code's branch", "device": {}, "device_token": "tok"}),
            )
        } else if p.starts_with("/health") {
            StubResponse::json(200, json!({}))
        } else if p.starts_with("/menu-items") {
            let mut item = croissant()[0].clone();
            item["id"] = json!(LATTE);
            item["name"] = json!("Latte");
            item["base_price"] = json!(if p.contains(ZAMALEK) { 6000 } else { 5000 });
            StubResponse::json(200, json!([item]))
        } else if p.starts_with("/catalog/sync") {
            StubResponse::text(404, "{}")
        } else if p.starts_with("/sync/pull") {
            let people = [(testkit::TELLER.to_string(), 1), (MANAGER.to_string(), 2)];
            StubResponse::json(
                200,
                match (since_of(p), b["types"].as_array()) {
                    // Nothing changed since the last snapshot.
                    (Some(since), _) => {
                        json!({"full": false, "since": since, "next": 10, "has_more": false, "changes": [],
                    "server_time": ago(0), "protocol": 2, "ledger_retention_hours": 384,
                    "checksums": {"teller": {"count": 2, "checksum": checksum_of(&people)}}})
                    }
                    // The repair of the types whose checksum was off.
                    (None, Some(types)) => snapshot(
                        10,
                        &types.iter().filter_map(|t| t.as_str()).collect::<Vec<_>>(),
                        json!({}),
                    ),
                    _ => snapshot(10, REQUIRED_TYPES, json!({})),
                },
            )
        } else if p.starts_with("/sync/replay") {
            let req = &b["request"];
            let at = [&b["branch_id"], &req["branch_id"]]
                .iter()
                .find_map(|v| v.as_str())
                .unwrap_or(MAADI)
                .to_string();
            if self.offline.load(SeqCst) {
                StubResponse::hangup()
            } else if at != *self.bound_to.lock().unwrap() {
                // The server's rule for every op (`sync/handlers.rs`, WHERE).
                StubResponse::json(
                    403,
                    json!({"code": "REPLAY_WRONG_BRANCH", "error":
                    "This was done at a branch this sign-in does not work at, so it was not applied."}),
                )
            } else if b["op"] == "create_order" {
                let total = req["total_amount"].as_i64().unwrap();
                self.booked.lock().unwrap().push((at, total));
                StubResponse::json(
                    201,
                    json!({"id": req["idempotency_key"], "branch_id": req["branch_id"],
                    "till_id": req["till_id"], "shift_id": req["till_id"], "teller_id": testkit::TELLER, "teller_name": "Sara",
                    "order_number": 7, "order_ref": req["order_ref"], "status": "completed", "order_type": "takeaway",
                    "payment_method": req["payment_method"], "payment_legs": [], "subtotal": req["subtotal"],
                    "tax_amount": req["tax_amount"], "total_amount": total, "discount_amount": 0, "discount_value": 0,
                    "delivery_fee": 0, "created_at": req["created_at"], "items": []}),
                )
            } else {
                StubResponse::json(
                    201,
                    json!({"id": req["id"], "branch_id": at, "teller_id": testkit::TELLER, "teller_name": "Sara",
                    "status": "open", "opening_cash": req["opening_cash"], "opened_at": req["opened_at"],
                    "opening_cash_was_edited": false, "verification": "unverified", "opened_while_another_open": false,
                    "disagreement_count": 0}),
                )
            }
        } else if [
            "/addon-items",
            "/categories",
            "/discounts",
            "/payment-methods",
        ]
        .iter()
        .any(|x| p.starts_with(x))
        {
            StubResponse::json(200, json!([]))
        } else {
            return None;
        };
        let late = self.slow.lock().unwrap().is_some_and(|s| p.starts_with(s));
        Some(answer.on_auth().after_ms(if late { 1500 } else { 0 }))
    }
}

fn pin_sign_in() -> crate::session::LoginRequest {
    crate::session::LoginRequest {
        mode: crate::session::LoginMode::Pin,
        name: None,
        pin: Some("1234".into()),
        branch_id: None, // the device's own branch decides
        email: None,
        password: None,
        org_id: None,
    }
}

/// The sell screen opening (`order_providers.dart` `init`): it shows the menu
/// the till holds, and downloads one only when it holds none.
async fn sell_screen(core: &MadarCore) -> Vec<(String, i64)> {
    if core.list_menu_items().unwrap().is_empty() && core.list_categories().unwrap().is_empty() {
        core.refresh_catalog().await.unwrap();
    }
    core.list_menu_items()
        .unwrap()
        .into_iter()
        .map(|i| (i.name, i.base_price_minor))
        .collect()
}

/// A tablet selling at Maadi, and the server; the next code is `code_for`'s.
async fn tablet_at_maadi(
    code_for: &'static str,
) -> (std::sync::Arc<MadarCore>, std::sync::Arc<Shop>) {
    let shop = std::sync::Arc::new(Shop::default());
    *shop.bound_to.lock().unwrap() = MAADI.into();
    let s2 = shop.clone();
    let s = Stub::start(move |r| s2.answer(r, code_for)).await;
    let core = testkit::online_core(&s.base, "").await;
    core.set_device_branch(MAADI.into(), Some("Maadi".into()))
        .unwrap();
    core.pull(true).await.unwrap();
    assert_eq!(sell_screen(&core).await, [("Latte".to_string(), 5000)]);
    (core, shop)
}

/// The manager retires the till; the next sign-in on it opens the code form.
async fn removed_on_the_dashboard(core: &MadarCore, shop: &Shop) {
    core.logout(false).unwrap();
    shop.removed
        .store(true, std::sync::atomic::Ordering::SeqCst);
    assert!(core.sign_in(pin_sign_in()).await.is_err());
    assert_eq!(core.app_route(), crate::AppRoute::DeviceSetup);
}

/// What the tablet sells after the move, `(name, price)`.
async fn grid_after(how: Move, new_branch: &'static str) -> Vec<(String, i64)> {
    let (core, shop) = tablet_at_maadi(new_branch).await;
    match how {
        Move::Reconfigure => {
            let ready = core.reconfigure_push_now().await;
            assert!(ready.allowed, "{:?}", ready.blockers);
            core.start_reconfigure().unwrap();
        }
        Move::Removed => removed_on_the_dashboard(&core, &shop).await,
    }
    // The new branch: its code, a PIN, the first sync, the sell screen.
    core.activate_device("40721958".into()).await.unwrap();
    let session = core.sign_in(pin_sign_in()).await.unwrap();
    assert_eq!(session.branch_id.as_deref(), Some(new_branch));
    core.pull(false).await.unwrap();
    assert_eq!(core.sync_status().freshness.state, "fresh");
    sell_screen(&core).await
}

#[tokio::test]
async fn a_till_moved_with_reconfigure_sells_at_the_new_branch_s_prices() {
    assert_eq!(
        grid_after(Move::Reconfigure, ZAMALEK).await,
        [("Latte".to_string(), 6000)]
    );
}

#[tokio::test]
async fn a_removed_till_set_up_again_at_its_branch_keeps_its_menu() {
    assert_eq!(
        grid_after(Move::Removed, MAADI).await,
        [("Latte".to_string(), 5000)]
    );
}

#[tokio::test]
async fn a_removed_till_set_up_at_another_branch_sells_at_that_branch_s_prices() {
    assert_eq!(
        grid_after(Move::Removed, ZAMALEK).await,
        [("Latte".to_string(), 6000)],
        "Zamalek's till sells from Maadi's menu"
    );
}

/// A sale of 50.00 rung at Maadi with the Wi-Fi down, then the till is removed
/// and set up with a code of `new_branch`, on a working connection: what the
/// server booked, and what the till shows as refused.
async fn unsent_sale_after(new_branch: &'static str) -> (Vec<(String, i64)>, Vec<String>) {
    use std::sync::atomic::Ordering::SeqCst;
    let (core, shop) = tablet_at_maadi(new_branch).await;
    crate::offline_b_tests::seed_methods(&core);
    shop.offline.store(true, SeqCst);
    core.open_till(10_000, None).await.unwrap();
    crate::offline_b_tests::ring(&core, 5_000, crate::offline_b_tests::CASH, 5_000).await;
    // The proper move holds the tablet until this sale is on the server.
    let ready = core.reconfigure_push_now().await;
    assert!(!ready.allowed && ready.outbox_total > 0);

    removed_on_the_dashboard(&core, &shop).await;
    shop.offline.store(false, SeqCst);
    // Refused while a sale waits, nothing is lost.
    if core.activate_device("40721958".into()).await.is_ok() {
        core.sign_in(pin_sign_in()).await.unwrap();
        core.store.clear_network_backoff().unwrap();
        let _ = core.drain_outbox().await;
    }
    let refused = core
        .list_outbox()
        .unwrap()
        .into_iter()
        .filter(|i| i.status == "dead")
        .map(|i| format!("{}: {}", i.op_type, i.last_error.unwrap_or_default()))
        .collect();
    let booked = shop.booked.lock().unwrap().clone();
    (booked, refused)
}

#[tokio::test]
async fn the_unsent_sale_of_a_removed_till_is_booked_when_it_comes_back() {
    let (booked, refused) = unsent_sale_after(MAADI).await;
    assert_eq!(
        (booked, refused),
        (vec![(MAADI.to_string(), 5_000)], vec![])
    );
}

#[tokio::test]
async fn the_unsent_sale_of_a_removed_till_is_not_refused_at_another_branch() {
    let (_, refused) = unsent_sale_after(ZAMALEK).await;
    assert_eq!(
        refused,
        Vec::<String>::new(),
        "Maadi's sale can no longer be booked from this till"
    );
}

// ── a device wiped while an answer was still on its way ────────────────────

/// Settings > Reconfigure (allowed: all sent, no till open) while the answer of
/// `slow` is still on its way; then the tablet is set up with a code of
/// `new_branch`, signed in and synced.
async fn wiped_while(slow: &'static str, new_branch: &'static str) -> std::sync::Arc<MadarCore> {
    let (core, shop) = tablet_at_maadi(new_branch).await;
    assert!(core.reconfigure_push_now().await.allowed);
    *shop.slow.lock().unwrap() = Some(slow);
    let c = core.clone();
    let running = tokio::spawn(async move {
        if slow == "/sync/pull" {
            let _ = c.pull(false).await; // the poll, or a nudge
        } else {
            let _ = c.refresh_catalog().await; // "Sync now", its second half
        }
    });
    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
    // Refused while something is still coming in: they press again.
    while core.start_reconfigure().is_err() {
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    running.await.unwrap();
    *shop.slow.lock().unwrap() = None;
    assert_eq!(core.app_route(), crate::AppRoute::DeviceSetup);

    core.activate_device("40721958".into()).await.unwrap();
    core.sign_in(pin_sign_in()).await.unwrap();
    core.pull(false).await.unwrap();
    core
}

#[tokio::test]
async fn a_menu_still_downloading_does_not_land_on_the_wiped_device() {
    let core = wiped_while("/catalog/sync", ZAMALEK).await;
    assert_eq!(
        sell_screen(&core).await,
        [("Latte".to_string(), 6000)],
        "the old branch's menu came back after the wipe"
    );
}

#[tokio::test]
async fn a_pull_still_running_does_not_leave_a_cursor_on_the_wiped_device() {
    let core = wiped_while("/sync/pull", MAADI).await;
    let f = core.sync_status().freshness;
    assert_eq!(
        (f.state.as_str(), f.reason.as_deref()),
        ("fresh", None),
        "{:?}",
        f.banner
    );
}
