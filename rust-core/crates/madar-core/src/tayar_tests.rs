//! Tayar against a server that answers as the wire document says: one shop, one
//! rider's evening, and what the phone tells it.

use std::collections::VecDeque;

use madar_delivery::api::{RiderStop, RiderStopCustomer, RiderStopLine};
use madar_delivery::app::{AppCount, AppMap, AppMethod};
use madar_delivery::door;
use madar_time::wire;

use super::*;
use crate::display;
use crate::testkit::{SeenRequest, Stub, StubResponse};

const KEY: &str = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJ0123456789-_";
const TOKEN: &str = "the-phones-own-token";
const MOBILE: &str = "201001234567";
/// How long a slow answer takes, in ms: long beside everything a test does
/// meanwhile, on a busy machine too.
const SLOW: u64 = 1_500;

/// Waits for something to happen, not for a time to pass.
async fn until(happened: impl Fn() -> bool) {
    for _ in 0..2_000 {
        if happened() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    }
    panic!("it never happened");
}

fn id(n: u8) -> Uuid {
    Uuid::from_u128(u128::from(n))
}

fn min(n: i64) -> Duration {
    Duration::minutes(n)
}

/// An order that left `ago` minutes ago, to be paid in cash.
fn order(n: u8, total: i64, now: OffsetDateTime, ago: i64) -> AppOrder {
    AppOrder {
        stop: RiderStop {
            order_id: id(n),
            number: format!("D{n}"),
            cancelled: false,
            customer: Some(RiderStopCustomer {
                name: format!("Customer {n}"),
                phone: MOBILE.into(),
                address_line: Some(format!("{n} Garden Street")),
                place_name: None,
                floor: Some("3".into()),
                unit_number: Some("8".into()),
                landmark: Some("Blue gate".into()),
                lat: None,
                lng: None,
                note: None,
            }),
            lines: vec![RiderStopLine {
                qty: 2,
                name: "Latte · Large".into(),
            }],
            collect: total,
            pays_by: None,
        },
        out_at: now - min(ago),
        total,
        prepaid: None,
        said: Some("cash".into()),
        door: None,
        door_at: None,
        door_n: 0,
    }
}

fn method(name: &str, en: &str, ar: &str, is_cash: bool) -> AppMethod {
    AppMethod {
        name: name.into(),
        en: Some(en.into()),
        ar: Some(ar.into()),
        is_cash,
    }
}

/// The server's side of one evening.
struct Shop {
    state: AppState,
    /// Its clock runs beside the test's, this far ahead.
    later: Duration,
    signal: bool,
    /// Answers given before its own, the first one first.
    instead: VecDeque<StubResponse>,
    /// How long its next own answers take, in ms.
    slow: VecDeque<u64>,
    map: String,
    /// What it says of a trip that is over (`vars.why`).
    why: &'static str,
}

impl Shop {
    fn now(&self) -> OffsetDateTime {
        OffsetDateTime::now_utc() + self.later
    }

    fn order(&mut self, n: u8) -> &mut AppOrder {
        let same = |o: &&mut AppOrder| o.stop.order_id == id(n);
        self.state.orders.iter_mut().find(same).unwrap()
    }

    fn said(&self) -> StubResponse {
        StubResponse::json(200, json!(self.state))
    }

    fn answer(&mut self, req: &SeenRequest) -> StubResponse {
        if !self.signal {
            return StubResponse::hangup();
        }
        if let Some(r) = self.instead.pop_front() {
            return r;
        }
        // As the real one does: its time is taken before it reads the orders.
        self.state.server_time = self.now();
        if req.path != "/rider/pair" && req.header("authorization") != Some(bearer()) {
            return refusal(401, "RIDER_SIGNED_OUT");
        }
        let parts: Vec<&str> = req.path.trim_start_matches('/').split('/').collect();
        let answer = match (req.method.as_str(), parts.as_slice()) {
            ("POST", ["rider", "pair"]) => {
                StubResponse::json(201, json!({ "token": TOKEN, "state": self.state }))
            }
            ("GET", ["rider", "state"]) => self.said(),
            ("PUT", ["rider", "orders", order, "door"]) => {
                let input: DoorInput = serde_json::from_value(req.json()).unwrap();
                let now = self.now();
                let trip =
                    self.state.orders.iter_mut().find(|o| {
                        o.stop.order_id.to_string() == *order && o.out_at == input.out_at
                    });
                match trip.filter(|o| !o.stop.cancelled) {
                    Some(o) => {
                        // A late one, or the same again, changes nothing.
                        if input.n > o.door_n {
                            let at = door::happened_at(now, input.ago_ms, Some(o.out_at));
                            o.door_at = input.word.as_ref().map(|_| at);
                            o.door = input.word;
                            o.door_n = input.n;
                        }
                        self.said()
                    }
                    None => StubResponse::json(
                        409,
                        json!({ "error": "In English.", "code": "RIDER_ORDER_MOVED",
                                "vars": { "order_id": order, "why": self.why } }),
                    ),
                }
            }
            // As actix's own files do it.
            ("GET", ["rider", "map"]) => {
                let etag = self.state.map.as_ref().map(|m| m.etag.clone());
                let from: Option<usize> = req
                    .header("range")
                    .filter(|_| req.header("if-range") == etag)
                    .and_then(|r| r.strip_prefix("bytes=")?.strip_suffix('-')?.parse().ok());
                match from {
                    Some(n) if n < self.map.len() => StubResponse::text(206, &self.map[n..]),
                    Some(_) => StubResponse::text(416, ""),
                    None => StubResponse::text(200, &self.map),
                }
            }
            ("PUT", ["rider", "push"]) | ("DELETE", ["rider", "phone"]) => {
                StubResponse::text(204, "")
            }
            _ => refusal(404, "NOT_FOUND"),
        };
        answer.after_ms(self.slow.pop_front().unwrap_or(0))
    }
}

fn bearer() -> String {
    format!("Bearer {TOKEN}")
}

fn refusal(status: u16, code: &str) -> StubResponse {
    StubResponse::json(status, json!({ "error": "In English.", "code": code }))
}

/// A shop, and a folder for a phone's file.
struct World {
    shop: Arc<Mutex<Shop>>,
    stub: Stub,
    dir: PathBuf,
}

impl Drop for World {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

fn shop_with(orders: Vec<AppOrder>) -> Shop {
    Shop {
        state: AppState {
            rider_name: "Ahmed".into(),
            shop_name: "Bean".into(),
            branch_name: "October".into(),
            shop_phone: Some("201155555555".into()),
            shop_lat: Some(29.97),
            shop_lng: Some(30.94),
            currency: "EGP".into(),
            timezone: madar_time::DEFAULT_ZONE_NAME.into(),
            server_time: OffsetDateTime::now_utc(),
            methods: vec![
                method("instapay", "InstaPay", "إنستاباي", false),
                method("cash", "Cash", "كاش", true),
            ],
            orders,
            counts: vec![],
            map: None,
            newer: None,
        },
        later: Duration::ZERO,
        signal: true,
        instead: VecDeque::new(),
        slow: VecDeque::new(),
        map: String::new(),
        why: "with_rider",
    }
}

impl World {
    async fn new(orders: Vec<AppOrder>) -> World {
        let shop = Arc::new(Mutex::new(shop_with(orders)));
        let theirs = shop.clone();
        let stub = Stub::start(move |req| Some(lock(&theirs).answer(req))).await;
        World {
            shop,
            stub,
            dir: std::env::temp_dir().join(format!("tayar-{}", Uuid::new_v4())),
        }
    }

    /// Two orders that left twenty minutes ago.
    async fn two() -> World {
        let now = OffsetDateTime::now_utc();
        World::new(vec![order(1, 24_000, now, 20), order(2, 30_000, now, 20)]).await
    }

    /// The app, started on this phone. Nobody is connected yet.
    fn start(&self, lang: &str) -> Arc<Tayar> {
        let phone = Phone {
            install_id: "5b0a7a6e-1b1e-4b7e-9a55-0123456789ab".into(),
            platform: "android".into(),
            model: Some("Samsung A15".into()),
            app_version: Some("0.1.0".into()),
        };
        Tayar::open(&self.dir.to_string_lossy(), &self.stub.base, lang, phone).unwrap()
    }

    /// The app, connected.
    async fn connected(&self) -> Arc<Tayar> {
        let app = self.start("en");
        assert_eq!(app.connect(KEY.into()).await.unwrap(), TOKEN);
        app
    }

    /// The app closed and opened again, with the token out of the vault.
    fn again(&self, app: Arc<Tayar>) -> Arc<Tayar> {
        let skew = *lock(&app.skew);
        drop(app);
        let app = self.start("en");
        *lock(&app.skew) = skew;
        app.set_token(Some(TOKEN.into()));
        app
    }

    fn signal(&self, on: bool) {
        lock(&self.shop).signal = on;
    }

    /// Time goes by, for the shop and for the phone.
    fn pass(&self, app: &Tayar, time: Duration) {
        lock(&self.shop).later += time;
        let ms = time.whole_milliseconds() as i64;
        let mut skew = lock(&app.skew);
        skew.running += ms;
        skew.face += ms;
    }

