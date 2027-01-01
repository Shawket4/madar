//! HTTP layer — the one place the typed `madar-api` reqwest client is driven
//! (PLAN §R4 `net/`). Everything above this boundary speaks `CoreError`, never a
//! reqwest/serde/HTTP detail.
//!
//! Responsibilities:
//!   - own the shared connection-pooled `reqwest::Client` (one per core),
//!   - mint a `madar_api::Configuration` per call with the live bearer token,
//!   - translate the generated client's `Error<T>` into the coarse `CoreError`
//!     the host reacts to (§7.6).
//!
//! Idempotency-key injection (X-Idempotency-Key on outbox-mutation replays)
//! lands with the cart/checkout module that needs it — the header name is
//! verified against the backend there, not guessed here.

use madar_time::ext::*;
use std::sync::{Arc, RwLock};
use std::time::Duration;

use madar_api::apis::configuration::Configuration;
use madar_api::apis::Error as ApiError;

use crate::error::{CoreError, CoreResult};

/// The TLS config every backend request rides on: rustls with the **ring** crypto
/// provider and the bundled Mozilla CA roots (`webpki-roots`). reqwest 0.13's stock
/// `rustls` feature would drag in aws-lc-rs (needs cmake to cross-compile) plus
/// `rustls-platform-verifier` (needs Android `Context`/JNI init), so we enable
/// `rustls-no-provider` and hand reqwest a fully-built config here instead. Result:
/// pure-Rust, cross-compiles clean to Android/iOS, same trust anchors everywhere —
/// no OpenSSL and no platform cert-store wiring.
/// (`pub(crate)` so `crate::obs`'s envelope uploader rides the exact same trust
/// anchors as the API client — one TLS story for the whole core.)
pub(crate) fn default_tls_config() -> rustls::ClientConfig {
    let mut roots = rustls::RootCertStore::empty();
    roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
        .with_safe_default_protocol_versions()
        .expect("ring provider supports rustls' default protocol versions")
        .with_root_certificates(roots)
        .with_no_client_auth()
}

/// The single HTTP client the core talks to the backend through. Cheap to clone
/// the inner `reqwest::Client` (it's `Arc`-backed), so every call gets a fresh
/// `Configuration` over the same pool.
pub struct ApiClient {
    base_url: String,
    user_agent: String,
    /// The device id + app version the default headers were built from, kept so
    /// a reconfigure wipe can rebuild both clients under a NEW device id.
    app_version: Option<String>,
    device_id: RwLock<Option<String>>,
    /// The Dawam staff app's phone binding (`X-Staff-Device`), sent on every
    /// call once an OTP sign-in hands one out.
    staff_device: RwLock<Option<String>>,
    /// When the staff token runs out (epoch ms), so a call refreshes it first.
    staff_expires_ms: RwLock<Option<i64>>,
    /// One `/auth/staff/refresh` at a time: parallel calls that all hit
    /// `TOKEN_EXPIRED` share the first one's new token.
    staff_refresh: tokio::sync::Mutex<()>,
    /// The last signed server time a staff response carried (`X-Dawam-Time`),
    /// with the phone's time-since-boot and wall clock when it arrived: what
    /// an offline punch is dated from (CL-11).
    staff_anchor: RwLock<Option<StaffAnchor>>,
    http: RwLock<reqwest::Client>,
    /// A SECOND client for long-lived SSE streams (the realtime bus). Identical TLS
    /// to `http`, but built WITHOUT the 20s total `timeout` — that timeout would
    /// sever an idle event stream every 20s. Instead a 60s `read_timeout` detects a
    /// genuinely dead connection (the backend pings every 20s, so 60s of silence
    /// means the link is gone). See `open_stream`.
    stream_http: RwLock<reqwest::Client>,
    /// Live access token, swapped on login / refresh / logout. `None` = no
    /// bearer (unauthenticated or offline-unlocked). `Arc`-shared so the spawned
    /// SSE supervisor task reads the SAME live token without holding the core.
    bearer: Arc<RwLock<Option<String>>>,
    /// Server-vs-device clock skew in SECONDS, SHARED with the core. Every response
    /// that carries a `Date` header refreshes it (mirrors Flutter's per-response
    /// `TimeUtils.updateFromHeaders`), so `corrected_now` stays aligned to the
    /// server clock between heartbeats — not just on the ping/login.
    clock_skew: Arc<std::sync::atomic::AtomicI64>,
    /// The device's clock less its time since boot when somebody who knows last
    /// said what time it is (`i64::MIN`: nobody since the app started). While
    /// the two still differ by the same, nobody has touched the clock.
    clock_heard: std::sync::atomic::AtomicI64,
    /// It was another device of the shop that said it.
    clock_told: std::sync::atomic::AtomicBool,
    /// This build understands the server's "update required" (`updates.rs`):
    /// every call says so in `X-Madar-Capabilities`, so the server may answer
    /// it 426 instead of only a header.
    upgrade_capable: std::sync::atomic::AtomicBool,
}

impl ApiClient {
    pub fn new(
        base_url: String,
        clock_skew: Arc<std::sync::atomic::AtomicI64>,
    ) -> CoreResult<Self> {
        Self::with_device(base_url, clock_skew, None, None)
    }

    /// The client every request of this install goes through, carrying the
    /// tills-rework identity headers (TILLS_CONTRACT §2.0): `X-Madar-Device` (the
    /// install UUID) and `X-Madar-Client` (`pos/<semver> (<platform>)`). Bodies are
    /// negotiated compressed (`Accept-Encoding: br, gzip`, decoded by reqwest).
    pub fn with_device(
        base_url: String,
        clock_skew: Arc<std::sync::atomic::AtomicI64>,
        device_id: Option<String>,
        app_version: Option<&str>,
    ) -> CoreResult<Self> {
        let user_agent = if crate::EDITION {
            client_header(app_version)
        } else {
            format!("madar-core/{}", env!("CARGO_PKG_VERSION"))
        };
        let (http, stream_http) =
            build_clients(&user_agent, device_id.as_deref(), app_version, None)?;
        Ok(Self {
            base_url,
            user_agent,
            app_version: app_version.map(str::to_string),
            device_id: RwLock::new(device_id),
            staff_device: RwLock::new(None),
            staff_expires_ms: RwLock::new(None),
            staff_refresh: tokio::sync::Mutex::new(()),
            staff_anchor: RwLock::new(None),
            http: RwLock::new(http),
            stream_http: RwLock::new(stream_http),
            bearer: Arc::new(RwLock::new(None)),
            clock_skew,
            clock_heard: std::sync::atomic::AtomicI64::new(i64::MIN),
            clock_told: std::sync::atomic::AtomicBool::new(false),
            upgrade_capable: std::sync::atomic::AtomicBool::new(false),
        })
    }

    /// A self-contained, cloneable handle the SSE supervisor task owns (it outlives
    /// the call and can't hold the core). Carries the streaming client, base URL,
    /// and the SHARED live-bearer `Arc`, so reconnects pick up login/refresh/logout
    /// token swaps. See `crate::realtime`.
    pub fn realtime_client(&self) -> crate::realtime::RealtimeClient {
        crate::realtime::RealtimeClient::new(
            self.base_url.clone(),
            self.stream_http
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .clone(),
            self.bearer.clone(),
        )
    }

