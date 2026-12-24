//! What the riders' app asks of its core, one method for one.
//!
//! Rules (docs/reference/frbDesign.md): methods take `&self` ONLY (the core is
//! interior-mutable); what calls out is `async`; `#[frb(sync)]` is for reads
//! from memory made while a screen is drawn.
use std::sync::Arc;

use flutter_rust_bridge::frb;
use madar_core::tayar::{Phone, Tayar};

pub use madar_core::tayar::{
    TayarBagLine, TayarBringKind, TayarBringLine, TayarCount, TayarMethod, TayarPicture, TayarRoad,
    TayarSaid, TayarStop, TayarStopState, TayarWord,
};

// ── The core's records, field for field ─────────────────────────────────────

#[frb(mirror(TayarStopState))]
pub enum _TayarStopState {
    ToDo,
    Delivered,
    NotDelivered,
    Cancelled,
}

#[frb(mirror(TayarBagLine))]
pub struct _TayarBagLine {
    pub qty: i64,
    pub name: String,
}

#[frb(mirror(TayarSaid))]
pub struct _TayarSaid {
    pub delivered: bool,
    pub method: Option<String>,
    pub method_label: Option<String>,
    pub cash_minor: Option<i64>,
    pub reason: Option<String>,
    pub reason_label: Option<String>,
    pub at: String,
    pub sent: bool,
}

#[frb(mirror(TayarWord))]
pub struct _TayarWord {
    pub delivered: bool,
    pub method: Option<String>,
    pub cash_minor: Option<i64>,
    pub reason: Option<String>,
}

#[frb(mirror(TayarStop))]
pub struct _TayarStop {
    pub id: String,
    pub number: String,
    pub state: TayarStopState,
    pub name: Option<String>,
    pub phone: Option<String>,
    pub address: Option<String>,
    pub landmark: Option<String>,
    pub note: Option<String>,
    pub lat: Option<f64>,
    pub lng: Option<f64>,
    pub lines: Vec<TayarBagLine>,
    pub total_minor: i64,
    pub collect_minor: i64,
    pub collect_label: String,
    pub paid: bool,
    pub said_method: Option<String>,
    pub said_label: Option<String>,
    pub left_at: String,
    pub word: Option<TayarSaid>,
}

#[frb(mirror(TayarMethod))]
pub struct _TayarMethod {
    pub name: String,
    pub label: String,
    pub is_cash: bool,
}

#[frb(mirror(TayarBringKind))]
pub enum _TayarBringKind {
    Cash,
    NotCash,
    Bag,
    StillOut,
}

#[frb(mirror(TayarBringLine))]
pub struct _TayarBringLine {
    pub order_id: String,
    pub number: String,
    pub kind: TayarBringKind,
    pub what: String,
    pub amount_label: String,
}

#[frb(mirror(TayarCount))]
pub struct _TayarCount {
    pub id: String,
    pub title: String,
    pub detail: String,
    pub short: Option<String>,
}

#[frb(mirror(TayarPicture))]
pub struct _TayarPicture {
    pub connected: bool,
    pub demo: bool,
    pub ended: Option<String>,
    pub rider: String,
    pub shop: String,
    pub shop_phone: Option<String>,
    pub shop_lat: Option<f64>,
    pub shop_lng: Option<f64>,
    pub online: bool,
    pub checked_at: Option<String>,
    pub note: Option<String>,
    pub notices: Vec<String>,
    pub unsent: i64,
    pub stops: Vec<TayarStop>,
    pub bring_label: String,
    pub bring_minor: i64,
    pub bring: Vec<TayarBringLine>,
    pub still_label: String,
    pub still_minor: i64,
    pub done_today: i64,
    pub counts: Vec<TayarCount>,
    pub methods: Vec<TayarMethod>,
    pub map_path: Option<String>,
    pub newer: Option<String>,
}

#[frb(mirror(TayarRoad))]
pub struct _TayarRoad {
    pub points: Vec<(f64, f64)>,
    pub meters: f64,
    pub seconds: f64,
}

/// The core's refusal, already in the rider's words.
#[derive(Debug)]
pub struct TayarRefusal {
    pub words: String,
    /// No answer came: nothing is known to be wrong but the signal.
    pub lost: bool,
}

impl From<madar_core::tayar::TayarRefusal> for TayarRefusal {
    fn from(r: madar_core::tayar::TayarRefusal) -> Self {
        TayarRefusal {
            words: r.words,
            lost: r.lost,
        }
    }
}

// ── The calls ───────────────────────────────────────────────────────────────

#[frb(opaque)]
pub struct TayarBridge {
    inner: Arc<Tayar>,
}

