//! Tayar, the riders' phone app: a small core of its own beside `MadarCore`,
//! with none of the till's session, outbox or feed.
//!
//! One answer of the server draws the whole app ([`AppState`]). The last one is
//! kept on the phone, so the list is right with no signal. What the rider says
//! at a door is kept before anything else happens: one word per order, laid
//! over the answer until the server has it. The figures are
//! `madar_delivery`'s and every word is said here; a screen adds up nothing.
//!
//! The phone's token is the caller's to keep, in the phone's vault. It is never
//! written here and never logged.

use std::collections::BTreeMap;
use std::io::{self, Write as _};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicI64;
use std::sync::{Arc, Mutex, MutexGuard};

use madar_delivery::app::{
    AppMap, AppOrder, AppState, DoorInput, DoorWord, Outcome, PairInput, Paired, PushInput, Road,
    RoadInput,
};
use madar_delivery::carry;
use madar_time::ext::InstantExt;
use madar_time::{Duration, OffsetDateTime};
use reqwest::header::{IF_RANGE, RANGE};
use reqwest::Method;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::error::{CoreError, CoreResult};
use crate::i18n;
use crate::net::{self, ApiClient};
use crate::store::Store;

mod demo;
mod picture;

use picture::{fill, said_text, Draw};
pub use picture::{
    TayarBagLine, TayarBringKind, TayarBringLine, TayarCount, TayarMethod, TayarPicture, TayarSaid,
    TayarStop, TayarStopState, TayarWord,
};

/// The kv rows of the app's file.
const K_STATE: &str = "tayar:state";
const K_WORD: &str = "tayar:word:";
const K_TOOK: &str = "tayar:took:";
const K_MAP: &str = "tayar:map";
const K_ENDED: &str = "tayar:ended";
const K_LANG: &str = "tayar:lang";

const FILE: &str = "tayar.db";
/// Without an answer for this long, the customers are not kept any more.
const CUSTOMERS_HOURS: i64 = 24;
/// No answer is on the way for longer than this. One whose clock is further
/// back is not late: the server's clock was set.
const LATE: Duration = Duration::minutes(1);
/// An ask takes this long on a link that works. After that the list says how
/// old it is, long before the ask gives up.
const SLOW_ASK: i64 = 1_500;
/// A list older than this says so when no new one comes.
const OLD: Duration = Duration::minutes(1);
/// Leaving waits this long for the server to hear of it.
const GOODBYE: std::time::Duration = std::time::Duration::from_secs(3);
/// How a map file (PMTiles) begins.
const MAP_BEGINS: &[u8] = b"PMTiles";

// ── What the app gives and gets ────────────────────────────────────────────

/// The road to a stop.
#[derive(Clone, Debug, PartialEq)]
pub struct TayarRoad {
    /// `(lat, lng)`, from the rider to the stop.
    pub points: Vec<(f64, f64)>,
    pub meters: f64,
    /// On empty roads.
    pub seconds: f64,
}

/// A refusal, in the words of whoever holds the phone.
#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
#[error("{words}")]
pub struct TayarRefusal {
    pub words: String,
    /// No answer came: nothing is known to be wrong but the signal.
    pub lost: bool,
}

/// This phone, as the till names it.
#[derive(Clone, Debug)]
pub struct Phone {
    /// Made once per install of the app.
    pub install_id: String,
    /// `android` or `ios`.
    pub platform: String,
    pub model: Option<String>,
    /// `0.1.0`.
    pub app_version: Option<String>,
}

// ── What the phone holds ────────────────────────────────────────────────────

/// The two clocks of a phone, in ms. The running one counts from when it was
/// switched on, asleep or not, and nobody can set it. The one on its face says
/// whatever it was set to.
#[derive(Clone, Copy, Debug, Default, Serialize, Deserialize)]
struct Clocks {
    running: i64,
    face: i64,
}

/// The last answer, and the phone's clocks when it came.
#[derive(Clone, Debug, Serialize, Deserialize)]
struct Kept {
    state: AppState,
    came: Clocks,
    /// It came in this run of the app.
    #[serde(skip)]
    live: bool,
}

impl Kept {
    /// The server's clock now: the answer's, and the time that ran since. When
    /// the phone was switched off in between, its face says how long that was:
    /// it may be wrong, but it was as wrong when the answer came.
    fn now(&self, c: Clocks) -> OffsetDateTime {
        let ran = c.running - self.came.running;
        let face = c.face - self.came.face;
        // A phone up for longer than before the restart shows it only by its
        // two clocks having drifted apart. In one run of the app that is
        // somebody setting the clock.
        let restarted = ran < 0 || (!self.live && (face - ran).abs() > 60_000);
        let passed = if restarted { face } else { ran };
        self.state.server_time + Duration::milliseconds(passed.max(0))
    }
}

/// A word the shop does not have yet: about one trip of one order.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct Waiting {
    /// The trip's name, as the server gave it.
    #[serde(with = "madar_time::ser::instant")]
    out_at: OffsetDateTime,
    /// Which word about this trip it is. A request that was stuck on the way
    /// comes out after the one that corrected it, and the shop goes by this.
    n: i64,
    /// `None`: taken back.
    word: Option<DoorWord>,
    /// By the server's clock ([`Kept::now`]).
    #[serde(with = "madar_time::ser::instant")]
    tapped: OffsetDateTime,
    /// `D42`, and the cash they took by this word: for when the order is on no
    /// list any more.
    #[serde(default)]
    number: String,
    #[serde(default)]
    cash: i64,
    /// The shop said the trip is over, and how: [`SOLD`], [`CANCELLED`] or
    /// another word, empty when it did not say. It waits for the next list and
    /// is not sent again.
    #[serde(default)]
    over: Option<String>,
}

/// Cash the rider holds for an order nobody will count any more: the shop
/// cancelled it, or it left the list before their word came. With no cash: one
/// they handed over and the shop cancelled. No customer in it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
struct Took {
    /// `D42`.
    number: String,
    amount: i64,
    /// Else it is only not theirs any more.
    cancelled: bool,
    /// When that was seen, by the server's clock.
    #[serde(with = "madar_time::ser::instant")]
    at: OffsetDateTime,
}