    /// Refresh the shared clock skew from a response's `Date` header (server epoch
    /// minus device now, in seconds). No-op when the header is absent/unparseable,
    /// so a proxy that strips it never corrupts the skew. Called on EVERY response
    /// the raw client handles (login, `/sync/replay` drain, catalog) — keeping the
    /// recorded-time correction continuously fresh, like Flutter's interceptor.
    fn observe_clock(&self, resp: &reqwest::Response) {
        if resp
            .headers()
            .get(header::UPGRADE)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.eq_ignore_ascii_case("required"))
        {
            crate::updates::note_server_upgrade(None);
        }
        if let Some(signed) = resp
            .headers()
            .get(DAWAM_TIME_HEADER)
            .and_then(|v| v.to_str().ok())
            .filter(|v| !v.is_empty())
        {
            *self.staff_anchor.write().unwrap_or_else(|e| e.into_inner()) = Some(StaffAnchor {
                signed: signed.to_string(),
                boot_ms: crate::dawam::boot_ms(),
                wall_ms: madar_time::OffsetDateTime::now_utc().unix_millis(),
            });
        }
        if let Some(server_epoch) = resp
            .headers()
            .get(reqwest::header::DATE)
            .and_then(|v| v.to_str().ok())
            .and_then(parse_http_date)
        {
            let skew =
                server_epoch.saturating_sub(madar_time::OffsetDateTime::now_utc().unix_timestamp());
            // Clamp so one bogus/proxy `Date` header can't poison the shared skew
            // (or overflow the ×1000 ms math that re-bases queued timestamps).
            let skew = self.note_clock_heard(skew);
            self.clock_skew
                .store(skew, std::sync::atomic::Ordering::Relaxed);
        }
    }

    /// The server said the time, and this device's clock is `skew` seconds
    /// behind it: how far it is taken to be. One too far off to be believed says
    /// nothing, and does not undo what another device of the shop told this one.
    fn note_clock_heard(&self, skew: i64) -> i64 {
        use std::sync::atomic::Ordering::Relaxed;
        let taken = clamp_skew(skew);
        if taken == skew {
            // Before it is called sure: another thread may write with it at once.
            self.clock_skew.store(taken, Relaxed);
            self.clock_heard.store(clock_origin_ms(), Relaxed);
            self.clock_told.store(false, Relaxed);
        } else if self.clock_told.load(Relaxed) && self.clock_is_sure() {
            return self.clock_skew.load(Relaxed);
        }
        taken
    }

    /// Nobody knows better than this clock, as it is corrected now.
    #[cfg(test)]
    pub(crate) fn clock_as_it_is(&self) {
        self.clock_heard
            .store(clock_origin_ms(), std::sync::atomic::Ordering::Relaxed);
    }

    /// Another device of the shop said the time: `skew_secs` from this clock.
    pub(crate) fn clock_from_peer(&self, skew_secs: i64) {
        use std::sync::atomic::Ordering::Relaxed;
        self.clock_skew.store(skew_secs, Relaxed);
        self.clock_heard.store(clock_origin_ms(), Relaxed);
        self.clock_told.store(true, Relaxed);
    }

    /// The corrected clock is right for sure: the time was heard since the app
    /// started, and nobody changed the device's clock since.
    pub(crate) fn clock_is_sure(&self) -> bool {
        let heard = self.clock_heard.load(std::sync::atomic::Ordering::Relaxed);
        heard != i64::MIN && clock_origin_ms().abs_diff(heard) < 2_000
    }

    /// As at a start: nobody has said the time.
    #[cfg(test)]
    pub(crate) fn forget_clock(&self) {
        self.clock_heard
            .store(i64::MIN, std::sync::atomic::Ordering::Relaxed);
    }

    /// The current request client (cheap `Arc` clone).
    fn http(&self) -> reqwest::Client {
        self.http.read().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// The request client (20 s total timeout, the install's identity headers),
    /// for the dashboard's generic pass-through (`crate::api_raw`).
    pub(crate) fn request_client(&self) -> reqwest::Client {
        self.http()
    }

    /// The streaming client (no total timeout, 60 s read timeout), for the
    /// dashboard's generic event streams (`crate::api_raw`).
    pub(crate) fn stream_client(&self) -> reqwest::Client {
        self.stream_http
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// [`Self::observe_clock`] for a response the pass-through received, so its
    /// `Date` keeps the shared clock skew fresh like every other call.
    pub(crate) fn observe_response(&self, resp: &reqwest::Response) {
        self.observe_clock(resp);
    }

    /// Whether a staff token is about to run out and is refreshed before a call.
    pub(crate) fn staff_refresh_due(&self) -> bool {
        self.staff_token_due()
    }

    /// Rebuild both clients under a new `X-Madar-Device` id (the reconfigure
    /// wipe mints a fresh install identity). A realtime stream already open keeps
    /// the old client until it is re-subscribed — the wipe stops it first.
    pub(crate) fn set_device_id(&self, device_id: &str) -> CoreResult<()> {
        *self.device_id.write().unwrap_or_else(|e| e.into_inner()) = Some(device_id.to_string());
        self.rebuild_clients()
    }

    /// Declare (once, after boot) that this build shows the mandatory-update
    /// screen, so the server may refuse it with a 426 when it is too old.
    pub(crate) fn set_upgrade_capable(&self, on: bool) -> CoreResult<()> {
        let was = self
            .upgrade_capable
            .swap(on, std::sync::atomic::Ordering::Relaxed);
        if was == on {
            return Ok(());
        }
        self.rebuild_clients()
    }

    /// Bind (or unbind) the staff app's phone token; every later call carries it.
    pub(crate) fn set_staff_device(&self, token: Option<String>) -> CoreResult<()> {
        *self.staff_device.write().unwrap_or_else(|e| e.into_inner()) = token;
        self.rebuild_clients()
    }

    /// When the staff token expires (RFC 3339, from sign-in or a refresh).
    pub(crate) fn set_staff_expiry(&self, expires_at: Option<&str>) {
        let ms = expires_at
            .and_then(madar_time::wire::parse_rfc3339)
            .map(|t| t.unix_millis());
        *self
            .staff_expires_ms
            .write()
            .unwrap_or_else(|e| e.into_inner()) = ms;
    }

    pub(crate) fn is_staff(&self) -> bool {
        self.staff_device
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
    }

    fn staff_token_due(&self) -> bool {
        let at = *self
            .staff_expires_ms
            .read()
            .unwrap_or_else(|e| e.into_inner());
        self.is_staff()
            && at.is_some_and(|at| {
                madar_time::OffsetDateTime::now_utc().unix_millis() + STAFF_REFRESH_EARLY_MS >= at
            })
    }

    /// A fresh staff token for this phone (`POST /auth/staff/refresh`; the
    /// device token rides in `X-Staff-Device`). `stale` is the bearer the
    /// caller saw refused: if another call already replaced it, that token is
    /// used and no second refresh goes out. A revoked phone answers 401
    /// `DEVICE_REVOKED` (→ `Unauthenticated`).
    pub(crate) async fn refresh_staff(&self, stale: Option<&str>) -> CoreResult<()> {
        let _one = self.staff_refresh.lock().await;
        if self.bearer().as_deref() != stale && !self.staff_token_due() {
            return Ok(());
        }
        let url = format!("{}/auth/staff/refresh", self.base_url);
        let resp = self
            .http()
            .post(&url)
            .send()
            .await
            .map_err(|e| classify_reqwest(&e))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let text = resp.text().await.map_err(|e| classify_reqwest(&e))?;
        if !status.is_success() {
            return Err(status_to_error(status.as_u16(), &text));
        }
        let v: serde_json::Value = serde_json::from_str(&text).unwrap_or_default();
        let Some(token) = v["token"].as_str() else {
            return Err(CoreError::Transient {
                detail: "refresh: no token".into(),
            });
        };
        self.set_bearer(Some(token.to_string()));
        self.set_staff_expiry(v["expires_at"].as_str());
        Ok(())
    }

    /// The live bearer token.
    pub(crate) fn bearer(&self) -> Option<String> {
        self.bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// The last signed server time a staff response carried, if any.
    pub(crate) fn staff_anchor(&self) -> Option<StaffAnchor> {
        self.staff_anchor
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// Replace the kept signed time: none at sign-out (APPS-W2-4); in tests,
    /// an anchor received hours ago.
    pub(crate) fn set_staff_anchor(&self, a: Option<StaffAnchor>) {
        *self.staff_anchor.write().unwrap_or_else(|e| e.into_inner()) = a;
    }

    /// The staff token's expiry as epoch ms, if known.
    pub(crate) fn staff_expires_ms(&self) -> Option<i64> {
        *self
            .staff_expires_ms
            .read()
            .unwrap_or_else(|e| e.into_inner())
    }

    fn rebuild_clients(&self) -> CoreResult<()> {
        let device = self
            .device_id
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let staff = self
            .staff_device
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let (http, stream) = build_clients_with(
            &self.user_agent,
            device.as_deref(),
            self.app_version.as_deref(),
            staff.as_deref(),
            self.upgrade_capable
                .load(std::sync::atomic::Ordering::Relaxed),
        )?;
        *self.http.write().unwrap_or_else(|e| e.into_inner()) = http;
        *self.stream_http.write().unwrap_or_else(|e| e.into_inner()) = stream;
        Ok(())
    }

    /// Authenticated raw call of any method with an optional JSON body,
    /// returning the response text on 2xx (status → `CoreError` otherwise).
    /// With a staff token (Dawam), one that is about to run out is refreshed
    /// first, and a 401 `TOKEN_EXPIRED` refreshes it and retries once.
    pub async fn send_json(
        &self,
        method: reqwest::Method,
        path: &str,
        body: Option<&serde_json::Value>,
    ) -> CoreResult<String> {
        self.send_json_raw(method, path, body)
            .await
            .map_err(|(e, _)| e)
    }

    /// [`Self::send_json`], keeping a refusal as the server sent it (status
    /// and body) beside its `CoreError`: a staff refusal is worded from its
    /// code and vars (`dawam::refusal_words`), which the `CoreError` mapping
    /// keeps only for a few families of codes. `None` when the server was
    /// never reached.
    pub(crate) async fn send_json_raw(
        &self,
        method: reqwest::Method,
        path: &str,
        body: Option<&serde_json::Value>,
    ) -> Result<String, (CoreError, Option<(u16, String)>)> {
        if self.staff_token_due() {
            // Only a lost session stops here; anything else, the call itself
            // says what is wrong.
            if let Err(e @ CoreError::Unauthenticated { .. }) =
                self.refresh_staff(self.bearer().as_deref()).await
            {
                return Err((e, None));
            }
        }
        let sent = self.bearer();
        match self.send_json_once(method.clone(), path, body).await {
            Err((CoreError::Unauthenticated { detail }, _))
                if self.is_staff() && detail == TOKEN_EXPIRED =>
            {
                self.refresh_staff(sent.as_deref())
                    .await
                    .map_err(|e| (e, None))?;
                self.send_json_once(method, path, body).await
            }
            r => r,
        }
    }

    async fn send_json_once(
        &self,
        method: reqwest::Method,
        path: &str,
        body: Option<&serde_json::Value>,
    ) -> Result<String, (CoreError, Option<(u16, String)>)> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().request(method, &url);
        if let Some(b) = body {
            rb = rb.json(b);
        }
        if let Some(token) = self
            .bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            rb = rb.bearer_auth(token);
        }
        let resp = rb.send().await.map_err(|e| (classify_reqwest(&e), None))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let text = resp
            .text()
            .await
            .map_err(|e| (classify_reqwest(&e), None))?;
        if status.is_success() {
            Ok(text)
        } else {
            Err((
                status_to_error(status.as_u16(), &text),
                Some((status.as_u16(), text)),
            ))
        }
    }

    /// Swap the live access token (login/refresh sets `Some`, logout sets `None`).
    pub fn set_bearer(&self, token: Option<String>) {
        *self.bearer.write().unwrap_or_else(|e| e.into_inner()) = token;
    }

    pub fn has_bearer(&self) -> bool {
        self.bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
    }

    /// Authenticated raw GET returning the response body as text. Used where the
    /// generated typed call has the wrong return type for the shape we need —
    /// e.g. `GET /menu-items?full=true` returns the rich `MenuItemFull` array but
    /// the generator types it `Vec<MenuItem>` (dropping sizes/slots). The mirror
    /// stores canonical JSON anyway (§8), so a text body is exactly what we want.
    /// GET `path` with extra headers and no bearer (a device-authenticated read).
    pub async fn get_with_headers(
        &self,
        path: &str,
        headers: &[(&str, &str)],
    ) -> CoreResult<String> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().request(reqwest::Method::GET, &url);
        for (name, value) in headers {
            rb = rb.header(*name, *value);
        }
        let resp = rb.send().await.map_err(|e| classify_reqwest(&e))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let body = resp.text().await.map_err(|e| classify_reqwest(&e))?;
        if status.is_success() {
            Ok(body)
        } else {
            Err(status_to_error(status.as_u16(), &body))
        }
    }

    pub async fn get_text(&self, path: &str, query: &[(&str, String)]) -> CoreResult<String> {
        self.get_text_with(path, query, &[]).await
    }

    /// [`Self::get_text`] with extra headers (the device credential, for a
    /// read only a registered device may make).
    pub async fn get_text_with(
        &self,
        path: &str,
        query: &[(&str, String)],
        headers: &[(&str, &str)],
    ) -> CoreResult<String> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().request(reqwest::Method::GET, &url).query(query);
        for (name, value) in headers {
            rb = rb.header(*name, *value);
        }
        if let Some(token) = self
            .bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            rb = rb.bearer_auth(token);
        }
        let resp = rb.send().await.map_err(|e| classify_reqwest(&e))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let body = resp.text().await.map_err(|e| classify_reqwest(&e))?;
        if status.is_success() {
            Ok(body)
        } else {
            Err(status_to_error(status.as_u16(), &body))
        }
    }

    /// GET an ABSOLUTE url and return the raw body bytes. Unlike `get_text` this
    /// neither joins `base_url` nor attaches the bearer — the org logo lives at a
    /// full storage/CDN url. Best-effort: callers cache the bytes and ignore
    /// failures (a missing logo just prints the store name).
    /// The API root this client talks to — used to turn a server-relative
    /// address (a step animation's) into something fetchable.
    pub(crate) fn base_url(&self) -> &str {
        &self.base_url
    }

    pub async fn get_url_bytes(&self, url: &str) -> CoreResult<Vec<u8>> {
        let resp = self
            .http()
            .get(url)
            .send()
            .await
            .map_err(|e| classify_reqwest(&e))?;
        let status = resp.status();
        let bytes = resp.bytes().await.map_err(|e| classify_reqwest(&e))?;
        if status.is_success() {
            Ok(bytes.to_vec())
        } else {
            Err(status_to_error(status.as_u16(), ""))
        }
    }

    /// Authenticated raw POST of a JSON `body`, returning the response text on
    /// 2xx (mapped to a `CoreError` by status otherwise). Used for `/sync/replay`,
    /// whose tagged-enum envelope wraps the GENERATED request types — the business
    /// payloads stay generated; only the thin transport wrapper is hand-built.
    pub async fn post_json<B: serde::Serialize>(&self, path: &str, body: &B) -> CoreResult<String> {
        self.post_json_seq(path, body).await.map(|(text, _)| text)
    }

    /// [`Self::post_json`], also returning the `X-Madar-Sync-Seq` answer header
    /// (the feed horizon that includes a replayed op).
    pub async fn post_json_seq<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
    ) -> CoreResult<(String, Option<i64>)> {
        self.post_json_seq_raw(path, body).await.map_err(|(e, _)| e)
    }

    /// [`Self::post_json_seq`], keeping a refusal as the server sent it
    /// (status and body) beside its `CoreError`: a queued op the server
    /// refused is worded from the refusal's own code (`outbox_words`), which
    /// the `CoreError` mapping keeps only for a few families of codes.
    /// `None` when the server was never reached.
    pub(crate) async fn post_json_seq_raw<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
    ) -> Result<(String, Option<i64>), (CoreError, Option<(u16, String)>)> {
        self.post_json_seq_raw_with(path, body, &[]).await
    }

    /// [`Self::post_json_seq_raw`] with extra headers: a replay carries this
    /// device's credential, so the server takes its word on who signed in on
    /// it (sweep 2026-12-11, AUTH-9).
    pub(crate) async fn post_json_seq_raw_with<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
        headers: &[(&str, &str)],
    ) -> Result<(String, Option<i64>), (CoreError, Option<(u16, String)>)> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().request(reqwest::Method::POST, &url).json(body);
        for (name, value) in headers {
            rb = rb.header(*name, *value);
        }
        if let Some(token) = self
            .bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            rb = rb.bearer_auth(token);
        }
        let resp = rb.send().await.map_err(|e| (classify_reqwest(&e), None))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let seq = resp
            .headers()
            .get(header::SYNC_SEQ)
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.trim().parse::<i64>().ok())
            .filter(|s| *s > 0);
        let text = resp
            .text()
            .await
            .map_err(|e| (classify_reqwest(&e), None))?;
        if status.is_success() {
            Ok((text, seq))
        } else {
            let code = status.as_u16();
            Err((status_to_error(code, &text), Some((code, text))))
        }
    }

    /// Authenticated raw POST of a JSON `body` with one extra request header,
    /// returning the response text on 2xx (status → `CoreError` otherwise). Used
    /// for `/auth/login`, which carries the device's `X-Madar-Closing-Shifts`
    /// acknowledgment so the server's "another teller's shift is open" guard can
    /// tell a legitimate offline handover (the device has that shift's close
    /// queued) from a takeover.
    pub async fn post_with_header<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
        headers: &[(&str, &str)],
    ) -> CoreResult<String> {
        self.send_with_header(reqwest::Method::POST, path, body, headers)
            .await
    }

    /// A POST under `token` and `headers` only, never the signed-in person's:
    /// the status and the text, whatever they are. `Err`: no answer.
    pub(crate) async fn post_as<B: serde::Serialize>(
        &self,
        path: &str,
        body: &B,
        token: Option<&str>,
        headers: &[(&str, &str)],
    ) -> CoreResult<(u16, String)> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().post(&url).json(body);
        for (name, value) in headers {
            rb = rb.header(*name, *value);
        }
        if let Some(token) = token {
            rb = rb.bearer_auth(token);
        }
        let resp = rb.send().await.map_err(|e| classify_reqwest(&e))?;
        self.observe_clock(&resp);
        let status = resp.status().as_u16();
        let text = resp.text().await.map_err(|e| classify_reqwest(&e))?;
        Ok((status, text))
    }

    /// [`Self::post_with_header`] for any method (the push registration's PUT
    /// and DELETE carry the device credential this way).
    pub async fn send_with_header<B: serde::Serialize>(
        &self,
        method: reqwest::Method,
        path: &str,
        body: &B,
        headers: &[(&str, &str)],
    ) -> CoreResult<String> {
        let url = format!("{}{}", self.base_url, path);
        let mut rb = self.http().request(method, &url).json(body);
        for (name, value) in headers {
            rb = rb.header(*name, *value);
        }
        if let Some(token) = self
            .bearer
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
        {
            rb = rb.bearer_auth(token);
        }
        let resp = rb.send().await.map_err(|e| classify_reqwest(&e))?;
        self.observe_clock(&resp);
        let status = resp.status();
        let text = resp.text().await.map_err(|e| classify_reqwest(&e))?;
        if status.is_success() {
            Ok(text)
        } else {
            Err(status_to_error(status.as_u16(), &text))
        }
    }

    /// Ping the backend to refresh reachability + read its clock. Hits the
    /// UNAUTHENTICATED `/health` endpoint with NO bearer, so liveness is decoupled
    /// from token validity: an expired/rejected token must NOT make us report
    /// "offline" (that would strand the outbox with the server fully reachable) —
    /// token death is detected by the drain's real `/sync/replay` call instead.
    /// ANY HTTP response (even 4xx, e.g. a captive portal) means we reached *a*
    /// server → online; only a transport failure errs. Returns the server-vs-device
    /// skew in SECONDS when the response carries a parseable `Date` header.
    pub async fn ping(&self) -> CoreResult<Option<i64>> {
        let url = format!("{}/health", self.base_url);
        let resp = self
            .http()
            .request(reqwest::Method::GET, &url)
            .send()
            .await
            .map_err(|e| classify_reqwest(&e))?;
        let skew = resp
            .headers()
            .get(reqwest::header::DATE)
            .and_then(|v| v.to_str().ok())
            .and_then(parse_http_date)
            .map(|server_epoch| {
                let skew = server_epoch
                    .saturating_sub(madar_time::OffsetDateTime::now_utc().unix_timestamp());
                self.note_clock_heard(skew)
            });
        Ok(skew)
    }

    /// A `Configuration` for a normal call, carrying the current bearer token.
    pub fn config(&self) -> Configuration {
        Configuration {
            base_path: self.base_url.clone(),
            user_agent: Some(self.user_agent.clone()),
            client: self.http(),
            basic_auth: None,
            oauth_access_token: None,
            bearer_access_token: self
                .bearer
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .clone(),
            api_key: None,
        }
    }
}

