//! Madar Kitchen's binding to madar-core (uniffi → React Native via ubrn).
//!
//! Binding code only: every call delegates to `MadarCore`. The one thing kept
//! here is what the core's device binding can't hold yet — the kitchen mode
//! (sections or expo) and the extra sections a device covers (spec KB-1, DV-1);
//! it lives in `kitchen-device.json` beside the core's store until the core's
//! `DeviceConfig` grows those fields.

use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use madar_core::error::CoreError;
use madar_core::realtime::{EventListener, RealtimeEvent, RealtimePlayer};
use madar_core::{MadarConfig, MadarCore};

uniffi::setup_scaffolding!();

/// One runtime for the core's supervisors (realtime, outbox drain) and every call.
fn rt() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .enable_all()
            .thread_name("madar-kitchen")
            .build()
            .expect("tokio runtime")
    })
}

// ── Errors ───────────────────────────────────────────────────────────────────

#[derive(Debug, uniffi::Error)]
pub enum KitchenError {
    /// `message` is already worded for a person (core-localized or the server's).
    Failed { message: String, offline: bool },
}

impl std::fmt::Display for KitchenError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            KitchenError::Failed { message, .. } => f.write_str(message),
        }
    }
}
impl std::error::Error for KitchenError {}

/// The Flutter bridge's `humanMessage` (ported in the Slint pilot too).
fn human(core: &MadarCore, e: &CoreError) -> KitchenError {
    let or = |detail: &str| {
        if detail.trim().is_empty() {
            core.tr("err.generic".into())
        } else {
            detail.to_string()
        }
    };
    let message = match e {
        CoreError::Offline { detail } if detail == madar_core::net::BLOCKED_UPSTREAM => {
            core.tr("err.blocked_upstream".into())
        }
        CoreError::Offline { .. } => core.tr("err.needs_connection".into()),
        CoreError::Unauthenticated { detail } => or(detail),
        CoreError::Validation { field, detail } => {
            if field.trim().is_empty() {
                or(detail)
            } else {
                or(&format!("{} {detail}", field.replace('_', " ")))
            }
        }
        CoreError::Server { detail, .. } => or(detail),
        CoreError::Transient { .. } => core.tr("err.network".into()),
        // A plan refusal (`plan_feature:kitchen`, `plan_device_limit`…): the
        // plan's own sentence in the screen's language, "Kitchen screens are
        // on the paid plan." when a Free shop tries to activate one.
        CoreError::Forbidden { resource, .. } if core.plan_refusal_words(resource).is_some() => {
            core.plan_refusal_words(resource).unwrap_or_default()
        }
        CoreError::Forbidden { resource, action }
            if !action.trim().is_empty()
                && resource.len() > 1
                && resource
                    .bytes()
                    .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_') =>
        {
            action.clone()
        }
        CoreError::Forbidden { .. } => core.tr("err.not_allowed".into()),
        CoreError::Internal { detail } => or(detail),
    };
    let offline = matches!(e, CoreError::Offline { .. } | CoreError::Transient { .. });
    KitchenError::Failed { message, offline }
}

fn internal(message: impl ToString) -> KitchenError {
    KitchenError::Failed {
        message: message.to_string(),
        offline: false,
    }
}

// ── Views ────────────────────────────────────────────────────────────────────

#[derive(uniffi::Record)]
pub struct KitchenState {
    /// `setup` (not activated yet) · `sections` (pick what this screen shows)
    /// · `board`.
    pub route: String,
    pub branch_id: Option<String>,
    pub branch_name: Option<String>,
    /// `sections` | `expo`
    pub mode: String,
    pub section_ids: Vec<String>,
    /// The screen's own name (its branch-plan slot, e.g. "Grill screen").
    pub user_name: Option<String>,
    pub user_role: Option<String>,
    /// Bumps (and other writes) still in the outbox (KB-7).
    pub pending: u32,
}

#[derive(uniffi::Record)]
pub struct Branch {
    pub id: String,
    pub name: String,
}

#[derive(uniffi::Record)]
pub struct Station {
    pub id: String,
    pub name: String,
    pub is_default: bool,
    pub is_active: bool,
}