impl TayarBridge {
    /// Opens what the phone holds, in a folder of the app's own.
    ///
    /// ONE core per folder in the process: a second Flutter engine (a push
    /// handled in the background, a hot restart) must work through the same
    /// core, never through two over one file.
    pub fn open(
        dir: String,
        base_url: String,
        lang: String,
        install_id: String,
        platform: String,
        model: Option<String>,
        app_version: Option<String>,
    ) -> Result<TayarBridge, TayarRefusal> {
        use std::collections::HashMap;
        use std::sync::{Mutex, OnceLock, Weak};
        static CORES: OnceLock<Mutex<HashMap<String, Weak<Tayar>>>> = OnceLock::new();
        let mut cores = CORES
            .get_or_init(Default::default)
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let open = cores.get(&dir).and_then(Weak::upgrade);
        if let Some(inner) = open.filter(|_| !dir.is_empty()) {
            return Ok(TayarBridge { inner });
        }
        let phone = Phone {
            install_id,
            platform,
            model,
            app_version,
        };
        let inner = Tayar::open(&dir, &base_url, &lang, phone).map_err(|e| TayarRefusal {
            words: e.to_string(),
            lost: false,
        })?;
        cores.insert(dir, Arc::downgrade(&inner));
        Ok(TayarBridge { inner })
    }

    /// The phone's token, out of its vault. Never kept by the core.
    #[frb(sync)]
    pub fn set_token(&self, token: Option<String>) {
        self.inner.set_token(token);
    }

    #[frb(sync)]
    pub fn picture(&self) -> TayarPicture {
        self.inner.picture()
    }

    /// Answers the token, for the phone's vault.
    pub async fn connect(&self, code: String) -> Result<String, TayarRefusal> {
        Ok(self.inner.connect(code).await?)
    }

    #[frb(sync)]
    pub fn start_demo(&self) {
        self.inner.start_demo();
    }

    pub async fn leave(&self) {
        self.inner.leave().await;
    }

    /// `true`: the picture changed.
    pub async fn refresh(&self) -> bool {
        self.inner.refresh().await
    }

    /// Kept once this is done; [`Self::flush`] sends it.
    pub fn say(&self, order_id: String, word: TayarWord) -> Result<(), TayarRefusal> {
        Ok(self.inner.say(&order_id, word)?)
    }

    pub fn unsay(&self, order_id: String) -> Result<(), TayarRefusal> {
        Ok(self.inner.unsay(&order_id)?)
    }

    #[frb(sync)]
    pub fn rest_label(&self, order_id: String, cash_minor: i64) -> Option<String> {
        self.inner.rest_label(&order_id, cash_minor)
    }

    /// `true`: the picture changed.
    pub async fn flush(&self) -> bool {
        self.inner.flush().await
    }

    pub async fn road(
        &self,
        order_id: String,
        lat: f64,
        lng: f64,
    ) -> Result<TayarRoad, TayarRefusal> {
        Ok(self.inner.road(&order_id, lat, lng).await?)
    }

    /// The path of the branch's map on this phone; `None`: the shop has none.
    pub async fn fetch_map(&self) -> Result<Option<String>, TayarRefusal> {
        Ok(self.inner.fetch_map().await?)
    }

    pub async fn register_push(&self, token: String) -> Result<(), TayarRefusal> {
        Ok(self.inner.register_push(token).await?)
    }

    #[frb(sync)]
    pub fn message_for(&self, order_id: String, kind: String) -> String {
        self.inner.message_for(&order_id, &kind)
    }

    #[frb(sync)]
    pub fn lang(&self) -> String {
        self.inner.lang()
    }

    #[frb(sync)]
    pub fn set_lang(&self, lang: String) {
        self.inner.set_lang(&lang);
    }

    /// `blanks`: name and value of each `{blank}`.
    #[frb(sync)]
    pub fn tr(&self, key: String, blanks: Vec<(String, String)>) -> String {
        self.inner.tr(&key, &blanks)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn open(dir: &str) -> TayarBridge {
        TayarBridge::open(
            dir.into(),
            "http://127.0.0.1:9".into(),
            "en".into(),
            "an install".into(),
            "android".into(),
            None,
            None,
        )
        .unwrap()
    }

    #[test]
    fn one_core_for_one_folder_in_the_process() {
        let dir = std::env::temp_dir().join(format!("tayar-bridge-{}", std::process::id()));
        let path = dir.to_string_lossy().into_owned();
        let (app, second) = (open(&path), open(&path));
        assert!(Arc::ptr_eq(&app.inner, &second.inner));
        let elsewhere = open(&dir.join("other").to_string_lossy());
        assert!(!Arc::ptr_eq(&app.inner, &elsewhere.inner));
        let (a, b) = (open(""), open(""));
        assert!(!Arc::ptr_eq(&a.inner, &b.inner), "in memory: never shared");
        drop((app, second, elsewhere));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
