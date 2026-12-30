//! The branch hub on this device (phase A2): the branch's signed list of
//! devices, this device's own key, and the encrypted links between them.
//!
//! **Nothing here happens until the server's bundle carries a list**, and no
//! link exists until that list says the hub is on: until then the shop's
//! network is `lan.rs` alone, as it always was, and stays beside this after.
//!
//! The keys, the list's checks and the links are the shared crate
//! `madar-link`; this file only feeds them from the store, the server and the
//! network's beacons. What the links carry is the hub's (`hub_run.rs`).

use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};
use std::time::Duration;

use madar_hub::line::Standing;
use madar_hub::DeviceId;
use madar_link::net::{Inbox, Links};
use madar_link::{Keep, LinkMsg, ListProblem, Own, ServerKey, SignedList, WrapSecret};

use crate::error::{CoreError, CoreResult};
use crate::store::Store;
use crate::MadarCore;

/// Where this device answers the others' links; any free port when it is
/// taken. Beside `lan::DEFAULT_TCP_PORT` and the beacons'.
pub const DEFAULT_LINK_PORT: u16 = 47602;

/// The hub version this app goes by: everything between the devices through
/// the shop's log, nothing by the old relay. The branch cannot be switched on
/// while one of its devices says less. 2: a sale is voided once in the shop, and
/// a void names itself.
const HUB_VERSION: u32 = 2;
/// The key and the version last given to the server.
pub(crate) const K_SPOKE: &str = "hub:spoke";

/// How soon to ask for the list again when the server did not say (no internet).
const LIST_AGAIN: Duration = Duration::from_secs(60);
/// ... and never sooner than this, whatever it said.
const LIST_SOONEST: Duration = Duration::from_secs(15);

/// `GET /devices/me/hub-list`.
#[derive(serde::Deserialize)]
struct HubListAnswer {
    list: SignedList,
    /// `None`: the hub is switched off, stop asking.
    #[serde(default)]
    again_in_seconds: Option<u32>,
    /// How far this device's pull must be before it works with the hub: bills
    /// from before the switch-on have no names the devices share. `None` with
    /// the hub on: not known yet.
    #[serde(default)]
    pull_past: Option<i64>,
}

/// What the app must do for the hub here, and what Settings shows.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct HubSetupView {
    /// The server asked this branch's devices for keys. False: do nothing.
    pub asked: bool,
    /// The branch has a hub.
    pub is_on: bool,
    /// The app must give the secret from the system's storage
    /// (`hub_unlock`, or `hub_unlock_desktop` on a computer).
    pub needs_secret: bool,
    /// The server lists the key this device holds.
    pub key_listed: bool,
    /// This device stays in the shop and works with its screen off, so the app
    /// keeps it running and reachable (Android: a foreground service).
    pub keep_awake: bool,
    /// This device counts only in front (an iPad, an Android kitchen screen),
    /// so the app keeps its screen on while it is.
    pub screen_on: bool,
    /// Devices linked now.
    pub links: u32,
}

/// The core's part of it.
#[derive(Default)]
pub(crate) struct Hub {
    own: Mutex<Option<Arc<Own>>>,
    links: Mutex<Option<Links>>,
    /// One start at a time.
    starting: tokio::sync::Mutex<()>,
    /// The app is not in front.
    away: AtomicBool,
    /// The loop that asks for the list runs.
    asking: AtomicBool,
    /// The hub's rules, while the hub is on (`hub_run.rs`).
    pub(crate) running: crate::hub_run::Running,
    /// How much longer the device has been on than it has: a test's sleep.
    #[cfg(test)]
    pub(crate) slept_ms: std::sync::atomic::AtomicI64,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Kept(Arc<Store>);

impl Keep for Kept {
    fn get(&self, name: &str) -> Option<String> {
        self.0.kv_get(name).ok().flatten()
    }
    fn put(&self, name: &str, text: &str) -> bool {
        self.0.kv_put(name, text).is_ok()
    }
}

struct Arrivals(Weak<MadarCore>);

impl Inbox for Arrivals {
    fn said(&self, from: &DeviceId, msg: LinkMsg) {
        if let Some(core) = self.0.upgrade() {
            core.hub_said(from, msg);
        }
    }
    fn up(&self, _peer: &DeviceId) {}
    fn down(&self, _peer: &DeviceId) {}
    fn list(&self, _list: SignedList) {
        if let Some(own) = self.0.upgrade().and_then(|c| c.hub_own()) {
            own.keep_list();
        }
    }
}

/// The published keys as `madar-link` reads them.
fn server_keys(json: &str) -> Vec<ServerKey> {
    let rows: Vec<serde_json::Value> = serde_json::from_str(json).unwrap_or_default();
    rows.iter()
        .filter_map(|k| {
            Some(ServerKey {
                kid: k.get("kid")?.as_str()?.to_string(),
                public_key: k.get("public_key")?.as_str()?.to_string(),
            })
        })
        .collect()
}

impl MadarCore {
    fn hub_server_keys(&self) -> Vec<ServerKey> {
        self.store
            .kv_get(crate::authz_snapshot::K_AUTHZ_KEYS)
            .ok()
            .flatten()
            .map(|t| server_keys(&t))
            .unwrap_or_default()
    }