#[derive(uniffi::Record)]
pub struct Ticket {
    pub id: String,
    pub kitchen_ref: Option<String>,
    /// The short number people read, as the POS prints it (`36B-12`, `T-10`).
    pub display_ref: Option<String>,
    pub table_label: Option<String>,
    pub round_number: i32,
    /// `order` (teller) | `open_ticket` (waiter)
    pub source_type: String,
    /// firing | ready | voided
    pub status: String,
    pub created_at: String,
    /// When it was fired, on the branch's wall clock (`2026-12-28T19:05:00`,
    /// no zone): the time a card shows. `created_at` is for ages only.
    pub fired_at_wall: Option<String>,
    /// "Ordered at 2:05 PM", for a card older than 15 minutes; only where the
    /// branch has a main device.
    pub ordered_at: Option<String>,
    pub items: Vec<Line>,
    /// When the kitchen finished it (its last line bumped), for a ticket the
    /// board keeps a while after that: the Expo's Ready lane and Recall (sweep
    /// APPS-W2-1). `None` while it is open.
    pub finished_at: Option<String>,
}

#[derive(uniffi::Record)]
pub struct Line {
    pub id: String,
    pub name: String,
    pub qty: i32,
    pub size_label: Option<String>,
    pub modifiers: Vec<String>,
    pub notes: Option<String>,
    pub station_id: Option<String>,
    pub station_name: Option<String>,
    pub bumped: bool,
    pub combo_name: Option<String>,
}

/// What the host hears from the realtime stream. Must return promptly.
#[uniffi::export(with_foreign)]
pub trait KitchenListener: Send + Sync {
    /// A `kitchen.*` event (or a resync): re-read the board.
    fn on_kitchen_change(&self);
    fn on_connection(&self, connected: bool);
    /// The core decided this deserves the new-order chime (KB-5).
    fn on_ping(&self);
}

struct Bridge(Arc<dyn KitchenListener>);

impl EventListener for Bridge {
    fn on_event(&self, event: RealtimeEvent) {
        if event.event_type.starts_with("kitchen.")
            || event.event_type.starts_with("ticket.")
            || event.event_type == "sync.changed"
        {
            self.0.on_kitchen_change();
        }
    }
    fn on_connection_changed(&self, connected: bool) {
        self.0.on_connection(connected);
    }
}
impl RealtimePlayer for Bridge {
    fn play_ping(&self) {
        self.0.on_ping();
    }
    fn post_notification(&self, _title: String, _body: String, _tag: String) {}
    fn haptic(&self) {}
}

// ── The device's kitchen binding (mode + sections) ───────────────────────────

#[derive(Default)]
struct Binding {
    mode: String,
    section_ids: Vec<String>,
}

fn read_binding(path: &PathBuf) -> Option<Binding> {
    let v: serde_json::Value = serde_json::from_slice(&std::fs::read(path).ok()?).ok()?;
    let mode = v.get("mode")?.as_str()?.to_string();
    let section_ids = v
        .get("section_ids")?
        .as_array()?
        .iter()
        .filter_map(|s| s.as_str().map(String::from))
        .collect();
    Some(Binding { mode, section_ids })
}

// ── The object ───────────────────────────────────────────────────────────────

#[derive(uniffi::Object)]
pub struct KitchenCore {
    core: Arc<MadarCore>,
    binding_path: PathBuf,
    /// When this screen last asked for the branch's people.
    people_asked: Arc<Mutex<Option<Instant>>>,
}

/// How long a changed PIN or a new manager may take to reach a kitchen screen
/// that checks PINs by itself.
const PEOPLE_EVERY: Duration = Duration::from_secs(600);

/// Is it time to ask for the branch's people again? Asking counts at once, so
/// two refreshes together ask once.
fn due(asked: &Mutex<Option<Instant>>, now: Instant) -> bool {
    let mut last = asked.lock().unwrap_or_else(|e| e.into_inner());
    if last.is_some_and(|t| now.duration_since(t) < PEOPLE_EVERY) {
        return false;
    }
    *last = Some(now);
    true
}

/// Runs `f` on the core's runtime and awaits it from whatever executor the host uses.
async fn on_rt<T: Send + 'static>(
    f: impl std::future::Future<Output = T> + Send + 'static,
) -> Result<T, KitchenError> {
    rt().spawn(f).await.map_err(internal)
}

