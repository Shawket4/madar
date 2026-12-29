//! Madar Kitchen on the Linux desktop.
//!
//! The screens are the phone app's own (react-native-web, `expo export -p web`),
//! in one Tauri window. They reach madar-core through `src/data/tauri-backend.ts`,
//! which has the phones' `Backend` API and calls the commands below: each one
//! is a line of delegation to `madar_kitchen_ffi::KitchenCore`, the surface the
//! phones reach through uniffi. No decision lives here.
//!
//! The screens make a few synchronous calls (`state()`, `lanStatus()`, the
//! section and reset writes) and Tauri's IPC is async, so the page keeps a
//! snapshot: injected before its first script runs (`window.__MADAR_KITCHEN_BOOT__`)
//! and re-read after every call (`kitchen_snapshot`).
//!
//! Not here, as on the POS's Windows and Linux builds: Firebase push (the
//! server's live stream and the LAN deliver), and native Bonjour (the core's
//! own mDNS and UDP beacon work on a desktop; Bonjour was for iOS).

use std::path::PathBuf;
use std::sync::Arc;

use madar_kitchen_ffi::{KitchenCore, KitchenError, KitchenListener};
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, State, WebviewUrl, WebviewWindowBuilder};

/// The production API; a local build may point elsewhere at COMPILE time
/// (`MADAR_API=http://127.0.0.1:8098 npm run desktop:build`), as the POS's
/// `--dart-define=MADAR_API`. A shipped build can't be redirected.
const API: &str = match option_env!("MADAR_API") {
    Some(v) => v,
    None => "https://api.madar-pos.cloud",
};
const ENV: &str = match option_env!("MADAR_ENV") {
    Some(v) => v,
    None => "prod",
};

struct Kitchen {
    core: Arc<KitchenCore>,
    /// The screen's own settings file, beside the core's data (as on phones).
    prefs: PathBuf,
}

/// A refusal, already worded by the core: becomes a `KitchenFailure` in the page.
#[derive(Serialize)]
struct Failure {
    message: String,
    offline: bool,
}

impl From<KitchenError> for Failure {
    fn from(e: KitchenError) -> Self {
        match e {
            KitchenError::Failed { message, offline } => Failure { message, offline },
        }
    }
}

type Answer<T> = Result<T, Failure>;

// The binding's shapes, as the uniffi bindings name them for the screens
// (camelCase): src/data/types.ts.

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct DeviceState {
    route: String,
    branch_id: Option<String>,
    branch_name: Option<String>,
    mode: String,
    section_ids: Vec<String>,
    user_name: Option<String>,
    user_role: Option<String>,
    pending: u32,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct LanStatus {
    running: bool,
    peer_count: u32,
    last_error: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Snapshot {
    state: DeviceState,
    lan: LanStatus,
    /// What a reset would be refused with now (`KitchenCore::reset_refusal`).
    reset_refusal: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Branch {
    id: String,
    name: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Section {
    id: String,
    name: String,
    is_default: bool,
    is_active: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Line {
    id: String,
    name: String,
    qty: i32,
    size_label: Option<String>,
    modifiers: Vec<String>,
    notes: Option<String>,
    station_id: Option<String>,
    station_name: Option<String>,
    bumped: bool,
    combo_name: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Ticket {
    id: String,
    kitchen_ref: Option<String>,
    display_ref: Option<String>,
    table_label: Option<String>,
    round_number: i32,
    source_type: String,
    status: String,
    created_at: String,
    fired_at_wall: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    ordered_at: Option<String>,
    items: Vec<Line>,
    finished_at: Option<String>,
}

fn snapshot(core: &KitchenCore) -> Snapshot {
    let s = core.state();
    let lan = core.lan_status();
    Snapshot {
        state: DeviceState {
            route: s.route,
            branch_id: s.branch_id,
            branch_name: s.branch_name,
            mode: s.mode,
            section_ids: s.section_ids,
            user_name: s.user_name,
            user_role: s.user_role,
            pending: s.pending,
        },
        lan: LanStatus {
            running: lan.running,
            peer_count: lan.peer_count,
            last_error: lan.last_error,
        },
        reset_refusal: core.reset_refusal(),
    }
}

#[tauri::command]
fn kitchen_snapshot(k: State<'_, Kitchen>) -> Snapshot {
    snapshot(&k.core)
}

#[tauri::command]
async fn kitchen_activate(
    k: State<'_, Kitchen>,
    code: String,
    stays_in_shop: bool,
) -> Answer<Branch> {
    k.core.set_stays_in_shop(stays_in_shop)?;
    let b = k.core.activate(code).await?;
    Ok(Branch {
        id: b.id,
        name: b.name,
    })
}

#[tauri::command]
async fn kitchen_ensure_session(k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.ensure_session().await?)
}

#[tauri::command]
async fn kitchen_stations(k: State<'_, Kitchen>) -> Answer<Vec<Section>> {
    Ok(k.core
        .stations()
        .await?
        .into_iter()
        .map(|s| Section {
            id: s.id,
            name: s.name,
            is_default: s.is_default,
            is_active: s.is_active,
        })
        .collect())
}

#[tauri::command]
fn kitchen_set_sections(
    k: State<'_, Kitchen>,
    mode: String,
    section_ids: Vec<String>,
) -> Answer<()> {
    Ok(k.core.set_sections(mode, section_ids)?)
}

#[tauri::command]
fn kitchen_clear_sections(k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.clear_sections()?)
}

#[tauri::command]
fn kitchen_reset_device(k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.reset_device()?)
}

#[tauri::command]
async fn kitchen_tickets(k: State<'_, Kitchen>) -> Answer<Vec<Ticket>> {
    Ok(k.core
        .tickets(None)
        .await?
        .into_iter()
        .map(|t| Ticket {
            id: t.id,
            kitchen_ref: t.kitchen_ref,
            display_ref: t.display_ref,
            table_label: t.table_label,
            round_number: t.round_number,
            source_type: t.source_type,
            status: t.status,
            created_at: t.created_at,
            fired_at_wall: t.fired_at_wall,
            ordered_at: t.ordered_at,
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
                    combo_name: l.combo_name,
                })
                .collect(),
            finished_at: t.finished_at,
        })
        .collect())
}

#[tauri::command]
async fn kitchen_bump(k: State<'_, Kitchen>, line_id: String) -> Answer<()> {
    Ok(k.core.bump(line_id).await?)
}

#[tauri::command]
async fn kitchen_unbump(k: State<'_, Kitchen>, line_id: String) -> Answer<()> {
    Ok(k.core.unbump(line_id).await?)
}

#[tauri::command]
async fn kitchen_sync_now(k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.sync_now().await?)
}

