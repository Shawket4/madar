//! What a till shows of a table's bill while work on it waits to be sent, after
//! the server refused it, and after the server took it but before the next
//! download. Public calls only, on a real store file, against a small server
//! living in this file; the synced rows are written as the download leaves them.

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use madar_core::checkout::CheckoutInput;
use madar_core::session::{LoginMode, LoginRequest};
use madar_core::store::Store;
use madar_core::{MadarConfig, MadarCore};
use serde_json::{json, Value};

const ORG: &str = "00000000-0000-0000-0000-0000000000aa";
const TELLER: &str = "00000000-0000-0000-0000-0000000000bb";
const OMAR: &str = "00000000-0000-0000-0000-0000000000bc";
const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
const ALI: &str = "00000000-0000-0000-0000-00000000c001";
const MONA: &str = "00000000-0000-0000-0000-00000000c002";
const AT: &str = "2026-06-19T10:00:00Z";

// ── the server ───────────────────────────────────────────────────────────────

/// What `/sync/replay` answers to one op: a status and a body. Status 0 is an
/// answer lost on the way: the connection drops.
type Answer = dyn Fn(&Value) -> (u16, Value) + Send + Sync;

/// A server that keeps every op it was sent. Down, it drops the connection.
struct Server {
    base: String,
    up: Arc<AtomicBool>,
    seen: Arc<Mutex<Vec<Value>>>,
}

impl Server {
    fn start(answer: impl Fn(&Value) -> (u16, Value) + Send + Sync + 'static) -> Server {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let up = Arc::new(AtomicBool::new(false));
        let seen = Arc::new(Mutex::new(Vec::new()));
        let answer: Arc<Answer> = Arc::new(answer);
        let (on, log) = (up.clone(), seen.clone());
        std::thread::spawn(move || {
            for sock in listener.incoming().flatten() {
                let (on, log, answer) = (on.clone(), log.clone(), answer.clone());
                std::thread::spawn(move || serve(sock, &on, &log, &*answer));
            }
        });
        Server { base, up, seen }
    }

    /// Every op of this kind the server was sent, in order.
    fn sent(&self, op: &str) -> Vec<Value> {
        let seen = self.seen.lock().unwrap();
        seen.iter().filter(|b| b["op"] == op).cloned().collect()
    }
}

fn serve(mut sock: TcpStream, up: &AtomicBool, log: &Mutex<Vec<Value>>, answer: &Answer) {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 65536];
    let (head, body) = loop {
        let n = sock.read(&mut chunk).unwrap_or(0);
        if n == 0 {
            return;
        }
        buf.extend_from_slice(&chunk[..n]);
        let text = String::from_utf8_lossy(&buf).into_owned();
        let Some((head, body)) = text.split_once("\r\n\r\n") else {
            continue;
        };
        let want = head
            .lines()
            .find_map(|l| {
                l.to_ascii_lowercase()
                    .strip_prefix("content-length:")
                    .map(|v| v.trim().parse::<usize>().unwrap())
            })
            .unwrap_or(0);
        if body.len() >= want {
            break (head.to_string(), body.to_string());
        }
    };
    if !up.load(SeqCst) {
        return;
    }
    let path = head.split_whitespace().nth(1).unwrap_or("");
    let (status, out) = if path.starts_with("/health") {
        (200, json!({ "status": "ok" }))
    } else if path.starts_with("/sync/replay") {
        let op: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
        log.lock().unwrap().push(op.clone());
        answer(&op)
    } else if path.starts_with("/sync/pull") {
        let ask: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
        answer(&json!({ "op": "download", "since": ask["since"] }))
    } else {
        (404, json!({ "error": "not found" }))
    };
    if status == 0 {
        return;
    }
    let out = if out.is_null() {
        String::new()
    } else {
        out.to_string()
    };
    let _ = write!(
        sock,
        "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{out}",
        out.len()
    );
}