#[uniffi::export(async_runtime = "tokio")]
impl KitchenCore {
    /// Boot: open the store under `data_dir` and restore the cached session.
    #[uniffi::constructor]
    pub fn new(
        data_dir: String,
        api_url: String,
        environment: String,
        locale: String,
    ) -> Result<Arc<Self>, KitchenError> {
        let dir = PathBuf::from(data_dir);
        std::fs::create_dir_all(&dir).map_err(internal)?;
        let db_path = dir.join("madar.db").to_string_lossy().to_string();
        let _guard = rt().enter(); // the core spawns its supervisors on this runtime
        let core = MadarCore::new(MadarConfig {
            base_url: api_url,
            environment,
            db_path,
            locale,
            // `kds/<version>`: the server's name for a kitchen screen (combos
            // on its menu reads, never an old POS). It was `kitchen/…`, which
            // the core sent as `pos/kitchen/…`: a POS with no version. The
            // release build compiles in the app's version (kitchen-release.yml).
            app_version: Some(format!(
                "kds/{}",
                option_env!("MADAR_APP_VERSION").unwrap_or(env!("CARGO_PKG_VERSION"))
            )),
        })
        .map_err(|e| internal(format!("{e:?}")))?;
        let _ = core.restore_session_cached();
        Ok(Arc::new(Self {
            core,
            binding_path: dir.join("kitchen-device.json"),
            people_asked: Arc::default(),
        }))
    }

    pub fn state(&self) -> KitchenState {
        let cfg = self.core.device_config();
        let session = self.core.current_session();
        let binding = read_binding(&self.binding_path);
        // No code, no board: a session left over from the PIN sign-in doesn't count.
        let route = if cfg.branch_id.as_deref().unwrap_or("").is_empty()
            || session.is_none()
            || !self.core.has_device_credential()
        {
            "setup"
        } else if binding.is_none() {
            "sections"
        } else {
            "board"
        };
        let b = binding.unwrap_or_default();
        KitchenState {
            route: route.into(),
            branch_id: cfg.branch_id,
            branch_name: cfg.branch_name,
            mode: if b.mode.is_empty() {
                "sections".into()
            } else {
                b.mode
            },
            section_ids: b.section_ids,
            user_name: session.as_ref().map(|s| s.display_name.clone()),
            user_role: session.map(|s| s.role),
            pending: self.core.pending_outbox_count().unwrap_or(0),
        }
    }

    /// "Does this screen stay in the shop?", asked while it is set up and sent
    /// with its code. One that stays checks a manager's PIN by itself, and may
    /// take over when the shop's main device is off. A manager can change the
    /// answer later, on the device's page.
    pub fn set_stays_in_shop(&self, stays: bool) -> Result<(), KitchenError> {
        self.core
            .set_stays_in_shop(stays)
            .map_err(|e| human(&self.core, &e))
    }

    /// Device setup (DV-1), the only sign-in a kitchen ever does: the
    /// activation code a manager made for this screen in the dashboard's
    /// branch plan. It binds the branch, keeps the screen's own credential,
    /// and signs the screen in with it. Online-only. No person, no account.
    pub async fn activate(&self, code: String) -> Result<Branch, KitchenError> {
        let core = self.core.clone();
        let path = self.binding_path.clone();
        on_rt(async move {
            let branch = core
                .activate_device(code)
                .await
                .map_err(|e| human(&core, &e))?;
            let _ = std::fs::remove_file(&path);
            core.device_sign_in().await.map_err(|e| human(&core, &e))?;
            Ok(Branch {
                id: branch.id,
                name: branch.name,
            })
        })
        .await?
    }

    /// Keep the screen signed in: when its session is missing, close to
    /// expiry or refused, mint a new one from the device credential. Cheap to
    /// call on every refresh; offline it fails quietly and the board keeps
    /// working from local rows until the network is back.
    pub async fn ensure_session(&self) -> Result<(), KitchenError> {
        let core = self.core.clone();
        let path = self.binding_path.clone();
        let asked = self.people_asked.clone();
        on_rt(async move {
            if !core.device_session_due() {
                if due(&asked, Instant::now()) {
                    core.refresh_people().await;
                }
                return Ok(());
            }
            core.device_sign_in().await.map(|_| ()).map_err(|e| {
                // A retired screen was wiped by the core: forget its sections too.
                if core
                    .device_config()
                    .branch_id
                    .unwrap_or_default()
                    .is_empty()
                {
                    let _ = std::fs::remove_file(&path);
                }
                human(&core, &e)
            })
        })
        .await?
    }