    /// This device's side, for the branch it is bound to; made again when the
    /// device or its branch changed. `None` before it is bound to one.
    pub(crate) fn hub_own(&self) -> Option<Arc<Own>> {
        let branch = crate::device::load(&self.store)
            .branch_id
            .map(|b| b.trim().to_lowercase())
            .filter(|b| !b.is_empty())?;
        let me = DeviceId::new(self.lan_device_id().to_lowercase());
        let mut held = lock(&self.hub.own);
        if let Some(own) = held
            .as_ref()
            .filter(|o| o.directory().me() == &me && o.directory().branch() == branch)
        {
            return Some(own.clone());
        }
        let own = Arc::new(Own::new(
            me,
            branch,
            Arc::new(Kept(self.store.clone())),
            &self.hub_server_keys(),
        ));
        let another = held.replace(own.clone()).is_some();
        drop(held);
        // Only when it was somebody else a moment ago: at a start there is
        // nothing to stop, and what is known of the others' acts stays.
        if another {
            self.hub_links_stop();
            self.hub_run_drop();
        }
        Some(own)
    }

    /// The branch has a hub and this device is on its list.
    pub(crate) fn hub_on(&self) -> bool {
        self.hub_own().is_some_and(|o| o.directory().hub_on())
    }

    /// The branch whose network this device joins: the signed-in person's; with
    /// nobody signed in, the device's own, only where the branch has a hub.
    pub(crate) fn lan_branch(&self) -> Result<String, CoreError> {
        let session = self.current_session();
        if session.is_none() && self.hub_on() {
            if let Some(b) = crate::device::load(&self.store).branch_id {
                return Ok(b);
            }
        }
        session
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "sign in before starting the LAN relay".into(),
            })?
            .branch_id
            .ok_or_else(|| CoreError::Validation {
                field: "branch".into(),
                detail: "no branch bound".into(),
            })
    }

    /// Take the list the offline bundle just brought, if it brought one.
    pub(crate) async fn hub_take_list(&self) {
        let Some(bundle) = self
            .store
            .kv_get(crate::session::BUNDLE_KEY)
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
        else {
            return;
        };
        let Some(list) = bundle
            .get("device_list")
            .cloned()
            .and_then(|l| serde_json::from_value::<SignedList>(l).ok())
        else {
            return;
        };
        let past = bundle
            .get("hub_pull_past")
            .and_then(serde_json::Value::as_i64);
        self.hub_take(list, past).await;
        self.hub_keep_asking();
    }

    async fn hub_take(&self, list: SignedList, pull_past: Option<i64>) {
        let Some(own) = self.hub_own() else {
            return;
        };
        if let Some(seq) = pull_past {
            self.hub_pull_past(seq);
        }
        let mut taken = own.take(list.clone(), &self.hub_server_keys());
        if taken == Err(ListProblem::UnknownKey) && self.fetch_authz_keys().await.is_some() {
            taken = own.take(list, &self.hub_server_keys());
        }
        match taken {
            Ok(true) => {
                if let Some(links) = lock(&self.hub.links).as_ref() {
                    links.server_keys(self.hub_server_keys());
                    links.list_changed();
                }
            }
            Ok(false) | Err(ListProblem::Older) => {}
            Err(e) => crate::obs::capture_bg_error("hub.list", e.to_string()),
        }
        self.hub_links().await;
    }

    /// Ask the server for the list, with this device's own credential: the
    /// bundle comes only with a sign-in, and a device taken off the branch must
    /// not stay on this one's list until then. Hands the key in first when the
    /// server does not have it yet. How soon to ask again, `None`: stop.
    pub(crate) async fn hub_refresh_list(&self) -> Option<Duration> {
        let credential = self.device_credential()?;
        if !self.hub_own().is_some_and(|o| o.asked()) {
            return None;
        }
        self.hub_send_key().await;
        let device = self.lan_device_id();
        let answer = self
            .api
            .get_with_headers(
                "/devices/me/hub-list",
                &[
                    (crate::net::header::DEVICE, device.as_str()),
                    (crate::net::header::DEVICE_TOKEN, credential.as_str()),
                ],
            )
            .await
            .ok()
            .and_then(|t| serde_json::from_str::<HubListAnswer>(&t).ok());
        let Some(answer) = answer else {
            return Some(LIST_AGAIN);
        };
        self.hub_take(answer.list, answer.pull_past).await;
        answer
            .again_in_seconds
            .map(|s| Duration::from_secs(s.into()).max(LIST_SOONEST))
    }

    /// Keep the list fresh while the server says to, signed in or not. Nothing
    /// is asked where the server never spoke of a hub, once it says it is off,
    /// or while the app is away on a device that only counts in front.
    fn hub_keep_asking(&self) {
        if self.scheduler.manual.load(Ordering::SeqCst)
            || !self.hub_own().is_some_and(|o| o.asked())
            || self.hub.asking.swap(true, Ordering::SeqCst)
        {
            return;
        }
        let Ok(handle) = tokio::runtime::Handle::try_current() else {
            self.hub.asking.store(false, Ordering::SeqCst);
            return;
        };
        let weak = self.me.clone();
        handle.spawn(async move {
            let mut wait = LIST_AGAIN;
            loop {
                tokio::time::sleep(wait).await;
                let Some(core) = weak.upgrade() else { return };
                let again = if core.hub.away.load(Ordering::Relaxed) {
                    Some(LIST_AGAIN)
                } else {
                    core.hub_refresh_list().await
                };
                let Some(again) = again else {
                    core.hub.asking.store(false, Ordering::SeqCst);
                    return;
                };
                wait = again;
            }
        });
    }

    /// Hand this device's key to the server when it asks for one it does not
    /// list. `true`: it took it, and its next list says so.
    pub(crate) async fn hub_send_key(&self) -> bool {
        let Some(own) = self.hub_own() else {
            return false;
        };
        // Listed already, by an app that did not go by the hub yet: once more.
        let said = |key: &madar_link::KeyToSend| format!("{}:{HUB_VERSION}", key.public_key);
        let told = self.store.kv_get(K_SPOKE).ok().flatten();
        let again = || own.key_again().filter(|k| told != Some(said(k)));
        let Some(key) = own.to_send().or_else(again) else {
            return false;
        };
        let Some(credential) = self.device_credential() else {
            return false;
        };
        let device = self.lan_device_id();
        let sent = self
            .api
            .post_with_header(
                "/devices/me/hub-key",
                &serde_json::json!({ "public_key": key.public_key, "proof": key.proof,
                                     "speaks": HUB_VERSION }),
                &[
                    (crate::net::header::DEVICE, device.as_str()),
                    (crate::net::header::DEVICE_TOKEN, credential.as_str()),
                ],
            )
            .await
            .is_ok();
        if sent {
            let _ = self.store.kv_put(K_SPOKE, &said(&key));
        }
        sent
    }

    /// Open the links when the hub is on, and close them when it is not, when
    /// this device has no key yet, or while its app is behind another one and
    /// it only counts in front.
    async fn hub_links(&self) {
        let _one = self.hub.starting.lock().await;
        let Some(own) = self.hub_own() else {
            return;
        };
        // The rules first: a device without a working key goes by them too, as
        // one cut off from the others.
        self.hub_run_sync();
        let key = own.key().filter(|k| {
            // The server lists another key for this device: nobody would link.
            own.directory().hub_on()
                && own.directory().key_of(own.directory().me()) == Some(k.public())
        });
        let Some(key) = key.filter(|_| !self.hub.away.load(Ordering::Relaxed)) else {
            self.hub_links_stop();
            return;
        };
        if lock(&self.hub.links).is_some() {
            return;
        }
        let start = |port| {
            Links::start(
                key.clone(),
                own.directory().clone(),
                self.hub_server_keys(),
                Arc::new(Arrivals(self.me.clone())),
                port,
            )
        };
        let mut links = start(DEFAULT_LINK_PORT).await;
        if links.is_err() {
            links = start(0).await;
        }
        match links {
            Ok(l) => *lock(&self.hub.links) = Some(l),
            Err(e) => crate::obs::capture_bg_error("hub.links", e.to_string()),
        }
    }

    pub(crate) fn hub_links_stop(&self) {
        if let Some(links) = lock(&self.hub.links).take() {
            links.stop();
        }
    }

    /// The links open now.
    pub(crate) fn hub_links_now(&self) -> Option<Links> {
        lock(&self.hub.links).clone()
    }

    /// The app is behind another one, on a device that counts only in front.
    pub(crate) fn hub_away(&self) -> bool {
        self.hub.away.load(Ordering::Relaxed)
    }

    /// Nothing of the branch it was in (a wiped device).
    pub(crate) fn hub_reset(&self) {
        self.hub_links_stop();
        self.hub_run_drop();
        *lock(&self.hub.own) = None;
    }

    /// The port to say in the beacon, while the links answer.
    pub(crate) fn hub_link_port(&self) -> Option<u16> {
        lock(&self.hub.links).as_ref().map(Links::port)
    }

    /// `device` was heard at `host`: link with it at `port`, or at the usual
    /// one when all that is known is where it is (an iPad hears no beacons).
    pub(crate) fn hub_heard(&self, device: &str, host: &str, port: Option<u16>) {
        let links = lock(&self.hub.links).clone();
        if let (Some(links), Ok(ip)) = (links, host.parse::<IpAddr>()) {
            links.saw(
                &DeviceId::new(device.to_lowercase()),
                SocketAddr::new(ip, port.unwrap_or(DEFAULT_LINK_PORT)),
            );
        }
    }

    async fn hub_unlock_with(&self, secret: &WrapSecret) -> CoreResult<()> {
        let own = self.hub_own().ok_or_else(|| CoreError::Validation {
            field: "branch".into(),
            detail: "no branch bound".into(),
        })?;
        if !own.asked() {
            return Ok(());
        }
        // The rules first, whatever becomes of the key: a device without one is
        // cut off from the others, not without a hub.
        self.hub_run_ensure();
        own.unlock(secret).map_err(|e| CoreError::Internal {
            detail: e.to_string(),
        })?;
        // The links first: they do not need the internet.
        self.hub_links().await;
        // Hands the key in and brings the list that names it.
        self.hub_refresh_list().await;
        self.hub_keep_asking();
        Ok(())
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// What the app must do for the branch's hub here.
    pub fn hub_setup(&self) -> HubSetupView {
        let Some(own) = self.hub_own().filter(|o| o.asked()) else {
            return HubSetupView::default();
        };
        let list = own.directory();
        let me = list.device(list.me());
        let key = own.key().map(|k| k.public());
        let on = list.hub_on();
        let standing = me.as_ref().map(|d| d.standing).filter(|_| on);
        HubSetupView {
            asked: true,
            is_on: on,
            needs_secret: key.is_none(),
            key_listed: key.is_some() && me.as_ref().and_then(|d| d.key) == key,
            keep_awake: matches!(standing, Some(Standing::Fixed | Standing::AlwaysOn)),
            screen_on: matches!(
                standing,
                Some(Standing::WhileInFront | Standing::LastWhileInFront)
            ),
            links: lock(&self.hub.links)
                .as_ref()
                .map_or(0, |l| u32::try_from(l.up().len()).unwrap_or(u32::MAX)),
        }
    }

    /// A new secret for the system's storage (hex). The app stores it, reads it
    /// back, and gives what it read to [`Self::hub_unlock`].
    pub fn hub_new_secret(&self) -> Result<String, CoreError> {
        WrapSecret::generate()
            .map(|s| s.to_hex().to_string())
            .map_err(|e| CoreError::Internal {
                detail: e.to_string(),
            })
    }

    /// Open this device's key with the secret the system's storage gave. Only
    /// with one it really gave: when the storage cannot be read, try later.
    pub async fn hub_unlock(&self, secret: String) -> Result<(), CoreError> {
        let secret = WrapSecret::from_hex(&secret).map_err(|e| CoreError::Internal {
            detail: e.to_string(),
        })?;
        self.hub_unlock_with(&secret).await
    }

    /// [`Self::hub_unlock`] on Windows and Linux, which keep the secret beside
    /// the database (`hub_secret`).
    pub async fn hub_unlock_desktop(&self) -> Result<(), CoreError> {
        if !self.hub_own().is_some_and(|o| o.asked()) {
            return Ok(());
        }
        self.hub_run_ensure();
        let secret = crate::hub_secret::kept(&self.config.db_path)
            .map_err(|detail| CoreError::Internal { detail })?;
        self.hub_unlock_with(&secret).await
    }

    /// The app went behind another one, or came back. A device that only
    /// counts in front (an iPad, a phone, an Android kitchen screen) closes its
    /// links at once, so the others do not wait for it; one that stays in the
    /// shop keeps them.
    pub async fn hub_in_front(&self, front: bool) {
        let stays = self.hub_setup().keep_awake;
        self.hub.away.store(!front && !stays, Ordering::Relaxed);
        self.hub_run_ensure();
        if self.hub_own().is_some_and(|o| o.asked()) {
            self.hub_links().await;
        }
    }
}