    /// What was said about orders, in the order it arrived.
    fn words(&self) -> Vec<DoorInput> {
        self.stub
            .requests("/rider/orders/")
            .iter()
            .filter(|r| r.method == "PUT")
            .map(|r| serde_json::from_value(r.json()).unwrap())
            .collect()
    }

    fn asked(&self) -> usize {
        self.stub.requests("/rider/state").len()
    }

    /// Whether this is anywhere in the phone's files, deleted or not.
    fn on_disk(&self, what: &str) -> bool {
        std::fs::read_dir(&self.dir).unwrap().flatten().any(|f| {
            let bytes = std::fs::read(f.path()).unwrap();
            bytes.windows(what.len()).any(|w| w == what.as_bytes())
        })
    }
}

fn cash() -> TayarWord {
    TayarWord {
        delivered: true,
        method: Some("cash".into()),
        ..TayarWord::default()
    }
}

fn instapay(part: Option<i64>) -> TayarWord {
    TayarWord {
        delivered: true,
        method: Some("instapay".into()),
        cash_minor: part,
        reason: None,
    }
}

fn not_delivered(reason: &str) -> TayarWord {
    TayarWord {
        reason: Some(reason.into()),
        ..TayarWord::default()
    }
}

fn stop(app: &Tayar, n: u8) -> TayarStop {
    let p = app.picture();
    let same = |s: &TayarStop| s.id == id(n).to_string();
    p.stops.into_iter().find(same).unwrap()
}

fn order_id(n: u8) -> String {
    id(n).to_string()
}

// ── Connecting ──────────────────────────────────────────────────────────────

#[tokio::test]
async fn the_code_on_the_till_connects_the_phone() {
    let w = World::two().await;
    let app = w.start("ar");
    assert!(!app.picture().connected);
    let address = format!("https://order.example/rider?lang=ar#{KEY}\n");
    assert_eq!(app.connect(address).await.unwrap(), TOKEN);

    let asked = &w.stub.requests("/rider/pair")[0];
    let body = asked.json();
    assert_eq!(body["key"], KEY);
    assert_eq!(body["install_id"], "5b0a7a6e-1b1e-4b7e-9a55-0123456789ab");
    assert_eq!(
        (&body["platform"], &body["lang"]),
        (&json!("android"), &json!("ar"))
    );
    // The server reads it as this app, not as an old till.
    let client = asked.header("x-madar-client").unwrap();
    assert!(client.starts_with("rider/0.1.0 ("), "{client}");

    let p = app.picture();
    assert!(p.connected && p.online && !p.demo);
    assert_eq!(
        (p.rider.as_str(), p.shop.as_str()),
        ("Ahmed", "Bean · October")
    );
    assert_eq!(p.shop_phone.as_deref(), Some("01155555555"));
    assert_eq!(p.stops.len(), 2);
    // The vault's, and only the vault's.
    assert!(w.on_disk("Garden Street"), "the search finds what is there");
    assert!(!w.on_disk(TOKEN));
    // What comes next is asked with it.
    app.refresh().await;
    assert_eq!(
        w.stub.requests("/rider/state")[0].header("authorization"),
        Some(bearer())
    );
}

#[tokio::test]
async fn a_refused_code_says_why() {
    let w = World::two().await;
    for (answer, key, lost) in [
        (refusal(401, "RIDER_CODE_OLD"), "tayar.err.code_old", false),
        (refusal(429, "RATE_LIMITED"), "tayar.err.too_many", false),
        (refusal(418, "SOMETHING_NEW"), "tayar.err.generic", false),
        (refusal(500, "INTERNAL"), "tayar.err.no_answer", true),
        // No signal, and a Wi-Fi page in the server's place.
        (StubResponse::hangup(), "tayar.err.no_signal", true),
        (
            StubResponse::text(401, "<html>Sign in to Wi-Fi"),
            "tayar.err.no_signal",
            true,
        ),
        (
            StubResponse::text(200, "<html>Sign in to Wi-Fi"),
            "tayar.err.no_signal",
            true,
        ),
    ] {
        for lang in ["en", "ar"] {
            let app = w.start(lang);
            let again = StubResponse {
                headers: vec![],
                body: answer.body.clone(),
                ..answer
            };
            lock(&w.shop).instead.push_back(again);
            let no = app.connect(KEY.into()).await.unwrap_err();
            assert_eq!(no.words, i18n::tr(lang, key), "{lang}");
            assert_ne!(no.words, key);
            assert_eq!(no.lost, lost, "{key}");
            assert!(!app.picture().connected);
        }
    }
    // Something else was scanned: nobody is asked.
    let before = w.stub.requests("/rider/pair").len();
    let app = w.start("en");
    for other in [
        "",
        "5449000000996",
        "https://wa.me/201001234567",
        "https://x.example/#a b",
    ] {
        let no = app.connect(other.into()).await.unwrap_err();
        assert_eq!(no.words, i18n::tr("en", "tayar.err.not_a_code"), "{other}");
    }
    assert_eq!(w.stub.requests("/rider/pair").len(), before);
}

#[tokio::test]
async fn a_phone_with_no_vault_is_nobodys_but_forgets_nothing() {
    let w = World::two().await;
    let app = w.again(w.connected().await);
    assert_eq!(app.picture().stops.len(), 2);
    // The vault could not be read this once.
    app.set_token(None);
    let p = app.picture();
    assert!(!p.connected && p.stops.is_empty() && p.ended.is_none());
    assert!(!app.refresh().await, "nobody to ask for");
    app.set_token(Some(TOKEN.into()));
    assert_eq!(app.picture().stops.len(), 2);
}

// ── A word at the door ──────────────────────────────────────────────────────

#[tokio::test]
async fn the_list_and_a_word_need_no_signal() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), instapay(Some(14_000))).unwrap();
    assert!(app.refresh().await, "it says that there is no signal");
    let p = app.picture();
    assert!(!p.online && p.connected);
    assert_eq!(p.unsent, 1);
    let word = stop(&app, 1).word.unwrap();
    assert!(word.delivered && !word.sent);
    assert_eq!(word.method_label.as_deref(), Some("InstaPay"));
    assert_eq!(word.cash_minor, Some(14_000));

    // Android closed the app in the lift.
    let app = w.again(app);
    let p = app.picture();
    assert_eq!((p.stops.len(), p.unsent), (2, 1));
    assert_eq!(stop(&app, 1).state, TayarStopState::Delivered);
    assert!(stop(&app, 1).address.unwrap().contains("Garden Street"));

    // Seven minutes later there is signal.
    w.pass(&app, min(7));
    w.signal(true);
    let tried = w.words().len();
    assert!(app.refresh().await);
    let words = w.words();
    assert_eq!(words.len(), tried + 1, "once, and the others were lost");
    let sent = words.last().unwrap();
    assert_eq!(
        sent.out_at,
        lock(&w.shop).order(1).out_at,
        "the trip, to the microsecond"
    );
    let word = sent.word.clone().unwrap();
    assert_eq!(word.outcome, "delivered");
    assert_eq!(
        (word.method.as_deref(), word.cash),
        (Some("instapay"), Some(14_000))
    );
    let ago = sent.ago_ms - 7 * 60_000;
    assert!(
        (0..10_000).contains(&ago),
        "seven minutes ago, not now: {ago}"
    );
    let p = app.picture();
    assert!(p.online && p.unsent == 0);
    assert!(stop(&app, 1).word.unwrap().sent);
    let rows = app.store.kv_list_prefix(K_WORD).unwrap();
    assert!(rows.is_empty(), "nothing waits in the file either");
}

#[tokio::test]
async fn a_word_whose_answer_was_lost_is_sent_again() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    // The server took it, and the answer never came.
    {
        let mut shop = lock(&w.shop);
        let taken = DoorWord {
            outcome: "delivered".into(),
            method: Some("cash".into()),
            cash: None,
            reason: None,
        };
        let at = shop.now();
        let o = shop.order(1);
        (o.door, o.door_at, o.door_n) = (Some(taken), Some(at), 1);
        shop.instead.push_back(StubResponse::hangup());
    }
    app.flush().await;
    assert_eq!(app.picture().unsent, 1, "nobody knows, so it waits");
    app.flush().await;
    let words = w.words();
    assert_eq!(words.len(), 2);
    assert_eq!(words[0].word, words[1].word);
    assert_eq!((words[0].n, words[1].n), (1, 1), "it is the same word");
    assert!(
        words[1].ago_ms >= words[0].ago_ms,
        "the same tap, longer ago"
    );
    assert_eq!(app.picture().unsent, 0);
    assert_eq!(w.asked(), 0, "the answer to a word is the list");
}

/// The shop tells a late request from a new word by its number: it only grows,
/// over a word that never went, one taken back, and the app closed in between.
#[tokio::test]
async fn every_word_about_a_trip_has_a_higher_number() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    app.unsay(&order_id(1)).unwrap();
    let app = w.again(app);
    app.say(&order_id(1), cash()).unwrap();
    w.signal(true);
    app.flush().await;
    assert_eq!(w.words().last().unwrap().n, 3);
    // Now the shop has it, and nothing waits here.
    app.unsay(&order_id(1)).unwrap();
    app.flush().await;
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    let numbers: Vec<i64> = w.words().iter().map(|d| d.n).collect();
    assert_eq!(numbers.last_chunk(), Some(&[3, 4, 5]), "{numbers:?}");
    assert_eq!(app.picture().unsent, 0);
}