    /// Hand Firebase's token to the server (FCM, `app = kds`): the fallback
    /// that reaches this screen when neither the LAN nor the live stream does.
    pub async fn set_push_token(
        &self,
        token: String,
        locale: String,
        platform: String,
    ) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            core.set_kitchen_push_token(token, locale, platform)
                .await
                .map_err(|e| human(&core, &e))
        })
        .await?
    }

    /// The branch's sections (`kitchen_stations`), from the synced settings.
    /// A device bound a moment ago may not hold them yet: wait briefly for the fill.
    pub async fn stations(&self) -> Result<Vec<Station>, KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            // ponytail: polls up to ~5 s for the background fill; a proper "wait for
            // branch settings" signal from the core would replace it.
            for _ in 0..10 {
                let list = core
                    .kds_list_stations()
                    .await
                    .map_err(|e| human(&core, &e))?;
                if !list.is_empty() {
                    return Ok(list
                        .into_iter()
                        .map(|s| Station {
                            id: s.id,
                            name: s.name,
                            is_default: s.is_default,
                            is_active: s.is_active,
                        })
                        .collect());
                }
                tokio::time::sleep(std::time::Duration::from_millis(500)).await;
            }
            Ok(vec![])
        })
        .await?
    }

    /// What this screen shows (KB-1, EX-1). The core keeps one station; for expo
    /// it is the first id given (the default section).
    pub fn set_sections(&self, mode: String, section_ids: Vec<String>) -> Result<(), KitchenError> {
        self.core
            .set_device_station(section_ids.first().cloned())
            .map_err(|e| human(&self.core, &e))?;
        let json = serde_json::json!({ "mode": mode, "section_ids": section_ids });
        std::fs::write(&self.binding_path, json.to_string()).map_err(internal)
    }

    /// Back to choosing sections (keeps the branch and the signed-in person).
    pub fn clear_sections(&self) -> Result<(), KitchenError> {
        let _ = std::fs::remove_file(&self.binding_path);
        Ok(())
    }

    /// Full reset to a first launch (new branch). The core refuses while work is unsynced.
    pub fn reset_device(&self) -> Result<(), KitchenError> {
        self.core.unsubscribe_realtime();
        self.core
            .start_reconfigure()
            .map_err(|e| human(&self.core, &e))?;
        let _ = std::fs::remove_file(&self.binding_path);
        Ok(())
    }

    /// Open kitchen tickets, and the ones the kitchen finished in the last half
    /// hour (`finished_at` set: the Expo's Ready lane, Recall); `station_id`
    /// limits to those with work there. Local rows only, with queued bumps and
    /// LAN fires overlaid (no network).
    pub async fn tickets(&self, station_id: Option<String>) -> Result<Vec<Ticket>, KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            let list = core
                .kds_board(station_id)
                .await
                .map_err(|e| human(&core, &e))?;
            Ok(list
                .into_iter()
                .map(
                    |madar_core::kds::KdsBoardTicket {
                         ticket: t,
                         finished_at,
                     }| Ticket {
                        // In this device's clock: the app ages cards with it.
                        finished_at: finished_at.map(|at| core.on_device_clock(at)),
                        display_ref: madar_core::kds::display_ref(
                            t.kitchen_ref.as_deref(),
                            &t.source_type,
                        ),
                        fired_at_wall: core.branch_wall_time(t.created_at.clone()),
                        ordered_at: core.kitchen_ordered_at(&t.created_at),
                        id: t.id,
                        kitchen_ref: t.kitchen_ref,
                        table_label: t.table_label,
                        round_number: t.round_number,
                        source_type: t.source_type,
                        status: t.status,
                        created_at: core.on_device_clock(t.created_at),
                        items: t
                            .items
                            .into_iter()
                            .map(|l| Line {
                                id: l.id,
                                name: l.name,
                                qty: l.qty,
                                size_label: l.size_label,
                                modifiers: l.modifiers,
                                notes: l.notes,
                                station_id: l.station_id,
                                station_name: l.station_name,
                                bumped: l.bumped,
                                combo_name: l.combo.map(|c| c.name),
                            })
                            .collect(),
                    },
                )
                .collect())
        })
        .await?
    }

    /// Bump a line: outbox first, then drained (offline-safe, AT-2).
    pub async fn bump(&self, item_id: String) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move { core.kds_bump(item_id).await.map_err(|e| human(&core, &e)) }).await?
    }

    pub async fn unbump(&self, item_id: String) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move { core.kds_unbump(item_id).await.map_err(|e| human(&core, &e)) }).await?
    }

    /// Pull the branch now (boot, manual refresh). Errors are worded; offline is not fatal.
    pub async fn sync_now(&self) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            core.sync_now()
                .await
                .map(|_| ())
                .map_err(|e| human(&core, &e))
        })
        .await?
    }

    /// Subscribe to the branch's realtime stream. Idempotent in the core.
    pub async fn start_realtime(
        &self,
        listener: Arc<dyn KitchenListener>,
    ) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            let bridge = Arc::new(Bridge(listener));
            core.start_realtime(
                Box::new(Bridge(bridge.0.clone())),
                Box::new(Bridge(bridge.0.clone())),
            )
            .await
            .map_err(|e| human(&core, &e))
        })
        .await?
    }

    pub fn stop_realtime(&self) {
        self.core.unsubscribe_realtime();
    }

    /// `ar` / `en`: item names and core messages re-resolve on the next read.
    pub fn set_locale(&self, locale: String) {
        self.core.set_locale(locale);
    }

    // ── LAN (spec LN-1..5) ──────────────────────────────────────────────────
    // The core's LAN relay: fires from a POS on the same network reach this
    // board with no internet, and bumps go back the same way. The LAN is a
    // delivery path only — every bump is still outbox-first and synced later.

    /// Start the relay for the branch. Idempotent; needs the LAN key, which
    /// the screen's sign-in caches (an activated screen is a registered device).
    pub async fn lan_start(&self) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move { core.lan_start().await.map_err(|e| human(&core, &e)) }).await?
    }

    pub fn lan_stop(&self) {
        self.core.lan_stop();
    }

    pub fn lan_status(&self) -> LanStatus {
        let s = self.core.lan_status();
        LanStatus {
            running: s.running,
            peer_count: s.peer_count,
            last_error: s.last_error,
        }
    }

    // ── The branch hub (phase A2) ───────────────────────────────────────────

    /// What the screen must do for the branch's hub; all false where the branch
    /// has none.
    pub fn hub_setup(&self) -> HubSetup {
        let s = self.core.hub_setup();
        HubSetup {
            asked: s.asked,
            on: s.is_on,
            needs_secret: s.needs_secret,
            // A kitchen screen has only its screen to keep it running.
            screen_on: s.screen_on || s.keep_awake,
            links: s.links,
        }
    }

    /// A new secret for the system's key storage: store it, read it back, give
    /// what was read to [`Self::hub_unlock`]. Never log it.
    pub fn hub_new_secret(&self) -> Result<String, KitchenError> {
        self.core
            .hub_new_secret()
            .map_err(|e| human(&self.core, &e))
    }

    /// Open this screen's key with the secret the system's storage gave.
    pub async fn hub_unlock(&self, secret: String) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move { core.hub_unlock(secret).await.map_err(|e| human(&core, &e)) }).await?
    }

    /// The same on Windows and Linux, where the core keeps the secret.
    pub async fn hub_unlock_desktop(&self) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            core.hub_unlock_desktop()
                .await
                .map_err(|e| human(&core, &e))
        })
        .await?
    }

    /// The app went behind another one (`false`) or came back.
    pub async fn hub_in_front(&self, front: bool) -> Result<(), KitchenError> {
        let core = self.core.clone();
        on_rt(async move {
            core.hub_in_front(front).await;
            Ok(())
        })
        .await?
    }

    /// What to advertise over the system's Bonjour (`_madar._tcp`); `None`
    /// while the relay is down. iOS blocks the core's own multicast discovery
    /// without a restricted entitlement, so the host advertises and browses.
    pub fn lan_advert(&self) -> Option<LanAdvert> {
        self.core.lan_advert().map(|a| LanAdvert {
            device_id: a.device_id,
            branch_id: a.branch_id,
            role: a.role,
            station_id: a.station_id,
            device_code: a.device_code,
            tcp_port: a.tcp_port,
        })
    }

    /// A peer the host's Bonjour resolved. The core filters by branch and
    /// skips this device; re-note live peers every few seconds (12 s TTL).
    #[allow(clippy::too_many_arguments)]
    pub fn lan_note_peer(
        &self,
        device_id: String,
        branch_id: String,
        host: String,
        port: u16,
        role: String,
        station_id: Option<String>,
        device_code: Option<String>,
    ) -> bool {
        self.core.lan_note_peer(
            device_id,
            branch_id,
            host,
            port,
            role,
            station_id,
            device_code,
        )
    }
}