/// The live stream's three signals, as events to the page.
struct Events(AppHandle);

impl KitchenListener for Events {
    fn on_kitchen_change(&self) {
        let _ = self.0.emit("kitchen://change", ());
    }
    fn on_connection(&self, connected: bool) {
        let _ = self.0.emit("kitchen://connection", connected);
    }
    fn on_ping(&self) {
        let _ = self.0.emit("kitchen://ping", ());
    }
}

#[tauri::command]
async fn kitchen_start_realtime(app: AppHandle, k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.start_realtime(Arc::new(Events(app))).await?)
}

#[tauri::command]
fn kitchen_stop_realtime(k: State<'_, Kitchen>) {
    k.core.stop_realtime();
}

#[tauri::command]
fn kitchen_set_locale(k: State<'_, Kitchen>, locale: String) {
    k.core.set_locale(locale);
}

#[tauri::command]
async fn kitchen_lan_start(k: State<'_, Kitchen>) -> Answer<()> {
    Ok(k.core.lan_start().await?)
}

#[tauri::command]
fn kitchen_lan_stop(k: State<'_, Kitchen>) {
    k.core.lan_stop();
}

/// This screen's key for the branch hub, when the branch asks for one.
#[tauri::command]
async fn kitchen_hub_ensure(k: State<'_, Kitchen>) -> Answer<()> {
    let setup = k.core.hub_setup();
    if setup.asked && setup.needs_secret {
        k.core.hub_unlock_desktop().await?;
    }
    Ok(())
}

/// The screen's settings (theme, language, chime): a failure only costs the defaults.
#[tauri::command]
fn kitchen_save_prefs(k: State<'_, Kitchen>, json: String) {
    let _ = std::fs::write(&k.prefs, json);
}

/// `--fullscreen` (or `--kiosk`): a kitchen screen is usually a dedicated display.
fn fullscreen_requested() -> bool {
    std::env::args().any(|a| a == "--fullscreen" || a == "--kiosk")
}

pub fn run() {
    // `--version` answers without a display (CI's AppImage check in bare containers).
    if std::env::args().any(|a| a == "--version") {
        println!("Madar Kitchen {}", env!("CARGO_PKG_VERSION"));
        return;
    }
    // WebKitGTK's DMABUF renderer shows a blank window on some GPU drivers
    // (NVIDIA's, and a bundled WebKit against a host's Mesa). The board is a
    // mostly still page, so the shared-memory path costs nothing that shows.
    // Set it to 0 before starting to try the DMABUF renderer.
    if std::env::var_os("WEBKIT_DISABLE_DMABUF_RENDERER").is_none() {
        std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1");
    }
    tauri::Builder::default()
        // A second launch raises the first: two copies would share one store.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .setup(|app| {
            let data = app.path().app_data_dir()?;
            let dir = data.join("madar-kitchen");
            let core = KitchenCore::new(
                dir.to_string_lossy().into_owned(),
                API.into(),
                ENV.into(),
                "ar".into(),
            )
            .map_err(|e| Box::new(std::io::Error::other(e.to_string())))?;
            let prefs = data.join("kitchen-prefs.json");
            // What the page's synchronous reads answer before its first call.
            let boot = serde_json::json!({
                "snapshot": snapshot(&core),
                "prefs": std::fs::read_to_string(&prefs).ok(),
            });
            app.manage(Kitchen { core, prefs });
            let window = WebviewWindowBuilder::new(app, "main", WebviewUrl::default())
                .title("Madar Kitchen")
                .inner_size(1280.0, 800.0)
                .min_inner_size(720.0, 460.0)
                .maximized(true)
                .fullscreen(fullscreen_requested())
                .initialization_script(&format!("window.__MADAR_KITCHEN_BOOT__ = {boot};"))
                .build()?;
            let _ = window.set_focus();
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            kitchen_snapshot,
            kitchen_activate,
            kitchen_ensure_session,
            kitchen_stations,
            kitchen_set_sections,
            kitchen_clear_sections,
            kitchen_reset_device,
            kitchen_tickets,
            kitchen_bump,
            kitchen_unbump,
            kitchen_sync_now,
            kitchen_start_realtime,
            kitchen_stop_realtime,
            kitchen_set_locale,
            kitchen_lan_start,
            kitchen_lan_stop,
            kitchen_hub_ensure,
            kitchen_save_prefs,
        ])
        .run(tauri::generate_context!())
        .expect("Madar Kitchen failed to start");
}