#[tokio::test]
async fn a_tap_during_a_pass_goes_after_it_and_once() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    lock(&w.shop).slow.push_back(SLOW);
    let first = tokio::spawn({
        let app = app.clone();
        async move { app.flush().await }
    });
    until(|| w.words().len() == 1).await;
    // Wrong button. The app sends each tap at once.
    app.say(&order_id(1), not_delivered("refused")).unwrap();
    let second = tokio::spawn({
        let app = app.clone();
        async move { app.flush().await }
    });
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(
        w.words().len(),
        1,
        "two words about one order are never on their way together"
    );
    first.await.unwrap();
    second.await.unwrap();
    app.flush().await;

    let said: Vec<String> = w
        .words()
        .into_iter()
        .map(|d| d.word.unwrap().outcome)
        .collect();
    assert_eq!(said, ["delivered", "not_delivered"]);
    assert_eq!(stop(&app, 1).state, TayarStopState::NotDelivered);
    assert_eq!(app.picture().unsent, 0);
    let theirs = lock(&w.shop).order(1).door.clone().unwrap();
    assert_eq!(theirs.reason.as_deref(), Some("refused"));
}

/// The answer to a word comes after a list that was read later. The word stays
/// over the list until an answer that has it is the one on the screen.
#[tokio::test]
async fn a_word_is_done_with_only_when_the_list_has_it() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    lock(&w.shop).slow.push_back(SLOW);
    let slow = tokio::spawn({
        let app = app.clone();
        async move { app.flush().await }
    });
    until(|| w.words().len() == 1).await;
    // A list from a server that reads a copy a moment behind.
    let mut behind = lock(&w.shop).state.clone();
    behind.server_time = lock(&w.shop).now();
    behind.orders[0].door = None;
    let turn = lock(&app.held).turn;
    assert!(app.keep(turn, behind, None));
    // Asked again after the late answer: the server says a moment behind still.
    lock(&w.shop).instead.push_back(refusal(503, "BUSY"));
    slow.await.unwrap();
    assert_eq!(stop(&app, 1).state, TayarStopState::Delivered);
    assert_eq!(app.picture().unsent, 1, "not in the list, so not done with");
    app.flush().await;
    assert_eq!(app.picture().unsent, 0);
    assert_eq!(stop(&app, 1).state, TayarStopState::Delivered);
    assert_eq!(w.words()[0].word, w.words()[1].word);
}

#[tokio::test]
async fn a_word_can_be_changed_and_taken_back() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    let first = stop(&app, 1).word.unwrap();
    // The same again is the same tap.
    app.say(&order_id(1), cash()).unwrap();
    assert_eq!(app.picture().unsent, 0);
    assert_eq!(stop(&app, 1).word.unwrap(), first);

    app.unsay(&order_id(1)).unwrap();
    let back = stop(&app, 1);
    assert_eq!((back.state, back.word), (TayarStopState::ToDo, None));
    app.flush().await;
    assert_eq!(w.words().last().unwrap().word, None, "null takes it back");
    assert_eq!(lock(&w.shop).order(1).door, None);
    // Nothing was said: nothing to take back.
    app.unsay(&order_id(1)).unwrap();
    assert_eq!(app.picture().unsent, 0);
}

#[tokio::test]
async fn a_word_about_a_trip_that_is_over_is_dropped() {
    let w = World::two().await;
    let app = w.connected().await;
    let next = |app: &Tayar| {
        app.say(&order_id(1), cash()).unwrap();
        app.say(&order_id(2), cash()).unwrap();
    };

    // Another rider has the first one now, and the shop cancelled the second.
    next(&app);
    {
        let mut shop = lock(&w.shop);
        shop.state.orders.retain(|o| o.stop.order_id != id(1));
        shop.order(2).stop.cancelled = true;
        shop.order(2).stop.customer = None;
    }
    assert!(app.refresh().await);
    assert_eq!(w.words().len(), 2, "each was refused for good");
    assert_eq!(w.asked(), 1, "and the list asked for");
    let p = app.picture();
    assert_eq!((p.stops.len(), p.unsent), (0, 0));
    assert_eq!(p.notices.len(), 2, "the cash they took for each is said");
    app.refresh().await;
    assert_eq!(w.words().len(), 2, "never again");

    // It came back and left again while the phone had no signal: the word was
    // about the first trip.
    let app = w.again(app);
    {
        let mut shop = lock(&w.shop);
        let now = shop.now();
        shop.state.orders = vec![order(1, 24_000, now, 20)];
    }
    app.refresh().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    w.signal(true);
    {
        let mut shop = lock(&w.shop);
        shop.order(1).out_at += min(15);
        shop.instead.push_back(refusal(503, "BUSY"));
    }
    let tried = w.words().len();
    app.refresh().await;
    assert_eq!(w.words().len(), tried + 1);
    assert_eq!(
        stop(&app, 1).state,
        TayarStopState::ToDo,
        "a new trip, nothing said"
    );
    assert_eq!(app.picture().unsent, 0);
}

/// The rider has the money and the shop has let the order go: no list asks for
/// it, so the app says it until they stand before the cashier.
#[tokio::test]
async fn cash_for_an_order_the_shop_let_go_is_not_forgotten() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(2), instapay(Some(14_000))).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        shop.order(1).stop.cancelled = true;
        shop.order(1).stop.customer = None;
        shop.state.orders.retain(|o| o.stop.order_id != id(2));
    }
    w.signal(true);
    app.refresh().await;
    let told = [
        "You took EGP 240.00 for D1, and the shop cancelled it. Give it to the cashier.",
        "You took EGP 140.00 for D2, and it is not on your list any more. Give it to the cashier.",
    ];
    let p = app.picture();
    assert_eq!((p.notices.len(), p.unsent), (2, 0));
    assert_eq!(p.notices, told);
    // It is at the customer's: nothing asks for the bag.
    assert!(p.stops.is_empty() && p.bring.is_empty());
    let app = w.again(app);
    assert_eq!(app.picture().notices, told, "and after the app was closed");
    w.pass(&app, min(5));
    count_at(&w, Duration::ZERO);
    app.refresh().await;
    assert!(app.picture().notices.is_empty());
    let rows = app.store.kv_list_prefix(K_TOOK).unwrap();
    assert!(rows.is_empty());
}

/// The word was kept through a dead spot, and the order was sold meanwhile: the
/// cashier has its money. Whether its count is still on the list says nothing:
/// the next day it is not, and a till that charges one order by itself takes no
/// count.
#[tokio::test]
async fn cash_for_an_order_that_was_sold_is_not_asked_for_again() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(2), cash()).unwrap();
    app.flush().await;
    w.pass(&app, Duration::hours(13));
    let gone = |why| {
        let mut shop = lock(&w.shop);
        shop.state.orders.clear();
        shop.why = why;
        shop.signal = true;
    };
    gone("finished");
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.stops.len(), p.unsent, p.notices.len()), (0, 0, 0));

    // The answer to the first word is a list without the second order, which
    // the cashier has counted: its own answer is waited for.
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    w.pass(&app, min(1));
    app.say(&order_id(2), cash()).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        shop.state.orders.truncate(1);
        shop.why = "finished";
        shop.signal = true;
    }
    let tried = w.words().len();
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.stops.len(), p.unsent, p.notices.len()), (1, 0, 0));
    assert_eq!(w.words().len(), tried + 2, "both were sent");

    // Cancelled, and off the list since they left again: that cash is theirs to
    // bring.
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        shop.state.orders.remove(0);
        shop.why = "cancelled";
        shop.signal = true;
    }
    app.refresh().await;
    assert_eq!(
        app.picture().notices,
        ["You took EGP 240.00 for D1, and the shop cancelled it. Give it to the cashier."]
    );
}

/// The list came without the order, and the word about it has no answer yet.
#[tokio::test]
async fn cash_is_said_while_the_word_about_it_waits() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(2), cash()).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        shop.state.orders.truncate(1);
        shop.why = "finished";
        shop.signal = true;
        shop.instead.push_back(refusal(503, "BUSY"));
    }
    app.refresh().await;
    let p = app.picture();
    assert_eq!(
        (p.notices, p.unsent),
        (
            vec!["You took EGP 300.00 for D2. The shop does not know yet.".to_string()],
            1
        )
    );
    app.refresh().await;
    let p = app.picture();
    assert_eq!(
        (p.notices.len(), p.unsent),
        (0, 0),
        "sold: the cashier has it"
    );
}

/// The cashier gave the order to somebody else by mistake, and back.
#[tokio::test]
async fn a_notice_ends_when_the_order_is_theirs_again() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    let first = lock(&w.shop).state.orders.remove(0);
    w.signal(true);
    app.refresh().await;
    assert_eq!(app.picture().notices.len(), 1);
    lock(&w.shop).state.orders.insert(0, first);
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.stops.len(), p.notices.len()), (2, 0));
    assert!(app.store.kv_list_prefix(K_TOOK).unwrap().is_empty());
}