// ── For hosts that link this crate directly ────────────────────────────────
// Plain Rust, not exported through uniffi (the phone bindings are unchanged).
// The Linux desktop kitchen (apps/kitchen/src-tauri) reaches KitchenCore over
// Tauri's async IPC, so the screens' synchronous calls are answered from a
// snapshot it keeps; this is what that snapshot needs beyond `state()`.
impl KitchenCore {
    /// The words `reset_device` would refuse with right now, or `None` when it
    /// would go through: the same check (`reconfigure_readiness`) and the same
    /// wording (`human`) as the refusal itself.
    pub fn reset_refusal(&self) -> Option<String> {
        let ready = self.core.reconfigure_readiness();
        if ready.allowed {
            return None;
        }
        let detail = ready
            .blockers
            .iter()
            .map(|b| b.label.as_str())
            .collect::<Vec<_>>()
            .join("; ");
        let KitchenError::Failed { message, .. } = human(
            &self.core,
            &CoreError::Validation {
                field: "reconfigure".into(),
                detail,
            },
        );
        Some(message)
    }
}

/// What the screen must do for the branch's hub (`madar_core::branch_hub`).
#[derive(uniffi::Record, Debug, Clone, PartialEq, Eq)]
pub struct HubSetup {
    pub asked: bool,
    pub on: bool,
    pub needs_secret: bool,
    /// Keep the screen on: the shop counts on this screen being there.
    pub screen_on: bool,
    pub links: u32,
}