/// The map file on this phone.
#[derive(Clone, Debug, Serialize, Deserialize)]
struct KeptMap {
    etag: String,
    file: String,
    /// The branch this phone is connected to now said it is its own. One left
    /// from another shop is of another town.
    ours: bool,
}

#[derive(Default)]
struct Held {
    lang: String,
    kept: Option<Kept>,
    /// By order; at most one each.
    words: BTreeMap<Uuid, Waiting>,
    /// By order. Said until the next count: that is when they stand before the
    /// cashier.
    took: BTreeMap<Uuid, Took>,
    /// The made-up evening, while somebody looks around.
    demo: Option<AppState>,
    /// Why nobody is connected here any more, for the scan screen: a word's key.
    ended: Option<String>,
    /// Why the last ask got no list: a word's key.
    silent: Option<&'static str>,
    /// Since when an ask is on its way, by the phone's running clock.
    asking: Option<i64>,
    /// The phone had no room for the last thing written.
    full: bool,
    map: Option<KeptMap>,
    /// Where this phone is rung, and what the server was told: token, language.
    push: Option<String>,
    push_told: Option<(String, String)>,
    /// Grows whenever the phone changes hands: what was asked before that is
    /// answered to nobody.
    turn: u64,
}

/// Rows to write: `None` deletes.
#[derive(Default)]
struct Rows(Vec<(String, Option<String>)>);

impl Rows {
    fn put(&mut self, key: &str, value: &impl Serialize) {
        if let Ok(json) = serde_json::to_string(value) {
            self.0.push((key.to_string(), Some(json)));
        }
    }
    fn delete(&mut self, key: &str) {
        self.0.push((key.to_string(), None));
    }
}

/// How a trip ended, as the shop says it when it refuses a word about it for
/// good: the cashier has sold the order, so its money was asked for.
const SOLD: &str = "finished";
/// The shop cancelled it.
const CANCELLED: &str = "cancelled";

/// What the server said no to; `status` 0: nothing came back.
struct No {
    status: u16,
    code: String,
    /// `vars.why` of a trip that is over.
    why: String,
}

impl No {
    fn read(said: Option<(u16, String)>) -> No {
        match said {
            // Something on the way answered in the server's place.
            Some((_, body)) if net::extract_error_message(&body).is_none() => No::silence(),
            Some((status, body)) => No {
                status,
                code: net::extract_error_code(&body).unwrap_or_default(),
                why: serde_json::from_str::<Value>(&body)
                    .ok()
                    .and_then(|v| Some(v.pointer("/vars/why")?.as_str()?.to_string()))
                    .unwrap_or_default(),
            },
            None => No::silence(),
        }
    }

    fn silence() -> No {
        No {
            status: 0,
            code: String::new(),
            why: String::new(),
        }
    }

    /// The phone was disconnected by the shop.
    fn signed_out(&self) -> bool {
        self.status == 401 && self.code == "RIDER_SIGNED_OUT"
    }

    /// This word will never be taken: its trip is over, or it says something
    /// the server does not know. Anything else may go through later.
    fn is_final(&self) -> bool {
        self.code == "RIDER_ORDER_MOVED" || matches!(self.status, 400 | 422)
    }

    fn lost(&self) -> bool {
        self.status == 0 || self.status >= 500
    }

    /// Why there is no new list, in a few words over the old one.
    fn list_key(&self) -> &'static str {
        match (self.status, self.code.as_str()) {
            (0, _) => "tayar.list.no_signal",
            (_, "RIDER_APP_OFF") => "tayar.err.shop_off",
            (426, _) => "tayar.err.old_app",
            _ => "tayar.list.no_answer",
        }
    }

    fn key(&self) -> &'static str {
        match (self.status, self.code.as_str()) {
            (0, _) => "tayar.err.no_signal",
            (_, "RIDER_CODE_OLD") => "tayar.err.code_old",
            (_, "RIDER_SIGNED_OUT") => "tayar.ended",
            (_, "RIDER_APP_OFF") => "tayar.err.shop_off",
            (_, "RIDER_ORDER_MOVED") => "tayar.err.gone",
            (_, "RIDER_NO_ROAD") => "tayar.err.no_road",
            (426, _) => "tayar.err.old_app",
            (429, _) => "tayar.err.too_many",
            (500.., _) => "tayar.err.no_answer",
            _ => "tayar.err.generic",
        }
    }
}

/// What a pass over the words came to.
enum Pass {
    /// Nothing went, or it stays for the next pass.
    Quiet,
    /// The server refused one for good, or its answer is not on the screen: the
    /// list has to be asked for.
    Ask,
    /// The last answer drew the list.
    Drawn,
    /// Nothing came back, or the phone is nobody's any more.
    Stop,
}

pub struct Tayar {
    store: Store,
    api: ApiClient,
    phone: Phone,
    install_id: Uuid,
    /// Where the file and the map are; `None`: in memory.
    dir: Option<PathBuf>,
    held: Mutex<Held>,
    /// Taken before [`Self::held`] by whoever changes it, and kept while the
    /// file is written: the file is never left behind, and a screen that only
    /// reads never waits for the disk.
    file: Mutex<()>,
    /// One pass over the words at a time.
    sending: tokio::sync::Mutex<()>,
    /// One ask for the list at a time, and one more waiting behind it.
    asking: tokio::sync::Mutex<()>,
    places: tokio::sync::Semaphore,
    mapping: tokio::sync::Mutex<()>,
    /// Added to the phone's clocks.
    #[cfg(test)]
    skew: Mutex<Clocks>,
}