/// The server's plain yes: the row it made, under an id of its own, or nothing
/// at all for a kitchen tap.
fn yes(op: &Value) -> (u16, Value) {
    if op["op"] == "download" {
        return (404, json!({ "error": "not found" }));
    }
    if op["op"]
        .as_str()
        .is_some_and(|o| o.ends_with("bump_kitchen_item"))
    {
        return (204, Value::Null);
    }
    let id = op["request"]["id"].as_str().map(str::to_string);
    (
        200,
        json!({ "id": id.unwrap_or_else(|| uuid::Uuid::new_v4().to_string()) }),
    )
}

// ── the till ─────────────────────────────────────────────────────────────────

fn db() -> String {
    let dir = std::env::temp_dir().join(format!("waiting_bills_{}", uuid::Uuid::new_v4().simple()));
    std::fs::create_dir_all(&dir).unwrap();
    dir.join("madar.db").to_string_lossy().into_owned()
}

fn boot(base: &str, db: &str) -> Arc<MadarCore> {
    MadarCore::new(MadarConfig {
        base_url: base.into(),
        environment: "dev".into(),
        db_path: db.into(),
        locale: "en".into(),
        app_version: None,
    })
    .unwrap()
}

/// What a till that was online yesterday holds: who may sign in, the tax and
/// the ways to pay.
fn seed(db: &str) {
    use argon2::password_hash::SaltString;
    use argon2::{Argon2, PasswordHasher};
    let store = Store::open(db).unwrap();
    let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
    let hash = |pin: &[u8]| {
        Argon2::default()
            .hash_password(pin, &salt)
            .unwrap()
            .to_string()
    };
    let put = |k: &str, v: Value| store.kv_put(k, &v.to_string()).unwrap();
    put(
        "offline_auth_bundle",
        json!({ "org_id": ORG, "generated_at": AT,
                "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                "tellers": [{ "user_id": TELLER, "name": "Sara", "role": "teller", "is_active": true,
                              "offline_pin_hash": hash(b"1234") },
                            { "user_id": OMAR, "name": "Omar", "role": "teller", "is_active": true,
                              "offline_pin_hash": hash(b"5678") }] }),
    );
    put(
        "org_config",
        json!({ "org_id": ORG, "currency_code": "EGP", "tax_rate": 0.0 }),
    );
    put(
        "catalog:payment_methods",
        json!([{ "id": CASH, "name": "Cash", "is_cash": true, "is_active": true, "created_at": AT }]),
    );
}

fn sql(db: &str) -> rusqlite::Connection {
    let c = rusqlite::Connection::open(db).unwrap();
    c.busy_timeout(Duration::from_secs(5)).unwrap();
    c
}

fn row(c: &rusqlite::Connection, ty: &str, id: &str, data: Value) {
    c.execute(
        "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
        rusqlite::params![ty, id, BRANCH, data.to_string()],
    )
    .unwrap();
}

async fn sign_in(core: &MadarCore, name: &str, pin: &str) {
    core.sign_in(LoginRequest {
        mode: LoginMode::Pin,
        name: Some(name.into()),
        pin: Some(pin.into()),
        branch_id: Some(BRANCH.into()),
        email: None,
        password: None,
        org_id: None,
    })
    .await
    .unwrap();
}

/// Sara signed in with the token and the rights of her last online sign-in, on
/// a till that knows the customers Ali and Mona.
async fn till(base: &str, db: &str) -> Arc<MadarCore> {
    seed(db);
    let core = boot(base, db);
    sign_in(&core, "Sara", "1234").await;
    let blob: Vec<u8> = sql(db)
        .query_row("SELECT v FROM blob WHERE k='session:blob'", [], |r| {
            r.get(0)
        })
        .unwrap();
    let mut s: Value = serde_json::from_slice(&blob).unwrap();
    s["token"] = json!("test-token");
    s["authz"] = json!({ "capabilities": ["payments.take", "till.open", "customers.view", "customers.attach", "orders.void", "tickets.void"] });
    core.restore_session(serde_json::to_vec(&s).unwrap())
        .unwrap();
    let c = sql(db);
    for (id, name) in [(ALI, "Ali"), (MONA, "Mona")] {
        row(
            &c,
            "customer",
            id,
            json!({ "id": id, "name": name, "phone": null, "phone_key": null, "updated_at": AT }),
        );
    }
    core
}