/// The names of the headers this build sends and reads. The separate edition's
/// server knows them without the product's name.
pub(crate) mod header {
    macro_rules! names {
        ($($name:ident = $rest:literal),+ $(,)?) => {$(
            pub(crate) const $name: &str = if crate::EDITION {
                concat!("X-App-", $rest)
            } else {
                concat!("X-Madar-", $rest)
            };
        )+};
    }
    names! {
        DEVICE = "Device",
        DEVICE_ID = "Device-Id",
        DEVICE_TOKEN = "Device-Token",
        CLIENT = "Client",
        CLOSING_SHIFTS = "Closing-Shifts",
        APPROVAL = "Approval",
        CAPABILITIES = "Capabilities",
        SYNC_SEQ = "Sync-Seq",
        UPGRADE = "Upgrade",
    }
}

/// The capability an OTA build declares: it maps a 426 / `X-Madar-Upgrade:
/// required` to its mandatory-update screen (MadarRust `version_gate.rs`
/// refuses only a build that sends it).
pub(crate) const CAPABILITIES_HEADER: &str = header::CAPABILITIES;
pub(crate) const UPGRADE_CAPABILITY: &str = "upgrade-required";
/// Declared only by the dashboard build: it can show a person whose only role
/// is Production a page that sends them to Production by Madar. A till,
/// kitchen or staff build never sends it (MadarRust `ROLE_KIND_PRODUCTION`).
pub(crate) const ROLE_KIND_PRODUCTION_CAPABILITY: &str = "role-kind-production";

/// The `X-Madar-Capabilities` value for a build: `role-kind-production` when
/// the host app version names the dashboard (`dashboard/<semver>`), and
/// `upgrade-required` when the build can take an OTA update; comma-joined,
/// `None` when neither applies.
pub(crate) fn capabilities(app_version: Option<&str>, upgrade_capable: bool) -> Option<String> {
    let mut caps: Vec<&str> = Vec::new();
    if upgrade_capable {
        caps.push(UPGRADE_CAPABILITY);
    }
    if app_version
        .map(str::trim)
        .is_some_and(|v| v.starts_with("dashboard/"))
    {
        caps.push(ROLE_KIND_PRODUCTION_CAPABILITY);
    }
    (!caps.is_empty()).then(|| caps.join(","))
}

/// The request + streaming clients, both carrying the install's identity headers.
fn build_clients(
    user_agent: &str,
    device_id: Option<&str>,
    app_version: Option<&str>,
    staff_device: Option<&str>,
) -> CoreResult<(reqwest::Client, reqwest::Client)> {
    build_clients_with(user_agent, device_id, app_version, staff_device, false)
}

/// Redirects are followed only within the server's own origin (scheme, host,
/// port). reqwest drops `Authorization` and cookies on a cross-host hop but
/// keeps custom headers, and a till's calls carry its device credential
/// (`X-Madar-Device-Token`): a 301 to another host must not hand it over
/// (review round 1, N8). The redirect itself comes back as the answer.
pub(crate) fn same_origin_redirects() -> reqwest::redirect::Policy {
    reqwest::redirect::Policy::custom(|attempt| {
        let same = attempt
            .previous()
            .first()
            .is_some_and(|first| first.origin() == attempt.url().origin());
        if attempt.previous().len() > 10 {
            attempt.error("too many redirects")
        } else if same {
            attempt.follow()
        } else {
            attempt.stop()
        }
    })
}