#[derive(uniffi::Record)]
pub struct LanStatus {
    pub running: bool,
    /// Live discovered peers + manual hubs.
    pub peer_count: u32,
    pub last_error: Option<String>,
}

#[derive(uniffi::Record)]
pub struct LanAdvert {
    pub device_id: String,
    pub branch_id: String,
    pub role: String,
    pub station_id: Option<String>,
    pub device_code: Option<String>,
    pub tcp_port: u16,
}

#[cfg(test)]
mod tests {
    use super::*;

    fn core(locale: &str) -> Arc<MadarCore> {
        MadarCore::new(madar_core::MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "test".into(),
            db_path: String::new(),
            locale: locale.into(),
            app_version: None,
        })
        .expect("core")
    }

    #[test]
    fn a_screen_asks_for_its_people_every_ten_minutes_not_every_refresh() {
        let (asked, start) = (Mutex::new(None), Instant::now());
        let at = |s: u64| due(&asked, start + Duration::from_secs(s));
        assert!(at(0));
        assert!(!at(0) && !at(599));
        assert!(at(600));
        assert!(!at(601));
    }

    fn said(core: &MadarCore, e: CoreError) -> String {
        match human(core, &e) {
            KitchenError::Failed { message, .. } => message,
        }
    }

    /// A Free shop activating a kitchen screen is told why, in the screen's
    /// language, with the plan's own sentence (not "no permission").
    #[test]
    fn a_free_shop_is_told_kitchen_screens_are_on_the_paid_plan() {
        let refused = || CoreError::Forbidden {
            resource: "plan_feature:kitchen".into(),
            action: "Kitchen screens are on the paid plan.".into(),
        };
        assert_eq!(
            said(&core("en"), refused()),
            "Kitchen screens are on the paid plan."
        );
        assert_eq!(
            said(&core("ar"), refused()),
            "شاشات المطبخ متاحة في الخطة المدفوعة."
        );
        // The limit for a kind the plan has none of says the same.
        let limit = CoreError::Forbidden {
            resource: "plan_device_limit:kitchen".into(),
            action: String::new(),
        };
        assert_eq!(
            said(&core("en"), limit),
            "Kitchen screens are on the paid plan."
        );
        // Any other 403 is unchanged.
        let other = CoreError::Forbidden {
            resource: "api".into(),
            action: "no".into(),
        };
        assert_eq!(
            said(&core("en"), other),
            core("en").tr("err.not_allowed".into())
        );
    }
}