/// A page opened by a push asks third, after the push itself and the app coming
/// to the front. It must not be told "done" before there is an answer.
#[tokio::test]
async fn whoever_asks_third_waits_for_the_answer() {
    let w = World::new(vec![]).await;
    let app = w.connected().await;
    {
        let mut shop = lock(&w.shop);
        let now = shop.now();
        shop.state.orders = vec![order(1, 24_000, now, 0)];
        shop.slow.extend([300, 300]);
    }
    let asks = [app.clone(), app.clone(), app.clone()].map(|a| {
        tokio::spawn(async move {
            a.refresh().await;
            a.picture().stops.len()
        })
    });
    for ask in asks {
        assert_eq!(ask.await.unwrap(), 1, "the order is there when it returns");
    }
    assert!(w.asked() <= 2, "and it did not ask by itself");
}

/// Every evening ends with orders leaving the list. That alone is no news.
#[tokio::test]
async fn an_order_that_was_counted_leaves_no_notice() {
    // The cashier counted while the phone had no signal, words and all.
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(2), cash()).unwrap();
    app.flush().await;
    w.pass(&app, min(10));
    count_at(&w, Duration::ZERO);
    w.signal(true);
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.stops.len(), p.unsent, p.notices.len()), (0, 0, 0));

    // The shop had the word, and an old till charged the order by itself.
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    lock(&w.shop).state.orders.remove(0);
    app.refresh().await;
    assert!(app.picture().notices.is_empty());
}

#[tokio::test]
async fn cash_taken_and_then_cancelled_or_paid_to_the_shop_is_said() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(2), cash()).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        let first = shop.order(1);
        (first.stop.cancelled, first.stop.customer, first.door) = (true, None, None);
        let second = shop.order(2);
        (second.prepaid, second.stop.collect) = (Some("instapay".into()), 0);
    }
    app.refresh().await;
    assert_eq!(
        app.picture().notices,
        [
            "You took EGP 300.00 for D2, and the shop says it was already paid. Tell the cashier.",
            "You took EGP 240.00 for D1, and the shop cancelled it. Give it to the cashier.",
        ]
    );
}

/// Handed over with nothing to take, and cancelled all the same: the bag is not
/// asked for, and the cashier hears of it. One that was not handed over is.
#[tokio::test]
async fn a_cancelled_bag_is_asked_for_only_when_the_rider_still_has_it() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), instapay(None)).unwrap();
    app.say(&order_id(2), not_delivered("refused")).unwrap();
    app.flush().await;
    {
        let mut shop = lock(&w.shop);
        for n in [1, 2] {
            let o = shop.order(n);
            (o.stop.cancelled, o.stop.customer, o.door) = (true, None, None);
        }
    }
    app.refresh().await;
    let p = app.picture();
    assert_eq!(
        p.notices,
        ["You delivered D1, and the shop cancelled it. Tell the cashier."]
    );
    let left: Vec<_> = p.stops.iter().map(|s| (&*s.number, s.state)).collect();
    assert_eq!(left, [("D2", TayarStopState::Cancelled)]);
    let bring: Vec<_> = p.bring.iter().map(|b| (&*b.number, b.kind)).collect();
    assert_eq!(bring, [("D2", TayarBringKind::Bag)]);
}

/// The cashier counted everything, `ago` before the shop's now.
fn count_at(w: &World, ago: Duration) {
    let mut shop = lock(&w.shop);
    let at = shop.now() - ago;
    shop.state.orders.clear();
    shop.why = "finished";
    shop.state.counts.insert(
        0,
        AppCount {
            id: Uuid::new_v4(),
            at,
            by: "Mona".into(),
            orders: 2,
            cash_expected: 54_000,
            cash_counted: 54_000,
            short: None,
        },
    );
}

#[tokio::test]
async fn trouble_at_the_server_drops_no_word() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(2), cash()).unwrap();
    for status in [500, 502, 503, 429, 403] {
        lock(&w.shop).instead.push_back(refusal(status, "TROUBLE"));
        lock(&w.shop).instead.push_back(refusal(status, "TROUBLE"));
        app.flush().await;
        assert_eq!(app.picture().unsent, 2, "{status}");
    }
    app.flush().await;
    assert_eq!(app.picture().unsent, 0);

    // One the server cannot read is never going to go: the method was switched
    // off a moment ago. The list says so, and it is asked again.
    app.say(&order_id(1), instapay(None)).unwrap();
    lock(&w.shop)
        .instead
        .push_back(refusal(422, "UNKNOWN_METHOD"));
    let asked = w.asked();
    app.flush().await;
    assert_eq!(app.picture().unsent, 0);
    assert_eq!(w.asked(), asked + 1);
    let word = stop(&app, 1).word.unwrap();
    assert_eq!(word.method.as_deref(), Some("cash"), "what the shop has");
}

#[tokio::test]
async fn what_cannot_be_said_is_refused_here() {
    let w = World::two().await;
    {
        let mut shop = lock(&w.shop);
        let now = shop.now();
        let mut paid = order(3, 20_000, now, 5);
        (paid.prepaid, paid.stop.collect) = (Some("instapay".into()), 0);
        let mut off = order(4, 20_000, now, 5);
        off.stop.cancelled = true;
        shop.state.orders.extend([paid, off]);
    }
    let app = w.connected().await;
    let no = |n: u8, word: TayarWord| app.say(&order_id(n), word).unwrap_err().words;
    let tr = |key: &str| i18n::tr("en", key);
    let mut cheque = cash();
    cheque.method = Some("cheque".into());
    assert_eq!(no(1, cheque), tr("tayar.err.how_paid"));
    let mut silent = cash();
    silent.method = None;
    assert_eq!(no(1, silent), tr("tayar.err.how_paid"));
    for part in [0, 24_000, 30_000, -5] {
        assert_eq!(
            no(1, instapay(Some(part))),
            "Type more than 0 and less than EGP 240.00."
        );
        assert_eq!(app.rest_label(&order_id(1), part), None);
    }
    assert_eq!(
        app.rest_label(&order_id(1), 14_000).as_deref(),
        Some("EGP 100.00")
    );
    assert_eq!(no(4, cash()), tr("tayar.err.cancelled"));
    assert_eq!(no(9, cash()), tr("tayar.err.gone"));
    assert_eq!(
        app.unsay("not an id").unwrap_err().words,
        tr("tayar.err.gone")
    );
    assert_eq!(app.picture().unsent, 0);

    // Paid before it left: no method goes with it, whatever a screen passes.
    app.say(&order_id(3), cash()).unwrap();
    // Cash beside cash is no part.
    let mut whole = cash();
    whole.cash_minor = Some(100);
    app.say(&order_id(1), whole).unwrap();
    app.say(&order_id(2), not_delivered("eaten")).unwrap();
    app.flush().await;
    let theirs = |n: u8| lock(&w.shop).order(n).door.clone().unwrap();
    assert_eq!((theirs(3).method, theirs(3).cash), (None, None));
    assert_eq!(
        (theirs(1).method.as_deref(), theirs(1).cash),
        (Some("cash"), None)
    );
    assert_eq!(theirs(2).reason.as_deref(), Some("other"));
}

// ── Answers ─────────────────────────────────────────────────────────────────

/// The list was asked for, and the rider taps before it comes: the answer to
/// the tap is newer, and the list that knows nothing of it comes last.
#[tokio::test]
async fn an_older_answer_never_replaces_a_newer_one() {
    let w = World::two().await;
    let app = w.connected().await;
    lock(&w.shop).slow.push_back(SLOW);
    let slow = tokio::spawn({
        let app = app.clone();
        async move { app.refresh().await }
    });
    until(|| w.asked() == 1).await;
    app.say(&order_id(1), cash()).unwrap();
    app.flush().await;
    let said = |app: &Tayar| {
        let s = stop(app, 1);
        (s.state, s.word.unwrap().sent)
    };
    assert_eq!(said(&app), (TayarStopState::Delivered, true));
    slow.await.unwrap();
    assert_eq!(said(&app), (TayarStopState::Delivered, true));
    assert!(app.picture().online);

    // The server's own clock was set back an hour: that is no late answer.
    {
        let mut shop = lock(&w.shop);
        shop.later -= min(60);
        shop.state.orders.truncate(1);
    }
    app.refresh().await;
    assert_eq!(app.picture().stops.len(), 1);
}

#[tokio::test]
async fn an_answer_to_the_last_rider_reaches_nobody() {
    let w = World::two().await;
    let app = w.connected().await;
    lock(&w.shop).slow.push_back(SLOW);
    let slow = tokio::spawn({
        let app = app.clone();
        async move { app.refresh().await }
    });
    until(|| w.asked() == 1).await;
    app.leave().await;
    slow.await.unwrap();
    let p = app.picture();
    assert!(!p.connected && p.stops.is_empty());
    assert!(!w.on_disk("Garden Street"));
    // Nor does the shop's "you are out" to the old token end a new connection.
    lock(&w.shop)
        .instead
        .push_back(refusal(401, "RIDER_SIGNED_OUT").after_ms(SLOW));
    app.set_token(Some(TOKEN.into()));
    let old = tokio::spawn({
        let app = app.clone();
        async move { app.refresh().await }
    });
    until(|| w.asked() == 2).await;
    app.connect(KEY.into()).await.unwrap();
    old.await.unwrap();
    assert!(app.picture().connected);
    assert_eq!(app.picture().stops.len(), 2);
}