fn build_clients_with(
    user_agent: &str,
    device_id: Option<&str>,
    app_version: Option<&str>,
    staff_device: Option<&str>,
    upgrade_capable: bool,
) -> CoreResult<(reqwest::Client, reqwest::Client)> {
    let mut headers = reqwest::header::HeaderMap::new();
    if let Some(Ok(v)) = capabilities(app_version, upgrade_capable)
        .as_deref()
        .map(reqwest::header::HeaderValue::from_str)
    {
        headers.insert(CAPABILITIES_HEADER, v);
    }
    if let Some(Ok(v)) = device_id.map(reqwest::header::HeaderValue::from_str) {
        headers.insert(header::DEVICE, v);
    }
    if crate::EDITION {
        // No staff app.
    } else if let Some(Ok(v)) = staff_device.map(reqwest::header::HeaderValue::from_str) {
        headers.insert("X-Staff-Device", v);
    }
    if let Ok(v) = reqwest::header::HeaderValue::from_str(&client_header(app_version)) {
        headers.insert(header::CLIENT, v);
    }
    let http = reqwest::Client::builder()
        .default_headers(headers.clone())
        // ring + bundled Mozilla roots (see default_tls_config) — keeps cert
        // verification identical on Android/iOS/desktop with no OpenSSL.
        .use_preconfigured_tls(default_tls_config())
        // Short connect timeout so an unreachable server fails fast and the
        // hot path can fall back to offline instead of stranding a teller.
        .connect_timeout(Duration::from_secs(4))
        .timeout(Duration::from_secs(20))
        .user_agent(user_agent)
        .redirect(same_origin_redirects())
        .build()
        .map_err(|e| CoreError::Internal {
            detail: format!("http client: {e}"),
        })?;
    // The streaming client: same TLS, fast connect, but NO total timeout (it
    // would kill a long-lived SSE stream). A 60s read timeout reaps a dead link.
    let stream_http = reqwest::Client::builder()
        .default_headers(headers)
        .use_preconfigured_tls(default_tls_config())
        .connect_timeout(Duration::from_secs(4))
        .read_timeout(Duration::from_secs(60))
        .user_agent(user_agent)
        .redirect(same_origin_redirects())
        .build()
        .map_err(|e| CoreError::Internal {
            detail: format!("stream client: {e}"),
        })?;
    Ok((http, stream_http))
}

/// The app version the headers and device registration report: the host's
/// (`MadarConfig.app_version`), else the build's `MADAR_APP_VERSION`, else the
/// first tills-rework version (so the header is never empty).
pub(crate) fn app_version(host: Option<&str>) -> String {
    host.map(str::trim)
        .filter(|v| !v.is_empty())
        .or(option_env!("MADAR_APP_VERSION"))
        .unwrap_or("0.7.0")
        .to_string()
}

/// `<app>/<semver> (<platform>)` — the `X-Madar-Client` value. A bare version
/// is a POS's (`pos/0.18.1`); a host that is not a till names its app in the
/// version it passes (`dashboard/0.8.2`), so the server reads it as that app —
/// the Flutter dashboard as the web dashboard is read, not as an old POS.
pub(crate) fn client_header(host_version: Option<&str>) -> String {
    let platform = match std::env::consts::OS {
        "macos" => "macos",
        "ios" => "ios",
        "android" => "android",
        "windows" => "windows",
        _ => "linux",
    };
    // The core crate's own version is not the app's: the host passes it.
    let version = app_version(host_version);
    if version.contains('/') {
        format!("{version} ({platform})")
    } else {
        format!("pos/{version} ({platform})")
    }
}

/// Translate the generated client's transport/response error into the coarse,
/// host-actionable `CoreError`. Generic over the per-endpoint error entity `T`:
/// the typed entity is ignored — we classify by status + parse the backend's
/// `{ "error": "…" }` envelope for a human message.
pub(crate) fn map_api_error<T>(e: ApiError<T>) -> CoreError {
    match e {
        // Transport failures — classified the same way for typed + raw calls.
        ApiError::Reqwest(re) => classify_reqwest(&re),
        ApiError::Io(io) => {
            if io_is_connectivity(&io) {
                CoreError::Offline {
                    detail: io.to_string(),
                }
            } else {
                CoreError::Transient {
                    detail: io.to_string(),
                }
            }
        }
        // A 2xx body we couldn't decode = wire drift / our bug, never the user's.
        ApiError::Serde(se) => CoreError::Internal {
            detail: format!("decode: {se}"),
        },
        ApiError::ResponseError(rc) => status_to_error(rc.status.as_u16(), &rc.content),
    }
}

/// Classify a transport error. ANY failure to complete the round-trip means we
/// can't reach the server right now, so it's treated as **Offline** — the drain
/// then reschedules WITHOUT burning the retry budget. This is critical for the
/// real offline mode: a flaky cellular / captive-portal / slow-proxy link almost
/// never gives a clean connection-refused; it gives a TIMEOUT or a request error.
/// The old `is_connect()`-only rule mapped those to Transient → counted retries →
/// a genuine queued sale dead-lettered after 8 attempts. Only an error that is
/// NOT a transport/connectivity failure stays Transient. (Mirrors the Flutter
/// reference's `isNetworkError`, which treats every timeout/socket error as the
/// network class.)
pub(crate) fn classify_reqwest(e: &reqwest::Error) -> CoreError {
    let io_connectivity = {
        use std::error::Error as _;
        let mut src = e.source();
        let mut hit = false;
        while let Some(s) = src {
            if let Some(io) = s.downcast_ref::<std::io::Error>() {
                hit = io_kind_is_connectivity(io.kind());
                break;
            }
            src = s.source();
        }
        hit
    };
    if e.is_connect() || e.is_timeout() || e.is_request() || io_connectivity {
        CoreError::Offline {
            detail: e.to_string(),
        }
    } else {
        CoreError::Transient {
            detail: e.to_string(),
        }
    }
}

/// Whether an `io::Error` is a connectivity failure (→ Offline, uncounted retry).
fn io_is_connectivity(io: &std::io::Error) -> bool {
    io_kind_is_connectivity(io.kind())
}

fn io_kind_is_connectivity(k: std::io::ErrorKind) -> bool {
    use std::io::ErrorKind::*;
    matches!(
        k,
        ConnectionRefused
            | ConnectionReset
            | ConnectionAborted
            | NotConnected
            | BrokenPipe
            | TimedOut
            | UnexpectedEof
    )
}

/// Whether an online-login failure means "we never really reached our backend",
/// so a teller PIN sign-in may safely fall through to the cached OFFLINE verifier.
///
/// Covers genuine transport loss (Offline/Transient) AND the deceptive cases a
/// POS hits constantly in the field — a captive portal or proxy interstitial.
/// A mall/cafe portal answers a `POST /auth/login` with an HTML page (200) we
/// can't decode (→ `Internal{decode:…}`), or with a portal/proxy status:
/// `511 Network Authentication Required` (RFC 6585, the canonical captive-portal
/// code), `407 Proxy Authentication Required`, or `408 Request Timeout`. None of
/// those are our backend rejecting the teller, so the right move is to unlock
/// offline, not to strand them on the login screen.
///
/// It deliberately does NOT cover `401/403/400/422` — a real backend that reached
/// us and rejected the credentials (wrong PIN, disabled account, suspended org)
/// MUST propagate, never silently retry offline.
pub(crate) fn is_connectivity_failure(e: &CoreError) -> bool {
    match e {
        CoreError::Offline { .. } | CoreError::Transient { .. } => true,
        // A 2xx body we couldn't decode here means a portal/proxy answered instead
        // of our API (a healthy backend's login response always decodes).
        CoreError::Internal { detail } => detail.starts_with("decode:"),
        CoreError::Server { status, .. } => matches!(status, 408 | 407 | 511),
        _ => false,
    }
}

/// The refusal for a payment method outside the effective set (the backend's
/// 422 `PAYMENT_METHOD_UNAVAILABLE`, or the core's own check before queueing).
/// One detail for both, so the host shows one sentence for it.
pub(crate) fn payment_method_unavailable() -> CoreError {
    CoreError::Validation {
        field: "payment_method".into(),
        detail: PAYMENT_METHOD_UNAVAILABLE_DETAIL.into(),
    }
}
/// The server's own no to a PIN (MadarRust `auth/handlers.rs`: "Invalid
/// credentials", with the kind in front). Any other 401 refuses the till's
/// session and says nothing about the PIN.
pub(crate) fn says_wrong_pin(e: &CoreError) -> bool {
    matches!(e, CoreError::Unauthenticated { detail } if detail.ends_with("Invalid credentials"))
}
/// The backend's code for a PIN attempt refused by the growing delay.
pub(crate) const PIN_THROTTLED: &str = "PIN_THROTTLED";

/// Seconds to wait, when `e` is the growing-delay refusal.
pub(crate) fn pin_throttle_seconds(e: &CoreError) -> Option<i64> {
    match e {
        CoreError::Server {
            status: 429,
            code,
            detail,
        } if code == PIN_THROTTLED => detail.parse().ok(),
        _ => None,
    }
}
pub(crate) const PAYMENT_METHOD_UNAVAILABLE_DETAIL: &str = "payment method not available here";

/// The machine code in our error envelope (`ErrorBody.code`), when present.
pub(crate) fn extract_error_code(body: &str) -> Option<String> {
    serde_json::from_str::<serde_json::Value>(body)
        .ok()?
        .get("code")?
        .as_str()
        .map(str::to_string)
}

/// The header every staff-app response carries: the server's time, signed for
/// this phone (CL-11). madar-shared's `madar_dawam::stamp::ANCHOR_HEADER`.
pub(crate) const DAWAM_TIME_HEADER: &str = madar_dawam::stamp::ANCHOR_HEADER;

/// A signed server time as the phone received it.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct StaffAnchor {
    /// `v1.<epoch ms>.<hmac>` as the server sent it.
    pub signed: String,
    /// The phone's time since boot when it arrived.
    pub boot_ms: i64,
    /// The phone's wall clock when it arrived (to notice a reboot).
    pub wall_ms: i64,
}

impl StaffAnchor {
    /// The server time it carries (epoch ms), read the way the server reads
    /// an anchor (`madar_dawam::stamp::parse_anchor`: `v1.<ms>.<64 hex>`).
    pub fn server_ms(&self) -> Option<i64> {
        madar_dawam::stamp::parse_anchor(&self.signed).map(|a| a.ms)
    }
}

/// A staff token this close to its expiry is refreshed before the call.
const STAFF_REFRESH_EARLY_MS: i64 = 60_000;

/// 401: the staff token ran out; the phone refreshes it.
pub(crate) const TOKEN_EXPIRED: &str = "TOKEN_EXPIRED";
/// 401: this phone was signed out (a new phone, a new number, deactivated).
pub(crate) const DEVICE_REVOKED: &str = "DEVICE_REVOKED";

/// 401: the signed-in person's account was removed by a manager (MadarRust
/// `auth::sessions::ACCOUNT_REMOVED`, P1). Their session ended with it.
pub(crate) const ACCOUNT_REMOVED: &str = "ACCOUNT_REMOVED";
/// 401: the signed-in person's account was turned off by a manager.
pub(crate) const ACCOUNT_INACTIVE: &str = "ACCOUNT_INACTIVE";
/// A 401 that says the PERSON is gone, not just their session: the core
/// signs them out with words instead of asking for a PIN that can never
/// work again (`MadarCore::account_ended`). It becomes
/// `Unauthenticated { detail: code }`; a server older than these codes sends
/// `SESSION_REVOKED` and nothing changes.
pub(crate) const ACCOUNT_ENDED_CODES: &[&str] = &[ACCOUNT_REMOVED, ACCOUNT_INACTIVE];