fn latte(core: &MadarCore, price: i64) {
    core.cart_add(
        None,
        uuid::Uuid::new_v4().to_string(),
        "Latte".into(),
        price,
    )
    .unwrap();
}

/// Rings one cash sale; returns the id the till knows it by.
async fn sale(core: &MadarCore, price: i64, guest: Option<&str>) -> String {
    latte(core, price);
    core.checkout(
        None,
        CheckoutInput {
            sold_by: None,
            serve_split: None,
            payment_method_id: CASH.into(),
            amount_tendered_minor: price,
            tip_minor: 0,
            tip_payment_method_id: None,
            customer_name: guest.map(str::to_string),
            notes: None,
            splits: vec![],
            loyalty_customer_id: None,
            dine_in: false,
            customer_id: None,
            loyalty_redemptions: vec![],
        },
    )
    .await
    .unwrap()
    .local_order_id
}

async fn eventually(what: &str, f: impl Fn() -> bool) {
    let t0 = Instant::now();
    while !f() {
        assert!(
            t0.elapsed() < Duration::from_secs(40),
            "never happened: {what}"
        );
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
}

fn waiting(core: &MadarCore) -> u32 {
    core.pending_outbox_count().unwrap()
}

// ── the bills ────────────────────────────────────────────────────────────────

const BILL: &str = "00000000-0000-0000-0000-0000000005f1";
const CALAMARI: &str = "00000000-0000-0000-0000-000000000c01";
const STEAK: &str = "00000000-0000-0000-0000-000000000c02";

/// One line of a bill as the server sends it.
fn line(id: &str, name: &str, price: i64) -> Value {
    json!({ "id": id, "item_name": name, "quantity": 1, "line": { "name": name, "qty": 1 }, "line_total": price,
            "round_number": 1, "round_fired_at": AT, "voided": false })
}

/// An open bill as the server sends it. `deals`: what the table's own deals
/// take off by themselves (a bill opened from the QR code); the bill's figures
/// are net of it, the ticket's running subtotal is not.
fn bill_json(id: &str, lines: Vec<Value>, deals: i64) -> Value {
    let live = lines.iter().filter(|l| l["voided"] == false);
    let sum: i64 = live.map(|l| l["line_total"].as_i64().unwrap()).sum();
    let due = sum - deals;
    json!({ "id": id, "branch_id": BRANCH, "status": "open", "ready": false, "opened_by": TELLER,
            "subtotal": sum, "opened_at": AT, "items": lines,
            "bill": { "subtotal": due, "discount_amount": 0, "service_charge_amount": 0, "tax_amount": 0,
                      "tax_inclusive": false, "total": due, "tax_rate": 0.0, "service_charge_rate": 0.0,
                      "service_charge_taxable": true, "deals_amount": deals } })
}

/// That bill on this till, as the download leaves it.
fn synced_bill(db: &str, id: &str, lines: Vec<Value>, deals: i64) {
    row(&sql(db), "open_ticket", id, bill_json(id, lines, deals));
}

/// `(bill, what it asks for)` for every bill on the board.
async fn board(core: &MadarCore) -> Vec<(String, i64)> {
    core.list_open_tickets()
        .await
        .unwrap()
        .into_iter()
        .map(|t| (t.id, t.bill.unwrap().total_minor))
        .collect()
}

/// The Charge sheet: Cash, exactly the total it shows.
async fn charge(
    core: &MadarCore,
    bill: &str,
    till_id: &str,
    shown: i64,
) -> Result<Option<String>, madar_core::error::CoreError> {
    core.settle_ticket_split(
        bill.into(),
        till_id.into(),
        CASH.into(),
        Some(shown),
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
        None,
        Some(shown),
    )
    .await
}

fn stuck(core: &MadarCore) -> Vec<String> {
    core.list_outbox()
        .unwrap()
        .into_iter()
        .filter(|o| o.status == "dead")
        .map(|o| o.op_type)
        .collect()
}

async fn online(core: &MadarCore, server: &Server) {
    server.up.store(true, SeqCst);
    core.refresh_connectivity().await;
}

// ── a plate the server refused to take off ────────────────────────────────

/// Calamari 80.00 and steak 120.00. The calamari is taken off; the server
/// refuses (the manager who approved it is not of this branch).
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_plate_the_server_refused_to_take_off_is_back_on_the_bill() {
    let refuse = Arc::new(AtomicBool::new(false));
    let now = refuse.clone();
    let server = Server::start(move |op| match (op["op"].as_str(), now.load(SeqCst)) {
        (Some("void_ticket_line"), true) => (
            403,
            json!({ "error": "This manager cannot approve a void at this branch." }),
        ),
        (Some("void_ticket_line"), false) => (503, json!({ "error": "the server is down" })),
        _ => yes(op),
    });
    let db = db();
    let core = till(&server.base, &db).await;
    synced_bill(
        &db,
        BILL,
        vec![
            line(CALAMARI, "Calamari", 8_000),
            line(STEAK, "Steak", 12_000),
        ],
        0,
    );
    online(&core, &server).await;
    assert_eq!(board(&core).await, [(BILL.to_string(), 20_000)]);

    core.void_ticket_line(
        BILL.into(),
        CALAMARI.into(),
        Some("customer_request".into()),
        None,
    )
    .await
    .unwrap();
    eventually("the void is tried", || {
        !server.sent("void_ticket_line").is_empty()
    })
    .await;
    // The control: waiting to be sent, the plate is off the bill.
    assert_eq!(board(&core).await, [(BILL.to_string(), 12_000)]);

    refuse.store(true, SeqCst);
    core.retry_outbox().await.unwrap();
    core.sync_now().await.unwrap();
    eventually("the void is refused", || {
        stuck(&core) == ["void_ticket_line"]
    })
    .await;
    assert_eq!(
        board(&core).await,
        [(BILL.to_string(), 20_000)],
        "the server said no: the table still owes the calamari"
    );
}

// ── a table's deal ────────────────────────────────────────────────────────

/// Two cookies at 25.00 with the deal "2 cookies for 40.00", ordered from the
/// table's QR code: the bill asks for 40.00.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_plate_taken_off_leaves_the_deal_on() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    synced_bill(
        &db,
        BILL,
        vec![
            line(CALAMARI, "2 cookies", 5_000),
            line(STEAK, "Steak", 12_000),
        ],
        1_000,
    );
    assert_eq!(board(&core).await, [(BILL.to_string(), 16_000)]);
    core.void_ticket_line(
        BILL.into(),
        STEAK.into(),
        Some("customer_request".into()),
        None,
    )
    .await
    .unwrap();
    assert_eq!(board(&core).await, [(BILL.to_string(), 4_000)]);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_round_added_leaves_the_deal_on() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    synced_bill(&db, BILL, vec![line(CALAMARI, "2 cookies", 5_000)], 1_000);
    assert_eq!(board(&core).await, [(BILL.to_string(), 4_000)]);
    latte(&core, 7_000);
    core.add_ticket_round(None, BILL.into()).await.unwrap();
    assert_eq!(
        board(&core).await,
        [(BILL.to_string(), 11_000)],
        "40.00 for the cookies, 70.00 for the latte"
    );
}