/// The shop is closed on Madar for a night, or somebody changed its plan by
/// mistake. The phone keeps the evening and what was said, and goes on after.
#[tokio::test]
async fn a_shop_that_is_off_takes_nothing_from_the_phone() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    for _ in 0..2 {
        lock(&w.shop)
            .instead
            .push_back(refusal(403, "RIDER_APP_OFF"));
    }
    app.refresh().await;
    let p = app.picture();
    assert!(p.connected && !p.online);
    assert_eq!((p.stops.len(), p.unsent), (2, 1));
    let off = "Tayar is off for this shop now. Ask the cashier. This is the list as of ";
    assert!(p.note.unwrap().starts_with(off));
    app.refresh().await;
    let p = app.picture();
    assert_eq!((p.online, p.unsent, p.note), (true, 0, None));
}

/// The line over the list says what is wrong, not only that something is.
#[tokio::test]
async fn an_old_list_says_so_and_why() {
    let w = World::two().await;
    let app = w.connected().await;
    let note = |app: &Tayar| app.picture().note.unwrap_or_default();
    assert_eq!(note(&app), "");
    w.signal(false);
    app.refresh().await;
    assert!(note(&app).starts_with("No signal. This is the list as of "));
    w.signal(true);
    lock(&w.shop).instead.push_back(refusal(503, "BUSY"));
    app.refresh().await;
    assert!(note(&app).starts_with("Madar is not answering. This is"));
    app.refresh().await;
    assert_eq!(note(&app), "");

    // Opened again in a dead spot: the ask takes its time to fail, and an hour
    // old list must not look like a new one meanwhile.
    let app = w.again(app);
    w.pass(&app, min(60));
    lock(&app.held).asking = Some(app.clocks().running);
    assert_eq!(note(&app), "", "an answer is usually here at once");
    let mut skew = lock(&app.skew);
    skew.running += SLOW_ASK;
    skew.face += SLOW_ASK;
    drop(skew);
    assert!(note(&app).starts_with("This is the list as of "));
}

/// A phone with no room left keeps nothing. The word still goes, as long as the
/// app is open, and the rider is told to leave it open.
#[tokio::test]
async fn a_full_phone_says_so_until_the_word_went() {
    let w = World::two().await;
    let app = w.connected().await;
    let full = |yes: bool| {
        let set = |c: &rusqlite::Connection| Ok(c.pragma_update(None, "query_only", yes)?);
        app.store.with_conn(set).unwrap();
    };
    full(true);
    app.say(&order_id(1), cash()).unwrap();
    assert_eq!(app.picture().note, Some(i18n::tr("en", "tayar.list.full")));
    app.flush().await;
    let p = app.picture();
    assert_eq!((p.unsent, p.note), (0, None));
    full(false);
}

#[tokio::test]
async fn leaving_with_no_signal_says_that_the_shop_does_not_know() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.leave().await;
    assert_eq!(app.picture().ended, Some(i18n::tr("en", "tayar.untold")));
    w.signal(true);
    app.connect(KEY.into()).await.unwrap();
    app.leave().await;
    assert_eq!(app.picture().ended, None, "the shop heard it");
}

#[tokio::test]
async fn a_disconnected_phone_forgets_everything() {
    let w = World::two().await;
    let app = w.connected().await;
    app.set_lang("ar");
    w.signal(false);
    app.say(&order_id(1), not_delivered("no_answer")).unwrap();
    app.flush().await;
    w.signal(true);
    for secret in [
        "Garden Street",
        MOBILE,
        "Customer 1",
        "tayar:word",
        "no_answer",
    ] {
        assert!(w.on_disk(secret), "{secret} is kept while he carries it");
    }
    // The till disconnected it: the first call that hears of it ends it.
    lock(&w.shop)
        .instead
        .push_back(refusal(401, "RIDER_SIGNED_OUT"));
    assert!(app.flush().await);
    let gone = |app: &Tayar| {
        let p = app.picture();
        assert!(!p.connected && p.stops.is_empty() && p.unsent == 0);
        assert_eq!(p.ended, Some(i18n::tr("ar", "tayar.ended")));
        for secret in ["Garden Street", MOBILE, "Customer 1", "no_answer", "Ahmed"] {
            assert!(!w.on_disk(secret), "{secret} is still in the file");
        }
    };
    gone(&app);
    assert!(!app.refresh().await, "and it asks no more");
    assert_eq!(w.asked(), 0);
    // It still says why when it is opened tomorrow, in the rider's language.
    drop(app);
    let app = w.start("en");
    app.set_token(None);
    gone(&app);
    app.connect(KEY.into()).await.unwrap();
    app.leave().await;
    assert_eq!(app.picture().ended, None, "he left by himself");
}

#[tokio::test]
async fn a_wifi_page_signs_nobody_out() {
    let w = World::two().await;
    let app = w.connected().await;
    for page in [
        StubResponse::text(401, "<html>Sign in to Wi-Fi"),
        StubResponse::text(200, "<html>Sign in to Wi-Fi"),
        // Ours, but about something else.
        refusal(401, "TOKEN_EXPIRED"),
    ] {
        lock(&w.shop).instead.push_back(page);
        app.refresh().await;
        let p = app.picture();
        assert!(p.connected && !p.online);
        assert_eq!(p.stops.len(), 2);
        app.refresh().await;
        assert!(app.picture().online);
    }
}

#[tokio::test]
async fn a_day_without_an_answer_hides_the_customers() {
    let w = World::two().await;
    let app = w.connected().await;
    w.signal(false);
    app.say(&order_id(2), cash()).unwrap();
    w.pass(&app, Duration::hours(23));
    app.refresh().await;
    assert!(stop(&app, 1).phone.is_some());
    w.pass(&app, min(61));
    let s = stop(&app, 1);
    assert_eq!(
        (s.name, s.phone, s.address, s.landmark),
        (None, None, None, None)
    );
    // The order, its money and what was said are not a customer's.
    assert_eq!((s.number.as_str(), s.collect_minor), ("D1", 24_000));
    assert_eq!(app.picture().unsent, 1);
    assert!(!w.on_disk("Garden Street") && !w.on_disk(MOBILE));
    // The app was closed all that time: the same when it opens.
    let app = w.again(app);
    assert_eq!(stop(&app, 1).name, None);
    w.signal(true);
    app.refresh().await;
    assert!(stop(&app, 1).name.is_some(), "the shop still has them");
}

#[tokio::test]
async fn an_order_that_is_done_takes_its_customer_along() {
    let w = World::two().await;
    let app = w.connected().await;
    lock(&w.shop).state.orders.remove(0);
    app.refresh().await;
    assert!(!w.on_disk("1 Garden Street"));
    assert!(w.on_disk("2 Garden Street"));
}

/// A server newer than the app: a reason, an outcome and a field it does not
/// know take nothing off the screen but their own words.
#[tokio::test]
async fn a_new_word_of_the_servers_does_not_empty_the_phone() {
    let w = World::two().await;
    let app = w.connected().await;
    let mut answer = {
        let mut shop = lock(&w.shop);
        shop.state.server_time = shop.now();
        json!(shop.state)
    };
    answer["counts"] = json!([{
        "id": id(9), "at": answer["server_time"], "by": "Mona", "orders": 1,
        "cash_expected": 10_000, "cash_counted": 9_900, "short": "customer_paid_less",
    }]);
    answer["orders"][0]["door"] = json!({ "outcome": "left_with_the_guard" });
    answer["something_new"] = json!({ "a": 1 });
    lock(&w.shop)
        .instead
        .push_back(StubResponse::json(200, answer));
    app.refresh().await;
    let p = app.picture();
    assert!(p.online);
    assert_eq!(p.stops.len(), 2);
    assert_eq!(stop(&app, 1).state, TayarStopState::ToDo);
    assert_eq!(p.counts[0].title, "Mona took EGP 99.00");
    assert_eq!(p.counts[0].short, None);
}

#[tokio::test]
async fn a_file_that_cannot_be_read_does_not_keep_the_app_shut() {
    let w = World::two().await;
    drop(w.connected().await);
    let file = w.dir.join(FILE);
    std::fs::write(&file, b"this is not a database at all, only some text").unwrap();
    let app = w.again(w.start("en"));
    assert!(app.picture().connected && app.picture().stops.is_empty());
    app.refresh().await;
    assert_eq!(app.picture().stops.len(), 2);
}

/// A finished data bundle: connected, and nothing passes. The app asks every 15
/// seconds, and each ask waits longer than that.
#[tokio::test]
async fn asks_do_not_pile_up_on_a_dead_link() {
    let w = World::two().await;
    let app = w.connected().await;
    lock(&w.shop).slow.push_back(SLOW);
    let many: Vec<_> = (0..12)
        .map(|_| {
            let app = app.clone();
            tokio::spawn(async move { app.refresh().await })
        })
        .collect();
    until(|| w.asked() == 1).await;
    // Sent meanwhile: the one that waits still finds it.
    {
        let mut shop = lock(&w.shop);
        let now = shop.now();
        shop.state.orders.push(order(3, 9_000, now, 0));
    }
    for one in many {
        one.await.unwrap();
    }
    assert_eq!(w.asked(), 2);
    assert_eq!(app.picture().stops.len(), 3);
    app.refresh().await;
    assert_eq!(w.asked(), 3, "and it goes on");
}