/// The account-ended code an error carries, if it carries one.
pub(crate) fn account_ended_code(e: &CoreError) -> Option<&'static str> {
    match e {
        CoreError::Unauthenticated { detail } => ACCOUNT_ENDED_CODES
            .iter()
            .copied()
            .find(|c| *c == detail.as_str()),
        _ => None,
    }
}

/// The staff principal's coded refusals. A 401 one becomes
/// `Unauthenticated { detail: code }`, a 403 one `Forbidden { resource: code }`.
pub(crate) const STAFF_CODES: &[&str] = &[
    TOKEN_EXPIRED,
    DEVICE_REVOKED,
    "DAWAM_OFF",
    "EMPLOYEE_INACTIVE",
    "MANAGER_ACCOUNT_NEEDED",
    "STAFF_APP_ONLY",
    // Location before this phone accepted the notice (AT-5).
    crate::dawam::PRIVACY_NOT_ACCEPTED,
    // The till PIN punch (CL-13): only from the branch's till, with a till open.
    "TILL_ONLY",
    "NO_TILL_SESSION",
    // Only the owner decides it (public holidays, decision #3).
    "OWNER_ONLY",
    // The whole business is paused (minor #13): said at sign-in.
    "ORG_SUSPENDED",
];

/// The detail of the `Offline` a 403 without our envelope becomes: something
/// between the tablet and the server refused the request (a firewall, a WAF
/// rule, a filtering router). The hosts word it (`err.blocked_upstream`).
pub const BLOCKED_UPSTREAM: &str =
    "blocked before reaching the Madar server (403 without a Madar answer)";

/// The backend's coded refusals of a sign-in (`POST /auth/login`). A 403 one
/// becomes `Forbidden { resource: code }`; `MadarCore::sign_in_refusal` words it.
pub(crate) const SIGN_IN_CODES: &[&str] = &[
    // A correct PIN at a branch its holder may not sign in at.
    "PIN_WRONG_BRANCH",
    // An owner's PIN on a pre-0.8 tablet.
    "OWNER_PIN_NEEDS_UPDATE",
    // The shop removed this tablet in the dashboard.
    "DEVICE_RETIRED",
    // Someone whose only role is Production: their app is Production by Madar.
    "PRODUCTION_APP_ONLY",
];

/// Dawam refusals the app words for the person (`MadarCore::staff_error`).
/// They stay `Server { code }` so the code survives to the wording.
pub(crate) const DAWAM_CODES: &[&str] = &[
    // One notion of a closed month: an approved or paid payroll freezes
    // every day inside it (RQ-4, PAY-5).
    "PERIOD_CLOSED",
    // A request decided by someone else first, or one overlapping another of
    // the same kind: worded in the phone's language (E2E requests).
    "REQUEST_ALREADY_DECIDED",
    "OVERLAPPING_REQUEST",
    // Nobody decides their own flag (E2E B-TEAM-1).
    "OWN_DECISION",
    // A pay line, advance, overtime or cover someone else decided first, a
    // flag someone else handled first, and a cover flag asked for anything
    // but confirm or reject (H2-B2, H2-B3).
    "ALREADY_DECIDED",
    "FLAG_HANDLED",
    "FLAG_COVER_CONFIRM_OR_REJECT",
    // Declining a pay line or an advance says why (decision #8).
    "REASON_REQUIRED",
];

/// Map an HTTP status + raw body to a `CoreError` variant.
/// Backend codes the core has words for (`i18n` `err.<code>`), kept through
/// [`status_to_error`] whatever their status.
const WORDED_CODES: &[&str] = &[
    "DELIVERY_PAST_PREPARING",
    "PUSH_TOKEN_MOVED",
    // A till code typed in Madar Kitchen, or the other way round.
    "ACTIVATION_CODE_OTHER_APP",
    // A booking with no table for it: the till offers the way out.
    crate::booking_desk::BOOKING_NO_TABLE,
    crate::booking_desk::BOOKING_TABLE_TAKEN,
    crate::booking_desk::BOOKING_SEATED,
];

pub(crate) fn status_to_error(status: u16, body: &str) -> CoreError {
    // The server's minimum-client gate (MadarRust `version_gate.rs`): this
    // build is too old. Only a build that declared the capability is refused;
    // the update screen takes it from here (`updates.rs`).
    if status == 426 {
        let min = serde_json::from_str::<serde_json::Value>(body)
            .ok()
            .and_then(|v| {
                v.get("min_supported")
                    .and_then(|x| x.as_str())
                    .map(str::to_string)
            });
        crate::updates::note_server_upgrade(min.clone());
        return CoreError::Server {
            status,
            code: "CLIENT_UPGRADE_REQUIRED".into(),
            detail: min.unwrap_or_default(),
        };
    }
    if extract_error_code(body).as_deref() == Some("PAYMENT_METHOD_UNAVAILABLE") {
        return payment_method_unavailable();
    }
    if status == 429 && extract_error_code(body).as_deref() == Some(PIN_THROTTLED) {
        // Too many wrong PINs at this till (POS_SIGNIN_OVERHAUL §3.4). The
        // server names the wait; `detail` carries it as whole seconds so the
        // login path can store it and the PIN pad can count down from it.
        let secs = serde_json::from_str::<serde_json::Value>(body)
            .ok()
            .and_then(|v| v.get("retry_after_seconds").and_then(|x| x.as_i64()))
            .unwrap_or(1)
            .max(1);
        return CoreError::Server {
            status,
            code: PIN_THROTTLED.into(),
            detail: secs.to_string(),
        };
    }
    // A plan refusal (`plan_feature`, `plan_device_limit`, … : madar-plan's
    // `Refusal`) keeps its code and feature in the resource, so a host words it
    // in the till's language (`MadarCore::plan_refusal_words`); `action` is the
    // English sentence, for a log or a stuck-op list.
    if status == 403 {
        if let Some(r) = crate::plan::refusal_of_body(body) {
            return CoreError::Forbidden {
                resource: crate::plan::refusal_resource(&r),
                action: r.en().to_string(),
            };
        }
    }
    // Our backend ALWAYS answers an error with the `{ "error": "…" }` envelope
    // (`errors.rs::ErrorBody`); a captive portal / transparent proxy answers with
    // HTML, a redirect stub, or an empty body. `extract_error_message` is `Some`
    // only for our envelope, so it doubles as a "this came from our backend" probe.
    let backend_envelope = extract_error_message(body);
    // The Dawam staff principal's refusals: the code is what the core branches
    // on (refresh, sign out) and words for the person (`MadarCore::staff_error`).
    if let Some(code) = extract_error_code(body).filter(|c| STAFF_CODES.contains(&c.as_str())) {
        return match status {
            401 => CoreError::Unauthenticated { detail: code },
            _ => CoreError::Forbidden {
                resource: code,
                action: backend_envelope.unwrap_or_default(),
            },
        };
    }
    if status == 401 {
        if let Some(code) =
            extract_error_code(body).filter(|c| ACCOUNT_ENDED_CODES.contains(&c.as_str()))
        {
            return CoreError::Unauthenticated { detail: code };
        }
    }
    if let Some(code) = extract_error_code(body).filter(|c| DAWAM_CODES.contains(&c.as_str())) {
        return CoreError::Server {
            status,
            code,
            detail: backend_envelope.unwrap_or_else(|| reason(status).to_string()),
        };
    }
    let message = backend_envelope
        .clone()
        .unwrap_or_else(|| reason(status).to_string());
    // Codes the core words itself (`err.<code>`, in the till's language): kept,
    // so the call that receives one can say it (customer sweep review F4).
    if let Some(code) = extract_error_code(body).filter(|c| WORDED_CODES.contains(&c.as_str())) {
        return CoreError::Server {
            status,
            code,
            detail: message,
        };
    }
    // The Dawam roster's refusals keep their code whatever the status, so the
    // core can word them for the person (`dawam::ROSTER_CODES`).
    if let Some(code) =
        extract_error_code(body).filter(|c| crate::dawam::ROSTER_CODES.contains(&c.as_str()))
    {
        return CoreError::Server {
            status,
            code,
            detail: message,
        };
    }
    // A keyed write sent again (sweep T4: 409 ALREADY_SAVED, 422
    // IDEMPOTENCY_KEY_REUSED) keeps its code, so the staff app words it
    // (`dawam::KEY_CODES`) instead of a bare "Conflict" or a validation line.
    if let Some(code) =
        extract_error_code(body).filter(|c| crate::dawam::KEY_CODES.contains(&c.as_str()))
    {
        return CoreError::Server {
            status,
            code,
            detail: message,
        };
    }
    // A punch refusal keeps the whole body: its `vars` (the distance, the
    // opening time…) are what the core words it with (`dawam::punch_words`).
    if let Some(code) =
        extract_error_code(body).filter(|c| crate::dawam::PUNCH_CODES.contains(&c.as_str()))
    {
        return CoreError::Server {
            status,
            code,
            detail: body.to_string(),
        };
    }
    // So does a money refusal (the advance cap's `more_piastres`,
    // `dawam::money_words`).
    if let Some(code) =
        extract_error_code(body).filter(|c| crate::dawam::MONEY_CODES.contains(&c.as_str()))
    {
        return CoreError::Server {
            status,
            code,
            detail: body.to_string(),
        };
    }
    match status {
        // A genuine backend 401 carries our error envelope → the token really was
        // rejected (expired/invalid) and the caller should surface re-auth. A 401
        // WITHOUT it is a captive-portal / proxy interstitial answering in our
        // backend's place — NOT our backend rejecting the token. Mapping THAT to
        // `Unauthenticated` is what falsely parks the offline outbox and forces a
        // needless re-login on a brief blip, so a non-envelope 401 is treated as
        // `Offline` (the drain reschedules without burning retry budget; a PIN
        // login falls through to the offline verifier). Symmetric with the
        // 200-body guard (`replay_backend_object`) and the 511/407/408 handling.
        401 if backend_envelope.is_some() => CoreError::Unauthenticated { detail: message },
        401 => CoreError::Offline {
            detail: format!(
                "captive portal or proxy returned 401 without a backend error body: {message}"
            ),
        },
        // A 403 WITHOUT our envelope never came from our backend: a firewall, a
        // WAF / bot rule at the edge, or a shop's filtering router answered in its
        // place. It says nothing about the person's permissions, so it must not
        // read as "you don't have permission" (it did, and it sent a whole shop
        // hunting for a missing grant), nor refuse a queued sale for good. Like
        // the captive-portal 401 above: Offline, with a detail the host words.
        403 if backend_envelope.is_none() => CoreError::Offline {
            detail: BLOCKED_UPSTREAM.into(),
        },
        // A coded sign-in refusal keeps its code, so the core can say WHY
        // (`MadarCore::sign_in_refusal`) instead of a bare "no permission".
        403 if extract_error_code(body).is_some_and(|c| SIGN_IN_CODES.contains(&c.as_str())) => {
            CoreError::Forbidden {
                resource: extract_error_code(body).unwrap_or_default(),
                action: message,
            }
        }
        // Network 403s carry no resource/action pair (that's `has_permission`'s
        // job); surface the server's message in `action` so the host can show it.
        403 => CoreError::Forbidden {
            resource: "api".into(),
            action: message,
        },
        400 | 422 => CoreError::Validation {
            field: String::new(),
            detail: message,
        },
        s if s >= 500 => CoreError::Transient { detail: message },
        s => CoreError::Server {
            status: s,
            code: reason(s).to_string(),
            detail: message,
        },
    }
}