/// A name of its own for each version of a map: the old one may be on the
/// screen while the new one comes.
fn map_name(etag: &str) -> String {
    let digest = Sha256::digest(etag.as_bytes());
    let name: String = digest.iter().take(8).map(|b| format!("{b:02x}")).collect();
    format!("map-{name}.pmtiles")
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn read<T: serde::de::DeserializeOwned>(store: &Store, key: &str) -> Option<T> {
    serde_json::from_str(&store.kv_get(key).ok()??).ok()
}

/// The app's file. One that cannot be read is begun again: the server has
/// everything in it but a word or two, and an app that opens is worth more.
fn open_store(dir: Option<&Path>) -> CoreResult<Store> {
    let Some(dir) = dir else {
        return Store::open("");
    };
    std::fs::create_dir_all(dir).map_err(|e| CoreError::Internal {
        detail: format!("the app's folder: {e}"),
    })?;
    let path = dir.join(FILE).to_string_lossy().into_owned();
    let open = || {
        let store = Store::open(&path)?;
        store.kv_get(K_STATE)?;
        Ok(store)
    };
    match open() {
        Err(CoreError::Internal { detail })
            if detail.contains("malformed") || detail.contains("not a database") =>
        {
            for end in ["", "-wal", "-shm"] {
                let _ = std::fs::remove_file(format!("{path}{end}"));
            }
            open()
        }
        r => r,
    }
}

/// The key in what the camera read: the address on the till's code (the key
/// follows its `#`), or the key by itself.
fn key_in(code: &str) -> Option<&str> {
    let code = code.trim();
    let key = code.rsplit_once('#').map_or(code, |(_, key)| key);
    let fits = |b: u8| b.is_ascii_alphanumeric() || b == b'-' || b == b'_';
    ((40..=200).contains(&key.len()) && key.bytes().all(fits)).then_some(key)
}

/// A line in Google's encoding, five decimals. What does not read ends it.
fn unpack(line: &str) -> Vec<(f64, f64)> {
    let mut bytes = line.bytes();
    let mut step = || -> Option<i64> {
        let (mut bits, mut shift) = (0i64, 0);
        loop {
            let b = i64::from(bytes.next()?) - 63;
            if !(0..64).contains(&b) || shift > 30 {
                return None;
            }
            bits |= (b & 31) << shift;
            shift += 5;
            if b < 32 {
                return Some(if bits & 1 == 1 {
                    !(bits >> 1)
                } else {
                    bits >> 1
                });
            }
        }
    };
    let (mut lat, mut lng) = (0i64, 0i64);
    let mut points = Vec::new();
    while let Some((dlat, dlng)) = step().and_then(|a| Some((a, step()?))) {
        lat += dlat;
        lng += dlng;
        points.push((lat as f64 / 1e5, lng as f64 / 1e5));
    }
    points
}

// ── The app's calls ─────────────────────────────────────────────────────────

impl Tayar {
    /// Opens what the phone holds. `dir`: a folder of the app's own (empty: in
    /// memory). `lang`: until one is chosen here ([`Self::set_lang`]).
    pub fn open(dir: &str, base_url: &str, lang: &str, phone: Phone) -> CoreResult<Arc<Tayar>> {
        let id = phone.install_id.trim();
        if id.is_empty() {
            return Err(CoreError::Validation {
                field: "install_id".into(),
                detail: "is required".into(),
            });
        }
        let install_id = Uuid::parse_str(id)
            .unwrap_or_else(|_| Uuid::new_v5(&Uuid::NAMESPACE_OID, id.as_bytes()));
        let dir = Some(PathBuf::from(dir)).filter(|d| !d.as_os_str().is_empty());
        let store = open_store(dir.as_deref())?;
        store.with_conn(|c| {
            // What is deleted is overwritten; and a tap is on the disk before
            // the phone can die.
            c.pragma_update(None, "secure_delete", "ON")?;
            c.pragma_update(None, "synchronous", "FULL")?;
            Ok(())
        })?;
        let version = phone.app_version.as_deref().unwrap_or("0");
        let api = ApiClient::with_device(
            base_url.trim_end_matches('/').to_string(),
            Arc::new(AtomicI64::new(0)),
            None,
            Some(&format!("rider/{version}")),
        )?;
        let map = read::<KeptMap>(&store, K_MAP)
            .filter(|m| dir.as_ref().is_some_and(|d| d.join(&m.file).is_file()));
        let words = store
            .kv_list_prefix(K_WORD)?
            .into_iter()
            .filter_map(|(k, v)| {
                let id = Uuid::parse_str(k.strip_prefix(K_WORD)?).ok()?;
                Some((id, serde_json::from_str(&v).ok()?))
            })
            .collect();
        let took = store
            .kv_list_prefix(K_TOOK)?
            .into_iter()
            .filter_map(|(k, v)| {
                let id = Uuid::parse_str(k.strip_prefix(K_TOOK)?).ok()?;
                Some((id, serde_json::from_str(&v).ok()?))
            })
            .collect();
        let held = Held {
            lang: read(&store, K_LANG).unwrap_or_else(|| lang.to_string()),
            kept: read(&store, K_STATE),
            words,
            took,
            ended: read(&store, K_ENDED),
            map,
            ..Held::default()
        };
        let app = Tayar {
            store,
            api,
            phone,
            install_id,
            dir,
            held: Mutex::new(held),
            file: Mutex::new(()),
            sending: tokio::sync::Mutex::new(()),
            asking: tokio::sync::Mutex::new(()),
            places: tokio::sync::Semaphore::new(2),
            mapping: tokio::sync::Mutex::new(()),
            #[cfg(test)]
            skew: Mutex::new(Clocks::default()),
        };
        app.sweep_maps();
        Ok(Arc::new(app))
    }

    /// The phone's token, out of its vault, at each start. `None`: there is
    /// none, so nobody is connected. What is held stays: a vault that could not
    /// be read this once is not a goodbye.
    pub fn set_token(&self, token: Option<String>) {
        self.api.set_bearer(token.filter(|t| !t.trim().is_empty()));
    }

    /// What to draw now. Local, at once.
    pub fn picture(&self) -> TayarPicture {
        self.forget_old_customers();
        let clocks = self.clocks();
        let h = lock(&self.held);
        let mut p = TayarPicture {
            connected: h.demo.is_some() || self.api.has_bearer(),
            demo: h.demo.is_some(),
            online: h.demo.is_some() || h.silent.is_none(),
            ..TayarPicture::default()
        };
        if !p.connected {
            p.ended = h.ended.as_deref().map(|key| i18n::tr(&h.lang, key));
            return p;
        }
        h.draw(clocks, |d| {
            d.picture(&mut p);
            if !p.demo {
                p.notices.extend(h.took.values().map(|t| d.took(t)));
                // The order left the list before the shop heard their word: said
                // until its own answer comes, which may be that it was counted.
                let adrift = h.words.iter().filter(|(id, w)| {
                    let listed = d.state.orders.iter().any(|o| o.stop.order_id == **id);
                    w.cash > 0 && !listed && w.over.is_none()
                });
                p.notices.extend(
                    adrift.map(|(_, w)| d.took_words("tayar.took.waits", w.cash, &w.number)),
                );
            }
        });
        // Cancelled after they handed it over: the line above says so, and there
        // is no bag to bring back.
        let handed = |s: &TayarStop| {
            let took = Uuid::parse_str(&s.id).ok().and_then(|id| h.took.get(&id));
            s.state == TayarStopState::Cancelled && took.is_some_and(|t| t.cancelled)
        };
        let (gone, stops): (Vec<_>, Vec<_>) = p.stops.into_iter().partition(handed);
        p.stops = stops;
        p.bring.retain(|b| !gone.iter().any(|s| s.id == b.order_id));
        p.note = h.note(clocks, p.checked_at.as_deref());
        p.map_path = self.map_path(&h);
        p
    }

    /// Connects this phone by the code the till shows. Answers the token, for
    /// the phone's vault.
    pub async fn connect(&self, code: String) -> Result<String, TayarRefusal> {
        let key = key_in(&code).ok_or_else(|| self.refuse("tayar.err.not_a_code"))?;
        let input = PairInput {
            key: key.to_string(),
            install_id: self.install_id,
            platform: self.phone.platform.clone(),
            model: self.phone.model.clone(),
            app_version: self.phone.app_version.clone(),
            lang: self.lang(),
        };
        let text = self
            .call(Method::POST, "/rider/pair", Some(json!(input)))
            .await
            .map_err(|no| self.refusal(&no))?;
        // An error of this says nothing of the text: it holds the token.
        let Ok(Paired { token, state }) = serde_json::from_str(&text) else {
            return Err(self.refusal(&No::silence()));
        };
        self.hand_over(None, None, Some(token.clone()));
        let turn = lock(&self.held).turn;
        self.keep(turn, state, None);
        Ok(token)
    }

    /// A made-up evening, to look around without a shop. It touches no network
    /// and is gone when the app closes.
    pub fn start_demo(&self) {
        let mut h = lock(&self.held);
        h.demo = Some(demo::evening(&h.lang, OffsetDateTime::now_utc()));
        h.turn += 1;
    }

    /// Tells the shop, for as long as it takes to say goodbye, and forgets
    /// everything here. Never fails.
    pub async fn leave(&self) {
        if lock(&self.held).demo.take().is_some() {
            return;
        }
        let mut told = true;
        if self.api.has_bearer() {
            let goodbye = async {
                self.send_words().await;
                match self.call(Method::DELETE, "/rider/phone", None).await {
                    Ok(_) => true,
                    Err(no) => no.signed_out(),
                }
            };
            told = tokio::time::timeout(GOODBYE, goodbye)
                .await
                .unwrap_or(false);
        }
        // The till goes on saying that this phone is connected.
        self.hand_over(None, (!told).then_some("tayar.untold"), None);
    }

    /// Sends what waits, then asks how things stand. `true`: the picture
    /// changed. Without an answer the picture says so.
    pub async fn refresh(&self) -> bool {
        // On a dead link each ask lasts longer than the pause between two.
        // Whoever comes while one waits is served by that one, and is told when
        // it has its answer: a page opened by a push shows it.
        let Ok(_place) = self.places.try_acquire() else {
            let before = self.picture();
            drop(self.asking.lock().await);
            return self.picture() != before;
        };
        let _one = self.asking.lock().await;
        let before = self.picture();
        if self.is_live() {
            if let Pass::Quiet | Pass::Ask = self.send_words().await {
                self.ask().await;
            }
        }
        if self.is_live() && lock(&self.held).silent.is_none() {
            let _ = self.tell_push().await;
        }
        self.picture() != before
    }

    /// How it went at one door. Kept at once, sent by the next pass.
    pub fn say(&self, order_id: &str, word: TayarWord) -> Result<(), TayarRefusal> {
        self.keep_word(order_id, |d, o| d.checked(o, &word).map(Some))
    }

    /// Takes the word back.
    pub fn unsay(&self, order_id: &str) -> Result<(), TayarRefusal> {
        self.keep_word(order_id, |_, _| Ok(None))
    }

    /// What is left for the other method beside this much cash, worded; `None`
    /// when it is not a part of the order's bill.
    pub fn rest_label(&self, order_id: &str, cash_minor: i64) -> Option<String> {
        let clocks = self.clocks();
        let rest = lock(&self.held).draw(clocks, |d| {
            let total = d.order(order_id)?.total;
            carry::is_a_part(cash_minor, total).then(|| d.money(total - cash_minor))
        });
        rest.flatten()
    }

    /// One pass over the words that wait. `true`: the picture changed.
    pub async fn flush(&self) -> bool {
        let before = self.picture();
        if self.is_live() {
            if let Pass::Ask = self.send_words().await {
                self.ask().await;
            }
        }
        self.picture() != before
    }

    /// The road from here to that stop. The server picks its other end.
    pub async fn road(
        &self,
        order_id: &str,
        lat: f64,
        lng: f64,
    ) -> Result<TayarRoad, TayarRefusal> {
        let made_up = lock(&self.held)
            .demo
            .as_ref()
            .map(|evening| demo::road(evening, order_id));
        if let Some(road) = made_up {
            return road.ok_or_else(|| self.refuse("tayar.err.no_road"));
        }
        if !self.api.has_bearer() {
            return Err(self.refuse("tayar.err.not_connected"));
        }
        let id = Uuid::parse_str(order_id).map_err(|_| self.refuse("tayar.err.gone"))?;
        // The server picks the other end by what was said at this door.
        if lock(&self.held).words.contains_key(&id) {
            self.send_words().await;
        }
        let from = json!(RoadInput { lat, lng });
        let text = self
            .call(
                Method::POST,
                &format!("/rider/orders/{id}/road"),
                Some(from),
            )
            .await
            .map_err(|no| self.refusal(&no))?;
        let road: Road = serde_json::from_str(&text).map_err(|_| self.refusal(&No::silence()))?;
        let points = unpack(&road.line);
        if points.len() < 2 {
            return Err(self.refuse("tayar.err.no_road"));
        }
        Ok(TayarRoad {
            points,
            meters: road.meters,
            seconds: road.seconds,
        })
    }

    /// Brings down the branch's map when this phone has none, or an old one.
    /// Answers the file's path; `None`: the shop has no map.
    pub async fn fetch_map(&self) -> Result<Option<String>, TayarRefusal> {
        let _one = self.mapping.lock().await;
        let live = self.is_live();
        let (turn, theirs) = {
            let h = lock(&self.held);
            let theirs = h.kept.as_ref().and_then(|k| k.state.map.as_ref());
            let have = |etag: &str| h.map.as_ref().is_some_and(|m| m.ours && m.etag == etag);
            match theirs.filter(|m| live && !have(&m.etag)) {
                Some(m) => (h.turn, m.clone()),
                None => return Ok(self.map_path(&h)),
            }
        };
        let Some(dir) = &self.dir else {
            return Ok(None);
        };
        let file = map_name(&theirs.etag);
        match self.download(&theirs, &dir.join(&file)).await {
            Ok(()) => {}
            Err(no) if no.code == "RIDER_NO_MAP" => {
                return Ok(self.map_path(&lock(&self.held)));
            }
            Err(no) if no.signed_out() => {
                self.hand_over(Some(turn), Some("tayar.ended"), None);
                return Err(self.refusal(&no));
            }
            Err(no) => {
                return Err(TayarRefusal {
                    words: i18n::tr(&self.lang(), "tayar.err.map"),
                    lost: no.lost(),
                })
            }
        }
        Ok(self.change(|h, rows| {
            if h.turn == turn {
                let map = KeptMap {
                    etag: theirs.etag,
                    file,
                    ours: true,
                };
                rows.put(K_MAP, &map);
                h.map = Some(map);
            }
            self.map_path(h)
        }))
    }

    /// Where this phone is rung. Told to the server now, or at the first
    /// refresh that reaches it.
    pub async fn register_push(&self, token: String) -> Result<(), TayarRefusal> {
        lock(&self.held).push = Some(token);
        if !self.is_live() {
            return Ok(());
        }
        self.tell_push().await.map_err(|no| self.refusal(&no))
    }

    /// A WhatsApp message to the customer, written for the rider: `hello` on the
    /// way, `location` to ask for theirs, `hi` once they said how it went.
    pub fn message_for(&self, order_id: &str, kind: &str) -> String {
        let clocks = self.clocks();
        let words = lock(&self.held).draw(clocks, |d| {
            let o = d.order(order_id)?;
            let name = o.stop.customer.as_ref().and_then(|c| said_text(&c.name));
            let hi = match name {
                Some(_) => "tayar.msg.hi",
                None => "tayar.msg.hi_plain",
            };
            let hi = fill(
                &d.tr(hi),
                &[
                    ("name", name.as_deref().unwrap_or_default()),
                    ("rider", &d.state.rider_name),
                    ("shop", &d.state.shop_name),
                    ("number", &o.stop.number),
                ],
            );
            let then = match kind {
                "location" => "tayar.msg.location",
                "hello" => "tayar.msg.hello",
                _ => return Some(hi),
            };
            Some(format!("{hi} {}", d.tr(then)))
        });
        words.flatten().unwrap_or_default()
    }

    pub fn lang(&self) -> String {
        lock(&self.held).lang.clone()
    }

    /// Kept across starts, and after the phone is disconnected.
    pub fn set_lang(&self, lang: &str) {
        self.change(|h, rows| {
            h.lang = lang.to_string();
            rows.put(K_LANG, &h.lang);
        });
    }

    /// A word of the app, its blanks filled. A phrase with a count (`count`, or
    /// `n`) takes that count's form.
    pub fn tr(&self, key: &str, blanks: &[(String, String)]) -> String {
        let lang = self.lang();
        let counted = blanks
            .iter()
            .find(|(name, _)| name == "count" || name == "n")
            .and_then(|(_, n)| n.trim().parse::<i64>().ok());
        let words = match counted {
            Some(n) => i18n::tr_count(&lang, key, n),
            None => i18n::tr(&lang, key),
        };
        let blanks: Vec<(&str, &str)> = blanks.iter().map(|(n, v)| (&**n, &**v)).collect();
        fill(&words, &blanks)
    }
}

// ── Inside ──────────────────────────────────────────────────────────────────

impl Held {
    /// The evening on the screen: the made-up one, else the last answer with
    /// the words that wait laid over it.
    fn draw<R>(&self, clocks: Clocks, f: impl FnOnce(&Draw<'_>) -> R) -> Option<R> {
        let none = BTreeMap::new();
        let draw = match (&self.demo, &self.kept) {
            (Some(evening), _) => {
                let now = madar_time::wire::from_unix_millis(clocks.face);
                Draw::new(
                    evening,
                    &none,
                    now.unwrap_or(evening.server_time),
                    &self.lang,
                )
            }
            (None, Some(k)) => Draw::new(&k.state, &self.words, k.now(clocks), &self.lang),
            (None, None) => return None,
        };
        Some(f(&draw))
    }

    /// Before a new list takes the place of the last one: the cash the rider
    /// holds for what is not theirs any more. The shop may cancel an order they
    /// were just paid for, and the list would only say "bring it back".
    fn keep_took(&mut self, new: &AppState, rows: &mut Rows) {
        let listed = |id: &Uuid| new.orders.iter().find(|n| n.stop.order_id == *id);
        let mut found: Vec<(Uuid, Took)> = Vec::new();
        let mut keep = |id: Uuid, number: &str, word: Option<&DoorWord>, amount, cancelled| {
            let handed = word.is_some_and(|w| w.outcome == Outcome::Delivered.as_str());
            if amount > 0 || (cancelled && handed) {
                let took = Took {
                    number: number.to_string(),
                    amount,
                    cancelled,
                    at: new.server_time,
                };
                found.push((id, took));
            }
        };
        for (id, w) in &self.words {
            let cancelled = match (listed(id), w.over.as_deref()) {
                (Some(n), _) if n.stop.cancelled => true,
                // On this trip or the next: the list asks for its money.
                (Some(_), _) => continue,
                // Its own answer will say how the trip ended.
                (None, None) => continue,
                // The cashier has that money.
                (None, Some(SOLD)) => continue,
                (None, Some(why)) => why == CANCELLED,
            };
            keep(*id, &w.number, w.word.as_ref(), w.cash, cancelled);
        }
        // The shop had their word, and cancelled the order since.
        if let Some(k) = &self.kept {
            let none = BTreeMap::new();
            let d = Draw::new(&k.state, &none, new.server_time, &self.lang);
            for o in k.state.orders.iter().filter(|o| !o.stop.cancelled) {
                let id = o.stop.order_id;
                if !self.words.contains_key(&id) && listed(&id).is_some_and(|n| n.stop.cancelled) {
                    let word = o.door.as_ref();
                    let amount = word.map_or(0, |w| d.cash_of(o, w));
                    keep(id, &o.stop.number, word, amount, true);
                }
            }
        }
        self.took.retain(|id, t| {
            let settled = new.counts.iter().any(|c| c.at > t.at);
            let theirs_again = listed(id).is_some_and(|n| !n.stop.cancelled);
            let old = new.server_time - t.at >= Duration::hours(CUSTOMERS_HOURS);
            let keep = !settled && !old && !theirs_again;
            if !keep {
                rows.delete(&format!("{K_TOOK}{id}"));
            }
            keep
        });
        for (id, took) in found {
            rows.put(&format!("{K_TOOK}{id}"), &took);
            self.took.insert(id, took);
        }
    }

    /// The line over the list, when it may be old or what waits is not safe.
    fn note(&self, clocks: Clocks, checked_at: Option<&str>) -> Option<String> {
        if self.demo.is_some() {
            return None;
        }
        let tr = |key: &str| i18n::tr(&self.lang, key);
        if self.full && !self.words.is_empty() {
            return Some(tr("tayar.list.full"));
        }
        let slow = self
            .asking
            .is_some_and(|since| clocks.running - since >= SLOW_ASK);
        let old = self
            .kept
            .as_ref()
            .is_some_and(|k| k.now(clocks) - k.state.server_time > OLD);
        if self.silent.is_none() && !(slow && old) {
            return None;
        }
        let as_of = checked_at.map(|t| fill(&tr("tayar.list.as_of"), &[("time", t)]));
        let words: Vec<String> = [self.silent.map(tr), as_of].into_iter().flatten().collect();
        (!words.is_empty()).then(|| words.join(" "))
    }
}

impl Tayar {
    fn clocks(&self) -> Clocks {
        let phone = Clocks {
            running: crate::dawam::boot_ms(),
            face: OffsetDateTime::now_utc().unix_millis(),
        };
        #[cfg(test)]
        let phone = {
            let more = *lock(&self.skew);
            Clocks {
                running: phone.running + more.running,
                face: phone.face + more.face,
            }
        };
        phone
    }

    /// A rider is connected, and this is not the demo.
    fn is_live(&self) -> bool {
        self.api.has_bearer() && lock(&self.held).demo.is_none()
    }

    fn refuse(&self, key: &str) -> TayarRefusal {
        TayarRefusal {
            words: i18n::tr(&self.lang(), key),
            lost: false,
        }
    }

    fn refusal(&self, no: &No) -> TayarRefusal {
        TayarRefusal {
            lost: no.lost(),
            ..self.refuse(no.key())
        }
    }

    /// Changes what is held, then writes it down.
    fn change<R>(&self, f: impl FnOnce(&mut Held, &mut Rows) -> R) -> R {
        let _writing = lock(&self.file);
        let mut rows = Rows::default();
        let out = f(&mut lock(&self.held), &mut rows);
        // A full phone keeps nothing; what is in hand still goes to the shop,
        // and the list says so until it did.
        let wrote = self.store.kv_atomic(|| {
            for (key, value) in &rows.0 {
                match value {
                    Some(json) => self.store.kv_put(key, json)?,
                    None => self.store.kv_delete(key)?,
                }
            }
            Ok(())
        });
        lock(&self.held).full = wrote.is_err();
        out
    }

    /// What is deleted is overwritten in the file, and still in its journal
    /// until this.
    fn scrub(&self) {
        let _ = self.store.with_conn(|c| {
            c.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()))?;
            Ok(())
        });
    }

    /// The phone changes hands: to the rider `token` belongs to, or to nobody.
    /// Nothing of the last one's customers stays, in memory or in the file. The
    /// language does, and the map, which names nobody. `turn`: only if the
    /// phone has not changed hands since. `ended`: why, for the scan screen.
    fn hand_over(&self, turn: Option<u64>, ended: Option<&str>, token: Option<String>) {
        let _writing = lock(&self.file);
        let mut seed = Rows::default();
        {
            let mut h = lock(&self.held);
            if turn.is_some_and(|t| t != h.turn) {
                return;
            }
            self.api.set_bearer(token);
            let map = h.map.take().map(|m| KeptMap { ours: false, ..m });
            if let Some(m) = &map {
                seed.put(K_MAP, m);
            }
            *h = Held {
                lang: std::mem::take(&mut h.lang),
                push: h.push.take(),
                turn: h.turn + 1,
                ended: ended.map(str::to_string),
                map,
                ..Held::default()
            };
        }
        if let Some(why) = ended {
            seed.put(K_ENDED, &why);
        }
        if let Some(lang) = read::<String>(&self.store, K_LANG) {
            seed.put(K_LANG, &lang);
        }
        let seed: Vec<(&str, &str)> = seed
            .0
            .iter()
            .filter_map(|(k, v)| Some((k.as_str(), v.as_deref()?)))
            .collect();
        let _ = self.store.wipe_all(&seed);
        self.scrub();
    }

    /// A phone that hears nothing does not keep customers for ever.
    fn forget_old_customers(&self) {
        let clocks = self.clocks();
        let due = |h: &Held| {
            h.kept.as_ref().is_some_and(|k| {
                k.now(clocks) - k.state.server_time > Duration::hours(CUSTOMERS_HOURS)
                    && k.state.orders.iter().any(|o| o.stop.customer.is_some())
            })
        };
        if !due(&lock(&self.held)) {
            return;
        }
        self.change(|h, rows| {
            if let Some(k) = &mut h.kept {
                for o in &mut k.state.orders {
                    o.stop.customer = None;
                }
                rows.put(K_STATE, k);
            }
        });
        self.scrub();
    }

    /// One call. The answer that the shop disconnected this phone ends
    /// everything here, whichever call hears it.
    async fn call(&self, method: Method, path: &str, body: Option<Value>) -> Result<String, No> {
        let turn = lock(&self.held).turn;
        let answer = self.api.send_json_raw(method, path, body.as_ref()).await;
        answer.map_err(|(_, said)| {
            let no = No::read(said);
            if no.signed_out() {
                self.hand_over(Some(turn), Some("tayar.ended"), None);
            }
            no
        })
    }

    /// Asks how things stand.
    async fn ask(&self) {
        let since = self.clocks().running;
        let turn = {
            let mut h = lock(&self.held);
            h.asking = Some(since);
            h.turn
        };
        let answer = self.call(Method::GET, "/rider/state", None).await;
        lock(&self.held).asking = None;
        self.heard(turn, answer.as_deref(), None);
    }

    /// The answer to an ask about the list, or why none came. `true`: it is what
    /// the list shows now.
    fn heard(&self, turn: u64, answer: Result<&str, &No>, word: Option<(Uuid, &Waiting)>) -> bool {
        let why = match answer.map(serde_json::from_str) {
            Ok(Ok(state)) => return self.keep(turn, state, word),
            // Something on the way answered in the server's place.
            Ok(Err(_)) => No::silence().list_key(),
            Err(no) => no.list_key(),
        };
        let mut h = lock(&self.held);
        if h.turn == turn {
            h.silent = Some(why);
        }
        false
    }

    /// Puts an answer on the screen and in the file, unless one given later is
    /// there already. `word`: what it answers, so what it has. That word is
    /// done with only here: until an answer that has it is drawn, it is laid
    /// over the list and sent again.
    fn keep(&self, turn: u64, state: AppState, word: Option<(Uuid, &Waiting)>) -> bool {
        let came = self.clocks();
        let mut gone = false;
        let kept = self.change(|h, rows| {
            if h.turn != turn {
                return false;
            }
            h.silent = None;
            if let Some(k) = &h.kept {
                let behind = k.state.server_time - state.server_time;
                if behind.is_positive() && behind < LATE {
                    return false;
                }
                let still = |o: &AppOrder| {
                    let same = |n: &&AppOrder| n.stop.order_id == o.stop.order_id;
                    let now = state.orders.iter().find(same);
                    now.is_some_and(|n| n.stop.customer.is_some())
                };
                let had = |o: &&AppOrder| o.stop.customer.is_some();
                gone = !k.state.orders.iter().filter(had).all(still);
            }
            h.keep_took(&state, rows);
            // A word is about one trip: once the order is cancelled, or out
            // again, it is about nothing. One whose order is on no list is still
            // sent: the answer says how the trip ended.
            let done = |id: &Uuid, w: &Waiting| {
                let on = state.orders.iter().find(|o| o.stop.order_id == *id);
                w.over.is_some()
                    || word == Some((*id, w))
                    || on.is_some_and(|o| o.stop.cancelled || o.out_at != w.out_at)
            };
            h.words.retain(|id, w| {
                let keep = !done(id, w);
                if !keep {
                    rows.delete(&format!("{K_WORD}{id}"));
                }
                keep
            });
            if let (Some(mine), Some(theirs)) = (&mut h.map, &state.map) {
                if !mine.ours && mine.etag == theirs.etag {
                    mine.ours = true;
                    rows.put(K_MAP, mine);
                }
            }
            let k = Kept {
                state,
                came,
                live: true,
            };
            rows.put(K_STATE, &k);
            h.kept = Some(k);
            true
        });
        if gone {
            self.scrub();
        }
        kept
    }

    /// Keeps a word about an order: `make` says it, or the key of why not. In
    /// the demo the shop has it at once.
    fn keep_word(
        &self,
        order_id: &str,
        make: impl for<'a> FnOnce(&Draw<'a>, &'a AppOrder) -> Result<Option<DoorWord>, &'static str>,
    ) -> Result<(), TayarRefusal> {
        let clocks = self.clocks();
        let gone = self.refuse("tayar.err.gone");
        self.change(|h, rows| {
            let made = h.draw(clocks, |d| {
                let o = d.order(order_id).ok_or_else(|| gone.clone())?;
                let refuse = |key: &str| TayarRefusal {
                    words: fill(&d.tr(key), &[("total", &d.money(o.total))]),
                    lost: false,
                };
                if o.stop.cancelled {
                    return Err(refuse("tayar.err.cancelled"));
                }
                let word = make(d, o).map_err(refuse)?;
                // The same again: the first tap says when it was.
                if d.spoken(o).map(|s| s.word) == word.as_ref() {
                    return Ok(None);
                }
                let w = Waiting {
                    out_at: o.out_at,
                    n: d.next_n(o),
                    tapped: d.now,
                    number: o.stop.number.clone(),
                    cash: word.as_ref().map_or(0, |w| d.cash_of(o, w)),
                    word,
                    over: None,
                };
                Ok(Some((o.stop.order_id, w)))
            });
            let Some((id, w)) = made.unwrap_or_else(|| Err(gone.clone()))? else {
                return Ok(());
            };
            match &mut h.demo {
                Some(evening) => {
                    let order = |o: &&mut AppOrder| o.stop.order_id == id;
                    if let Some(o) = evening.orders.iter_mut().find(order) {
                        o.door = w.word;
                        o.door_at = Some(w.tapped);
                    }
                }
                None => {
                    rows.put(&format!("{K_WORD}{id}"), &w);
                    h.words.insert(id, w);
                }
            }
            Ok(())
        })
    }

    /// The oldest word that did not go yet in this pass, and how long ago it
    /// was tapped.
    fn next_word(&self, went: &BTreeMap<Uuid, Waiting>) -> Option<(u64, Uuid, Waiting, i64)> {
        let clocks = self.clocks();
        let h = lock(&self.held);
        let now = h.kept.as_ref()?.now(clocks);
        let (id, w) = h
            .words
            .iter()
            .filter(|(id, w)| w.over.is_none() && went.get(id) != Some(w))
            .min_by_key(|(_, w)| w.tapped)?;
        let ago = (now - w.tapped).whole_milliseconds().max(0);
        let ago = i64::try_from(ago).unwrap_or(i64::MAX);
        Some((h.turn, *id, w.clone(), ago))
    }

    /// One pass over the words, the oldest tap first. Each goes once, and again
    /// when it was changed on the way. A pass that is already on its way is
    /// waited for, so two words about one order never cross.
    async fn send_words(&self) -> Pass {
        let _one = self.sending.lock().await;
        let mut went = BTreeMap::new();
        let mut pass = Pass::Quiet;
        while let Some((turn, id, w, ago_ms)) = self.next_word(&went) {
            went.insert(id, w.clone());
            let input = json!(DoorInput {
                out_at: w.out_at,
                n: w.n,
                word: w.word.clone(),
                ago_ms,
            });
            let path = format!("/rider/orders/{id}/door");
            match self.call(Method::PUT, &path, Some(input)).await {
                Ok(text) => {
                    let drawn = self.heard(turn, Ok(&text), Some((id, &w)));
                    pass = if drawn { Pass::Drawn } else { Pass::Ask };
                }
                Err(no) if no.signed_out() => return Pass::Stop,
                Err(no) if no.is_final() => {
                    self.is_over(turn, id, &w, no.why);
                    pass = Pass::Ask;
                }
                Err(no) if no.status == 0 => {
                    self.heard(turn, Err(&no), None);
                    return Pass::Stop;
                }
                // The server is in trouble: this one stays for the next pass.
                Err(_) => {}
            }
        }
        pass
    }

    /// The server will never take this word, and `why`. The list is asked for
    /// next. A word said since is another.
    fn is_over(&self, turn: u64, id: Uuid, w: &Waiting, why: String) {
        self.change(|h, rows| {
            let same = h.turn == turn;
            if let Some(mine) = h.words.get_mut(&id).filter(|mine| same && *mine == w) {
                mine.over = Some(why);
                rows.put(&format!("{K_WORD}{id}"), mine);
            }
        });
    }

    /// Says where to ring this phone, when the server does not know yet: a new
    /// token, or another language.
    async fn tell_push(&self) -> Result<(), No> {
        let (turn, token, lang) = {
            let h = lock(&self.held);
            let Some(token) = h.push.clone() else {
                return Ok(());
            };
            let want = (token, h.lang.clone());
            if h.push_told.as_ref() == Some(&want) {
                return Ok(());
            }
            (h.turn, want.0, want.1)
        };
        let input = json!(PushInput {
            token: token.clone(),
            lang: lang.clone(),
        });
        let answer = self.call(Method::PUT, "/rider/push", Some(input)).await;
        // Refused for good, it is not worth asking again every few seconds. A
        // shop that is off for a while is not that.
        let settled = |no: &No| matches!(no.status, 400 | 422);
        if answer.as_ref().err().is_none_or(settled) {
            let mut h = lock(&self.held);
            if h.turn == turn {
                h.push_told = Some((token, lang));
            }
        }
        answer.map(|_| ())
    }

    fn map_path(&self, h: &Held) -> Option<String> {
        let map = h.map.as_ref().filter(|m| m.ours && h.demo.is_none())?;
        let path = self.dir.as_ref()?.join(&map.file);
        Some(path.to_string_lossy().into_owned())
    }

    /// Maps nobody will open again. The one on its way stays: the rest of it is
    /// asked for next.
    fn sweep_maps(&self) {
        let Some(dir) = &self.dir else { return };
        let keep: Vec<String> = {
            let h = lock(&self.held);
            let next = h.kept.as_ref().and_then(|k| k.state.map.as_ref());
            let ours = h.map.as_ref().map(|m| m.file.clone());
            ours.into_iter()
                .chain(next.map(|m| map_name(&m.etag)))
                .collect()
        };
        for f in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let name = f.file_name().to_string_lossy().into_owned();
            let whole = name.replace(".part", ".pmtiles");
            if name.starts_with("map-") && !keep.contains(&whole) {
                let _ = std::fs::remove_file(f.path());
            }
        }
    }

    /// The branch's map, whole or not at all. A rider opens the app for ten
    /// seconds at a time: what came stays beside it (`.part`), and next time
    /// only the rest is asked for. It goes by the client that waits as long as
    /// something comes.
    async fn download(&self, map: &AppMap, to: &Path) -> Result<(), No> {
        let part = to.with_extension("part");
        let have = std::fs::metadata(&part).map_or(0, |m| m.len());
        let c = self.api.config();
        let url = format!("{}/rider/map", c.base_path);
        let mut ask = self.api.stream_client().get(url);
        if let Some(token) = c.bearer_access_token {
            ask = ask.bearer_auth(token);
        }
        if have > 0 {
            // If it is still the same file. Else all of the new one comes.
            ask = ask
                .header(RANGE, format!("bytes={have}-"))
                .header(IF_RANGE, &map.etag);
        }
        let mut answer = ask.send().await.map_err(|_| No::silence())?;
        let status = answer.status().as_u16();
        let rest = status == 206;
        if !rest && status != 200 {
            // 416: there is no more of it, so what is here is not it.
            if status == 416 {
                let _ = std::fs::remove_file(&part);
            }
            let body = answer.text().await.ok();
            return Err(No::read(body.map(|b| (status, b))));
        }
        let saved = async {
            let mut first = Vec::new();
            while !rest && first.len() < MAP_BEGINS.len() {
                match answer.chunk().await.map_err(io::Error::other)? {
                    Some(some) => first.extend_from_slice(&some),
                    None => break,
                }
            }
            // A page some Wi-Fi put in its place is not a map, and takes
            // nothing away from what is here.
            if !rest && !first.starts_with(MAP_BEGINS) {
                return Err(io::Error::other("not a map"));
            }
            let mut file = std::fs::OpenOptions::new()
                .create(true)
                .append(rest)
                .write(true)
                .truncate(!rest)
                .open(&part)?;
            file.write_all(&first)?;
            while let Some(some) = answer.chunk().await.map_err(io::Error::other)? {
                file.write_all(&some)?;
            }
            file.sync_all()?;
            if file.metadata()?.len() != map.bytes.unsigned_abs() {
                // Another version came down under this one's name.
                std::fs::remove_file(&part)?;
                return Err(io::Error::other("another map"));
            }
            std::fs::rename(&part, to)
        };
        let saved: io::Result<()> = saved.await;
        saved.map_err(|_| No::silence())
    }
}

#[cfg(test)]
#[path = "tayar_tests.rs"]
mod tests;