// ── The clocks ──────────────────────────────────────────────────────────────

/// The phone's face is an hour wrong, and somebody sets it on the way. What the
/// screens say and what the server is told stay right.
#[tokio::test]
async fn the_phones_clock_may_be_wrong() {
    let label = |at: OffsetDateTime| {
        let local = madar_time::local_datetime(madar_time::DEFAULT_ZONE, at);
        display::format_stamp(local, local, "en")
    };
    let hour = 3_600_000;
    for wrong in [hour, -hour] {
        let w = World::two().await;
        w.signal(false);
        let app = w.start("en");
        lock(&app.skew).face = wrong;
        w.signal(true);
        app.connect(KEY.into()).await.unwrap();
        w.signal(false);
        w.pass(&app, min(5));
        app.say(&order_id(1), cash()).unwrap();
        let tapped = lock(&w.shop).now();
        let near = |said: &str| {
            // The minute may turn between the two readings.
            [tapped, tapped - Duration::seconds(5)]
                .iter()
                .any(|t| said.contains(&label(*t)))
        };
        let said = stop(&app, 1).word.unwrap().at;
        assert!(near(&said), "{said}, not {}", label(tapped));

        // He sets the clock right while the app is open.
        lock(&app.skew).face = 5 * 60_000;
        w.pass(&app, min(4));
        w.signal(true);
        app.flush().await;
        let ago = w.words().last().unwrap().ago_ms - 4 * 60_000;
        assert!(
            (0..10_000).contains(&ago),
            "{wrong}: four minutes, and {ago} ms"
        );
    }
}

#[tokio::test]
async fn a_tap_keeps_its_time_when_the_phone_was_switched_off() {
    // Off for ten minutes, on a phone that had been on for a week (its running
    // clock starts again), and on one switched on just before the shift (it has
    // since run for longer than it had at the tap).
    for (up_before, up_now) in [(7 * 24 * 60, 2), (1, 12)] {
        let w = World::two().await;
        let app = w.start("en");
        // The face is two hours fast all along.
        let fast = 2 * 3_600_000;
        let set = |app: &Tayar, up: i64, later: i64| {
            let phone = crate::dawam::boot_ms();
            *lock(&app.skew) = Clocks {
                running: up * 60_000 - phone,
                face: fast + later * 60_000,
            };
        };
        set(&app, up_before, 0);
        app.connect(KEY.into()).await.unwrap();
        w.signal(false);
        app.say(&order_id(1), cash()).unwrap();
        let app = w.again(app);
        set(&app, up_now, 30);
        lock(&w.shop).later += min(30);
        w.signal(true);
        app.flush().await;
        let ago = w.words().last().unwrap().ago_ms - 30 * 60_000;
        assert!(
            (-10_000..10_000).contains(&ago),
            "half an hour, and {ago} ms"
        );
    }
}

// ── The picture ─────────────────────────────────────────────────────────────

/// The worked case of the count: what he says at the door against what the
/// customer said, one just left and one with no word.
#[tokio::test]
async fn what_to_bring_in_a_mixed_evening() {
    let now = OffsetDateTime::now_utc();
    let mut by_transfer = order(2, 30_000, now, 40);
    by_transfer.said = Some("instapay".into());
    let mut paid = order(6, 50_000, now, 40);
    (paid.prepaid, paid.stop.collect) = (Some("instapay".into()), 0);
    let mut off = order(7, 70_000, now, 40);
    off.stop.cancelled = true;
    let w = World::new(vec![
        off,
        order(1, 24_000, now, 40),
        by_transfer,
        order(3, 24_000, now, 40),
        order(5, 24_000, now, 30),
        order(4, 24_000, now, 4),
        paid,
    ])
    .await;
    let app = w.connected().await;
    // Before a word nothing is in the rider's pocket. The transfer and the one
    // that is paid bring no cash at all.
    let p = app.picture();
    assert_eq!((p.bring_minor, p.still_minor), (0, 4 * 24_000));
    app.say(&order_id(1), instapay(Some(14_000))).unwrap();
    app.say(&order_id(2), cash()).unwrap();
    app.say(&order_id(3), not_delivered("no_answer")).unwrap();
    app.say(&order_id(4), cash()).unwrap();
    app.say(
        &order_id(6),
        TayarWord {
            delivered: true,
            ..TayarWord::default()
        },
    )
    .unwrap();

    let check = |app: &Tayar| {
        let p = app.picture();
        // D5 is still in the bag, as the till's own count has it.
        assert_eq!(p.bring_minor, 14_000 + 30_000 + 24_000);
        assert_eq!(p.bring_label, "EGP 680.00");
        assert_eq!(p.still_label, "EGP 240.00");
        assert_eq!(p.done_today, 4);
        let lines: Vec<(&str, TayarBringKind, &str, &str)> = p
            .bring
            .iter()
            .map(|l| {
                (
                    l.number.as_str(),
                    l.kind,
                    l.what.as_str(),
                    l.amount_label.as_str(),
                )
            })
            .collect();
        use TayarBringKind::{Bag, Cash, NotCash, StillOut};
        assert_eq!(
            lines,
            [
                ("D7", Bag, "Cancelled", ""),
                ("D5", StillOut, "Cash", "EGP 240.00"),
                ("D1", Cash, "Cash, the rest by InstaPay", "EGP 140.00"),
                ("D2", Cash, "Cash", "EGP 300.00"),
                ("D3", Bag, "No answer", ""),
                ("D4", Cash, "Cash", "EGP 240.00"),
                ("D6", NotCash, "Paid before it left", "EGP 500.00"),
            ]
        );
    };
    check(&app);
    // The same once the shop has the words.
    app.flush().await;
    assert_eq!(app.picture().unsent, 0);
    check(&app);
}

#[tokio::test]
async fn the_list_is_in_the_order_things_are_done() {
    let now = OffsetDateTime::now_utc();
    let mut off = order(9, 10_000, now, 5);
    off.stop.cancelled = true;
    let w = World::new(vec![
        off,
        order(1, 10_000, now, 30),
        order(2, 10_000, now, 30),
        order(3, 10_000, now, 20),
        order(4, 10_000, now, 10),
    ])
    .await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.say(&order_id(3), not_delivered("refused")).unwrap();
    let p = app.picture();
    let list: Vec<(&str, TayarStopState)> = p
        .stops
        .iter()
        .map(|s| (s.number.as_str(), s.state))
        .collect();
    use TayarStopState::{Cancelled, Delivered, NotDelivered, ToDo};
    assert_eq!(
        list,
        [
            ("D9", Cancelled),
            ("D2", ToDo),
            ("D4", ToDo),
            ("D1", Delivered),
            ("D3", NotDelivered),
        ]
    );
}

#[tokio::test]
#[cfg_attr(feature = "edition", ignore = "the edition: it has no riders")]
async fn an_order_is_worded_in_both_languages() {
    let now = wire::parse_rfc3339("2026-12-24T18:41:00Z").unwrap();
    let mut o = order(42, 123_450, now, 43);
    let c = o.stop.customer.as_mut().unwrap();
    (c.lat, c.note) = (Some(29.975), Some(" Ring twice ".into()));
    o.said = Some("card".into());
    let state = shop_with(vec![o]).state;
    let none = BTreeMap::new();
    let draw = |lang: &'static str| Draw::new(&state, &none, now, lang).stops().remove(0);

    let en = draw("en");
    assert_eq!(en.phone.as_deref(), Some("01001234567"), "as it is dialled");
    assert_eq!(
        en.address.as_deref(),
        Some("42 Garden Street, floor 3, flat 8")
    );
    assert_eq!(en.landmark.as_deref(), Some("Blue gate"));
    assert_eq!(en.note.as_deref(), Some("Ring twice"));
    assert_eq!((en.lat, en.lng), (None, None), "both or neither");
    assert_eq!(en.collect_label, "EGP 1,234.50");
    // On the branch's clock, wherever the phone thinks it is.
    assert_eq!(en.left_at, "07:58 PM");
    // The order site only knows "card"; this shop gave no words for it.
    assert_eq!(en.said_label.as_deref(), Some("Card"));
    assert_eq!(en.lines[0].name, "Latte · Large");

    let ar = draw("ar");
    assert_eq!(
        ar.collect_label,
        display::format_money(123_450, "EGP", "ar", false)
    );
    assert_eq!(ar.left_at, "07:58 م");
    assert_eq!(ar.said_label.as_deref(), Some("كارت"));
    let address = ar.address.unwrap();
    assert!(address.contains("الدور 3، شقة 8"), "{address}");
    assert!(address.contains("42 Garden Street"), "{address}");
    // Yesterday's order says its day.
    let tomorrow = now + Duration::days(1);
    let old = Draw::new(&state, &none, tomorrow, "en").stops().remove(0);
    assert_eq!(old.left_at, "Dec 24 · 07:58 PM");
}