/// Pull a human message out of the backend's `{ "error": "…" }` envelope
/// (`errors.rs::ErrorBody`); tolerate `message`/`detail` shapes from any
/// middleware too.
pub(crate) fn extract_error_message(body: &str) -> Option<String> {
    let v: serde_json::Value = serde_json::from_str(body).ok()?;
    for key in ["error", "message", "detail"] {
        if let Some(s) = v.get(key).and_then(|x| x.as_str()) {
            return Some(s.to_string());
        }
    }
    None
}

/// The device's clock less its time since boot: the same for as long as nobody
/// sets the clock and the device is not restarted.
fn clock_origin_ms() -> i64 {
    madar_time::wire::unix_millis(madar_time::OffsetDateTime::now_utc()) - crate::dawam::boot_ms()
}

/// Plausible bound for server-vs-device clock skew (seconds). A `Date` header
/// implying more than ±48h of skew is almost certainly a bogus device clock or a
/// proxy with a wrong clock; clamping keeps one bad header from poisoning the
/// shared/persisted skew and from overflowing the downstream `×1000` ms math
/// (`outbox_meta`, `corrected_now`, `rebase_delta_ms`).
pub(crate) const MAX_PLAUSIBLE_SKEW_SECS: i64 = 48 * 60 * 60;

pub(crate) fn clamp_skew(secs: i64) -> i64 {
    secs.clamp(-MAX_PLAUSIBLE_SKEW_SECS, MAX_PLAUSIBLE_SKEW_SECS)
}

/// Parse an HTTP `Date` header (RFC 7231 IMF-fixdate, e.g.
/// "Tue, 21 Jun 2026 10:00:00 GMT") to a UTC epoch second.
///
/// Exactly what chrono's `NaiveDateTime::parse_from_str(s.trim(),
/// "%a, %d %b %Y %H:%M:%S GMT")` accepted (pinned by vectors recorded from
/// chrono 0.4.45): three-letter day and month names in any case; any run of
/// whitespace, or none, where the pattern has a space; whitespace before a
/// number; 1–2 digit fields and a 1–4 digit (or signed) year; a leap second
/// `:60` read as `:59`; the weekday checked against the date.
fn parse_http_date(s: &str) -> Option<i64> {
    const DAYS: [&str; 7] = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
    const MONTHS: [&str; 12] = [
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
    ];
    // Three letters naming one of `names`, any case: its index.
    fn name<'a>(s: &'a str, names: &[&str]) -> Option<(usize, &'a str)> {
        let head = s.get(..3)?;
        let i = names.iter().position(|n| head.eq_ignore_ascii_case(n))?;
        Some((i, &s[3..]))
    }
    // 1..=`max` digits after any whitespace.
    fn number(s: &str, max: usize) -> Option<(i64, &str)> {
        let s = s.trim_start();
        let len = s.bytes().take(max).take_while(u8::is_ascii_digit).count();
        if len == 0 {
            return None;
        }
        Some((s[..len].parse().ok()?, &s[len..]))
    }
    fn year(s: &str) -> Option<(i64, &str)> {
        fn signed(rest: &str, neg: bool) -> Option<(i64, &str)> {
            let len = rest.bytes().take_while(u8::is_ascii_digit).count();
            let v: i64 = rest.get(..len).filter(|d| !d.is_empty())?.parse().ok()?;
            Some((if neg { -v } else { v }, &rest[len..]))
        }
        let s = s.trim_start();
        match s.as_bytes().first()? {
            b'+' => signed(&s[1..], false),
            b'-' => signed(&s[1..], true),
            _ => number(s, 4),
        }
    }
    fn lit<'a>(s: &'a str, l: &str) -> Option<&'a str> {
        s.strip_prefix(l)
    }
    let s = s.trim();
    let (weekday, s) = name(s, &DAYS)?;
    let s = lit(s, ",")?.trim_start();
    let (day, s) = number(s, 2)?;
    let (month, s) = name(s.trim_start(), &MONTHS)?;
    let (y, s) = year(s.trim_start())?;
    let (h, s) = number(s.trim_start(), 2)?;
    let (m, s) = number(lit(s, ":")?, 2)?;
    let (sec, s) = number(lit(s, ":")?, 2)?;
    if !lit(s.trim_start(), "GMT")?.is_empty() || h > 23 || m > 59 || sec > 60 {
        return None;
    }
    // chrono's calendar: proleptic Gregorian, years -262143..=262142.
    if !(-262_143..=262_142).contains(&y) {
        return None;
    }
    let month = month as i64 + 1;
    let leap = y.rem_euclid(4) == 0 && (y.rem_euclid(100) != 0 || y.rem_euclid(400) == 0);
    let len = match month {
        2 if leap => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    };
    if !(1..=len).contains(&day) {
        return None;
    }
    // Days since 1970-01-01 (Howard Hinnant's days_from_civil).
    let (yy, mm) = if month <= 2 {
        (y - 1, month + 9)
    } else {
        (y, month - 3)
    };
    let era = yy.div_euclid(400);
    let yoe = yy - era * 400;
    let doy = (153 * mm + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    // 1970-01-01 was a Thursday (index 4 from Sunday).
    if (days + 4).rem_euclid(7) != weekday as i64 {
        return None;
    }
    Some(days * 86_400 + h * 3600 + m * 60 + sec.min(59))
}

fn reason(status: u16) -> &'static str {
    reqwest::StatusCode::from_u16(status)
        .ok()
        .and_then(|s| s.canonical_reason())
        .unwrap_or("error")
}