// ── between the server's yes and the next download ────────────────────────

/// A bill's op is answered with the bill as it now is, as the real server does
/// (under the server's own id: the till's is only the fire's key).
fn server_that_says_yes() -> Server {
    Server::start(|op| match op["op"].as_str() {
        Some("fire_open_ticket") => (201, bill_json(BILL, vec![line(STEAK, "Latte", 12_000)], 0)),
        Some("void_ticket_line") => {
            let mut calamari = line(CALAMARI, "Calamari", 8_000);
            calamari["voided"] = json!(true);
            (
                200,
                bill_json(BILL, vec![calamari, line(STEAK, "Steak", 12_000)], 0),
            )
        }
        _ => yes(op),
    })
}

/// Everything that waits is sent and answered; then the internet is gone again
/// before the till has downloaded anything.
async fn sent_then_cut_off(core: &MadarCore, server: &Server) {
    online(core, server).await;
    eventually("everything is sent", || waiting(core) == 0).await;
    server.up.store(false, SeqCst);
    assert_eq!(stuck(core), Vec::<String>::new());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_just_paid_does_not_come_back() {
    let server = server_that_says_yes();
    let db = db();
    let core = till(&server.base, &db).await;
    let till_id = core.open_till(0, None).await.unwrap().till.unwrap().id;
    synced_bill(&db, BILL, vec![line(STEAK, "Steak", 12_000)], 0);
    charge(&core, BILL, &till_id, 12_000).await.unwrap();
    assert_eq!(board(&core).await, [], "the control: paid, off the board");
    sent_then_cut_off(&core, &server).await;
    assert_eq!(board(&core).await, [], "the server took the payment");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_just_sent_does_not_vanish() {
    let server = server_that_says_yes();
    let db = db();
    let core = till(&server.base, &db).await;
    latte(&core, 12_000);
    let mine = core
        .fire_ticket(None, Some("Table 5".into()), None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    assert_eq!(
        board(&core).await,
        [(mine.clone(), 12_000)],
        "the control: on the board while it waits"
    );
    sent_then_cut_off(&core, &server).await;
    let shown: Vec<i64> = board(&core).await.into_iter().map(|b| b.1).collect();
    assert_eq!(
        shown,
        [12_000],
        "the server took the order: the table still owes it"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_plate_just_taken_off_does_not_come_back() {
    let server = server_that_says_yes();
    let db = db();
    let core = till(&server.base, &db).await;
    synced_bill(
        &db,
        BILL,
        vec![
            line(CALAMARI, "Calamari", 8_000),
            line(STEAK, "Steak", 12_000),
        ],
        0,
    );
    core.void_ticket_line(
        BILL.into(),
        CALAMARI.into(),
        Some("customer_request".into()),
        None,
    )
    .await
    .unwrap();
    assert_eq!(
        board(&core).await,
        [(BILL.to_string(), 12_000)],
        "the control: off the bill while it waits"
    );
    sent_then_cut_off(&core, &server).await;
    assert_eq!(
        board(&core).await,
        [(BILL.to_string(), 12_000)],
        "the server took it off too"
    );
}

/// Ordered and paid with no internet; then the order lands, under the server's
/// id, and its payment does not yet: the bill is paid here under either id.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_paid_bill_stays_off_the_board_when_only_its_order_has_landed() {
    let server = Server::start(|op| match op["op"].as_str() {
        Some("fire_open_ticket") => (201, bill_json(BILL, vec![line(STEAK, "Latte", 12_000)], 0)),
        Some("settle_open_ticket") => (503, json!({ "error": "the server is down" })),
        _ => yes(op),
    });
    let db = db();
    let core = till(&server.base, &db).await;
    let till_id = core.open_till(0, None).await.unwrap().till.unwrap().id;
    latte(&core, 12_000);
    let mine = core
        .fire_ticket(None, Some("Table 5".into()), None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    charge(&core, &mine, &till_id, 12_000).await.unwrap();
    online(&core, &server).await;
    eventually("the payment is tried", || {
        !server.sent("settle_open_ticket").is_empty()
    })
    .await;
    assert_eq!(waiting(&core), 1, "the payment waits");
    assert_eq!(board(&core).await, []);
}

/// A shop that follows its orders to the handover, with the guest's tracking
/// code on the receipt; one sale rung. Its receipt's code, and whether the
/// sale is on the Orders strip: while it waits, and once the server answered.
async fn a_followed_sale() -> [(bool, usize); 2] {
    let server = Server::start(yes);
    let db = db();
    let core = till(&server.base, &db).await;
    row(
        &sql(&db),
        "branch_settings",
        BRANCH,
        json!({ "id": BRANCH, "order_flow": true, "order_flow_receipt_qr": true, "order_flow_track_origin": "https://order.example.test" }),
    );
    core.open_till(0, None).await.unwrap();
    let id = sale(&core, 7_000, None).await;
    let now = || {
        (
            core.order_flow_receipt_qr(&id).is_some(),
            core.order_flow_units(false).len(),
        )
    };
    let waits = now();
    online(&core, &server).await;
    eventually("the server answers", || waiting(&core) == 0).await;
    server.up.store(false, SeqCst);
    assert_eq!(stuck(&core), Vec::<String>::new());
    [waits, now()]
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_receipt_printed_right_after_the_sale_is_sent_keeps_its_tracking_code() {
    let [waits, sent] = a_followed_sale().await;
    assert!(
        waits.0,
        "the control: while it waits the receipt has the code"
    );
    assert!(
        sent.0,
        "the server took the sale: its receipt still has the code"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_sale_just_sent_stays_on_the_orders_strip() {
    let [waits, sent] = a_followed_sale().await;
    assert_eq!(waits.1, 1, "the control: on the strip while it waits");
    assert_eq!(sent.1, 1, "nobody handed it over: it is still to be made");
}

// ── the report of a closed till with a payment the server refused ─────────

/// Opened with 500.00; 120.00 in cash for one sale the server then refuses (a
/// table's bill another tablet cancelled meanwhile, or a counter sale); closed
/// at 620.00. The server closes the till at what it knows of: 500.00. What the
/// till's report expects in the drawer, and its cash sales.
async fn closed_after_a_refused(op_name: &'static str) -> (i64, i64) {
    let server = Server::start(move |op| match op["op"].as_str() {
        Some(o) if o == op_name => (409, json!({ "error": "Cannot settle a voided ticket" })),
        Some("close_till") => (
            200,
            json!({ "reconciliation": [],
            "till": { "id": op["till_id"], "status": "closed", "closing_cash_system": 50_000 } }),
        ),
        _ => yes(op),
    });
    let db = db();
    let core = till(&server.base, &db).await;
    let till_id = core.open_till(50_000, None).await.unwrap().till.unwrap().id;
    if op_name == "create_order" {
        sale(&core, 12_000, None).await;
    } else {
        synced_bill(&db, BILL, vec![line(STEAK, "Steak", 12_000)], 0);
        charge(&core, BILL, &till_id, 12_000).await.unwrap();
    }
    core.close_till(62_000, None, vec![]).await.unwrap();
    let r = core.till_report_for(till_id.clone()).await.unwrap();
    assert_eq!(
        (r.expected_cash_minor, r.total_payments_minor),
        (62_000, 12_000),
        "the control: closed, nothing sent yet"
    );
    online(&core, &server).await;
    eventually("the close is sent", || {
        let left: Vec<String> = core
            .list_outbox()
            .unwrap()
            .into_iter()
            .map(|o| o.op_type)
            .collect();
        left == [op_name]
    })
    .await;
    assert_eq!(stuck(&core), [op_name]);
    let r = core.till_report_for(till_id).await.unwrap();
    (r.expected_cash_minor, r.total_payments_minor)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_refused_counter_sales_cash_is_in_the_closed_tills_report() {
    assert_eq!(
        closed_after_a_refused("create_order").await,
        (62_000, 12_000)
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_refused_bill_payments_cash_is_in_the_closed_tills_report() {
    assert_eq!(
        closed_after_a_refused("settle_open_ticket").await,
        (62_000, 12_000),
        "500.00 to start and the 120.00 taken for the bill"
    );
}

// ── what the close says is left open ──────────────────────────────────────

/// `(bills, their money)` the close says stay open behind it, and the notice
/// on the sell screen.
async fn left_open(core: &MadarCore) -> [Option<(i64, i64)>; 2] {
    let close = core.close_till_preview().await.unwrap().last_till_warning;
    let notice = core.open_bills_notice().await.unwrap();
    [
        close.map(|w| (w.open_bills_count, w.open_bills_amount_minor)),
        notice.map(|n| (n.open_bills_count, n.open_bills_amount_minor)),
    ]
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_paid_offline_is_not_said_to_be_left_open() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    let till_id = core.open_till(0, None).await.unwrap().till.unwrap().id;
    synced_bill(&db, BILL, vec![line(STEAK, "Steak", 12_000)], 0);
    assert_eq!(
        left_open(&core).await,
        [Some((1, 12_000)); 2],
        "the control: not paid yet"
    );
    charge(&core, BILL, &till_id, 12_000).await.unwrap();
    assert_eq!(board(&core).await, [], "no bill is open here");
    assert_eq!(
        left_open(&core).await,
        [None; 2],
        "the close and the notice say so too"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_opened_offline_is_said_to_be_left_open() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    core.open_till(0, None).await.unwrap();
    latte(&core, 12_000);
    core.fire_ticket(None, Some("Table 5".into()), None, None, None, None)
        .await
        .unwrap();
    assert_eq!(board(&core).await.len(), 1, "one bill is open here");
    assert_eq!(left_open(&core).await, [Some((1, 12_000)); 2]);
}

// ── the receipt of a bill paid with no internet ───────────────────────────

/// History shows, and is searched by, the guest a sale is for.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_paid_offline_is_in_history_under_its_guest() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    let till_id = core.open_till(0, None).await.unwrap().till.unwrap().id;
    sale(&core, 7_000, Some("Nour")).await;
    let guest = || async {
        core.list_till_orders()
            .await
            .unwrap()
            .remove(0)
            .customer_name
    };
    assert_eq!(
        guest().await.as_deref(),
        Some("Nour"),
        "the control: a counter sale"
    );
    latte(&core, 12_000);
    let bill = core
        .fire_ticket(None, Some("Hana".into()), None, None, None, None)
        .await
        .unwrap()
        .ticket_id;
    tokio::time::sleep(Duration::from_millis(1_100)).await;
    charge(&core, &bill, &till_id, 12_000).await.unwrap();
    assert_eq!(guest().await.as_deref(), Some("Hana"));
}

// ── whose bill it is ──────────────────────────────────────────────────────

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bill_waiting_here_keeps_the_name_of_who_opened_it() {
    let db = db();
    let core = till("http://127.0.0.1:1", &db).await;
    latte(&core, 12_000);
    core.fire_ticket(None, Some("Table 5".into()), None, None, None, None)
        .await
        .unwrap();
    let opened_by = || async {
        core.list_open_tickets()
            .await
            .unwrap()
            .remove(0)
            .waiter_name
    };
    assert_eq!(
        opened_by().await.as_deref(),
        Some("Sara"),
        "the control: she opened it"
    );
    sign_in(&core, "Omar", "5678").await;
    assert_eq!(core.current_session().unwrap().display_name, "Omar");
    assert_eq!(
        opened_by().await.as_deref(),
        Some("Sara"),
        "Omar only signed in after her"
    );
}