#[test]
fn a_shop_in_a_mall_has_a_number_and_not_a_flat() {
    let now = OffsetDateTime::now_utc();
    let mut o = order(1, 100, now, 1);
    let c = o.stop.customer.as_mut().unwrap();
    (c.address_line, c.place_name) = (None, Some("Shoe shop".into()));
    let state = shop_with(vec![o]).state;
    let none = BTreeMap::new();
    let s = Draw::new(&state, &none, now, "en").stops().remove(0);
    assert_eq!(s.address.as_deref(), Some("Shoe shop, floor 3, no. 8"));
}

#[test]
fn a_count_is_a_receipt() {
    let now = wire::parse_rfc3339("2026-12-24T20:40:00Z").unwrap();
    let count = |n: u8, ago: i64, orders, counted, short: Option<&str>| AppCount {
        id: id(n),
        at: now - min(ago),
        by: "Mona".into(),
        orders,
        cash_expected: 64_000,
        cash_counted: counted,
        short: short.map(Into::into),
    };
    let mut state = shop_with(vec![]).state;
    state.counts = vec![
        count(1, 26, 4, 64_000, None),
        count(2, 90, 1, 59_000, Some("owes")),
        count(3, 120, 2, 0, Some("pay")),
        // Kept from yesterday by a phone with no signal.
        count(4, 24 * 60, 9, 64_000, None),
    ];
    let none = BTreeMap::new();
    let draw = |lang: &'static str| {
        let mut p = TayarPicture::default();
        Draw::new(&state, &none, now, lang).picture(&mut p);
        p
    };
    let en = draw("en");
    assert_eq!(en.counts.len(), 3);
    assert_eq!(en.done_today, 7);
    assert_eq!(en.counts[0].title, "Mona took EGP 640.00");
    assert_eq!(en.counts[0].detail, "4 orders · 10:14 PM");
    assert_eq!(en.counts[0].short, None);
    assert_eq!(en.counts[1].detail, "1 order · 09:10 PM");
    assert_eq!(
        en.counts[1].short.as_deref(),
        Some("EGP 50.00 short. You owe it.")
    );
    assert_eq!(
        en.counts[2].short.as_deref(),
        Some("EGP 640.00 kept as your pay.")
    );
    let ar = draw("ar");
    assert_eq!(ar.counts[0].detail, "4 أوردرات · 10:14 م");
    assert_eq!(ar.counts[2].detail, "أوردرين · 08:40 م");
    assert!(
        ar.counts[0].title.contains("Mona"),
        "{}",
        ar.counts[0].title
    );
}

#[tokio::test]
async fn a_message_to_the_customer_is_written() {
    let w = World::two().await;
    lock(&w.shop).order(2).stop.customer.as_mut().unwrap().name = "  ".into();
    let app = w.connected().await;
    assert_eq!(
        app.message_for(&order_id(1), "location"),
        "Hello Customer 1, this is Ahmed from Bean with your order D1. \
         Please send me your location here."
    );
    assert!(app
        .message_for(&order_id(2), "hello")
        .starts_with("Hello, this is Ahmed"));
    app.set_lang("ar");
    let ar = app.message_for(&order_id(1), "location");
    assert!(
        ar.contains("لوكيشن") && ar.contains("Customer 1") && ar.contains("D1"),
        "{ar}"
    );
    assert!(!ar.contains('{'), "{ar}");
    assert_eq!(app.message_for("gone", "hello"), "");
    // Nobody is on the way any more: only the greeting.
    let hello = app.message_for(&order_id(1), "hello");
    let hi = app.message_for(&order_id(1), "hi");
    assert!(hello.starts_with(&hi) && hello.len() > hi.len(), "{hi}");
}

#[test]
fn a_counted_word_takes_its_form() {
    let app = Tayar::open("", "http://127.0.0.1:9", "ar", phone()).unwrap();
    let tr = |n: &str| app.tr("tayar.orders.count", &[("count".into(), n.into())]);
    assert_eq!(
        (tr("1"), tr("2"), tr("5")),
        ("أوردر واحد".into(), "أوردرين".into(), "5 أوردرات".into())
    );
    app.set_lang("en");
    assert_eq!(tr("1"), "1 order");
    assert_eq!(
        app.tr("tayar.unit.km", &[("n".into(), "2.5".into())]),
        "2.5 km"
    );
    assert_eq!(
        app.tr("tayar.unit.m", &[("n".into(), "350".into())]),
        "350 m"
    );
}

fn phone() -> Phone {
    Phone {
        install_id: "an android id".into(),
        platform: "android".into(),
        model: None,
        app_version: None,
    }
}

// ── The demo ────────────────────────────────────────────────────────────────

#[tokio::test]
async fn the_demo_is_a_whole_evening_and_touches_no_network() {
    for lang in ["en", "ar"] {
        let w = World::two().await;
        let app = w.start(lang);
        app.start_demo();
        let p = app.picture();
        assert!(p.connected && p.demo && p.online);
        assert_eq!((p.stops.len(), p.counts.len()), (5, 1));
        assert_eq!(p.unsent, 0);
        assert!(p.stops.iter().any(|s| s.paid && s.collect_minor == 0));
        assert!(p.stops.iter().any(|s| s.note.is_some()));
        let rtl = |s: &TayarStop| display::has_rtl(s.name.as_deref().unwrap());
        let arabic = p.stops.iter().filter(|s| rtl(s)).count();
        assert_eq!(arabic, 2, "both alphabets, whatever the language");
        // The numbers ring nobody: they are not Egyptian mobiles.
        for s in &p.stops {
            assert!(s.phone.as_deref().unwrap().starts_with("019"), "{s:?}");
        }

        // Everything works on it, at once.
        let first = p.stops[0].clone();
        assert_eq!(first.state, TayarStopState::ToDo);
        let before = (p.bring_minor, p.still_minor);
        let due = first.collect_minor;
        app.say(&first.id, cash()).unwrap();
        let p = app.picture();
        assert_eq!(
            (p.bring_minor, p.still_minor),
            (before.0 + due, before.1 - due)
        );
        app.say(&first.id, not_delivered("refused")).unwrap();
        let p = app.picture();
        assert_eq!((p.bring_minor, p.still_minor), (before.0, before.1 - due));
        let word = p
            .stops
            .iter()
            .find(|s| s.id == first.id)
            .unwrap()
            .word
            .clone();
        assert!(word.is_some_and(|w| w.sent && w.reason_label.is_some()));
        app.unsay(&first.id).unwrap();
        let p = app.picture();
        assert_eq!((p.bring_minor, p.still_minor), before);
        assert!(app.rest_label(&first.id, 100).is_some());
        assert!(!app.message_for(&first.id, "hello").is_empty());
        assert!(!app.refresh().await && !app.flush().await);
        assert_eq!(app.fetch_map().await.unwrap(), None);
        app.register_push("a push token".into()).await.unwrap();
        for s in app.picture().stops {
            // From anywhere in the world: a reviewer sits in California.
            let road = app.road(&s.id, 37.33, -122.03).await;
            let Some(at) = s.lat.zip(s.lng) else {
                let no = road.unwrap_err();
                assert_eq!(no.words, i18n::tr(lang, "tayar.err.no_road"));
                continue;
            };
            let road = road.unwrap();
            let end = road.points[road.points.len() - 1];
            let off = (end.0 - at.0).abs().max((end.1 - at.1).abs());
            assert!(off < 0.001 && road.points.len() > 20, "{off}");
            let shop = (road.points[0].0 - p.shop_lat.unwrap()).abs();
            assert!(shop < 0.001 && road.meters > 1_000.0, "{shop}");
        }
        // Not delivered: the way back to the shop.
        app.say(&first.id, not_delivered("refused")).unwrap();
        let back = app.road(&first.id, 0.0, 0.0).await.unwrap().points;
        assert!((back[0].0 - first.lat.unwrap()).abs() < 0.001);
        assert!(w.stub.seen.lock().unwrap().is_empty());

        app.leave().await;
        assert!(!app.picture().connected);
        // Nothing of it is kept.
        app.start_demo();
        assert!(!w.start(lang).picture().connected);
        assert!(!w.on_disk("Salma"));
        // A real code ends it.
        app.connect(KEY.into()).await.unwrap();
        let p = app.picture();
        assert!(p.connected && !p.demo && p.stops.len() == 2);
    }
}

#[test]
fn the_demo_has_its_receipt_just_after_midnight() {
    for at in [
        "2026-12-24T22:00:30Z",
        "2026-12-24T22:40:00Z",
        "2026-07-24T21:00:30Z",
    ] {
        let now = wire::parse_rfc3339(at).unwrap();
        let state = demo::evening("en", now);
        let mut p = TayarPicture::default();
        Draw::new(&state, &BTreeMap::new(), now, "en").picture(&mut p);
        assert_eq!((p.counts.len(), p.done_today), (1, 5), "{at}");
    }
}

// ── The road, the map, the pushes, the goodbye ──────────────────────────────