/// A bare HTTP reason ("Bad Request", "Conflict"): what `status_to_error`
/// carries when the answer was not our envelope (a proxy's page), never the
/// server's own sentence.
pub(crate) fn is_reason_phrase(text: &str) -> bool {
    (400..600).any(|s| reason(s) == text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn client_header_carries_the_host_app_version() {
        assert!(client_header(Some("0.7.3")).starts_with("pos/0.7.3 ("));
        // Blank or absent: still populated, never `pos/ (…)`.
        for host in [None, Some(""), Some("  ")] {
            let h = client_header(host);
            assert!(!h.starts_with("pos/ ") && h.starts_with("pos/"), "{h}");
        }
        // A host that names its app is that app, not a POS.
        assert!(client_header(Some("dashboard/0.8.2")).starts_with("dashboard/0.8.2 ("));
    }

    #[test]
    fn capabilities_header_names_only_what_the_build_understands() {
        // Only the dashboard declares the Production kind.
        assert_eq!(
            capabilities(Some("dashboard/0.23.0"), false).as_deref(),
            Some("role-kind-production")
        );
        assert_eq!(
            capabilities(Some("dashboard/0.23.0"), true).as_deref(),
            Some("upgrade-required,role-kind-production")
        );
        // A till (bare or `pos/`), the kitchen and the staff app never do.
        for v in [
            None,
            Some("0.27.0"),
            Some("pos/0.27.0"),
            Some("kds/0.1.6"),
            Some("staff/0.4.0"),
        ] {
            assert_eq!(capabilities(v, false), None, "{v:?}");
            assert_eq!(
                capabilities(v, true).as_deref(),
                Some("upgrade-required"),
                "{v:?}"
            );
        }
    }

    #[test]
    fn client_builds_and_swaps_bearer() {
        let c = ApiClient::new(
            "http://example.test".into(),
            Arc::new(std::sync::atomic::AtomicI64::new(0)),
        )
        .unwrap();
        assert!(!c.has_bearer());
        c.set_bearer(Some("tok".into()));
        assert!(c.has_bearer());
        assert_eq!(c.config().bearer_access_token.as_deref(), Some("tok"));
        c.set_bearer(None);
        assert!(!c.has_bearer());
    }

    #[test]
    fn parses_http_date_header_to_epoch() {
        // "Thu, 01 Jan 1970 00:00:00 GMT" = epoch 0.
        assert_eq!(parse_http_date("Thu, 01 Jan 1970 00:00:00 GMT"), Some(0));
        assert_eq!(parse_http_date("Thu, 01 Jan 1970 00:01:00 GMT"), Some(60));
        assert_eq!(parse_http_date("not a date"), None);
    }

    #[test]
    fn status_to_error_401_with_backend_envelope_is_unauthenticated() {
        // A genuine backend 401 carries the `{ "error": … }` envelope → real
        // token rejection → Unauthenticated (so the drain can park / re-auth).
        assert!(matches!(
            status_to_error(
                401,
                r#"{"error":"Invalid or expired token","code":"unauthorized"}"#
            ),
            CoreError::Unauthenticated { .. }
        ));
    }

    #[test]
    fn status_to_error_401_without_backend_envelope_is_offline() {
        // A 401 carrying a captive-portal/proxy body (HTML, empty, or a JSON object
        // with no error key) is NOT our backend rejecting the token — it must map to
        // Offline so the outbox reschedules instead of parking + forcing a re-login.
        assert!(matches!(
            status_to_error(401, "<html>Wi-Fi login</html>"),
            CoreError::Offline { .. }
        ));
        assert!(matches!(
            status_to_error(401, ""),
            CoreError::Offline { .. }
        ));
        assert!(matches!(
            status_to_error(401, "{}"),
            CoreError::Offline { .. }
        ));
        // And a non-envelope 401 is treated as a connectivity failure (→ offline
        // unlock fallback on the login path), unlike a genuine credential rejection.
        assert!(is_connectivity_failure(&status_to_error(401, "<html/>")));
        assert!(!is_connectivity_failure(&status_to_error(
            401,
            r#"{"error":"wrong pin"}"#
        )));
    }

    #[test]
    fn clamp_skew_bounds_to_plus_minus_48h() {
        assert_eq!(clamp_skew(10), 10);
        assert_eq!(clamp_skew(-10), -10);
        assert_eq!(clamp_skew(i64::MAX), MAX_PLAUSIBLE_SKEW_SECS);
        assert_eq!(clamp_skew(i64::MIN), -MAX_PLAUSIBLE_SKEW_SECS);
        assert_eq!(
            clamp_skew(MAX_PLAUSIBLE_SKEW_SECS + 1),
            MAX_PLAUSIBLE_SKEW_SECS
        );
    }

    #[test]
    fn status_maps_to_variant() {
        let body = r#"{"error":"Invalid credentials"}"#;
        assert!(matches!(
            status_to_error(401, body),
            CoreError::Unauthenticated { .. }
        ));
        assert!(matches!(
            status_to_error(403, body),
            CoreError::Forbidden { .. }
        ));
        assert!(matches!(
            status_to_error(400, body),
            CoreError::Validation { .. }
        ));
        assert!(matches!(
            status_to_error(409, body),
            CoreError::Server { status: 409, .. }
        ));
        assert!(matches!(
            status_to_error(503, body),
            CoreError::Transient { .. }
        ));
    }

    #[test]
    fn extracts_backend_error_message() {
        assert_eq!(
            extract_error_message(r#"{"error":"nope"}"#).as_deref(),
            Some("nope")
        );
        // Falls back to the status reason when the body isn't the envelope.
        if let CoreError::Validation {
            detail: message, ..
        } = status_to_error(400, "not json")
        {
            assert_eq!(message, "Bad Request");
        } else {
            panic!("expected validation");
        }
    }

    // ── extract_error_message: alternate envelope keys & malformed bodies ─────

    #[test]
    fn extract_error_message_reads_message_and_detail_keys() {
        // `error` is preferred, then `message`, then `detail`.
        assert_eq!(
            extract_error_message(r#"{"message":"middleware says no"}"#).as_deref(),
            Some("middleware says no")
        );
        assert_eq!(
            extract_error_message(r#"{"detail":"422 detail"}"#).as_deref(),
            Some("422 detail")
        );
        // `error` wins when several are present.
        assert_eq!(
            extract_error_message(r#"{"error":"first","message":"second"}"#).as_deref(),
            Some("first"),
        );
    }

    #[test]
    fn extract_error_message_is_none_for_non_envelope_bodies() {
        assert!(extract_error_message("").is_none());
        assert!(extract_error_message("plain text").is_none());
        assert!(extract_error_message("{}").is_none()); // valid JSON, no known key
        assert!(extract_error_message(r#"{"error":123}"#).is_none()); // non-string value
        assert!(extract_error_message("[1,2,3]").is_none()); // not an object
    }

    // ── status_to_error: the full classification table ───────────────────────

    #[test]
    fn status_to_error_403_surfaces_message_in_action() {
        // A network 403 has no resource/action pair; the server message rides in
        // `action` and `resource` is the generic "api".
        match status_to_error(403, r#"{"error":"insufficient role"}"#) {
            CoreError::Forbidden { resource, action } => {
                assert_eq!(resource, "api");
                assert_eq!(action, "insufficient role");
            }
            other => panic!("expected Forbidden, got {other:?}"),
        }
    }

    #[test]
    #[cfg_attr(feature = "edition", ignore = "the edition: it has one plan")]
    fn a_plan_refusal_keeps_its_code_and_feature() {
        let body = r#"{"error":"Kitchen screens are on the paid plan.","error_ar":"x","code":"plan_feature","feature":"kitchen"}"#;
        match status_to_error(403, body) {
            CoreError::Forbidden { resource, action } => {
                assert_eq!(resource, "plan_feature:kitchen");
                assert_eq!(action, "Kitchen screens are on the paid plan.");
            }
            other => panic!("expected Forbidden, got {other:?}"),
        }
        // The codes without a feature.
        for code in [
            "plan_branch_limit",
            "plan_device_limit",
            "plan_no_realtime",
            "plan_till_inactive",
        ] {
            match status_to_error(403, &format!(r#"{{"error":"x","code":"{code}"}}"#)) {
                CoreError::Forbidden { resource, .. } => assert_eq!(resource, code),
                other => panic!("{code}: expected Forbidden, got {other:?}"),
            }
        }
        // A plan refusal is the server's answer: it is not "offline".
        assert!(!is_connectivity_failure(&status_to_error(403, body)));
    }

    #[test]
    fn status_to_error_403_without_backend_envelope_is_blocked_not_forbidden() {
        // A firewall / WAF page is not our backend refusing the person: it must
        // never read as a permission problem, and never refuse a queued sale.
        for body in ["<html>Access denied</html>", "", "{}", "error code: 1020"] {
            match status_to_error(403, body) {
                CoreError::Offline { detail } => assert_eq!(detail, BLOCKED_UPSTREAM),
                other => panic!("{body:?}: expected Offline, got {other:?}"),
            }
        }
        assert!(is_connectivity_failure(&status_to_error(403, "<html/>")));
        // Our own 403 is still a refusal.
        assert!(!is_connectivity_failure(&status_to_error(
            403,
            r#"{"error":"no"}"#
        )));
    }

    #[test]
    fn a_coded_sign_in_refusal_keeps_its_code() {
        let body =
            r#"{"error":"You can't sign in at a till in this branch","code":"PIN_WRONG_BRANCH"}"#;
        match status_to_error(403, body) {
            CoreError::Forbidden { resource, action } => {
                assert_eq!(resource, "PIN_WRONG_BRANCH");
                assert_eq!(action, "You can't sign in at a till in this branch");
            }
            other => panic!("expected Forbidden, got {other:?}"),
        }
        // A suspended business keeps its code too (a staff code already).
        match status_to_error(403, r#"{"error":"suspended","code":"ORG_SUSPENDED"}"#) {
            CoreError::Forbidden { resource, .. } => assert_eq!(resource, "ORG_SUSPENDED"),
            other => panic!("expected Forbidden, got {other:?}"),
        }
    }

    #[test]
    fn payment_method_unavailable_is_one_refusal() {
        let body = r#"{"error":"Payment method `CIB` is not available at this till","code":"PAYMENT_METHOD_UNAVAILABLE"}"#;
        match status_to_error(422, body) {
            CoreError::Validation { field, detail } => {
                assert_eq!(field, "payment_method");
                assert_eq!(detail, PAYMENT_METHOD_UNAVAILABLE_DETAIL);
            }
            other => panic!("expected Validation, got {other:?}"),
        }
    }

    #[test]
    fn a_pin_delay_carries_its_seconds() {
        let body = r#"{"error":"Too many wrong PINs. Try again in 15 seconds.","code":"PIN_THROTTLED","retry_after_seconds":15}"#;
        let e = status_to_error(429, body);
        assert_eq!(pin_throttle_seconds(&e), Some(15));
        // Not a connectivity failure: a delayed PIN must never fall through to
        // the offline unlock, which would sidestep the delay.
        assert!(!is_connectivity_failure(&e));
        // Any other 429 (the per-address governor) is not a PIN delay.
        assert_eq!(
            pin_throttle_seconds(&status_to_error(429, "Too Many Requests")),
            None
        );
    }

    #[test]
    fn status_to_error_422_is_validation() {
        assert!(matches!(
            status_to_error(422, r#"{"error":"bad field"}"#),
            CoreError::Validation { .. }
        ));
    }

    /// P1: a 401 that says the PERSON is gone keeps its code, so the core can
    /// sign them out with words; every other 401 is as before.
    #[test]
    fn status_to_error_401_keeps_an_account_ended_code() {
        for code in [ACCOUNT_REMOVED, ACCOUNT_INACTIVE] {
            let e = status_to_error(401, &format!(r#"{{"error":"Gone","code":"{code}"}}"#));
            assert!(
                matches!(&e, CoreError::Unauthenticated { detail } if detail == code),
                "{e:?}"
            );
            assert_eq!(account_ended_code(&e), Some(code));
        }
        let old = status_to_error(
            401,
            r#"{"error":"Your session has ended.","code":"SESSION_REVOKED"}"#,
        );
        assert!(
            matches!(&old, CoreError::Unauthenticated { detail } if detail == "Your session has ended.")
        );
        assert_eq!(account_ended_code(&old), None);
        // Not a 401: never an account-ended answer.
        assert_eq!(
            account_ended_code(&status_to_error(
                403,
                r#"{"error":"x","code":"ACCOUNT_REMOVED"}"#
            )),
            None
        );
    }

    #[test]
    fn status_to_error_401_carries_message_in_detail() {
        match status_to_error(401, r#"{"error":"token expired"}"#) {
            CoreError::Unauthenticated { detail } => assert_eq!(detail, "token expired"),
            other => panic!("expected Unauthenticated, got {other:?}"),
        }
    }

    /// Decision #1: the closed month keeps its code to the wording, so the
    /// staff app says it in the person's language (`staff_error`).
    #[test]
    fn a_closed_period_keeps_its_code() {
        match status_to_error(
            409,
            r#"{"error":"PERIOD_CLOSED: approved","code":"PERIOD_CLOSED"}"#,
        ) {
            CoreError::Server {
                status,
                code,
                detail,
            } => {
                assert_eq!(
                    (status, code.as_str(), detail.as_str()),
                    (409, "PERIOD_CLOSED", "PERIOD_CLOSED: approved")
                );
            }
            other => panic!("expected Server, got {other:?}"),
        }
        // Any other coded 409 is as before.
        assert!(
            matches!(status_to_error(409, r#"{"error":"x","code":"OTHER"}"#), CoreError::Server { code, .. } if code == "Conflict")
        );
    }

    #[test]
    fn status_to_error_500_and_above_is_transient() {
        assert!(matches!(
            status_to_error(500, "{}"),
            CoreError::Transient { .. }
        ));
        assert!(matches!(
            status_to_error(502, "{}"),
            CoreError::Transient { .. }
        ));
        assert!(matches!(
            status_to_error(504, "{}"),
            CoreError::Transient { .. }
        ));
    }

    #[test]
    fn status_to_error_other_4xx_is_server_with_status_and_reason() {
        // 404 isn't special-cased here → Server, carrying the status + canonical
        // reason as the code, and the parsed message as the detail.
        match status_to_error(404, r#"{"error":"missing"}"#) {
            CoreError::Server {
                status,
                code,
                detail,
            } => {
                assert_eq!(status, 404);
                assert_eq!(code, "Not Found");
                assert_eq!(detail, "missing");
            }
            other => panic!("expected Server, got {other:?}"),
        }
        // 409 likewise (already covered for the matches!, here we check fields).
        match status_to_error(409, "not json") {
            CoreError::Server {
                status,
                code,
                detail,
            } => {
                assert_eq!(status, 409);
                assert_eq!(code, "Conflict");
                assert_eq!(detail, "Conflict"); // falls back to reason
            }
            other => panic!("expected Server, got {other:?}"),
        }
    }

    #[test]
    fn status_to_error_unknown_status_uses_generic_reason() {
        // 499 has no canonical reason → "error" string for both code and detail.
        match status_to_error(499, "not json") {
            CoreError::Server {
                status,
                code,
                detail,
            } => {
                assert_eq!(status, 499);
                assert_eq!(code, "error");
                assert_eq!(detail, "error");
            }
            other => panic!("expected Server, got {other:?}"),
        }
    }

    // ── map_api_error: ApiError<T> → CoreError ────────────────────────────────

    #[test]
    fn map_api_error_response_error_classifies_by_status() {
        let resp = madar_api::apis::ResponseContent::<()> {
            status: reqwest::StatusCode::UNAUTHORIZED,
            content: r#"{"error":"nope"}"#.into(),
            entity: None,
        };
        assert!(matches!(
            map_api_error(ApiError::ResponseError(resp)),
            CoreError::Unauthenticated { .. }
        ));

        let resp = madar_api::apis::ResponseContent::<()> {
            status: reqwest::StatusCode::INTERNAL_SERVER_ERROR,
            content: "boom".into(),
            entity: None,
        };
        assert!(matches!(
            map_api_error(ApiError::ResponseError(resp)),
            CoreError::Transient { .. }
        ));
    }

    #[test]
    fn map_api_error_serde_is_internal_decode_error() {
        // A 2xx body we can't decode is wire drift / our bug, never the user's.
        let serde_err = serde_json::from_str::<i32>("not a number").unwrap_err();
        match map_api_error::<()>(ApiError::Serde(serde_err)) {
            CoreError::Internal { detail } => assert!(detail.starts_with("decode:")),
            other => panic!("expected Internal, got {other:?}"),
        }
    }

    #[test]
    fn map_api_error_io_connectivity_kinds_are_offline() {
        // A connectivity io error (timeout / reset / refused) is OFFLINE, so the
        // drain reschedules WITHOUT burning the retry budget — a queued sale must
        // not dead-letter just because the network flaked.
        for kind in [
            std::io::ErrorKind::TimedOut,
            std::io::ErrorKind::ConnectionReset,
            std::io::ErrorKind::ConnectionRefused,
            std::io::ErrorKind::BrokenPipe,
            std::io::ErrorKind::UnexpectedEof,
        ] {
            let io = std::io::Error::new(kind, "net");
            assert!(
                matches!(
                    map_api_error::<()>(ApiError::Io(io)),
                    CoreError::Offline { .. }
                ),
                "io {kind:?} must map to Offline"
            );
        }
    }

    #[test]
    fn map_api_error_io_non_connectivity_is_transient() {
        // A genuine non-transport io error (e.g. bad data) is still Transient.
        let io = std::io::Error::new(std::io::ErrorKind::InvalidData, "bad");
        assert!(matches!(
            map_api_error::<()>(ApiError::Io(io)),
            CoreError::Transient { .. }
        ));
    }

    #[test]
    fn connectivity_failure_covers_portals_not_credential_rejections() {
        // Transport loss and captive-portal/proxy disguises → fall back to offline.
        assert!(is_connectivity_failure(&CoreError::Offline {
            detail: "x".into()
        }));
        assert!(is_connectivity_failure(&CoreError::Transient {
            detail: "x".into()
        }));
        assert!(
            is_connectivity_failure(&CoreError::Internal {
                detail: "decode: expected value".into()
            }),
            "a captive-portal HTML body (decode error) must fall back to offline"
        );
        for status in [408u16, 407, 511] {
            assert!(
                is_connectivity_failure(&CoreError::Server {
                    status,
                    code: "x".into(),
                    detail: "x".into()
                }),
                "portal/proxy status {status} must fall back to offline"
            );
        }
        // A real backend rejecting the teller MUST propagate, never retry offline.
        assert!(!is_connectivity_failure(&CoreError::Unauthenticated {
            detail: "wrong pin".into()
        }));
        assert!(!is_connectivity_failure(&CoreError::Forbidden {
            resource: "api".into(),
            action: "disabled".into()
        }));
        assert!(!is_connectivity_failure(&CoreError::Validation {
            field: String::new(),
            detail: "bad".into()
        }));
        assert!(!is_connectivity_failure(&CoreError::Server {
            status: 404,
            code: "x".into(),
            detail: "x".into()
        }));
        // A non-decode Internal (a real local bug) must not masquerade as offline.
        assert!(!is_connectivity_failure(&CoreError::Internal {
            detail: "db locked".into()
        }));
    }

    // ── parse_http_date: trimming, timezone token, partial dates ──────────────

    #[test]
    fn parse_http_date_trims_surrounding_whitespace() {
        assert_eq!(
            parse_http_date("  Thu, 01 Jan 1970 00:00:00 GMT  "),
            Some(0)
        );
    }

    #[test]
    fn parse_http_date_known_imf_fixdate() {
        // 2026-06-21T10:00:00Z is a Sunday; the weekday is checked against the date.
        let expected = madar_time::wire::parse_rfc3339("2026-06-21T10:00:00Z")
            .unwrap()
            .unix_timestamp();
        assert_eq!(
            parse_http_date("Sun, 21 Jun 2026 10:00:00 GMT"),
            Some(expected)
        );
    }

    /// What chrono 0.4.45's `NaiveDateTime::parse_from_str(s.trim(),
    /// "%a, %d %b %Y %H:%M:%S GMT")` gave (`.and_utc().timestamp()`), recorded
    /// from chrono itself before it left the tree.
    #[test]
    fn parse_http_date_reads_exactly_what_chrono_read() {
        const CHRONO: &[(&str, Option<i64>)] = &[
            ("Sun, 21 Jun 2026 10:00:00 GMT", Some(1782036000)),
            ("  Sun, 21 Jun 2026 10:00:00 GMT  ", Some(1782036000)),
            ("sun, 21 jun 2026 10:00:00 GMT", Some(1782036000)),
            ("SUN, 21 JUN 2026 10:00:00 GMT", Some(1782036000)),
            ("Sunday, 21 June 2026 10:00:00 GMT", None),
            ("Sun, 1 Jun 2026 10:00:00 GMT", None),
            ("Mon, 01 Jun 2026 10:00:00 GMT", Some(1780308000)),
            ("Mon, 1 Jun 2026 1:2:3 GMT", Some(1780275723)),
            ("Sun,21 Jun 2026 10:00:00 GMT", Some(1782036000)),
            ("Sun,  21 Jun  2026 10:00:00  GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00:00 UTC", None),
            ("Sun, 21 Jun 2026 10:00:00 gmt", None),
            ("Sun, 21 Jun 2026 10:00:00 GMTx", None),
            ("Mon, 21 Jun 2026 10:00:00 GMT", None),
            ("Sun, 21 Jun 26 10:00:00 GMT", Some(-61331868000)),
            ("Sun, 21 Jun 2026 10:00:60 GMT", Some(1782036059)),
            ("Sun, 21 Jun 2026 24:00:00 GMT", None),
            ("Sun, 31 Jun 2026 10:00:00 GMT", None),
            ("Sun , 21 Jun 2026 10:00:00 GMT", None),
            ("Sun, 21 Jun 02026 10:00:00 GMT", None),
            ("Sun, 21 Jun +2026 10:00:00 GMT", Some(1782036000)),
            ("Sun, 021 Jun 2026 10:00:00 GMT", None),
            ("Sun, 21 Jun 2026 10:00 GMT", None),
            ("Sun, 21 Jun 2026T10:00:00 GMT", None),
            ("Sun, 21 Jun 2026 10:00:00GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10 :00:00 GMT", None),
            ("Sun, 21 Jun 2026 10: 00:00 GMT", Some(1782036000)),
            ("Thu, 01 Jan 1970 00:00:00 GMT", Some(0)),
            ("Fri, 31 Dec 1999 23:59:59 GMT", Some(946684799)),
            ("Sun\t, 21 Jun 2026 10:00:00 GMT", None),
            ("Sun,\t21\tJun\t2026\t10:00:00\tGMT", Some(1782036000)),
            ("Sund, 21 Jun 2026 10:00:00 GMT", None),
            ("Su, 21 Jun 2026 10:00:00 GMT", None),
            ("Sun, 21 Junee 2026 10:00:00 GMT", None),
            ("", None),
            ("Sun, 21 Jun -2026 10:00:00 GMT", None),
            ("Sun, 21 Jun 2026 10:00:00 GMT\n", Some(1782036000)),
            ("Sun, 21 June 2026 10:00:00 GMT", None),
            ("Sun, 21 Jun 2026 10:00:00.5 GMT", None),
            ("Sun, 21 Jun 2026 10:00:00 +0000", None),
            ("Sun,\u{a0}21 Jun 2026 10:00:00 GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00:00\u{a0}GMT", Some(1782036000)),
            ("Sun, 21Jun 2026 10:00:00 GMT", Some(1782036000)),
            ("Sun, 21 Jun2026 10:00:00 GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00:00 GMT GMT", None),
            ("Sun, 21 Jun 2026  10:00:00 GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00:0 GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00: 0 GMT", Some(1782036000)),
            ("Sun, 21 Jun 2026 10:00:00 GM", None),
            ("Sat, 01 Jan 0000 00:00:00 GMT", Some(-62167219200)),
            ("Sat, 1 Jan 2000 00:00:00 GMT", Some(946684800)),
            ("Fri, 31 Dec 9999 23:59:59 GMT", Some(253402300799)),
            ("Sat, 01 Jan +10000 00:00:00 GMT", Some(253402300800)),
            ("Tue, 29 Feb 2028 12:00:00 GMT", Some(1835438400)),
            ("Sun, 21 Jun 2026 10:60:00 GMT", None),
            ("Sun, 21 Jun 2026 1:00:00 GMT", Some(1782003600)),
            ("Sun, 21 Jun 2026 10:00:00 \tGMT", Some(1782036000)),
            ("Sun,21Jun2026 10:00:00GMT", Some(1782036000)),
        ];
        for (input, want) in CHRONO {
            assert_eq!(parse_http_date(input), *want, "{input:?}");
        }
    }

    #[test]
    fn parse_http_date_rejects_non_gmt_and_garbage() {
        assert_eq!(parse_http_date("Thu, 01 Jan 1970 00:00:00 UTC"), None); // not GMT token
        assert_eq!(parse_http_date("1970-01-01T00:00:00Z"), None); // ISO, not IMF
        assert_eq!(parse_http_date(""), None);
    }

    // ── reason() ──────────────────────────────────────────────────────────────

    #[test]
    fn reason_maps_known_and_unknown_statuses() {
        assert_eq!(reason(200), "OK");
        assert_eq!(reason(404), "Not Found");
        assert_eq!(reason(418), "I'm a teapot");
        assert_eq!(reason(299), "error"); // no canonical reason
        assert_eq!(reason(0), "error"); // not a valid status code
    }

    // ── ApiClient::config defaults ────────────────────────────────────────────

    #[test]
    fn config_carries_base_path_user_agent_and_no_bearer_by_default() {
        let c = ApiClient::new(
            "http://example.test".into(),
            Arc::new(std::sync::atomic::AtomicI64::new(0)),
        )
        .unwrap();
        let cfg = c.config();
        assert_eq!(cfg.base_path, "http://example.test");
        assert!(cfg
            .user_agent
            .as_deref()
            .unwrap()
            .starts_with("madar-core/"));
        assert!(cfg.bearer_access_token.is_none());
        assert!(cfg.basic_auth.is_none());
        assert!(cfg.api_key.is_none());
    }
}