#[tokio::test]
async fn the_road_is_the_servers() {
    let w = World::two().await;
    let app = w.start("en");
    let ask = |app: Arc<Tayar>| async move { app.road(&order_id(1), 29.97, 30.94).await };
    let no = ask(app.clone()).await.unwrap_err();
    assert_eq!(no.words, i18n::tr("en", "tayar.err.not_connected"));
    app.connect(KEY.into()).await.unwrap();
    // Google's own example of the encoding.
    let road = json!({ "line": "_p~iF~ps|U_ulLnnqC_mqNvxq`@", "meters": 812.5, "seconds": 90.0 });
    lock(&w.shop)
        .instead
        .push_back(StubResponse::json(200, road));
    let road = ask(app.clone()).await.unwrap();
    assert_eq!(
        road.points,
        [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]
    );
    assert_eq!((road.meters, road.seconds), (812.5, 90.0));
    let path = format!("/rider/orders/{}", id(1));
    let sent = w.stub.requests(&format!("{path}/road"));
    assert_eq!(sent[0].json(), json!({ "lat": 29.97, "lng": 30.94 }));
    // Its other end is the shop once they were sent away: the server has to
    // know that before it draws the road.
    app.say(&order_id(1), not_delivered("refused")).unwrap();
    let _ = ask(app.clone()).await;
    let asked: Vec<String> = w.stub.requests(&path).into_iter().map(|r| r.path).collect();
    let last: Vec<&str> = asked.iter().rev().take(2).map(String::as_str).collect();
    assert_eq!(last, [format!("{path}/road"), format!("{path}/door")]);

    for (answer, key, lost) in [
        (refusal(409, "RIDER_NO_ROAD"), "tayar.err.no_road", false),
        (StubResponse::hangup(), "tayar.err.no_signal", true),
        (
            StubResponse::json(200, json!({ "line": "", "meters": 0.0, "seconds": 0.0 })),
            "tayar.err.no_road",
            false,
        ),
    ] {
        lock(&w.shop).instead.push_back(answer);
        let no = ask(app.clone()).await.unwrap_err();
        assert_eq!((no.words, no.lost), (i18n::tr("en", key), lost));
    }
    assert!(app.picture().connected);
}

#[test]
fn a_broken_line_ends_and_does_not_hang() {
    for line in [
        "",
        "?",
        "\u{7f}\u{7f}",
        "~~~~~~~~~~~~~~~~~~~~~~~~",
        "_p~iF",
        "خريطة",
    ] {
        assert!(unpack(line).len() < 3, "{line}");
    }
}

#[tokio::test]
async fn the_map_comes_down_once_for_each_version() {
    let w = World::two().await;
    let map = |etag: &str| {
        let mut shop = lock(&w.shop);
        shop.map = format!("PMTiles of {etag}, all its streets");
        shop.state.map = Some(AppMap {
            etag: etag.into(),
            bytes: shop.map.len() as i64,
        });
    };
    let app = w.connected().await;
    assert_eq!(app.fetch_map().await.unwrap(), None, "this shop has none");
    map("v1");
    app.refresh().await;
    assert_eq!(app.picture().map_path, None);
    // A page some Wi-Fi put in its place is thrown away.
    lock(&w.shop)
        .instead
        .push_back(StubResponse::text(200, "<html>Sign in"));
    let no = app.fetch_map().await.unwrap_err();
    assert!(no.lost);
    assert_eq!(app.picture().map_path, None);

    let first = app.fetch_map().await.unwrap().unwrap();
    assert!(first.ends_with(".pmtiles"));
    assert_eq!(
        std::fs::read_to_string(&first).unwrap(),
        "PMTiles of v1, all its streets"
    );
    assert_eq!(app.picture().map_path.as_ref(), Some(&first));
    let asked = || w.stub.requests("/rider/map").len();
    let before = asked();
    assert_eq!(app.fetch_map().await.unwrap().as_ref(), Some(&first));
    assert_eq!(asked(), before, "once");

    // A new one: the old stays on the screen until the new is whole.
    map("v2");
    app.refresh().await;
    assert_eq!(app.picture().map_path.as_ref(), Some(&first));
    lock(&w.shop).instead.push_back(StubResponse::hangup());
    app.fetch_map().await.unwrap_err();
    assert_eq!(app.picture().map_path.as_ref(), Some(&first));
    let second = app.fetch_map().await.unwrap().unwrap();
    assert_ne!(second, first);
    let app = w.again(app);
    assert_eq!(app.picture().map_path.as_ref(), Some(&second));
    assert!(!Path::new(&first).exists(), "swept at the next start");

    // The phone goes to another shop: its map is of another town.
    app.leave().await;
    map("elsewhere");
    app.connect(KEY.into()).await.unwrap();
    assert_eq!(app.picture().map_path, None);
    // And back: nothing to bring down again.
    app.leave().await;
    map("v2");
    app.connect(KEY.into()).await.unwrap();
    let before = asked();
    assert_eq!(app.picture().map_path, Some(second));
    assert!(app.fetch_map().await.unwrap().is_some());
    assert_eq!(asked(), before);
}

/// The app was closed while the map came: the next time only the rest is asked
/// for.
#[tokio::test]
async fn a_map_that_broke_off_goes_on() {
    let w = World::two().await;
    let whole = "PMTiles and a thousand streets";
    {
        let mut shop = lock(&w.shop);
        shop.map = whole.into();
        shop.state.map = Some(AppMap {
            etag: "\"v1\"".into(),
            bytes: whole.len() as i64,
        });
    }
    let app = w.connected().await;
    let part = w.dir.join(map_name("\"v1\"")).with_extension("part");
    std::fs::write(&part, &whole[..11]).unwrap();
    let old = w.dir.join("map-0123456789abcdef.part");
    std::fs::write(&old, "PMTiles of another year").unwrap();
    let app = w.again(app);
    assert!(
        part.exists() && !old.exists(),
        "only the one on its way stays"
    );
    // A Wi-Fi page takes nothing away.
    let page = StubResponse::text(200, "<html>Sign in to Wi-Fi");
    lock(&w.shop).instead.push_back(page);
    assert!(app.fetch_map().await.unwrap_err().lost);

    let path = app.fetch_map().await.unwrap().unwrap();
    assert_eq!(std::fs::read_to_string(&path).unwrap(), whole);
    let asked = w.stub.requests("/rider/map").pop().unwrap();
    assert_eq!(asked.header("range").as_deref(), Some("bytes=11-"));
    assert!(!part.exists());

    // The shop's file changed under the download: neither half is the map.
    lock(&w.shop).state.map.as_mut().unwrap().etag = "\"v2\"".into();
    app.refresh().await;
    let part = w.dir.join(map_name("\"v2\"")).with_extension("part");
    std::fs::write(&part, &whole[..11]).unwrap();
    lock(&w.shop).map = "PMTiles, and it is v3 by now, longer than v2".into();
    lock(&w.shop).state.map.as_mut().unwrap().etag = "\"v3\"".into();
    assert!(app.fetch_map().await.is_err());
    assert!(!part.exists());
    assert_eq!(
        app.picture().map_path,
        Some(path),
        "the old one is still there"
    );
}

#[tokio::test]
async fn the_server_hears_where_to_ring_this_phone() {
    let w = World::two().await;
    let app = w.start("ar");
    let told = || -> Vec<Value> {
        let asked = w.stub.requests("/rider/push");
        asked.iter().map(SeenRequest::json).collect()
    };
    // Known before anybody is connected: told once somebody is.
    app.register_push("one".into()).await.unwrap();
    assert!(told().is_empty());
    app.connect(KEY.into()).await.unwrap();
    app.refresh().await;
    app.refresh().await;
    assert_eq!(told(), [json!({ "token": "one", "lang": "ar" })]);
    // Another language, another token; and one that did not arrive goes again.
    app.set_lang("en");
    app.refresh().await;
    assert_eq!(told().len(), 2);
    w.signal(false);
    assert!(app.register_push("two".into()).await.unwrap_err().lost);
    w.signal(true);
    app.refresh().await;
    assert_eq!(
        told().last(),
        Some(&json!({ "token": "two", "lang": "en" }))
    );
    let n = told().len();
    app.refresh().await;
    assert_eq!(told().len(), n);
    // A shop that was off for a moment is told when it is back.
    lock(&w.shop)
        .instead
        .push_back(refusal(403, "RIDER_APP_OFF"));
    assert!(app.register_push("off".into()).await.is_err());
    app.refresh().await;
    assert_eq!(told().last().unwrap()["token"], "off");
    let n = n + 2;
    assert_eq!(told().len(), n);
    // One it will never take is not sent every fifteen seconds.
    lock(&w.shop).instead.push_back(refusal(400, "BAD_TOKEN"));
    assert!(!app.register_push("three".into()).await.unwrap_err().lost);
    app.refresh().await;
    assert_eq!(told().len(), n + 1);
}

#[tokio::test]
async fn leaving_sends_what_waits_and_never_fails() {
    let w = World::two().await;
    let app = w.connected().await;
    app.say(&order_id(1), cash()).unwrap();
    app.leave().await;
    assert_eq!(w.words().len(), 1);
    assert_eq!(w.stub.requests("/rider/phone")[0].method, "DELETE");
    assert!(!app.picture().connected && app.picture().ended.is_none());
    assert!(!w.on_disk("Garden Street"));

    // The server does not answer: the rider does not wait for it.
    let app = w.start("en");
    app.connect(KEY.into()).await.unwrap();
    lock(&w.shop).slow.push_back(15_000);
    let began = std::time::Instant::now();
    app.leave().await;
    assert!(began.elapsed() < std::time::Duration::from_secs(10));
    assert!(!app.picture().connected);
    assert!(!w.on_disk("Garden Street"));
}
