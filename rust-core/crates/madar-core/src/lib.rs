//! Madar POS shared core.
//!
//! THE ONE RULE: all real logic lives here. The Swift (iPhone/iPad) and Kotlin
//! (Android + desktop) apps are UI and platform glue only — they call into this
//! library over UniFFI for data, business rules, API calls, offline/sync and
//! printing. If a piece of logic could ever differ between platforms, that's a
//! bug; it belongs in Rust.
//!
//! Build-out is phased (see ../../../PLAN.md):
//!   Phase 1 (here): core skeleton + UniFFI bindings proven on every platform.
//!   Phase 2: API client (crates/madar-api) + auth + online read/write.
//!   Phase 3: SQLite local store + read-through cache + durable outbox.
//!   Phase 4: sync engine + backend offline-first support.
//!   Phase 5: printing (ESC/POS) in Rust.

#[cfg(feature = "uniffi-ffi")]
uniffi::setup_scaffolding!();

pub mod approvals;
#[cfg(feature = "edition")]
pub mod arrival_trips;
mod attempts;
mod authz_snapshot;
pub mod cash_spot;
mod config;
pub use config::MadarConfig;

/// The client-authoritative pricing engine (pure; the money source of truth).
pub mod pricing;
/// Tax and service charge. Mirrors `MadarRust/src/tax/engine.rs` byte for byte
/// below the header, pinned by `tax_vectors.json`. See its module docs.
pub mod tax;

#[cfg(test)]
mod account_ended_tests;
/// The management dashboard's saved API answers (offline relaunch).
pub mod api_cache;
/// Generated-client models the core stores, written as the 7.25 client wrote
/// them (7.28 keeps `nullable` through `allOf`).
pub(crate) mod api_compat;
/// The management dashboard's generic API pass-through (any method/path, raw
/// bytes back, refusals worded EN/AR) and its event streams. Dashboard-only.
pub mod api_raw;
pub mod assets;
/// Cart — client-only in-progress order state, priced via `pricing`.
pub mod bookings;
/// Taking, moving and seating a booking at the till.
pub mod booking_desk;
#[cfg(test)]
mod booking_desk_tests;
mod branch_reads;
pub mod cart;
pub(crate) mod catalog_pricing;
/// Category styling (icon + gradient palette) — port of Flutter's `CatStyle`.
pub mod catstyle;
pub mod changes;
/// Checkout — assemble an order from the cart + place it via the outbox.
pub mod checkout;
/// Combined categories on the Sell screen: a selling shortcut (POS only).
pub mod combined;
/// Combos on the till: the combo sheet, its live figures, "make it a meal".
pub mod combos;
#[cfg(test)]
mod combos_tests;
pub(crate) mod compact_menu;
pub mod customer_profile;
pub(crate) mod customer_sync;
pub mod customers;
/// Employee self-service reads/writes for the staff app (`/staff/me/*`).
pub mod dawam;
#[cfg(test)]
mod dawam_fixture;
/// Deals on the till: suggested, the teller applies (C8).
pub mod deals;
/// Delivery-order management (teller side) — list/advance/cancel/finalize.
pub mod delivery;
/// A delivery order's paper: the kitchen's slips and the one on the bag.
pub mod delivery_paper;
/// Device binding (branch / till / station / printer / reconfigure) — persisted in
/// the CORE store so the hosts hold no device state (THE ONE RULE).
pub mod device;
/// A diagnostics request the owner opened for this device (`madar-diag`).
pub mod diag;
pub mod discounts;
/// Display formats (money, elapsed, row stamps) — the contract in docs/design.
pub mod display;
/// The dose on the till: an option sold in an amount the teller dials.
pub mod dose;
#[cfg(test)]
mod dose_tests;
/// The coarse FFI error model the host reacts to (PLAN §7.6).
pub mod error;
#[cfg(test)]
mod feed_catch_up_tests;
mod feed_reads;
mod filestore;
/// Static UI-string localization — one source of truth for both hosts.
/// Server-backed held orders (parked carts that own floor tables), the
/// floor-layout mirror, and the transfer waitlist — all offline-first.
pub mod held;
#[cfg(not(feature = "edition"))]
pub mod i18n;
/// Tayar's words: the edition has no riders' app.
#[cfg(not(feature = "edition"))]
mod i18n_tayar;
#[cfg(feature = "edition")]
mod i18n_tayar {
    pub(crate) fn word(_arabic: bool, _key: &str) -> Option<&'static str> {
        None
    }
}
/// The same words, filtered by `edition/words.txt` (build.rs).
#[cfg(feature = "edition")]
pub mod i18n {
    include!(concat!(env!("OUT_DIR"), "/i18n.rs"));
}
pub(crate) mod integrity;
/// Kitchen Display System — station feed + per-line bump (kitchen topic consumer).
pub mod kds;
/// The people of the branch on a kitchen screen that stays in the shop, and PIN checks there.
pub mod kitchen_people;
/// What the kitchen has on paper: printed once, offered when it was not, called off.
pub mod kitchen_papers;
#[cfg(test)]
mod kitchen_sweep_tests;
/// LAN offline relay (Phase E) — signed message envelope, per-branch HMAC, peer
/// registry; the second delivery path beside the cloud bus. Outbox stays the truth.
pub mod lan;
#[cfg(test)]
mod lan_privacy_tests;
pub(crate) mod lan_sync;
/// The item sheet's "Last: …" chip: an item as this device last sold it.
pub mod last_config;
pub(crate) mod ledger;
mod ledger_ops;
/// Menu / catalog reads — branch-effective mirror + view DTOs (PLAN §R9).
pub mod loyalty;
pub mod menu;
/// The till's Metrics screen (`reports.pos_metrics`): one call online, the ledger offline.
pub mod metrics;
/// HTTP layer — drives the generated `madar-api` reqwest client (PLAN §R4 net/).
pub mod net;
/// Crash + background-error reporting (Sentry) with a disk-backed offline
/// transport. Errors raised inside the core's 8 background tasks never cross the
/// FFI, so this is the ONLY way they become visible. No DSN configured => fully
/// disabled and the core behaves exactly as it did before.
pub mod obs;
#[cfg(test)]
mod offline_b_tests;
mod offline_pin;
#[cfg(test)]
mod open_bill_tests;
/// The order flow: paid, preparing, ready, handed over (rules: madar-flow).
pub mod order_flow;
/// Order history reads — synced + still-queued orders for the shift.
pub mod orders;
/// A queued op the server refused, worded in the till's language (B-POS-6).
pub(crate) mod outbox_words;
pub(crate) mod parity;
#[cfg(test)]
mod parked_tests;
pub mod pay_out;
pub mod payout_fix;
pub mod phone;
/// A caller's order: the cart on screen, delivered.
pub mod phone_order;
pub mod plan;
pub(crate) mod pump;
#[cfg(test)]
mod pump_tests;
pub mod push;
pub mod queue;
/// Client of the unified realtime bus — ONE SSE connection per device, hand-rolled
/// over `bytes_stream()`, dispatched to the host through one callback listener.
pub mod realtime;
/// Thermal-receipt rendering (ESC/POS) + best-effort network printing.
pub mod receipt;
/// Local recipe preview — effective ingredients for a configured item (parity
/// with Flutter's `computeRecipeLocally`).
pub mod recipe;
#[cfg(test)]
mod recipe_choice_tests;
/// Gated device reconfigure = a fresh install (`reconfigure.rs`).
pub mod reconfigure;
/// Receipt → 1-bit raster bitmap (logo + Arabic via the embedded Cairo font),
/// for the raster-only TSP143III. Mirrors the on-screen ReceiptPaper preview.
pub mod render;
/// Dashboard analytics reads — projected KPI DTOs for the management app.
pub mod reports;
/// Reservations & floor-plan view types (host operations exported from `lib.rs`).
pub mod reservations;
/// The shop's own riders: who has what, sending, and the cash they bring back.
pub mod riders;
pub(crate) mod scheduler;
pub(crate) mod schema;
pub mod serve_pick;
pub mod serve_split;
/// Session & auth — online login, offline unlock, token custody (PLAN §7.2).
pub mod session;
pub mod staff;
/// The branch's daily staff drinks pool — the allowance, the required note,
/// and the overspend mark. Shared with the backend by `staff_pool_vectors.json`.
/// What a staff drink is given for free — the comp rule, shared with the
/// backend by `staff_comp_vectors.json`.
pub mod staff_comp;
#[cfg(test)]
mod staff_comp_tests;
pub mod staff_drink;
pub mod staff_pool;
/// Local store — SQLite mirror + durable outbox + id_map + sync cursors (PLAN §8).
pub mod store;
pub mod sync_pull;
pub mod synced;
#[cfg(test)]
mod t10_tests;
#[cfg(test)]
mod table_move_tests;
pub mod tap;
/// Tayar, the riders' phone app: a core of its own, beside `MadarCore`.
pub mod tayar;
pub mod teller_pick;
#[cfg(test)]
mod testkit;
/// Waiter open tickets — fire-now-pay-later dine-in tickets via the outbox.
pub mod tickets;
/// Shift lifecycle — open/current via the outbox (PLAN §7.4).
pub mod till;
#[cfg(test)]
mod till_close_report_tests;
pub mod till_dawam;
#[cfg(test)]
mod till_day_tests;
pub mod till_ops;
/// "N actions need a manager": the till's refused + flagged acts and the one
/// manager PIN that clears the batch.
pub mod till_review;
/// Drawer and Orders decisions the screens used to make (labels, refund
/// method, close count, cash sales, tax inclusivity, shift order paging).
pub mod till_views;
/// How the core wrote and read instants under chrono, where madar-time
/// does not name it (an instant at its own offset, the old query text).
pub mod time_compat;
/// Branch-timezone-aware timestamp formatting for display (mirrors Flutter AppTz).
pub mod timefmt;
#[cfg(test)]
mod trust_tests;
/// Windows over-the-air updates (check, verify, download, stage, hand-off).
pub mod updates;
#[cfg(test)]
mod walk_in_tests;
/// How long a table is taken: the shared rule over the floor and the bills.
pub mod stay;
#[cfg(test)]
mod stay_tests;
/// A booked table that is not free: alerts, ways out, and "They're here".
pub mod clash;
#[cfg(test)]
mod clash_tests;
pub mod waste;

/// Pure internal functions exposed ONLY to the cargo-fuzz harness. Gated on
/// `cfg(fuzzing)` (set automatically by `cargo +nightly fuzz`), so it never
/// exists in a normal build and adds nothing to the shipped library.
#[cfg(fuzzing)]
pub mod __fuzz {
    /// Thin `pub` wrapper so the fuzz crate can reach the `pub(crate)` verifier
    /// (a `pub use` of a `pub(crate)` item is illegal — this calls it instead).
    pub fn verify_offline_pin(pin: &str, phc: &str) -> bool {
        crate::session::verify_offline_pin(pin, phc)
    }
}

use crate::time_compat::OwnOffset;
use madar_time::ext::*;
use std::sync::{Arc, Mutex, RwLock};

use error::CoreError;

/// This is the separate edition's build (cargo feature `edition`): what it does
/// not offer is compiled out behind this, and money rules are never behind it.
pub(crate) const EDITION: bool = cfg!(feature = "edition");

/// Crate version (semver of the core library).
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// The FFI *surface* contract version, independent of the crate version. Bump
/// on every breaking change to the exported API so all three apps can assert at
/// startup that they were built against a compatible core (see PLAN.md §"FFI
/// surface versioning").
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
pub fn ffi_surface_version() -> u32 {
    // 1: realtime SSE (`subscribe_realtime`/`unsubscribe_realtime` + `EventListener`)
    //    + `AppRoute` payload variants (KitchenDisplay/WaiterTickets).
    // 2: device config moved into the core store — `app_route()`/`open_till`/
    //    `refresh_till` drop their host-passed params; `DeviceMode` removed; new
    //    `device_config`/`set_device_*` surface + `kitchen` role drives the KDS route.
    // 3: LAN offline relay (Phase E) — `lan_start`/`lan_stop`/`lan_active`/
    //    `lan_peer_count`/`lan_branch_has_open_till`/`set_device_lan_hub` + the
    //    `DeviceConfigView.lan_hub` field.
    // 4: core-driven realtime — `start_realtime(listener, player)` + the
    //    `RealtimePlayer` callback (the core owns topics-per-role + the alert
    //    decision/dedup/localized text; the host just plays ping/notification/haptic).
    // 5: combos and deals (COMBOS_CONTRACT §6) — `combo_detail`/`meal_offer`/
    //    `combo_quote`/`cart_*_combo`/`cart_make_it_a_meal`/deal suggestions;
    //    `CartLineView.kind/parts/deal_*`, `ReceiptLineView.kind/parts/…`,
    //    `KitchenChit.combo`, `KdsLineView.combo`, `MenuItemView.kind`.
    // 6: a combo pick's required choice — `ComboChoiceDetail.must_customise`,
    //    `ComboQuoteView.pick_needs` (`ComboPickNeed`).
    6
}

/// Smoke-test call used to prove the binding pipeline end-to-end from each host.
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
pub fn greet(name: String) -> String {
    format!("Madar core v{} says hello, {name}", core_version())
}

/// The screen the host should show, decided by the core (PLAN §R11). The host
/// consults this only at deliberate transitions (cold start, post-login,
/// post-open/close-shift, sign-out) — never as a side effect of connectivity.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AppRoute {
    /// Till not bound to a branch → manager device-setup.
    DeviceSetup,
    /// Configured but signed out → teller/waiter PIN login.
    Login,
    /// Signed in, no open shift → open-shift screen.
    OpenTill,
    /// Signed in with an open shift → order screen.
    Order,
    /// A signed-in WAITER (holds no shift) → the open-tickets / take-order screen.
    WaiterTickets,
}

/// Top-level handle the host creates once and keeps alive for the app lifetime.
///
/// Phase 1 exposes config + version only. Later phases hang the API client,
/// local store, sync engine and printer off this object — the host keeps
/// holding the same handle.
/// One fully-projected catalog for a locale — the kv JSON mirrors parsed and
/// localized ONCE, items carrying their resolved `local_image_path`,
/// plus the parsed unified-modifier doc. Shared via `Arc` so every read path
/// (grid load, customization sheet, per-toggle recipe preview) borrows the
/// same snapshot instead of re-parsing multi-hundred-KB JSON per call.
struct CatalogSnapshot {
    locale: String,
    items: Vec<menu::MenuItemView>,
    categories: Vec<menu::CategoryView>,
    addons: Vec<menu::AddonItemView>,
    /// The add-ons' ingredient categories (see [`menu::AddonCategories`]).
    addon_categories: menu::AddonCategories,
    unified: Option<menu::UnifiedDoc>,
    /// The menu rows' and add-on rows' `pricing` (madar-catalog's view).
    pricing: catalog_pricing::PricingMirror,
    /// The combos' own halves (slots, windows), localized.
    combos: Vec<menu::ComboDef>,
    /// "Make it a meal" pointers, by plain item id.
    meals: std::collections::HashMap<String, menu::MealRef>,
    /// The branch's deal rules, localized.
    deals: Vec<madar_catalog::deal::DealView>,
}

/// kv key persisting the dashboard's active org/branch scope override.
const K_DASHBOARD_SCOPE: &str = "dashboard:active_scope";

/// Put a manager's approval on a replay envelope (phase 5), when there is one.
fn with_approval(
    mut envelope: serde_json::Value,
    approval: Option<serde_json::Value>,
) -> serde_json::Value {
    if let (Some(a), Some(obj)) = (approval, envelope.as_object_mut()) {
        obj.insert("approval".into(), a);
    }
    envelope
}

/// The device's own credential from an activation code (POS_SIGNIN_OVERHAUL §4).
pub(crate) const K_DEVICE_CREDENTIAL: &str = "device:credential";
/// A staff call the server's limiter refused (429): worded "slow down".
pub(crate) const RATE_LIMITED: &str = "RATE_LIMITED";

/// The one refusal for a code that does not bind (see `activate_device`).
pub(crate) const ACTIVATION_CODE_INVALID_DETAIL: &str = "activation code not valid";

/// The server's code for a set-up code of another branch than the one whose
/// unsent work this device still holds. The code stays free.
const DEVICE_HOLDS_WORK: &str = "DEVICE_HOLDS_WORK";

/// The backend's code for a code typed in the wrong app (`activate_device`).
const ACTIVATION_CODE_OTHER_APP: &str = "ACTIVATION_CODE_OTHER_APP";

fn activation_code_invalid() -> CoreError {
    CoreError::Validation {
        field: "activation_code".into(),
        detail: ACTIVATION_CODE_INVALID_DETAIL.into(),
    }
}

/// What `heal_queue` cleared, for support (`held_cleanup_log`).
const K_HELD_CLEANUP_LOG: &str = "held:cleanup_log";

/// Unix seconds until which the server refuses PINs on this tablet (§3.4).
pub(crate) const K_PIN_BLOCKED_UNTIL: &str = "auth:pin_blocked_until";
/// The words the sign-in screen shows after the core signed someone out
/// because a manager removed or turned off their account (P1): who, and
/// why. Cleared by the next successful sign-in.
pub(crate) const K_SIGNED_OUT_NOTICE: &str = "auth:signed_out_notice";
/// Voiding a bill or a bill line (TILL-6).
pub(crate) const TICKETS_VOID: &str = "tickets.void";
/// Throwing away a refused money record (CORE-W2-3): the review capability.
pub(crate) const DISCARD_CAP: &str = "approvals.review";

/// Is a dead op of this type a record of money (so throwing it away needs a
/// manager and is reported)? A LAN mirror is judged by the op it carries.
fn discard_is_money(op_type: &str, payload: &str) -> bool {
    const MONEY: &[&str] = &[
        "open_till",
        "open_shift",
        "close_till",
        "close_shift",
        "create_order",
        "refund_order",
        "cash_movement",
        "settle_open_ticket",
        "record_waste",
        "record_staff_drink",
        "award_loyalty_points",
        "spot_report_view",
        "drawer_opened",
        "record_discard",
    ];
    MONEY.contains(&discard_op_of(op_type, payload).as_str())
}

/// The op a dead row is: its own type, or for a LAN mirror the op it carries.
fn discard_op_of(op_type: &str, payload: &str) -> String {
    if op_type == "lan_mirror" {
        serde_json::from_str::<serde_json::Value>(payload)
            .ok()
            .and_then(|v| v.get("op").and_then(|o| o.as_str()).map(str::to_string))
            .unwrap_or_default()
    } else {
        op_type.to_string()
    }
}

/// The money a dead op was about, from the field that holds it for that kind
/// of op: the sale's total, the refund's or movement's amount, the till's
/// opening or declared cash. Never another figure on the payload (an
/// approval's limit, a discount): the owner reads this as what was thrown away
/// (review round 1, S3). `None` when the op names no amount.
fn discard_amount(op_type: &str, payload: &str) -> Option<i64> {
    let v: serde_json::Value = serde_json::from_str(payload).ok()?;
    // A LAN mirror carries its op's replay envelope, which names the op.
    let op = if op_type == "lan_mirror" {
        v.get("op").and_then(serde_json::Value::as_str)?.to_string()
    } else {
        op_type.to_string()
    };
    let path: &[&str] = match op.as_str() {
        "create_order" | "settle_open_ticket" => &["request", "total_amount"],
        "refund_order" | "cash_movement" => &["request", "amount"],
        "open_till" | "open_shift" => &["request", "opening_cash"],
        "close_till" | "close_shift" => &["request", "closing_cash_declared"],
        _ => return None,
    };
    path.iter().try_fold(&v, |at, k| at.get(*k))?.as_i64()
}

/// The dashboard's runtime-selected org/branch scope. A `None` field means
/// "fall back to the session-derived value" (see `MadarCore::effective_scope`).
/// Dashboard-only; the POS never sets it.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
pub struct ActiveScopeView {
    pub org_id: Option<String>,
    pub branch_id: Option<String>,
}

/// Test seam (CORE-U5): runs once between a catalog build and its store.
#[cfg(test)]
type CatalogBuildHook = Box<dyn FnOnce(&MadarCore) + Send>;

#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Object))]
pub struct MadarCore {
    config: MadarConfig,
    /// The ONE embedded store (single writer behind its internal Mutex). `Arc` so the
    /// LAN relay bridge shares this EXACT instance (never a second connection — that
    /// would break the single-writer invariant and contend on WAL). Phase E.
    store: Arc<store::Store>,
    /// Active UI locale (en/ar) — runtime-changeable via `set_locale`; seeds from
    /// `config.locale`. Drives `tr`/`is_rtl` + catalog `*_translations` resolution.
    /// Active UI locale — `Arc` so the realtime `AlertingListener` can read it to
    /// localize notification titles (the host plays them, the core writes them).
    locale: Arc<RwLock<String>>,
    /// HTTP client to the backend (holds the live bearer token).
    api: net::ApiClient,
    /// The live session (`None` = signed out). Set by login / offline unlock /
    /// cold-start restore; cleared on logout.
    session: RwLock<Option<session::SessionState>>,
    /// The host's secure-bytes vault for the session blob (Keychain/Keystore).
    /// Server-vs-device clock skew in SECONDS — SHARED with the `ApiClient`, which
    /// refreshes it from the `Date` header of EVERY response (not just the ping), so
    /// `corrected_now` stays server-aligned between heartbeats. Persisted to kv on
    /// ping for a corrected cold-offline boot. Also drives the clock-skew banner.
    clock_skew_secs: Arc<std::sync::atomic::AtomicI64>,
    /// Consecutive failed `/health` probes that could NOT be confirmed by a real
    /// outbox send (empty backlog / no bearer). We only drop the online banner once
    /// this reaches [`K_OFFLINE_CONFIRM`] — a single failed probe (a waking radio /
    /// DNS-TLS not-ready right after a resume or rotation) must not flap it. Reset
    /// to 0 by any confirmed connectivity (a ping OK or an outbox ack).
    offline_probe_fails: std::sync::atomic::AtomicU32,
    /// Outbox sends that actually reached the network layer (acked, rejected or
    /// failed in transport). `refresh_connectivity` no longer gates on it — the
    /// failed probe always counts and the drain adds its own evidence through
    /// `note_connectivity` — but it still says whether a drain put anything on
    /// the wire at all (a backlog whose rows are all backoff-gated sends
    /// nothing), which the offline tests assert on.
    sends_attempted: std::sync::atomic::AtomicU64,
    /// The SSE stream is connected right now (fed by [`SyncNudgeListener`]).
    realtime_connected: Arc<std::sync::atomic::AtomicBool>,
    /// Core-owned catalog image cache (menu photos + org logo).
    images: filestore::FileStore,
    /// Recipe-step animations, in their own directory so evicting the orphans
    /// of one cache never deletes the other's files.
    animations: filestore::FileStore,
    /// Parsed-catalog cache (see [`CatalogSnapshot`]). Rebuilt lazily on read;
    /// keyed by locale (a switch re-projects on the next read) and dropped by
    /// `refresh_catalog` after the kv commit + image phase — the only
    /// production writer of the catalog mirrors.
    catalog_cache: Mutex<Option<Arc<CatalogSnapshot>>>,
    /// Bumped by every invalidation (under the cache lock). A snapshot built
    /// while it moved is handed to its reader but never cached (CORE-U5).
    catalog_gen: std::sync::atomic::AtomicU64,
    /// The staff app's fetches: how many started, and the newest that wrote
    /// its picture. One that started before it never writes over it.
    dawam_fetches: Mutex<(u64, u64)>,
    /// Test seam: runs once between a catalog build and its store, where a
    /// pull's invalidation can land (CORE-U5).
    #[cfg(test)]
    catalog_build_hook: Mutex<Option<CatalogBuildHook>>,
    /// Serialises the multi-step cart verbs (edit a line, park-and-switch) so
    /// two taps landing on two FFI threads cannot interleave their reads and
    /// writes — the double-park that left a ghost draft behind. Taken in the
    /// public verb only: it is not re-entrant, so no helper may take it.
    cart_ops: Mutex<()>,
    /// `true` after a drain hit a 401: the outbox is parked (no retry budget
    /// burned, no heartbeat hammering) until the next successful login clears it.
    auth_paused: std::sync::atomic::AtomicBool,
    /// `true` when the live bearer is a still-valid token owned by a DIFFERENT
    /// teller, kept ONLY to flush the backlog after this teller's offline unlock.
    /// The drain invalidates it once the queue is caught up and then requires this
    /// teller to relogin under their own account (a teller must never operate
    /// indefinitely under someone else's identity). See `unlock_offline`.
    borrowed_token: std::sync::atomic::AtomicBool,
    /// How often this device was wiped since the app started: an answer asked
    /// for before a wipe is the old branch's ([`Self::not_wiped_since`]).
    wipes: std::sync::atomic::AtomicU64,
    /// The Dawam phone's device token waiting to be moved into the platform's
    /// secure storage (RO-3, audit 03 CL-1c): set by a sign-in (or found in
    /// the SQLite store of an older build), handed to the host exactly once
    /// by [`MadarCore::staff_take_device_token`]. The core never writes it
    /// to its own store.
    staff_vault_pending: Mutex<Option<String>>,
    /// A small in-memory ring buffer of diagnostic warnings (sync dead-letters,
    /// cascade failures, auth parks) — surfaced in Settings → Diagnostics so a
    /// teller/manager can see WHY something is stuck without a debugger.
    diag: Mutex<std::collections::VecDeque<DiagEntry>>,
    /// Single-flight guard for `drain_outbox`. The drain is triggered from many
    /// async entry points (login, checkout, open/close shift, cash movement,
    /// void, sync_now, retry, the connectivity heartbeat); without serialization
    /// two overlapping drains each snapshot the same `due_for_sync` backlog and
    /// double-send every row (and `recover_inflight` could reset a sibling's
    /// in-flight op). Held across the whole drain body so only one runs at a time
    /// — the second caller waits, then runs a fresh pass that sees any newly
    /// enqueued op. Mirrors the Flutter queue's `_drainFuture` single-flight.
    drain_lock: tokio::sync::Mutex<()>,
    /// The outbox pump (`pump.rs`): the one task that runs `drain_pass`.
    pump: Arc<pump::Pump>,
    /// The single live realtime subscription (the device's ONE SSE connection).
    /// Replacing or clearing it aborts the previous supervisor task, so a device
    /// never holds two streams. `None` = not subscribed.
    realtime: Mutex<Option<realtime::StreamHandle>>,
    /// The plan the realtime subscription was last decided for (`plan.rs`
    /// `reconcile_realtime`): a pull that brings a DIFFERENT plan starts or
    /// stops the stream. `None` = not decided yet.
    realtime_plan: Mutex<Option<madar_plan::Plan>>,
    /// The topics the subscription was last decided for: what
    /// `reconcile_realtime` compares, so a branch switching tap to identify on
    /// (or an add-on arriving) reopens the stream with the right topics.
    realtime_topics: Mutex<Option<Vec<String>>>,
    /// Tap to identify: the taps waiting for this till's answer (`tap.rs`).
    taps: tap::TapStore,
    /// The ONE unified event listener (set by `subscribe_realtime`), shared by BOTH
    /// the cloud SSE supervisor AND the LAN relay bridge so a cross-LAN event and its
    /// cloud twin reach the same sink (deduped by the host's snapshot-reload). Phase E.
    unified_listener: Arc<Mutex<Option<Arc<dyn realtime::EventListener>>>>,
    /// What this device has already alerted about — and what it is about to
    /// hear about its OWN work and must not alert for. Shared with the
    /// realtime listener; see `realtime::AlertDedup`.
    alert_memory: realtime::AlertMemory,
    /// The running LAN relay (`None` = not started). The second delivery path beside
    /// the cloud bus; outbox stays the source of truth. Phase E.
    lan: Arc<Mutex<Option<Arc<lan::LanRelay>>>>,
    /// Why the last `lan_start` failed (`None` once it succeeds) — the LAN status view.
    lan_last_error: Mutex<Option<String>>,
    /// Dashboard-only: the runtime-selected org/branch scope override. `None`
    /// (or a `None` field) falls back to the session-derived scope. Persisted to
    /// kv (`dashboard:active_scope`) so the app reopens on the last branch.
    active_scope: RwLock<Option<ActiveScopeView>>,
    /// Sync engine phase + the till-open sync strip (`sync_pull.rs`).
    sync_state: sync_pull::SyncStateCell,
    /// Nudge debounce + fallback poll (`scheduler.rs`).
    scheduler: scheduler::SchedulerState,
    /// Legacy fills of branch settings fields an older feed lacks (`branch_reads`).
    branch_fills: branch_reads::FillState,
    /// Weak self-handle so background work (the till-open sync) can own the core.
    me: std::sync::Weak<MadarCore>,
    /// The last reconfigure "Push now" outcome (`reconfigure.rs`).
    reconfigure_check: Mutex<Option<reconfigure::PushCheck>>,
    /// Windows over-the-air updates (`updates.rs`).
    updates: updates::Updater,
}

impl Drop for MadarCore {
    /// The pump's task holds only a weak handle while it sleeps: tell it to
    /// stop rather than leave it waiting for a wake that cannot come.
    fn drop(&mut self) {
        self.pump.close();
    }
}

/// One diagnostic log line.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct DiagLogView {
    pub at: String,
    pub level: String,
    pub message: String,
}

#[derive(Clone, Debug)]
struct DiagEntry {
    at: String,
    level: String,
    message: String,
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Construct with explicit config (the host fills `db_path` with an
    /// app-private file). Opens + migrates the local store and builds the HTTP
    /// client; the session starts empty (host calls `restore_session` at boot).
    #[cfg_attr(feature = "uniffi-ffi", uniffi::constructor)]
    pub fn new(config: MadarConfig) -> Result<Arc<Self>, error::CoreError> {
        let store = Arc::new(store::Store::open(&config.db_path)?);
        // The retired global cart context: ignored, and forgotten once.
        let _ = cart::forget_legacy_context(&store);
        // Bring crash reporting up as early as the store allows (its queue lives
        // in that SQLite file). Deliberately AFTER `Store::open` and BEFORE
        // anything else: a store that won't open is a hard boot failure the host
        // already surfaces, whereas everything past this line can panic inside a
        // background task where only Sentry would ever see it. `init` is
        // idempotent, non-blocking and infallible — with no DSN it is a no-op, so
        // this line changes nothing about how the core boots today.
        obs::init(store.clone(), &config.environment, &config.db_path);
        if store.future_schema() {
            // A store written by a newer build: it opens (the outbox is intact),
            // but the sync applier stays off rather than write tables whose
            // shape this build does not know.
            obs::capture_bg_error(
                "store.future_schema",
                format!(
                    "local store is newer than this build (schema {})",
                    schema::latest()
                ),
            );
        }
        // Restore the last-known server skew so even a cold OFFLINE boot (no ping
        // yet) stamps queued ops with corrected, non-future times. SHARED with the
        // ApiClient so every response's Date header keeps it fresh.
        let skew = store
            .kv_get("clock_skew_secs")
            .ok()
            .flatten()
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0);
        let clock_skew_secs = Arc::new(std::sync::atomic::AtomicI64::new(skew));
        // One-time sweep of the stuck rows v0.2.0 left behind. Cheap (an
        // indexed delete over a handful of rows), idempotent, and it runs here
        // rather than on first sync so the sync screen is already honest the
        // first time anyone opens it.
        let _ = store.purge_dead_held_ops();
        // A reconfigure wipe a crash interrupted is finished before anything
        // reads the store (it mints the new device id read just below).
        reconfigure::resume_interrupted_wipe(&store, &config.db_path);
        let device_id = match store
            .kv_get("lan_device_id")
            .ok()
            .flatten()
            .filter(|s| !s.is_empty())
        {
            Some(id) => id,
            None => {
                let id = uuid::Uuid::new_v4().to_string();
                let _ = store.kv_put("lan_device_id", &id);
                id
            }
        };
        let api = net::ApiClient::with_device(
            config.base_url.clone(),
            clock_skew_secs.clone(),
            Some(device_id),
            config.app_version.as_deref(),
        )?;
        let images = filestore::FileStore::new(&config.db_path, "images");
        let animations = filestore::FileStore::new(&config.db_path, "animations");
        let locale = Arc::new(RwLock::new(config.locale.clone()));
        // Dashboard scope override, restored across restarts (dashboard app only;
        // absent for the POS, which never writes this key).
        let active_scope = store
            .kv_get(K_DASHBOARD_SCOPE)
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str::<ActiveScopeView>(&s).ok());
        let outbox_pump = pump::Pump::new(store.outbox_wake());
        let core = Arc::new_cyclic(|me| Self {
            me: me.clone(),
            reconfigure_check: Mutex::new(None),
            config,
            store,
            locale,
            api,
            session: RwLock::new(None),
            clock_skew_secs,
            images,
            animations,
            catalog_cache: Mutex::new(None),
            catalog_gen: std::sync::atomic::AtomicU64::new(0),
            dawam_fetches: Mutex::new((0, 0)),
            #[cfg(test)]
            catalog_build_hook: Mutex::new(None),
            cart_ops: Mutex::new(()),
            offline_probe_fails: std::sync::atomic::AtomicU32::new(0),
            sends_attempted: std::sync::atomic::AtomicU64::new(0),
            realtime_connected: Arc::new(std::sync::atomic::AtomicBool::new(false)),
            auth_paused: std::sync::atomic::AtomicBool::new(false),
            borrowed_token: std::sync::atomic::AtomicBool::new(false),
            wipes: std::sync::atomic::AtomicU64::new(0),
            staff_vault_pending: Mutex::new(None),
            diag: Mutex::new(std::collections::VecDeque::new()),
            drain_lock: tokio::sync::Mutex::new(()),
            pump: outbox_pump,
            realtime: Mutex::new(None),
            realtime_plan: Mutex::new(None),
            realtime_topics: Mutex::new(None),
            taps: tap::TapStore::default(),
            unified_listener: Arc::new(Mutex::new(None)),
            alert_memory: Arc::new(Mutex::new(realtime::AlertDedup::new())),
            lan: Arc::new(Mutex::new(None)),
            lan_last_error: Mutex::new(None),
            active_scope: RwLock::new(active_scope),
            sync_state: std::sync::Mutex::new(sync_pull::SyncState::default()),
            scheduler: scheduler::SchedulerState::default(),
            branch_fills: branch_reads::FillState::default(),
            updates: updates::Updater::default(),
        });
        core.schedule_integrity_check();
        // The outbox pump, when a runtime is at hand (an FFI constructor may
        // have none: the first wake from an async call starts it then).
        core.ensure_pump();
        // The held queue is this device's own: drop the copies of other tills'
        // orders that pre-refactor builds pulled in and settle every claim
        // whose cart is gone (see `heal_queue`). Local, idempotent, and before
        // anything reads the strip or a close preflight.
        core.heal_queue();
        Ok(core)
    }

    /// Construct from the baked-in `.env` defaults (in-memory store until the
    /// host supplies a `db_path`).
    #[cfg_attr(feature = "uniffi-ffi", uniffi::constructor)]
    pub fn from_env() -> Result<Arc<Self>, error::CoreError> {
        Self::new(MadarConfig::from_env())
    }

    /// API base URL the core will talk to (from `.env`).
    pub fn base_url(&self) -> String {
        self.config.base_url.clone()
    }

    /// Environment name (`prod` | `staging` | `dev`).
    pub fn environment(&self) -> String {
        self.config.environment.clone()
    }

    /// SQLite path the host handed us (empty => in-memory).
    pub fn db_path(&self) -> String {
        self.config.db_path.clone()
    }

    /// Core crate version.
    pub fn version(&self) -> String {
        core_version()
    }

    /// Outbox items still waiting to sync (pending + in-flight) — the host shows
    /// this in the sync-status chrome.
    pub fn pending_outbox_count(&self) -> Result<u32, error::CoreError> {
        self.store.pending_count()
    }

    // ── session (sync) ──────────────────────────────────────────────────────

    /// Re-hydrate a session from the host's persisted blob at cold start. Returns
    /// the snapshot if the blob is valid, else `None` (fresh install / corrupt).
    pub fn restore_session(&self, blob: Vec<u8>) -> Option<session::SessionSnapshot> {
        // Write-through: a host-supplied blob (legacy keychain migration)
        // lands in the core's own store so the next boot restores locally.
        let _ = self.store.blob_put(session::K_SESSION_BLOB, &blob);
        let mut state = session::SessionState::from_blob(&blob)?;
        // A cold-restored session has NOT pinged yet — connectivity is only ever
        // truthful after a live heartbeat. Start offline-until-proven-online so we
        // never report a stale `online=true` (which would make the UI try a hard
        // online path before the first `refresh_connectivity`).
        state.snapshot.online = false;
        self.api.set_bearer(state.token.clone());
        // An older build kept the Dawam device token in this store: use it
        // now, and hand it to the host's secure storage once (it is deleted
        // here when taken). A current build binds it from the vault instead
        // (`staff_bind_device`).
        if let Ok(Some(dev)) = self.store.blob_get(staff::K_STAFF_DEVICE) {
            if let Ok(token) = String::from_utf8(dev) {
                let _ = self.api.set_staff_device(Some(token.clone()));
                *self
                    .staff_vault_pending
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(token);
            }
        }
        if self.api.is_staff() {
            let at = self.store.kv_get(staff::K_STAFF_EXPIRES).ok().flatten();
            self.api.set_staff_expiry(at.as_deref());
        }
        let snapshot = state.snapshot.clone();
        let _ = till::set_active_user(&self.store, Some(&snapshot.user_id));
        *self.session.write().unwrap_or_else(|e| e.into_inner()) = Some(state);
        Some(snapshot)
    }

    /// Re-hydrate the session from the CORE's own store (the normal cold
    /// boot) — no host vault round-trip. `None` = signed out / fresh store.
    pub fn restore_session_cached(&self) -> Option<session::SessionSnapshot> {
        let blob = self
            .store
            .blob_get(session::K_SESSION_BLOB)
            .ok()
            .flatten()?;
        self.restore_session(blob)
    }

    pub fn is_authenticated(&self) -> bool {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
    }

    /// The cached session — never hits the network.
    pub fn current_session(&self) -> Option<session::SessionSnapshot> {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.snapshot.clone())
    }

    /// Permission check against the mirrored matrix. Optimistic while a session
    /// is offline-unlocked (permissions not yet loaded) — see `SessionState`.
    pub fn has_permission(&self, resource: String, action: String) -> bool {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.has_permission(&resource, &action))
            .unwrap_or(false)
    }

    /// Does the signed-in person hold capability `key` (architecture E)? Screens
    /// gate on this, never on the role name. See `SessionState::can`.
    pub fn can(&self, key: String) -> bool {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.can(&key))
            .unwrap_or(false)
    }

    /// Not held, but the owner lets this person ask a manager to approve it.
    pub fn can_ask_manager(&self, key: String) -> bool {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.can_ask(&key))
            .unwrap_or(false)
    }

    /// `"kitchen"`, `"waiter"` or `"teller"` for the signed-in person (see
    /// `SessionState::work_kind`); empty when signed out.
    pub fn work_kind(&self) -> String {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.work_kind().to_string())
            .unwrap_or_default()
    }

    /// Every capability key the signed-in person holds (empty when signed out).
    pub fn capabilities(&self) -> Vec<String> {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.capabilities())
            .unwrap_or_default()
    }

    /// `GET /authz/me` for the live bearer, best-effort: `None` against an older
    /// backend (the legacy grid then answers) or on a network blip.
    pub(crate) async fn fetch_authz(
        &self,
        branch_id: Option<String>,
    ) -> Option<session::AuthzGrants> {
        let me = madar_api::apis::authz_api::get_my_authz(
            &self.api.config(),
            madar_api::apis::authz_api::GetMyAuthzParams { branch_id },
        )
        .await
        .ok()?;
        Some(session::AuthzGrants {
            capabilities: me.capabilities,
            ask_manager: me.ask_manager,
            limits: me
                .limits
                .into_iter()
                .map(|(k, l)| {
                    (
                        k,
                        madar_authz::Limits {
                            max_amount: l.max_amount.flatten(),
                            max_percent: l.max_percent.flatten(),
                            max_value: l.max_value.flatten(),
                            max_age_minutes: l.max_age_minutes.flatten(),
                            own: l.own.flatten().unwrap_or(false),
                        },
                    )
                })
                .collect(),
            owner: me.owner,
        })
    }

    /// Whether the signed-in user may remove the service charge from a table's
    /// bill: `orders:waive_service` in their EFFECTIVE permissions (role
    /// default or per-user override, as the server resolved them) — never the
    /// role's name, and never assumed while the grants are not loaded.
    pub fn can_waive_service_charge(&self) -> bool {
        self.session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.has_granted_permission("orders", "waive_service"))
            .unwrap_or(false)
    }

    /// Offline unlock: verify a typed PIN against the cached org bundle
    /// (argon2id). No network, no token; identity is the real server `user_id`.
    pub fn unlock_offline(
        &self,
        name: String,
        pin: String,
        branch_id: String,
    ) -> Result<session::SessionSnapshot, CoreError> {
        use std::sync::atomic::Ordering::Relaxed;
        // Going offline no longer skips the wrong-PIN wait (CORE-W2-4): misses
        // here count on this device with the server's curve, and a wait the
        // server or this device set is honoured.
        offline_pin::gate(&self.store)?;
        let mut state = match session::unlock_from_bundle(&self.store, &name, &pin, &branch_id) {
            Ok(s) => {
                offline_pin::cleared(&self.store);
                let _ = self.store.kv_delete(K_SIGNED_OUT_NOTICE);
                s
            }
            Err(e) => {
                crate::session::offline_pin_failed(&self.store, &e);
                return Err(e);
            }
        };
        let teller_id = state.snapshot.user_id.clone();
        let now = self.corrected_now().unix_timestamp();
        // What to do with the prior session's cached JWT depends on WHO owns it.
        // `/sync/replay` attributes each op to its EMBEDDED teller (the bearer only
        // has to be an active in-org token), so a foreign-but-valid token CAN flush
        // the backlog — but a teller must never operate indefinitely under someone
        // else's identity, so a foreign token is used once then invalidated.
        let prior = self
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .and_then(|p| p.token.clone());
        let valid = prior
            .as_deref()
            .map(|t| !token_is_expired(t, now))
            .unwrap_or(false);
        let owned = prior.as_deref().and_then(jwt_sub).as_deref() == Some(teller_id.as_str());

        // `bearer` is the live (in-memory) token; `persist_token` is what's written
        // to the host vault. They DIFFER for a foreign token: it flushes the backlog
        // in memory but is NEVER persisted — a restart must not resurrect it and let
        // this teller keep operating under someone else's identity.
        let (bearer, persist_token, borrowed, paused) = match (prior, valid, owned) {
            // Valid token OWNED by THIS teller → keep AND persist: work + sync
            // normally, no banner. The "brief blip, don't make me sign in again" path.
            (Some(t), true, true) => (Some(t.clone()), Some(t), false, false),
            // Valid token owned by a DIFFERENT teller → use it in memory ONLY to flush
            // the backlog (not persisted); the drain invalidates it once caught up and
            // then requires THIS teller to relogin. No banner yet (let the flush run).
            (Some(t), true, false) => (Some(t), None, true, false),
            // A prior token existed but EXPIRED → drop it and surface the re-login
            // banner (the cached JWT genuinely lapsed).
            (Some(_), false, _) => (None, None, false, true),
            // No prior token at all (a genuine first offline unlock) → no bearer, no
            // banner; the queue holds until an online login installs one.
            (None, _, _) => (None, None, false, false),
        };
        state.token = persist_token;
        self.api.set_bearer(bearer);
        self.borrowed_token.store(borrowed, Relaxed);
        self.auth_paused.store(paused, Relaxed);
        let snapshot = state.snapshot.clone();
        self.persist_and_set(state);
        // The person's last-known grants from the branch's synced teller row, so
        // an offline unlock is governed by real grants instead of a guess (S7).
        self.adopt_feed_permissions(&branch_id);
        Ok(self.current_session().unwrap_or(snapshot))
    }

    /// Sign out: clear the live session + token and the host vault. The server
    /// session behind the token stays live until it expires or a super admin
    /// revokes it (MadarRust `auth::sessions`); a revoked one answers 401
    /// `SESSION_REVOKED`, which pauses the outbox like any 401. Does NOT force-close the open shift, and KEEPS the cached
    /// shift: the open drawer is DEVICE state, not session state — it stays so the
    /// next sign-in can enforce that only its owner resumes it (and route them
    /// straight into it). The in-progress carts are KEPT as the device's queue:
    /// parked under their author for whoever signs in next (`queue.rs`).
    /// Preserves the outbox unless `wipe_outbox`.
    pub fn logout(&self, wipe_outbox: bool) -> Result<(), CoreError> {
        self.park_queue_for_switch();
        self.api.set_bearer(None);
        self.borrowed_token
            .store(false, std::sync::atomic::Ordering::Relaxed);
        *self.session.write().unwrap_or_else(|e| e.into_inner()) = None;
        let _ = self.store.blob_delete(session::K_SESSION_BLOB);
        let _ = self.store.blob_delete(staff::K_STAFF_DEVICE);
        let _ = self.store.kv_put(staff::K_STAFF_EXPIRES, "");
        let _ = self.api.set_staff_device(None);
        *self
            .staff_vault_pending
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        self.api.set_staff_expiry(None);
        // Tear down any live realtime stream + listener so the next sign-in starts
        // clean. start_realtime's "already subscribed" guard would otherwise see the
        // stale handle and no-op, leaving the NEXT user with no events. Host signOut
        // calls unsubscribe_realtime, but the error/timeout logout paths don't — so
        // make logout itself bulletproof.
        self.unsubscribe_realtime();
        *self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        // NB: the cached shift is intentionally KEPT (device drawer state) — see
        // the ownership gate in `sign_in`.
        // A teller switch keeps the queue (queue.rs rule 1): every cart in hand
        // is parked under its author first — still under the outgoing session,
        // so the park is attributed to them — and only the empty ones are reset.
        // An emptied cart still naming the held order it was resumed from
        // hands that order back before its meta is reset.
        for ctx in cart::contexts(&self.store).unwrap_or_default() {
            if cart::lines(&self.store, ctx.as_deref()).is_ok_and(|l| l.is_empty()) {
                self.release_draft_in(ctx.as_deref());
            }
        }
        let _ = cart::clear_empty(&self.store);
        let _ = till::set_active_user(&self.store, None);
        // The staff app's picture of the person goes with them; their queued
        // punches stay, parked under them (APPS-W2-4).
        self.dawam_forget();
        if wipe_outbox {
            self.store.wipe_outbox()?;
        }
        Ok(())
    }
}

impl MadarCore {
    pub(crate) fn self_arc(&self) -> Option<Arc<MadarCore>> {
        self.me.upgrade()
    }

    /// Persist a session into the core's own store and install it as the
    /// live session. Durability is a local SQLite write now — no host vault,
    /// no cross-store ordering to get wrong.
    fn persist_and_set(&self, state: session::SessionState) {
        let _ = self
            .store
            .blob_put(session::K_SESSION_BLOB, &state.to_blob());
        let _ = till::set_active_user(&self.store, Some(&state.snapshot.user_id));
        *self.session.write().unwrap_or_else(|e| e.into_inner()) = Some(state);
    }

    /// The active runtime locale (defaults to `config.locale`).
    pub fn current_locale(&self) -> String {
        self.locale
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// `(org_id, branch_id)` from the live session — needed for branch-effective
    /// catalog fetches. Errors if signed out / no org.
    fn org_branch(&self) -> Result<(String, Option<String>), CoreError> {
        let g = self.session.read().unwrap_or_else(|e| e.into_inner());
        let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
            detail: "not signed in".into(),
        })?;
        let org = s
            .snapshot
            .org_id
            .clone()
            // The edition's server is one restaurant and never names it.
            .or_else(|| EDITION.then(String::new))
            .ok_or_else(|| CoreError::Validation {
                field: "org_id".into(),
                detail: "session has no org".into(),
            })?;
        Ok((org, s.snapshot.branch_id.clone()))
    }

    /// Comma-separated shift ids the device has a queued `close_till` for — sent
    /// as the login acknowledgment so the server's open-shift login guard permits
    /// the legitimate offline handover (this device closed that shift offline; the
    /// close will replay right after login) while still rejecting a takeover.
    fn closing_shift_ids_csv(&self) -> String {
        self.store
            .pending()
            .unwrap_or_default()
            .iter()
            .filter(|i| i.op_type == "close_till")
            .filter_map(|i| i.till_id.clone())
            .collect::<Vec<_>>()
            .join(",")
    }

    /// (enqueuing teller id, device→server clock skew in ms) stamped on every
    /// queued op — the drain scopes by teller and re-bases timestamps at sync.
    fn outbox_meta(&self) -> (Option<String>, Option<i64>) {
        let user_id = self
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|s| s.snapshot.user_id.clone());
        let skew_ms = self
            .clock_skew_secs
            .load(std::sync::atomic::Ordering::Relaxed)
            .saturating_mul(1000);
        (user_id, Some(skew_ms))
    }

    /// Append a diagnostic line (capped ring buffer of 200) — surfaced in
    /// Settings → Diagnostics. Best-effort; never fails the caller.
    fn push_diag(&self, level: &str, message: impl Into<String>) {
        let mut g = self.diag.lock().unwrap_or_else(|e| e.into_inner());
        g.push_back(DiagEntry {
            at: madar_time::OffsetDateTime::now_utc().rfc3339(),
            level: level.into(),
            message: message.into(),
        });
        while g.len() > 200 {
            g.pop_front();
        }
    }

    /// Set the live `online` flag. A CONFIRMED connectivity (`true`) also resets the
    /// unconfirmed-failure streak, so the next lone probe failure starts fresh.
    /// (Kept in this NON-`#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]` impl so it stays an internal helper and
    /// doesn't leak into the FFI surface the hosts see.)
    ///
    /// A real flip also announces the `sync` table, so the host re-reads its one
    /// connection state at once: a drain or a background pull that confirms
    /// offline (or proves the server back) used to change this flag in silence,
    /// and the till's chrome kept the old answer until something else moved.
    /// A notification only; no sync behaviour depends on it.
    fn set_online(&self, online: bool) {
        // The first connectivity check of a boot is an async call: the
        // outbox pump starts here if nothing started it yet.
        self.ensure_pump();
        let flipped = match self
            .session
            .write()
            .unwrap_or_else(|e| e.into_inner())
            .as_mut()
        {
            Some(sess) => {
                let was = sess.snapshot.online;
                sess.snapshot.online = online;
                was != online
            }
            None => false,
        };
        if online {
            self.offline_probe_fails
                .store(0, std::sync::atomic::Ordering::Relaxed);
        }
        if flipped {
            self.store.emit_changes([changes::SYNC]);
            // Back online: the backlog goes now (`pump.rs`). A pass that
            // flipped it itself goes round again on its own.
            if online && !pump::in_pass() {
                self.wake_pump();
            }
        }
    }

    /// Every image URL the fresh catalog references (menu items + the org
    /// logo) — the keep-set for eviction and the download work-list.
    fn catalog_image_urls(&self) -> std::collections::HashSet<String> {
        let mut urls = std::collections::HashSet::new();
        let locale = self.current_locale();
        // Rows with a content hash get their file from the branch asset bundle
        // (one tar), so they never cost a per-image request here.
        let item_hashes = self.synced_image_hashes("menu_item");
        if let Ok(items) = menu::menu_items(&self.store, &locale) {
            urls.extend(
                items
                    .into_iter()
                    .filter(|i| !item_hashes.contains_key(&i.id))
                    .filter_map(|i| i.image_url),
            );
        }
        // A category's own picture that never went through the asset
        // pipeline (a bare URL, as an imported menu has): fetched and kept
        // like an item's. One with a content hash comes in the bundle.
        if let Ok(categories) = self.categories_with_their_pictures(&locale, &[]) {
            let synced = self.synced_category_pictures();
            urls.extend(
                categories
                    .into_iter()
                    .filter(|c| c.image_source == menu::CategoryPicture::OVERRIDE_UPLOAD)
                    .filter(|c| !synced.get(&c.id).is_some_and(|(_, own)| own.is_some()))
                    .filter_map(|c| c.image_url),
            );
        }
        urls.extend(self.org_logo_url());
        urls.retain(|u| !u.is_empty());
        urls
    }

    /// The image phase of `refresh_catalog`: evict orphans of the fresh
    /// catalog, then download whatever it references that isn't on disk yet —
    /// bounded concurrency (5), absolute-URL fetches (no bearer/base-url), a
    /// hard time budget so a slow CDN can't stall the refresh (stragglers
    /// complete on the NEXT refresh), and per-image failures swallowed:
    /// this can never fail the catalog.
    async fn sync_catalog_images(&self) {
        let urls = self.catalog_image_urls();
        self.images.evict_except(&urls);
        let missing: Vec<String> = urls
            .into_iter()
            .filter(|u| !self.images.is_cached(u))
            .collect();
        if missing.is_empty() {
            return;
        }
        let budget = std::time::Duration::from_secs(15);
        let _ = tokio::time::timeout(budget, async {
            for chunk in missing.chunks(5) {
                let downloads = chunk.iter().map(|url| async move {
                    if let Ok(bytes) = self.api.get_url_bytes(url).await {
                        if !bytes.is_empty() {
                            let _ = self.images.store(url, &bytes);
                        }
                    }
                });
                futures_util::future::join_all(downloads).await;
            }
        })
        .await;
    }

    /// A step's address is relative to the API base (so no extra configuration
    /// has to agree with the deployment); the cache is keyed by the absolute
    /// URL, whose `?v=` fingerprint makes a replaced animation a new file.
    fn animation_absolute_url(&self, path: &str) -> String {
        if path.starts_with("http://") || path.starts_with("https://") {
            return path.to_string();
        }
        format!("{}{}", self.api.base_url().trim_end_matches('/'), path)
    }

    /// Every step animation the CURRENT menu references — never the library.
    fn step_animation_urls(&self) -> std::collections::HashSet<String> {
        let locale = self.current_locale();
        let mut urls = std::collections::HashSet::new();
        if let Ok(items) = menu::menu_items(&self.store, &locale) {
            for item in items {
                for step in item.recipe_steps {
                    if let Some(u) = step.animation_url.filter(|u| !u.is_empty()) {
                        urls.insert(self.animation_absolute_url(&u));
                    }
                }
            }
        }
        urls
    }

    /// The animation phase of `refresh_catalog`, mirroring the image phase:
    /// evict what this menu no longer references, then download what it does
    /// and we lack. Bounded concurrency, a hard time budget, and every failure
    /// swallowed — a step without its animation still shows its name.
    async fn sync_step_animations(&self) {
        let urls = self.step_animation_urls();
        self.animations.evict_except(&urls);
        let missing: Vec<String> = urls
            .into_iter()
            .filter(|u| !self.animations.is_cached(u))
            .collect();
        if missing.is_empty() {
            return;
        }
        let budget = std::time::Duration::from_secs(15);
        let _ = tokio::time::timeout(budget, async {
            for chunk in missing.chunks(5) {
                let downloads = chunk.iter().map(|url| async move {
                    if let Ok(bytes) = self.api.get_url_bytes(url).await {
                        if !bytes.is_empty() {
                            let _ = self.animations.store(url, &bytes);
                        }
                    }
                });
                futures_util::future::join_all(downloads).await;
            }
        })
        .await;
    }

    /// Like [`Self::send_in_background`], but when the device believes it is
    /// online, give the send up to [`K_SEND_SOON_WAIT`] to land first, for an
    /// action whose screen shows the server's answer (a settle's receipt, a
    /// close's reconciliation). Offline it never waits.
    pub(crate) async fn send_soon(&self, lan_ops: Vec<String>) {
        let online = self.current_session().map(|s| s.online).unwrap_or(false);
        if online {
            let _ = tokio::time::timeout(K_SEND_SOON_WAIT, self.drain_outbox()).await;
        }
        self.send_in_background(lan_ops);
    }

    /// ONE pass over the outbox: every op due now, in FIFO order. Only the
    /// outbox pump runs it (`pump.rs`); everyone else asks the pump
    /// ([`Self::drain_outbox`], [`Self::send_in_background`]). The report says
    /// what it did, so the pump knows whether to go round again and when the
    /// next op comes due. Times are the pump's clock (the wall clock, or a
    /// test's hand-moved one).
    async fn drain_pass(&self) -> Result<pump::PassReport, CoreError> {
        use std::sync::atomic::Ordering::Relaxed;
        let now = || self.pump.clock.now_ms();
        // Single-flight: only one pass iterates the backlog at a time. The pump
        // runs one at a time already; this also holds against the pump's
        // in-place fallback (a caller whose pump's runtime went away), so a
        // row this pass owns is never sent twice.
        let _drain_guard = self.drain_lock.lock().await;
        let due_at = now();
        let mut report = pump::PassReport {
            due_at,
            ..Default::default()
        };
        // Crash recovery + retention housekeeping (cheap, idempotent). Safe to run
        // under the guard: with drains serialized, the only `inflight` rows here
        // are genuinely crash-stranded, never a live sibling's in-flight op.
        let _ = self.store.recover_inflight();
        let _ = self
            .store
            .purge_acked_older_than(now() - K_ACKED_RETENTION_MS);
        // Swap out cached shift/order history past the retention window. Rides
        // the drain rather than a timer of its own: a till that never drains is
        // offline, and dropping history it cannot re-fetch is the one moment
        // this must not happen.
        let _ = self.prune_stale_caches();
        // A 401-parked queue burns nothing until the next successful login.
        if self.auth_paused.load(Relaxed) {
            report.stopped = true;
            return Ok(report);
        }
        // No bearer (an offline-unlocked session with no cached JWT, or signed out)
        // → there is no credential to authenticate /sync/replay, so every op would
        // 401. With a LIVE session this is a reauth-needed state the teller must
        // see: latch `auth_paused` so the host surfaces the re-login banner —
        // holding silently left the queue reading "syncing (N)" forever with no
        // error anywhere (field bug). A successful online login installs a bearer
        // and clears the park exactly like a 401-park. Signed out entirely, keep
        // the silent hold: there is nobody to prompt, and the backlog drains on
        // the next login.
        if !self.api.has_bearer() {
            if self.current_session().is_some() {
                self.auth_paused.store(true, Relaxed);
            }
            report.stopped = true;
            return Ok(report);
        }

        // Flush the ENTIRE device backlog regardless of which teller is signed in:
        // /sync/replay attributes each op to its own EMBEDDED teller, so any teller
        // (or a device principal) drains everyone's queued work. The old
        // teller-scoped drain stranded a prior teller's ops on a shared till — the
        // "must be the same teller to sync" bug.
        for item in self.store.due_for_sync(due_at, None)? {
            // Per-till gating (TILLS_CONTRACT §4.4): FIFO within a till, a dead op
            // isolated to itself (a dead open holds only its own till), and a
            // close waits for its till's pending/inflight writes — never for a
            // dead one. Other tills and till-less ops never wait on this till.
            // An op whose dependency died WAITS, it is never marked dead too
            // (the field bug: an order's open dead-letters, the order cascades
            // dead, the sale is lost): retrying or discarding the root lets it
            // go. Waiting burns no retry budget.
            if self.store.must_wait(&item)? {
                continue;
            }
            // A Dawam op goes to `/staff/*` under the signed-in person's token,
            // not through /sync/replay: only its author sends it (APPS-W2-4).
            // Parked past the age the server would take it, it is given up
            // for its author, who hears it when they next sign in here
            // (review N10).
            if item.op_type.starts_with(dawam::OP_PREFIX) && !self.dawam_op_is_mine(&item) {
                if let Some(words) = self.dawam_parked_too_old(&item) {
                    self.store.mark_dead(item.seq, &words)?;
                    report.dead += 1;
                }
                continue;
            }
            if matches!(item.op_type.as_str(), "close_till" | "close_shift") {
                if let Some(tid) = item.till_id.as_deref() {
                    if self.store.has_live_till_writes(tid, item.seq)? {
                        continue;
                    }
                }
            }

            // The list is as old as the pass: send the op as it stands now.
            let Some(item) = self.store.mark_inflight(item.seq)? else {
                continue;
            };
            self.sends_attempted
                .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let mut body = None;
            let mut sync_seq = None;
            let mut refusal = None;
            // The token this op goes out with: a refusal is judged against it
            // (review N1), not against one installed while it was in flight.
            let sent_with = self.api.bearer();
            let outcome = self
                .send_outbox_item_body(&item, &mut body, &mut sync_seq, &mut refusal)
                .await;
            // What the stuck list says for a refusal: the server's code worded
            // in the till's language (B-POS-6); the server's own text stays in
            // the diagnostics below. An op the server never answered keeps the
            // core's reason.
            let said = |err: &str| match &refusal {
                // A LAN backup is worded by the op it carries.
                Some((status, text)) => outbox_words::refusal(
                    &self.current_locale(),
                    &discard_op_of(&item.op_type, &item.payload),
                    *status,
                    text,
                ),
                None => err.to_string(),
            };
            // A REAL outbox send is the strongest connectivity evidence there is: a
            // clean ack proves we're online; a transport failure is evidence we're
            // offline. (A 4xx/5xx/401 reached the server — those are handled by the
            // arms below without touching `online`.)
            //
            // BOTH directions go through `note_connectivity` so they obey the SAME
            // hysteresis as every other probe: an ack recovers instantly, while a
            // lone failed send only counts toward [`K_OFFLINE_CONFIRM`]. It used to
            // call `set_online(false)` directly, so ONE send that lost its transport
            // (a slow server mid-drain, a radio waking under a big backlog) dropped
            // the whole UI to offline while the `/health` probe a moment later still
            // said online — the pill and the screens then disagreed until something
            // else re-checked. Confirmation, not a single sample, flips it off.
            match &outcome {
                SendOutcome::Acked(_) => self.note_connectivity(true),
                SendOutcome::Offline => self.note_connectivity(false),
                _ => {}
            }
            match outcome {
                // Applied server-side (or idempotently already-applied).
                SendOutcome::Acked(server_id) => {
                    // The ack and the server's answer land in ONE transaction:
                    // the op leaves the queue and its row becomes the server's
                    // version together, so an acked sale never disappears.
                    let methods = ledger::views::payment_method_rows(&self.store);
                    // A bump's ack keeps the feed position it is visible by
                    // (see `pending_bumps`; from madar #21).
                    let bump_seq = sync_seq
                        .filter(|_| {
                            matches!(item.op_type.as_str(), "bump_kitchen" | "unbump_kitchen")
                        })
                        .map(|s| s.to_string());
                    let ack_id = server_id.as_deref().or(bump_seq.as_deref());
                    let bill = self.bill_worked_on(&item, body.as_ref());
                    let folded = self.store.with_tx_touch(|tx, touched| {
                        store::mark_acked_on(tx, item.seq, ack_id)?;
                        touched.extend(ledger::fold::fold(tx, &item, body.as_ref(), &methods)?);
                        if let (Some((op, id)), Some(answer)) = (&bill, body.as_ref()) {
                            sync_pull::fold_bill_answer(tx, op, id, answer, sync_seq)?;
                            touched.push(changes::OPEN_TICKETS);
                        }
                        // A customer's add or edit (or a peer's backup of one):
                        // folded into the row's base as the server answered,
                        // unless the base already holds a server row from at
                        // or after this answer (`customer_sync::acked`).
                        if item.entity_type.as_deref() == Some(customer_sync::TYPE) {
                            customer_sync::acked(tx, &item, body.as_ref(), sync_seq)?;
                            touched.push(changes::CUSTOMERS);
                        }
                        // The horizon that includes this op: the feed decides by
                        // seq, not by time, when the row may be treated as gone.
                        if let (Some(seq), Some(ty)) = (sync_seq, item.entity_type.as_deref()) {
                            let key: Option<String> = tx
                                .query_row(
                                    "SELECT entity_id FROM outbox WHERE seq=?1",
                                    [item.seq],
                                    |r| r.get(0),
                                )
                                .ok()
                                .flatten();
                            if let Some(key) = key {
                                ledger::set_ack_seq(tx, ty, &key, seq)?;
                            }
                        }
                        Ok(())
                    });
                    // The server HAS this op; only storing its answer here
                    // failed (SYNC-U5). Left in flight, it was re-sent on every
                    // pass and the pass stopped at it, starving everything
                    // queued behind. It is acked on its own and said loudly; the
                    // pull that follows brings the server's row, which the
                    // ledger keys onto the local one. Only a store that cannot
                    // even mark the ack stops the pass, as before.
                    if let Err(e) = folded {
                        self.store.mark_acked(item.seq, ack_id)?;
                        self.store
                            .emit_changes(changes::tables_for_op(&item.op_type));
                        self.push_diag(
                            "error",
                            format!(
                                "{} sent, but its answer could not be stored here: {e}",
                                item.op_type
                            ),
                        );
                        crate::obs::capture_bg_warning(
                            "sync.fold_failed",
                            format!("{}: {e}", item.op_type),
                        );
                    }
                    // A projected fire / sale: watch the feed for its ticket (review N10).
                    self.watch_ack(&item, sync_seq);
                    report.acked += 1;
                }
                // A bill's customer sent ahead of its settle is a courtesy to
                // the other tills: a server that does not know the op (or will
                // not take it) loses nothing, because the settle carries the
                // customer anyway. Dropped quietly — never a stuck row, never
                // in the way of what is queued behind it.
                SendOutcome::Dead(err) | SendOutcome::Refused(err)
                    if item.op_type == "set_ticket_customer" =>
                {
                    self.store.mark_dead(item.seq, &err)?;
                    self.store.discard_dead(&item.id)?;
                    report.dead += 1;
                    self.store
                        .emit_changes(changes::tables_for_op(&item.op_type));
                    self.push_diag(
                        "info",
                        format!("the bill's customer waits for the settle: {err}"),
                    );
                }
                // Permanent rejection — surface in the stuck list, never silently drop.
                SendOutcome::Dead(err) => {
                    // Answered: it is not failing any more (`dead_unanswered`).
                    self.store.clear_failing(item.seq)?;
                    self.store.mark_dead(item.seq, &said(&err))?;
                    report.dead += 1;
                    self.store
                        .emit_changes(changes::tables_for_op(&item.op_type));
                    self.push_diag("error", format!("{} rejected: {err}", item.op_type));
                    // The server refused it outright: its kitchen ticket will
                    // never exist, and every board that heard it over the LAN
                    // lets it go (sweep CORE-W2-6). Only a definitive refusal
                    // (a 4xx the server answered for this op), never a dead op
                    // the server never judged (review B1).
                    if refusal
                        .as_ref()
                        .is_some_and(|(status, _)| refused_for_good(*status))
                    {
                        self.retract_kitchen_projection(&item);
                    }
                    self.restore_to_kitchen(&item);
                    // A dead open_till is transport/auth (the server never refuses
                    // one): it holds only its own till's ops until retried with
                    // `requeue_dead_for_till`, and the teller keeps selling.
                }
                // Refused for a permission. It stays in the queue, marked with
                // the capability it wanted, so the till can list it under
                // "N actions need a manager" and a manager's PIN can re-send it
                // with an approval attached (`till_review`). An op no permission
                // gates falls back to a plain dead-letter.
                SendOutcome::Refused(err) => {
                    self.store.clear_failing(item.seq)?;
                    match till_review::capability_for_op(&item.op_type, &item.payload) {
                        Some(cap) => self.store.mark_dead_refused(item.seq, &said(&err), cap)?,
                        None => self.store.mark_dead(item.seq, &said(&err))?,
                    }
                    report.dead += 1;
                    self.store
                        .emit_changes(changes::tables_for_op(&item.op_type));
                    self.push_diag("error", format!("{} refused: {err}", item.op_type));
                    self.restore_to_kitchen(&item);
                }
                // The signed-in person's account is gone (P1): they are signed
                // out with words, the op waits (uncounted) for whoever signs in
                // next, and the queue is not parked behind a PIN that can never
                // work. A borrowed token's owner removed: as any refused token.
                SendOutcome::AccountEnded(code)
                    if self.account_ended(code, sent_with.as_deref()) =>
                {
                    self.store
                        .mark_retry_no_count(item.seq, now() + K_NETWORK_RETRY_MS)?;
                    report.stopped = true;
                    return Ok(report);
                }
                // Token expired → park the whole queue (no budget burned) until
                // the next successful login re-drains.
                SendOutcome::AuthExpired | SendOutcome::AccountEnded(_) => {
                    self.store
                        .mark_retry_no_count(item.seq, now() + K_NETWORK_RETRY_MS)?;
                    self.store.clear_failing(item.seq)?;
                    // A rejected BORROWED (foreign) token is no good — drop it and
                    // require this teller's own relogin; otherwise just park.
                    if self.borrowed_token.load(Relaxed) {
                        self.invalidate_borrowed_token();
                    } else {
                        self.auth_paused.store(true, Relaxed);
                    }
                    self.push_diag(
                        "warn",
                        "sync paused — session expired; sign in again to resume",
                    );
                    report.stopped = true;
                    return Ok(report);
                }
                // Connectivity blip — reschedule WITHOUT consuming retry budget,
                // and stop this pass (the network is down for the rest too).
                // Unless the server answers while this Dawam op's own send keeps
                // dropping (a handler that fails on it): that is not the
                // network, so it backs off like a 5xx and the pass goes on
                // (APPS-U6). Transient, so it never drops the punch (review S1).
                SendOutcome::Offline => {
                    if item.op_type.starts_with(dawam::OP_PREFIX) && self.probe_connectivity().await
                    {
                        let attempts = item.attempts + 1;
                        self.store.mark_retry(
                            item.seq,
                            "the server dropped the connection",
                            now() + compute_backoff_ms(attempts, item.seq),
                        )?;
                        // Failing at the server, not the network: after an
                        // hour of it the person is told (review r2 S2).
                        self.store.note_failing(item.seq, now())?;
                        continue;
                    }
                    self.store
                        .mark_retry_no_count(item.seq, now() + K_NETWORK_RETRY_MS)?;
                    // The network, not the server (review r3 N4).
                    self.store.clear_failing(item.seq)?;
                    report.stopped = true;
                    return Ok(report);
                }
                // Paced by the server: wait a moment, uncounted, and stop the pass
                // (every op after this one would be refused the same way).
                SendOutcome::Throttled(err) => {
                    self.store
                        .mark_retry_no_count(item.seq, now() + K_THROTTLE_RETRY_MS)?;
                    self.store.clear_failing(item.seq)?;
                    self.push_diag("warn", format!("sync paced by the server: {err}"));
                    self.nudge_sync_after(std::time::Duration::from_millis(
                        K_THROTTLE_RETRY_MS as u64,
                    ));
                    if report.acked > 0 {
                        self.store.emit_changes([changes::OUTBOX]);
                    }
                    report.stopped = true;
                    return Ok(report);
                }
                SendOutcome::Held(why) => {
                    self.store
                        .mark_retry_no_count(item.seq, now() + K_HELD_RETRY_MS)?;
                    self.push_diag("info", format!("{} waits: {why}", item.op_type));
                }
                // Server error (5xx) / timeout / undecodable 2xx → counted
                // exponential backoff (2 s → 5 min). Dead-lettered only after
                // BOTH `K_MAX_RETRIES` tries and `K_DEAD_AFTER_MS` of failing
                // at the server without a break (owner, 2026-12-19: money is
                // booked, never refused; an outage, a slow deploy or a 502
                // from the proxy must not kill sales). The clock starts at
                // the first failure and a network drop or a pacing server
                // restarts it (`clear_failing`), so it only ever comes later.
                SendOutcome::Retry(err) => {
                    let attempts = item.attempts + 1;
                    let dawam = item.op_type.starts_with(dawam::OP_PREFIX);
                    let at = now();
                    let deadline = self.store.failing_since(item.seq, at)? + K_DEAD_AFTER_MS;
                    // A Dawam punch or ping is a fact about where someone was:
                    // a server that answers 5xx for a while (or a token refresh
                    // that does) must never turn it into a dead op the app then
                    // drops. It keeps its place in the person's queue, backing
                    // off up to the cap, until the server takes it or refuses it
                    // (review S1: a 5xx or a timeout never counts against it).
                    // After an hour of failing the person is told, and a later
                    // shift's punches stop waiting behind it (review r2 S2:
                    // never dropped, never silent).
                    if !dawam && attempts >= K_MAX_RETRIES && at >= deadline {
                        // Retries ran out on 5xx / timeouts: that says nothing
                        // about whether the ticket will exist, so its LAN copy
                        // stays on the boards (review B1).
                        self.store.mark_dead(item.seq, &err)?;
                        report.dead += 1;
                    } else {
                        let mut next = at + compute_backoff_ms(attempts, item.seq);
                        // The deadline itself is tried, so an outage that
                        // outlasts it dead-letters at it, not up to a 5-minute
                        // beat later (it never comes earlier).
                        if !dawam && at < deadline {
                            next = next.min(deadline);
                        }
                        self.store.mark_retry(item.seq, &err, next)?;
                    }
                }
            }
        }
        // A BORROWED bearer (a different teller's still-valid token, kept only to
        // flush this device's backlog after an offline unlock) is invalidated once
        // the queue is caught up — the current teller must then relogin under their
        // OWN account to keep syncing. Done AFTER the drain so the flush completes;
        // `pending_count` excludes `dead`, so a permanently-stuck op can't pin the
        // borrowed token forever (the dead row surfaces in the stuck list instead).
        if self.borrowed_token.load(Relaxed) && self.store.pending_count()? == 0 {
            self.invalidate_borrowed_token();
            self.push_diag("warn", "offline backlog flushed under a previous teller's session — sign in again to continue");
        }
        // What acked is now on the server; the feed confirms it (and brings what
        // other devices did meanwhile).
        if report.acked > 0 {
            self.nudge_sync();
            // A corruption-time export of the queue is done with once it drained.
            integrity::remove_exports_if_drained(&self.store, &self.config.db_path);
        }
        Ok(report)
    }

    /// Dispatch one queued op to the network and classify the result into a
    /// `SendOutcome`. Timestamps are re-based to the fresh server offset first
    /// (correct-at-sync), so a sale rung on a wrong-by-a-constant clock records
    /// the right time. Idempotency keys live in the persisted payload, so a
    /// replay after a lost response dedups server-side.
    /// Queue a bump/unbump as a durable replay op and try to drain it now. Each tap
    /// is its OWN op (unique id) so a rapid bump→unbump→bump replays in FIFO order to
    /// the correct final state; `/sync/replay` dedups idempotently on the line.
    async fn enqueue_bump(&self, item_id: String, bumped: bool) -> Result<(), CoreError> {
        let dish = self.tapped_dish(&item_id);
        let cmd = kds::BumpCommand {
            item_id: item_id.clone(),
            dish: dish.clone(),
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = uuid::Uuid::new_v4().to_string();
        self.store.enqueue(&store::NewOutboxOp {
            id: op_id,
            op_type: if bumped {
                "bump_kitchen"
            } else {
                "unbump_kitchen"
            }
            .into(),
            idempotency_key: format!("{}:{}", cmd.item_id, if bumped { "bump" } else { "unbump" }),
            payload: serde_json::to_string(&cmd)?,
            event_at: self.corrected_now().rfc3339(),
            depends_on_seq: None,
            user_id: user_id.clone(),
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        // Instant cross-device delivery over the LAN (carrying the replay op so a
        // peer can mirror it for durability, + the item_id so a peer greys the line
        // on its overlay). The outbox above stays the source of truth; this is just
        // the fast path. No-op when the relay isn't running.
        let op = if bumped {
            "bump_kitchen_item"
        } else {
            "unbump_kitchen_item"
        };
        let mut envelope =
            serde_json::json!({ "op": op, "teller_id": user_id, "item_id": item_id });
        let mut data = serde_json::json!({ "item_id": item_id });
        if let Some(d) = &dish {
            envelope["dish"] = serde_json::json!(d);
            data["dish"] = serde_json::json!(d);
        }
        let envelope = envelope.to_string();
        // An unbump reopens a ready ticket: naming it (and its bill) lets a
        // POS that said "Order ready" say it again when it is ready again.
        if !bumped {
            if let Some((kt, bill)) = self.kitchen_ticket_of_line(&item_id) {
                data["kitchen_ticket_id"] = kt.into();
                if let Some(ot) = bill {
                    data["open_ticket_id"] = ot.into();
                }
            }
        }
        let data = data.to_string();
        let ev = if bumped {
            "kitchen.item_bumped"
        } else {
            "kitchen.item_unbumped"
        };
        self.lan_publish("kitchen", ev, data, Some(envelope)).await;
        // The LAN copy of the round says so too: once the op is gone, a copy
        // the feed has not replaced would show the line unbumped again.
        let now = self.corrected_now_ms();
        lan_kds_apply_bump(&self.store, &item_id, bumped, dish.as_ref(), now);
        if bumped {
            self.announce_ready_on_lan(&item_id).await;
        }
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// The bump that finishes a kitchen ticket tells the LAN the order is
    /// ready (`kitchen.ticket_ready`, the server's own event and shape), so a
    /// till or waiter on the same Wi-Fi gets "Order ready" with no internet.
    /// Same id as the server's event (the kitchen ticket's, derived from the
    /// round), so the server's copy arriving after a reconnect is the same
    /// alert, deduped, not a second one. Best-effort: the board decides.
    async fn announce_ready_on_lan(&self, item_id: &str) {
        let Ok(board) = self.kds_list(None).await else {
            return;
        };
        let Some(t) = board
            .into_iter()
            .find(|t| t.items.iter().any(|l| l.id == item_id))
        else {
            return;
        };
        if t.items.is_empty() || !t.items.iter().all(|l| l.bumped) {
            return;
        }
        let Ok(serde_json::Value::Object(mut data)) = serde_json::to_value(&t) else {
            return;
        };
        data.insert("status".into(), "ready".into());
        // The bill it belongs to, when the feed has the ticket: a POS that
        // also hears the bill's `ticket.ready` then pings once, not twice.
        if let Some(ot) = self
            .kitchen_ticket_of_line(item_id)
            .and_then(|(_, bill)| bill)
        {
            data.insert("open_ticket_id".into(), ot.into());
        }
        // Marks the echo: the announcing device doesn't alert itself.
        data.insert(
            "origin".into(),
            serde_json::json!({ "device_id": self.lan_device_id() }),
        );
        self.lan_publish(
            "kitchen",
            "kitchen.ticket_ready",
            serde_json::Value::Object(data).to_string(),
            None,
        )
        .await;
    }

    /// The kitchen ticket a line is on, and the bill (open ticket) behind it
    /// when the feed says: a LAN copy of a round (no bill known), else the
    /// synced ticket in any state (a recall unbumps a closed one).
    fn kitchen_ticket_of_line(&self, item_id: &str) -> Option<(String, Option<String>)> {
        if let Some(t) = lan_kds_read(&self.store)
            .into_iter()
            .find(|t| t.items.iter().any(|l| l.id == item_id))
        {
            return Some((t.id, None));
        }
        let branch = self.sync_branch()?;
        let has_line = |v: &serde_json::Value| {
            v.get("items")
                .and_then(serde_json::Value::as_array)
                .is_some_and(|a| {
                    a.iter()
                        .any(|l| l.get("id").and_then(serde_json::Value::as_str) == Some(item_id))
                })
        };
        let row = sync_pull::rows_of_type(&self.store, &branch, "kitchen_ticket")
            .into_iter()
            .find(has_line)?;
        let s = |k: &str| {
            row.get(k)
                .and_then(serde_json::Value::as_str)
                .map(str::to_string)
        };
        let bill = (s("source_type").as_deref() == Some("open_ticket"))
            .then(|| s("source_id"))
            .flatten();
        Some((s("id")?, bill))
    }

    /// The kitchen ticket of the LAN copy of a round the feed has not
    /// brought, when the bumped line is on one. One primary-key lookup in the
    /// feed (the LAN board is a handful of rounds), per queued bump per pass.
    fn bump_waits_for_its_round(&self, item: &store::OutboxItem) -> Option<String> {
        let cmd = serde_json::from_str::<kds::BumpCommand>(&item.payload).ok()?;
        let t = lan_kds_read(&self.store)
            .into_iter()
            .find(|t| t.items.iter().any(|l| l.id == cmd.item_id))?;
        let branch = self.sync_branch()?;
        (!sync_pull::has_row(&self.store, &branch, "kitchen_ticket", &t.id)).then_some(t.id)
    }

    /// Hold a bump for its round, or give up on it: once the op that carries
    /// the round here is dead (it will not reach the server until someone
    /// retries it), or after [`K_ROUND_WAIT_MS`] online without the round.
    /// The give-up is a dead row in the stuck list, retryable and discardable
    /// like every other, never a bump that waits silently forever. The wait is
    /// measured from the first hold while online and restarts after an
    /// offline spell (the round may still be on its way from a peer).
    fn hold_bump_for_round(&self, item: &store::OutboxItem, round: &str) -> SendOutcome {
        let key = format!("{HELD_FOR_ROUND}{}", item.id);
        let locale = self.current_locale();
        let give_up = |why: &str| {
            let _ = self.store.kv_delete(&key);
            SendOutcome::Dead(i18n::tr(&locale, why))
        };
        if self.round_op_is_dead(round) {
            return give_up("sync.err_round_dead");
        }
        let online = self.current_session().map(|s| s.online).unwrap_or(false);
        if !online {
            let _ = self.store.kv_delete(&key);
        } else {
            let since = self
                .store
                .kv_get(&key)
                .ok()
                .flatten()
                .and_then(|v| v.parse::<i64>().ok());
            match since {
                Some(t) if now_ms() - t >= K_ROUND_WAIT_MS => {
                    return give_up("sync.err_round_missing")
                }
                Some(_) => {}
                None => {
                    let _ = self.store.kv_put(&key, &now_ms().to_string());
                }
            }
        }
        SendOutcome::Held("its round has not reached the server yet".into())
    }

    /// Is the op that would put `round` (a derived kitchen-ticket id) on the
    /// server dead in this device's queue? Its own fire, or a LAN peer's fire
    /// mirrored here.
    fn round_op_is_dead(&self, round: &str) -> bool {
        let Ok(ops) =
            self.store
                .list_active_of_types(&["open_ticket", "ticket_add_round", "lan_mirror"])
        else {
            return false;
        };
        ops.iter().filter(|o| o.status == "dead").any(|o| {
            // A mirror IS the peer's envelope; this device's own fire is
            // wrapped the way the drain sends it.
            let env = if o.op_type == "lan_mirror" {
                serde_json::from_str::<serde_json::Value>(&o.payload).ok()
            } else {
                self.replay_envelope(o).ok().map(|(e, _)| e)
            };
            let Some(env) = env else { return false };
            let req = env.get("request").unwrap_or(&env);
            req.get("round_idempotency_key")
                .or_else(|| req.get("idempotency_key"))
                .and_then(serde_json::Value::as_str)
                .and_then(kds::derive_kitchen_ticket_id)
                .is_some_and(|kt| kt == round)
        })
    }

    /// Un-gate the bumps held for their round (a pull just brought changes,
    /// maybe the round); true when there were any. Exactly the held ones,
    /// by their marker: a bump in a counted server-error backoff keeps it.
    pub(crate) fn release_waiting_bumps(&self) -> bool {
        self.store
            .with_conn(|c| {
                Ok(c.execute(
                    "UPDATE outbox SET next_attempt_at = 0 WHERE status = 'pending' \
                     AND op_type IN ('bump_kitchen', 'unbump_kitchen') AND next_attempt_at > 0 \
                     AND id IN (SELECT substr(k, ?2) FROM kv WHERE k LIKE ?1)",
                    rusqlite::params![
                        format!("{HELD_FOR_ROUND}%"),
                        HELD_FOR_ROUND.len() as i64 + 1
                    ],
                )?)
            })
            .unwrap_or(0)
            > 0
    }

    /// The still-pending bump intents `(line_id, bumped, dish)` in FIFO order — overlaid
    /// onto the KDS feed so the board reflects un-synced taps. Best-effort.
    ///
    /// An acked tap stays in until the pull has reached the feed position its
    /// ack named (`X-Madar-Sync-Seq`, kept in `server_id`, which a bump never
    /// gets otherwise): between the ack and that pull the synced row still
    /// shows the line as it was, and a finished ticket flashed back (from
    /// madar #21).
    fn pending_bumps(&self) -> Vec<(String, bool, Option<kds::TapDish>)> {
        let parse = |op_type: &str, payload: &str| {
            let bumped = match op_type {
                "bump_kitchen" => true,
                "unbump_kitchen" => false,
                _ => return None,
            };
            let cmd: kds::BumpCommand = serde_json::from_str(payload).ok()?;
            Some((cmd.item_id, bumped, cmd.dish))
        };
        let cursor = self
            .session_branch_id()
            .ok()
            .and_then(|b| self.store.with_conn(|c| ledger::cursor_of(c, &b)).ok())
            .unwrap_or(0);
        let mut out: Vec<(String, bool, Option<kds::TapDish>)> = self
            .store
            .with_conn(|c| {
                let mut st = c.prepare_cached(
                    "SELECT op_type, payload FROM outbox WHERE status='acked' \
                       AND op_type IN ('bump_kitchen','unbump_kitchen') AND CAST(server_id AS INTEGER) > ?1 ORDER BY seq",
                )?;
                let rows = st.query_map([cursor], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
                Ok(rows.filter_map(Result::ok).collect::<Vec<_>>())
            })
            .unwrap_or_default()
            .iter()
            .filter_map(|(t, p)| parse(t, p))
            .collect();
        out.extend(
            self.store
                .pending()
                .unwrap_or_default()
                .iter()
                .filter_map(|i| parse(&i.op_type, &i.payload)),
        );
        out
    }

    /// The dishes whose latest tap was made on ANOTHER screen (the LAN log keeps
    /// the latest of all): `{line: (bumped, feed seq of the ticket's row when it
    /// was heard, the dish)}`. It beats this device's own older tap, and the
    /// server's row until a newer one comes.
    fn heard_taps(&self) -> std::collections::HashMap<String, (bool, i64, Option<kds::TapDish>)> {
        let mut seqs = lan_kds_tap_seqs(&self.store);
        if seqs.is_empty() {
            return Default::default();
        }
        let me = self.lan_device_id();
        // One read for all of them: every board refresh asks, and the log keeps
        // a day and a half of taps.
        self.store
            .with_conn(|c| {
                let mut st = c.prepare_cached(&format!(
                    "SELECT substr(key, {}), event_type='kitchen.item_bumped', data FROM lan_log
                      WHERE key GLOB '{}*' AND origin<>?1",
                    lan_sync::LINE_KEY.len() + 1,
                    lan_sync::LINE_KEY
                ))?;
                let taps = st
                    .query_map([me], |r| {
                        Ok((
                            r.get::<_, String>(0)?,
                            r.get::<_, bool>(1)?,
                            r.get::<_, String>(2)?,
                        ))
                    })?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(taps)
            })
            .unwrap_or_default()
            .into_iter()
            .filter_map(|(line, bumped, data)| {
                let seq = seqs.remove(&line)?;
                Some((line, (bumped, seq, tapped_dish_in(&data))))
            })
            .collect()
    }

    /// May two taps on one line be on one dish? One that names none (an older
    /// screen's) may be on any.
    fn one_tapped_dish(&self, a: &Option<kds::TapDish>, b: &Option<kds::TapDish>) -> bool {
        match (a, b) {
            (Some(a), Some(b)) => a.same(b, &self.store),
            _ => true,
        }
    }

    /// The latest tap on a dish when another screen made it: finished or taken
    /// back, and the dish. `None`: nobody's, or this device's own.
    fn tap_elsewhere(&self, line: &str) -> Option<(bool, Option<kds::TapDish>)> {
        let me = self.lan_device_id();
        self.store
            .with_conn(|c| {
                use rusqlite::OptionalExtension;
                Ok(c.query_row(
                    "SELECT event_type='kitchen.item_bumped', data FROM lan_log WHERE key=?1 AND origin<>?2",
                    [format!("{}{line}", lan_sync::LINE_KEY), me],
                    |r| Ok((r.get(0)?, tapped_dish_in(&r.get::<_, String>(1)?))),
                )
                .optional()?)
            })
            .ok()
            .flatten()
    }

    /// The `/sync/replay` envelope for a queued op (timestamps re-based to the
    /// current server skew) and how its 409/404 read — shared by the drain and
    /// by the LAN mirror publish, so a peer backs up EXACTLY what would be sent.
    fn replay_envelope(
        &self,
        item: &store::OutboxItem,
    ) -> Result<(serde_json::Value, Idem), SendOutcome> {
        let delta = self.rebase_delta_ms(item);

        // Every queued op flushes through ONE endpoint — `POST /sync/replay` —
        // carrying its ORIGINAL teller so the backend attributes it to the teller
        // who rang it, not to whoever is signed in now. This is what lets ANY
        // teller (or a device principal) drain the whole shared-till backlog.
        let teller_id = match item.user_id.clone() {
            Some(t) => t,
            // A legacy/un-attributed op can't be replayed safely — surface it.
            None => {
                return Err(SendOutcome::Dead(
                    "queued op has no teller attribution".into(),
                ))
            }
        };

        // Deserialize the stored command, re-base its timestamp to the fresh
        // server skew (correct-at-sync), and wrap it in the replay envelope.
        // `idem` is how a 409/404 is read for this op (unchanged from the live
        // per-resource path). The envelope's `request` is the GENERATED type, so
        // the wire shape is identical to the live endpoint's body.
        let (mut envelope, idem) = match item.op_type.as_str() {
            "open_till" | "open_shift" => {
                let mut cmd = match self.translate_open_till(item) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_dopt(&mut cmd.request.opened_at, delta);
                (
                    serde_json::json!({ "op": "open_till", "teller_id": teller_id, "branch_id": cmd.branch_id,
                        "device_id": cmd.device_id, "device_code": cmd.device_code,
                        "verification": cmd.verification, "request": cmd.request }),
                    Idem::No,
                )
            }
            "close_till" | "close_shift" => {
                let mut cmd: till::CloseTillCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_dopt(&mut cmd.request.closed_at, delta);
                // Re-basing can move a quick close back past its open (the skew
                // re-estimated between them), and the server refuses a close that
                // predates the open it holds — dead-lettering the close. Never
                // before the till's opened_at as this device now knows it (the
                // server's own, once the open acked).
                let opened_known = self
                    .store
                    .with_conn(|c| ledger::stored(c, ledger::T_TILL, &cmd.till_id))
                    .ok()
                    .flatten()
                    .and_then(|row| {
                        // The local row, and the server's copy a queued op keeps beside it.
                        [Some(&row.raw), row.srv_raw.as_ref()]
                            .into_iter()
                            .flatten()
                            .filter_map(|v| v.get("opened_at").and_then(|x| x.as_str()))
                            .filter_map(madar_time::wire::parse_rfc3339)
                            .max()
                    });
                let closed = cmd
                    .request
                    .closed_at
                    .clone()
                    .flatten()
                    .and_then(|s| time_compat::api_instant(&s));
                if let (Some(closed), Some(opened)) = (closed, opened_known) {
                    if closed < opened {
                        cmd.request.closed_at = Some(Some(time_compat::serde_text(opened)));
                    }
                }
                // A close queued before the rework carries no reconciliation: send
                // it as an explicit empty list (every method reads `unreviewed`).
                if cmd.request.reconciliation.clone().flatten().is_none() {
                    cmd.request.reconciliation = Some(Some(vec![]));
                }
                let device_id = cmd
                    .device_id
                    .clone()
                    .unwrap_or_else(|| self.lan_device_id());
                (
                    serde_json::json!({ "op": "close_till", "teller_id": teller_id, "till_id": cmd.till_id,
                        "device_id": device_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            "create_order" => {
                let mut cmd: checkout::CheckoutCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // Re-base created_at for clock skew — but NEVER across the business
                // day baked into order_ref at ring-up. If the skew shift would change
                // the branch-local day, keep the original so the stored created_at,
                // the stored order_ref, and the PRINTED receipt all agree on the day
                // (else the receipt's order_ref reports under a different day).
                let original = cmd.request.created_at.clone();
                rebase_dopt(&mut cmd.request.created_at, delta);
                // Keep the original day-stamp when rebasing would cross the branch-day
                // baked into order_ref — UNLESS the original sits in the SERVER's future
                // beyond tolerance (the device clock ran ahead across midnight). The
                // backend rejects a future created_at (reject_if_future, 5-min slack)
                // and would DEAD-LETTER the sale, so there the server-aligned rebased
                // value wins: a one-off order_ref day mismatch beats losing the sale.
                let original_is_future = original
                    .clone()
                    .flatten()
                    .and_then(|s| time_compat::api_instant(&s))
                    .map(|dt| dt > self.corrected_now() + madar_time::Duration::minutes(4))
                    .unwrap_or(false);
                if !original_is_future
                    && self.crosses_branch_day(&original, &cmd.request.created_at)
                {
                    cmd.request.created_at = original;
                }
                (
                    checkout::order_envelope(&cmd, &teller_id, &self.lan_device_id()),
                    Idem::No,
                )
            }
            "void_order" => {
                let mut cmd: orders::VoidOrderCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // A void queued against a sale that was itself still queued names the
                // sale by its client key; once that sale's create has acked, its row
                // knows the server id — which is what the server looks the void up by.
                // (Before the ledger this dead-lettered with "order not found".)
                if let Ok(Some(sid)) = self.store.with_conn(|c| {
                    use rusqlite::OptionalExtension;
                    Ok(c.query_row(
                        "SELECT server_id FROM ledger_orders WHERE okey=?1 AND server_id IS NOT NULL AND server_id<>okey",
                        [&cmd.order_id],
                        |r| r.get::<_, String>(0),
                    )
                    .optional()?)
                }) {
                    cmd.order_id = sid;
                }
                rebase_dopt(&mut cmd.request.voided_at, delta);
                (
                    with_approval(
                        serde_json::json!({ "op": "void_order", "teller_id": teller_id, "order_id": cmd.order_id, "request": cmd.request }),
                        cmd.approval,
                    ),
                    Idem::Void,
                )
            }
            "create_customer" => {
                let request: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // When it was made (re-based like every stamp): a LAN peer
                // stamps the customer with it, never with when it heard it
                // (review U1, S3). The server ignores the field.
                let created_at = time_compat::rebase_text(&item.event_at, delta)
                    .unwrap_or_else(|| item.event_at.clone());
                (
                    serde_json::json!({ "op": "create_customer", "teller_id": teller_id,
                                        "created_at": created_at, "request": request }),
                    Idem::Yes(&[]),
                )
            }
            // A customer edited here: the queued payload IS the envelope but
            // its author; the edit's own time is re-based like every stamp.
            "update_customer" => {
                let mut env: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                if let Some(at) = env.get("edited_at").and_then(|v| v.as_str()) {
                    if let Some(moved) = time_compat::rebase_text(at, delta) {
                        env["edited_at"] = serde_json::json!(moved);
                    }
                }
                env["op"] = serde_json::json!("update_customer");
                env["teller_id"] = serde_json::json!(teller_id);
                // The server applies it as of when it was made, field by
                // field, so a re-flush is the same edit.
                (env, Idem::Yes(&[]))
            }
            "attach_customer" => {
                let cmd: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // Queued against a sale by its key on this device (a client key,
                // or the ticket a settle was keyed by); the op waited behind
                // that sale, so by now its row knows the server's id.
                let key = cmd
                    .get("order_id")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default()
                    .to_string();
                let order_id = self
                    .store
                    .with_conn(|c| {
                        use rusqlite::OptionalExtension;
                        Ok(c.query_row(
                            "SELECT server_id FROM ledger_orders WHERE okey=?1 AND server_id IS NOT NULL",
                            [&key],
                            |r| r.get::<_, String>(0),
                        )
                        .optional()?)
                    })
                    .ok()
                    .flatten()
                    .unwrap_or(key);
                (
                    // The attach is a plain overwrite server-side, so a re-flush is safe.
                    serde_json::json!({ "op": "attach_customer", "teller_id": teller_id, "order_id": order_id, "customer_id": cmd.get("customer_id") }),
                    Idem::Yes(&[]),
                )
            }
            // The customer on a bill that is still open, so the other tills
            // show them before the settle. The op waited behind the bill's
            // fire, so the bill's key resolves to the server's id by now.
            "set_ticket_customer" => {
                let cmd: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                let key = cmd
                    .get("ticket_id")
                    .and_then(|v| v.as_str())
                    .unwrap_or_default();
                (
                    // Last write wins server-side, so a re-flush is safe.
                    serde_json::json!({ "op": "set_ticket_customer", "teller_id": teller_id, "ticket_id": self.server_ticket_id(key), "customer_id": cmd.get("customer_id") }),
                    Idem::Yes(&[]),
                )
            }
            "record_waste" => match waste::replay_envelope(&item.payload, &teller_id, delta) {
                Ok(env) => (env, Idem::No),
                Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
            },
            // The drink's id IS its idempotency key, so a replay after a lost
            // ack is the same row and not a second one off the allowance.
            "record_staff_drink" => {
                match staff_drink::replay_envelope(&item.payload, &teller_id, delta) {
                    Ok(env) => (env, Idem::Yes(&[])),
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                }
            }
            "award_loyalty_points" => {
                let mut cmd: loyalty::AwardCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // Rebase the press onto server time, exactly as queued orders
                // and voids are. Without this a till whose clock is an hour fast
                // sends a `requested_at` in the server's future and the server
                // correctly refuses it — punishing the customer for the till.
                rebase_dopt(&mut cmd.request.requested_at, delta);
                // A press queued against a sale by its key on THIS device
                // (SYNC-6). For a counter sale that key is the server's
                // `idempotency_key` too; for a table bill fired and settled
                // offline it is the device's ticket id, which the server never
                // stores (the paid order is keyed by ITS ticket id), so the
                // press 404'd forever. The press waited behind that sale's
                // settle, so by now its row knows the server's order id.
                if cmd.request.order_id.flatten().is_none() {
                    if let Some(key) = cmd.request.order_key.flatten().map(|k| k.to_string()) {
                        let server_id = self
                            .store
                            .with_conn(|c| {
                                use rusqlite::OptionalExtension;
                                Ok(c.query_row(
                                    "SELECT server_id FROM ledger_orders WHERE okey=?1 AND server_id IS NOT NULL",
                                    [&key],
                                    |r| r.get::<_, String>(0),
                                )
                                .optional()?)
                            })
                            .ok()
                            .flatten()
                            .and_then(|id| uuid::Uuid::parse_str(&id).ok());
                        // The row may have been re-keyed to the server's key
                        // when it folded; the bill's server ticket id IS the
                        // paid order's key on the server.
                        let server_key = uuid::Uuid::parse_str(&self.server_ticket_id(&key))
                            .ok()
                            .filter(|k| k.to_string() != key);
                        if let Some(id) = server_id {
                            cmd.request.order_id = Some(Some(id));
                            cmd.request.order_key = None;
                        } else if let Some(k) = server_key {
                            cmd.request.order_key = Some(Some(k));
                        }
                    }
                }
                (
                    serde_json::json!({ "op": "award_loyalty_points", "teller_id": teller_id, "request": cmd.request }),
                    // NOT `Idem::Yes`. The server answers a duplicate award with
                    // a 200 (`already_awarded`), so no 409 here means "already
                    // done": a 409 is a refusal (sale voided, programme off,
                    // window closed) and acking it silently dropped the points.
                    // A 409 dead-letters with the server's reason; the 404 "not
                    // on the server yet" does too, as it did under `Yes`.
                    Idem::No,
                )
            }
            // Idempotent on `client_ref`: its own retry is a 200. Its one 409
            // is a sale another refund already emptied (`ORDER_FULLY_REFUNDED`):
            // this refund did not apply, and the cash it handed back is on no
            // record until someone acts on the stuck row.
            "refund_order" => {
                let mut cmd: orders::RefundOrderCommand = match serde_json::from_str(&item.payload)
                {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // Re-based onto server time like every other queued stamp
                // (orders, voids, movements, closes, awards): it was the one
                // that was not, so a refund stamped under a stale skew landed
                // at the wrong time or was refused as from the future.
                rebase_dopt(&mut cmd.request.issued_at, delta);
                (
                    with_approval(
                        serde_json::json!({ "op": "refund_order", "teller_id": teller_id, "request": cmd.request }),
                        cmd.approval,
                    ),
                    Idem::Yes(&[]),
                )
            }
            "spot_report_view" => {
                let mut cmd: cash_spot::SpotViewCommand = match serde_json::from_str(&item.payload)
                {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_json(&mut cmd.request, &["viewed_at", "printed_at"], delta);
                let device_id = cmd
                    .device_id
                    .clone()
                    .unwrap_or_else(|| self.lan_device_id());
                (
                    with_approval(
                        serde_json::json!({ "op": "spot_report_view", "teller_id": teller_id, "till_id": cmd.till_id,
                            "device_id": device_id, "request": cmd.request }),
                        cmd.approval,
                    ),
                    Idem::Yes(&[]),
                )
            }
            "cash_movement" => {
                let mut cmd: till::CashMovementCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_dopt(&mut cmd.request.created_at, delta);
                let device_id = cmd
                    .device_id
                    .clone()
                    .unwrap_or_else(|| self.lan_device_id());
                (
                    serde_json::json!({ "op": "cash_movement", "teller_id": teller_id, "till_id": cmd.till_id,
                        "device_id": device_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            // ── Waiter open tickets (fire-now-pay-later) ──────────────────────
            // The waiter fires/rounds; the cashier settles; either voids. Each is
            // idempotent on a client-minted key and lands through the same replay
            // envelope as orders. No timestamp to rebase (the request carries none;
            // the settle order is stamped server-side at replay).
            "open_ticket" => {
                let cmd: tickets::FireTicketCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    // `origin_device_id`: the echo names this device, so it skips its
                    // own ping — however late the op drains.
                    // `occurred_at` (additive): the kitchen ticket of a fire that
                    // lands late is aged from when it was fired (review round 2, S4).
                    serde_json::json!({ "op": "fire_open_ticket", "teller_id": teller_id, "request": cmd.request, "origin_device_id": self.lan_device_id(), "occurred_at": occurred_at(&item.event_at, delta) }),
                    // A 409 is a refusal (a booking no longer active, the
                    // table race…) unless the server says this fire landed.
                    Idem::Yes(conflict_acks("fire_open_ticket")),
                )
            }
            "ticket_add_round" => {
                let cmd: tickets::AddRoundCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "add_ticket_round", "teller_id": teller_id, "ticket_id": self.server_ticket_id(&cmd.ticket_id), "request": cmd.request, "origin_device_id": self.lan_device_id(), "occurred_at": occurred_at(&item.event_at, delta) }),
                    // A genuine round-retry dedups to 200 server-side (on the round
                    // idempotency key, checked before the conflict gate). So a 409
                    // ("round to a settled/voided ticket") or 404 (ticket not
                    // landed) is a REAL conflict — dead-letter it (surface in the
                    // stuck list) instead of silently acking the lost round —
                    // unless the server says this round IS there: the copy that
                    // raced a peer's backup of it on the key (review round 2).
                    Idem::Yes(conflict_acks("add_ticket_round")),
                )
            }
            "settle_open_ticket" => {
                let mut cmd: tickets::SettleTicketCommand =
                    match serde_json::from_str(&item.payload) {
                        Ok(c) => c,
                        Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                    };
                // When the bill was paid (SYNC-1), re-based for clock skew like
                // a sale's `created_at`, never across the branch day it was
                // paid on (unless that stamp is in the server's future, which
                // the server would refuse).
                //
                // A settle queued by an older build (before SYNC-1) carries no
                // stamp, and the drain's moment used to land a bill paid
                // offline on the wrong day. Its outbox `event_at` is that
                // moment: every build since 0.19 stamped it with
                // `corrected_now()` at the settle tap, the instant a new build
                // puts in `settled_at` (SETTLE-F2). It is re-based and guarded
                // the same way.
                let backfilled = cmd.request.settled_at.clone().flatten().is_none();
                if backfilled {
                    cmd.request.settled_at = time_compat::api_instant(&item.event_at)
                        .map(|at| Some(time_compat::serde_text(at)));
                }
                let in_servers_future = |f: &Option<Option<String>>| {
                    f.clone()
                        .flatten()
                        .and_then(|s| time_compat::api_instant(&s))
                        .is_some_and(|dt| {
                            dt > self.corrected_now() + madar_time::Duration::minutes(4)
                        })
                };
                let original = cmd.request.settled_at.clone();
                rebase_dopt(&mut cmd.request.settled_at, delta);
                let original_is_future = in_servers_future(&original);
                if !original_is_future
                    && self.crosses_branch_day(&original, &cmd.request.settled_at)
                {
                    cmd.request.settled_at = original;
                }
                // A back-filled stamp the server would refuse as from the
                // future is dropped: that settle is stamped at the drain, as
                // it always was, never newly dead-lettered.
                if backfilled && in_servers_future(&cmd.request.settled_at) {
                    cmd.request.settled_at = None;
                }
                let mut envelope = serde_json::json!({ "op": "settle_open_ticket", "teller_id": teller_id, "ticket_id": self.server_ticket_id(&cmd.ticket_id), "request": cmd.request });
                if let (Some(a), Some(obj)) = (&cmd.approval, envelope.as_object_mut()) {
                    obj.insert("approval".into(), a.clone());
                }
                (
                    envelope,
                    // A genuine settle-retry of an already-settled ticket dedups to
                    // 200 (the existing order, keyed on the ticket id). So the only
                    // 409 ("settle a voided ticket") or 404 (the fire never landed)
                    // is a REAL conflict — the cashier took cash but no order would
                    // exist. Dead-letter it (stuck list) instead of acking a lost sale.
                    Idem::No,
                )
            }
            "void_ticket" => {
                let cmd: tickets::VoidTicketCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                let mut env = serde_json::json!({ "op": "void_open_ticket", "teller_id": teller_id, "ticket_id": self.server_ticket_id(&cmd.ticket_id), "request": cmd.request });
                if let Some(a) = cmd.approval.filter(|a| !a.is_null()) {
                    env["approval"] = a;
                }
                (env, Idem::Yes(&[]))
            }
            // Idempotent on the LINE, and that is load-bearing: the bill's
            // subtotal is a running column the server decrements, so a
            // re-flushed queue that voided the same line twice would leave the
            // bill short by the price of a plate.
            "void_ticket_line" => {
                let cmd: tickets::VoidTicketLineCommand = match serde_json::from_str(&item.payload)
                {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                let mut env = serde_json::json!({ "op": "void_ticket_line", "teller_id": teller_id, "ticket_id": self.server_ticket_id(&cmd.ticket_id), "item_id": cmd.item_id, "request": cmd.request });
                if let Some(a) = cmd.approval.filter(|a| !a.is_null()) {
                    env["approval"] = a;
                }
                (env, Idem::Yes(conflict_acks("void_ticket_line")))
            }
            // ── KDS bump / unbump (Phase E §2) ────────────────────────────────
            // Idempotent on the line: a re-bump, or a bump of a line that is
            // gone, is a 204 on replay. The server has no 409 for a bump, so one
            // is a refusal like any other. 204 No Content — handled below.
            // "Send to kitchen" on a counter cart (from madar #21): the server
            // updates the cart's one ticket, so a re-sent op is harmless.
            // Its time is re-based as a sale's is (correct-at-sync).
            "send_cart_to_kitchen" => {
                let mut request: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(r) => r,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                if let Some(at) = request
                    .get("sent_at")
                    .and_then(|v| v.as_str())
                    .and_then(|t| time_compat::rebase_text(t, delta))
                {
                    request["sent_at"] = serde_json::Value::String(at);
                }
                (
                    serde_json::json!({ "op": "send_cart_to_kitchen", "teller_id": teller_id, "request": request }),
                    Idem::Yes(&[]),
                )
            }
            "bump_kitchen" | "unbump_kitchen" => {
                let cmd: kds::BumpCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                let op = if item.op_type == "bump_kitchen" {
                    "bump_kitchen_item"
                } else {
                    "unbump_kitchen_item"
                };
                let mut env =
                    serde_json::json!({ "op": op, "teller_id": teller_id, "item_id": cmd.item_id });
                if let Some(d) = &cmd.dish {
                    env["dish"] = serde_json::json!(d);
                }
                (env, Idem::Yes(&[]))
            }
            // ── Floor ops ─────────────────────────────────────────────────────
            // Parked orders are NOT here: they are this terminal's own drafts,
            // so they never reach the outbox. What remains is the genuinely
            // shared state -- swaps, the transfer queue, and clearing a bussed
            // table. A request that finds the floor already as it asked is a
            // 200; a 409 is a coded refusal (TABLE_HELD, TABLE_DIRTY,
            // TRANSFER_CANCELLED…): the move did not happen, and the person who
            // asked for it is told in the stuck list rather than left with a
            // till showing a floor the server never had.
            "swap_tables" => {
                let mut cmd: held::SwapCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                // A swap queued before the request carried its id: the outbox
                // row's own (`swap:<uuid>`) is that id (SYNC-2).
                if let (Some(obj), Some(id)) = (
                    cmd.request.as_object_mut(),
                    item.id
                        .strip_prefix("swap:")
                        .filter(|s| uuid::Uuid::parse_str(s).is_ok()),
                ) {
                    obj.entry("id").or_insert_with(|| serde_json::json!(id));
                }
                // Not idempotent-on-409: a refused move (TABLE_DIRTY, TABLE_HELD)
                // is something a person asked for and must be TOLD failed —
                // acking it left the till showing a move that never happened.
                (
                    serde_json::json!({ "op": "swap_tables", "teller_id": teller_id, "request": cmd.request }),
                    Idem::No,
                )
            }
            "create_table_transfer" => {
                let cmd: held::CreateTransferCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "create_table_transfer", "teller_id": teller_id, "request": cmd.request }),
                    Idem::Yes(conflict_acks("create_table_transfer")),
                )
            }
            "cancel_table_transfer" => {
                let cmd: held::TransferOpCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "cancel_table_transfer", "teller_id": teller_id, "transfer_id": cmd.transfer_id }),
                    Idem::Yes(&[]),
                )
            }
            "fulfill_table_transfer" => {
                let cmd: held::TransferOpCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "fulfill_table_transfer", "teller_id": teller_id, "transfer_id": cmd.transfer_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            "clear_table" => {
                let cmd: held::TableStateCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "clear_table", "teller_id": teller_id, "table_id": cmd.table_id, "request": with_act_id(cmd.request, &item.id) }),
                    Idem::Yes(&[]),
                )
            }
            // The occupancy half of a device-local hold. The ORDER never goes
            // anywhere; only "this table is taken" does, so the dashboard's
            // floor and every other till see the room as it is. Holding our own
            // table again is a 200; a 409 is another till's hold, a booking, a
            // seated ticket or plates still on it: refused, so it is stuck.
            "hold_table" => {
                let mut cmd: held::TableStateCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_json(&mut cmd.request, &["seated_at"], delta);
                (
                    serde_json::json!({ "op": "hold_table", "teller_id": teller_id, "table_id": cmd.table_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            // "Staying longer". Never refused for state: the last word stands,
            // and a party that has left is left alone.
            stay::OP => {
                let mut cmd: held::TableStateCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_json(&mut cmd.request, &["set_at"], delta);
                (
                    serde_json::json!({ "op": "set_table_stay", "teller_id": teller_id, "table_id": cmd.table_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            "release_table" => {
                let cmd: held::TableStateCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "release_table", "teller_id": teller_id, "table_id": cmd.table_id, "request": with_act_id(cmd.request, &item.id) }),
                    Idem::Yes(&[]),
                )
            }
            clash::ARRIVED_OP => {
                let mut cmd: bookings::SeatBookingCommand =
                    match serde_json::from_str(&item.payload) {
                        Ok(c) => c,
                        Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                    };
                rebase_json(&mut cmd.request, &["arrived_at"], delta);
                (
                    serde_json::json!({ "op": "booking_arrived", "teller_id": teller_id, "booking_id": cmd.booking_id, "request": cmd.request }),
                    Idem::Yes(&[]),
                )
            }
            "seat_booking" => {
                let mut cmd: bookings::SeatBookingCommand =
                    match serde_json::from_str(&item.payload) {
                        Ok(c) => c,
                        Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                    };
                rebase_json(&mut cmd.request, &["seated_at"], delta);
                (
                    // `occurred_at` (additive): "they've left" is said of whoever
                    // was there then, not of a party that sat since.
                    serde_json::json!({ "op": "seat_booking", "teller_id": teller_id, "booking_id": cmd.booking_id, "request": cmd.request, "occurred_at": occurred_at(&item.event_at, delta) }),
                    Idem::Yes(&[]),
                )
            }
            "unseat_booking" => {
                let cmd: bookings::UnseatBookingCommand = match serde_json::from_str(&item.payload)
                {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    // `occurred_at`: a party seated again since stays seated.
                    serde_json::json!({ "op": "unseat_booking", "teller_id": teller_id, "booking_id": cmd.booking_id, "request": cmd.request, "occurred_at": occurred_at(&item.event_at, delta) }),
                    Idem::Yes(&[]),
                )
            }
            "no_show_booking" => {
                let cmd: bookings::NoShowBookingCommand = match serde_json::from_str(&item.payload)
                {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    serde_json::json!({ "op": "no_show_booking", "teller_id": teller_id, "booking_id": cmd.booking_id }),
                    Idem::Yes(&[]),
                )
            }
            // A LAN mirror-relay backup: the payload IS the `/sync/replay` envelope
            // (verbatim from the originating device, with the ORIGINAL teller_id), so
            // it posts as-is and dedups server-side against the originator's own copy.
            // ── The order flow: one tap ───────────────────────────────────────
            // The server stores it and folds; it never refuses a tap for
            // state, so a 409/404 here is an answer, not a stuck row.
            order_flow::OP => {
                let cmd: order_flow::TapCommand = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                (
                    order_flow::replay_envelope(&cmd, &teller_id, delta),
                    Idem::Yes(&[]),
                )
            }
            // The record of a dead money op thrown away here (CORE-W2-3).
            "record_discard" => {
                let mut cmd: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_json(&mut cmd["request"], &["discarded_at"], delta);
                let mut env = serde_json::json!({ "op": "record_discard", "teller_id": teller_id,
                    "branch_id": cmd["branch_id"], "request": cmd["request"] });
                if !cmd["approval"].is_null() {
                    env["approval"] = cmd["approval"].clone();
                }
                (env, Idem::Yes(&[]))
            }
            // The till's own "Open drawer" button: who, when, which till.
            "drawer_opened" => {
                let mut cmd: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(c) => c,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                rebase_json(&mut cmd["request"], &["opened_at"], delta);
                (
                    serde_json::json!({ "op": "drawer_opened", "teller_id": teller_id,
                        "till_id": cmd["till_id"], "device_id": cmd["device_id"], "request": cmd["request"] }),
                    Idem::Yes(&[]),
                )
            }
            "lan_mirror" => {
                let envelope: serde_json::Value = match serde_json::from_str(&item.payload) {
                    Ok(v) => v,
                    Err(e) => return Err(SendOutcome::Dead(format!("payload: {e}"))),
                };
                let idem = mirror_idem(&envelope);
                (envelope, idem)
            }
            other => return Err(SendOutcome::Dead(format!("unknown op_type {other}"))),
        };
        // Every op that carries an approval names the till that rang it, where
        // the server reads it, so a LAN peer relaying it keeps the approval
        // that till took (MadarRust review round 3, R3-S3; T1b, R4-S1). Sales,
        // wastes, spot views and cash movements already name it; these did
        // not. A bill's void is queued as `void_ticket` (its envelope's op is
        // `void_open_ticket`).
        let device = || {
            item.device_id
                .clone()
                .unwrap_or_else(|| self.lan_device_id())
        };
        if matches!(
            item.op_type.as_str(),
            "void_order"
                | "settle_open_ticket"
                | "void_ticket"
                | "void_ticket_line"
                | "record_discard"
        ) && envelope
            .get("device_id")
            .is_none_or(serde_json::Value::is_null)
        {
            envelope["device_id"] = serde_json::json!(device());
        }
        if matches!(item.op_type.as_str(), "refund_order" | "record_staff_drink")
            && envelope["request"]
                .get("device_id")
                .is_none_or(serde_json::Value::is_null)
            && envelope["request"].is_object()
        {
            envelope["request"]["device_id"] = serde_json::json!(device());
        }
        Ok((envelope, idem))
    }

    /// The server's id for a bill this device fired (`open_ticket` ack), else the
    /// id as given: a bill fired elsewhere carries the server's id, or (a peer's
    /// LAN-only bill) the peer's client key, which the server resolves.
    pub(crate) fn server_ticket_id(&self, ticket_id: &str) -> String {
        self.store
            .id_map_get("open_ticket", ticket_id)
            .ok()
            .flatten()
            .unwrap_or_else(|| ticket_id.to_string())
    }

    /// The bill an answered op (this device's, or a peer's backed up here)
    /// worked on: `(op, the server's id of the bill)`. A peer's fire is where
    /// this device learns that id, as it does from its own.
    fn bill_worked_on(
        &self,
        item: &store::OutboxItem,
        answer: Option<&serde_json::Value>,
    ) -> Option<(String, String)> {
        let op = discard_op_of(&item.op_type, &item.payload);
        let payload: serde_json::Value = match op.as_str() {
            "open_ticket" | "fire_open_ticket" | "ticket_add_round" | "add_ticket_round"
            | "void_ticket_line" | "settle_open_ticket" | "void_ticket" | "void_open_ticket" => {
                serde_json::from_str(&item.payload).ok()?
            }
            _ => return None,
        };
        if op == "fire_open_ticket" {
            let theirs = payload["request"]["idempotency_key"].as_str()?;
            let id = answer?["id"].as_str()?;
            let _ = self.store.id_map_put("open_ticket", theirs, id);
            return Some((op, id.to_string()));
        }
        let id = self.server_ticket_id(payload["ticket_id"].as_str()?);
        Some((op, id))
    }

    /// The id a bill's payment or void (`act`) already waits under here, else
    /// the one given. Queued under this device's id and tried again from the
    /// floor under the server's, it is still the one act.
    fn queued_bill_id(&self, ticket_id: &str, act: &str) -> Result<String, CoreError> {
        let ids = [
            self.store.id_map_client("open_ticket", ticket_id)?,
            Some(self.server_ticket_id(ticket_id)),
        ];
        for id in ids.into_iter().flatten() {
            if self.store.live_seq_of(&format!("{id}:{act}"))?.is_some() {
                return Ok(id);
            }
        }
        Ok(ticket_id.to_string())
    }

    /// Send one op; `body_out` receives the backend's JSON answer when there was
    /// one (the entity the op created or changed — folded into the ledger on ack),
    /// `seq_out` the feed horizon that includes it, and `refusal_out` a replay
    /// refusal as the server sent it (status and body), for its wording.
    async fn send_outbox_item_body(
        &self,
        item: &store::OutboxItem,
        body_out: &mut Option<serde_json::Value>,
        seq_out: &mut Option<i64>,
        refusal_out: &mut Option<(u16, String)>,
    ) -> SendOutcome {
        // A bump on a round the kitchen only has by LAN must not reach the
        // server first: replay answers a bump of a line it does not have with
        // a clean 204 (so a queued bump never wedges the drain), which reads
        // as an ack, and the bump would be lost. It waits for the round, a
        // pull that brings it lets it go (`release_waiting_bumps`), and a
        // round that never comes gives it up visibly (`hold_bump_for_round`).
        if matches!(item.op_type.as_str(), "bump_kitchen" | "unbump_kitchen") {
            if let Some(round) = self.bump_waits_for_its_round(item) {
                return self.hold_bump_for_round(item, &round);
            }
            let _ = self
                .store
                .kv_delete(&format!("{HELD_FOR_ROUND}{}", item.id));
        }
        // Dawam punches and pings go to their own `/staff/*` endpoint. A 409
        // is the server already holding it only for a resend after a lost
        // answer, or an uncoded check-out / any ping (`conflict_means_held`),
        // or a queued check-in meeting "already checked in"; a coded refusal
        // (a closed month…) is a refusal.
        if item.op_type.starts_with(dawam::OP_PREFIX) {
            // A punch is a claim about one person: it only ever goes under
            // their own token, so it waits for them to sign in again.
            let me = self.current_session().map(|s| s.user_id);
            if item.user_id.is_some() && item.user_id != me {
                return SendOutcome::Throttled("waits for its own person to sign in".into());
            }
            return match self.dawam_send(item).await {
                Ok(v) => {
                    *body_out = Some(v);
                    SendOutcome::Acked(None)
                }
                // Location before the notice was accepted on this phone (AT-5):
                // the punch is kept for when it is, never dropped.
                Err(CoreError::Forbidden { resource, action })
                    if resource == dawam::PRIVACY_NOT_ACCEPTED =>
                {
                    SendOutcome::Held(action)
                }
                // Held, or a refusal (`dawam_refusal`, in dawam.rs): a
                // first try refused with 409 is a refusal, never a silent
                // "done" (E2E clocking C2); the punch the person waits on is
                // said in the server's words, one sent later from the queue in
                // the phone's language (the toast says it, S-036).
                Err(e) => self.dawam_refusal(item, e),
            };
        }
        // A customer edit (this device's, or a peer's backup) goes only to a
        // server that says it takes one: an older one refuses the op with a
        // 400, which would dead-letter it (review U1, B1). Kept, uncounted.
        let customer_edit = customer_sync::is_edit(&item.op_type, &item.payload);
        if customer_edit && !self.server_takes(customer_sync::EDIT_OP) {
            return SendOutcome::Held("waits for the server to take customer edits".into());
        }
        let (mut envelope, idem) = match self.replay_envelope(item) {
            Ok(e) => e,
            Err(outcome) => return outcome,
        };
        // The server keeps the last tap it is SENT, not the last one made: a tap
        // that waited here goes as the dish stands now, or it would undo the
        // newer one of another screen. Not where that one was on another dish.
        if matches!(
            envelope["op"].as_str(),
            Some("bump_kitchen_item" | "unbump_kitchen_item")
        ) {
            let newer = envelope["item_id"]
                .as_str()
                .and_then(|line| self.tap_elsewhere(line));
            let dish = kds::TapDish::said(&envelope);
            let newer = newer.filter(|(_, d)| self.one_tapped_dish(d, &dish));
            if let Some((bumped, _)) = newer {
                envelope["op"] = if bumped {
                    "bump_kitchen_item"
                } else {
                    "unbump_kitchen_item"
                }
                .into();
            }
        }

        let credential = self.device_credential();
        let with: Vec<(&str, &str)> = credential
            .as_deref()
            .map(|c| vec![(net::header::DEVICE_TOKEN, c)])
            .unwrap_or_default();
        match self
            .api
            .post_json_seq_raw_with("/sync/replay", &envelope, &with)
            .await
        {
            Ok((body, sync_seq)) => {
                *seq_out = sync_seq;
                // Bump/unbump reply 204 No Content. An EMPTY body is the real
                // backend's ack; a NON-empty 200 for these is a captive-portal stub
                // → keep queued. (Checked before the JSON-object guard below, which
                // reads an empty body as portal-suspicious — correct for the JSON
                // ops, wrong for these 204s.)
                if matches!(item.op_type.as_str(), "bump_kitchen" | "unbump_kitchen") {
                    return if body.trim().is_empty() {
                        SendOutcome::Acked(None)
                    } else {
                        SendOutcome::Offline
                    };
                }
                // A LAN mirror wraps any op (a 204 bump or a JSON-object fire/settle);
                // an empty body OR a real JSON object is the backend's ack. A non-empty
                // non-object (HTML portal) keeps the backup queued.
                if item.op_type == "lan_mirror" {
                    if body.trim().is_empty() {
                        return SendOutcome::Acked(None);
                    }
                    return match replay_backend_object(&body) {
                        Some(v) => {
                            // A customer backup's answer says what the server
                            // kept (`customer_sync::acked`).
                            *body_out = Some(v);
                            SendOutcome::Acked(None)
                        }
                        None => SendOutcome::Offline,
                    };
                }
                // Captive-portal / transparent-proxy defense. Our backend ALWAYS
                // answers /sync/replay with a JSON object (the op's result). A 200
                // carrying a Wi-Fi login page (HTML), a redirect stub, or an empty
                // body is NOT our backend — acking it would SILENTLY DROP a queued
                // sale. Treat any non-JSON-object 200 as a connectivity blip so the
                // op stays queued and reschedules (no retry budget burned).
                let json = match replay_backend_object(&body) {
                    Some(v) => v,
                    None => return SendOutcome::Offline,
                };
                *body_out = Some(json.clone());
                let obj = &json;
                match item.op_type.as_str() {
                    // Cache the server's authoritative shift so the device reflects
                    // server-derived fields (opening_cash_was_edited, etc.). A 2xx
                    // object we can't decode as a Shift still means the open LANDED
                    // (replay is idempotent) — count it, don't loop forever.
                    "open_till" | "open_shift" => {
                        // The ledger row is folded from the body in the ack's
                        // transaction (`ledger::fold`), keeping a queued close.
                        match serde_json::from_value::<till::TillRecord>(obj.clone()) {
                            Ok(server) if !server.id.is_empty() => {
                                SendOutcome::Acked(Some(server.id))
                            }
                            _ => SendOutcome::Acked(None),
                        }
                    }
                    // The close's per-method lines, as the server recorded them —
                    // `close_till` shows these once the queued close has landed.
                    "close_till" | "close_shift" => {
                        if let Ok(resp) = serde_json::from_value::<
                            madar_api::models::CloseTillResponse,
                        >(obj.clone())
                        {
                            let id = resp.till.id.to_string();
                            if let Ok(raw) = serde_json::to_string(&resp) {
                                let _ = self.store.kv_put(&till::close_result_key(&id), &raw);
                            }
                        }
                        SendOutcome::Acked(None)
                    }
                    // The money path. `OrderFull` flattens the order, so a real
                    // create response carries the order `id` at the TOP level. A
                    // JSON-object 200 WITHOUT a top-level `id` isn't a successful
                    // create (a proxy/portal stub) — keep it queued rather than ack
                    // a phantom sale. (Also finally captures the server order id,
                    // which the old `order.id` lookup never found post-flatten.)
                    "create_order" => match obj.get("id").and_then(|x| x.as_str()) {
                        Some(id) => {
                            // Bridge the client-minted order id → the server id so a
                            // later lookup (e.g. void-by-client-id) can resolve it.
                            // (The id_map row was never populated before — latent.)
                            let _ = self.store.id_map_put("order", &item.id, id);
                            // Advance this shift's synced base to the number the
                            // server actually assigned, so the NEXT ring-up predicts
                            // the right `#N` online too (where the order leaves the
                            // queue the instant it acks).
                            if let (Some(sid), Some(n)) = (
                                item.till_id.as_deref(),
                                obj.get("order_number").and_then(|v| v.as_i64()),
                            ) {
                                checkout::bump_order_base(&self.store, sid, n);
                            }
                            self.note_loyalty_refusal(&item.id, obj);
                            // Its staff drinks adopt the server's comp — or, from
                            // a server that predates them, fall back to the
                            // record-only op.
                            self.staff_drinks_acked(item, obj);
                            SendOutcome::Acked(Some(id.to_string()))
                        }
                        None => SendOutcome::Offline,
                    },
                    // Ticket ops return their view/order, which carries a top-level
                    // `id`. A JSON-object 200 WITHOUT one is a portal/proxy stub —
                    // keep it queued rather than ack a phantom fire/settle.
                    "open_ticket" | "ticket_add_round" | "settle_open_ticket" | "void_ticket" => {
                        match obj.get("id").and_then(|x| x.as_str()) {
                            Some(id) => {
                                // A SETTLE hands back the paid order it just
                                // materialised. Record it: the settle call itself
                                // answers only "is this still queued", and by the
                                // time it returns the ticket has left the board —
                                // so without this nothing knows which order the
                                // money became, and a receipt cannot be printed
                                // after settling.
                                // A FIRE is answered with the bill under the
                                // SERVER's id (the device's id is only its
                                // idempotency key): remember it, so a round, a
                                // void or a settle queued against the bill
                                // before the fire landed names the real one.
                                if item.op_type == "open_ticket" {
                                    let _ = self.store.id_map_put("open_ticket", &item.id, id);
                                    self.rekey_ticket_customer(&item.id, id, *seq_out);
                                }
                                if item.op_type == "settle_open_ticket" {
                                    let _ = self.store.id_map_put("order", &item.id, id);
                                    self.note_loyalty_refusal(&item.id, obj);
                                    if let Some(ticket) = item.entity_id.as_deref() {
                                        self.reconcile_settled_customer(ticket, obj);
                                    }
                                }
                                SendOutcome::Acked(Some(id.to_string()))
                            }
                            None => SendOutcome::Offline,
                        }
                    }
                    // The server has the choice: from its horizon on, the
                    // bill's row in the feed decides who it is for.
                    "set_ticket_customer" => {
                        self.note_ticket_customer_sent(&item.payload, *seq_out);
                        SendOutcome::Acked(None)
                    }
                    "swap_tables" => {
                        self.note_moved_bills(item);
                        SendOutcome::Acked(None)
                    }
                    "seat_booking" => {
                        self.note_seated_booking(item, obj);
                        SendOutcome::Acked(None)
                    }
                    "unseat_booking" => {
                        self.note_unseated_booking(item, obj);
                        SendOutcome::Acked(None)
                    }
                    // The units the tap moved, as the server folded them: put
                    // into the rows the strip reads, so nothing flips back
                    // between this ack and the pull it sets off.
                    order_flow::OP => {
                        if let Ok(branch) = self.session_branch_id() {
                            order_flow::fold_tap_answer(&self.store, &branch, obj);
                        }
                        SendOutcome::Acked(None)
                    }
                    _ => SendOutcome::Acked(None),
                }
            }
            // A pay-out whose expense-advance tag is refused is still a
            // pay-out (D10): sent again at once without the tag.
            Err((e, raw)) => match self.drop_refused_advance_tag(item, &e) {
                Some(untagged) => {
                    self.resend_untagged(&untagged, body_out, seq_out, refusal_out)
                        .await
                }
                None => {
                    let code = raw
                        .as_ref()
                        .and_then(|(_, text)| net::extract_error_code(text));
                    if customer_edit {
                        if let Some(why) = customer_edit_waits(
                            code.as_deref(),
                            raw.as_ref().map(|(_, t)| t.as_str()),
                        ) {
                            // Waiting for its customer to reach the server: for a
                            // while, then shown as stuck with its reason (and the
                            // usual discard), never forever and unseen.
                            let for_customer = code.as_deref() == Some("CUSTOMER_NOT_YET");
                            let may_wait = !for_customer
                                || self
                                    .store
                                    .with_conn(|c| customer_sync::may_wait(c, &item.id, now_ms()))
                                    .unwrap_or(true);
                            return if may_wait {
                                SendOutcome::Held(why)
                            } else {
                                SendOutcome::Dead(i18n::tr(
                                    &self.current_locale(),
                                    "customers.err_never_reached",
                                ))
                            };
                        }
                    }
                    *refusal_out = raw;
                    classify_send(e, idem, code.as_deref())
                }
            },
        }
    }

    /// The pay-out again, its refused tag dropped (D10). Anything but an ack
    /// leaves it queued as usual: the payload already carries no tag. A
    /// refusal of the plain pay-out is kept for its wording, like any other.
    async fn resend_untagged(
        &self,
        item: &store::OutboxItem,
        body_out: &mut Option<serde_json::Value>,
        seq_out: &mut Option<i64>,
        refusal_out: &mut Option<(u16, String)>,
    ) -> SendOutcome {
        let (envelope, idem) = match self.replay_envelope(item) {
            Ok(e) => e,
            Err(outcome) => return outcome,
        };
        let credential = self.device_credential();
        let with: Vec<(&str, &str)> = credential
            .as_deref()
            .map(|c| vec![(net::header::DEVICE_TOKEN, c)])
            .unwrap_or_default();
        match self
            .api
            .post_json_seq_raw_with("/sync/replay", &envelope, &with)
            .await
        {
            Ok((body, sync_seq)) => {
                *seq_out = sync_seq;
                if item.op_type == "lan_mirror" && body.trim().is_empty() {
                    return SendOutcome::Acked(None);
                }
                match replay_backend_object(&body) {
                    Some(v) => {
                        *body_out = Some(v);
                        SendOutcome::Acked(None)
                    }
                    None => SendOutcome::Offline,
                }
            }
            Err((e, raw)) => {
                let code = raw
                    .as_ref()
                    .and_then(|(_, text)| net::extract_error_code(text));
                *refusal_out = raw;
                classify_send(e, idem, code.as_deref())
            }
        }
    }

    /// Milliseconds to add to a queued timestamp to re-base it from the skew the
    /// device had at enqueue to the fresh skew we hold now (correct-at-sync),
    /// corrected for the wall clock having been CHANGED in between (see
    /// [`rebase_delta`]).
    fn rebase_delta_ms(&self, item: &store::OutboxItem) -> i64 {
        let now_skew_ms = self
            .clock_skew_secs
            .load(std::sync::atomic::Ordering::Relaxed)
            .saturating_mul(1000);
        rebase_delta(now_skew_ms, item, now_ms(), dawam::boot_ms())
    }

    /// True if two timestamps fall on DIFFERENT branch-local calendar days — used
    /// to stop a clock-skew re-base from moving an order's created_at off the day
    /// its (already-printed) order_ref encodes.
    fn crosses_branch_day(&self, a: &Option<Option<String>>, b: &Option<Option<String>>) -> bool {
        let tz = timefmt::branch_tz(&self.store);
        let day = |f: &Option<Option<String>>| {
            f.as_ref()
                .and_then(|o| o.as_deref())
                .and_then(time_compat::api_instant)
                .map(|dt| madar_time::business_date_of(tz, dt))
        };
        match (day(a), day(b)) {
            (Some(da), Some(db)) => da != db,
            _ => false,
        }
    }

    /// Wall-clock time CORRECTED by the last-known server skew. Queued ops must be
    /// stamped with this (not raw `Utc::now()`) so a till whose clock is wrong
    /// doesn't future-date its writes — the backend's `reject_if_future` would
    /// 400 a future-stamped open_till/order and dead-letter the whole chain.
    /// Mirrors Flutter's `TimeUtils.now = DateTime.now() + offset`; the drain's
    /// `rebase_delta_ms` then only corrects for CHANGES in the skew between
    /// enqueue and send. The stamped offset is recorded per row in
    /// `clock_offset_ms` (via `outbox_meta`), keeping the two halves consistent.
    /// [`Self::corrected_now`] in epoch milliseconds — the clock the LAN relay
    /// stamps catch-up frames with, so two synced devices agree even when one
    /// of their own clocks does not.
    pub(crate) fn corrected_now_ms(&self) -> i64 {
        self.corrected_now().unix_millis()
    }

    /// A branch peer's catch-up frame was this far out of step with ours. One
    /// of the two clocks is wrong, and the person is told: the frame is still
    /// handled (see `lan::handle_sync`), but a device silently drifting out of
    /// step with the rest of the branch is exactly what nobody could see.
    pub(crate) fn note_peer_skew(&self, device_id: &str, skew_ms: i64) {
        crate::obs::capture_bg_warning(
            "lan.peer_clock_skew",
            format!(
                "peer {device_id} catch-up stamp is {}m out of step",
                skew_ms / 60_000
            ),
        );
        self.store.emit_changes([crate::changes::SYNC]);
    }

    fn corrected_now(&self) -> madar_time::OffsetDateTime {
        // `saturating_mul` + the ±48h skew clamp (net.rs) keep this from overflowing
        // even if a bogus `Date` header or a corrupt persisted skew slipped through.
        let skew_ms = self
            .clock_skew_secs
            .load(std::sync::atomic::Ordering::Relaxed)
            .saturating_mul(1000);
        madar_time::OffsetDateTime::now_utc() + madar_time::Duration::milliseconds(skew_ms)
    }

    /// Clear a SPURIOUS auth-park by ASKING, rather than by guessing from `exp`.
    ///
    /// This used to un-park whenever the cached token had not expired, on the
    /// theory that an unexpired token could only have been refused by something
    /// standing in front of our backend. That theory is wrong in every case where
    /// a live token is revoked rather than lapsed — a rotated signing secret, a
    /// deactivated user, a suspended org — and it produced a loop nobody could get
    /// out of: un-park, drain, 401, re-park, forever, with the banner suppressed on
    /// the same "not expired yet" reasoning. The teller's only way out was to WAIT
    /// for the token to expire.
    ///
    /// One authenticated request settles it. If the backend accepts the bearer, the
    /// park really was spurious and the queue resumes; if it refuses, the park was
    /// right and stays. A transport failure decides nothing and leaves it parked,
    /// which costs nothing — a parked queue drains no differently from an offline
    /// one, and the banner is online-gated anyway.
    ///
    /// Only ever reached while parked, so it adds no request to a healthy till.
    async fn unpark_if_token_accepted(&self) {
        use std::sync::atomic::Ordering::Relaxed;
        if !self.auth_paused.load(Relaxed) || !self.api.has_bearer() {
            return;
        }
        // A staff token cannot read `/auth/permissions`; its proof is a
        // refresh, which this phone's device token either earns or is refused.
        if self.api.is_staff() {
            let stale = self.api.bearer();
            if self.api.refresh_staff(stale.as_deref()).await.is_ok() {
                self.keep_staff_token();
                self.unpark_outbox();
            }
            return;
        }
        let asked_with = self.api.bearer();
        match madar_api::apis::auth_api::get_my_permissions(&self.api.config()).await {
            Ok(_) => self.unpark_outbox(),
            // The person, not just the session, is gone (P1).
            Err(e) => {
                if let Some(code) = net::account_ended_code(&net::map_api_error(e)) {
                    self.account_ended(code, asked_with.as_deref());
                }
            }
        }
    }

    /// The server refused this till's own bearer because a manager REMOVED or
    /// TURNED OFF the signed-in person's account (401 `ACCOUNT_REMOVED` /
    /// `ACCOUNT_INACTIVE`, P1). Asking them for their PIN again (the reauth
    /// sheet, and a queue parked behind it) could never work, and each try
    /// counted toward the tablet's wrong-PIN wait. Instead:
    ///
    /// - they are signed out at once, as `logout` does (carts parked under
    ///   them, the outbox kept whole, their open drawer left as device state);
    /// - they leave this device's offline list, so they cannot sign in here
    ///   again even before the next list is fetched;
    /// - the sign-in screen says who and why (`signed_out_notice`);
    /// - the outbox is NOT parked: it holds silently with nobody signed in and
    ///   drains under the next person's online sign-in, every op keeping its
    ///   own author (the server books and flags a removed author's work).
    ///
    /// Only when the REFUSED token (`sent_with`, the bearer the request went
    /// out with — not whatever is installed by the time the answer lands,
    /// review N1) is the signed-in person's own. A borrowed token whose owner
    /// was removed is dropped like any refused borrowed token and the person
    /// signed in now stays; its owner leaves the offline list (review N3).
    /// Returns whether it signed someone out.
    pub(crate) fn account_ended(&self, code: &str, sent_with: Option<&str>) -> bool {
        use std::sync::atomic::Ordering::Relaxed;
        let Some(sub) = sent_with.and_then(jwt_sub) else {
            return false;
        };
        let Some(session) = self.current_session() else {
            return false;
        };
        if sub != session.user_id {
            // Someone else's token (borrowed, or one still in flight across a
            // sign-in): the server just said THEIR account is gone, so they
            // leave the list; the person signed in now stays.
            session::forget_person(&self.store, &sub);
            return false;
        }
        if self.borrowed_token.load(Relaxed) {
            return false;
        }
        self.sign_out_removed(&session, code);
        true
    }

    /// Sign `session`'s person out because the server said a manager removed
    /// or turned off their account: the words, the offline list, the sign-out,
    /// and no park (see [`Self::account_ended`]).
    fn sign_out_removed(&self, session: &session::SessionSnapshot, code: &str) {
        use std::sync::atomic::Ordering::Relaxed;
        let key = if code == net::ACCOUNT_INACTIVE {
            "login.account_inactive"
        } else {
            "login.account_removed"
        };
        let words =
            i18n::tr(&self.current_locale(), key).replace("{name}", session.display_name.trim());
        let _ = self.store.kv_put(K_SIGNED_OUT_NOTICE, &words);
        session::forget_person(&self.store, &session.user_id);
        let _ = self.logout(false);
        self.auth_paused.store(false, Relaxed);
        self.push_diag(
            "warn",
            format!("signed out: {code} for {}", session.user_id),
        );
        // The shell re-reads the session on a till change and lands on sign-in;
        // the sync chrome re-reads the outbox.
        self.store
            .emit_changes([changes::TILLS, changes::OUTBOX, changes::SYNC]);
    }

    /// Drop a BORROWED (foreign) bearer + its persisted token and require this teller
    /// to relogin under their OWN account: clears the borrow flag, nulls the bearer,
    /// and sets `auth_paused`, which is on its own what raises the reauth banner
    /// (a same-teller online relogin clears it).
    fn invalidate_borrowed_token(&self) {
        use std::sync::atomic::Ordering::Relaxed;
        self.borrowed_token.store(false, Relaxed);
        self.api.set_bearer(None);
        self.auth_paused.store(true, Relaxed);
        let updated = {
            let mut g = self.session.write().unwrap_or_else(|e| e.into_inner());
            if let Some(s) = g.as_mut() {
                s.token = None;
            }
            g.clone()
        };
        if let Some(s) = updated {
            let _ = self.store.blob_put(session::K_SESSION_BLOB, &s.to_blob());
        }
    }
}

/// What a single send attempt resolved to (drives the outbox state machine).
enum SendOutcome {
    /// Applied (or idempotently already-applied); carries the server id if known.
    Acked(Option<String>),
    /// Permanent rejection — dead-letter, surface in the stuck list.
    Dead(String),
    /// 403 — the server refused it for a permission. Dead-lettered like any
    /// other permanent rejection, but marked with the capability so the till
    /// can offer it under "needs a manager" and re-send it with an approval.
    Refused(String),
    /// 401 — park the whole queue until the next successful login.
    AuthExpired,
    /// 401 `ACCOUNT_REMOVED` / `ACCOUNT_INACTIVE` — the signed-in person is
    /// gone (P1): sign them out, keep the op for the next person.
    AccountEnded(&'static str),
    /// Connectivity blip — reschedule without burning retry budget; stop the pass.
    Offline,
    /// Retryable server/transport error — counted exponential backoff.
    Retry(String),
    /// 429: the server is pacing this client. Nothing is wrong with the op, so
    /// it never burns retry budget (a long offline backlog replays past the
    /// limiter's burst — found by the 1000-sale integration run, where every op
    /// past the burst dead-lettered); the pass stops and resumes shortly.
    Throttled(String),
    /// Waits for something the person does on this phone (a Dawam punch made
    /// before the location notice was accepted there). Not a failure: kept,
    /// uncounted, and tried again after [`K_HELD_RETRY_MS`] or as soon as the
    /// person acts (accepting the notice clears the wait and drains). The
    /// pass goes on with everyone else's work.
    Held(String),
}

/// Idempotency profile of an endpoint, deciding how 409/404 are read.
pub(crate) enum Idem {
    /// Not idempotent for our purposes: 409/404 are genuine rejections → dead.
    No,
    /// Idempotent on its own key: the server answers a replayed duplicate with
    /// a 200. So a 409 is a REFUSAL — the op did not apply — unless it carries
    /// one of these codes, each of which the server sends only when this exact
    /// op is already on record ([`conflict_acks`]). An uncoded 409 (an older
    /// server, or a refusal nobody coded) stays stuck with the server's reason:
    /// when unsure, never ack.
    ///
    /// This used to ack EVERY 409, and most of them were refusals: a refund of
    /// a sale refunded elsewhere, a fire under a booking the sweep had rolled
    /// to no-show, a hold on a table another till held. The op was deleted as
    /// if it had applied, and nobody at the till was told.
    ///
    /// A 404 is never an ack either: something the op needed is not on the
    /// server, so the op never applied. Treating it as an ack destroyed the
    /// work — most sharply for a `lan_mirror` backup, which exists to survive
    /// exactly the failure that produces the 404, and for a `close_till` whose
    /// till the server has not seen, which left the drawer open server-side
    /// forever with nothing queued to close it.
    Yes(&'static [&'static str]),
    /// Void of a sale: a 404 means the sale never synced → dead. A 409 is a
    /// refusal too: the server answers an already-voided sale with a 200 (it
    /// has never had a 409 for that), and its one 409 is "money was already
    /// refunded against this sale" (`ORDER_REFUNDED`), which acking dropped.
    Void,
}

/// The `/sync/replay` 409 codes that mean "this exact op is already on the
/// server" (MadarRust `sync::codes`, `tickets::handlers::codes`).
pub(crate) mod conflict_code {
    /// A second copy of the op (a retry racing its LAN peer's backup) lost on
    /// the op's own key: the first copy landed.
    pub const REPLAY_ALREADY_APPLIED: &str = "REPLAY_ALREADY_APPLIED";
    /// A line void whose line was taken off before the bill was paid.
    pub const LINE_ALREADY_VOIDED: &str = "LINE_ALREADY_VOIDED";
    /// A line void on a bill that was voided whole: no line of it is owed for.
    pub const TICKET_VOIDED: &str = "TICKET_VOIDED";
}

/// A table given back or cleared names itself by its outbox row
/// (`table-release:<table>:<uuid>`): the server does it once, so a copy sent
/// after a lost answer leaves the next party alone.
fn with_act_id(mut request: serde_json::Value, outbox_id: &str) -> serde_json::Value {
    let id = outbox_id.rsplit(':').next().unwrap_or_default();
    if let (Some(obj), Ok(id)) = (request.as_object_mut(), uuid::Uuid::parse_str(id)) {
        obj.insert("id".into(), serde_json::json!(id));
    }
    request
}

/// The 409 codes an op (by its `/sync/replay` name) may read as applied. Every
/// other 409 is a refusal. Proved op by op against the server's handlers:
///
/// * `fire_open_ticket`, `create_table_transfer`: a duplicate is a 200; only a
///   copy that raced the first on its key is a 409, coded as landed. Every
///   other 409 is a refusal (a booking no longer active, a table race, …).
/// * `add_ticket_round`: the same (review round 2): a round replayed again is
///   a 200; the copy that raced its first on the round key is a 409 coded as
///   landed; a round on a settled or voided bill is a refusal.
/// * `void_ticket_line`: a line already off an OPEN bill is a 200; on a paid
///   bill the code says whether this void took it off first, and on a voided
///   bill the line is owed for anyway.
/// * everything else idempotent (`close_till`, `cash_movement`,
///   `refund_order`, `spot_report_view`, `void_open_ticket`, the customer
///   ops, staff drinks, bumps, holds, clears, releases, transfers, seats and
///   no-shows): a replay of the same op is a 200 — or nothing there can 409 —
///   so no 409 is ever this op already applied.
pub(crate) fn conflict_acks(replay_op: &str) -> &'static [&'static str] {
    use conflict_code::*;
    match replay_op {
        "fire_open_ticket" | "create_table_transfer" | "add_ticket_round" => {
            &[REPLAY_ALREADY_APPLIED]
        }
        "void_ticket_line" => &[LINE_ALREADY_VOIDED, TICKET_VOIDED],
        _ => &[],
    }
}

/// How a 409/404 is read for a LAN peer's backup: by the op it carries, under
/// the same rule as that op's own row. A backup is no less real work: when
/// its originator never comes back, it is the only copy.
fn mirror_idem(envelope: &serde_json::Value) -> Idem {
    match envelope
        .get("op")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
    {
        "void_order" => Idem::Void,
        // Ops whose own row is `Idem::No`: every 409 is a refusal.
        "open_till"
        | "open_shift"
        | "create_order"
        | "settle_open_ticket"
        | "swap_tables"
        | "record_waste"
        | "award_loyalty_points" => Idem::No,
        op => Idem::Yes(conflict_acks(op)),
    }
}

/// Captive-portal / transparent-proxy guard for a `/sync/replay` 200. Our backend
/// always answers with a JSON OBJECT (the op's result). A 200 carrying a Wi-Fi
/// login page (HTML), a redirect stub, an empty body, or a bare JSON array/scalar
/// is NOT our backend — return `None` so the caller keeps the op queued instead
/// of acking (and silently dropping) a real sale. Returns the parsed object only
/// when the body is genuinely our backend's shape.
fn replay_backend_object(body: &str) -> Option<serde_json::Value> {
    serde_json::from_str::<serde_json::Value>(body)
        .ok()
        .filter(serde_json::Value::is_object)
}

/// Classify a `CoreError` from a send into a `SendOutcome` per the endpoint's
/// idempotency profile. `code` is the `code` of the server's error body, when
/// it sent one: the only thing that can make a 409 an ack.
/// The server's refusals of a replayed op that no approval lifts: who did it
/// was not signed in on this till, or it is for a branch the bearer cannot
/// reach (MadarRust `sync::handlers`, the replay author rule).
pub(crate) const NO_APPROVAL_LIFTS: &[&str] = &["REPLAY_AUTHOR_UNVERIFIED", "REPLAY_WRONG_BRANCH"];

/// A customer edit the server did not take YET, never a refusal: it is kept,
/// uncounted, and sent again later (`SendOutcome::Held`).
/// - `CUSTOMER_NOT_YET`: the customer's create (another till's, heard over the
///   LAN) has not landed (review U1, S2).
/// - An "unknown variant" 400: a server older than the op, or rolled back to
///   one, after this till last heard it takes edits (B1).
pub(crate) fn customer_edit_waits(code: Option<&str>, body: Option<&str>) -> Option<String> {
    if code == Some("CUSTOMER_NOT_YET") {
        return Some("waits for the customer to reach the server".into());
    }
    let body = body?;
    (body.contains("unknown variant") && body.contains(customer_sync::EDIT_OP))
        .then(|| "waits for the server to take customer edits".into())
}

pub(crate) fn classify_send(err: CoreError, idem: Idem, code: Option<&str>) -> SendOutcome {
    match err {
        CoreError::Offline { .. } => SendOutcome::Offline,
        ref e @ CoreError::Unauthenticated { .. } => match net::account_ended_code(e) {
            Some(code) => SendOutcome::AccountEnded(code),
            None => SendOutcome::AuthExpired,
        },
        // 5xx / timeouts / undecodable 2xx — retry with backoff.
        CoreError::Transient { detail } | CoreError::Internal { detail } => {
            SendOutcome::Retry(detail)
        }
        // Permanent validation/permission — retrying can't help.
        CoreError::Validation { detail, .. } => SendOutcome::Dead(detail),
        // Refusals no manager's PIN can lift (the replay author rule): the
        // op is plainly dead, in the stuck list with its words, never filed
        // under "needs a manager" to loop on approvals (review round 1, S2).
        CoreError::Forbidden { action: detail, .. }
            if code.is_some_and(|c| NO_APPROVAL_LIFTS.contains(&c)) =>
        {
            SendOutcome::Dead(detail)
        }
        CoreError::Forbidden { action: detail, .. } => SendOutcome::Refused(detail),
        CoreError::Server { status, detail, .. } => match (status, idem) {
            // The server already holds this exact op, and said so with a code.
            (409, Idem::Yes(acks)) if code.is_some_and(|c| acks.contains(&c)) => {
                SendOutcome::Acked(None)
            }
            // A 404 is never an ack: the op did not apply. Dead-lettering keeps
            // it — visible in the stuck list, retryable once whatever it
            // depended on has landed — instead of dropping it silently.
            (404, Idem::Yes(_)) => SendOutcome::Dead(format!(
                "the server does not have what this needs yet — {detail}"
            )),
            // void 404 = the order never landed → don't silently swallow the void.
            (404, Idem::Void) => SendOutcome::Dead(format!("order not found on server — {detail}")),
            (429, _) => SendOutcome::Throttled(detail),
            _ => SendOutcome::Dead(detail),
        },
    }
}

/// Map the host's friendlier void-reason key to the backend's accepted enum
/// (`customer_request` | `wrong_order` | `quality_issue` | `other`). Backend keys
/// pass through unchanged, and anything unrecognized falls back to `other` (always
/// accepted) so a void never dead-letters on a reason-vocabulary mismatch — which
/// would silently keep a refunded sale as revenue.
fn map_void_reason(reason: &str) -> madar_api::models::VoidReason {
    use madar_api::models::VoidReason as R;
    match reason {
        "customer" | "customer_request" => R::CustomerRequest,
        "mistake" | "wrong_order" => R::WrongOrder,
        "quality" | "quality_issue" => R::QualityIssue,
        _ => R::Other,
    }
}

/// The note a void or refund carries to the server. The backend refuses reason
/// `other` without a note (400, so a queued op would dead-letter and the money
/// would stay wrong). A host key the vocabulary does not know maps to `other`
/// and keeps its own wording as the note when the teller wrote none; a literal
/// `other` with no note is refused here, while the teller is still at the till.
pub(crate) fn note_for_reason(
    raw: &str,
    mapped_is_other: bool,
    note: Option<String>,
) -> Result<Option<String>, CoreError> {
    let note = note.map(|n| n.trim().to_string()).filter(|n| !n.is_empty());
    if !mapped_is_other || note.is_some() {
        return Ok(note);
    }
    let raw = raw.trim();
    if raw.is_empty() || raw == "other" {
        return Err(CoreError::Validation {
            field: "note".into(),
            detail: "say why: a note is required when the reason is other".into(),
        });
    }
    Ok(Some(raw.to_string()))
}

/// Host key to the drawer's movement vocabulary.
///
/// An unknown key falls to the sign's plain reading — a positive amount is
/// money in, a negative is money out — because a movement recorded under a
/// kind nobody recognises is worse than one recorded under none: the report
/// would have to guess, and a drawer that guesses is a drawer that is wrong.
pub(crate) fn map_cash_kind(kind: &str) -> madar_api::models::CashMovementKind {
    use madar_api::models::CashMovementKind as K;
    match kind {
        "pay_in" | "in" => K::PayIn,
        "pay_out" | "out" => K::PayOut,
        "safe_drop" | "drop" => K::SafeDrop,
        "correction" => K::Correction,
        _ => K::PayIn,
    }
}

/// A pay-out type word to the wire enum (`crate::pay_out`); `None` for a word
/// the wire does not know, so a bad word is never sent.
pub(crate) fn map_payout_type(word: &str) -> Option<madar_api::models::PayoutType> {
    use madar_api::models::PayoutType as P;
    match word.trim() {
        "expense" => Some(P::Expense),
        "stock_purchase" => Some(P::StockPurchase),
        "owner_withdrawal" => Some(P::OwnerWithdrawal),
        "staff_payment" => Some(P::StaffPayment),
        "bank_deposit" => Some(P::BankDeposit),
        _ => None,
    }
}

/// Host reason key to the backend's refund vocabulary.
///
/// Separate from `map_void_reason` because the two events have different
/// reasons and always will: nobody voids a bill for being "overcharged" — the
/// bill was right and the money was not — and nobody refunds one as a
/// duplicate ring-up. Folding them into one list is how a refund ends up filed
/// under a void's heading, which is the reporting failure this whole feature
/// exists to fix. An unmapped key falls to `Other` rather than 400-ing and
/// dead-lettering money the customer has already been handed.
fn map_refund_reason(reason: &str) -> madar_api::models::RefundReason {
    use madar_api::models::RefundReason as R;
    match reason {
        "customer" | "customer_request" => R::CustomerRequest,
        "wrong_order" | "mistake" => R::WrongOrder,
        "quality" | "quality_issue" => R::QualityIssue,
        "overcharged" => R::Overcharged,
        "late" | "late_or_undelivered" => R::LateOrUndelivered,
        "goodwill" => R::Goodwill,
        _ => R::Other,
    }
}

/// Range-check a minor-unit cash amount for the (now 64-bit) wire, REJECTING a
/// value outside the 32-bit range an older till reads, rather than silently
/// wrapping it to a negative (a corrupt amount that would mis-reconcile the
/// drawer). Amounts this large are never real cash, so a validation error is
/// the right surface. The figure stays wide.
fn cash_i32(v: i64, field: &str) -> Result<i64, CoreError> {
    i32::try_from(v)
        .map(i64::from)
        .map_err(|_| CoreError::Validation {
            field: field.into(),
            detail: "amount is out of range".into(),
        })
}

/// kv key for a legacy fill of the branch's loyalty programme (`branch_reads`:
/// only for a feed without `branch_settings.loyalty`).
pub(crate) const K_LOYALTY_SETTINGS: &str = "cache:loyalty_settings";

/// kv key for the branch's last-known base prep time, in minutes. Cached
/// because every delivery card dates its promise from it, and the settings
/// call that carries it is online-only.
pub(crate) const K_DELIVERY_PREP_MINUTES: &str = "cache:delivery_prep_minutes";

/// A bill priced by the till under `policy`, for work the server has not
/// priced yet (a fire or round still queued). The server's row replaces it on
/// the next pull; until then the bill, the Charge sheet and the drawer read a
/// real total instead of a bare subtotal.
pub(crate) fn locally_priced_bill(
    subtotal: i64,
    policy: &crate::tax::TaxPolicy,
    discount_type: Option<&str>,
    discount_value: Option<f64>,
) -> tickets::TicketBillView {
    use rust_decimal::prelude::ToPrimitive;
    let unpriced = tickets::TicketBillView {
        subtotal_minor: subtotal,
        discount_minor: 0,
        service_charge_minor: 0,
        tax_minor: 0,
        total_minor: subtotal,
        tax_rate: policy.tax_rate.to_f64().unwrap_or(0.0),
        service_charge_rate: policy.service_charge_rate.to_f64().unwrap_or(0.0),
        tax_inclusive: policy.tax_inclusive,
        service_charge_taxable: policy.service_charge_taxable,
        service_charge_waived_minor: 0,
    };
    tickets::reprice_with(&unpriced, subtotal, discount_type, discount_value, false)
}

/// Synthesize an offline-overlay `TicketView` for a still-queued fire so the
/// bill shows at once, before it syncs: status `"queued"`, its items as round 1
/// (named from the catalogue), and a bill priced under the session's dine-in
/// policy with the waiter's discount. A bill with no lines used to show the
/// subtotal of items it did not list, so the next round was numbered round 1
/// too, and a discount picked at Charge could not re-price it.
pub(crate) fn queued_ticket_view(
    cmd: &tickets::FireTicketCommand,
    event_at: &str,
    // The waiter who fired it — the server round-trip will confirm the same
    // name once the queued fire syncs.
    waiter_name: Option<String>,
    names: &std::collections::HashMap<String, String>,
    option_prices: &std::collections::HashMap<String, i64>,
    policy: Option<&crate::tax::TaxPolicy>,
) -> tickets::TicketView {
    let lines: Vec<tickets::TicketLineView> = cmd
        .request
        .items
        .iter()
        .map(|it| {
            let menu_item_id = it.menu_item_id.flatten().map(|u| u.to_string());
            tickets::TicketLineView {
                id: String::new(),
                name: menu_item_id
                    .as_ref()
                    .and_then(|m| names.get(m).cloned())
                    .unwrap_or_else(|| "Item".into()),
                menu_item_id,
                qty: it.quantity,
                size_label: it.size_label.clone().flatten(),
                modifiers: Vec::new(),
                line_total_minor: checkout::wire_line_total(it, option_prices),
                voided: false,
                round_number: 1,
                round_fired_at: event_at.to_string(),
                is_combo: it.combo.as_ref().is_some_and(Option::is_some),
                note: checkout::note_text(it.notes.clone().flatten().as_deref()),
            }
        })
        .collect();
    let subtotal_minor: i64 = lines.iter().map(|l| l.line_total_minor).sum();
    let bill = policy.map(|p| {
        locally_priced_bill(
            subtotal_minor,
            p,
            cmd.request.discount_type.clone().flatten().as_deref(),
            cmd.request.discount_value.flatten(),
        )
    });
    tickets::TicketView {
        id: cmd.ticket_id.clone(),
        ticket_ref: None,
        table_id: cmd.request.table_id.flatten().map(|u| u.to_string()),
        status: "queued".into(),
        ready: false,
        customer_name: cmd.request.customer_name.clone().flatten(),
        customer_id: cmd.request.customer_id.flatten().map(|u| u.to_string()),
        waiter_name,
        // The server's copy names them by id once it lands (the till matches
        // by name meanwhile).
        waiter_id: None,
        guest_count: cmd.request.guest_count.flatten(),
        subtotal_minor,
        bill,
        order_id: None,
        opened_at: event_at.to_string(),
        queued_offline: true,
        lines,
    }
}

// ── outbox backoff (mirrors offline_queue.dart constants) ────────────────────
/// The most a screen that shows the server's answer waits for its send.
const K_SEND_SOON_WAIT: std::time::Duration = std::time::Duration::from_millis(2_500);
const K_MAX_RETRIES: i64 = 8;
/// ... and how long an op must have kept failing at the server (5xx, timeout)
/// before it dead-letters, whatever the count (owner, 2026-12-19): a server
/// outage or a slow deploy shorter than this never kills a sale.
const K_DEAD_AFTER_MS: i64 = 15 * 60 * 1000;

/// A server answer that refuses an op for good (review B1): a 4xx the server
/// judged, not one of the "try again" ones (timeout, throttling) and not an
/// auth answer (those park or wait for a manager). Nor a 404 (review round 2,
/// B1): it says the server lacks what the op needs YET (a peer's bill not
/// landed), never that the ticket will not exist.
fn refused_for_good(status: u16) -> bool {
    (400..500).contains(&status) && !matches!(status, 401 | 403 | 404 | 407 | 408 | 425 | 429)
}
const K_BASE_BACKOFF_MS: i64 = 2_000; // 2s
const K_MAX_BACKOFF_MS: i64 = 300_000; // 5min
const K_NETWORK_RETRY_MS: i64 = 15_000; // fixed reschedule for connectivity blips
/// How long an op held for the person (`SendOutcome::Held`) waits before the
/// next try when nothing clears it sooner.
const K_HELD_RETRY_MS: i64 = 300_000;
/// How long a bump waits online for its round to reach the server before it
/// gives up into the stuck list (`hold_bump_for_round`). A round normally
/// lands within a pull or two of the reconnect.
const K_ROUND_WAIT_MS: i64 = 10 * 60 * 1000;
/// kv marker of a bump held for its round: `<prefix><op id>` → first hold (ms).
const HELD_FOR_ROUND: &str = "outbox:held_for_round:";
/// How long a 429 holds the queue before the next pass (the server's bucket
/// refills a request every ~0.3 s, so a couple of seconds sends a few more).
const K_THROTTLE_RETRY_MS: i64 = 2_000;
// Consecutive UNCONFIRMED failed /health probes before we drop the online banner.
// A real outbox send failure flips offline immediately; this only gates the
// empty-backlog case so a lone resume/rotation blip can't flap the banner.
const K_OFFLINE_CONFIRM: u32 = 2;
const K_ACKED_RETENTION_MS: i64 = 48 * 60 * 60 * 1000; // keep acked rows 48h

/// Epoch milliseconds (matches the outbox's `next_attempt_at` / `synced_at`).
fn now_ms() -> i64 {
    madar_time::OffsetDateTime::now_utc().unix_millis()
}

/// Exponential backoff with jitter: BASE·2^(attempts-1), capped at MAX, plus a
/// deterministic per-item jitter (0–999ms, seeded by seq — no RNG dep) to avoid
/// a thundering herd when many items came due together.
fn compute_backoff_ms(attempts: i64, seq: i64) -> i64 {
    let shift = (attempts.clamp(1, 30) - 1) as u32;
    let exp = K_BASE_BACKOFF_MS.saturating_mul(1i64.checked_shl(shift).unwrap_or(i64::MAX));
    let capped = exp.min(K_MAX_BACKOFF_MS);
    let jitter = (seq.wrapping_mul(2_654_435_761)).rem_euclid(1000);
    (capped + jitter).min(K_MAX_BACKOFF_MS)
}

/// When a queued op was done, re-based to the fresh server skew like every
/// other queued stamp (the text as stored when there is nothing to move).
fn occurred_at(event_at: &str, delta_ms: i64) -> String {
    match delta_ms {
        0 => event_at.to_string(),
        d => time_compat::rebase_text(event_at, d).unwrap_or_else(|| event_at.to_string()),
    }
}

/// A wall-clock change smaller than this is noise, never corrected for.
const K_WALL_JUMP_NOISE_MS: i64 = 2_000;
/// How far past the moment it is sent a re-based op may still be stamped (the
/// skew is known to the second; the server allows five minutes).
const K_STAMP_SLACK_MS: i64 = 60_000;

/// The re-base for a queued op, sent when the wall clock reads `wall_now` and
/// the boot clock `boot_now` under the fresh skew `now_skew_ms` (SYNC-U1).
///
/// The skew part (`now − then`) assumes the device clock's ERROR stayed the
/// same between enqueue and send: right for a skew learned late, wrong when
/// the clock itself was changed meanwhile (set by hand offline, stepped by
/// the OS). The boot clock does not move with the wall clock, so `wall − boot`
/// moving is that change, and it is added:
/// - backwards (the clock had been AHEAD): always. A reboot can only read as
///   a forward move, and without this the op went out in the server's future
///   and was refused (dead).
/// - forwards (the clock had been BEHIND): only when smaller than the boot
///   clock's reading at enqueue, since a reboot reads as a forward move at
///   least that large. Otherwise today's rule (the op lands early, not lost).
///
/// Whatever the clocks did, the op is never stamped more than
/// [`K_STAMP_SLACK_MS`] after the moment it is sent: it happened before.
/// Rows from older builds carry no clocks: the skew part and that cap only.
pub(crate) fn rebase_delta(
    now_skew_ms: i64,
    item: &store::OutboxItem,
    wall_now: i64,
    boot_now: i64,
) -> i64 {
    let skew = match item.clock_offset_ms {
        Some(then) => now_skew_ms.saturating_sub(then),
        None => 0,
    };
    let mut delta = skew.saturating_add(wall_jump_ms(item, wall_now, boot_now));
    let stamped = time_compat::api_instant(&item.event_at).map(|t| t.unix_millis());
    if let Some(at) = stamped {
        let sent = wall_now.saturating_add(now_skew_ms);
        if at.saturating_add(delta) > sent.saturating_add(K_STAMP_SLACK_MS) {
            delta = sent.saturating_sub(at);
        }
    }
    delta
}

/// How far the wall clock was moved between `item`'s enqueue and now, when
/// that can be told from a reboot (see [`rebase_delta`]); 0 otherwise.
fn wall_jump_ms(item: &store::OutboxItem, wall_now: i64, boot_now: i64) -> i64 {
    let (Some(wall_then), Some(boot_then)) = (item.enq_wall_ms, item.enq_boot_ms) else {
        return 0;
    };
    if boot_now < boot_then {
        return 0; // rebooted since: the two clocks share no origin
    }
    let jump = wall_now
        .saturating_sub(boot_now)
        .saturating_sub(wall_then.saturating_sub(boot_then));
    if jump.abs() < K_WALL_JUMP_NOISE_MS {
        0
    } else if jump < 0 || jump < boot_then {
        jump
    } else {
        0
    }
}

/// Re-base a double-`Option` timestamp (the generated `Option<Option<String>>`,
/// a date-time). The text is read and written back as chrono's serde did
/// whatever the delta, as the typed field was; text that does not read as an
/// instant is left as it is.
fn rebase_dopt(field: &mut Option<Option<String>>, delta_ms: i64) {
    if let Some(Some(text)) = field.as_mut().map(|o| o.as_mut()) {
        if let Some(moved) = time_compat::rebase_text(text, delta_ms) {
            *text = moved;
        }
    }
}

/// [`rebase_dopt`] for a request queued as plain JSON: the stamps named by
/// `keys`, where it has them.
fn rebase_json(request: &mut serde_json::Value, keys: &[&str], delta_ms: i64) {
    if delta_ms == 0 {
        return;
    }
    for key in keys {
        let moved = request
            .get(*key)
            .and_then(|v| v.as_str())
            .and_then(|text| time_compat::rebase_text(text, delta_ms));
        if let Some(moved) = moved {
            request[*key] = moved.into();
        }
    }
}

// ── JWT expiry (a LOCAL hint, never a trust boundary) ─────────────────────────
// The client reads the cached token's `exp` only to decide whether the reauth
// banner is warranted and whether a 401-park is spurious. The signature is NEVER
// verified here — the server stays the sole authority; a forged/garbage token at
// worst keeps the banner up (conservative). This is why no jsonwebtoken/base64
// dependency is pulled: we decode just the middle (payload) segment by hand.

/// Minimal dependency-free base64url decoder (RFC 4648 §5, padding optional) for
/// the JWT payload segment. `None` on any invalid character.
fn base64url_decode(s: &str) -> Option<Vec<u8>> {
    fn sextet(c: u8) -> Option<u8> {
        match c {
            b'A'..=b'Z' => Some(c - b'A'),
            b'a'..=b'z' => Some(c - b'a' + 26),
            b'0'..=b'9' => Some(c - b'0' + 52),
            b'-' => Some(62),
            b'_' => Some(63),
            _ => None,
        }
    }
    let s = s.trim_end_matches('=');
    let mut out = Vec::with_capacity(s.len() * 3 / 4);
    let mut buf: u32 = 0;
    let mut bits: u32 = 0;
    for &c in s.as_bytes() {
        buf = (buf << 6) | sextet(c)? as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
        }
    }
    Some(out)
}

/// The decoded JWT payload (middle segment) as JSON, or `None` if not a
/// well-formed three-segment token. No signature check (see above).
fn jwt_payload(token: &str) -> Option<serde_json::Value> {
    let payload = token.split('.').nth(1)?;
    let json = base64url_decode(payload)?;
    serde_json::from_slice(&json).ok()
}

/// The `exp` (epoch seconds) of a JWT, or `None` if absent/non-numeric/malformed.
fn jwt_exp_secs(token: &str) -> Option<i64> {
    jwt_payload(token)?.get("exp").and_then(|e| e.as_i64())
}

/// The `sub` (subject = the user/teller id this token was minted for), or `None`.
/// Used to confirm a cached token is owned by the teller now unlocking offline.
fn jwt_sub(token: &str) -> Option<String> {
    jwt_payload(token)?
        .get("sub")
        .and_then(|s| s.as_str())
        .map(str::to_string)
}

/// Whether `token`'s `exp` is at/past `now_secs`. Treats an unreadable token as
/// expired (conservative — a token we can't parse can't be trusted to still work).
fn token_is_expired(token: &str, now_secs: i64) -> bool {
    match jwt_exp_secs(token) {
        Some(exp) => now_secs >= exp,
        None => true,
    }
}

// ── shift + routing (sync reads) ─────────────────────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// The screen to show — decided ENTIRELY from core state (no host params; the
    /// device binding lives in the core store now). Resolution order: device-setup
    /// (unbound or mid-reconfigure) → login → kitchen-role device → the KDS for its
    /// configured station → waiter → tickets (no shift) → teller open/closed shift.
    pub fn app_route(&self) -> AppRoute {
        let cfg = device::load(&self.store);
        if !cfg.configured() {
            return AppRoute::DeviceSetup;
        }
        let guard = self.session.read().unwrap_or_else(|e| e.into_inner());
        let session = match guard.as_ref() {
            Some(s) => s,
            None => return AppRoute::Login,
        };
        // The POS is never a kitchen screen: kitchens run Madar Kitchen
        // (apps/kitchen). A kitchen-role sign-in stays on setup, where the host
        // says so (KitchenAccountScreen).
        if session.work_kind() == "kitchen" {
            return AppRoute::DeviceSetup;
        }
        // Waiters take orders and fire tickets but hold NO shift — route them to the
        // waiter screen BEFORE the open-shift gate (which they could never satisfy).
        if session.work_kind() == "waiter" {
            return AppRoute::WaiterTickets;
        }
        drop(guard);
        // An open till counts only if it is THIS teller's own on this device (a
        // stale till from a previous teller must not route them past setup) —
        // the same one answer the lock and the app's screens read.
        if self.own_open_till().is_some() {
            AppRoute::Order
        } else {
            AppRoute::OpenTill
        }
    }

    /// Tear down the device's realtime subscription, if any. Idempotent — safe to
    /// call on sign-out, branch switch, or before re-subscribing with new topics.
    pub fn unsubscribe_realtime(&self) {
        let mut slot = self.realtime.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(h) = slot.take() {
            h.stop();
        }
    }

    /// Whether a realtime subscription is currently held (the supervisor task is
    /// alive — not a statement about live connectivity, which the listener reports).
    pub fn is_realtime_subscribed(&self) -> bool {
        self.realtime
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
    }

    // ── device binding (branch / till / station / printer) ────────────────────
    // All persisted in the core store; the host reads `device_config()` to render
    // device-setup / Settings and calls the setters. No host-side device state.

    /// The device's current binding (for device-setup / Settings + screen chrome).
    /// The receipt footer reads as it prints: on Free both lines, locked.
    pub fn device_config(&self) -> device::DeviceConfigView {
        let mut config = device::load(&self.store);
        // As the dashboard names it now, not as it was at set-up.
        if let Some(branch) = &config.branch_id {
            config.branch_name = self.branch_name_local(branch);
        }
        device::DeviceConfigView::of(config, self.receipt_footer_locked())
    }

    /// The plan prints the receipt footer ("Powered by madar" and the get-Madar
    /// line under it) whatever the device chose: Free. Local; no network.
    pub fn receipt_footer_locked(&self) -> bool {
        !EDITION && self.current_plan() == madar_plan::Plan::Free
    }

    /// Bind the device to a branch (device setup). Clears the reconfigure flag.
    /// Another branch or shop than the one bound is a fresh install, as
    /// Reconfigure is; the same one keeps everything, its unsent work too.
    pub fn set_device_branch(
        &self,
        branch_id: String,
        branch_name: Option<String>,
    ) -> Result<(), CoreError> {
        if self
            .bound_branch()
            .is_some_and(|b| !b.eq_ignore_ascii_case(&branch_id))
        {
            self.leave_branch()?;
        }
        device::update(&self.store, |c| {
            c.branch_id = Some(branch_id);
            c.branch_name = branch_name;
            c.reconfiguring = false;
        })?;
        Ok(())
    }

    /// Bind the device's kitchen station (a KDS device). `None` clears it.
    pub fn set_device_station(&self, station_id: Option<String>) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.station_id = station_id.filter(|s| !s.is_empty())
        })?;
        Ok(())
    }

    /// Set the device's receipt/chit printer (host:port + brand `"epson"`/`"star"`).
    /// `None` host clears it.
    pub fn set_device_printer(
        &self,
        host: Option<String>,
        port: Option<u16>,
        brand: Option<String>,
    ) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.printer_host = host.filter(|s| !s.is_empty());
            c.printer_port = port;
            c.printer_brand = brand.filter(|s| !s.is_empty());
        })?;
        Ok(())
    }

    /// Pick the printer transport — `"bluetooth"` (Classic SPP), `"usb"` or
    /// anything else (defaults to `"lan"`, raw-TCP). Only the active transport's binding is used
    /// at print time; the other's address is kept so switching back is lossless.
    pub fn set_device_printer_transport(&self, kind: String) -> Result<(), CoreError> {
        let kind = match kind.as_str() {
            "bluetooth" => "bluetooth",
            "usb" => "usb",
            _ => "lan",
        };
        device::update(&self.store, |c| {
            c.printer_transport = Some(kind.to_string());
        })?;
        Ok(())
    }

    /// Bind the paired Bluetooth printer (MAC + cached display name). `None`
    /// address clears the binding. The CORE stores it but never opens the socket
    /// — the Flutter transport connects; this is just the single source of truth.
    pub fn set_device_printer_bt(
        &self,
        address: Option<String>,
        name: Option<String>,
    ) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.printer_bt_address = address.filter(|s| !s.is_empty());
            c.printer_bt_name = name.filter(|s| !s.is_empty());
        })?;
        Ok(())
    }

    /// Bind the USB printer (a `madar_usbprint::PrinterId` string + cached
    /// display name). Empty or `None` clears. The core stores it; the host
    /// opens the device.
    pub fn set_device_printer_usb(
        &self,
        id: Option<String>,
        name: Option<String>,
    ) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.printer_usb_id = id.filter(|s| !s.is_empty());
            c.printer_usb_name = name.filter(|s| !s.is_empty());
        })?;
        Ok(())
    }

    /// The serial speed of a USB-serial printer. Only the usual thermal-head
    /// speeds are kept; anything else (or `None`) clears it to the default.
    pub fn set_device_printer_usb_baud(&self, baud: Option<u32>) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.printer_usb_baud =
                baud.filter(|b| matches!(b, 9600 | 19200 | 38400 | 57600 | 115200));
        })?;
        Ok(())
    }

    /// Pin the receipt raster width in dots (the Settings paper-size toggle):
    /// 384 for a 58 mm roll, 576 for 80 mm. `None` clears the override so the
    /// width falls back to the transport default (Bluetooth → 384, LAN → 576).
    pub fn set_device_printer_paper(&self, dots: Option<u32>) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.printer_paper_dots = dots.filter(|&d| d >= 64);
        })?;
        Ok(())
    }

    /// The camera the loyalty scanner opens on (Settings): `"front"` or
    /// `"back"`. Anything else, `None` included, clears it back to the
    /// default, the back camera.
    pub fn set_device_scan_camera(&self, facing: Option<String>) -> Result<(), CoreError> {
        device::update(&self.store, |c| {
            c.scan_camera = facing.filter(|f| f == "front" || f == "back");
        })?;
        Ok(())
    }

    /// Print the "Powered by madar" stub at the foot of receipts (Settings ›
    /// Printer); on by default. The preview follows the same setting.
    pub fn set_device_receipt_stub(&self, enabled: bool) -> Result<(), CoreError> {
        device::update(&self.store, |c| c.hide_receipt_stub = !enabled)?;
        Ok(())
    }

    /// Under the stub, print the tagline, QR and web address (Settings ›
    /// Printer, a sub-toggle of the stub's); on by default.
    pub fn set_device_receipt_get_madar(&self, enabled: bool) -> Result<(), CoreError> {
        device::update(&self.store, |c| c.hide_receipt_get_madar = !enabled)?;
        Ok(())
    }

    /// Wipe the device binding entirely (factory reset of the device config).
    pub fn clear_device(&self) -> Result<(), CoreError> {
        device::save(&self.store, &device::DeviceConfig::default())
    }
}

// ── realtime bus (one SSE per device) ─────────────────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Open (or REPLACE) the device's ONE realtime subscription for `branch_id`,
    /// asking only for `topics` the device's role/mode needs (e.g. `["delivery"]`
    /// on a till, `["kitchen"]` on a KDS, `["tickets","kitchen"]` on a waiter
    /// device). Any prior subscription is torn down first — never two connections.
    /// Events flow to `listener` until `unsubscribe_realtime`; the supervisor
    /// reconnects on drops (jittered backoff) and resumes from `Last-Event-ID`. A
    /// 401 stops it (re-subscribe after the next login). Must run on the tokio
    /// runtime so the supervisor task can spawn.
    pub async fn subscribe_realtime(
        &self,
        branch_id: String,
        topics: Vec<String>,
        listener: Box<dyn realtime::EventListener>,
    ) {
        // A plan with no realtime holds no stream: poll instead.
        if self.stream_less_plan() {
            self.go_without_stream();
            return;
        }
        // Share the listener (Arc) so the LAN relay bridge forwards to the SAME sink
        // as the cloud SSE — a cross-LAN event and its cloud twin both land here and
        // dedup via the host's snapshot-reload.
        let listener: Arc<dyn realtime::EventListener> = Arc::new(scheduler::SyncNudgeListener {
            inner: Arc::from(listener),
            core: self.me.clone(),
            connected: self.realtime_connected.clone(),
        });
        *self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = Some(listener.clone());
        let client = self.api.realtime_client();
        let handle = realtime::spawn_supervisor(client, branch_id, topics, listener, None);
        let mut slot = self.realtime.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(old) = slot.take() {
            old.stop();
        }
        *slot = Some(handle);
    }

    /// Start the device's ONE session-level realtime subscription — the unified entry
    /// the hosts call once after login (and on connectivity-regain). The CORE owns all
    /// the policy: it derives the topics from the plan and the signed-in role ([`realtime::topics_for_role`]; none on Free: no stream, the core polls),
    /// opens/replaces the single SSE, and wires an [`AlertingListener`] so every event
    /// (cloud OR LAN) both refreshes the host's board (via `listener`) AND raises a
    /// deduped, localized alert through `player` (ping + notification + haptic). The
    /// host's `player` is pure platform primitive — no decision logic. Idempotent in
    /// effect (replaces any prior subscription). Errs only if not signed in.
    pub async fn start_realtime(
        &self,
        listener: Box<dyn realtime::EventListener>,
        player: Box<dyn realtime::RealtimePlayer>,
    ) -> Result<(), CoreError> {
        // Idempotent WHILE A SUPERVISOR IS ALIVE: it auto-reconnects, so a
        // re-call (connectivity-regain, a screen re-appearing) is a no-op. But a
        // 401/403 makes the supervisor RETURN, and its handle stayed in the slot
        // — so the guard kept answering "already running" and the device never
        // saw another realtime event for the rest of the session, however many
        // times it signed back in. A spent handle is cleared here so the
        // re-subscribe actually re-subscribes.
        {
            let mut slot = self.realtime.lock().unwrap_or_else(|e| e.into_inner());
            match slot.as_ref() {
                Some(h) if h.is_finished() => {
                    *slot = None;
                }
                Some(_) => return Ok(()),
                None => {}
            }
        }
        let session = self
            .current_session()
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "sign in before starting realtime".into(),
            })?;
        let branch_id = session
            .branch_id
            .clone()
            .ok_or_else(|| CoreError::Validation {
                field: "branch".into(),
                detail: "no branch bound".into(),
            })?;
        let kind = self.work_kind();
        let plan = self.current_plan();
        let topics = self.realtime_topics_now();
        // Installed even when no stream opens: the listener chain is what an
        // upgrade mid-session starts the stream with (`reconcile_realtime`).
        let alerting = self.install_unified_listener(Arc::from(listener), Arc::from(player), &kind);
        self.note_realtime_plan(plan);
        if topics.is_empty() {
            // The plan holds no stream (Free): none is opened, and the server
            // would refuse it (403 `plan_no_realtime`). The device pulls instead.
            self.go_without_stream();
            return Ok(());
        }
        self.open_stream(branch_id, topics, alerting);
        Ok(())
    }

    /// Open the cloud stream for `topics` and make it THE subscription (any
    /// previous one is stopped first: never two connections).
    pub(crate) fn open_stream(
        &self,
        branch_id: String,
        topics: Vec<String>,
        listener: Arc<dyn realtime::EventListener>,
    ) {
        let client = self.api.realtime_client();
        // Cloud-only events (online orders, bookings) get re-published on the LAN
        // by every device that heard them, under one deterministic id, so a
        // peer with no internet still hears each once. See `LanCloudRelay`.
        let relay: Arc<dyn realtime::CloudRelay> = Arc::new(LanCloudRelay {
            lan: self.lan.clone(),
            branch_id: branch_id.clone(),
            store: self.store.clone(),
            device_id: self.lan_device_id(),
            skew: self.clock_skew_secs.clone(),
        });
        let handle = realtime::spawn_supervisor(client, branch_id, topics, listener, Some(relay));
        let mut slot = self.realtime.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(old) = slot.take() {
            old.stop();
        }
        *slot = Some(handle);
    }
}

/// The outermost link of the listener chain: `loyalty.*` events (tap to
/// identify) are the core's own and go no further; everything else passes
/// through untouched.
struct TapListener {
    inner: Arc<dyn realtime::EventListener>,
    core: std::sync::Weak<MadarCore>,
}

impl realtime::EventListener for TapListener {
    fn on_event(&self, event: realtime::RealtimeEvent) {
        if let Some(core) = self.core.upgrade() {
            if core.on_loyalty_event(&event.event_type, &event.data) {
                return;
            }
        }
        self.inner.on_event(event);
    }

    fn on_connection_changed(&self, connected: bool) {
        self.inner.on_connection_changed(connected);
    }
}

impl MadarCore {
    /// Build and install the ONE listener chain every realtime event goes through
    /// (cloud SSE, LAN relay, catch-up): the pull nudge, then the alert policy,
    /// then the host.
    pub(crate) fn install_unified_listener(
        &self,
        host: Arc<dyn realtime::EventListener>,
        player: Arc<dyn realtime::RealtimePlayer>,
        role: &str,
    ) -> Arc<dyn realtime::EventListener> {
        // The alerting wrapper is the unified listener → the LAN bridge alerts too.
        let alerting: Arc<dyn realtime::EventListener> = Arc::new(realtime::AlertingListener::new(
            host,
            player,
            self.locale.clone(),
            role.to_string(),
            self.branch_timezone(),
            self.alert_memory.clone(),
            self.lan_device_id(),
            self.clock_skew_secs.clone(),
        ));
        // Every event (cloud or LAN) also nudges a changefeed pull, and the
        // connection edge drives the core's fallback poll.
        let alerting: Arc<dyn realtime::EventListener> = Arc::new(scheduler::SyncNudgeListener {
            inner: alerting,
            core: self.me.clone(),
            connected: self.realtime_connected.clone(),
        });
        // Outermost: a tap is for this till's question and nothing else. It is
        // not a reason to pull, to alert, or to reach the host's board, so the
        // chain stops there for `loyalty.*` events.
        let alerting: Arc<dyn realtime::EventListener> = Arc::new(TapListener {
            inner: alerting,
            core: self.me.clone(),
        });
        *self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = Some(alerting.clone());
        alerting
    }

    /// Simulation hook: install the listener chain without opening a stream.
    #[doc(hidden)]
    pub fn sim_install_listener(
        &self,
        host: Arc<dyn realtime::EventListener>,
        player: Arc<dyn realtime::RealtimePlayer>,
    ) {
        let role = self.work_kind();
        self.install_unified_listener(host, player, &role);
    }

    /// Simulation hook: one SSE frame as the stream supervisor dispatches it
    /// (the listener chain, and the LAN re-publish of a cloud-only event).
    #[doc(hidden)]
    pub async fn sim_sse_frame(&self, event_id: &str, event: realtime::RealtimeEvent) {
        let listener = self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        if let Some(l) = listener {
            l.on_event(event.clone());
        }
        if realtime::is_cloud_only(&event.event_type) {
            if let Ok(branch) = self.session_branch_id() {
                // Its LAN copy, as `LanCloudRelay::relay` sends it.
                let event = realtime::RealtimeEvent {
                    data: lan_sync::lan_event_data(&event.event_type, &event.data),
                    ..event
                };
                let at = madar_time::OffsetDateTime::now_utc().unix_millis();
                let msg_id = format!("cloud:{branch}:{event_id}");
                log_cloud_relay(
                    &self.store,
                    &branch,
                    &self.lan_device_id(),
                    &msg_id,
                    &event,
                    at,
                );
                if let Some(relay) = self.lan_relay() {
                    relay
                        .publish_with_id(
                            msg_id,
                            &lan_topic_of(&event.event_type),
                            &event.event_type,
                            event.data,
                            None,
                            at,
                        )
                        .await;
                }
            }
        }
    }

    /// Simulation hook: the SSE connection edge.
    #[doc(hidden)]
    pub fn sim_sse_connection(&self, connected: bool) {
        let listener = self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        if let Some(l) = listener {
            l.on_connection_changed(connected);
        }
    }
}

// ── LAN offline relay (Phase E) ───────────────────────────────────────────────

/// The cloud→LAN bridge: a cloud-only event this device just heard over SSE is
/// re-published on the LAN as a DISPLAY event (no replay op — the write already
/// happened in the cloud). The `msg_id` is derived from the branch + the SSE
/// event id, so every till that relays the same event sends the same id and
/// the LAN dedup delivers it once per peer. No-op without a running relay.
struct LanCloudRelay {
    lan: Arc<Mutex<Option<Arc<lan::LanRelay>>>>,
    branch_id: String,
    store: Arc<store::Store>,
    device_id: String,
    /// The server skew the core corrects its clock by (review S13).
    skew: Arc<std::sync::atomic::AtomicI64>,
}

/// The LAN topic of a cloud event type.
fn lan_topic_of(event_type: &str) -> String {
    event_type
        .split('.')
        .next()
        .map(|t| if t == "booking" { "bookings" } else { t })
        .unwrap_or("orders")
        .to_string()
}

/// Log a cloud event this device re-publishes on the LAN (catch-up offers it to
/// a peer that joins later).
fn log_cloud_relay(
    store: &store::Store,
    branch: &str,
    device_id: &str,
    msg_id: &str,
    event: &realtime::RealtimeEvent,
    at: i64,
) {
    let entry = lan_sync::LogEntry {
        key: msg_id.to_string(),
        topic: lan_topic_of(&event.event_type),
        event_type: event.event_type.clone(),
        data: event.data.clone(),
        replay_op: None,
        origin: device_id.to_string(),
        sent_at_ms: at,
    };
    let _ = store.with_conn(|c| lan_sync::log_insert(c, branch, &entry, at));
}

impl realtime::CloudRelay for LanCloudRelay {
    fn relay(&self, _event_id: &str, event: &realtime::RealtimeEvent) {
        // Relayed, logged and offered as its LAN copy: a booking event leaves
        // without the guest's phone and notes (privacy step, 2026-12-28).
        let event = &realtime::RealtimeEvent {
            event_type: event.event_type.clone(),
            data: lan_sync::lan_event_data(&event.event_type, &event.data),
        };
        // Keyed by the event's content, never the SSE id: that id restarts at
        // 1 with every backend process (sweep CORE-W2-5).
        let msg_id = lan_sync::cloud_key(&self.branch_id, &event.event_type, &event.data);
        // The server-corrected clock, as every stamp a peer judges (review S13).
        let at = madar_time::OffsetDateTime::now_utc().unix_millis()
            + self
                .skew
                .load(std::sync::atomic::Ordering::Relaxed)
                .saturating_mul(1000);
        log_cloud_relay(
            &self.store,
            &self.branch_id,
            &self.device_id,
            &msg_id,
            event,
            at,
        );
        let relay = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone();
        let Some(relay) = relay else { return };
        let topic = lan_topic_of(&event.event_type);
        let event = event.clone();
        tokio::spawn(async move {
            relay
                .publish_with_id(msg_id, &topic, &event.event_type, event.data, None, at)
                .await;
        });
    }
}

/// The relay's inbound sink: forward a verified LAN event to the unified listener
/// (so the board refreshes just like a cloud event) and — for a write carrying a
/// replay op — MIRROR that op into the outbox so the write reaches the cloud even if
/// the originating device dies first. Shares the core's ONE `Store` (`Arc`, the SAME
/// connection — single-writer invariant preserved, no second WAL writer to contend),
/// plus a clone of the shared listener slot. Catch-up (`lan_sync.rs`) runs through
/// here too.
pub(crate) struct LanBridge {
    listener: Arc<Mutex<Option<Arc<dyn realtime::EventListener>>>>,
    store: Arc<store::Store>,
    branch_id: String,
    core: std::sync::Weak<MadarCore>,
}

impl LanBridge {
    /// Run a newly accepted LAN event's effects, once: the kitchen overlay, the
    /// listener (board refresh + alert), the mirror backup.
    fn effects(&self, e: &lan_sync::LogEntry) {
        // A fire whose ticket is no longer live anywhere (older than the feed's
        // window, synced, gone from the feed, withdrawn) is neither shown nor
        // announced (sweep CORE-W2-1, CORE-W2-6). Its mirror backup still runs.
        let mut announce = true;
        match e.event_type.as_str() {
            "kitchen.fired" => {
                let t = serde_json::from_str::<kds::KdsTicketView>(&e.data).ok();
                let now = lan::LanInbound::corrected_now_ms(self);
                if let Some(t) = t.filter(|t| {
                    // An order changed since is older news, and one called off
                    // is not to be made.
                    let live = lan_kds_note_send(&self.store, &self.branch_id, t, now)
                        && !lan_kds_called_off(&self.store).contains_key(&t.id)
                        && lan_copy_live(&self.store, &self.branch_id, t, now, None);
                    announce = live;
                    live
                }) {
                    let lines: Vec<String> = t.items.iter().map(|l| l.id.clone()).collect();
                    let board = |id: &str| self.core.upgrade()?.board_ticket(id);
                    let known = lan_kds_take_fire(&self.store, &self.branch_id, t, board, now);
                    // A tap on one of its lines that arrived before the fire.
                    for line in lines {
                        let tap: Option<(String, String)> = self
                            .store
                            .with_conn(|c| {
                                use rusqlite::OptionalExtension;
                                Ok(c.query_row(
                                    "SELECT event_type, data FROM lan_log WHERE key=?1",
                                    [format!("{}{line}", lan_sync::LINE_KEY)],
                                    |r| Ok((r.get(0)?, r.get(1)?)),
                                )
                                .optional()?)
                            })
                            .ok()
                            .flatten();
                        let Some((ev, data)) = tap else { continue };
                        let dish = tapped_dish_in(&data);
                        // On a dish the board had there: it carries that tap
                        // already, and moved it with its dish.
                        let counted = known.iter().any(|l| {
                            l.id == line
                                && dish
                                    .as_ref()
                                    .is_none_or(|d| d.same(&kds::TapDish::of(l), &self.store))
                        });
                        if !counted {
                            lan_kds_apply_bump(
                                &self.store,
                                &line,
                                ev == "kitchen.item_bumped",
                                dish.as_ref(),
                                now,
                            );
                        }
                    }
                }
            }
            // The till that fired it was refused by the server (sweep CORE-W2-6).
            "kitchen.retracted" => {
                if let Some(id) = serde_json::from_str::<serde_json::Value>(&e.data)
                    .ok()
                    .and_then(|v| {
                        v.get("kitchen_ticket_id")
                            .and_then(|x| x.as_str())
                            .map(String::from)
                    })
                {
                    lan_kds_drop(&self.store, &id, lan::LanInbound::corrected_now_ms(self));
                }
            }
            // The server refused a void: the food is still to be made.
            "kitchen.restored" => {
                if let Some(id) = e.key.strip_prefix(RESTORE_KEY) {
                    lan_kds_call_back(&self.store, id);
                }
            }
            // What the kitchen has on paper, and what did not come out.
            "paper.waiting" | "paper.state" => {
                kitchen_papers::hear(
                    &self.store,
                    &e.event_type,
                    &e.data,
                    lan::LanInbound::corrected_now_ms(self),
                );
            }
            // A peer's staff drink: applied at once, so two tills at one
            // counter cannot both spend the last drink of the day.
            "staff_drink.recorded" => staff_drink::apply_lan(&self.store, &e.data),
            "kitchen.item_bumped" | "kitchen.item_unbumped" => {
                if let Some(id) = serde_json::from_str::<serde_json::Value>(&e.data)
                    .ok()
                    .and_then(|v| v.get("item_id").and_then(|x| x.as_str()).map(String::from))
                {
                    let bumped = e.event_type == "kitchen.item_bumped";
                    let dish = tapped_dish_in(&e.data);
                    let now = lan::LanInbound::corrected_now_ms(self);
                    // No dish named: an older screen's, on the server's row.
                    if dish.is_some() || !lan_kds_tap_on_row(&self.store, &id, bumped, now) {
                        lan_kds_apply_bump(&self.store, &id, bumped, dish.as_ref(), now);
                    }
                    // The log's latest tap, not a cloud event's echo of one.
                    if e.key.starts_with(lan_sync::LINE_KEY) {
                        lan_kds_note_tap(&self.store, &self.branch_id, &id);
                    }
                }
            }
            _ => {}
        }
        // A peer's void: what the server had already sent comes off this board
        // now, not when the void lands.
        if let Some(op) = &e.replay_op {
            let off = called_off_by(&self.store, &self.branch_id, op);
            if !off.is_empty() {
                lan_kds_call_off(&self.store, &self.branch_id, &off);
                self.store.emit_changes([changes::KITCHEN]);
            }
        }
        if announce {
            if let Some(l) = self
                .listener
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .clone()
            {
                l.on_event(realtime::RealtimeEvent {
                    event_type: e.event_type.clone(),
                    data: e.data.clone(),
                });
            }
        }
        if let Some(op) = &e.replay_op {
            if relays_for(&self.store, op) {
                mirror_replay_op_at(&self.store, op, Some(self.branch_id.clone()));
            }
        }
    }
}

/// Does this till relay a peer's op to the server under its own credential?
/// Only for someone on THIS device's people list (review round 1, S6): the
/// server takes a credentialed till's word on who did an op, so a frame
/// naming anyone else (forged with a branch LAN key) must not borrow it. The
/// originator's own outbox stays the op's primary path.
fn relays_for(store: &store::Store, envelope_json: &str) -> bool {
    serde_json::from_str::<serde_json::Value>(envelope_json)
        .ok()
        .and_then(|v| {
            v.get("teller_id")
                .and_then(|t| t.as_str())
                .map(str::to_string)
        })
        .is_some_and(|teller| session::bundle_person_name(store, &teller).is_some())
}

impl lan::LanInbound for LanBridge {
    fn corrected_now_ms(&self) -> i64 {
        match self.core.upgrade() {
            Some(core) => core.corrected_now_ms(),
            None => madar_time::OffsetDateTime::now_utc().unix_millis(),
        }
    }

    fn note_peer_skew(&self, device_id: &str, skew_ms: i64) {
        if let Some(core) = self.core.upgrade() {
            core.note_peer_skew(device_id, skew_ms);
        }
    }

    fn on_lan_message(&self, msg: &lan::LanMessage) {
        let entry = lan_sync::LogEntry {
            key: lan_sync::event_key(&msg.msg_id, msg.replay_op.as_deref()),
            topic: msg.topic.clone(),
            event_type: msg.event_type.clone(),
            data: msg.data.clone(),
            replay_op: msg.replay_op.clone(),
            origin: msg.sender_id.clone(),
            sent_at_ms: msg.sent_at_ms,
        };
        // Persistent dedup: an event this device already processed (live, by
        // catch-up, or before a restart) is not processed again. A relayed
        // cloud event is filed by its content (`lan_sync::accept`).
        let now = lan::LanInbound::corrected_now_ms(self);
        if let Ok(Some(filed)) = self
            .store
            .with_conn(|c| lan_sync::accept(c, &self.branch_id, &entry, now))
        {
            self.effects(&filed);
        }
    }

    fn lan_digest(&self) -> Option<serde_json::Value> {
        if let Some(core) = self.core.upgrade() {
            core.lan_log_own_queue();
        }
        // The corrected clock, as every age check here uses.
        let now = lan::LanInbound::corrected_now_ms(self);
        let _ = self.store.with_conn(|c| lan_sync::prune(c, now));
        self.store
            .with_conn(|c| lan_sync::digest(c, &self.branch_id))
            .ok()
            .and_then(|d| serde_json::to_value(d).ok())
    }

    fn lan_sync(&self, body: &serde_json::Value) -> Vec<serde_json::Value> {
        let Ok(body) = serde_json::from_value::<lan_sync::SyncBody>(body.clone()) else {
            return Vec::new();
        };
        if matches!(body, lan_sync::SyncBody::Digest { .. }) {
            if let Some(core) = self.core.upgrade() {
                core.lan_log_own_queue();
            }
        }
        let now = lan::LanInbound::corrected_now_ms(self);
        let Ok(out) = lan_sync::handle(&self.store, &self.branch_id, &body, now) else {
            return Vec::new();
        };
        // Fires and rounds before the taps on their lines, and withdrawals last.
        let mut accepted = out.accepted;
        accepted.sort_by_key(|e| {
            if e.key.starts_with(RETRACT_KEY) {
                2
            } else if e.key.starts_with(lan_sync::LINE_KEY) {
                1
            } else {
                0
            }
        });
        for e in &accepted {
            self.effects(e);
        }
        out.replies
            .into_iter()
            .filter_map(|r| serde_json::to_value(r).ok())
            .collect()
    }
}

/// kv key for the LAN-overlay kitchen feed (projections of un-synced fires).
const LAN_KDS_CACHE: &str = "cache:kds:lan";

fn lan_kds_read(store: &store::Store) -> Vec<kds::KdsTicketView> {
    store
        .kv_get(LAN_KDS_CACHE)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}
/// `now_ms`: the caller's corrected clock, the time a copy going done is
/// stamped with (review N3: never the raw device clock).
fn lan_kds_write(store: &store::Store, v: &[kds::KdsTicketView], now_ms: i64) {
    if let Ok(j) = serde_json::to_string(v) {
        let _ = store.kv_put(LAN_KDS_CACHE, &j);
    }
    // When each copy went done (every line bumped): the kitchen screen's
    // Ready lane and Recall show it for a while (sweep APPS-W2-1).
    let mut done = lan_kds_done_at(store);
    let now = madar_time::wire::from_unix_millis(now_ms)
        .map(|t| t.rfc3339())
        .unwrap_or_else(|| madar_time::OffsetDateTime::now_utc().rfc3339());
    done.retain(|id, _| v.iter().any(|t| &t.id == id && lan_copy_done(t)));
    for t in v.iter().filter(|t| lan_copy_done(t)) {
        done.entry(t.id.clone()).or_insert_with(|| now.clone());
    }
    if let Ok(j) = serde_json::to_string(&done) {
        let _ = store.kv_put(LAN_KDS_DONE_AT, &j);
    }
}

/// kv key: when each LAN copy went done (`{ticket id: rfc3339}`).
const LAN_KDS_DONE_AT: &str = "cache:kds:lan:done_at";

fn lan_kds_done_at(store: &store::Store) -> std::collections::BTreeMap<String, String> {
    store
        .kv_get(LAN_KDS_DONE_AT)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

/// Every line of a LAN copy bumped.
fn lan_copy_done(t: &kds::KdsTicketView) -> bool {
    !t.items.is_empty() && t.items.iter().all(|l| l.bumped)
}

/// The LAN key of a withdrawal (`kitchen.retracted`) of one kitchen ticket.
const RETRACT_KEY: &str = "kretract:";
/// kv: a kitchen ticket this device projected on the LAN, its op not yet acked.
const K_KDS_PROJECTED: &str = "kds:projected:";
/// kv: a projected kitchen ticket whose op was acked at this feed seq.
const K_KDS_WATCH: &str = "kds:watch:";

/// The kitchen ticket a fire, round or counter sale's projection was keyed by.
fn projected_ticket_of(item: &store::OutboxItem) -> Option<String> {
    let payload: serde_json::Value = serde_json::from_str(&item.payload).ok()?;
    let key = match item.op_type.as_str() {
        // The round's own key names its kitchen ticket.
        "open_ticket" => payload.pointer("/request/round_idempotency_key"),
        "ticket_add_round" => payload.get("round_id"),
        "create_order" => payload.pointer("/request/idempotency_key"),
        // A cart sent ahead: its key names the ticket its sale takes over.
        "send_cart_to_kitchen" => payload.get("cart_key"),
        _ => None,
    }?;
    kds::derive_kitchen_ticket_id(key.as_str()?)
}

/// How long a LAN copy the feed never confirmed may stand: the server keeps a
/// closed ticket in the feed this long (`sync_live_kitchen_ticket`), so a copy
/// young enough to show always finds its row once the device has pulled
/// (from madar #21; sweep CORE-W2-1).
const LAN_COPY_TTL_MS: i64 = 12 * 3600 * 1000;

/// kv prefix: every send of a cart's kitchen ticket heard here, and the server's
/// row the first of them was laid over: what tells an older row from a newer one.
const LAN_KDS_SENDS: &str = "cache:kds:lan:sends:";

/// kv prefix: the server's row under a LAN copy as it was last read, so that
/// what is pressed there since reaches the copy once.
const LAN_KDS_ROW: &str = "cache:kds:lan:row:";

fn lan_kds_sends(store: &store::Store, id: &str) -> Vec<kds::KdsTicketView> {
    store
        .kv_get(&format!("{LAN_KDS_SENDS}{id}"))
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

fn lan_kds_row_seen(store: &store::Store, id: &str) -> Option<kds::KdsTicketView> {
    let row = store.kv_get(&format!("{LAN_KDS_ROW}{id}")).ok().flatten()?;
    serde_json::from_str(&row).ok()
}

fn lan_kds_see_row(store: &store::Store, row: &kds::KdsTicketView) {
    if let Ok(j) = serde_json::to_string(row) {
        let _ = store.kv_put(&format!("{LAN_KDS_ROW}{}", row.id), &j);
    }
}

/// The server's row of a cart sent ahead of its sale, while it may still be
/// changed. Any other row is final: a round never changes, a sale holds what was
/// sold, and what is voided or closed is over.
fn open_cart_row(row: &serde_json::Value) -> Option<kds::KdsTicketView> {
    let s = |k: &str| row.get(k).and_then(|v| v.as_str());
    if s("source_type") != Some("cart")
        || s("status") == Some("voided")
        || (s("closed_at").is_some() && s("close_reason") != Some("bumped"))
    {
        return None;
    }
    let t: madar_api::models::KitchenTicketView = serde_json::from_value(row.clone()).ok()?;
    Some(kds::ticket_view(&t))
}

fn open_cart_row_of(store: &store::Store, branch: &str, id: &str) -> Option<kds::KdsTicketView> {
    let data: String = store
        .with_conn(|c| {
            use rusqlite::OptionalExtension;
            Ok(c.query_row(
                "SELECT data FROM sync_rows WHERE branch_id=?1 AND type='kitchen_ticket' AND id=?2",
                [branch, id],
                |r| r.get(0),
            )
            .optional()?)
        })
        .ok()
        .flatten()?;
    open_cart_row(&serde_json::from_str(&data).ok()?)
}

/// Remember a send of an order. `false` when a later one is known: the order has
/// changed since. Sends are told apart by when their till made them, on its
/// corrected clock; a till never stamps one earlier than its last
/// ([`MadarCore::stamp_after_last_send`]).
fn lan_kds_note_send(
    store: &store::Store,
    branch: &str,
    t: &kds::KdsTicketView,
    now_ms: i64,
) -> bool {
    if t.source_type != "order" {
        return true;
    }
    let row = open_cart_row_of(store, branch, &t.id);
    if row.is_none() && sync_pull::has_row(store, branch, "kitchen_ticket", &t.id) {
        return true; // final: `lan_copy_live` answers
    }
    let mut sends = lan_kds_sends(store, &t.id);
    let at = kds::sent_ms(t);
    let latest = !sends.iter().any(|s| kds::sent_ms(s) > at);
    if !sends
        .iter()
        .any(|s| kds::sent_ms(s) == at && kds::same_order(s, t))
    {
        sends.push(t.clone());
    }
    // A row nobody here heard sent: what this send changes. Not when the row
    // was first sent with it, or after.
    if let Some(row) = row {
        if latest && kds::sent_ms(&row) < at && !sends.iter().any(|s| kds::same_order(s, &row)) {
            sends.push(row);
        }
    }
    if let Ok(j) = serde_json::to_string(&sends) {
        let _ = store.kv_put(&format!("{LAN_KDS_SENDS}{}", t.id), &j);
    }
    for (key, sends) in store.kv_list_prefix(LAN_KDS_SENDS).unwrap_or_default() {
        let sends: Vec<kds::KdsTicketView> = serde_json::from_str(&sends).unwrap_or_default();
        if sends
            .iter()
            .all(|s| now_ms - kds::sent_ms(s) > LAN_COPY_TTL_MS)
        {
            let id = key.trim_start_matches(LAN_KDS_SENDS);
            let _ = store.kv_delete(&format!("{LAN_KDS_ROW}{id}"));
            let _ = store.kv_delete(&key);
        }
    }
    latest
}

/// Is the server's row an earlier send than this copy? By its dishes, never by
/// its place in the feed: a press on another screen makes a row newer there and
/// changes nothing on the order. Dishes no send heard here asked for: the server
/// knows better.
fn lan_row_behind(
    store: &store::Store,
    row: &kds::KdsTicketView,
    copy: &kds::KdsTicketView,
) -> bool {
    lan_kds_sends(store, &copy.id)
        .iter()
        .filter(|s| kds::same_order(s, row))
        .map(kds::sent_ms)
        .max()
        .is_some_and(|at| at < kds::sent_ms(copy))
}

/// Take a fire onto the board. What the cook made of the order stays made, on
/// the LAN copy held before or on the server's row (`board`: the ticket as the
/// board shows it). The dishes the board had.
fn lan_kds_take_fire(
    store: &store::Store,
    branch: &str,
    mut t: kds::KdsTicketView,
    board: impl FnOnce(&str) -> Option<kds::KdsTicketView>,
    now_ms: i64,
) -> Vec<kds::KdsLineView> {
    let held = lan_kds_read(store)
        .into_iter()
        .find(|x| x.id == t.id)
        .map(|x| x.items);
    let row = (t.source_type == "order")
        .then(|| open_cart_row_of(store, branch, &t.id))
        .flatten();
    let known = match row {
        None => held.unwrap_or_default(),
        Some(row) => {
            let shown = board(&t.id).map(|b| b.items).or(held);
            lan_kds_see_row(store, &row);
            shown.unwrap_or(row.items)
        }
    };
    kds::carry_made(&known, &mut t);
    lan_kds_merge_ticket(store, t, now_ms);
    known
}

/// Bring to a copy what was pressed on the server's row under it since the row
/// was last read. `true`: the copy changed.
fn lan_kds_follow_row(
    store: &store::Store,
    row: &kds::KdsTicketView,
    copy: &mut kds::KdsTicketView,
) -> bool {
    let seen = lan_kds_row_seen(store, &row.id);
    let was_made = |r: &kds::KdsLineView| {
        seen.as_ref().is_some_and(|s| {
            s.items
                .iter()
                .any(|l| l.id == r.id && l.name == r.name && l.bumped)
        })
    };
    let mut changed = false;
    let plates = kds::same_plates(&row.items, &copy.items);
    for (l, plate) in copy.items.iter_mut().zip(plates) {
        let Some(r) = plate.map(|i| &row.items[i]) else {
            continue;
        };
        if r.bumped != was_made(r) && l.bumped != r.bumped {
            l.bumped = r.bumped;
            changed = true;
        }
    }
    if changed {
        copy.status = if lan_copy_done(copy) {
            "ready"
        } else {
            "firing"
        }
        .into();
    }
    let made = |t: &kds::KdsTicketView| -> Vec<(String, String, bool)> {
        let dishes = t.items.iter();
        dishes
            .map(|l| (l.id.clone(), l.name.clone(), l.bumped))
            .collect()
    };
    if seen.as_ref().map(made) != Some(made(row)) {
        lan_kds_see_row(store, row);
    }
    changed
}

/// A tap that names no dish, on a line of the server's row a copy is laid over:
/// an older screen shows that row, so the line is the row's place, not the
/// copy's. `false`: no such row.
fn lan_kds_tap_on_row(store: &store::Store, line: &str, bumped: bool, now_ms: i64) -> bool {
    let mut v = lan_kds_read(store);
    for t in v.iter_mut() {
        let Some(row) = lan_kds_row_seen(store, &t.id) else {
            continue;
        };
        let Some(place) = row.items.iter().position(|l| l.id == line) else {
            continue;
        };
        let plates = kds::same_plates(&row.items, &t.items);
        for (l, plate) in t.items.iter_mut().zip(plates) {
            if plate == Some(place) {
                l.bumped = bumped;
            }
        }
        t.status = if lan_copy_done(t) { "ready" } else { "firing" }.into();
        lan_kds_write(store, &v, now_ms);
        return true;
    }
    false
}

/// Is a LAN copy still a ticket nobody else accounts for? Not when the feed
/// has its row (in any state, unless the copy is a later send of the same cart:
/// [`lan_row_behind`]), had it and let it go (a tombstone: retired at
/// once, others 12 h after closing), when it is older than the feed's window,
/// or when the till that fired it withdrew it (sweep CORE-W2-1, CORE-W2-6).
/// `synced`: the ids of the rows that replace their copy, when the caller has them.
fn lan_copy_live(
    store: &store::Store,
    branch: &str,
    t: &kds::KdsTicketView,
    now_ms: i64,
    synced: Option<&std::collections::HashSet<String>>,
) -> bool {
    let born = madar_time::wire::parse_rfc3339(&t.created_at)
        .map(|d| d.unix_millis())
        .unwrap_or(now_ms);
    if now_ms - born > LAN_COPY_TTL_MS {
        return false;
    }
    if synced.is_some_and(|s| s.contains(&t.id)) {
        return false;
    }
    let ahead = synced.is_none()
        && open_cart_row_of(store, branch, &t.id).is_some_and(|row| lan_row_behind(store, &row, t));
    store
        .with_conn(|c| {
            use rusqlite::OptionalExtension;
            let held = |sql: &str, p: &[&dyn rusqlite::ToSql]| -> rusqlite::Result<bool> {
                Ok(c.query_row(sql, p, |_| Ok(())).optional()?.is_some())
            };
            let gone = held(
                "SELECT 1 FROM sync_tombstones WHERE branch_id=?1 AND type='kitchen_ticket' AND id=?2",
                &[&branch, &t.id],
            )? || held("SELECT 1 FROM lan_log WHERE key=?1", &[&format!("{RETRACT_KEY}{}", t.id)])?
                || (synced.is_none()
                    && !ahead
                    && held(
                        "SELECT 1 FROM sync_rows WHERE branch_id=?1 AND type='kitchen_ticket' AND id=?2
                           AND NOT (json_extract(data,'$.source_type')='order' AND json_extract(data,'$.close_reason')='settled')",
                        &[&branch, &t.id],
                    )?);
            Ok(!gone)
        })
        .unwrap_or(true)
}

/// Does a synced kitchen ticket replace a LAN copy of the same id? Every one
/// does, except a counter sale the server recorded closed `settled` at birth
/// (replayed late): that copy stays until bumped or aged out (review S2).
fn server_row_supersedes(row: &serde_json::Value) -> bool {
    let s = |k: &str| row.get(k).and_then(|v| v.as_str());
    !(s("source_type") == Some("order") && s("close_reason") == Some("settled"))
}

/// Drop one LAN copy (a withdrawal).
fn lan_kds_drop(store: &store::Store, id: &str, now_ms: i64) {
    let mut v = lan_kds_read(store);
    let before = v.len();
    v.retain(|t| t.id != id);
    if v.len() != before {
        lan_kds_write(store, &v, now_ms);
    }
}

/// Upsert a LAN-projected kitchen ticket (by derived id) into the overlay. The
/// same ticket heard again keeps the lines the cook already finished (from
/// madar #21; which they are now: [`kds::same_plates`]).
fn lan_kds_merge_ticket(store: &store::Store, mut t: kds::KdsTicketView, now_ms: i64) {
    let mut v = lan_kds_read(store);
    match v.iter_mut().find(|x| x.id == t.id) {
        Some(slot) => {
            kds::carry_made(&slot.items, &mut t);
            *slot = t
        }
        None => v.push(t),
    }
    lan_kds_write(store, &v, now_ms);
}
/// Apply a LAN-relayed bump to the overlay (greys the line on a peer's board too).
fn lan_kds_apply_bump(
    store: &store::Store,
    item_id: &str,
    bumped: bool,
    dish: Option<&kds::TapDish>,
    now_ms: i64,
) {
    let mut v = lan_kds_read(store);
    kds::apply_lan_bump(&mut v, item_id, bumped, |l| {
        dish.is_none_or(|d| d.same(&kds::TapDish::of(l), store))
    });
    lan_kds_write(store, &v, now_ms);
}

/// The dish a logged tap's data names.
fn tapped_dish_in(data: &str) -> Option<kds::TapDish> {
    kds::TapDish::said(&serde_json::from_str(data).ok()?)
}

/// kv key: how new the server's row of a dish's ticket was when another
/// screen's tap on the dish was heard (`{line id: feed seq}`).
const LAN_KDS_TAP_SEQ: &str = "cache:kds:lan:tap_seq";

fn lan_kds_tap_seqs(store: &store::Store) -> std::collections::BTreeMap<String, i64> {
    store
        .kv_get(LAN_KDS_TAP_SEQ)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

/// Remember how new the row is that a tap heard on `line` goes over: a newer
/// row knows better than the tap ([`MadarCore::heard_taps`]). No row yet: the
/// feed's own position. Lines whose tap has left the log are forgotten.
fn lan_kds_note_tap(store: &store::Store, branch: &str, line: &str) {
    let mut seqs = lan_kds_tap_seqs(store);
    let noted = store.with_conn(|c| {
        let row: Option<i64> = c.query_row(
            "SELECT MAX(MAX(seq, COALESCE(peer_seq, 0))) FROM sync_rows
              WHERE branch_id=?1 AND type='kitchen_ticket' AND instr(data, ?2) > 0",
            [branch, line],
            |r| r.get(0),
        )?;
        seqs.insert(
            line.to_string(),
            match row {
                Some(seq) => seq,
                None => ledger::cursor_of(c, branch)?,
            },
        );
        let mut logged = c.prepare_cached("SELECT 1 FROM lan_log WHERE key=?1")?;
        for id in seqs.keys().cloned().collect::<Vec<_>>() {
            if !logged.exists([format!("{}{id}", lan_sync::LINE_KEY)])? {
                seqs.remove(&id);
            }
        }
        Ok(())
    });
    if let (Ok(()), Ok(j)) = (noted, serde_json::to_string(&seqs)) {
        let _ = store.kv_put(LAN_KDS_TAP_SEQ, &j);
    }
}

/// The LAN key of a kitchen ticket or dish put back (`kitchen.restored`): the
/// void that called it off was refused.
const RESTORE_KEY: &str = "krestore:";

/// kv key: the kitchen tickets and dishes a void called off before it reached
/// the server (`{id: feed seq of the ticket's row when that was known}`).
const LAN_KDS_CALLED_OFF: &str = "cache:kds:lan:called_off";

fn lan_kds_called_off(store: &store::Store) -> std::collections::BTreeMap<String, i64> {
    store
        .kv_get(LAN_KDS_CALLED_OFF)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

/// What a void (its replay envelope) takes off the kitchen, out of the rows the
/// server had already sent here: the tickets of a sale or a bill, the dishes of
/// a bill's line. Nothing for any other op.
fn called_off_by(store: &store::Store, branch: &str, envelope: &str) -> Vec<String> {
    let Ok(env) = serde_json::from_str::<serde_json::Value>(envelope) else {
        return Vec::new();
    };
    let s = |v: &serde_json::Value, k: &str| v.get(k).and_then(|x| x.as_str()).map(String::from);
    let (source, line) = match env.get("op").and_then(|o| o.as_str()) {
        Some("void_order") => (s(&env, "order_id"), None),
        Some("void_open_ticket") => (s(&env, "ticket_id"), None),
        Some("void_ticket_line") => (None, s(&env, "item_id")),
        _ => return Vec::new(),
    };
    // A sale is also known by the key it was rung under, which names its ticket.
    let own = source.as_deref().and_then(kds::derive_kitchen_ticket_id);
    let mut ids = Vec::new();
    for t in sync_pull::rows_of_type(store, branch, "kitchen_ticket") {
        let id = s(&t, "id");
        if (source.is_some() && s(&t, "source_id") == source) || (own.is_some() && id == own) {
            ids.extend(id);
        }
        if line.is_some() {
            let dishes = t.get("items").and_then(|i| i.as_array());
            ids.extend(
                dishes
                    .into_iter()
                    .flatten()
                    .filter(|d| s(d, "open_ticket_item_id") == line)
                    .filter_map(|d| s(d, "id")),
            );
        }
    }
    ids
}

/// Take tickets or dishes of the server's rows off the board. A newer row knows
/// better, and so does the server's refusal ([`RESTORE_KEY`]): work that stands
/// is never kept from the cook. What has left the board is forgotten.
fn lan_kds_call_off(store: &store::Store, branch: &str, ids: &[String]) {
    if ids.is_empty() {
        return;
    }
    let mut off = lan_kds_called_off(store);
    let noted = store.with_conn(|c| {
        let mut row = c.prepare_cached(
            "SELECT MAX(MAX(seq, COALESCE(peer_seq, 0))) FROM sync_rows
              WHERE branch_id=?1 AND type='kitchen_ticket' AND instr(data, ?2) > 0",
        )?;
        let mut seq_of = |id: &str| row.query_row([branch, id], |r| r.get::<_, Option<i64>>(0));
        for id in ids {
            if !lan_sync::log_has(c, &format!("{RESTORE_KEY}{id}"))? {
                if let Some(seq) = seq_of(id)? {
                    off.insert(id.clone(), seq);
                }
            }
        }
        for id in off.keys().cloned().collect::<Vec<_>>() {
            if seq_of(&id)?.is_none() {
                off.remove(&id);
            }
        }
        Ok(())
    });
    if let (Ok(()), Ok(j)) = (noted, serde_json::to_string(&off)) {
        let _ = store.kv_put(LAN_KDS_CALLED_OFF, &j);
    }
}

/// Put a called-off ticket or dish back on the board.
fn lan_kds_call_back(store: &store::Store, id: &str) {
    let mut off = lan_kds_called_off(store);
    if off.remove(id).is_some() {
        if let Ok(j) = serde_json::to_string(&off) {
            let _ = store.kv_put(LAN_KDS_CALLED_OFF, &j);
        }
    }
}

/// Enqueue a received LAN write-op into the local outbox (robustness #4). The
/// envelope is the `/sync/replay` body; we re-wrap it as a `lan_mirror` outbox row
/// keyed on the op's idempotency key so a duplicate (we + the originator both drain
/// it) collapses server-side. Best-effort — a parse/enqueue failure just drops the
/// backup (the originator's own outbox is still the primary path).
#[cfg(test)]
fn mirror_replay_op(store: &store::Store, envelope_json: &str) {
    mirror_replay_op_at(store, envelope_json, None)
}

/// [`mirror_replay_op`] on a device signed in at `branch` (the live relay
/// passes the session's): a peer's customer act names this branch or changes
/// nothing here (review U1, S5).
fn mirror_replay_op_at(store: &store::Store, envelope_json: &str, branch: Option<String>) {
    let Ok(env) = serde_json::from_str::<serde_json::Value>(envelope_json) else {
        return;
    };
    let op = env.get("op").and_then(|v| v.as_str()).unwrap_or_default();
    let teller_id = env
        .get("teller_id")
        .and_then(|v| v.as_str())
        .map(|s| s.to_string());
    let event_at = madar_time::OffsetDateTime::now_utc().rfc3339();

    // Kitchen bump/unbump TOGGLE one line's state. Key the backup LINE-scoped (op-
    // agnostic) and UPSERT so the LATEST tap wins: a bump→unbump→bump burst must not
    // dedup-keep the first bump and then replay the stale unbump if the device dies.
    if op == "bump_kitchen_item" || op == "unbump_kitchen_item" {
        let line = env.get("item_id").and_then(|v| v.as_str()).unwrap_or(op);
        let _ = store.upsert_mirror(&store::NewOutboxOp {
            id: format!("lanmirror:kline:{line}"),
            op_type: "lan_mirror".into(),
            idempotency_key: format!("kline:{line}"),
            payload: envelope_json.to_string(),
            event_at,
            depends_on_seq: None,
            user_id: teller_id,
            clock_offset_ms: None,
            till_id: None,
            ..Default::default()
        });
        return;
    }

    // Every other op is distinct (its own idempotency key) → keep-first dedup on the
    // op kind + its primary idempotency handle.
    let handle = env
        .get("request")
        .and_then(|r| {
            r.get("idempotency_key")
                .or_else(|| r.get("client_ref"))
                .or_else(|| r.get("id"))
        })
        .and_then(|v| v.as_str())
        .or_else(|| env.get("item_id").and_then(|v| v.as_str()))
        // A customer edit is one per edit (its client-minted id).
        .or_else(|| env.get("edit_id").and_then(|v| v.as_str()))
        .or_else(|| env.get("order_id").and_then(|v| v.as_str()))
        .or_else(|| env.get("ticket_id").and_then(|v| v.as_str()))
        .unwrap_or(op);
    // Carry the peer's TILL. Without it a mirrored backup sat outside the
    // per-till FIFO entirely (`must_wait` keys on `till_id`), so a mirrored
    // sale could be sent before the mirrored opening it belongs to — and the
    // 404 that came back was read as an ack, destroying the very backup that
    // existed to survive the peer's failure.
    let till_id = env
        .get("till_id")
        .and_then(|v| v.as_str())
        .or_else(|| {
            env.get("request")
                .and_then(|r| r.get("till_id"))
                .and_then(|v| v.as_str())
        })
        .or_else(|| env.get("shift_id").and_then(|v| v.as_str()))
        .map(|s| s.to_string());
    let mut backup = store::NewOutboxOp {
        id: format!("lanmirror:{op}:{handle}"),
        op_type: "lan_mirror".into(),
        idempotency_key: format!("{op}:{handle}"),
        payload: envelope_json.to_string(),
        event_at: event_at.clone(),
        depends_on_seq: None,
        user_id: teller_id.clone(),
        clock_offset_ms: None,
        till_id,
        ..Default::default()
    };
    // A peer's MONEY op also becomes the row it stands for on this device (the
    // peer's till shows the sale, void, refund, movement or settled bill at once),
    // held by the backup op exactly like this device's own queued work: the feed
    // cannot overwrite it until the backup lands, and a discarded backup takes
    // its row with it.
    let methods = ledger::views::payment_method_rows(store);
    let name_of = |uid: &Option<String>| -> String {
        uid.as_deref()
            .and_then(|u| {
                store
                    .kv_get(session::BUNDLE_KEY)
                    .ok()
                    .flatten()
                    .and_then(|raw| {
                        serde_json::from_str::<serde_json::Value>(&raw)
                            .ok()?
                            .get("tellers")?
                            .as_array()?
                            .iter()
                            .find_map(|t| {
                                (t.get("user_id")?.as_str()? == u).then(|| {
                                    t.get("name")
                                        .and_then(|n| n.as_str())
                                        .unwrap_or("")
                                        .to_string()
                                })
                            })
                    })
            })
            .unwrap_or_default()
    };
    let teller_name = name_of(&teller_id);
    let request = env
        .get("request")
        .cloned()
        .unwrap_or(serde_json::Value::Null);
    // A peer's stock purchase names its item by id; named from this device's feed.
    let payout_item_name = request
        .get("payout_item_id")
        .and_then(|v| v.as_str())
        .and_then(|id| pay_out::feed_item_name(store, id));
    // The person the peer's cashier picked as serving rides inside its request;
    // named from this device's teller rows.
    let sold_by = request
        .get("sold_by")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let sold_by_name = sold_by.as_deref().and_then(|id| {
        store
            .with_conn(|c| Ok(teller_pick::name_from_rows(c, id)))
            .ok()
            .flatten()
    });
    let who = ledger::local::Ringer {
        teller_id: teller_id.as_deref().unwrap_or(""),
        teller_name: &teller_name,
        sold_by: sold_by.as_deref(),
        sold_by_name: sold_by_name.as_deref(),
    };
    let str_of =
        |v: &serde_json::Value, k: &str| v.get(k).and_then(|x| x.as_str()).map(str::to_string);
    // THIS device's branch, read before the transaction (it takes the store):
    // the session's, else the device's, else where its rows are filed (a
    // store with no session, in a test), else the frame's own.
    let own_branch = branch
        .filter(|b| !b.is_empty())
        .or_else(|| device::load(store).branch_id.filter(|b| !b.is_empty()))
        .or_else(|| {
            use rusqlite::OptionalExtension;
            store
                .with_conn(|c| {
                    Ok(c.query_row(
                        "SELECT branch_id FROM sync_rows WHERE type IN ('customer','teller') LIMIT 1",
                        [],
                        |r| r.get::<_, String>(0),
                    )
                    .optional()?)
                })
                .ok()
                .flatten()
        })
        .or_else(|| str_of(&env, "branch_id").or_else(|| str_of(&request, "branch_id")))
        .unwrap_or_default();
    let _ = store.with_tx_touch(|tx, touched| {
        match op {
            "create_order" => {
                let Ok(cmd) = serde_json::from_value::<checkout::CheckoutCommand>(serde_json::json!({ "request": request })) else {
                    return enqueue_plain(tx, &backup);
                };
                let Some(key) = cmd.request.idempotency_key.flatten().map(|u| u.to_string()) else {
                    return enqueue_plain(tx, &backup);
                };
                let mut row = ledger::local::order_json(&cmd, &key, &who, &methods);
                // The peer's own device numbering travels on the envelope.
                for k in ["device_code", "order_number", "verification"] {
                    if let Some(v) = request.get(k).filter(|v| !v.is_null()) {
                        row[k] = v.clone();
                    }
                }
                backup.entity_type = Some(ledger::T_ORDER.into());
                backup.entity_id = Some(key);
                backup.till_id = str_of(&request, "till_id");
                ledger::local::commit_order(tx, &backup, &row)?;
            }
            "void_order" => {
                let target = str_of(&env, "order_id").unwrap_or_default();
                match ledger::order_key_for(tx, &target)? {
                    Some(key) => {
                        backup.entity_type = Some(ledger::T_ORDER.into());
                        backup.entity_id = Some(key);
                        let at = str_of(&request, "voided_at").unwrap_or(event_at.clone());
                        let reason = str_of(&request, "reason").unwrap_or_else(|| "other".into());
                        ledger::local::commit_void(tx, &backup, &at, &reason, str_of(&request, "note").as_deref())?;
                    }
                    None => enqueue_plain(tx, &backup)?,
                }
            }
            "refund_order" => {
                let Some(key) = str_of(&request, "client_ref") else { return enqueue_plain(tx, &backup) };
                let method = str_of(&request, "method").unwrap_or_default();
                let row = serde_json::json!({
                    "id": key, "client_ref": key, "order_id": str_of(&request, "order_id"),
                    "till_id": str_of(&request, "till_id"), "amount": request.get("amount").cloned().unwrap_or(serde_json::json!(0)),
                    "method": method, "is_cash": ledger::local::is_cash_of(&methods, &method),
                    "reason": str_of(&request, "reason"), "note": str_of(&request, "note"), "issued_by_name": teller_name,
                    "issued_at": str_of(&request, "issued_at").unwrap_or(event_at.clone()),
                    // The peer's picked items, so this device's refundable
                    // counts agree with the peer's before either syncs.
                    "lines": request.get("lines").and_then(|v| v.as_array()).cloned().unwrap_or_default(),
                });
                backup.entity_type = Some(ledger::T_REFUND.into());
                backup.entity_id = Some(key);
                backup.till_id = str_of(&request, "till_id");
                ledger::local::commit_refund(tx, &backup, &row)?;
            }
            "cash_movement" => {
                let Some(key) = str_of(&request, "client_ref") else { return enqueue_plain(tx, &backup) };
                let amount = request.get("amount").and_then(|a| a.as_i64()).unwrap_or(0);
                let row = serde_json::json!({
                    "id": key, "client_ref": key, "till_id": str_of(&env, "till_id"), "amount": amount,
                    "kind": str_of(&request, "kind").unwrap_or_else(|| if amount < 0 { "pay_out".into() } else { "pay_in".into() }),
                    "corrects_id": str_of(&request, "corrects_id"), "note": str_of(&request, "note"),
                    "moved_by_name": teller_name, "created_at": str_of(&request, "created_at").unwrap_or(event_at.clone()),
                    "device_id": str_of(&env, "device_id"),
                    // The pay-out's label (`pay_out`); the name from this
                    // device's own feed, the server's row brings it otherwise.
                    "payout_type": str_of(&request, "payout_type"),
                    "payout_item_id": str_of(&request, "payout_item_id"),
                    "payout_item_name": payout_item_name,
                });
                backup.entity_type = Some(ledger::T_CASH.into());
                backup.entity_id = Some(key);
                backup.till_id = str_of(&env, "till_id");
                ledger::local::commit_cash(tx, &backup, &row)?;
            }
            "settle_open_ticket" => {
                let Some(ticket) = str_of(&env, "ticket_id") else { return enqueue_plain(tx, &backup) };
                let splits: Vec<(String, i64)> = request
                    .get("payment_splits")
                    .and_then(|v| v.as_array())
                    .map(|a| a.iter().map(|l| (str_of(l, "method").unwrap_or_default(), l.get("amount").and_then(|x| x.as_i64()).unwrap_or(0))).collect())
                    .unwrap_or_default();
                // What the bill came to: the split legs when tendered in parts, else
                // the bill this device holds for the ticket.
                let cached: Option<serde_json::Value> = tx
                    .query_row(
                        "SELECT data FROM sync_rows WHERE type='open_ticket' AND id=?1",
                        [&ticket],
                        |r| r.get::<_, String>(0),
                    )
                    .ok()
                    .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok());
                let total = if splits.is_empty() {
                    request
                        .get("total_amount")
                        .and_then(|t| t.as_i64())
                        .or_else(|| {
                            cached.as_ref().and_then(|v| {
                                v.get("bill").and_then(|b| b.get("total")).and_then(|t| t.as_i64()).or_else(|| v.get("subtotal").and_then(|t| t.as_i64()))
                            })
                        })
                        .unwrap_or(0)
                } else {
                    splits.iter().map(|(_, a)| a).sum()
                };
                let bill = ledger::local::bill_from_json(cached.as_ref().and_then(|v| v.get("bill")), total);
                let till = str_of(&request, "till_id").unwrap_or_default();
                let branch = tx
                    .query_row("SELECT branch_id FROM ledger_tills WHERE id=?1", [&till], |r| r.get::<_, String>(0))
                    .unwrap_or_default();
                let row = ledger::local::settle_json(
                    &ticket,
                    &branch,
                    &till,
                    &who,
                    &str_of(&request, "payment_method").unwrap_or_default(),
                    &splits,
                    &bill,
                    None,
                    request.get("tip_amount").and_then(|x| x.as_i64()).unwrap_or(0),
                    str_of(&request, "tip_payment_method").as_deref(),
                    // When it was paid, not when this device heard of it.
                    &str_of(&request, "settled_at").unwrap_or_else(|| event_at.clone()),
                    &methods,
                );
                backup.entity_type = Some(ledger::T_ORDER.into());
                backup.entity_id = Some(ticket);
                backup.till_id = Some(till);
                ledger::local::commit_order(tx, &backup, &row)?;
            }
            // A peer's customer, added or edited: the row at once when this
            // device may take it, held by the backup from the feed until it
            // lands, behind whatever else is queued on them (`customer_sync`).
            customer_sync::CREATE_OP | customer_sync::EDIT_OP => {
                customer_sync::peer_op(tx, &own_branch, &env, &mut backup)?;
            }
            _ => enqueue_plain(tx, &backup)?,
        }
        touched.extend(changes::lan_mirror_tables(op));
        Ok(())
    });
}

fn enqueue_plain(tx: &rusqlite::Connection, op: &store::NewOutboxOp) -> Result<(), CoreError> {
    store::enqueue_on(tx, op).map(|_| ())
}

/// Split a manual hub address (`host` or `host:port`) → (`host`, `port`), defaulting
/// to the fixed relay port so a manager need only type the hub's IP.
fn parse_hub_addr(addr: &str) -> (String, u16) {
    match addr.rsplit_once(':') {
        Some((h, p)) => (h.to_string(), p.parse().unwrap_or(lan::DEFAULT_TCP_PORT)),
        None => (addr.to_string(), lan::DEFAULT_TCP_PORT),
    }
}

/// The wire word of the cart's Pickup / Dine in toggle.
fn service_mode_of(dine_in: bool) -> Option<String> {
    Some(if dine_in { "dine_in" } else { "takeaway" }.to_string())
}

impl MadarCore {
    /// Stable per-device id for the LAN mesh — minted once, persisted in the store.
    fn lan_device_id(&self) -> String {
        if let Ok(Some(id)) = self.store.kv_get("lan_device_id") {
            if !id.is_empty() {
                return id;
            }
        }
        let id = uuid::Uuid::new_v4().to_string();
        let _ = self.store.kv_put("lan_device_id", &id);
        id
    }

    /// The branch's LAN key from the cached offline-auth bundle: the key the
    /// server derived for this device's branch (`lan_branch_key`, sweep
    /// 2026-12-11: the org-wide secret no longer leaves the server), else, from
    /// a bundle an older server served, derived here from the org's secret —
    /// the same `HMAC-SHA256(org secret, branch_id)`, so old and new tills of a
    /// branch keep talking.
    fn lan_key(&self, branch_id: &str) -> Option<Vec<u8>> {
        let raw = self.store.kv_get(session::BUNDLE_KEY).ok()??;
        let v: serde_json::Value = serde_json::from_str(&raw).ok()?;
        let str_of = |k: &str| v.get(k).and_then(|x| x.as_str()).filter(|s| !s.is_empty());
        let for_branch = str_of("branch_id").is_none_or(|b| b.eq_ignore_ascii_case(branch_id));
        if let (Some(key), true) = (str_of("lan_branch_key"), for_branch) {
            return lan::from_hex(key);
        }
        str_of("lan_secret").map(|s| lan::branch_key(s, branch_id))
    }

    /// Publish a write event over the LAN (instant cross-device delivery): `data` is
    /// the display payload (e.g. a fire projection) and `replay_op` the mirror-relay
    /// envelope. No-op when the relay isn't up.
    /// Hand a still-queued money or bill op to LAN peers as a mirror backup
    /// (the exact `/sync/replay` envelope the drain would send): a peer tablet
    /// shows the sale, void, refund, movement, settle or line void at once and
    /// can land it with the cloud if this device never gets online again. An op
    /// that already acked needs no backup (peers get it from the feed).
    pub(crate) async fn lan_mirror_publish(&self, op_id: &str) {
        if self.lan.lock().unwrap_or_else(|e| e.into_inner()).is_none() {
            return;
        }
        let Ok(active) = self.store.pending() else {
            return;
        };
        let Some(item) = active.into_iter().find(|i| i.id == op_id) else {
            return;
        };
        let event = match item.op_type.as_str() {
            "create_order" => "order.created",
            "void_order" => "order.voided",
            "refund_order" => "order.refunded",
            "cash_movement" => "till.cash_movement",
            "settle_open_ticket" => "ticket.settled",
            "void_ticket" => "ticket.voided",
            "void_ticket_line" => "ticket.line_voided",
            // A customer added or edited here: the peers list them at once.
            "create_customer" => "customer.created",
            customers::EDIT_OP => "customer.updated",
            _ => return,
        };
        let Ok((envelope, _)) = self.replay_envelope(&item) else {
            return;
        };
        let topic = if event.starts_with("ticket.") {
            "tickets"
        } else if event.starts_with("customer.") {
            "customers"
        } else {
            "orders"
        };
        self.lan_publish(topic, event, "{}".into(), Some(envelope.to_string()))
            .await;
    }

    async fn lan_publish(
        &self,
        topic: &str,
        event_type: &str,
        data: String,
        replay_op: Option<String>,
    ) {
        let msg_id = uuid::Uuid::new_v4().to_string();
        let key = lan_sync::event_key(&msg_id, replay_op.as_deref());
        // A line toggle's stamp is also its VERSION, and the latest version
        // wins — so it must never go backwards on this device, whatever its
        // clock does.
        let at = self
            .store
            .with_conn(|c| {
                Ok(lan_sync::next_line_version(
                    c,
                    &key,
                    self.corrected_now().unix_millis(),
                ))
            })
            .unwrap_or_else(|_| self.corrected_now().unix_millis());
        // Logged whether or not the relay runs: a peer that joins later (or this
        // device's relay starting later) is offered it by catch-up.
        if let Ok(branch) = self.session_branch_id() {
            let entry = lan_sync::LogEntry {
                key: key.clone(),
                topic: topic.to_string(),
                event_type: event_type.to_string(),
                data: data.clone(),
                replay_op: replay_op.clone(),
                origin: self.lan_device_id(),
                sent_at_ms: at,
            };
            let now = madar_time::OffsetDateTime::now_utc().unix_millis();
            let _ = self
                .store
                .with_conn(|c| lan_sync::log_insert(c, &branch, &entry, now));
        }
        // This device's own board shows it too: with no internet nothing else
        // brings it there.
        if event_type == "kitchen.fired" {
            if let (Ok(t), Ok(branch)) = (
                serde_json::from_str::<kds::KdsTicketView>(&data),
                self.session_branch_id(),
            ) {
                let now = self.corrected_now_ms();
                lan_kds_note_send(&self.store, &branch, &t, now);
                let board = |id: &str| self.board_ticket(id);
                lan_kds_take_fire(&self.store, &branch, t, board, now);
                self.store.emit_changes([changes::KITCHEN]);
            }
        }
        let relay = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone();
        if let Some(relay) = relay {
            relay
                .publish_with_id(msg_id, topic, event_type, data, replay_op, at)
                .await;
        }
    }

    /// Put this device's still-queued LAN-relevant ops into the event log (ops
    /// rung while no relay ran, or before this build), so catch-up offers them.
    /// Idempotent: an op already logged (with its live projection) is kept.
    pub(crate) fn lan_log_own_queue(&self) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let Ok(items) = self.store.pending() else {
            return;
        };
        let names: std::collections::HashMap<String, String> = self
            .list_menu_items()
            .unwrap_or_default()
            .into_iter()
            .map(|m| (m.id, m.name))
            .collect();
        // Read the menu for routing only if a fire or round needs projecting (review N8).
        let mut routing: Option<kds::ProjectionRouting> = None;
        let now = self.corrected_now_ms();
        let origin = self.lan_device_id();
        for item in items {
            // Past the window a peer refuses it (sweep CORE-W2-1), and logging
            // it would only be pruned and logged again at every digest.
            let sent_at = madar_time::wire::parse_rfc3339(&item.event_at)
                .map(|d| d.unix_millis())
                .unwrap_or(now);
            if !lan_sync::fresh_enough(sent_at, now) {
                continue;
            }
            let (topic, event_type) = match item.op_type.as_str() {
                "open_ticket" => ("kitchen", "kitchen.fired"),
                "ticket_add_round" => ("kitchen", "kitchen.fired"),
                "bump_kitchen" => ("kitchen", "kitchen.item_bumped"),
                "unbump_kitchen" => ("kitchen", "kitchen.item_unbumped"),
                "settle_open_ticket" => ("tickets", "ticket.settled"),
                "void_ticket" => ("tickets", "ticket.voided"),
                "void_ticket_line" => ("tickets", "ticket.line_voided"),
                "create_order" => ("orders", "order.created"),
                "void_order" => ("orders", "order.voided"),
                "refund_order" => ("orders", "order.refunded"),
                "cash_movement" => ("orders", "till.cash_movement"),
                "record_staff_drink" => ("orders", "staff_drink.recorded"),
                order_flow::OP => ("orders", order_flow::EVENT),
                "create_customer" => ("customers", "customer.created"),
                customers::EDIT_OP => ("customers", "customer.updated"),
                _ => continue,
            };
            let Ok((envelope, _)) = self.replay_envelope(&item) else {
                continue;
            };
            let Some(key) = lan_sync::op_key(&envelope) else {
                continue;
            };
            let exists = self
                .store
                .with_conn(|c| lan_sync::log_has(c, &key))
                .unwrap_or(true);
            if exists {
                continue;
            }
            let data = match item.op_type.as_str() {
                "open_ticket" | "ticket_add_round" => kds::projection_from_envelope(
                    &envelope,
                    &names,
                    &item.event_at,
                    routing.get_or_insert_with(|| self.projection_routing()),
                )
                .and_then(|p| serde_json::to_string(&p).ok())
                .unwrap_or_else(|| "{}".into()),
                "bump_kitchen" | "unbump_kitchen" => {
                    let mut data = serde_json::json!({ "item_id": envelope.get("item_id") });
                    if let Some(dish) = envelope.get("dish") {
                        data["dish"] = dish.clone();
                    }
                    data.to_string()
                }
                // The drink's LAN payload IS its row, so a peer that catches up
                // days later still counts it on the right business date.
                "record_staff_drink" => item
                    .entity_id
                    .as_deref()
                    .and_then(|id| {
                        self.store
                            .with_conn(|c| ledger::staff_drinks::raw(c, id))
                            .ok()
                            .flatten()
                    })
                    .map(|v| v.to_string())
                    .unwrap_or_else(|| "{}".into()),
                _ => "{}".into(),
            };
            let entry = lan_sync::LogEntry {
                key,
                topic: topic.into(),
                event_type: event_type.into(),
                data,
                replay_op: Some(envelope.to_string()),
                origin: origin.clone(),
                sent_at_ms: sent_at,
            };
            let _ = self
                .store
                .with_conn(|c| lan_sync::log_insert(c, &branch, &entry, now));
        }
    }
}

// ── LAN relay control (Phase E) ───────────────────────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Start the LAN relay for the signed-in branch (idempotent). Needs a session +
    /// the cached bundle's LAN secret; binds the embedded server, begins discovery
    /// (mDNS + UDP beacon), advertises this till's open shift, and wires any manual
    /// hub. Safe to call after every login — a no-op if already running.
    pub async fn lan_start(&self) -> Result<(), CoreError> {
        let result = self.lan_start_inner().await;
        *self
            .lan_last_error
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = result.as_ref().err().map(|e| e.to_string());
        result
    }
}

impl MadarCore {
    async fn lan_start_inner(&self) -> Result<(), CoreError> {
        if self.lan.lock().unwrap_or_else(|e| e.into_inner()).is_some() {
            return Ok(());
        }
        let session = self
            .current_session()
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "sign in before starting the LAN relay".into(),
            })?;
        let branch_id = session
            .branch_id
            .clone()
            .ok_or_else(|| CoreError::Validation {
                field: "branch".into(),
                detail: "no branch bound".into(),
            })?;
        let key = self
            .lan_key(&branch_id)
            .ok_or_else(|| CoreError::Validation {
                field: "lan_secret".into(),
                detail: "no LAN secret — sign in online once to fetch the bundle".into(),
            })?;
        let dev = device::load(&self.store);
        let cfg = lan::LanConfig {
            device_id: self.lan_device_id(),
            branch_id: branch_id.clone(),
            role: self.work_kind(),
            station_id: dev.station_id.clone(),
            key,
            tcp_port: lan::DEFAULT_TCP_PORT,
            beacon_port: lan::DEFAULT_BEACON_PORT,
        };
        // Tag every subsequent crash report with the device's OPERATING identity —
        // the install uuid, the branch and the role. Non-identifying by design (see
        // `obs::set_device_scope`), and this is the earliest point where all three
        // are known, so a report from a terminal in another city can be traced to a
        // station without naming a person.
        crate::obs::set_device_scope(Some(&cfg.device_id), Some(&cfg.branch_id), Some(&cfg.role));
        let bridge = Arc::new(LanBridge {
            listener: self.unified_listener.clone(),
            store: self.store.clone(), // the SAME store instance, shared via Arc
            branch_id: branch_id.clone(),
            core: self.me.clone(),
        });
        let relay = Arc::new(lan::LanRelay::new(cfg, bridge));
        relay.start().await?;
        let hub = dev.lan_hub.filter(|s| !s.trim().is_empty());
        relay.set_manual_hub(hub.map(|h| parse_hub_addr(h.trim())));
        *self.lan.lock().unwrap_or_else(|e| e.into_inner()) = Some(relay);
        self.lan_sync_open_tills();
        Ok(())
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Start the LAN relay on an in-process network (the simulation harness and
    /// the catch-up tests): the same relay, bridge and catch-up code as
    /// [`Self::lan_start`], with `transport` carrying the lines.
    #[doc(hidden)]
    pub fn lan_start_virtual(
        &self,
        transport: Arc<dyn lan::LanTransport>,
    ) -> Result<Arc<lan::LanRelay>, CoreError> {
        let session = self
            .current_session()
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "sign in first".into(),
            })?;
        let branch_id = session
            .branch_id
            .clone()
            .ok_or_else(|| CoreError::Validation {
                field: "branch".into(),
                detail: "no branch bound".into(),
            })?;
        let key = self
            .lan_key(&branch_id)
            .ok_or_else(|| CoreError::Validation {
                field: "lan_secret".into(),
                detail: "no LAN secret".into(),
            })?;
        let cfg = lan::LanConfig {
            device_id: self.lan_device_id(),
            branch_id: branch_id.clone(),
            role: self.work_kind(),
            station_id: None,
            key,
            tcp_port: 0,
            beacon_port: 0,
        };
        let bridge = Arc::new(LanBridge {
            listener: self.unified_listener.clone(),
            store: self.store.clone(),
            branch_id,
            core: self.me.clone(),
        });
        let relay = Arc::new(lan::LanRelay::new_virtual(cfg, bridge, transport));
        *self.lan.lock().unwrap_or_else(|e| e.into_inner()) = Some(relay.clone());
        Ok(relay)
    }

    /// The running relay, if any.
    #[doc(hidden)]
    pub fn lan_relay(&self) -> Option<Arc<lan::LanRelay>> {
        self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }

    /// Stop + tear down the LAN relay (idempotent). Call on logout / branch switch.
    pub fn lan_stop(&self) {
        if let Some(relay) = self.lan.lock().unwrap_or_else(|e| e.into_inner()).take() {
            relay.stop();
        }
    }

    /// The LAN relay's health: running, peers, the last start error, the bound
    /// port and which discovery layers are live.
    pub fn lan_status(&self) -> lan::LanStatusView {
        let last_error = self
            .lan_last_error
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        match self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone() {
            None => lan::LanStatusView {
                last_error,
                ..Default::default()
            },
            Some(relay) => {
                let d = relay.discovery();
                let now = madar_time::OffsetDateTime::now_utc().unix_millis();
                let skew = relay.stats().max_skew_ms;
                lan::LanStatusView {
                    peer_skew_minutes: skew / 60_000,
                    running: true,
                    peer_count: relay.peer_count(),
                    manual_hub_count: relay.manual_hub_count(),
                    last_error,
                    tcp_port: Some(relay.tcp_port()),
                    beacon_active: d.beacon,
                    mdns_active: d.mdns,
                    native_discovery_active: d.native_last_ms > 0
                        && now - d.native_last_ms <= lan::PEER_TTL_MS,
                }
            }
        }
    }

    /// What the host advertises over native Bonjour/NSD (`None` when the relay
    /// isn't running — nothing to advertise yet).
    pub fn lan_advert(&self) -> Option<lan::LanAdvertView> {
        self.lan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|r| r.advert())
    }

    /// A peer resolved by the host's native Bonjour/NSD. Branch-filtered and
    /// self-skipped; re-note live peers every few seconds to keep them past the
    /// TTL. Returns whether it was accepted (`false` when not running).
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
        let Some(relay) = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone() else {
            return false;
        };
        relay.note_peer(
            lan::PeerNote {
                device_id,
                branch_id,
                host,
                port,
                role,
                station_id,
                device_code,
            },
            lan::PeerSource::Native,
        )
    }

    /// Whether the LAN relay is currently running.
    pub fn lan_active(&self) -> bool {
        self.lan.lock().unwrap_or_else(|e| e.into_inner()).is_some()
    }

    /// Live discovered peers + manual hubs (a "LAN: N devices" diagnostics chip).
    pub fn lan_peer_count(&self) -> u32 {
        self.lan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|r| r.peer_count())
            .unwrap_or(0)
    }

    /// The LAN shift-open gate: is a till at this branch advertising a FRESH open
    /// shift right now? The freshest "is the branch operating" signal (it beats the
    /// backend, which may not yet know a till opened/closed). `false` if not running.
    pub fn lan_branch_has_open_till(&self) -> bool {
        self.lan
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .map(|r| r.branch_has_open_till())
            .unwrap_or(false)
    }

    /// Persist a manual LAN hub-IP (`host` or `host:port`) in the device config and,
    /// if the relay is running, use it (and no other) at once. `None`/empty clears it.
    pub fn set_device_lan_hub(&self, hub: Option<String>) -> Result<(), CoreError> {
        let hub = hub.filter(|s| !s.trim().is_empty());
        device::update(&self.store, |c| c.lan_hub = hub.clone())?;
        if let Some(relay) = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone() {
            relay.set_manual_hub(hub.map(|h| parse_hub_addr(h.trim())));
        }
        Ok(())
    }
}

// ── localization (sync) ──────────────────────────────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Localized UI string for `key` in the device locale (en/ar; falls back to
    /// en, then the key). The single source of truth for both hosts.
    pub fn tr(&self, key: String) -> String {
        i18n::tr(&self.current_locale(), &key)
    }
    /// [`tr`] for a phrase with a count: the form `n` takes in the till's
    /// language (Arabic has six), the placeholders left for the host.
    pub fn tr_count(&self, key: String, n: i64) -> String {
        i18n::tr_count(&self.current_locale(), &key, n)
    }
    /// The same string in a NAMED locale, whatever the device is set to: a
    /// payslip PDF in Arabic from an English phone (PAY-10).
    pub fn tr_in(&self, locale: String, key: String) -> String {
        i18n::tr(&locale, &key)
    }
    /// The active locale (BCP-47).
    pub fn locale(&self) -> String {
        self.current_locale()
    }
    /// Change the active UI locale at runtime (e.g. "en" / "ar"). Strings,
    /// RTL, and catalog `*_translations` all re-resolve on the next read; the
    /// host persists the choice and re-renders.
    pub fn set_locale(&self, locale: String) {
        *self.locale.write().unwrap_or_else(|e| e.into_inner()) = locale;
    }
    /// Whether the locale is right-to-left (host flips layout direction).
    pub fn is_rtl(&self) -> bool {
        i18n::is_rtl(&self.current_locale())
    }
}

// ── receipt rendering (sync; pure byte assembly) ─────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Render ONE item as a kitchen chit — no money, no logo, no totals.
    ///
    /// A different document from a receipt rather than a shorter one: a cook
    /// needs the item, the count, what was changed and which table it belongs
    /// to, and everything else is noise on a pass. Per item on purpose, so a
    /// chit follows its plate and the grill never reads the bar's work.
    /// Rasterized through the same Cairo shaping engine as a receipt
    /// (Arabic/RTL included) — text commands garbled non-Latin item names.
    pub fn render_kitchen_chit(
        &self,
        chit: receipt::KitchenChit,
        width: u32,
        brand: receipt::PrinterBrand,
    ) -> Vec<u8> {
        let _ = width; // kept for API stability; the raster width is the device's own.
        let slip = receipt::slip_for_kitchen_chit(&chit);
        self.raster_kitchen_slip(&slip, brand)
    }

    /// A kitchen slip (one of `kitchen_round_chits`' dishes) rendered again in
    /// another printer's brand: a station chit sent to this till's printer when
    /// the station's is off (review S12).
    pub fn render_kitchen_slip(
        &self,
        slip: receipt::KitchenSlip,
        brand: receipt::PrinterBrand,
    ) -> Vec<u8> {
        self.raster_kitchen_slip(&slip, brand)
    }

    /// The core-standard kitchen-chit labels, resolved once from i18n.
    fn kitchen_chit_labels(&self) -> receipt::KitchenChitLabels {
        let loc = self.current_locale();
        let tr = |k: &str| i18n::tr(&loc, k);
        receipt::KitchenChitLabels {
            heading: tr("kitchen.chit_heading"),
            table: tr("kitchen.chit_table"),
            note: tr("kitchen.chit_note"),
            recipe: tr("kitchen.recipe"),
            steps: tr("kitchen.steps"),
            pickup: tr("charge.pickup"),
            dine_in: tr("charge.dine_in"),
        }
    }

    /// Render a kitchen slip to bytes — through the SAME raster engine +
    /// Cairo shaping as a receipt (Arabic/RTL included), so a chit never
    /// garbles a non-Latin item name or note the way the old raw-text
    /// encoder did. One `raster_for` call, so its cut (when the dialect
    /// cuts) happens exactly once, at the end — however many items are on
    /// the slip.
    fn raster_kitchen_slip(
        &self,
        slip: &receipt::KitchenSlip,
        brand: receipt::PrinterBrand,
    ) -> Vec<u8> {
        self.raster_kitchen_slip_with(slip, &self.kitchen_chit_labels(), brand, true)
    }

    /// `on_till`: it prints at this till's own printer. A section's printer is
    /// on the network, so a till that prints over Bluetooth or USB says nothing
    /// about its paper or its cutter.
    fn raster_kitchen_slip_with(
        &self,
        slip: &receipt::KitchenSlip,
        labels: &receipt::KitchenChitLabels,
        brand: receipt::PrinterBrand,
        on_till: bool,
    ) -> Vec<u8> {
        let labels = labels.clone();
        let mut cfg = device::load(&self.store);
        if !on_till && matches!(cfg.printer_transport.as_deref(), Some("bluetooth" | "usb")) {
            cfg.printer_transport = None;
            cfg.printer_paper_dots = None;
        }
        let bitmap = render::render_kitchen_chit(slip, &labels, cfg.paper_dots());
        receipt::raster_for(brand, &bitmap, cfg.printer_has_cutter())
    }

    /// ONE cart line as a kitchen chit, sent early from the cart — built with
    /// the kitchen chit renderer and routed like a fired round would route
    /// that item: its station's printer, else the device's till printer.
    ///
    /// Changes nothing: the line is not marked sent and checkout still prints
    /// the whole round. Local only — the line, the menu, the stations and the
    /// routes all come from the device's rows; no network.
    ///
    /// `till_brand` is the till printer's dialect, used when the chit falls
    /// back to the till; a station printer's own brand wins otherwise.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    ///
    /// `sold_by`: the person picked as serving, when the caller holds one —
    /// the chit names them instead of the signed-in person.
    pub fn cart_line_chit(
        &self,
        table_id: Option<String>,
        line_key: String,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        dine_in: bool,
        width: u32,
        till_brand: receipt::PrinterBrand,
        sold_by: Option<String>,
    ) -> Result<receipt::CartLineChit, CoreError> {
        let line = cart::lines(&self.store, table_id.as_deref())?
            .into_iter()
            .find(|l| l.key == line_key)
            .ok_or_else(|| CoreError::Validation {
                field: "line_key".into(),
                detail: "cart line not found".into(),
            })?;
        let teller = self.chit_teller(sold_by.as_deref());
        // The line's own way, when it has one, is the chit's.
        let dine_in = line.dine_in.unwrap_or(dine_in);
        self.build_line_chit(
            &line,
            table_id.as_deref(),
            table_label,
            ticket_ref,
            service_mode_of(dine_in),
            width,
            till_brand,
            false,
            teller,
        )
    }

    /// The name at the foot of a counter chit: the person picked as serving,
    /// else the signed-in person (as every chit printed before).
    fn chit_teller(&self, sold_by: Option<&str>) -> Option<String> {
        sold_by
            .filter(|s| !s.trim().is_empty())
            .and_then(|id| {
                self.store
                    .with_conn(|c| Ok(teller_pick::name_from_rows(c, id)))
                    .ok()
                    .flatten()
            })
            .or_else(|| self.current_session().map(|s| s.display_name))
            .filter(|n| !n.trim().is_empty())
    }

    /// ONE cart line's RECIPE CARD for the kitchen: the line's own chit
    /// (same header, notes, routing and printer), with what goes into ONE of
    /// each dish (its size, swaps and add-ons applied, as [`Self::compute_recipe`]
    /// shows them) and the item's steps in order under it. A combo gets a
    /// card per item. Changes nothing, local only, like [`Self::cart_line_chit`].
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn cart_line_recipe_chit(
        &self,
        table_id: Option<String>,
        line_key: String,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        dine_in: bool,
        width: u32,
        till_brand: receipt::PrinterBrand,
    ) -> Result<receipt::CartLineChit, CoreError> {
        let line = cart::lines(&self.store, table_id.as_deref())?
            .into_iter()
            .find(|l| l.key == line_key)
            .ok_or_else(|| CoreError::Validation {
                field: "line_key".into(),
                detail: "cart line not found".into(),
            })?;
        let teller = self.chit_teller(None);
        let dine_in = line.dine_in.unwrap_or(dine_in);
        self.build_line_chit(
            &line,
            table_id.as_deref(),
            table_label,
            ticket_ref,
            service_mode_of(dine_in),
            width,
            till_brand,
            true,
            teller,
        )
    }

    /// Does `item_id` have a recipe to show: lines on its sizes, steps, or an
    /// option OFFERED on it that carries ingredient lines?
    ///
    /// The last is the drink whose ingredients come only from its choice: a
    /// Pepsi whose required "Pepsi Type" (Regular / Diet) deducts one can each,
    /// with nothing on the item's own sizes (Sash, 2026-12-04). The sheet hid
    /// the recipe button for it, though the preview shows the picked can.
    ///
    /// "Offered" is what the sheet offers: the item's attached groups after
    /// its allow-list ([`Self::list_item_modifier_groups`]) and the option of
    /// a dose group. An option's lines are the add-on catalogue's, the very
    /// rows [`Self::compute_recipe`] adds, so the button and the preview
    /// cannot disagree. An unknown item has none.
    pub fn item_has_recipe(&self, item_id: String) -> Result<bool, CoreError> {
        let catalog = self.catalog()?;
        let has_steps = catalog
            .items
            .iter()
            .any(|i| i.id == item_id && !i.recipe_steps.is_empty());
        Ok(has_steps || self.item_has_recipe_lines(item_id)?)
    }

    /// The ingredient half of [`Self::item_has_recipe`]: lines on the item's
    /// sizes, or on an option offered on it. What the sheet's recipe PREVIEW
    /// can ever show (it lists ingredients, not steps), so what its button
    /// stands for.
    pub fn item_has_recipe_lines(&self, item_id: String) -> Result<bool, CoreError> {
        let catalog = self.catalog()?;
        let Some(item) = catalog.items.iter().find(|i| i.id == item_id) else {
            return Ok(false);
        };
        if !item.recipes.is_empty() {
            return Ok(true);
        }
        let view = catalog.pricing.view_for(item, &catalog.addons);
        let offered: Vec<String> = Self::modifier_groups_in(&catalog, item)
            .into_iter()
            .flat_map(|g| g.options.into_iter().map(|o| o.id))
            .chain(dose::option_ids(&view))
            .collect();
        Ok(recipe::any_option_has_lines(
            &offered,
            &catalog.addons,
            &catalog.pricing,
        ))
    }

    /// Does this cart line have anything a recipe card would print: steps on
    /// its item, or a computed recipe that is not empty, ITS PICKED OPTIONS
    /// INCLUDED (a Pepsi with Diet picked prints "1 pcs Pepsi Diet")? A
    /// combo's line has one when any of its dishes does.
    pub fn cart_line_has_recipe(&self, line: cart::CartLineView) -> Result<bool, CoreError> {
        let catalog = self.catalog()?;
        let dish = |item_id: &str,
                    size: &Option<String>,
                    addons: &[cart::CartAddonView],
                    optionals: &[cart::CartOptionalView]| {
            let Some(item) = catalog.items.iter().find(|i| i.id == item_id) else {
                return false;
            };
            if !item.recipe_steps.is_empty() {
                return true;
            }
            let selections: Vec<cart::AddonSelection> = addons
                .iter()
                .filter(|a| a.dose.is_none())
                .map(|a| cart::AddonSelection {
                    addon_item_id: a.addon_item_id.clone(),
                    qty: a.qty,
                })
                .collect();
            let doses: Vec<dose::DoseSelection> = addons
                .iter()
                .filter_map(|a| {
                    Some(dose::DoseSelection {
                        option_id: a.addon_item_id.clone(),
                        ticks: a.dose?.ticks,
                    })
                })
                .collect();
            let optional_ids: Vec<String> = optionals
                .iter()
                .map(|o| o.optional_field_id.clone())
                .collect();
            !recipe::compute_recipe_dosed(
                item,
                &catalog.addons,
                &catalog.addon_categories,
                &catalog.pricing,
                size.as_deref(),
                &selections,
                &doses,
                &optional_ids,
            )
            .is_empty()
        };
        Ok(if line.kind == menu::KIND_COMBO {
            line.parts
                .iter()
                .any(|p| dish(&p.item_id, &p.size_label, &p.addons, &p.optionals))
        } else {
            dish(
                &line.item_id,
                &line.size_label,
                &line.addons,
                &line.optionals,
            )
        })
    }

    /// One dish's recipe card lines: its ingredients for ONE (size, swaps and
    /// add-ons applied) and its steps. Empty lists when the item has none.
    fn recipe_card(
        &self,
        items: &[menu::MenuItemView],
        item_id: &str,
        size_label: Option<String>,
        addons: &[cart::CartAddonView],
        optionals: &[cart::CartOptionalView],
    ) -> (Vec<String>, Vec<String>) {
        let Some(item) = items.iter().find(|i| i.id == item_id) else {
            return (Vec::new(), Vec::new());
        };
        let selections = addons
            .iter()
            .filter(|a| a.dose.is_none())
            .map(|a| cart::AddonSelection {
                addon_item_id: a.addon_item_id.clone(),
                qty: a.qty,
            })
            .collect();
        // The line's doses as sold, so the card's amounts follow the dial.
        let doses = addons
            .iter()
            .filter_map(|a| {
                Some(dose::DoseSelection {
                    option_id: a.addon_item_id.clone(),
                    ticks: a.dose?.ticks,
                })
            })
            .collect();
        let optional_ids = optionals
            .iter()
            .map(|o| o.optional_field_id.clone())
            .collect();
        let recipe = self
            .compute_recipe_dosed(
                item_id.to_string(),
                size_label,
                selections,
                doses,
                optional_ids,
            )
            .unwrap_or_default()
            .into_iter()
            .map(|r| {
                let qty = format!("{:.2}", r.quantity);
                let qty = qty.trim_end_matches('0').trim_end_matches('.');
                let amount = if r.unit.trim().is_empty() {
                    qty.to_string()
                } else {
                    format!("{qty} {}", r.unit.trim())
                };
                format!("{amount} {}", r.ingredient_name.trim())
            })
            .collect();
        let steps = item
            .recipe_steps
            .iter()
            .map(
                |st| match st.note.as_deref().map(str::trim).filter(|n| !n.is_empty()) {
                    Some(n) => format!("{} — {n}", st.name.trim()),
                    None => st.name.trim().to_string(),
                },
            )
            .collect();
        (recipe, steps)
    }

    /// Shared by [`Self::cart_line_chit`] and [`Self::cart_kitchen_chit`]: one
    /// line, resolved and rendered with the kitchen chit renderer, routed and
    /// worded exactly the same way whichever button asked for it. Same
    /// layout as a whole-cart slip: the order note and the cart-level
    /// kitchen note print once at the top, above this row's own note.
    #[allow(
        clippy::too_many_arguments,
        reason = "the two chit entry points' inputs, passed through"
    )]
    fn build_line_chit(
        &self,
        line: &cart::CartLineView,
        table_id: Option<&str>,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        service_mode: Option<String>,
        width: u32,
        till_brand: receipt::PrinterBrand,
        with_recipe: bool,
        teller: Option<String>,
    ) -> Result<receipt::CartLineChit, CoreError> {
        let order_note = cart::note(&self.store, table_id)?;
        let cart_kitchen_note = cart::kitchen_note(&self.store, table_id)?;
        self.build_line_chit_noted(
            line,
            table_label,
            ticket_ref,
            service_mode,
            width,
            till_brand,
            with_recipe,
            false,
            teller,
            order_note,
            cart_kitchen_note,
        )
    }

    /// [`Self::build_line_chit`] with the two cart-level notes handed in, for a
    /// caller whose cart is already gone (Charge clears it).
    #[allow(
        clippy::too_many_arguments,
        reason = "the chit entry points' inputs, passed through"
    )]
    fn build_line_chit_noted(
        &self,
        line: &cart::CartLineView,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        service_mode: Option<String>,
        width: u32,
        till_brand: receipt::PrinterBrand,
        with_recipe: bool,
        reprint: bool,
        teller: Option<String>,
        order_note: Option<String>,
        cart_kitchen_note: Option<String>,
    ) -> Result<receipt::CartLineChit, CoreError> {
        let loc = self.current_locale();
        let at = timefmt::format(
            &self.store,
            &self.corrected_now().rfc3339(),
            timefmt::TimeStyle::Time,
            &loc,
        );
        let mut slip = receipt::slip_for_cart_line(
            line,
            table_label,
            ticket_ref,
            at,
            teller,
            order_note,
            cart_kitchen_note,
            service_mode,
            &loc,
        );
        let mut labels = self.kitchen_chit_labels();
        // A chit sent again by hand says so, so the kitchen never cooks it twice.
        if reprint {
            labels.heading = i18n::tr(&loc, "kitchen.chit_heading_reprint");
        }
        if with_recipe {
            labels.heading = i18n::tr(&loc, "kitchen.recipe_heading");
            let items = menu::menu_items(&self.store, &loc).unwrap_or_default();
            // The slip's dishes are the line's own (one) or its combo's parts,
            // in order — see `receipt::slip_items_for_cart_line`.
            if line.kind == menu::KIND_COMBO {
                for (dish, part) in slip.items.iter_mut().zip(&line.parts) {
                    (dish.recipe, dish.steps) = self.recipe_card(
                        &items,
                        &part.item_id,
                        part.size_label.clone(),
                        &part.addons,
                        &part.optionals,
                    );
                }
            } else if let Some(dish) = slip.items.first_mut() {
                (dish.recipe, dish.steps) = self.recipe_card(
                    &items,
                    &line.item_id,
                    line.size_label.clone(),
                    &line.addons,
                    &line.optionals,
                );
            }
        }

        // A combo's chit goes where its first item goes (each item routes to
        // its own station when the round fires; this is the early copy).
        let routed_item = line
            .parts
            .first()
            .map(|p| p.item_id.clone())
            .unwrap_or_else(|| line.item_id.clone());
        let category_id = menu::menu_items(&self.store, &loc)
            .ok()
            .and_then(|items| items.into_iter().find(|i| i.id == routed_item))
            .and_then(|i| i.category_id);
        let (stations, routes) = self.chit_routing();
        let routes = routes.unwrap_or_else(|| madar_api::models::StationRoutes {
            categories: vec![],
            items: vec![],
        });
        let target =
            kds::resolve_chit_printer(&routed_item, category_id.as_deref(), &routes, &stations);

        let brand = match target.brand.as_deref() {
            Some("star") if !target.is_till() => receipt::PrinterBrand::Star,
            Some(_) if !target.is_till() => receipt::PrinterBrand::Epson,
            _ => till_brand,
        };
        Ok(receipt::CartLineChit {
            preview: receipt::kitchen_slip_preview(&slip, &labels, width),
            bytes: self.raster_kitchen_slip_with(&slip, &labels, brand, target.is_till()),
            chit: slip,
            target,
        })
    }

    /// The branch's kitchen stations, and its routes when this till KNOWS them
    /// (the synced row carries `kitchen_routes`, or a fill stored it); `None`
    /// = unknown (an older backend), which is not the same as "no routes".
    fn chit_routing(
        &self,
    ) -> (
        Vec<kds::KdsStationView>,
        Option<madar_api::models::StationRoutes>,
    ) {
        let stations: Vec<kds::KdsStationView> = self
            .branch_field::<Vec<madar_api::models::KitchenStation>>(branch_reads::F_STATIONS)
            .ok()
            .and_then(|s| s.value())
            .unwrap_or_default()
            .iter()
            .map(kds::station_view)
            .collect();
        let routes = self
            .branch_field::<madar_api::models::StationRoutes>(kds::F_ROUTES)
            .ok()
            .and_then(|s| s.value());
        (stations, routes)
    }

    /// The kitchen chits a counter sale prints by itself after its receipt:
    /// one routed chit per kitchen-bound line, built exactly as
    /// [`Self::cart_line_chit`] builds one (same bytes, same routing). A
    /// combo's dishes each go to their own printer, as on a table's round;
    /// those for one printer share its chit.
    ///
    /// Empty when the rule is off for this till ([`kds::auto_chits_on`]: the
    /// branch's effective `kitchen_chit_print` row key under this till's
    /// override) or the branch's routing mode takes no paper
    /// ([`kds::kitchen_bound_target`]).
    ///
    /// Takes the line VIEWS, not the cart: Charge clears the cart, so the host
    /// reads the lines and the two cart-level notes just before it, and asks
    /// for the chits once the sale has landed. Local only, changes nothing.
    ///
    /// `sold_by`: the person picked as serving; the chit names them.
    /// `reprint`: the Done card's Kitchen reprint (a tap for a lost or smudged
    /// chit): the same chits under a heading that says they are a reprint.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn auto_kitchen_chits(
        &self,
        lines: Vec<cart::CartLineView>,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        dine_in: bool,
        order_note: Option<String>,
        kitchen_note: Option<String>,
        width: u32,
        till_brand: receipt::PrinterBrand,
        sold_by: Option<String>,
        reprint: bool,
    ) -> Result<Vec<receipt::CartLineChit>, CoreError> {
        let rule = self
            .branch_field::<String>(branch_reads::F_CHIT_PRINT)
            .ok()
            .and_then(|s| s.value());
        if !kds::auto_chits_on(rule.as_deref(), self.kitchen_chit_override_value())
            || lines.is_empty()
        {
            return Ok(vec![]);
        }
        let mode = self
            .branch_field::<String>(branch_reads::F_ROUTING)
            .ok()
            .and_then(|s| s.value());
        if !kds::till_shows_kitchen(mode.as_deref()) {
            return Ok(vec![]);
        }
        let loc = self.current_locale();
        let items = menu::menu_items(&self.store, &loc).unwrap_or_default();
        let (stations, routes) = self.chit_routing();
        let teller = self.chit_teller(sold_by.as_deref());
        let order_note = order_note.filter(|n| !n.trim().is_empty());
        let kitchen_note = kitchen_note.filter(|n| !n.trim().is_empty());
        let mut out = Vec::new();
        let target_of = |item: &str| {
            let category_id = items
                .iter()
                .find(|i| i.id == item)
                .and_then(|i| i.category_id.as_deref());
            kds::kitchen_bound_target(
                mode.as_deref(),
                routes.as_ref(),
                &stations,
                item,
                category_id,
            )
        };
        let mut bound: Vec<cart::CartLineView> = Vec::new();
        for line in lines {
            if line.parts.is_empty() {
                if target_of(&line.item_id).is_some() {
                    bound.push(line);
                }
                continue;
            }
            let mut by_printer: Vec<(kds::ChitPrinterTarget, cart::CartLineView)> = Vec::new();
            for part in &line.parts {
                let Some(target) = target_of(&part.item_id) else {
                    continue;
                };
                match by_printer.iter_mut().find(|(t, _)| *t == target) {
                    Some((_, l)) => l.parts.push(part.clone()),
                    None => {
                        let mut l = line.clone();
                        l.parts = vec![part.clone()];
                        by_printer.push((target, l));
                    }
                }
            }
            bound.extend(by_printer.into_iter().map(|(_, l)| l));
        }
        for line in &bound {
            let dine = line.dine_in.unwrap_or(dine_in);
            out.push(self.build_line_chit_noted(
                line,
                table_label.clone(),
                ticket_ref.clone(),
                service_mode_of(dine),
                width,
                till_brand,
                false,
                reprint,
                teller.clone(),
                order_note.clone(),
                kitchen_note.clone(),
            )?);
        }
        Ok(out)
    }

    /// This till's say on automatic kitchen chits: `follow` (the default: the
    /// branch's rule), `always` or `never`. Device-local, never synced.
    pub fn kitchen_chit_override(&self) -> String {
        self.kitchen_chit_override_value().as_str().to_string()
    }

    fn kitchen_chit_override_value(&self) -> kds::KitchenChitOverride {
        device::load(&self.store)
            .kitchen_chit_override
            .as_deref()
            .and_then(kds::KitchenChitOverride::parse)
            .unwrap_or_default()
    }

    /// Set this till's say on automatic kitchen chits (Settings > Printer):
    /// `follow`, `always` or `never`; anything else is refused.
    pub fn set_kitchen_chit_override(&self, value: String) -> Result<(), CoreError> {
        let parsed =
            kds::KitchenChitOverride::parse(&value).ok_or_else(|| CoreError::Validation {
                field: "kitchen_chit_override".into(),
                detail: "must be follow, always or never".into(),
            })?;
        device::update(&self.store, |c| {
            c.kitchen_chit_override = Some(parsed.as_str().to_string())
        })?;
        Ok(())
    }

    /// The WHOLE cart as ONE continuous kitchen slip — one header, the order
    /// note and the cart-level kitchen note once at the top, then every
    /// line with only its own note. An EXTRA copy for the kitchen: it
    /// changes nothing about checkout/fire printing, and nothing is marked
    /// sent.
    ///
    /// Printed to the device's own till printer — a whole-cart copy is a
    /// backup/manual pass, not a per-station routing decision, so it does
    /// not follow [`kds::resolve_chit_printer`] the way the per-line button
    /// does. ONE slip, ONE cut at the very end, however many lines are on it.
    ///
    /// `sold_by`: the person picked as serving, when the caller holds one —
    /// the slip names them instead of the signed-in person.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn cart_kitchen_chit(
        &self,
        table_id: Option<String>,
        table_label: Option<String>,
        ticket_ref: Option<String>,
        dine_in: bool,
        width: u32,
        till_brand: receipt::PrinterBrand,
        sold_by: Option<String>,
    ) -> Result<receipt::CartKitchenChit, CoreError> {
        let lines = cart::lines(&self.store, table_id.as_deref())?;
        let loc = self.current_locale();
        let at = timefmt::format(
            &self.store,
            &self.corrected_now().rfc3339(),
            timefmt::TimeStyle::Time,
            &loc,
        );
        let teller = self.chit_teller(sold_by.as_deref());
        let order_note = cart::note(&self.store, table_id.as_deref())?;
        let cart_note = cart::kitchen_note(&self.store, table_id.as_deref())?;

        let slip = receipt::KitchenSlip {
            mark: None,
            table_label,
            ticket_ref,
            at,
            teller,
            top_notes: receipt::top_notes(order_note.clone(), cart_note.clone()),
            service_mode: service_mode_of(dine_in),
            items: lines
                .iter()
                .flat_map(|l| {
                    let mut items = receipt::slip_items_for_cart_line(l, &loc);
                    for it in &mut items {
                        it.note =
                            checkout::note_with_mode(it.note.take(), l.dine_in, dine_in, &loc);
                    }
                    items
                })
                .collect(),
        };
        let labels = self.kitchen_chit_labels();
        let preview = receipt::kitchen_slip_preview(&slip, &labels, width);
        let bytes = self.raster_kitchen_slip(&slip, till_brand);
        Ok(receipt::CartKitchenChit {
            slip,
            cart_note,
            bytes,
            preview,
        })
    }

    /// Render a placed order's receipt to printer bytes ready to stream to a
    /// thermal printer. The receipt is rasterized to a 1-bit bitmap (logo +
    /// Arabic, matching the on-screen preview) and wrapped in the brand's raster
    /// protocol — text commands can't drive the raster-only TSP143III. Labels
    /// resolve from the active locale; `store_name` (branch) and `currency` come
    /// from the host. `width` (a character count) is retained for API stability;
    /// the raster width now comes from the device's paper config
    /// (`DeviceConfig::paper_dots` — 384 dots for a 58 mm Bluetooth portable, 576
    /// for a 72 mm LAN head). Pair with `send_to_printer`.
    pub fn render_receipt(
        &self,
        receipt: checkout::ReceiptView,
        store_name: String,
        currency: String,
        width: u32,
        brand: receipt::PrinterBrand,
    ) -> Vec<u8> {
        // Every printed time is formatted in the BRANCH zone (a Cairo store prints
        // Cairo time even on a device set to another zone) — via `labels.tz`.
        let tz = timefmt::branch_tz(&self.store);
        let loc = self.current_locale();
        let tr = |k: &str| i18n::tr(&loc, k);
        // The VAT line reads "VAT (14%)" everywhere, at the bill's OWN frozen
        // rate — never today's policy, so a reprint of an older sale still
        // shows the rate that actually applied to it.
        let vat_word = tr("receipt.vat");
        let vat_label = receipt::vat_label(&vat_word, receipt.tax_rate);
        // Raster width + cut come from the device's paper config, not the host —
        // a 58 mm Bluetooth portable renders 384 dots with no cut, a 72 mm LAN
        // head renders 576 dots with a partial cut.
        let cfg = device::load(&self.store);
        // Free prints the footer whatever the device chose (the stored flags stay).
        let (stub, get_madar) = if EDITION {
            (false, false)
        } else {
            cfg.receipt_footer(self.receipt_footer_locked())
        };
        let ctx = receipt::EscPosCtx {
            store_name,
            currency,
            width,
            labels: receipt::ReceiptLabels {
                order: tr("receipt.order"),
                reference: tr("receipt.ref"),
                voided: tr("receipt.voided"),
                delivery: tr("receipt.delivery"),
                channel_in_mall: tr("delivery.in_mall"),
                channel_outside: tr("delivery.outside"),
                customer: tr("receipt.customer"),
                phone: tr("receipt.phone"),
                address: tr("receipt.address"),
                zone: tr("receipt.zone"),
                delivery_ref: tr("receipt.delivery_ref"),
                payment_hint: tr("receipt.payment_hint"),
                notes: tr("receipt.notes"),
                subtotal: tr("order.subtotal"),
                discount: tr("order.discount"),
                service_charge: tr("order.service_charge"),
                tax: vat_label.clone(),
                vat_included: vat_label,
                prices_include_vat: receipt::vat_label(
                    &tr("receipt.prices_include_vat"),
                    receipt.tax_rate,
                ),
                service_waived: tr("receipt.service_waived"),
                delivery_fee: tr("receipt.delivery_fee"),
                total: tr("order.total"),
                tip: tr("order.tip"),
                cash: tr("receipt.cash"),
                change: tr("order.change"),
                payment: tr("receipt.payment"),
                teller: tr("receipt.teller"),
                served_by: tr("receipt.served_by"),
                queued: tr("order.queued_hint"),
                pickup: tr("charge.pickup"),
                dine_in: tr("charge.dine_in"),
                thank_you: self.receipt_footer(),
                powered_by: stub.then(|| tr("receipt.powered_by")),
                get_madar,
                track_caption: tr("receipt.track_order"),
                // The order flow's tracking QR: derived on the till with no
                // network, so it prints on a sale rung offline too.
                track_url: self.order_flow_track_url_of_order(&receipt.local_order_id),
                locale: loc.clone(),
                tz,
            },
        };
        // Logo bytes were cached (online) into the blob store by the branch fetch;
        // read-through here so printing stays offline-capable. None → name-only header.
        let logo = self
            .store
            .blob_get(checkout::KEY_ORG_LOGO_PNG)
            .ok()
            .flatten();
        let bitmap = render::render_receipt(&receipt, &ctx, logo.as_deref(), cfg.paper_dots());
        receipt::raster_for(brand, &bitmap, cfg.printer_has_cutter())
    }

    /// The line printed at the foot of a customer receipt: the org's own
    /// footer from the dashboard, or the localized "Thank you!" when none is
    /// set. Local read only — prints offline.
    pub fn receipt_footer(&self) -> String {
        self.store
            .kv_get(checkout::KEY_ORG_RECEIPT_FOOTER)
            .ok()
            .flatten()
            .map(|f| f.trim().to_string())
            .filter(|f| !f.is_empty())
            .unwrap_or_else(|| i18n::tr(&self.current_locale(), "receipt.thank_you"))
    }

    /// Cash-drawer kick bytes for the chosen printer dialect — send via
    /// `send_to_printer` right after a CASH sale's receipt so the till pops.
    /// Caller gates on `receipt.is_cash` (and skips it on reprints).
    pub fn cash_drawer_kick(&self, brand: receipt::PrinterBrand) -> Vec<u8> {
        receipt::drawer_kick_for(brand)
    }

    /// Render the shift report (Z-report) to printer bytes — rasterized like
    /// `render_receipt` (text commands can't drive the TSP143III). `width` is
    /// retained for API stability; the raster width comes from the device's paper
    /// config (`DeviceConfig::paper_dots`). Pair with `send_to_printer`.
    pub fn render_till_report(
        &self,
        mut report: till::TillReportView,
        store_name: String,
        currency: String,
        width: u32,
        brand: receipt::PrinterBrand,
        mut orders: Vec<orders::OrderSummaryView>,
    ) -> Vec<u8> {
        let _ = width;
        for o in &mut orders {
            o.payment_label = self.payment_method_label(std::mem::take(&mut o.payment_label));
        }
        // `report.printed_at` came from whenever this report was fetched or
        // cached — reprinting the same held state later kept showing that
        // stale moment. This call IS the print, so it gets the actual instant.
        report.printed_at = self.corrected_now().rfc3339();
        // Every printed time (header, order rows, cash moves) is formatted in the
        // BRANCH zone via `labels.tz` — none prints in a raw offset.
        let tz = timefmt::branch_tz(&self.store);
        let loc = self.current_locale();
        let tr = |k: &str| i18n::tr(&loc, k);
        // The shift's VAT total is at the branch's CURRENT rate — a Z report
        // is a per-shift aggregate, not one bill, so there is no single
        // frozen rate to freeze it at.
        let tax_rate = self.current_session().map(|s| s.tax_rate).unwrap_or(0.0);
        let labels = receipt::TillReportLabels {
            title: tr("till.report_title"),
            business_date: tr("till.business_date"),
            printed_at: tr("till.printed_at"),
            teller: tr("till.teller"),
            opened: tr("till.opened_at"),
            closed: tr("tills.closed"),
            interim: tr("till.interim"),
            payments: tr("till.payments"),
            orders: tr("till.orders"),
            total_collected: tr("till.total_collected"),
            drawer_ops: tr("till.drawer_ops"),
            cash_in: tr("till.cash_in"),
            cash_out: tr("till.cash_out"),
            cash_recon: tr("till.cash_recon"),
            opening: tr("till.opening_cash"),
            opening_mismatch: tr("till.opening_mismatch"),
            opening_reason: tr("till.opening_reason_label"),
            expected: tr("till.expected_cash"),
            actual: tr("till.counted_cash"),
            not_closed: tr("till.not_closed"),
            difference: tr("till.difference"),
            short_by: tr("till.drawer_short"),
            over_by: tr("till.drawer_over"),
            voided: tr("history.voided"),
            refunds: tr("till.refunds"),
            refunds_cash: tr("till.refunds_cash"),
            cash_in_refunded: tr("till.cash_in_refunded"),
            total_tax: receipt::vat_label(&tr("till.total_tax"), tax_rate),
            total_service: tr("till.total_service"),
            service_waived: tr("till.service_waived"),
            transactions: tr("till.transactions"),
            end_of_report: tr("till.end_of_report"),
            locale: loc.clone(),
            tz,
        };
        let cfg = device::load(&self.store);
        let bitmap = render::render_till_report(
            &report,
            &store_name,
            &currency,
            &labels,
            &orders,
            cfg.paper_dots(),
        );
        receipt::raster_for(brand, &bitmap, cfg.printer_has_cutter())
    }
}

// ── catalog reads (sync; serve the local mirror, always succeed offline) ─────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Themed style (icon key + gradient palette) for a category/item name —
    /// the host maps `icon` to a glyph and paints the gradient. Pure; mirrors
    /// Flutter's `CatStyle.of`. `dark` picks the dark-mode palette.
    pub fn category_style(&self, name: String, dark: bool) -> catstyle::CatStyleView {
        catstyle::category_style(&name, dark)
    }

    /// The parsed + projected catalog for the CURRENT locale — built once,
    /// then served from the cache until `refresh_catalog` invalidates it (or
    /// the locale changes). Every read path shares this snapshot, so a toggle
    /// in the customization sheet or a grid reload no longer re-parses the kv
    /// JSON mirrors.
    fn catalog(&self) -> Result<Arc<CatalogSnapshot>, CoreError> {
        let locale = self.current_locale();
        let built_at = {
            let cache = self.catalog_cache.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(cached) = cache.as_ref().filter(|c| c.locale == locale) {
                return Ok(cached.clone());
            }
            self.catalog_gen.load(std::sync::atomic::Ordering::SeqCst)
        };
        // Build OUTSIDE the lock — parsing a large menu takes milliseconds and
        // must not block concurrent cached readers. A racing rebuild is benign
        // (same inputs; last write wins); a pull that rewrote the menu while
        // this one built is not: its invalidation moved the generation, and
        // this build is then never cached (it served old prices until the
        // next feed change).
        // Resolve cached image paths HERE (one pass per snapshot) so the host
        // never does per-cell FFI on the catalog grid.
        // A picture comes from the synced row's content hash first — the file
        // the branch's asset bundle (one tar per branch) delivered — and only
        // then from the legacy per-URL image cache. Reading the legacy cache
        // alone left every asset-pipeline image (a menu uploaded after the
        // WebP rework) blank even though its file was on disk.
        let item_hashes = self.synced_image_hashes("menu_item");
        let mut items = menu::menu_items(&self.store, &locale)?;
        for item in &mut items {
            item.local_image_path = item_hashes
                .get(&item.id)
                .and_then(|h| self.local_path_for_hash(h.clone()))
                .or_else(|| {
                    item.image_url
                        .as_deref()
                        .and_then(|u| self.images.path_if_cached(u))
                });
        }
        for step in items.iter_mut().flat_map(|i| i.recipe_steps.iter_mut()) {
            step.local_animation_path = step
                .animation_url
                .as_deref()
                .map(|u| self.animation_absolute_url(u))
                .and_then(|u| self.animations.path_if_cached(&u));
        }
        let unified = menu::unified_doc(&self.store);
        // An item the unified catalogue lists with no group has none attached:
        // a legacy slot on it is a group deleted since (the legacy view keeps
        // soft-deleted groups), and must never make a pick required on the
        // sheet, the combo sheet or the staff comp. The legacy offer of
        // unslotted add-ons stays (the per-item fallback rule).
        if let Some(doc) = &unified {
            for item in &mut items {
                if doc.lists_without_groups(&item.id) {
                    item.addon_slots.clear();
                }
            }
        }
        let categories = self.categories_with_their_pictures(&locale, &items)?;
        // The menu's order, for every read of this snapshot: by category in
        // the manager's order, then A to Z in this till's language (the
        // server's order is the English reader's; madar-shared's rule).
        menu::in_menu_order(&mut items, &categories);
        let snapshot = Arc::new(CatalogSnapshot {
            categories,
            addons: menu::addons(&self.store, &locale)?,
            addon_categories: menu::addon_categories(&self.store)?,
            unified,
            pricing: catalog_pricing::PricingMirror::load(&self.store),
            combos: menu::combos(&self.store, &locale)?,
            meals: menu::meals(&self.store)?,
            deals: deals::rules(&self.store, &locale),
            locale,
            items,
        });
        #[cfg(test)]
        if let Some(hook) = self
            .catalog_build_hook
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()
        {
            hook(self);
        }
        let mut cache = self.catalog_cache.lock().unwrap_or_else(|e| e.into_inner());
        if self.catalog_gen.load(std::sync::atomic::Ordering::SeqCst) == built_at {
            *cache = Some(snapshot.clone());
        }
        Ok(snapshot)
    }

    /// Drop the parsed snapshot — called after anything that rewrites the kv
    /// catalog mirrors or the on-disk image cache. The next read re-projects.
    /// `entity id → image_hash` for one synced row type on this device's branch
    /// (empty before the first snapshot, or when no branch is bound).
    fn synced_image_hashes(&self, ty: &str) -> std::collections::HashMap<String, String> {
        let Ok(branch) = self.session_branch_id() else {
            return Default::default();
        };
        self.store
            .with_conn(|c| {
                let mut st =
                    c.prepare("SELECT id, data FROM sync_rows WHERE branch_id=?1 AND type=?2")?;
                let rows = st
                    .query_map(rusqlite::params![branch, ty], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                    })?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .unwrap_or_default()
            .into_iter()
            .filter_map(|(id, data)| {
                let v: serde_json::Value = serde_json::from_str(&data).ok()?;
                let h = v.get("image_hash")?.as_str()?.to_string();
                (!h.is_empty()).then_some((id, h))
            })
            .collect()
    }

    /// Each category with the picture the server resolved for it, found on
    /// this device: the catalogue kind to draw, or the file of the shop's
    /// upload or of the item whose picture stands for the category.
    ///
    /// The server's answer comes from the feed's `category` row when that
    /// row carries one (it is re-sent within seconds of any change that can
    /// move the picture: the shop's pick, an upload, an item gaining or
    /// losing a picture), else from the list the last catalogue refresh
    /// read. The till decides nothing here: no matching runs on the device.
    fn categories_with_their_pictures(
        &self,
        locale: &str,
        items: &[menu::MenuItemView],
    ) -> Result<Vec<menu::CategoryView>, CoreError> {
        use menu::CategoryPicture as P;
        let (mut categories, mut listed) = menu::categories_with_pictures(&self.store, locale)?;
        let synced = self.synced_category_pictures();
        for c in &mut categories {
            let row = synced.get(&c.id);
            let picture = row
                .and_then(|(picture, _)| picture.clone())
                .or_else(|| listed.remove(&c.id));
            let Some(picture) = picture else { continue };
            c.image_source.clone_from(&picture.source);
            c.image_catalog_key = picture.drawable_key();
            c.local_image_path = match picture.source.as_str() {
                P::OVERRIDE_UPLOAD => picture
                    .image_hash
                    .clone()
                    // The row's own `image_hash` is the same file.
                    .or_else(|| row.and_then(|(_, own)| own.clone()))
                    .and_then(|h| self.local_path_for_hash(h))
                    .or_else(|| {
                        c.image_url
                            .as_deref()
                            .and_then(|u| self.images.path_if_cached(u))
                    }),
                P::ITEM => picture
                    .item_id
                    .as_deref()
                    .and_then(|id| items.iter().find(|i| i.id == id))
                    .and_then(|i| i.local_image_path.clone()),
                _ => None,
            };
        }
        Ok(categories)
    }

    /// `category id → (the picture the server resolved, the row's own
    /// image_hash)` from the feed's `category` rows on this device's branch.
    /// A row from a server older than the feature has no picture.
    fn synced_category_pictures(
        &self,
    ) -> std::collections::HashMap<String, (Option<menu::CategoryPicture>, Option<String>)> {
        let Ok(branch) = self.session_branch_id() else {
            return Default::default();
        };
        self.store
            .with_conn(|c| {
                let mut st = c.prepare(
                    "SELECT id, data FROM sync_rows WHERE branch_id=?1 AND type='category'",
                )?;
                let rows = st
                    .query_map(rusqlite::params![branch], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                    })?
                    .collect::<Result<Vec<_>, _>>()?;
                Ok(rows)
            })
            .unwrap_or_default()
            .into_iter()
            .filter_map(|(id, data)| {
                let v: serde_json::Value = serde_json::from_str(&data).ok()?;
                let picture = v
                    .get("resolved_image")
                    .and_then(menu::CategoryPicture::from_value);
                let own = v
                    .get("image_hash")
                    .and_then(|h| h.as_str())
                    .filter(|h| !h.is_empty())
                    .map(str::to_string);
                Some((id, (picture, own)))
            })
            .collect()
    }

    /// The art of a kind of the built-in catalogue of category pictures, as
    /// SVG text (one ink, meant to be tinted), or `None` for a kind this
    /// build does not hold. Compiled in with madar-shared's `madar-catalog`,
    /// so it is there with no network and matches the tag the core pins.
    pub fn category_art(&self, key: String) -> Option<String> {
        madar_catalog::category_image::art(&key).map(str::to_string)
    }

    fn invalidate_catalog_cache(&self) {
        let mut cache = self.catalog_cache.lock().unwrap_or_else(|e| e.into_inner());
        self.catalog_gen
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        *cache = None;
    }

    pub fn list_menu_items(&self) -> Result<Vec<menu::MenuItemView>, CoreError> {
        let catalog = self.catalog()?;
        // A combo is on the grid only while the till can sell it: the POS
        // switch on at this branch (§11), inside a window, every required
        // slot with something to pick. Judged at each read, on the branch's
        // clock; the sheet judges again when it opens.
        let at = self.combo_at(&catalog);
        Ok(catalog
            .items
            .iter()
            .filter(|i| i.kind != menu::KIND_COMBO || self.combo_on_sale(&catalog, &i.id, &at))
            .cloned()
            .collect())
    }
    pub fn list_categories(&self) -> Result<Vec<menu::CategoryView>, CoreError> {
        Ok(self.catalog()?.categories.clone())
    }
    pub fn list_addon_catalog(&self) -> Result<Vec<menu::AddonItemView>, CoreError> {
        Ok(self.catalog()?.addons.clone())
    }

    pub fn list_payment_methods(&self) -> Result<Vec<menu::PaymentMethodView>, CoreError> {
        menu::payment_methods(&self.store, &self.current_locale())
    }
    pub fn list_discounts(&self) -> Result<Vec<menu::DiscountView>, CoreError> {
        menu::discounts(&self.store, &self.current_locale())
    }
}

// ── cart (sync; client-only order state, offline-safe, kv-persisted) ──────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// The current cart lines (empty when none).
    pub fn cart_lines(
        &self,
        table_id: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        cart::lines(&self.store, table_id.as_deref())
    }
    /// Add one unit of a menu item (merges into the matching line).
    ///
    /// The price is resolved HERE from the cached catalog, exactly as
    /// `cart_add_configured` does — an item has no price of its own, so a
    /// sizeless tap charges the LOWEST size price, which is the number the grid
    /// tile shows. `unit_price_minor` is what the host had on screen and is used
    /// only when the item is no longer in the catalog at all; trusting it
    /// otherwise would charge a stale mirror that a mid-edit resync had already
    /// superseded, and would disagree with what the server charges for the same
    /// tap.
    pub fn cart_add(
        &self,
        table_id: Option<String>,
        item_id: String,
        name: String,
        unit_price_minor: i64,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        self.tap_gate()?;
        let resolved = self.catalog().ok().and_then(|catalog| {
            let item = catalog.items.iter().find(|i| i.id == item_id)?;
            Some(cart::resolve_line(
                item,
                &catalog.addons,
                &catalog.pricing,
                None,
                &[],
                &[],
                1,
                None,
            ))
        });
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let lines = match resolved {
            Some(line) => cart::add_resolved(&self.store, table_id.as_deref(), line)?,
            None => cart::add(
                &self.store,
                table_id.as_deref(),
                &item_id,
                &name,
                unit_price_minor,
            )?,
        };
        self.lines_with_deals_settled(table_id.as_deref(), lines)
    }
    /// The lines after a change, with every staff-drink mark re-decided first:
    /// a new size, add-on or quantity recomputes the comp, and a line that
    /// stopped being eligible loses its mark (`take_staff_drink_notices` says
    /// why). Free when nothing is marked.
    fn lines_with_staff_marks_settled(
        &self,
        table_id: Option<&str>,
        lines: Vec<cart::CartLineView>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        // The deals first: a line that left a deal may be marked again, and
        // a deal never sits beside a staff drink (contract §1.2).
        let lines = self.lines_with_deals_settled(table_id, lines)?;
        if lines.iter().all(|l| l.staff_drink.is_none()) {
            return Ok(lines);
        }
        self.refresh_staff_marks(table_id);
        cart::lines(&self.store, table_id)
    }
    /// Add a CONFIGURED line (size + addons + optionals + notes). The core
    /// resolves the charged prices from the cached catalog (size unit price;
    /// addon swap-delta vs additive; optional prices) and merges identical
    /// configs. `addons` carry the chosen ids + quantities; the prices are
    /// resolved here, not trusted from the host.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn cart_add_configured(
        &self,
        table_id: Option<String>,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
        notes: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        self.cart_add_configured_dosed(
            table_id,
            item_id,
            size_label,
            addons,
            vec![],
            optional_field_ids,
            qty,
            notes,
        )
    }
    /// [`Self::cart_add_configured`] with the doses someone dialled on the
    /// item sheet's wheels ([`Self::list_item_doses`]). A dose `doses` does
    /// not name is made at the size's own amount; a dialled zero is kept on
    /// the line and sent with the order, so the server makes the drink
    /// without instead of at the default.
    #[allow(
        clippy::too_many_arguments,
        reason = "mirrored 1:1 by the generated host bindings"
    )]
    pub fn cart_add_configured_dosed(
        &self,
        table_id: Option<String>,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        doses: Vec<dose::DoseSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
        notes: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        self.tap_gate()?;
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        let line = cart::resolve_line_dosed(
            item,
            &catalog.addons,
            &catalog.pricing,
            size_label,
            &addons,
            &doses,
            &optional_field_ids,
            qty,
            notes,
        );
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let lines = cart::add_resolved(&self.store, table_id.as_deref(), line)?;
        self.lines_with_deals_settled(table_id.as_deref(), lines)
    }
    /// The item's DOSES for a line of `size_label`: what the item sheet's
    /// wheels show under the sizes (`dose.rs`). Each carries every stop the
    /// wheel can rest on, ready to show, and where it starts for that size.
    /// Empty for an item with no dose group, and for every item of a menu
    /// from a server that sends no dose rule.
    pub fn list_item_doses(
        &self,
        item_id: String,
        size_label: Option<String>,
    ) -> Result<Vec<dose::ItemDoseView>, CoreError> {
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        let view = catalog.pricing.view_for(item, &catalog.addons);
        let unified = catalog
            .unified
            .as_ref()
            .and_then(|doc| doc.groups_for(&item.id))
            .unwrap_or_default();
        Ok(dose::item_doses(
            &view,
            &catalog.addons,
            &unified,
            &catalog.locale,
            size_label.as_deref(),
        ))
    }
    /// EDIT a configured line: resolve the new configuration, then swap it in
    /// for `line_key` in one write. Anything that fails — an item no longer on
    /// the menu, a line already gone from the cart — fails BEFORE the cart is
    /// touched, so the original line is still there to try again with.
    #[allow(clippy::too_many_arguments)]
    pub fn cart_replace_configured(
        &self,
        table_id: Option<String>,
        line_key: String,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
        notes: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        self.cart_replace_configured_dosed(
            table_id,
            line_key,
            item_id,
            size_label,
            addons,
            vec![],
            optional_field_ids,
            qty,
            notes,
        )
    }
    /// [`Self::cart_replace_configured`] with the doses someone dialled
    /// (see [`Self::cart_add_configured_dosed`]).
    #[allow(clippy::too_many_arguments)]
    pub fn cart_replace_configured_dosed(
        &self,
        table_id: Option<String>,
        line_key: String,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        doses: Vec<dose::DoseSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
        notes: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        let line = cart::resolve_line_dosed(
            item,
            &catalog.addons,
            &catalog.pricing,
            size_label,
            &addons,
            &doses,
            &optional_field_ids,
            qty,
            notes,
        );
        let lines = cart::replace_resolved(&self.store, table_id.as_deref(), &line_key, line)?;
        self.lines_with_staff_marks_settled(table_id.as_deref(), lines)
    }
    /// What a configured line would cost — the item sheet's figures, its price
    /// breakdown and its summary words, all from the resolver the add uses.
    /// Adds nothing.
    pub fn preview_configured_line(
        &self,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
    ) -> Result<cart::LinePreviewView, CoreError> {
        self.preview_configured_line_dosed(
            item_id,
            size_label,
            addons,
            vec![],
            optional_field_ids,
            qty,
        )
    }
    /// [`Self::preview_configured_line`] with the doses someone dialled: the
    /// sheet's live price as the wheel turns.
    pub fn preview_configured_line_dosed(
        &self,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        doses: Vec<dose::DoseSelection>,
        optional_field_ids: Vec<String>,
        qty: i64,
    ) -> Result<cart::LinePreviewView, CoreError> {
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        Ok(cart::preview_configured(
            item,
            &catalog.addons,
            &catalog.pricing,
            size_label,
            &addons,
            &doses,
            &optional_field_ids,
            qty,
        ))
    }
    /// "Bill so far" under a round: what the bill already carries plus what
    /// this round adds, both as subtotals (the ticket view prices nothing
    /// else). Summed here so the cart footer shows a figure, not arithmetic.
    pub fn cart_bill_so_far_minor(
        &self,
        table_id: Option<String>,
        ticket_subtotal_minor: i64,
    ) -> Result<i64, CoreError> {
        let totals = self.cart_totals(table_id)?;
        Ok(ticket_subtotal_minor.saturating_add(totals.subtotal_minor))
    }
    /// Active addons offered for an item, with their CHARGED price resolved (swap
    /// delta / full) — the customization sheet groups these by `addon_type`.
    pub fn list_item_addons(&self, item_id: String) -> Result<Vec<cart::ItemAddonView>, CoreError> {
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        Ok(cart::item_addons(item, &catalog.addons, &catalog.pricing))
    }
    /// The item's MODIFIER GROUPS — the grouped (unified-model) projection of
    /// `list_item_addons` + the item's priced optionals: slot-configured groups
    /// keep their min/max/required, unslotted addon types get default groups
    /// (milk single-select by convention), optionals surface as one
    /// `Optional`-kind group. Charged prices use the same swap-delta rules as
    /// the flat sheet, so rendering by groups instead of types changes nothing
    /// about the money. Works offline (pure projection over the mirrored catalog).
    pub fn list_item_modifier_groups(
        &self,
        item_id: String,
    ) -> Result<Vec<cart::ModifierGroupView>, CoreError> {
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        Ok(Self::modifier_groups_in(&catalog, item))
    }
    /// An item's modifier groups over one catalog snapshot (see
    /// [`Self::list_item_modifier_groups`]).
    pub(crate) fn modifier_groups_in(
        catalog: &CatalogSnapshot,
        item: &menu::MenuItemView,
    ) -> Vec<cart::ModifierGroupView> {
        // Prefer the UNIFIED mirror (`/catalog/sync`, the new modifier model) —
        // authoritative grouping/naming/constraints from the backend. Absent
        // (old backend / pre-backfill org / item not present) ⇒ the legacy
        // projection over the mirrored flat streams, same view shape.
        if let Some(unified) = catalog
            .unified
            .as_ref()
            .and_then(|doc| doc.groups_for(&item.id))
        {
            return cart::item_modifier_groups_unified(
                item,
                &catalog.addons,
                &catalog.pricing,
                unified,
                &catalog.locale,
            );
        }
        // Listed in the unified menu with NO group: nothing is attached, and
        // the sheet offers nothing. The legacy projection below reads an item
        // with no allow-list as "every add-on the shop has", so a drink with
        // no choices at all (a lemonade) opened with the shop's coffee beans
        // and extras on it (Sash, 2026-12-04). It stays for a menu the
        // unified mirror does not cover (an older server, an item it lacks).
        if catalog
            .unified
            .as_ref()
            .is_some_and(|doc| doc.lists_without_groups(&item.id))
        {
            return Vec::new();
        }
        cart::item_modifier_groups(item, &catalog.addons, &catalog.pricing)
    }
    /// Check a selection against the item's group constraints (min/max/required).
    /// Empty result = valid; each entry is one violated group for inline display.
    /// Hosts call this before `cart_add_configured` (which itself stays lenient —
    /// enforcement is a UI concern, resolving stays defensive).
    pub fn validate_item_selections(
        &self,
        item_id: String,
        addons: Vec<cart::AddonSelection>,
        optional_field_ids: Vec<String>,
    ) -> Result<Vec<cart::GroupViolationView>, CoreError> {
        let groups = self.list_item_modifier_groups(item_id)?;
        Ok(cart::validate_group_selections(
            &groups,
            &addons,
            &optional_field_ids,
        ))
    }
    /// Live recipe preview for the current selection (size + addons + optionals).
    /// Pure projection over the mirrored catalog, so the customization sheet can
    /// recompute on every toggle, online or offline. Mirrors the Flutter teller
    /// app: base by size, milk/coffee swaps, additive addons (× qty), and
    /// optional-field ingredient contributions.
    pub fn compute_recipe(
        &self,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        optional_field_ids: Vec<String>,
    ) -> Result<Vec<recipe::ComputedRecipeLineView>, CoreError> {
        self.compute_recipe_dosed(item_id, size_label, addons, vec![], optional_field_ids)
    }
    /// [`Self::compute_recipe`] with the doses someone dialled: the dose
    /// option's ingredients follow the amount.
    pub fn compute_recipe_dosed(
        &self,
        item_id: String,
        size_label: Option<String>,
        addons: Vec<cart::AddonSelection>,
        doses: Vec<dose::DoseSelection>,
        optional_field_ids: Vec<String>,
    ) -> Result<Vec<recipe::ComputedRecipeLineView>, CoreError> {
        let catalog = self.catalog()?;
        let item = catalog
            .items
            .iter()
            .find(|i| i.id == item_id)
            .ok_or_else(|| CoreError::Validation {
                field: "item".into(),
                detail: "unknown item".into(),
            })?;
        Ok(recipe::compute_recipe_dosed(
            item,
            &catalog.addons,
            &catalog.addon_categories,
            &catalog.pricing,
            size_label.as_deref(),
            &addons,
            &doses,
            &optional_field_ids,
        ))
    }
    /// Set a line's absolute quantity (by its key); `qty <= 0` removes the line.
    pub fn cart_set_qty(
        &self,
        table_id: Option<String>,
        item_id: String,
        qty: i64,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        // Taking a line off is never refused; adding to one waits for the
        // tap's answer like any other add.
        if qty > 0 {
            self.tap_gate()?;
        }
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let lines = cart::set_qty(&self.store, table_id.as_deref(), &item_id, qty)?;
        self.let_go_if_emptied(table_id.as_deref(), &lines)?;
        self.lines_with_staff_marks_settled(table_id.as_deref(), lines)
    }
    /// Remove a line entirely (stashed for undo — see `cart_restore_removed`).
    pub fn cart_remove(
        &self,
        table_id: Option<String>,
        item_id: String,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let lines = cart::remove(&self.store, table_id.as_deref(), &item_id)?;
        self.let_go_if_emptied(table_id.as_deref(), &lines)?;
        self.lines_with_deals_settled(table_id.as_deref(), lines)
    }

    /// A cart resumed from a held order just lost its last line: that is
    /// emptying it (queue rule 9), so the order goes back on the strip as it
    /// was parked and the cart stops naming it. The Undo stash goes too: the
    /// parked order holds those lines, and restoring them into a fresh cart
    /// would be a second copy of the same order.
    fn let_go_if_emptied(
        &self,
        ctx: cart::Ctx<'_>,
        lines: &[cart::CartLineView],
    ) -> Result<(), CoreError> {
        if !lines.is_empty() || cart::draft_in_hand(&self.store, ctx).is_none() {
            return Ok(());
        }
        self.release_draft_in(ctx);
        let mut meta = cart::meta(&self.store, ctx)?;
        meta.draft_id = None;
        cart::set_meta(&self.store, ctx, &meta)?;
        cart::forget_last_removed(&self.store, ctx)?;
        Ok(())
    }

    /// Bring the held queue back in line with the carts. Boot, the strip and
    /// the close warning all run it first, so the strip and the close can never
    /// disagree, a device that never restarts still heals, and a device
    /// upgraded from a build with the bugs cleans itself up on its first start.
    ///
    /// An order only the close can see (`held::stranded`: claimed here, held
    /// by no cart with lines) is cleared: it came out of a cart that was sold,
    /// emptied or unhooked without the order being settled, so showing it
    /// again would only invite ringing it twice. Its table, if any, goes back
    /// to the room. Each one is logged for support (`held_cleanup_log`).
    fn heal_queue(&self) {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let Ok(in_hand) = cart::drafts_in_hand(&self.store) else {
            return;
        };
        let device = self.lan_device_id();
        let now = self.corrected_now().rfc3339();
        // An empty cart holds no order, so it names none either: a name left
        // behind (an older build emptied it) would make the next order rung
        // into it park, sell or fire as that old one. Nor has the kitchen had
        // anything of the order rung into it next.
        for ctx in cart::contexts(&self.store).unwrap_or_default() {
            let ctx = ctx.as_deref();
            if !cart::lines(&self.store, ctx).is_ok_and(|l| l.is_empty()) {
                continue;
            }
            if cart::kitchen_key(&self.store, ctx).is_ok_and(|k| k.is_some()) {
                let _ = cart::forget_kitchen_key(&self.store, ctx);
            }
            if cart::draft_in_hand(&self.store, ctx).is_some() {
                if let Ok(mut meta) = cart::meta(&self.store, ctx) {
                    meta.draft_id = None;
                    let _ = cart::set_meta(&self.store, ctx, &meta);
                }
            }
        }
        for h in held::stranded(&self.store, &device, &in_hand).unwrap_or_default() {
            let cleared = self.store.kv_atomic(|| {
                held::terminate_local(&self.store, &h.id, "discarded", Some(&device), &now)?;
                self.sync_hold_occupancy(
                    h.table_id.clone().filter(|t| !t.is_empty()),
                    None,
                    false,
                )?;
                self.log_held_cleanup(&h, &now);
                Ok(())
            });
            if cleared.is_err() {
                continue;
            }
        }
        let _ = held::repair_mirror(&self.store, &device, &in_hand, &now);
    }

    /// One line per order the repair cleared, newest last, kept for support
    /// (`held_cleanup_log`): which order, who started it, its total, when it
    /// was parked and when it was last resumed.
    fn log_held_cleanup(&self, h: &held::HeldWire, now: &str) {
        let mut log: Vec<serde_json::Value> = self
            .store
            .kv_get(K_HELD_CLEANUP_LOG)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
            .unwrap_or_default();
        let (_, total) = cart::payload_counts(&h.cart);
        log.push(serde_json::json!({
            "held_id": h.id, "cleared_at": now,
            "started_by": h.created_by_name, "total_minor": total,
            "parked_at": h.created_at, "resumed_at": h.updated_at,
        }));
        let keep = log.len().saturating_sub(200);
        let _ = self.store.kv_put(
            K_HELD_CLEANUP_LOG,
            &serde_json::to_string(&log[keep..]).unwrap_or_default(),
        );
    }

    /// What the held-queue repair cleared on this device (see `heal_queue`),
    /// as JSON lines for the diagnostics screen and support.
    pub fn held_cleanup_log(&self) -> String {
        self.store
            .kv_get(K_HELD_CLEANUP_LOG)
            .ok()
            .flatten()
            .unwrap_or_else(|| "[]".into())
    }
    /// Undo the last `cart_remove` — re-inserts the swiped-away line. No-op if
    /// nothing was removed (or it was already restored / the cart was cleared).
    pub fn cart_restore_removed(
        &self,
        table_id: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let lines = cart::restore_last_removed(&self.store, table_id.as_deref())?;
        self.lines_with_staff_marks_settled(table_id.as_deref(), lines)
    }
    /// Empty one context's cart + meta (other contexts are untouched). A cart
    /// resumed from a held order hands its claim back first, so the order
    /// returns to the strip as it was parked: emptying a cart is never a
    /// discard (that is its own act, gated by `orders.void`).
    pub fn cart_clear(&self, table_id: Option<String>) -> Result<(), CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        self.release_draft_in(table_id.as_deref());
        cart::clear(&self.store, table_id.as_deref())
    }
    /// The cart meta of one context (`None` = takeaway): its name, the parked
    /// order it came from, table label, booking, guest, covers, started_at.
    /// Persisted with the cart, so it survives a restart.
    pub fn cart_meta(&self, table_id: Option<String>) -> Result<cart::CartMeta, CoreError> {
        cart::meta(&self.store, table_id.as_deref())
    }
    /// Replace one context's cart meta (cleared again when that cart is spent).
    ///
    /// Everything but `draft_id`: which held order a cart came from is the
    /// core's to say (resuming sets it, parking, selling, firing and emptying
    /// end it). The host writes its whole copy of the meta, and a stale copy
    /// used to carry `draft_id: null` over a resumed cart — the sale then
    /// never completed its held order, which stayed claimed, hidden from the
    /// strip and counted by every till close. An empty cart's link is let go
    /// here as at any other emptying.
    pub fn cart_set_meta(
        &self,
        table_id: Option<String>,
        mut meta: cart::CartMeta,
    ) -> Result<(), CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let ctx = table_id.as_deref();
        meta.draft_id = cart::draft_in_hand(&self.store, ctx);
        if meta.draft_id.is_some() && cart::lines(&self.store, ctx)?.is_empty() {
            self.release_draft_in(ctx);
            meta.draft_id = None;
        }
        cart::set_meta(&self.store, ctx, &meta)
    }
    /// Put a customer on one context's cart — or, with no `customer_id`, take
    /// them off — and answer with the meta as it now stands.
    ///
    /// The one way a cart's customer changes (a search pick, the Customers
    /// tab, a tap, the charge sheet, the cart's own Remove), so taking someone
    /// off always leaves nothing of them behind: no id, and not the order
    /// name their pick gave it (`cart::with_customer`). A typed name stays.
    /// `customer_name` is the name to show them under (the till's row, or the
    /// tap's); nothing else of the meta moves.
    pub fn cart_set_customer(
        &self,
        table_id: Option<String>,
        customer_id: Option<String>,
        customer_name: Option<String>,
    ) -> Result<cart::CartMeta, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let ctx = table_id.as_deref();
        let before = cart::meta(&self.store, ctx)?;
        // An order named before `customer_name` was kept: the till's own row
        // says what their pick called it.
        let fallback = match (&before.customer_id, &before.customer_name) {
            (Some(id), None) => self
                .session_branch_id()
                .ok()
                .and_then(|b| self.customer_row_slim(&b, id))
                .and_then(|r| r.get("name").and_then(|v| v.as_str()).map(str::to_string)),
            _ => None,
        };
        let meta = cart::with_customer(before, customer_id, customer_name, fallback);
        cart::set_meta(&self.store, ctx, &meta)?;
        Ok(meta)
    }
    /// Every table context that currently holds unsent lines.
    pub fn cart_table_contexts(&self) -> Result<Vec<String>, CoreError> {
        cart::table_contexts_with_lines(&self.store)
    }
    /// Empty EVERY context's cart and meta (sign-out / shift close). Held
    /// orders resumed into any of them go back to the strip (see `cart_clear`).
    pub fn cart_clear_all(&self) -> Result<(), CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        for ctx in cart::contexts(&self.store)? {
            self.release_draft_in(ctx.as_deref());
        }
        cart::clear_all(&self.store)
    }

    /// Hand back the claim a context's cart holds on the held order it was
    /// resumed from. Call it before the cart (and with it the meta naming the
    /// draft) is emptied: a claim with no cart hides the order from the strip
    /// while every till close still counts it. A no-op when the cart came from
    /// no draft, or the draft is no longer claimed here.
    fn release_draft_in(&self, ctx: cart::Ctx<'_>) {
        if let Some(id) = cart::draft_in_hand(&self.store, ctx) {
            let now = self.corrected_now().rfc3339();
            let _ = held::release_local(&self.store, &id, &self.lan_device_id(), &now);
        }
    }

    /// The cart of `ctx` was fired to the kitchen: the held order it was
    /// resumed from is done (its lines are on the bill). Call it before the
    /// cart is emptied. The fired ticket now holds the cart's table; a hold the
    /// draft had on some OTHER table is given back.
    fn retire_draft_in(&self, ctx: cart::Ctx<'_>) -> Result<(), CoreError> {
        let Some(id) = cart::draft_in_hand(&self.store, ctx) else {
            return Ok(());
        };
        let was_on = self.draft_table(&id);
        held::retire_local(&self.store, &id, &self.corrected_now().rfc3339())?;
        let fired_on = ctx.filter(|t| !t.is_empty()).map(str::to_string);
        if was_on.is_some() && was_on != fired_on {
            self.sync_hold_occupancy(was_on, None, false)?;
        }
        Ok(())
    }
    // ── held orders (parked carts, device-local) ───────────────────────────
    //
    // A parked order lives only on the terminal that parked it (`held.rs`):
    // every mutation is a local write to the held mirror, nothing is queued
    // for the order itself, and only its claim on a floor table is synced
    // (`sync_hold_occupancy`). Whoever is signed in sees and resumes all of
    // them (`queue.rs`).

    /// Park the current cart as a held order (no table). `draft_id`/`started_at`
    /// keep a re-parked (previously restored) draft's identity + strip position.
    pub fn hold_cart(
        &self,
        table_id: Option<String>,
        name: String,
        draft_id: Option<String>,
        started_at: Option<String>,
    ) -> Result<(), CoreError> {
        self.hold_cart_on_table(table_id, name, draft_id, started_at, None)
            .map(|_| ())
    }

    /// Park the current cart, optionally onto a floor table. Returns `true`
    /// when the requested table was DROPPED because it's taken per the local
    /// mirror (the park itself always succeeds — data beats position; the host
    /// shows a "table was taken" toast). The queued op re-arbitrates on sync.
    pub fn hold_cart_on_table(
        &self,
        table_id: Option<String>,
        name: String,
        draft_id: Option<String>,
        started_at: Option<String>,
        onto_table_id: Option<String>,
    ) -> Result<bool, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        // One commit: the order lands on the strip AND leaves the cart, or
        // neither (a cut between the two left it both parked and in the cart,
        // and both could be rung).
        self.store.kv_atomic(|| {
            self.hold_cart_on_table_locked(
                table_id.as_deref(),
                name,
                draft_id,
                started_at,
                onto_table_id,
            )
        })
    }

    /// Resume a parked order in ONE call, parking whatever is in the way first.
    ///
    /// This was three or four bridge calls sequenced from Dart — park the cart
    /// in hand, switch to the draft's table, park THAT table's cart, restore —
    /// and two quick taps on two chips interleaved them: both parks read the
    /// same cart before either cleared it, and a second draft of the same
    /// order appeared on the strip. Under one lock, in one call, it cannot.
    ///
    /// Nothing is touched unless the resume can succeed: a missing draft, one
    /// already finished, or one another till has open refuses first.
    ///
    /// * `from_table_id` — the context the host is leaving (`None` = takeaway).
    /// * `park_in_hand` — park THAT context's cart (if it has lines) under this
    ///   identity before leaving it. `None` leaves it where it is.
    /// * `park_at_target` — the identity for any lines already sitting in the
    ///   draft's own context (its table's cart), which must be parked rather
    ///   than overwritten.
    ///
    /// Nothing is "activated": the draft's lines and meta land in its own
    /// context's cart, and the returned `table_id` names that context so the
    /// host shows it.
    pub fn switch_to_draft(
        &self,
        from_table_id: Option<String>,
        id: String,
        park_in_hand: Option<cart::HeldParkInput>,
        park_at_target: Option<cart::HeldParkInput>,
    ) -> Result<cart::DraftSwitchView, CoreError> {
        self.switch_to_draft_approved(from_table_id, id, park_in_hand, park_at_target, None)
    }

    /// [`Self::switch_to_draft`] carrying an optional manager approval.
    /// Resuming a held order needs none since the 2026-09-19 owner decision
    /// (`queue` rule 4): the parameter is kept so older Dart call sites and
    /// queued payloads still compile and parse, and any approval passed is
    /// simply dropped.
    pub fn switch_to_draft_approved(
        &self,
        from_table_id: Option<String>,
        id: String,
        park_in_hand: Option<cart::HeldParkInput>,
        park_at_target: Option<cart::HeldParkInput>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<cart::DraftSwitchView, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let device = self.lan_device_id();
        let draft = held::get(&self.store, &id)?.ok_or_else(|| CoreError::Validation {
            field: "draft".into(),
            detail: "held order not found".into(),
        })?;
        if !draft.is_live() {
            return Err(CoreError::Validation {
                field: "draft".into(),
                detail: format!("held order is already {}", draft.status),
            });
        }
        if draft.status == "resumed" && draft.claimed_by_device.as_deref() != Some(device.as_str())
        {
            return Err(CoreError::Validation {
                field: "draft".into(),
                detail: "held order is being edited on another till".into(),
            });
        }
        let approved = self.gate_draft_act(queue::DraftAct::Resume, &id, approval.as_ref())?;
        let approval = approval.filter(|_| approved);
        // ONE commit for the whole resume (CORE-U6): the parks on the way,
        // the claim, the cart, its meta and its owner. They were separate kv
        // writes, and a kill after the claim but before the cart was filled
        // left the order "resumed here, in no cart" — which the next boot
        // discarded. Now the order is either still parked or in the cart.
        self.store.kv_atomic(|| {
            self.switch_to_draft_in(
                from_table_id,
                &id,
                &draft,
                park_in_hand,
                park_at_target,
                approval,
            )
        })
    }

    /// The body of [`Self::switch_to_draft_approved`], inside its commit.
    fn switch_to_draft_in(
        &self,
        from_table_id: Option<String>,
        id: &str,
        draft: &held::HeldWire,
        park_in_hand: Option<cart::HeldParkInput>,
        park_at_target: Option<cart::HeldParkInput>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<cart::DraftSwitchView, CoreError> {
        let device = self.lan_device_id();
        let id = id.to_string();
        let mut table_taken = false;
        let from = from_table_id.filter(|s| !s.is_empty());
        if let Some(park) = park_in_hand {
            // A re-tap on the chip already in hand is not a second park (the
            // core's record of the cart, not the host's copy).
            let same =
                cart::draft_in_hand(&self.store, from.as_deref()).as_deref() == Some(id.as_str());
            if !same && !cart::lines(&self.store, from.as_deref())?.is_empty() {
                table_taken |= self.hold_cart_on_table_locked(
                    from.as_deref(),
                    park.name,
                    park.draft_id,
                    park.started_at,
                    from.clone(),
                )?;
            }
        }
        let target_table = draft.table_id.clone().filter(|s| !s.is_empty());
        let target = target_table.as_deref();
        if let Some(park) = park_at_target {
            let same = cart::draft_in_hand(&self.store, target).as_deref() == Some(id.as_str());
            if !same && !cart::lines(&self.store, target)?.is_empty() {
                table_taken |= self.hold_cart_on_table_locked(
                    target,
                    park.name,
                    park.draft_id,
                    park.started_at,
                    target_table.clone(),
                )?;
            }
        }
        // A cart in the way that is EMPTY but still names another order it
        // was resumed from (its lines swiped away) hands that one back first:
        // overwriting its meta would leave a claim with no cart.
        if cart::draft_in_hand(&self.store, target).is_some_and(|d| d != id)
            && cart::lines(&self.store, target)?.is_empty()
        {
            self.release_draft_in(target);
        }
        let now = self.corrected_now().rfc3339();
        let payload = held::claim_local(&self.store, &id, &device, &now)?;
        cart::set_cart_payload(&self.store, target, &payload)?;
        // Today's menu, said out loud when it moved since the order was parked.
        let notices = self.reprice_resumed(target)?;
        let lines = cart::lines(&self.store, target)?;
        // A parked counter cart resumed at a TABLE loses its staff drinks; at
        // the counter they are re-priced from today's catalogue.
        let lines = self.lines_with_staff_marks_settled(target, lines)?;
        let mut meta = cart::meta(&self.store, target)?;
        meta.name = draft.name.clone();
        meta.draft_id = Some(id.clone());
        meta.table_label = draft.table_label.clone();
        meta.started_at = Some(draft.created_at.clone());
        // Its guest, covers and booking come back with it.
        cart::apply_payload_meta(&payload, &mut meta);
        cart::set_meta(&self.store, target, &meta)?;
        self.adopt_draft_owner(target, draft, approval)?;
        Ok(cart::DraftSwitchView {
            lines,
            table_id: target_table,
            table_label: draft.table_label.clone(),
            name: draft.name.clone(),
            created_at: draft.created_at.clone(),
            table_taken,
            notices,
        })
    }

    /// Bring the cart of `ctx` (an order just resumed) to today's menu
    /// (`cart::reprice_lines`) and say what that changed, in the till's
    /// language: the lines whose price moved, old → new, and the lines the
    /// menu can no longer make as parked (kept as they were, to be checked).
    /// Nothing to say: empty. With no catalogue on the device the lines stay.
    fn reprice_resumed(&self, ctx: cart::Ctx<'_>) -> Result<Vec<String>, CoreError> {
        let Ok(catalog) = self.catalog() else {
            return Ok(Vec::new());
        };
        if catalog.items.is_empty() {
            return Ok(Vec::new());
        }
        let found = cart::reprice_lines(
            &self.store,
            ctx,
            &catalog.items,
            &catalog.addons,
            &catalog.pricing,
        )?;
        // The deals follow the prices: each one still taking its units is
        // kept at what today's prices make it (the total the teller sees is
        // what is charged), and one that no longer applies is said HERE,
        // beside the prices — its own toast was replaced by this one.
        let repriced = found
            .iter()
            .any(|f| matches!(f, cart::Repriced::Moved { .. }));
        let deals_off = self.settle_resumed_deals(ctx, repriced);
        let locale = self.current_locale();
        let currency = self
            .current_session()
            .map(|s| s.currency_code)
            .unwrap_or_default();
        let money = |m: i64| display::format_money(m, &currency, &locale, false);
        // Old to new in reading order: right to left in Arabic, so the
        // arrow points that way.
        let arrow = if i18n::is_arabic(&locale) {
            '\u{2190}'
        } else {
            '\u{2192}'
        };
        let moved: Vec<String> = found
            .iter()
            .filter_map(|f| match f {
                cart::Repriced::Moved { name, was, now } => {
                    Some(format!("{name} {} {arrow} {}", money(*was), money(*now)))
                }
                cart::Repriced::Gone { .. } => None,
            })
            .collect();
        let gone: Vec<String> = found
            .iter()
            .filter_map(|f| match f {
                cart::Repriced::Gone { name } => Some(name.clone()),
                cart::Repriced::Moved { .. } => None,
            })
            .collect();
        let sep = if i18n::is_arabic(&locale) {
            "، "
        } else {
            ", "
        };
        let mut out = Vec::new();
        if !moved.is_empty() {
            let mut said =
                i18n::tr(&locale, "drafts.reprice_moved").replace("{list}", &moved.join(sep));
            for d in &deals_off {
                said.push_str(" · ");
                said.push_str(&i18n::tr(&locale, "drafts.reprice_deal_off").replace("{deal}", d));
            }
            out.push(said);
        } else {
            out.extend(
                deals_off
                    .iter()
                    .map(|d| i18n::tr(&locale, "deal.dropped").replace("{deal}", d)),
            );
        }
        if !gone.is_empty() {
            out.push(i18n::tr(&locale, "drafts.reprice_gone").replace("{list}", &gone.join(sep)));
        }
        Ok(out)
    }

    fn hold_cart_on_table_locked(
        &self,
        ctx: cart::Ctx<'_>,
        name: String,
        draft_id: Option<String>,
        started_at: Option<String>,
        table_id: Option<String>,
    ) -> Result<bool, CoreError> {
        let branch = self.session_branch_id()?;
        // Parked ONTO A TABLE the cart becomes that table's bill, and a bill
        // never carries a staff drink: the marks go, and the teller is told.
        if table_id.is_some() {
            let dropped =
                cart::strip_staff_marks(&self.store, ctx, cart::StaffMarkDrop::TableBill)?;
            self.note_staff_drops(ctx, dropped);
        }
        let payload = cart::cart_payload(&self.store, ctx)?;
        if payload
            .get("lines")
            .and_then(|l| l.as_array())
            .map(|a| a.is_empty())
            .unwrap_or(true)
        {
            return Err(CoreError::Validation {
                field: "cart".into(),
                detail: "cart is empty".into(),
            });
        }
        // Which held order this cart IS comes from the core's own record of
        // the resume, never the host's copy: a stale copy named a different
        // order still parked on the strip, and `park_local` wrote this cart
        // over it (its lines lost). A cart resumed from nothing parks new.
        let _ = draft_id;
        let core_meta = cart::meta(&self.store, ctx).unwrap_or_default();
        let device = self.lan_device_id();
        let id = cart::draft_in_hand(&self.store, ctx)
            .filter(|d| {
                held::get(&self.store, d).ok().flatten().is_some_and(|h| {
                    h.status == "resumed" && h.claimed_by_device.as_deref() == Some(device.as_str())
                })
            })
            .unwrap_or_else(|| uuid::Uuid::new_v4().to_string());
        let created = core_meta
            .started_at
            .filter(|s| !s.is_empty())
            .or_else(|| started_at.filter(|s| !s.is_empty()))
            .unwrap_or_else(|| self.corrected_now().rfc3339());
        let was_on = self.draft_table(&id);
        let (entry, conflict) = held::park_local(
            &self.store,
            &id,
            &branch,
            &name,
            payload.clone(),
            table_id.clone(),
            &device,
            &created,
        )?;
        // The ORDER is NOT queued. Parked drafts are device-local by design
        // (the 5 Sep refactor) and the backend has no held-order endpoints at
        // all any more, so an op for one could only ever dead-letter — which
        // is exactly what it did: every park wrote a permanent stuck row into
        // the sync screen's list. Its TABLE is a different matter; see
        // `sync_hold_occupancy`.
        // Whoever started this cart stays its author (queue.rs rule 2).
        let (author, author_name) = self.cart_author(ctx);
        held::set_author_if_missing(&self.store, &entry.id, &author, &author_name)?;
        self.sync_hold_occupancy(was_on, entry.table_id.clone(), false)?;
        cart::clear(&self.store, ctx)?;
        Ok(conflict)
    }

    /// This device's parked orders, newest first, for whoever is signed in
    /// (never filtered by person, role or shift). Another till's orders are
    /// never here. Also lifts any pre-upgrade drafts into the model (once).
    pub fn list_drafts(&self) -> Result<Vec<cart::DraftView>, CoreError> {
        self.migrate_legacy_drafts();
        self.heal_queue();
        let me = self
            .current_session()
            .map(|s| s.user_id)
            .unwrap_or_default();
        held::drafts(&self.store, &self.lan_device_id(), &me)
    }

    /// Restore a held order into the cart (claims it for this till so no other
    /// till edits it concurrently). Errors when another till holds the claim.
    ///
    /// The older call for [`Self::switch_to_draft`], kept for hosts that still
    /// make it. It claimed the order and filled the cart but never named the
    /// order in the cart's meta, so nothing held it: the next strip refresh
    /// counted it stranded and DISCARDED it (and a re-park made a second
    /// copy). It is now the same one-commit resume, into the order's own
    /// context (`table_id` is where the host is, as for `switch_to_draft`).
    pub fn restore_draft(
        &self,
        table_id: Option<String>,
        id: String,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        self.switch_to_draft_approved(table_id, id, None, None, None)
            .map(|v| v.lines)
    }

    /// Rename a parked order in place, without disturbing anything else.
    ///
    /// Held orders are device-local, so nothing is queued — see
    /// `hold_cart_on_table`. The cart, the table and the claim are untouched:
    /// renaming is a label change, and until now the only way to make one was
    /// to restore the draft into the live cart and re-park it, which throws
    /// away whatever the till was in the middle of.
    pub fn rename_draft(&self, id: String, name: String) -> Result<(), CoreError> {
        let device = self.lan_device_id();
        let now = self.corrected_now().rfc3339();
        held::rename_local(&self.store, &id, &name, &device, &now)?;
        Ok(())
    }

    /// Give a restored draft's claim back WITHOUT re-parking (the cart wasn't
    /// changed) — e.g. the teller switches away right after resuming.
    pub fn release_draft(&self, id: String) -> Result<(), CoreError> {
        let device = self.lan_device_id();
        let now = self.corrected_now().rfc3339();
        // Device-local: nothing to queue (see `hold_cart_on_table`).
        held::release_local(&self.store, &id, &device, &now)
    }

    /// Discard a parked draft (tombstone; frees its table + waitlist wish).
    pub fn discard_draft(&self, id: String) -> Result<(), CoreError> {
        self.discard_draft_approved(id, None)
    }

    /// [`Self::discard_draft`] carrying a manager's approval for discarding a
    /// held order someone else started (`orders.void` own / max age).
    pub fn discard_draft_approved(
        &self,
        id: String,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<(), CoreError> {
        if held::get(&self.store, &id)?.is_some() {
            self.gate_draft_act(queue::DraftAct::Discard, &id, approval.as_ref())?;
        }
        let device = self.lan_device_id();
        let now = self.corrected_now().rfc3339();
        let was_on = self.draft_table(&id);
        // The order is device-local (see `hold_cart_on_table`); its table is
        // not. Nobody ever sat, so the table goes straight back to the room.
        // One commit: the order, its table and the table's op together.
        self.store.kv_atomic(|| {
            held::terminate_local(&self.store, &id, "discarded", Some(&device), &now)?;
            self.sync_hold_occupancy(was_on, None, false)
        })
    }

    /// Mark a restored draft COMPLETED after its cart checked out (the host
    /// calls this right after a successful ring-up of a resumed draft). Frees
    /// the table; the queued op drains AFTER the order create (FIFO).
    ///
    /// Only an order this till has OPEN (resumed here) can be completed: the
    /// sale itself completes the one it was rung from, and the host's call
    /// afterwards names the order from its own copy, which can be stale. Given
    /// an order still parked on the strip it would have closed it unpaid —
    /// gone from the strip and from the close warning — so that is a no-op.
    pub fn complete_draft(&self, id: String, _order_id: Option<String>) -> Result<(), CoreError> {
        let open_here = held::get(&self.store, &id)?.is_some_and(|h| {
            h.status == "resumed"
                && h.claimed_by_device.as_deref() == Some(self.lan_device_id().as_str())
        });
        if !open_here {
            return Ok(());
        }
        let now = self.corrected_now().rfc3339();
        let was_on = self.draft_table(&id);
        // The order is device-local (see `hold_cart_on_table`); its table is
        // not. The party ATE, so the table needs a cloth before anyone else
        // sits — `dirty`, not `free`, on the server exactly as locally.
        self.store.kv_atomic(|| {
            held::terminate_local(&self.store, &id, "completed", None, &now)?;
            self.sync_hold_occupancy(was_on, None, true)
        })
    }

    /// Assign / move / unassign a parked draft's table (interactive — loud
    /// error when the table is taken per the local mirror). Syncs as a re-park.
    pub fn assign_draft_table(
        &self,
        id: String,
        table_id: Option<String>,
    ) -> Result<(), CoreError> {
        let now = self.corrected_now().rfc3339();
        let was_on = self.draft_table(&id);
        // The order is device-local (see `hold_cart_on_table`); its table is
        // not — a move releases the old one and takes the new one, in that
        // order.
        self.store.kv_atomic(|| {
            let out = held::assign_table_local(&self.store, &id, table_id, &now)?;
            self.sync_hold_occupancy(was_on, out.table_id, false)
        })
    }

    /// Move or swap whatever party sits on two tables — a bill, a party with
    /// no bill yet, a parked draft, in any combination; one empty side is a
    /// move. The local floor, the cached bills, the drafts and what is rung up
    /// but not sent all change at once (so the room is right offline), the op is queued, and the queue
    /// is drained NOW.
    ///
    /// A move the server refuses (the other side took the table, a table
    /// nobody cleared) comes back as an error with the server's reason, the
    /// dead row is dropped — the person who asked has been told — and the
    /// mirrors re-pull the room as it really is. `Ok` means it landed, or is
    /// queued because the till is offline.
    pub async fn swap_tables(&self, table_a: String, table_b: String) -> Result<(), CoreError> {
        let branch = self.session_branch_id()?;
        let now = self.corrected_now().rfc3339();
        let occupied = |t: &str| self.table_occupied(t);
        let (occ_a, occ_b) = (occupied(&table_a), occupied(&table_b));
        // What the room looked like before the optimistic move, so a refusal
        // puts it back even when the re-pull cannot reach the server.
        let before = (
            held::load_tables(&self.store)?,
            held::load_held(&self.store)?,
        );
        {
            let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
            self.store.kv_atomic(|| {
                held::swap_tables_local(&self.store, &table_a, &table_b, occ_a, occ_b, &now)?;
                cart::swap_tables(&self.store, &table_a, &table_b)
            })?;
        }
        // The bills follow their parties ([`Self::overlay_bills`]) for as long as
        // the move is on its way.
        let bills = self
            .overlay_bills(&self.bill_source())?
            .into_iter()
            .filter_map(|t| match t.table_id {
                Some(at) if at == table_a => Some((t.id, table_b.clone())),
                Some(at) if at == table_b => Some((t.id, table_a.clone())),
                _ => None,
            })
            .collect();
        // The swap's own id rides the request (SYNC-2): a resend after a lost
        // answer is then recognised by the server and moves nobody, instead of
        // swapping the two parties back.
        let swap_id = uuid::Uuid::new_v4();
        let cmd = held::SwapCommand {
            request: serde_json::json!({
                "branch_id": branch, "table_a": table_a, "table_b": table_b, "id": swap_id
            }),
            bills,
        };
        let op_id = format!("swap:{swap_id}");
        self.enqueue_held_op("swap_tables", op_id.clone(), &serde_json::to_string(&cmd)?)?;
        let _ = self.drain_outbox().await;
        let refused = self.surface_refused_floor_op(&op_id).await;
        if refused.is_err() {
            // Only what the move changed: orders parked, resumed or thrown away
            // while the answer was on its way stay so.
            let _ = self.store.kv_atomic(|| {
                held::unswap_local(&self.store, &before.0, &before.1, &table_a, &table_b)
            });
            // The carts go back to their tables too (a swap undoes itself).
            let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
            let _ = self
                .store
                .kv_atomic(|| cart::swap_tables(&self.store, &table_a, &table_b));
            drop(_guard);
            // Then the room as it really is, when the server can be reached;
            // the restore stands when it cannot.
            self.refresh_floor_and_held().await;
        }
        refused
    }

    /// After an interactive floor op drained: if the server refused it, drop
    /// the dead row (the person is being told right now — a stuck row in the
    /// sync screen as well would be a second, silent copy of the same no),
    /// re-pull the room, and hand the refusal back. Still queued = `Ok`.
    async fn surface_refused_floor_op(&self, op_id: &str) -> Result<(), CoreError> {
        let Some(row) = self
            .store
            .list_active_of_types(&["swap_tables"])?
            .into_iter()
            .find(|i| i.id == op_id)
        else {
            return Ok(()); // acked
        };
        if row.status != "dead" {
            return Ok(()); // queued (offline) — the drain will get to it
        }
        let reason = row.last_error.unwrap_or_default();
        let _ = self.store.discard_dead(op_id);
        Err(CoreError::Validation {
            field: String::new(),
            detail: if reason.trim().is_empty() {
                "the floor changed — nothing was moved".into()
            } else {
                reason
            },
        })
    }

    /// Is a party on this table, by everything this till knows: a live bill,
    /// one not sent yet too, a parked draft, or the floor mirror's status.
    fn table_occupied(&self, table_id: &str) -> bool {
        let draft = held::held_on_table(&self.store, table_id, None)
            .ok()
            .flatten()
            .is_some();
        let seated = held::load_tables(&self.store)
            .ok()
            .and_then(|ts| ts.into_iter().find(|t| t.id == table_id))
            .is_some_and(|t| t.status == "seated");
        let bill = self.overlay_bills(&self.bill_source()).is_ok_and(|bills| {
            bills
                .iter()
                .any(|t| t.table_id.as_deref() == Some(table_id))
        });
        draft || seated || bill
    }

    /// The branch floor: sections + tables + held-order occupancy, fully
    /// offline. EMPTY when the branch has no layout — the host's feature gate.
    pub fn floor_layout(&self) -> Result<held::FloorLayoutView, CoreError> {
        let mut view = held::layout(&self.store, &self.lan_device_id())?;
        held::attach_guests(&mut view, &self.booking_guests());
        let room = self.room()?;
        stay::attach(self, &mut view, &room);
        let clashes = self.clashes(&room);
        view.clashes = (!clashes.is_empty()).then_some(clashes);
        Ok(view)
    }

    /// The transfer waitlist (waiting entries, FIFO, display-ready).
    pub fn list_transfer_queue(&self) -> Result<Vec<held::TransferQueueView>, CoreError> {
        held::transfer_queue(&self.store)
    }

    /// Queue a party (held order or open ticket) to move to a section or a
    /// specific table. An outside/no-table order queues too.
    pub fn create_transfer(
        &self,
        occupant_kind: String,
        occupant_id: String,
        target_section_id: Option<String>,
        target_table_id: Option<String>,
        note: Option<String>,
    ) -> Result<(), CoreError> {
        if target_section_id.is_none() && target_table_id.is_none() {
            return Err(CoreError::Validation {
                field: "target".into(),
                detail: "a transfer needs a target section or table".into(),
            });
        }
        let branch = self.session_branch_id()?;
        let now = self.corrected_now().rfc3339();
        let id = uuid::Uuid::new_v4().to_string();
        let from_table = if occupant_kind == "held_order" {
            held::get(&self.store, &occupant_id)?.and_then(|h| h.table_id)
        } else {
            None // a ticket's table is resolved server-side at create
        };
        held::create_transfer_local(
            &self.store,
            held::TransferWire {
                id: id.clone(),
                branch_id: branch.clone(),
                occupant_kind: occupant_kind.clone(),
                occupant_id: occupant_id.clone(),
                occupant_label: None,
                from_table_id: from_table,
                target_section_id: target_section_id.clone(),
                target_table_id: target_table_id.clone(),
                note: note.clone(),
                status: "waiting".into(),
                created_at: now.clone(),
                updated_at: now,
            },
        )?;
        let cmd = held::CreateTransferCommand {
            transfer_id: id.clone(),
            request: serde_json::json!({
                "id": id, "branch_id": branch, "occupant_kind": occupant_kind,
                "occupant_id": occupant_id, "target_section_id": target_section_id,
                "target_table_id": target_table_id, "note": note,
            }),
        };
        self.enqueue_held_op(
            "create_table_transfer",
            format!("transfer:{id}"),
            &serde_json::to_string(&cmd)?,
        )
    }

    /// Withdraw a waiting transfer wish.
    pub fn cancel_transfer(&self, id: String) -> Result<(), CoreError> {
        let now = self.corrected_now().rfc3339();
        held::cancel_transfer_local(&self.store, &id, &now)?;
        let cmd = held::TransferOpCommand {
            transfer_id: id.clone(),
            request: serde_json::json!({}),
        };
        self.enqueue_held_op(
            "cancel_table_transfer",
            format!("transfer-cancel:{id}:{}", uuid::Uuid::new_v4()),
            &serde_json::to_string(&cmd)?,
        )
    }

    /// Seat a waiting party on `table_id` (must satisfy its wish; loud error on
    /// a locally-occupied table).
    pub async fn fulfill_transfer(&self, id: String, table_id: String) -> Result<(), CoreError> {
        let now = self.corrected_now().rfc3339();
        // A transfer for a PARKED DRAFT moves it between tables locally and the
        // server never hears of the draft, so the occupancy has to follow it.
        // A transfer for a waiter's ticket needs none of this: the server moves
        // the ticket and derives both statuses from it.
        let draft = held::transfer_held_occupant(&self.store, &id);
        let was_on = draft.as_deref().and_then(|d| self.draft_table(d));
        held::fulfill_transfer_local(&self.store, &id, &table_id, &now)?;
        let cmd = held::TransferOpCommand {
            transfer_id: id.clone(),
            request: serde_json::json!({ "table_id": table_id }),
        };
        self.enqueue_held_op(
            "fulfill_table_transfer",
            format!("transfer-fulfill:{id}:{}", uuid::Uuid::new_v4()),
            &serde_json::to_string(&cmd)?,
        )?;
        if draft.is_some() {
            self.sync_hold_occupancy(was_on, Some(table_id), false)?;
        }
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// Keep the LOCAL canvas in step with a status the server is about to
    /// derive anyway — dirty after a checkout, free after a void or a move.
    ///
    /// Deliberately local-only: it queues nothing. The server reaches the same
    /// conclusion from the ticket's lifecycle, so sending it would be a second
    /// writer of a derived value, and the two would eventually disagree. This
    /// exists purely so the canvas is right the instant the sale lands, and
    /// while offline.
    pub fn mirror_table_status(&self, table_id: String, status: String) -> Result<(), CoreError> {
        if !matches!(status.as_str(), "free" | "held" | "seated" | "dirty") {
            return Err(CoreError::Validation {
                field: "status".into(),
                detail: "unknown table status".into(),
            });
        }
        let now = self.corrected_now().rfc3339();
        held::set_table_state_local(
            &self.store,
            &table_id,
            Some(&status),
            None,
            false,
            Some(&now),
        )
    }

    /// Clear a bussed table: the one human act a table's status cannot derive.
    ///
    /// Everything else about the status follows from the ticket on the table --
    /// seated when one lands, free when nobody vacated, dirty after a checkout.
    /// But no server can see that the plates are gone, so the teller says so,
    /// from the prompt right after the sale or the tables screen afterwards.
    ///
    /// This replaced a general "set any status, and optionally move the table
    /// to another section" call. That let a terminal assert a table was free
    /// while a ticket was open on it, and its server counterpart wrote the
    /// status with no lock and no occupancy check.
    ///
    /// Nobody is left to eat what was rung up here and never sent, so the
    /// table's cart empties too: the next party would pay for it.
    ///
    /// Optimistic-local + queued, like every other floor op.
    pub async fn clear_table(&self, table_id: String) -> Result<(), CoreError> {
        held::set_table_state_local(&self.store, &table_id, Some("free"), None, false, None)?;
        let cmd = held::TableStateCommand {
            table_id: table_id.clone(),
            request: serde_json::json!({}),
        };
        self.enqueue_held_op(
            "clear_table",
            format!("table-clear:{table_id}:{}", uuid::Uuid::new_v4()),
            &serde_json::to_string(&cmd)?,
        )?;
        self.cart_clear(Some(table_id))?;
        // Every other device sees the table come back now, not at the next
        // heartbeat.
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// Push the OCCUPANCY of a device-local hold, and nothing else.
    ///
    /// A parked cart never leaves the till — not its lines, not its money, not
    /// its name. But which table it is sitting on is not the till's private
    /// business: it is a fact about the room. While it stayed local, the
    /// dashboard's floor and every other terminal were told a table with
    /// somebody's order waiting on it was free, and the next party got seated
    /// on top of it.
    ///
    /// So exactly one bit crosses the wire: taken, or given back. `bus` is the
    /// one thing the server cannot derive — whether the party ATE before the
    /// hold ended (checked out → the table needs a cloth) or never sat at all
    /// (discarded → straight back to the room).
    ///
    /// FIFO ordering carries a move: release the old table, then hold the new
    /// one, in that order.
    fn sync_hold_occupancy(
        &self,
        before: Option<String>,
        after: Option<String>,
        bus: bool,
    ) -> Result<(), CoreError> {
        if before == after {
            return Ok(());
        }
        if let Some(old) = before.clone().filter(|b| Some(b) != after.as_ref()) {
            let cmd = held::TableStateCommand {
                table_id: old.clone(),
                request: serde_json::json!({ "bus": bus }),
            };
            self.enqueue_held_op(
                "release_table",
                format!("table-release:{old}:{}", uuid::Uuid::new_v4()),
                &serde_json::to_string(&cmd)?,
            )?;
        }
        if let Some(new) = after.filter(|a| Some(a) != before.as_ref()) {
            // When the party sat: a draft moved between tables keeps its clock.
            let table = held::load_tables(&self.store)?
                .into_iter()
                .find(|t| t.id == new);
            let request = match table.as_ref().and_then(|t| t.seated_at.as_ref()) {
                Some(at) => serde_json::json!({ "seated_at": at }),
                None => serde_json::json!({}),
            };
            let cmd = held::TableStateCommand {
                table_id: new.clone(),
                request,
            };
            self.enqueue_held_op(
                "hold_table",
                format!("table-hold:{new}:{}", uuid::Uuid::new_v4()),
                &serde_json::to_string(&cmd)?,
            )?;
            // And what staff said about their end: the same change, said again
            // for the table they are at now.
            if let Some(t) = table.filter(|_| before.is_some()) {
                if let (Some(set_at), Some(id)) = (t.staff_end_set_at, t.staff_end_id) {
                    let cmd = held::TableStateCommand {
                        table_id: new,
                        request: serde_json::json!({
                            "id": id, "set_at": set_at, "end_at": t.staff_end_at
                        }),
                    };
                    self.enqueue_held_op(
                        stay::OP,
                        format!("table-stay:{id}:{}", uuid::Uuid::new_v4()),
                        &serde_json::to_string(&cmd)?,
                    )?;
                }
            }
        }
        Ok(())
    }

    /// The table a parked order is on right now, if the till still knows it.
    fn draft_table(&self, id: &str) -> Option<String> {
        held::get(&self.store, id)
            .ok()
            .flatten()
            .and_then(|h| h.table_id)
    }

    /// Enqueue one floor op (no shift gating — floor state floats free of
    /// tills, like waiter tickets).
    fn enqueue_held_op(
        &self,
        op_type: &str,
        op_id: String,
        payload: &str,
    ) -> Result<(), CoreError> {
        let (user_id, clock_offset_ms) = self.outbox_meta();
        self.store.enqueue(&store::NewOutboxOp {
            id: op_id.clone(),
            op_type: op_type.into(),
            idempotency_key: op_id,
            payload: payload.to_string(),
            event_at: self.corrected_now().rfc3339(),
            depends_on_seq: None,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        Ok(())
    }

    /// One-time lift of pre-upgrade device-local drafts into the shared model.
    /// Needs a signed-in branch; silently skipped otherwise (runs again on the
    /// next `list_drafts`). Best-effort by design.
    fn migrate_legacy_drafts(&self) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let device = self.lan_device_id();
        let Ok(lifted) = held::migrate_legacy(&self.store, &branch, &device) else {
            return;
        };
        // Lifting a pre-upgrade draft into the shared local model is itself a
        // local move — there is nothing on the server to tell about it.
        let _ = lifted;
    }
    /// Apply a discount (by id) to the cart — reflected in `cart_totals`.
    pub fn cart_set_discount(
        &self,
        table_id: Option<String>,
        discount_id: String,
    ) -> Result<(), CoreError> {
        cart::set_discount(&self.store, table_id.as_deref(), &discount_id)
    }
    /// Remove the cart discount.
    pub fn cart_clear_discount(&self, table_id: Option<String>) -> Result<(), CoreError> {
        cart::clear_discount(&self.store, table_id.as_deref())
    }
    /// Set or clear (None / blank) the note for the whole order in hand. It
    /// persists with the cart, rides a held order's payload, and is carried on
    /// the checkout and the fired ticket (both take order notes).
    pub fn cart_set_note(
        &self,
        table_id: Option<String>,
        note: Option<String>,
    ) -> Result<(), CoreError> {
        cart::set_note(&self.store, table_id.as_deref(), note.as_deref())
    }
    /// The cart's order note, or `None`.
    pub fn cart_note(&self, table_id: Option<String>) -> Result<Option<String>, CoreError> {
        cart::note(&self.store, table_id.as_deref())
    }
    /// Set or clear (None / blank) ONE cart line's KITCHEN-ONLY note, by its
    /// line key ([`cart::CartLineView::key`]). Local only: never rides the
    /// checkout payload, never prints on the customer receipt — a scribble
    /// for the cook, meant to be read on that line's chit and then gone.
    pub fn cart_set_line_kitchen_note(
        &self,
        table_id: Option<String>,
        line_key: String,
        note: Option<String>,
    ) -> Result<(), CoreError> {
        cart::set_line_kitchen_note(&self.store, table_id.as_deref(), &line_key, note.as_deref())
    }
    /// Say ONE cart line's own dine-in (true) / takeaway (false); `None` lets
    /// it go the cart's way again. Returns the cart: the line's key changes.
    pub fn cart_set_line_dine_in(
        &self,
        table_id: Option<String>,
        line_key: String,
        dine_in: Option<bool>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        cart::set_line_dine_in(&self.store, table_id.as_deref(), &line_key, dine_in)
    }
    /// The cart's own dine-in switch was flipped: every line goes its way.
    pub fn cart_clear_line_modes(
        &self,
        table_id: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        cart::clear_line_modes(&self.store, table_id.as_deref())
    }
    /// Clear one line's kitchen note — call once that line's chit has
    /// actually printed (not on preview alone).
    pub fn cart_clear_line_kitchen_note(
        &self,
        table_id: Option<String>,
        line_key: String,
    ) -> Result<(), CoreError> {
        cart::clear_line_kitchen_note(&self.store, table_id.as_deref(), &line_key)
    }
    /// Set or clear (None / blank) the CART-level kitchen note — the
    /// whole-cart kitchen print's own note. Distinct from [`Self::cart_set_note`]'s
    /// order note: local only, kitchen-chit only.
    pub fn cart_set_kitchen_note(
        &self,
        table_id: Option<String>,
        note: Option<String>,
    ) -> Result<(), CoreError> {
        cart::set_kitchen_note(&self.store, table_id.as_deref(), note.as_deref())
    }
    /// The cart's kitchen-only note, or `None`.
    pub fn cart_kitchen_note(&self, table_id: Option<String>) -> Result<Option<String>, CoreError> {
        cart::kitchen_note(&self.store, table_id.as_deref())
    }
    /// Clear the cart-level kitchen note — call once the whole-cart chit has
    /// actually printed.
    pub fn cart_clear_kitchen_note(&self, table_id: Option<String>) -> Result<(), CoreError> {
        cart::clear_kitchen_note(&self.store, table_id.as_deref())
    }
    /// Clear EVERY kitchen note in this cart — the cart-level one and every
    /// line's own — in one go. Call once the whole-cart kitchen print has
    /// actually printed.
    pub fn cart_clear_all_kitchen_notes(&self, table_id: Option<String>) -> Result<(), CoreError> {
        cart::clear_all_kitchen_notes(&self.store, table_id.as_deref())
    }
    /// The selected discount id (for the tender UI), or `None`.
    pub fn cart_discount_id(&self, table_id: Option<String>) -> Result<Option<String>, CoreError> {
        cart::discount_id(&self.store, table_id.as_deref())
    }
    /// Priced cart summary under the session's tax policy (tax-free when
    /// signed out), computed through the shared engine.
    pub fn cart_totals(&self, table_id: Option<String>) -> Result<cart::CartTotals, CoreError> {
        let policy = self
            .current_session()
            .map(|s| s.counter_policy())
            .unwrap_or_default();
        cart::totals(&self.store, table_id.as_deref(), &policy)
    }

    /// [`Self::cart_totals`] with rewards applied: the figure Charge collects,
    /// the receipt prints and the change and split are computed from.
    pub fn cart_totals_with_rewards(
        &self,
        table_id: Option<String>,
        redemptions: Vec<checkout::CheckoutRedemption>,
    ) -> Result<cart::CartTotals, CoreError> {
        let policy = self
            .current_session()
            .map(|s| s.counter_policy())
            .unwrap_or_default();
        let lines = cart::lines(&self.store, table_id.as_deref())?;
        let rewards = loyalty::reward_lines_from_cart(&lines);
        // Only what survives the shape rules is priced; the board already
        // trimmed anything else before it reached here.
        let units = redemptions
            .iter()
            .filter_map(|r| {
                let l = rewards.get(r.item_index as usize)?;
                Some((
                    r.item_index as usize,
                    (r.units as i64).clamp(0, l.qty as i64),
                ))
            })
            .collect();
        cart::totals_with_rewards(&self.store, table_id.as_deref(), &policy, &units)
    }

    /// The lines of a cart a reward could name, in the server's order.
    pub fn cart_reward_lines(
        &self,
        table_id: Option<String>,
    ) -> Result<Vec<loyalty::RewardLineInput>, CoreError> {
        Ok(loyalty::reward_lines_from_cart(&cart::lines(
            &self.store,
            table_id.as_deref(),
        )?))
    }

    /// The raw cached bill for `ticket_id`, and its projected view.
    /// A bill as this device shows it: the synced row (if the server has priced
    /// it) plus every queued fire, round and line void applied. A bill fired or
    /// added to offline is found here too, so a discount or reward picked at
    /// Charge re-prices what the screen shows, not only what the server last sent.
    /// Found by this device's id or the server's, whichever the caller holds.
    pub(crate) fn cached_ticket(
        &self,
        ticket_id: &str,
    ) -> Option<(
        Option<madar_api::models::OpenTicketView>,
        tickets::TicketView,
    )> {
        let source = self.bill_source();
        let landed = self.server_ticket_id(ticket_id);
        let raw = source.iter().find(|v| v.id.to_string() == landed).cloned();
        let view = self
            .overlay_bills(&source)
            .ok()
            .and_then(|bills| {
                bills
                    .into_iter()
                    .find(|t| t.id == ticket_id || t.id == landed)
            })
            .or_else(|| {
                // Settled or voided locally (so the overlay dropped it) but a
                // reader still needs its lines: the synced row as it was.
                let line_voids = tickets::pending_line_voids(&self.store).unwrap_or_default();
                raw.as_ref().map(|v| {
                    tickets::to_view_with(v, false, &line_voids, self.service_charge_taxable())
                })
            })?;
        Some((raw, view))
    }

    /// The lines of a bill a reward could name.
    pub fn ticket_reward_lines(
        &self,
        ticket_id: String,
    ) -> Result<Vec<loyalty::RewardLineInput>, CoreError> {
        Ok(self
            .cached_ticket(&ticket_id)
            .map(|(raw, view)| loyalty::reward_lines_from_ticket(&view.lines, raw.as_ref()))
            .unwrap_or_default())
    }

    /// The waiter's discount on a bill as the SERVER reads it: a preset id
    /// wins over the typed fields, priced at the preset's own value, and a
    /// preset this till no longer holds as active prices as no discount (the
    /// server's `price_bill_under`).
    fn waiter_discount_of(
        &self,
        v: &madar_api::models::OpenTicketView,
    ) -> (Option<String>, Option<f64>) {
        match v.discount_id.flatten() {
            Some(id) => self
                .preset_by_id(&id.to_string())
                .map(|d| (Some(d.dtype.clone()), Some(cart::discount_rate(&d))))
                .unwrap_or((None, None)),
            None => tickets::waiter_discount(v),
        }
    }

    /// A bill re-priced with rewards on it (none is fine), under the discount
    /// the settle will carry (the cashier's pick, `"none"`, or — absent — the
    /// waiter's), and without its service charge when `waive_service`. This is
    /// the figure the Charge sheet collects, splits and gives change from.
    /// `None` for a bill the server has not priced yet.
    pub fn bill_with_rewards(
        &self,
        ticket_id: String,
        redemptions: Vec<checkout::CheckoutRedemption>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
        waive_service: bool,
    ) -> Result<Option<tickets::TicketBillView>, CoreError> {
        let Some((raw, view)) = self.cached_ticket(&ticket_id) else {
            return Ok(None);
        };
        let Some(bill) = view.bill.clone() else {
            return Ok(None);
        };
        // Nothing the cashier changed: the bill IS the server's bill (the one
        // the Charge sheet opened on). Re-pricing it here read the waiter's
        // discount from its typed fields only, so a bill carrying a preset id
        // came out different and the Charge check refused it every time (N2).
        if redemptions.is_empty() && discount_type.is_none() && !waive_service {
            return Ok(Some(bill));
        }
        let lines = loyalty::reward_lines_from_ticket(&view.lines, raw.as_ref());
        let covered: i64 = loyalty::picks_from_redemptions(&lines, &redemptions)
            .iter()
            .filter_map(|p| {
                let l = lines.get(p.line as usize)?;
                Some(loyalty::covered_minor(
                    l.line_total_minor,
                    l.qty as i64,
                    p.units as i64,
                ))
            })
            .sum();
        let (dtype, dvalue) = match discount_type.as_deref() {
            Some("none") => (None, None),
            Some(_) => (discount_type.clone(), discount_value),
            None => raw
                .as_ref()
                .map(|v| self.waiter_discount_of(v))
                .unwrap_or((None, None)),
        };
        Ok(Some(tickets::reprice_with(
            &bill,
            bill.subtotal_minor - covered,
            dtype.as_deref(),
            dvalue,
            waive_service,
        )))
    }

    /// Refresh the attached member and check the rewards a sale is about to
    /// claim against the server's CURRENT balance, catalogue, cap and
    /// programme — right before the sale is queued, so a stale screen is
    /// corrected at the counter, not refused (or given away) afterwards.
    async fn verify_rewards(
        &self,
        customer_id: Option<&str>,
        lines: &[loyalty::RewardLineInput],
        asked: &[checkout::CheckoutRedemption],
    ) -> Result<(), CoreError> {
        if asked.is_empty() {
            return Ok(());
        }
        let locale = self.current_locale();
        let refuse = |key: &str| CoreError::Validation {
            field: String::new(),
            detail: i18n::tr(&locale, key),
        };
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            let gift_only = asked.iter().all(|r| r.gift);
            return Err(CoreError::Validation {
                field: String::new(),
                detail: if gift_only {
                    GIFT_OFFLINE
                } else {
                    REWARD_OFFLINE
                }
                .into(),
            });
        }
        let customer_id = customer_id.ok_or_else(|| refuse("loyalty.reward_member_changed"))?;
        if !self.loyalty_settings().await?.enabled {
            return Err(refuse("loyalty.reward_programme_off"));
        }
        let scan = self.loyalty_refresh(customer_id.to_string()).await?;
        // The gift: still open on the server's card, on a line that may be it.
        if let Some(g) = asked.iter().find(|r| r.gift) {
            if !scan.birthday_gift.as_ref().is_some_and(|b| b.open) {
                return Err(refuse("loyalty.gift_gone"));
            }
            let at = match &g.ticket_line_id {
                Some(id) => lines
                    .iter()
                    .position(|l| l.ticket_line_id.as_deref() == Some(id)),
                None => lines
                    .iter()
                    .position(|l| l.cart_index == Some(g.item_index)),
            };
            let covered: Vec<usize> = loyalty::picks_from_redemptions(lines, asked)
                .iter()
                .map(|p| p.line as usize)
                .collect();
            loyalty::gift_check(lines, &scan, at, &covered).map_err(refuse)?;
        }
        let picks = loyalty::picks_from_redemptions(lines, asked);
        let board = loyalty::reward_board(lines, &scan, &picks, &locale);
        let norm = |mut p: Vec<loyalty::RewardPick>| {
            p.sort_by_key(|x| x.line);
            p
        };
        if norm(board.picks.clone()) != norm(picks) {
            return Err(CoreError::Validation {
                field: String::new(),
                detail: board
                    .adjusted_reason
                    .unwrap_or_else(|| i18n::tr(&locale, "loyalty.reward_member_changed")),
            });
        }
        Ok(())
    }

    /// Why the server recorded a sale's rewards without points, once its op
    /// acked — by the op id (`create_order`: the local order id; settle:
    /// `{ticket}:settle`). `None` when the rewards were paid for normally.
    pub fn loyalty_refusal(&self, op_id: String) -> Option<String> {
        self.store
            .kv_get(&loyalty_refusal_key(&op_id))
            .ok()
            .flatten()
            .filter(|s| !s.is_empty())
            .map(|why| loyalty::refusal_notice(&why, &self.current_locale()))
    }
}

/// The detail a reward refused for want of a connection carries; the host
/// maps it to `loyalty.reward_offline` (see `coreDetailKeys`).
pub const REWARD_OFFLINE: &str = "a reward can only be redeemed online";

/// The same for a sale whose only cover is the birthday gift
/// (`loyalty.gift_offline`).
pub const GIFT_OFFLINE: &str = "the birthday gift can only be used online";

fn loyalty_refusal_key(op_id: &str) -> String {
    format!("loyalty_refused:{op_id}")
}

/// A queued/failed outbox command, projected for the sync center.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct OutboxItemView {
    pub id: String,
    /// `open_till` | `close_till` | `create_order` | …
    pub op_type: String,
    /// `pending` | `inflight` | `dead`.
    pub status: String,
    pub attempts: i64,
    pub last_error: Option<String>,
    pub event_at: String,
    /// This op is HELD: its root dead-lettered (its own dependency, or the
    /// dead `open_till` earlier in its till's queue). It is queued, not on its
    /// way — the section must not show it as merely "waiting", because nothing
    /// will move it until the root is retried or discarded.
    pub blocked: bool,
}

// ── sync center (outbox visibility + retry/discard) ──────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::exportNone)]
impl MadarCore {
    /// Queued + failed commands for the sync center (acked rows hidden), oldest
    /// first. Always succeeds offline.
    pub fn list_outbox(&self) -> Result<Vec<OutboxItemView>, CoreError> {
        let blocked: std::collections::HashSet<String> = self
            .store
            .blocked_by_dead_root()?
            .into_iter()
            .map(|(id, _)| id)
            .collect();
        Ok(self
            .store
            .list_active()?
            .into_iter()
            .map(|i| OutboxItemView {
                blocked: blocked.contains(&i.id),
                id: i.id,
                op_type: i.op_type,
                status: i.status,
                attempts: i.attempts,
                last_error: i.last_error,
                event_at: i.event_at,
            })
            .collect())
    }

    /// The owner's record of a discarded dead money op (`record_discard`).
    fn discard_record(
        &self,
        dead: &store::OutboxItem,
        approval: Option<&approvals::ApprovalView>,
    ) -> Result<store::NewOutboxOp, CoreError> {
        let branch_id = self
            .current_session()
            .and_then(|s| s.branch_id)
            .or_else(|| device::load(&self.store).branch_id)
            .unwrap_or_default();
        // What it was, as it would have been sent (capped: this is a notice,
        // not a second copy of the sale).
        let envelope = match self.replay_envelope(dead) {
            Ok((env, _)) if env.to_string().len() <= 8 * 1024 => env,
            Ok(_) => serde_json::json!({ "truncated": true, "op_type": dead.op_type }),
            Err(_) => serde_json::Value::Null,
        };
        let id = uuid::Uuid::new_v4().to_string();
        let subject = dead
            .entity_type
            .as_deref()
            .filter(|t| *t == ledger::T_ORDER)
            .and(dead.server_id.clone().or_else(|| dead.entity_id.clone()))
            .filter(|s| uuid::Uuid::parse_str(s).is_ok());
        let cmd = serde_json::json!({
            "branch_id": branch_id,
            "approval": approval.map(approvals::approval_wire),
            "request": {
                "id": id,
                "op_type": dead.op_type,
                "capability": till_review::capability_for_op(&dead.op_type, &dead.payload),
                "amount_minor": discard_amount(&dead.op_type, &dead.payload),
                "last_error": dead.last_error,
                "envelope": envelope,
                "till_id": dead.till_id.clone().filter(|t| uuid::Uuid::parse_str(t).is_ok()),
                "subject_id": subject,
                "discarded_at": self.corrected_now().rfc3339(),
            }
        });
        let (user_id, clock_offset_ms) = self.outbox_meta();
        Ok(store::NewOutboxOp {
            id: id.clone(),
            op_type: "record_discard".into(),
            idempotency_key: id,
            payload: cmd.to_string(),
            event_at: self.corrected_now().rfc3339(),
            user_id,
            clock_offset_ms,
            device_id: Some(self.lan_device_id()),
            ..Default::default()
        })
    }

    /// Allowed / needs a manager / refused: may the signed-in person throw
    /// away the dead op `id`? A refused sale, refund or cash record is money
    /// the server never booked, so throwing it away is a manager's act
    /// (`approvals.review`, CORE-W2-3); anything else is not gated.
    pub fn decide_discard(&self, id: String) -> approvals::ActDecisionView {
        let money = self
            .store
            .list_active()
            .ok()
            .and_then(|items| items.into_iter().find(|i| i.id == id && i.status == "dead"))
            .is_some_and(|i| discard_is_money(&i.op_type, &i.payload));
        if !money {
            return approvals::decision_view(&madar_authz::Decision::Allow, &self.current_locale());
        }
        match self.decide_act(DISCARD_CAP.to_string(), None, None, None) {
            d if d.outcome == "allow" => d,
            // Not askable in the spec, but a manager's PIN is exactly what
            // this needs: the sheet asks for one either way.
            _ => approvals::ActDecisionView {
                outcome: "needs_approval".into(),
                reason: i18n::tr(&self.current_locale(), "sync.discard_needs_manager"),
            },
        }
    }

    /// A manager approves throwing away a dead money op with their PIN.
    pub fn approve_discard(
        &self,
        approver_pin: String,
    ) -> Result<approvals::ApprovalView, CoreError> {
        self.approve_act(approver_pin, DISCARD_CAP.to_string(), None, None, None)
    }

    /// Discard a single DEAD command (the teller gives up on it). Returns true
    /// if a dead command with that id was removed.
    ///
    /// A dead MONEY op (a sale, a settle, a refund, a cash movement, a till's
    /// open or close, a waste, a staff drink, points, a drawer opening) is
    /// money the server never booked: it needs `approvals.review` or a
    /// manager's approval for it, and the discard is reported to the owner (a
    /// `record_discard` op queued in the same transaction: what, the amount,
    /// who, whose approval). It used to vanish with no gate and no trace
    /// (sweep 2026-12-11, CORE-W2-3).
    pub fn discard_outbox_item(
        &self,
        id: String,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<bool, CoreError> {
        let Some(dead) = self
            .store
            .list_active()?
            .into_iter()
            .find(|i| i.id == id && i.status == "dead")
        else {
            return Ok(false);
        };
        let money = discard_is_money(&dead.op_type, &dead.payload);
        // Throwing away the owner's notice of a discard (it could not be
        // delivered) queues no notice of THAT: one would die the same way and
        // the list would never empty (review round 1, N6). It is still a
        // manager's act.
        let is_notice = discard_op_of(&dead.op_type, &dead.payload) == "record_discard";
        let record = if money {
            let held = self
                .decide_act(DISCARD_CAP.to_string(), None, None, None)
                .outcome
                == "allow";
            let approved = approval.as_ref().filter(|a| a.capability == DISCARD_CAP);
            if !held && approved.is_none() {
                // Coded, so the host shows these words, not "not allowed".
                return Err(CoreError::Forbidden {
                    resource: "DISCARD_NEEDS_MANAGER".into(),
                    action: i18n::tr(&self.current_locale(), "sync.discard_needs_manager"),
                });
            }
            (!is_notice)
                .then(|| self.discard_record(&dead, approved))
                .transpose()?
        } else {
            None
        };
        // The op and the row it held go together: a rejected sale that never
        // reached the server leaves the till, a rejected void puts the sale back
        // as the server has it (offline plan B §5 "Dead letters").
        let removed = self.store.with_tx_touch(|tx, touched| {
            use rusqlite::OptionalExtension;
            let op: Option<(String, Option<String>, Option<String>, String)> = tx
                .query_row(
                    "SELECT op_type, entity_type, entity_id, payload FROM outbox WHERE id=?1 AND status='dead'",
                    [&id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
                .optional()?;
            let Some((op_type, ty, key, payload)) = op else { return Ok(false) };
            tx.execute("DELETE FROM outbox WHERE id=?1 AND status='dead'", [&id])?;
            // The owner's record goes with it, in the same transaction.
            if let Some(rec) = &record {
                store::enqueue_on(tx, rec)?;
                touched.extend(changes::tables_for_op("record_discard"));
            }
            if let (Some(ty), Some(key)) = (ty, key) {
                if ledger::is_ledger_type(&ty) {
                    ledger::local::discard(tx, &ty, &key)?;
                }
                if ty == ledger::spot::T_SPOT {
                    tx.execute("DELETE FROM ledger_spot_views WHERE id=?1 AND origin='local'", [&key])?;
                }
                if ty == ledger::T_ORDER && !EDITION {
                    // The sale never reached the server, so neither did the
                    // staff drinks it carried: they stop counting too.
                    tx.execute(
                        "DELETE FROM ledger_staff_drinks WHERE origin='local' AND json_extract(raw,'$.order_id')=?1",
                        [&key],
                    )?;
                }
                if !EDITION && ty == ledger::staff_drinks::T_STAFF_DRINK {
                    // A drink nobody will ever send is a drink the branch never
                    // spent: it stops counting against today's pool too.
                    tx.execute("DELETE FROM ledger_staff_drinks WHERE id=?1 AND origin='local'", [&key])?;
                }
                if ty == customer_sync::TYPE {
                    // The customer row is laid again without it: back to what
                    // the server has (an edit), or away (a create of this
                    // device's the server never had).
                    customer_sync::discarded(tx, &op_type, &payload, &key)?;
                    touched.push(changes::CUSTOMERS);
                }
            }
            touched.extend(changes::tables_for_op(&op_type));
            Ok(true)
        })?;
        if let (true, Some(rec)) = (removed, &record) {
            self.send_in_background(vec![rec.id.clone()]);
        }
        if removed {
            self.retract_kitchen_projection(&dead);
            self.restore_to_kitchen(&dead);
        }
        Ok(removed)
    }

    /// A counter sale reaches the kitchen screens over the LAN at once (sweep
    /// APPS-U1, from madar #21): at a branch that routes to kitchen screens
    /// (`kds` / `both`; owner, 2026-12-12), under the ids the server derives
    /// from the sale's own key, routed as the server routes it, so the synced
    /// ticket replaces this copy. No replay op: the sale itself rides the LAN
    /// as its ledger row and `order.created`.
    async fn publish_counter_sale_to_kitchen(
        &self,
        okey: &str,
        lines: &[cart::CartLineView],
        prepared: &checkout::Prepared,
    ) {
        // Only where a kitchen screen is registered (review S3): the server's
        // own rule for a counter sale; `kds` mode from printer stations alone
        // is a `till` branch for this.
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        if !self.branch_has_kitchen_screen(&branch) {
            return;
        }
        let routing = self.projection_routing();
        if !matches!(routing.mode.as_deref(), Some("kds") | Some("both")) {
            return;
        }
        let sale = &prepared.command.request;
        let lines = kds::noted(
            lines,
            sale.notes.clone().flatten().as_deref(),
            sale.kitchen_notes.as_deref().unwrap_or_default(),
        );
        let Some(mut t) =
            kds::build_fire_projection(okey, &lines, None, 1, prepared.event_at.clone(), &routing)
        else {
            return;
        };
        self.watch_projection(&t.id);
        t.source_type = "order".into();
        self.stamp_after_last_send(&mut t);
        t.kitchen_ref = prepared
            .command
            .request
            .order_ref
            .clone()
            .flatten()
            .filter(|r| !r.is_empty());
        if let Ok(data) = serde_json::to_string(&t) {
            self.lan_publish("kitchen", "kitchen.fired", data, None)
                .await;
        }
    }

    /// A fire, round or counter sale that died (refused, or thrown away) will
    /// never have its kitchen ticket. Its LAN copy stayed on every kitchen
    /// board that heard it, for ever (sweep CORE-W2-6). This device drops its
    /// own copy and tells the LAN (`kitchen.retracted`, logged under
    /// `kretract:<ticket>` so catch-up carries it to a board that joins later).
    /// Old peers do not know the event: they refresh and keep their copy.
    pub(crate) fn retract_kitchen_projection(&self, item: &store::OutboxItem) {
        let Some(kt) = projected_ticket_of(item) else {
            return;
        };
        let _ = self.store.kv_delete(&format!("{K_KDS_PROJECTED}{kt}"));
        self.withdraw_kitchen_ticket(&kt);
    }

    /// A send of an order is later than the one before it, also when this till's
    /// clock was put back in between: the screens keep the latest.
    fn stamp_after_last_send(&self, t: &mut kds::KdsTicketView) {
        let sends = lan_kds_sends(&self.store, &t.id);
        let Some(last) = sends.iter().map(kds::sent_ms).max() else {
            return;
        };
        if kds::sent_ms(t) <= last {
            if let Some(at) = madar_time::wire::from_unix_millis(last + 1) {
                t.created_at = at.rfc3339();
            }
        }
    }

    /// A projection this device published: watched until the server's answer
    /// says whether its ticket exists (review N10).
    fn watch_projection(&self, kt: &str) {
        let _ = self.store.kv_put(&format!("{K_KDS_PROJECTED}{kt}"), "1");
    }

    /// The op behind a projection was acked at feed position `seq`: once the
    /// pull has passed it, the feed says whether the server made the ticket.
    fn watch_ack(&self, item: &store::OutboxItem, seq: Option<i64>) {
        let Some(kt) = projected_ticket_of(item) else {
            return;
        };
        let key = format!("{K_KDS_PROJECTED}{kt}");
        if self.store.kv_get(&key).ok().flatten().is_none() {
            return;
        }
        let _ = self.store.kv_delete(&key);
        if let Some(seq) = seq {
            let _ = self
                .store
                .kv_put(&format!("{K_KDS_WATCH}{kt}"), &seq.to_string());
        }
    }

    /// After a pull: a LAN copy whose op the server accepted, and whose ticket
    /// the feed (past that op's ack) does not hold, will never get one: the
    /// mode or the routes changed on the server meanwhile (review N10). It is
    /// withdrawn like a refused fire.
    pub(crate) fn settle_kitchen_watches(&self) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let cursor = self
            .store
            .with_conn(|c| ledger::cursor_of(c, &branch))
            .unwrap_or(0);
        for (key, seq) in self.store.kv_list_prefix(K_KDS_WATCH).unwrap_or_default() {
            let Some(seq) = seq.parse::<i64>().ok() else {
                let _ = self.store.kv_delete(&key);
                continue;
            };
            if cursor < seq {
                continue;
            }
            let kt = key.trim_start_matches(K_KDS_WATCH).to_string();
            let known = self
                .store
                .with_conn(|c| {
                    use rusqlite::OptionalExtension;
                    let row = c
                        .query_row(
                            "SELECT 1 FROM sync_rows WHERE branch_id=?1 AND type='kitchen_ticket' AND id=?2",
                            rusqlite::params![branch, kt],
                            |_| Ok(()),
                        )
                        .optional()?
                        .is_some();
                    let gone = c
                        .query_row(
                            "SELECT 1 FROM sync_tombstones WHERE branch_id=?1 AND type='kitchen_ticket' AND id=?2",
                            rusqlite::params![branch, kt],
                            |_| Ok(()),
                        )
                        .optional()?
                        .is_some();
                    Ok(row || gone)
                })
                .unwrap_or(true);
            if !known {
                self.withdraw_kitchen_ticket(&kt);
            }
            let _ = self.store.kv_delete(&key);
        }
    }

    /// Is a kitchen screen registered at this branch (a synced `device` row of
    /// kind `kds` that is not over the plan)? The server's gate for a counter
    /// sale on the kitchen (review S3).
    fn branch_has_kitchen_screen(&self, branch: &str) -> bool {
        sync_pull::rows_of_type(&self.store, branch, "device")
            .iter()
            .any(|d| {
                d.get("kind").and_then(|k| k.as_str()) == Some("kds")
                    && !d
                        .get("plan_inactive")
                        .and_then(|p| p.as_bool())
                        .unwrap_or(false)
            })
    }

    /// Drop this device's LAN copy of a kitchen ticket and tell the LAN.
    fn withdraw_kitchen_ticket(&self, kt: &str) {
        lan_kds_drop(&self.store, kt, self.corrected_now_ms());
        self.tell_kitchens(
            format!("{RETRACT_KEY}{kt}"),
            "kitchen.retracted",
            serde_json::json!({ "kitchen_ticket_id": kt }),
        );
    }

    /// A void made here (its replay envelope) takes what the server had sent
    /// off this device's own board; its peers do the same when they hear it.
    /// A ticket called off whole is withdrawn too, for a peer that knows it by
    /// its LAN copy only.
    fn call_off_in_kitchen(&self, void: serde_json::Value) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let ids = called_off_by(&self.store, &branch, &void.to_string());
        lan_kds_call_off(&self.store, &branch, &ids);
        if void["op"] != "void_ticket_line" {
            for kt in &ids {
                self.withdraw_kitchen_ticket(kt);
            }
        }
        self.store.emit_changes([changes::KITCHEN]);
    }

    /// The server refused a void, or it was thrown away: what it called off is
    /// back on this board and on every board that heard it, to be made.
    pub(crate) fn restore_to_kitchen(&self, item: &store::OutboxItem) {
        if !matches!(
            item.op_type.as_str(),
            "void_order" | "void_ticket" | "void_ticket_line"
        ) {
            return;
        }
        let (Ok(branch), Ok((void, _))) = (self.session_branch_id(), self.replay_envelope(item))
        else {
            return;
        };
        for id in called_off_by(&self.store, &branch, &void.to_string()) {
            lan_kds_call_back(&self.store, &id);
            let data = serde_json::json!({ "id": id });
            self.tell_kitchens(format!("{RESTORE_KEY}{id}"), "kitchen.restored", data);
        }
        self.store.emit_changes([changes::KITCHEN]);
    }

    /// Log a word to the kitchen screens under its own key, once, and send it.
    fn tell_kitchens(&self, msg_id: String, event: &'static str, data: serde_json::Value) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let data = data.to_string();
        let at = self.corrected_now_ms();
        let entry = lan_sync::LogEntry {
            key: msg_id.clone(),
            topic: "kitchen".into(),
            event_type: event.into(),
            data: data.clone(),
            replay_op: None,
            origin: self.lan_device_id(),
            sent_at_ms: at,
        };
        let logged = self
            .store
            .with_conn(|c| lan_sync::log_insert(c, &branch, &entry, at))
            .unwrap_or(false);
        let relay = self.lan.lock().unwrap_or_else(|e| e.into_inner()).clone();
        if let (true, Some(relay), Ok(rt)) = (logged, relay, tokio::runtime::Handle::try_current())
        {
            rt.spawn(async move {
                relay
                    .publish_with_id(msg_id, "kitchen", event, data, None, at)
                    .await;
            });
        }
    }

    /// Subscribe to logical-table change batches (coalesced over `window_ms`),
    /// delivered to `on_batch` from a background task until it returns false.
    /// The FRB `watch_tables` stream is built on this.
    pub fn watch_tables(
        &self,
        window_ms: u64,
        on_batch: impl Fn(Vec<String>) -> bool + Send + 'static,
    ) -> Result<(), CoreError> {
        let mut sub = self.store.subscribe_changes();
        let handle = tokio::runtime::Handle::try_current().map_err(|_| CoreError::Internal {
            detail: "watch_tables needs the async runtime".into(),
        })?;
        handle.spawn(async move {
            let window = std::time::Duration::from_millis(window_ms);
            while let Some(batch) = sub.next(window).await {
                if !on_batch(batch) {
                    break;
                }
            }
        });
        Ok(())
    }

    /// Recent diagnostic warnings (newest first) — the Settings → Diagnostics
    /// feed. Captures sync dead-letters, cascade failures, and auth parks.
    pub fn recent_logs(&self) -> Vec<DiagLogView> {
        let g = self.diag.lock().unwrap_or_else(|e| e.into_inner());
        g.iter()
            .rev()
            .map(|e| DiagLogView {
                at: e.at.clone(),
                level: e.level.clone(),
                message: e.message.clone(),
            })
            .collect()
    }

    /// Clear the diagnostics feed.
    pub fn clear_logs(&self) {
        self.diag.lock().unwrap_or_else(|e| e.into_inner()).clear();
    }

    /// Server-vs-device clock skew in MINUTES (server minus device, refreshed by
    /// `refresh_connectivity`). The host shows a banner past a threshold so the
    /// teller fixes the clock before offline work is mis-timestamped.
    pub fn clock_skew_minutes(&self) -> i32 {
        (self
            .clock_skew_secs
            .load(std::sync::atomic::Ordering::Relaxed)
            / 60) as i32
    }

    /// A stored time as THIS device's clock would have shown it, for a screen
    /// that measures ages with that clock (the kitchen app): on a wrong clock
    /// both sides are then wrong alike and the age is right.
    pub fn on_device_clock(&self, rfc3339: String) -> String {
        let skew = self
            .clock_skew_secs
            .load(std::sync::atomic::Ordering::Relaxed);
        match madar_time::wire::parse_rfc3339(&rfc3339) {
            Some(at) if skew != 0 => (at.to_offset(madar_time::UtcOffset::UTC)
                - madar_time::Duration::seconds(skew))
            .rfc3339(),
            _ => rfc3339,
        }
    }

    /// A stored time on the BRANCH's wall clock (`2026-12-28T19:05:00`, no
    /// zone), for a screen that lays out a time itself (the kitchen app, by the
    /// device's 12- or 24-hour setting). `None` when it does not parse.
    pub fn branch_wall_time(&self, rfc3339: String) -> Option<String> {
        let at = madar_time::wire::parse_rfc3339(&rfc3339)?;
        let (day, time) = timefmt::wall_clock_in(at, timefmt::branch_tz(&self.store));
        Some(format!("{day}T{time}"))
    }

    /// Whether a sale is still inside its award window, by the corrected clock
    /// the award itself is stamped with (`loyalty_award`).
    pub fn loyalty_award_window_open(&self, order_created_at: &str) -> bool {
        let now = loyalty::award_pressed_at(self.corrected_now(), order_created_at);
        loyalty::award_window_open(order_created_at, &now.rfc3339())
    }

    /// Format a stored RFC3339 timestamp for DISPLAY in the BRANCH's timezone (not
    /// the device's) — the single source of truth so Swift + Kotlin render every
    /// order/shift/cash/receipt time identically (and correctly, regardless of where
    /// the device sits). Mirrors Flutter's `AppTz.local()` + `formatting.dart`.
    pub fn format_time(&self, rfc3339: String, style: timefmt::TimeStyle) -> String {
        timefmt::format(&self.store, &rfc3339, style, &self.current_locale())
    }

    /// A bare clock time of an instant in the branch zone, 12-hour
    /// (`06:02 PM`, Arabic `06:02 م`) — the staff app's clock rows. Empty or
    /// unparseable input reads `—`.
    pub fn format_clock(&self, rfc3339: String) -> String {
        timefmt::hhmm_in(
            timefmt::branch_tz(&self.store),
            &rfc3339,
            &self.current_locale(),
        )
        .unwrap_or_else(|| "—".into())
    }

    /// A row's stamp in the branch zone by the corrected clock: `06:02 PM`
    /// today, `Sep 12 · 06:02 PM` otherwise. See `display::format_stamp`.
    pub fn format_stamp(&self, rfc3339: String) -> String {
        timefmt::format_stamp(
            &self.store,
            &rfc3339,
            &self.current_locale(),
            self.corrected_now(),
        )
    }

    /// What the till shows after a close: `"show"` (the Z report, as always) or
    /// `"hide"` (only "Till closed" and the teller's own count). The person who
    /// closes decides: the signed-in person's own `teller` row value, else the
    /// branch's effective rule, else `"show"`. So a manager force-closing someone
    /// else's till gets the manager's rule. Any other value counts as absent, and
    /// it never errors (no session reads as `"show"`; an old backend sends no key).
    pub fn till_close_report(&self) -> String {
        const SHOW: &str = "show";
        let known = |v: Option<&serde_json::Value>| {
            v.and_then(|x| x.as_str())
                .filter(|s| matches!(*s, "show" | "hide"))
                .map(str::to_string)
        };
        let (user, branch) = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            match g.as_ref() {
                Some(s) => (s.snapshot.user_id.clone(), s.snapshot.branch_id.clone()),
                None => return SHOW.into(),
            }
        };
        let Some(branch) = branch else {
            return SHOW.into();
        };
        let own = sync_pull::rows_of_type(&self.store, &branch, "teller")
            .into_iter()
            .find(|v| v.get("id").and_then(|x| x.as_str()) == Some(user.as_str()))
            .and_then(|row| known(row.get("till_close_report")));
        own.or_else(|| {
            sync_pull::branch_setting(&self.store, &branch, branch_reads::F_TILL_CLOSE_REPORT.0)
                .and_then(|v| known(Some(&v)))
        })
        .unwrap_or_else(|| SHOW.into())
    }

    /// THE money string in the current language (`EGP 1,234.50` / `<LRI>1,234.50<PDI> ج.م`,
    /// U+2212 minus, `signed` adds `+`). See `display::format_money`.
    pub fn format_money(&self, minor: i64, currency: String, signed: bool) -> String {
        display::format_money(minor, &currency, &self.current_locale(), signed)
    }

    /// How long since `rfc3339` by the corrected clock: `42m`, `1h 05m`
    /// (`42 د`, `1 س 05 د`). Unparseable input reads `0m`.
    pub fn format_elapsed_since(&self, rfc3339: String) -> String {
        let secs = madar_time::wire::parse_rfc3339(&rfc3339)
            .map(|t| {
                (self.corrected_now() - t.to_offset(madar_time::UtcOffset::UTC)).whole_seconds()
            })
            .unwrap_or(0);
        display::format_elapsed(secs, &self.current_locale())
    }

    /// A duration in seconds in the current language — see `display::format_elapsed`.
    pub fn format_elapsed(&self, secs: i64) -> String {
        display::format_elapsed(secs, &self.current_locale())
    }

    /// The currency as the current language reads it (`EGP` / `ج.م`).
    pub fn currency_label(&self, code: String) -> String {
        display::currency_label(&code, &self.current_locale())
    }

    /// The branch's IANA timezone name (cached at login, or the Cairo fallback) —
    /// for any host that needs the raw zone (e.g. a platform date picker).
    pub fn branch_timezone(&self) -> String {
        timefmt::branch_tz(&self.store).name().to_string()
    }

    /// Live shift stats (sales total + order count) for the action-bar pill,
    /// derived from the orders the host already loaded via `list_till_orders`
    /// (synced + queued), voided excluded. Pure — no extra network.
    pub fn till_stats(&self, orders: Vec<orders::OrderSummaryView>) -> orders::TillStatsView {
        orders::till_stats(&orders)
    }
}

// ── Dashboard (management app) surface ───────────────────────────────────────
// Plain, NON-uniffi-exported methods consumed ONLY by the dashboard FRB crate
// (`madar-frb-dashboard`). Kept off the uniffi surface so the POS natives never
// carry them, and off `madar-frb` so the teller binary doesn't either.
impl MadarCore {
    /// Dashboard email/password sign-in (org_admin / super_admin / branch_manager).
    /// Reuses the online-login core WITHOUT the POS device/shift assumptions: no
    /// device-branch pin, no open-shift ownership gate, no offline-auth bundle,
    /// outbox drain, shift refresh, or numbering cache. Online-only — an email
    /// login has no cached offline verifier to fall back to.
    pub async fn dashboard_sign_in(
        &self,
        email: String,
        password: String,
        org_id: Option<String>,
    ) -> Result<session::SessionSnapshot, CoreError> {
        use madar_api::apis::auth_api;
        use std::sync::atomic::Ordering::Relaxed;

        let wire = session::wire_login_request(&session::LoginRequest {
            mode: session::LoginMode::Email,
            name: None,
            pin: None,
            branch_id: None,
            email: Some(email),
            password: Some(password),
            org_id,
        })?;

        // Raw POST — the dashboard carries no POS `X-Madar-Closing-Shifts` header.
        let body = self.api.post_json("/auth/login", &wire).await?;
        let resp: madar_api::models::LoginResponse =
            serde_json::from_str(&body).map_err(|e| CoreError::Internal {
                detail: format!("decode: {e}"),
            })?;

        self.api.set_bearer(Some(resp.token.clone()));
        self.unpark_outbox();
        self.borrowed_token.store(false, Relaxed);

        // The organisation's plan: the dashboard hides what a Free plan lacks.
        self.remember_plan_and_addons(resp.plan.as_deref(), resp.addons.as_deref());
        // Org-level session — no branch pin (the scope bar selects the branch).
        let mut snapshot = session::snapshot_from_login(&resp, None);
        // Admin permissions are authoritative — mirror them (best-effort: a perms
        // blip must not void an otherwise good login).
        let permissions = match auth_api::get_my_permissions(&self.api.config()).await {
            Ok(p) => {
                snapshot.permissions_loaded = true;
                session::permissions_from(&p)
            }
            Err(_) => Vec::new(),
        };
        let authz = self.fetch_authz(None).await;
        self.persist_and_set(session::SessionState {
            snapshot: snapshot.clone(),
            permissions,
            token: Some(resp.token),
            authz,
        });
        Ok(snapshot)
    }

    /// The dashboard's current explicit scope override (may be empty / partial).
    pub fn active_scope(&self) -> Option<ActiveScopeView> {
        self.active_scope
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    /// Set the dashboard's active org/branch scope and persist it. A `None`
    /// field clears that dimension (falls back to the session value on reads).
    pub fn set_active_scope(&self, org_id: Option<String>, branch_id: Option<String>) {
        let scope = ActiveScopeView { org_id, branch_id };
        if let Ok(json) = serde_json::to_string(&scope) {
            let _ = self.store.kv_put(K_DASHBOARD_SCOPE, &json);
        }
        *self.active_scope.write().unwrap_or_else(|e| e.into_inner()) = Some(scope);
    }

    /// Resolve the effective `(org_id, branch_id)` for a dashboard read: the
    /// explicit scope override layered over the session-derived scope. Errors if
    /// signed out, or if neither the override nor the session supplies an org (a
    /// super_admin must pick an org before scoped reads work).
    fn effective_scope(&self) -> Result<(String, Option<String>), CoreError> {
        let (sess_org, sess_branch) = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })?;
            (s.snapshot.org_id.clone(), s.snapshot.branch_id.clone())
        };
        let ov = self.active_scope();
        let org = ov
            .as_ref()
            .and_then(|s| s.org_id.clone())
            .or(sess_org)
            .ok_or_else(|| CoreError::Validation {
                field: "org_id".into(),
                detail: "no organization selected".into(),
            })?;
        let branch = ov.and_then(|s| s.branch_id).or(sess_branch);
        Ok((org, branch))
    }

    /// Dashboard home KPI summary for the active scope over `[from, to]`
    /// (RFC3339 strings). A specific branch uses `branch_sales`; "all branches"
    /// (no branch selected) aggregates `org_branch_comparison` — same source the
    /// web dashboard uses. Online-only.
    pub async fn dashboard_summary(
        &self,
        from: Option<String>,
        to: Option<String>,
    ) -> Result<reports::DashboardSummaryView, CoreError> {
        use madar_api::apis::reports_api;
        let (org_id, branch) = self.effective_scope()?;
        // A query `date-time` goes out as the old generated client wrote the
        // parsed value: chrono's `Display` at the caller's offset.
        let date = |s: Option<String>| {
            s.filter(|x| !x.is_empty())
                .and_then(|x| madar_time::wire::parse_rfc3339(&x))
                .map(time_compat::query_display)
        };
        let currency = self
            .current_session()
            .map(|s| s.currency_code)
            .unwrap_or_default();
        match branch {
            Some(branch_id) => {
                let params = reports_api::BranchSalesParams {
                    branch_id,
                    from: date(from),
                    to: date(to),
                    limit: Some(10),
                    // The dashboard reports on everything sold; the exclusion
                    // list is a web-only "hide these SKUs" affordance.
                    exclude_items: None,
                };
                let rep = reports_api::branch_sales(&self.api.config(), params)
                    .await
                    .map_err(net::map_api_error)?;
                Ok(reports::from_report(rep, currency, &self.current_locale()))
            }
            None => {
                let params = reports_api::OrgBranchComparisonParams {
                    org_id,
                    from: date(from),
                    to: date(to),
                    limit: None,
                };
                let rep = reports_api::org_branch_comparison(&self.api.config(), params)
                    .await
                    .map_err(net::map_api_error)?;
                Ok(reports::from_comparison(rep, currency))
            }
        }
    }

    /// Revenue trend for the active scope over `[from, to]` at `granularity`
    /// ("hourly"/"daily"/…; defaults to "daily"). All-branches uses the nil-uuid
    /// sentinel, which the timeseries endpoint rolls up. Online-only.
    pub async fn dashboard_timeseries(
        &self,
        from: Option<String>,
        to: Option<String>,
        granularity: Option<String>,
    ) -> Result<Vec<reports::DashboardTimePointView>, CoreError> {
        use madar_api::apis::reports_api;
        let (_, branch) = self.effective_scope()?;
        let branch_id = branch.unwrap_or_else(|| reports::ALL_BRANCHES_ID.to_string());
        // A query `date-time` goes out as the old generated client wrote the
        // parsed value: chrono's `Display` at the caller's offset.
        let date = |s: Option<String>| {
            s.filter(|x| !x.is_empty())
                .and_then(|x| madar_time::wire::parse_rfc3339(&x))
                .map(time_compat::query_display)
        };
        let params = reports_api::BranchSalesTimeseriesParams {
            branch_id,
            from: date(from),
            to: date(to),
            granularity: Some(granularity.unwrap_or_else(|| "daily".into())),
        };
        let points = reports_api::branch_sales_timeseries(&self.api.config(), params)
            .await
            .map_err(net::map_api_error)?;
        Ok(reports::timepoints_from(points))
    }
}

/// The backend's wrong-branch PIN refusal, as servers before its
/// `PIN_WRONG_BRANCH` code send it (`MadarRust/src/auth/handlers.rs`).
const WRONG_BRANCH_SENTENCE: &str = "You can't sign in at a till in this branch";

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Online login (PIN or email). Mints a bearer, mirrors permissions, caches
    /// the org's offline-auth bundle for later offline unlock, and persists the
    /// session to the host vault. Returns `Offline` if disconnected.
    pub async fn login(
        &self,
        req: session::LoginRequest,
    ) -> Result<session::SessionSnapshot, CoreError> {
        let body = self.ask_login(&req).await?;
        self.finish_login(&body, req.branch_id).await
    }

    /// The server's own answer to a sign-in: the body of a 200, or why not.
    async fn ask_login(&self, req: &session::LoginRequest) -> Result<String, CoreError> {
        let wire = session::wire_login_request(req)?;
        // Tell the server which open shifts THIS device is already closing (queued
        // close commands). The login guard rejects signing in over ANOTHER teller's
        // open shift, EXCEPT one we acknowledge here — that's a legitimate offline
        // handover whose close lands via /sync/replay moments after this login.
        let ack_closing = self.closing_shift_ids_csv();
        // The device id lets the server count wrong PINs against THIS tablet
        // (the growing delay, POS_SIGNIN_OVERHAUL §3.4); old servers ignore it.
        let device_id = self.lan_device_id();
        let body = self
            .api
            .post_with_header(
                "/auth/login",
                &wire,
                &[
                    (net::header::CLOSING_SHIFTS, &ack_closing),
                    (net::header::DEVICE_ID, &device_id),
                ],
            )
            .await;
        match body {
            Ok(b) => {
                let _ = self.store.kv_delete(K_PIN_BLOCKED_UNTIL);
                offline_pin::cleared(&self.store);
                Ok(b)
            }
            Err(e) => {
                if let Some(secs) = net::pin_throttle_seconds(&e) {
                    // Kept locally so the countdown survives an app restart
                    // and an offline PIN owes it too; the server stays the
                    // authority on the next online attempt.
                    offline_pin::server_wait(&self.store, secs);
                }
                // The right PIN of someone a manager removed or turned off
                // (P1). Whoever on this device's offline list that PIN opens
                // leaves it now (review S2: from the sign-in screen too, so
                // they cannot turn the Wi-Fi off and sign in offline). Typed
                // into the re-sign-in sheet of the person signed in here (a
                // stale token cannot say it, only the PIN can): they are
                // signed out with words — only when the answer is about THEM
                // (their name, or their own entry opened), never a namesake's
                // (review N2).
                if let Some(code) = net::account_ended_code(&e) {
                    let name = req.name.clone().unwrap_or_default();
                    let opened = session::forget_by_pin(
                        &self.store,
                        &name,
                        req.pin.as_deref().unwrap_or_default(),
                    );
                    if let Some(session) = self.current_session() {
                        let theirs = (!name.trim().is_empty()
                            && madar_ids::person_name::key(&name)
                                == madar_ids::person_name::key(&session.display_name))
                            || opened.contains(&session.user_id);
                        if theirs {
                            self.sign_out_removed(&session, code);
                        }
                    }
                }
                // A PIN nobody holds, said as it is offline: the app has words
                // for that one. (An e-mail sign-in's is about the password.)
                if matches!(req.mode, session::LoginMode::Pin) && net::says_wrong_pin(&e) {
                    return Err(CoreError::Unauthenticated {
                        detail: session::PIN_NOT_RECOGNIZED.into(),
                    });
                }
                Err(self.sign_in_refusal(e).await)
            }
        }
    }

    /// Install a signed-in session from the server's login answer (the body of
    /// `/auth/login`, or of `/auth/device-session` for a kitchen screen, which
    /// answers the same shape): the token, the person, their permissions, the
    /// offline bundle, the authz snapshot, then a drain and the till.
    /// `branch_id` is the device branch a PIN sign-in carried (None for email).
    async fn finish_login(
        &self,
        body: &str,
        branch_id: Option<String>,
    ) -> Result<session::SessionSnapshot, CoreError> {
        use madar_api::apis::auth_api;
        let resp: madar_api::models::LoginResponse =
            serde_json::from_str(body).map_err(|e| CoreError::Internal {
                detail: format!("decode: {e}"),
            })?;

        // Token is live from here on. A fresh token un-parks a 401-stalled
        // outbox so a re-login resumes syncing immediately.
        self.api.set_bearer(Some(resp.token.clone()));
        // Someone signed in: the last sign-out notice has been read (P1).
        let _ = self.store.kv_delete(K_SIGNED_OUT_NOTICE);
        self.auth_paused
            .store(false, std::sync::atomic::Ordering::Relaxed);
        // A fresh online login installs THIS teller's own token, so any borrowed
        // (foreign) token state is moot.
        self.borrowed_token
            .store(false, std::sync::atomic::Ordering::Relaxed);

        // The organisation's plan (Free hides the paid features). A server that
        // says nothing is Paid.
        self.remember_plan_and_addons(resp.plan.as_deref(), resp.addons.as_deref());
        let mut snapshot = session::snapshot_from_login(&resp, branch_id);
        // Sign-in is the live server check for the person's open till (decision
        // 4a): keep its answer so opening stays verified if the next call fails.
        till::remember_login_open_till(
            &self.store,
            &snapshot.user_id,
            resp.open_till.clone().flatten().map(|b| *b),
            madar_time::OffsetDateTime::now_utc(),
        );
        // Saved before anything else is asked: from here they are signed in,
        // however slow the rest is, with what this till knows of their rights
        // until the server's arrive below.
        self.persist_and_set(session::SessionState {
            snapshot: snapshot.clone(),
            permissions: Vec::new(),
            token: Some(resp.token.clone()),
            authz: None,
        });
        if let Some(branch) = snapshot.branch_id.as_deref() {
            self.adopt_feed_permissions(branch);
        }

        // Mirror permissions (best-effort — a perms blip must not void a good login).
        let permissions = match auth_api::get_my_permissions(&self.api.config()).await {
            Ok(p) => {
                snapshot.permissions_loaded = true;
                session::permissions_from(&p)
            }
            Err(_) => Vec::new(),
        };

        // Which modules the org has on: the till hides Dawam's punch and
        // expense-advance tag when it is off (minor #40). Best-effort.
        if let Some(org_id) = snapshot.org_id.as_deref() {
            self.remember_org_modules(org_id).await;
        }

        // Effective capabilities at this branch (an older backend answers 404 and
        // the legacy grid stands in).
        let authz = self.fetch_authz(snapshot.branch_id.clone()).await;
        let state = session::SessionState {
            snapshot: snapshot.clone(),
            permissions,
            token: Some(resp.token),
            authz,
        };
        self.persist_and_set(state);
        self.reopen_ended_stream();
        // Refresh the signed permission snapshot for offline unlocks (an
        // activated device only; bounded so a slow server never holds sign-in).
        let _ = tokio::time::timeout(
            std::time::Duration::from_secs(5),
            self.refresh_authz_snapshot(),
        )
        .await;

        // Cache this branch's offline-auth bundle so its people can unlock
        // offline later (best-effort — failure just means no offline unlock
        // until next login). The server serves it only to a device proving
        // its credential (sweep 2026-12-11); a tablet bound the old way gets
        // one when a manager signs in on it (`key_this_device`), which reads
        // the grants just installed — and before the drain, so the backlog
        // goes out with the till's word on who signed in on it.
        if let Some(org_id) = self.bundle_org(snapshot.org_id.clone()) {
            self.refresh_offline_bundle(&org_id, &snapshot).await;
        }

        // Drain BEFORE the host reconciles the shift. On a shared till the device
        // may hold a previous teller's backlog (e.g. the close of an online shift
        // they left offline); flushing it now — attributed to its own teller via
        // /sync/replay — means the just-signed-in teller sees the CURRENT server
        // state, not a stale open shift that's about to be closed. Best-effort.
        let _ = self.drain_outbox().await;
        // Adopt THIS teller's current shift right here (teller-scoped server query)
        // so the device cache + routing are correct the instant login returns — the
        // host needn't win a race with a separate reconcile, and a stale or another
        // teller's open shift can never leave us on the wrong screen. Best-effort.
        let _ = self.refresh_till().await;
        // Cache the branch timezone + the open shift's order-number base / branch
        // code so an OFFLINE checkout can predict the EXACT number/ref the server
        // will mint (identical post-checkout + reprint receipts). Best-effort.
        let _ = self.cache_numbering_context().await;
        Ok(snapshot)
    }

    /// A refused sign-in, worded so the person reads WHY. Every 403 used to show
    /// as one "You don't have permission to do that", which hid a paused
    /// business, a correct PIN at the wrong branch and a device the dashboard had
    /// moved behind the same sentence, and sent a shop hunting for a missing
    /// grant. Not a 403 → unchanged.
    async fn sign_in_refusal(&self, e: CoreError) -> CoreError {
        let CoreError::Forbidden { resource, action } = e else {
            return e;
        };
        let locale = self.current_locale();
        // An older backend sends the wrong-branch refusal without its code.
        let code = match resource.as_str() {
            "api" if action.trim() == WRONG_BRANCH_SENTENCE => "PIN_WRONG_BRANCH",
            r => r,
        }
        .to_string();
        let key = match code.as_str() {
            "ORG_SUSPENDED" => "login.org_suspended",
            "OWNER_PIN_NEEDS_UPDATE" => "login.owner_needs_update",
            "PRODUCTION_APP_ONLY" => "login.production_only",
            // The shop removed this till: nobody signs in on it until a new
            // code sets it up again, so it goes back to set-up. Nothing it
            // holds is touched: what is still queued goes out after that.
            "DEVICE_RETIRED" => {
                let _ = device::update(&self.store, |c| c.reconfiguring = true);
                "login.device_retired"
            }
            // The device's binding may be what is wrong, not the person: the
            // dashboard moved the tablet and nothing told it.
            "PIN_WRONG_BRANCH" if self.device_moved_elsewhere().await => {
                return CoreError::Forbidden {
                    resource: "DEVICE_MOVED".into(),
                    action: i18n::tr(&locale, "login.device_moved"),
                };
            }
            "PIN_WRONG_BRANCH" => "login.wrong_branch",
            // Our backend refused with a sentence of its own: show it rather
            // than a bare "no permission".
            "api" if !action.trim().is_empty() => {
                return CoreError::Forbidden {
                    resource: "LOGIN_REFUSED".into(),
                    action,
                };
            }
            _ => return CoreError::Forbidden { resource, action },
        };
        CoreError::Forbidden {
            resource: code,
            action: i18n::tr(&locale, key),
        }
    }

    /// Cache the branch code + IANA timezone (from `get_branch`) so an OFFLINE
    /// checkout can MINT the exact number/ref the server stores — from first boot,
    /// no synced order needed (the first login is always online, so this always runs
    /// before any offline stretch). Best-effort + online-only.
    async fn cache_numbering_context(&self) {
        let Ok((_, Some(branch_id))) = self.org_branch() else {
            return;
        };
        let wipes = self.wipe_count();
        let answer = madar_api::apis::branches_api::get_branch(
            &self.api.config(),
            madar_api::apis::branches_api::GetBranchParams { id: branch_id },
        )
        .await;
        if self.not_wiped_since(wipes).is_err() {
            return;
        }
        if let Ok(b) = answer {
            let _ = self.store.kv_put(checkout::KEY_BRANCH_TZ, &b.timezone);
            if let Some(code) = b.code.flatten().filter(|s| !s.is_empty()) {
                let _ = self.store.kv_put(checkout::KEY_BRANCH_CODE, &code);
            }
            // The receipt footer: a backend that sends the field is the truth
            // (null/blank clears it back to the default); an older backend
            // that omits it leaves the cached value alone.
            if let Some(footer) = b.org_receipt_footer.clone() {
                match footer
                    .map(|f| f.trim().to_string())
                    .filter(|f| !f.is_empty())
                {
                    Some(f) => {
                        let _ = self.store.kv_put(checkout::KEY_ORG_RECEIPT_FOOTER, &f);
                    }
                    None => {
                        let _ = self.store.kv_delete(checkout::KEY_ORG_RECEIPT_FOOTER);
                    }
                }
            }
            // The org logo, durable as the branch code/tz are, and read by the same
            // rule as the footer: null or blank means it was removed, and the
            // picture goes with its address.
            if b.org_logo_url
                .as_ref()
                .is_some_and(|l| l.as_deref().unwrap_or_default().is_empty())
            {
                let _ = self.store.kv_delete(checkout::KEY_ORG_LOGO_URL);
                let _ = self.store.blob_delete(checkout::KEY_ORG_LOGO_PNG);
            }
            if let Some(logo) = b.org_logo_url.flatten().filter(|s| !s.is_empty()) {
                let _ = self.store.kv_put(checkout::KEY_ORG_LOGO_URL, &logo);
                // Pull the logo BYTES too, so the (offline-capable) receipt
                // rasterizer can composite it without ever hitting the network.
                // Best-effort: a failure just leaves the last good cached logo
                // (or none) in place — the receipt still prints with the name.
                if let Ok(bytes) = self.api.get_url_bytes(&logo).await {
                    if !bytes.is_empty() {
                        let _ = self.store.blob_put(checkout::KEY_ORG_LOGO_PNG, &bytes);
                    }
                }
            }
        }

        // Seed the open shift's synced order-number base from the server, so the
        // very next ring-up predicts MAX(order_number)+1 (not #1) even online and
        // even right after resuming a shift that already has orders. Best-effort:
        // offline this no-ops and the base advances on ack instead.
        if let Ok(Some(shift)) = till::current(&self.store) {
            if shift.is_open {
                if let Ok(orders) = self.list_orders_for_till(shift.id.clone()).await {
                    let max = orders
                        .iter()
                        .filter_map(|o| o.order_number)
                        .max()
                        .unwrap_or(0) as i64;
                    checkout::bump_order_base(&self.store, &shift.id, max);
                }
            }
        }
    }

    /// This device's managed code — the `<DEVICE>` segment of every order_ref.
    /// Auto-assigned (stable random) on first use; the manager renames it in
    /// Settings (e.g. `T1`/`W2`/`K1`) so a branch's devices are distinct.
    pub fn device_code(&self) -> String {
        checkout::device_code_or_default(&self.store)
    }

    /// Seconds before this tablet may try a PIN again, 0 when it may now. Set
    /// from the server's growing-delay refusal (`PIN_THROTTLED`) and persisted,
    /// so the PIN pad's countdown survives a restart. The host polls it once a
    /// second while it is above zero.
    pub fn pin_wait_seconds(&self) -> u32 {
        // Counted by the steady clock, never the wall clock (`offline_pin`).
        offline_pin::wait_left(&self.store)
    }

    /// Why the last person was signed out by the core, in the app's language,
    /// when it was because a manager removed or turned off their account
    /// ("Mona's account was removed by a manager, so they were signed out. Ask
    /// someone else to sign in."). `None` otherwise. The sign-in screen shows
    /// it until the next successful sign-in clears it (P1).
    pub fn signed_out_notice(&self) -> Option<String> {
        self.store
            .kv_get(K_SIGNED_OUT_NOTICE)
            .ok()
            .flatten()
            .filter(|w| !w.trim().is_empty())
    }

    /// One-call sign-in. The online→offline decision lives HERE, not in the host
    /// UI (the One Rule): try an online `login` first; if the network is down and
    /// this is a teller PIN login, fall back to an offline unlock against the
    /// cached org bundle. Validation / auth errors propagate (no fallback) so a
    /// wrong PIN online doesn't silently try the offline path.
    pub async fn sign_in(
        &self,
        req: session::LoginRequest,
    ) -> Result<session::SessionSnapshot, CoreError> {
        // The device's bound branch is authoritative — read it from the core device
        // config (the host no longer tracks it). PIN login derives the org from it.
        let mut req = req;
        if let Some(b) = device::load(&self.store).branch_id {
            req.branch_id = Some(b);
        }

        // No device-level ownership gate: each person holds their OWN till on this
        // device (decision 6); another teller signing in gets their own.
        // Whether a connectivity failure may fall back to an offline unlock.
        // The name is optional (PIN-only sign-in): the offline unlock tries the
        // PIN against the bundle when there is none.
        let offline_ok = matches!(req.mode, session::LoginMode::Pin)
            && req.pin.is_some()
            && req.branch_id.is_some();
        let offline = |this: &Self| {
            this.unlock_offline(
                req.name.clone().unwrap_or_default(),
                req.pin.clone().unwrap_or_default(),
                req.branch_id.clone().unwrap_or_default(),
            )
        };

        // Hard-bound the online attempt: a black-holed/slow network must never
        // leave the teller on an endless spinner. On timeout → treat as offline.
        let limit = std::time::Duration::from_secs(7);
        let attempt = match tokio::time::timeout(limit, self.ask_login(&req)).await {
            // The server let them in, and `finish_login` saves that first: what
            // it asks after has a limit of its own and never undoes the sign-in.
            Ok(Ok(body)) => {
                let rest = self.finish_login(&body, req.branch_id.clone());
                Ok(match tokio::time::timeout(limit, rest).await {
                    Ok(done) => done,
                    Err(_) => self
                        .current_session()
                        .ok_or_else(|| CoreError::Unauthenticated {
                            detail: "not signed in".into(),
                        }),
                })
            }
            Ok(Err(e)) => Ok(Err(e)),
            Err(elapsed) => Err(elapsed),
        };

        match attempt {
            Ok(Ok(snapshot)) => Ok(snapshot),
            // We never really reached the backend — transport loss OR a captive
            // portal / proxy answering in its place (HTML we can't decode, or a
            // 511/407/408). PIN sign-in falls through to the cached offline
            // verifier. A genuine rejection (401/403/400) propagates so a wrong
            // PIN online is never silently retried offline.
            Ok(Err(e)) if offline_ok && net::is_connectivity_failure(&e) => offline(self),
            Ok(Err(e)) => Err(e),
            // Timed out → treat as offline.
            Err(_elapsed) if offline_ok => offline(self),
            Err(_elapsed) => Err(CoreError::Offline {
                detail: "sign-in timed out — check your connection".into(),
            }),
        }
    }

    /// Bind this device with an activation code from the dashboard
    /// (POS_SIGNIN_OVERHAUL §4) — no manager email login. The server binds the
    /// org + branch and returns the device's own credential, kept locally.
    /// Online-only. A wrong, used, expired or withdrawn code is one refusal:
    /// `Validation { field: "activation_code", detail: "activation code not valid" }`.
    pub async fn activate_device(&self, code: String) -> Result<session::BranchView, CoreError> {
        let code: String = code.chars().filter(|c| c.is_ascii_digit()).collect();
        if code.len() != 8 {
            return Err(activation_code_invalid());
        }
        // The host's version as the header carries it, without the app's name
        // (`kds/0.1.4` → `0.1.4`). It was the build-time variable alone, which
        // no build set, so every activated device recorded none.
        let version = net::app_version(self.config.app_version.as_deref());
        let version = version
            .rsplit_once('/')
            .map_or(version.as_str(), |(_, v)| v);
        // The branch whose unsent work is still on this device: a code of any
        // other branch is refused before it is spent.
        let holds = self.unsent_or_parked()?;
        let device_id = self.lan_device_id();
        let body = serde_json::json!({
            "code": code,
            "device_id": device_id,
            "holds_work_of": self.bound_branch().filter(|_| holds.is_some()),
            "device_code": self.device_code(),
            "platform": std::env::consts::OS,
            "app_version": version,
            "stays_in_shop": self.stays_in_shop(),
        });
        let text = match self.api.post_json("/auth/activate-device", &body).await {
            Ok(t) => t,
            Err(CoreError::Server { status: 404, .. }) => return Err(activation_code_invalid()),
            Err(CoreError::Server { code, .. }) if code == DEVICE_HOLDS_WORK => {
                return Err(self.holds_work(holds.as_deref().unwrap_or_default()))
            }
            // A code made for a place the other app fills: say which app to
            // type it in. The code stays free.
            Err(CoreError::Server { status, code, .. }) if code == ACTIVATION_CODE_OTHER_APP => {
                let kitchen = self
                    .config
                    .app_version
                    .as_deref()
                    .is_some_and(|v| v.starts_with("kds/"));
                let key = if kitchen || EDITION {
                    "err.activation_code_for_till"
                } else {
                    "err.activation_code_for_kitchen"
                };
                return Err(CoreError::Server {
                    status,
                    code,
                    detail: i18n::tr(&self.current_locale(), key),
                });
            }
            Err(e) => return Err(e),
        };
        let v: serde_json::Value =
            serde_json::from_str(&text).map_err(|e| CoreError::Internal {
                detail: format!("decode: {e}"),
            })?;
        let branch_id = v["branch_id"].as_str().unwrap_or_default().to_string();
        if branch_id.is_empty() {
            return Err(CoreError::Internal {
                detail: "decode: activation answer has no branch".into(),
            });
        }
        let branch_name = v["branch_name"].as_str().map(str::to_string);
        // A move wipes, and a wipe mints a new device id and drops the key: the
        // code was for this id and brought this key, so both are kept after it.
        self.set_device_branch(branch_id.clone(), branch_name.clone())?;
        self.store.kv_put("lan_device_id", &device_id)?;
        let _ = self.api.set_device_id(&device_id);
        if let Some(token) = v["device_token"].as_str() {
            self.store.kv_put(K_DEVICE_CREDENTIAL, token)?;
        }
        // The keys that sign this device's permission snapshot, and the first
        // snapshot itself. Best-effort: sign-in fetches it again.
        let _ = tokio::time::timeout(std::time::Duration::from_secs(5), async {
            self.refresh_authz_snapshot().await;
        })
        .await;
        Ok(session::BranchView {
            id: branch_id,
            name: branch_name.unwrap_or_default(),
            is_active: true,
            org_logo_url: None,
        })
    }

    /// Whose offline bundle to ask for: the session's organisation; the edition's
    /// server is one restaurant, so its address names none.
    pub(crate) fn bundle_org(&self, session: Option<String>) -> Option<String> {
        session.or_else(|| EDITION.then(String::new))
    }

    /// Fetch and cache the offline bundle, keying this tablet first when it
    /// holds no credential and the person signed in may give it one.
    pub(crate) async fn refresh_offline_bundle(&self, org_id: &str, snapshot: &session::SessionSnapshot) {
        if self.device_credential().is_none() {
            self.key_this_device().await;
        }
        let credential = self.device_credential();
        let answer = session::fetch_bundle(&self.api.config(), org_id, credential.as_deref()).await;
        session::note_bundle_answer(&self.store, &answer);
        if let Ok(bundle) = answer {
            session::cache_bundle(&self.store, &bundle, snapshot);
        }
    }

    /// A tablet bound the old way has no credential, so the server serves it
    /// no offline bundle and takes no word from it on who signed in. A
    /// manager signed in on it online keys it (`POST /devices/me/credential`,
    /// sweep 2026-12-11; the server checks `branches.edit` at the device's
    /// branch). Best-effort: a teller's sign-in is refused, and that is fine.
    async fn key_this_device(&self) {
        if !self.can("branches.edit".to_string()) {
            return;
        }
        let Ok(body) = self
            .api
            .post_json("/devices/me/credential", &serde_json::json!({}))
            .await
        else {
            return;
        };
        if let Some(token) = serde_json::from_str::<serde_json::Value>(&body)
            .ok()
            .and_then(|v| v["device_token"].as_str().map(str::to_string))
        {
            let _ = self.store.kv_put(K_DEVICE_CREDENTIAL, &token);
        }
    }

    /// Is offline sign-in off on this tablet until a manager signs in on it
    /// once (the server refused its bundle for want of a device credential)?
    pub fn offline_sign_in_needs_manager(&self) -> bool {
        self.store
            .kv_get(session::K_BUNDLE_NEEDS_SETUP)
            .ok()
            .flatten()
            .is_some()
            && self.device_credential().is_none()
    }

    /// A kitchen screen's sign-in, with no person (owner, 2026-10-11): the
    /// device credential [`Self::activate_device`] stored mints the screen's
    /// own session (`POST /auth/device-session`), installed exactly like a
    /// login. Online-only; call it after activation and whenever
    /// [`Self::device_session_due`] says so, and the kitchen never signs in.
    pub async fn device_sign_in(&self) -> Result<session::SessionSnapshot, CoreError> {
        let credential = self
            .device_credential()
            .ok_or_else(|| CoreError::Unauthenticated {
                detail: "activate this screen with a code first".into(),
            })?;
        let branch_id = self.device_config().branch_id.filter(|b| !b.is_empty());
        let body = match self
            .api
            .post_with_header(
                "/auth/device-session",
                &serde_json::json!({}),
                &[(net::header::DEVICE_TOKEN, credential.as_str())],
            )
            .await
        {
            Ok(b) => b,
            // The server refused the credential itself: the screen was retired
            // in the dashboard (or its install replaced). Nothing it holds can
            // sync any more, so it goes back to setup, as a fresh install (DV-7).
            Err(CoreError::Unauthenticated { .. }) => {
                self.wipe_device()?;
                return Err(CoreError::Unauthenticated {
                    detail: "this screen was removed from the branch; set it up again".into(),
                });
            }
            Err(e) => return Err(e),
        };
        self.finish_login(&body, branch_id).await
    }

    /// Whether this install was activated with a code (holds its own device
    /// credential). A kitchen screen without one, such as one upgraded from the
    /// PIN sign-in, must be set up with a code before it shows anything.
    pub fn has_device_credential(&self) -> bool {
        self.device_credential().is_some()
    }

    /// Whether a device-credential screen should mint a fresh session now: it
    /// holds a credential, and has no token, a token within two hours of
    /// expiring, or a token the server refused (the outbox is parked).
    pub fn device_session_due(&self) -> bool {
        if self.device_credential().is_none() {
            return false;
        }
        if self.auth_paused.load(std::sync::atomic::Ordering::Relaxed) {
            return true;
        }
        let token = self
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .and_then(|s| s.token.clone());
        match token {
            None => true,
            Some(t) => token_is_expired(
                &t,
                madar_time::OffsetDateTime::now_utc().unix_timestamp() + 2 * 3600,
            ),
        }
    }

    /// List the org's active branches — for the device-setup picker. Requires a
    /// live (manager) session; online-only.
    pub async fn list_branches(&self) -> Result<Vec<session::BranchView>, CoreError> {
        use madar_api::apis::branches_api;
        let (org_id, _) = self.org_branch()?;
        let config = self.api.config();
        if EDITION {
            return self.edition_branches().await;
        }
        let branches = ledger_ops::within(branches_api::list_branches(
            &config,
            branches_api::ListBranchesParams {
                org_id,
                include_warehouses: None,
                // A till lists selling branches only: never a factory (Release D §5.1b).
                include_factories: None,
                kind: None,
            },
        ))
        .await?;
        Ok(branches
            .into_iter()
            .filter(|b| b.is_active)
            .map(|b| session::BranchView {
                id: b.id.to_string(),
                name: b.name,
                is_active: b.is_active,
                org_logo_url: b.org_logo_url.flatten().filter(|s| !s.is_empty()),
            })
            .collect())
    }

    /// [`Self::list_branches`] from the edition's server, whose rows leave out
    /// what the shared type requires.
    async fn edition_branches(&self) -> Result<Vec<session::BranchView>, CoreError> {
        #[derive(serde::Deserialize)]
        struct Row {
            id: String,
            name: String,
            is_active: bool,
            org_logo_url: Option<String>,
        }
        let rows: Vec<Row> = serde_json::from_str(&self.api.get_text("/branches", &[]).await?)?;
        Ok(rows
            .into_iter()
            .filter(|b| b.is_active)
            .map(|b| session::BranchView {
                id: b.id,
                name: b.name,
                is_active: b.is_active,
                org_logo_url: b.org_logo_url.filter(|s| !s.is_empty()),
            })
            .collect())
    }

    /// Pull the branch-effective catalog (items + categories + addons +
    /// payment methods + discounts) and mirror the canonical JSON into the local
    /// store. Online-only; the offline reads (`list_*`) then serve this mirror.
    /// Atomic-ish: every stream is fetched before any is written, so a mid-pull
    /// failure leaves the previous mirror intact.
    pub async fn refresh_catalog(&self) -> Result<(), CoreError> {
        self.refresh_catalog_with(false).await
    }

    /// The catalog refresh. `force` skips the unified catalog's revision gate
    /// (`since`), so the device re-downloads it even when its revision number
    /// matches — the full sync's promise to fetch everything again. A revision
    /// that was never bumped (a direct database edit, a missed bump) otherwise
    /// leaves the option sheet stale no matter how often anyone syncs.
    pub(crate) async fn refresh_catalog_with(&self, force: bool) -> Result<(), CoreError> {
        let out = self.refresh_catalog_inner(force).await;
        // The catalog is its own SYNC STREAM. Recording it is what lets
        // `freshness()` tell the truth: a device whose `/sync/pull` is healthy
        // but whose catalog refresh keeps failing is NOT fresh — it is selling
        // from a menu, prices and a payment-method list that stopped moving.
        if let Ok(branch) = self.session_branch_id() {
            sync_pull::record_catalog_outcome(
                &self.store,
                &branch,
                out.as_ref().map(|_| ()),
                now_ms(),
            );
        }
        out
    }

    /// The `full=true` menu as the array `menu::K_MENU_ITEMS` holds. Asks for
    /// the compact body (`compact_menu`) and puts its group options back; an
    /// older server's array is kept as it came. A body this till cannot read
    /// whole is never stored: the plain array is fetched once instead.
    async fn fetch_menu_items(&self, q: &[(&str, String)]) -> Result<String, CoreError> {
        let mut cq = q.to_vec();
        cq.push((compact_menu::QUERY.0, compact_menu::QUERY.1.into()));
        let body = self.api.get_text("/menu-items", &cq).await?;
        match compact_menu::rows_to_store(body) {
            Ok(rows) => Ok(rows),
            Err(why) => {
                obs::capture_bg_warning(
                    "catalog.compact_menu_fallback",
                    format!("{why}; fetching the plain menu"),
                );
                self.api.get_text("/menu-items", q).await
            }
        }
    }

    async fn refresh_catalog_inner(&self, force: bool) -> Result<(), CoreError> {
        use madar_api::apis::{discounts_api, menu_api, payment_methods_api};

        let (org_id, branch_id) = self.org_branch()?;
        let wipes = self.wipe_count();

        // Menu items — full, branch-effective shape via raw GET (the typed
        // `list_menu_items` is `Vec<MenuItem>` and would drop sizes/slots).
        let mut q: Vec<(&str, String)> = vec![("full", "true".into())];
        if !EDITION {
            q.insert(0, ("org_id", org_id.clone()));
        }
        if let Some(b) = &branch_id {
            q.push(("branch_id", b.clone()));
        }
        let menu_items_json = self.fetch_menu_items(&q).await?;

        // Addons — the plain `/addon-items` array (NOT `/catalog`): it's
        // branch-effective AND embeds each addon's ingredients (the recipe
        // preview needs them). Raw GET because the embedded `quantity_used` is a
        // BigDecimal string the generated `AddonItem` (f64) can't decode.
        let mut aq: Vec<(&str, String)> = vec![("org_id", org_id.clone())];
        if let Some(b) = &branch_id {
            aq.push(("branch_id", b.clone()));
        }
        // Once the changefeed sends addons they come from its rows
        // (`project_pull_mirrors`); the GET stays for a server that does not.
        let addons_from_feed = branch_id.as_deref().is_some_and(|b| {
            self.pull_feed_complete(b) && sync_pull::feed_has_type(&self.store, b, "addon_item")
        });
        let addons_json = if addons_from_feed || EDITION {
            // The edition's server sends them in the feed and nowhere else.
            self.store
                .kv_get(menu::K_ADDONS)?
                .unwrap_or_else(|| "[]".into())
        } else {
            self.api.get_text("/addon-items", &aq).await?
        };

        let categories_json = if EDITION {
            self.api.get_text("/categories", &[]).await?
        } else {
            let categories = menu_api::list_categories(
                &self.api.config(),
                menu_api::ListCategoriesParams {
                    org_id: org_id.clone(),
                },
            )
            .await
            .map_err(net::map_api_error)?;
            serde_json::to_string(&categories)?
        };

        // Payment methods + discounts are CHECKOUT-time data — not needed to render
        // or FIRE the menu. A role that can read the menu but not these (a WAITER
        // fires tickets and never tenders, so it has no payment_methods:read grant)
        // must STILL get its catalog. So these are best-effort — but best-effort
        // means "leave the mirror alone" on a failure, never "write an empty list
        // over it": a 403 or a blip used to wipe every payment method and discount
        // this till had, and the next sale could not be taken
        // (OFFLINE_B_DESIGN §0, audit row 5). Once the changefeed holds a full
        // snapshot, payment methods come from it (`project_pull_mirrors`) and
        // this GET is skipped.
        let feed = branch_id
            .as_deref()
            .is_some_and(|b| self.pull_feed_complete(b));
        let payment_methods = if feed {
            None
        } else {
            payment_methods_api::list_payment_methods(&self.api.config())
                .await
                .ok()
        };

        let discounts = if EDITION {
            None // from the feed
        } else {
            discounts_api::list_discounts(
                &self.api.config(),
                discounts_api::ListDiscountsParams {
                    org_id: org_id.clone(),
                },
            )
            .await
            .ok()
        };

        // Unified catalog (menu unification, `GET /catalog/sync`): the new
        // modifier model with branch-effective prices, revision-gated via
        // `since`. BEST-EFFORT by design — an old backend (404), a
        // not-yet-backfilled org, or a branchless session just leaves the key
        // untouched and every reader falls back to the legacy projection.
        let unified_json: Option<String> = match &branch_id {
            Some(b) if !EDITION => {
                let mut uq: Vec<(&str, String)> = vec![("branch_id", b.clone())];
                if let Some(rev) = menu::unified_revision(&self.store).filter(|_| !force) {
                    uq.push(("since", rev.to_string()));
                }
                match self.api.get_text("/catalog/sync", &uq).await {
                    // changed:false ⇒ device is current; KEEP the existing mirror.
                    Ok(body) if menu::unified_unchanged(&body) => None,
                    Ok(body) => Some(body),
                    Err(_) => None,
                }
            }
            _ => None,
        };

        // All required streams fetched OK → commit the mirror in ONE transaction.
        let methods_json = payment_methods
            .as_ref()
            .map(serde_json::to_string)
            .transpose()?;
        let discounts_json = discounts.as_ref().map(serde_json::to_string).transpose()?;
        let mut rows: Vec<(&str, &str)> = vec![
            (menu::K_MENU_ITEMS, &menu_items_json),
            (menu::K_CATEGORIES, &categories_json),
            (menu::K_ADDONS, &addons_json),
        ];
        if let Some(unified) = unified_json.as_deref() {
            rows.push((menu::K_UNIFIED, unified));
        }
        if let Some(m) = methods_json.as_deref() {
            rows.push((menu::K_PAYMENT_METHODS, m));
        }
        if let Some(d) = discounts_json.as_deref() {
            rows.push((menu::K_DISCOUNTS, d));
        }
        self.not_wiped_since(wipes)?;
        self.store.kv_put_many(&rows)?;
        // Combos were removed (2026-09): drop the mirror an older build wrote.
        let _ = self.store.kv_delete(menu::K_RETIRED_BUNDLES);
        self.store
            .emit_changes([changes::CATALOG, changes::PAYMENT_METHODS]);

        // A catalog sync also re-pulls the branch context (code, timezone, ORG LOGO
        // URL) + re-seeds the order-number base — the same get_branch persisted the
        // same durable kv way. So the manual "sync data" button refreshes a changed
        // logo/branch too, not just the menu. Best-effort: a branch-fetch hiccup
        // never fails the catalog commit above.
        let _ = self.cache_numbering_context().await;

        // Floor layout + held orders + transfer waitlist — best-effort, like
        // payment methods: a 403/404 (older backend, no grant) leaves the
        // mirrors untouched and the feature simply stays hidden.
        self.refresh_floor_and_held().await;

        // Image phase — AFTER the data commit, best-effort, time-budgeted.
        // Downloads whatever the fresh catalog references that isn't on disk
        // yet and evicts orphans; a flaky CDN can never fail the catalog.
        self.sync_catalog_images().await;
        // Step animations, same discipline: only what THIS menu references,
        // orphans evicted, failures swallowed. Nothing outside a manual sync
        // ever downloads one.
        self.sync_step_animations().await;
        // The kv mirrors (and possibly the on-disk images) just changed —
        // drop the parsed snapshot so the next read re-projects.
        self.invalidate_catalog_cache();
        Ok(())
    }

    /// Best-effort pull of the floor layout + held orders + transfer waitlist
    /// into their kv mirrors. Never fails the caller: a signed-out session, an
    /// older backend (404), or a missing grant (403) just leaves the mirrors as
    /// they are. Entries with a STILL-PENDING local op keep their optimistic
    /// state (the op is the truth until it drains).
    async fn refresh_floor_and_held(&self) {
        let Ok(branch) = self.session_branch_id() else {
            return;
        };
        let q = [("branch_id", branch.clone())];
        // Once this branch holds a full changefeed snapshot the floor mirror is
        // rebuilt from the synced rows (`project_pull_mirrors`, contract §10.3
        // A6); the per-resource GETs stay only for a device that has not
        // completed its first full pull.
        if self.pull_feed_complete(&branch) {
            let _ = self.pull(false).await;
        } else if let (Ok(sections), Ok(tables)) = (
            self.api.get_text("/floor/sections", &q).await,
            self.api.get_text("/floor/tables", &q).await,
        ) {
            if held::save_floor(&self.store, &sections, &tables).is_ok() {
                self.reapply_pending_floor_ops();
            }
        }

        // Held orders are NOT pulled. A parked order is this terminal's own
        // draft -- it has no server copy to reconcile with, and asking for one
        // was the whole reason parking needed a network at all.
        //
        // Transfers still ARE pulled, so they still need the pending-op guard.
        // It must not be empty here: a FULL pull rebuilds the mirror from the
        // server list alone, so a transfer this device created but has not yet
        // drained (the server has never heard of it) would be dropped outright
        // and disappear from the waitlist while its op sits in the outbox.
        // Once the branch holds a full changefeed snapshot the waitlist comes
        // from the feed (`project_pull_mirrors`), cursored by seq: no
        // wall-clock `since` pull at all.
        if self.pull_feed_complete(&branch) {
            return;
        }
        let protect = self.pending_held_ids();
        // A feed cursor (`seq:…`) is not a `since` time: start the list over.
        let tcursor = self
            .store
            .kv_get(held::K_TRANSFERS_CURSOR)
            .ok()
            .flatten()
            .filter(|c| !c.starts_with(held::FEED_CURSOR_PREFIX));
        let mut tq: Vec<(&str, String)> = vec![("branch_id", branch)];
        if let Some(c) = &tcursor {
            tq.push(("since", c.clone()));
        }
        if let Ok(body) = self.api.get_text("/floor/transfers", &tq).await {
            let _ = held::merge_transfers(&self.store, &body, tcursor.is_none(), &protect);
        }
    }

    /// Put this till's still-queued floor answers back on a freshly written
    /// floor mirror, so a pull never flickers the room back to what the server
    /// knew before them.
    pub(crate) fn reapply_pending_floor_ops(&self) {
        // A queued seat / "Not here yet" / no-show keeps its optimistic state
        // on the canvas until it drains, in its place among the rest.
        // Re-apply a QUEUED local clear on top of the fresh pull, so a
        // table the teller just bussed does not flicker back to dirty
        // between this pull and its drain.
        //
        // Queued HOLDS and RELEASES ride the same rail, in queue order:
        // a table this till just parked an order on must not read free
        // between the park and its drain, or the canvas invites the
        // teller to seat somebody on top of their own draft.
        if let Ok(items) = self.store.pending() {
            for i in &items {
                if !matches!(
                    i.op_type.as_str(),
                    "clear_table" | "hold_table" | "release_table" | stay::OP
                ) {
                    self.reapply_booking_op(i);
                    continue;
                }
                let Ok(cmd) = serde_json::from_str::<held::TableStateCommand>(&i.payload) else {
                    continue;
                };
                if i.op_type == stay::OP {
                    if let Some(said) = stay::queued(&cmd.request) {
                        let _ = stay::set_local(&self.store, &cmd.table_id, &said);
                    }
                    continue;
                }
                let status = match i.op_type.as_str() {
                    "hold_table" => "seated",
                    // The party ate: the table is waiting for a cloth, not
                    // free.
                    "release_table"
                        if cmd.request.get("bus").and_then(|b| b.as_bool()) == Some(true) =>
                    {
                        "dirty"
                    }
                    _ => "free",
                };
                let _ = held::set_table_state_local(
                    &self.store,
                    &cmd.table_id,
                    Some(status),
                    None,
                    false,
                    // When they sat, not when this read runs.
                    Some(
                        cmd.request["seated_at"]
                            .as_str()
                            .unwrap_or(&self.corrected_now().rfc3339()),
                    ),
                );
            }
        }
    }

    /// Re-pull the floor layout + held orders + transfer waitlist NOW. The
    /// host calls this when it opens a floor surface or when a `floor.*`
    /// realtime event lands (a manager re-arranged the room in the dashboard,
    /// another till seated a party). Best-effort: offline leaves the mirrors
    /// untouched and the canvas keeps rendering what it has.
    pub async fn refresh_floor(&self) -> Result<(), CoreError> {
        // Once the branch holds a full snapshot the floor, the waitlist and the
        // arrivals are rows the feed keeps current (realtime nudges a pull; the
        // core's fallback poll covers a dropped stream): a screen opening asks
        // the server nothing. Before it, the first snapshot is what is missing.
        let branch = self.session_branch_id()?;
        if !self.pull_feed_complete(&branch) {
            self.nudge_sync();
        }
        Ok(())
    }

    /// Re-apply one queued booking op (seat, "Not here yet", no-show) on top of
    /// a fresh pull, so the arrivals list and the canvas keep the teller's
    /// answer until the cloud confirms it.
    fn reapply_booking_op(&self, i: &store::OutboxItem) {
        let (id, status) = match i.op_type.as_str() {
            "seat_booking" => {
                match serde_json::from_str::<bookings::SeatBookingCommand>(&i.payload) {
                    Ok(c) => {
                        self.show_seated(&c, &i.event_at);
                        (c.booking_id, "seated")
                    }
                    Err(_) => return,
                }
            }
            "unseat_booking" => {
                match serde_json::from_str::<bookings::UnseatBookingCommand>(&i.payload) {
                    Ok(c) => {
                        self.show_waiting(&c);
                        (c.booking_id, "confirmed")
                    }
                    Err(_) => return,
                }
            }
            "no_show_booking" => {
                match serde_json::from_str::<bookings::NoShowBookingCommand>(&i.payload) {
                    Ok(c) => (c.booking_id, "no_show"),
                    Err(_) => return,
                }
            }
            _ => return,
        };
        let _ = held::set_booking_status_local(&self.store, &id, status);
    }

    /// Transfer ids with a queued-but-unacked local op — their mirror entries
    /// must not be clobbered by a pull until the op lands.
    ///
    /// Held orders used to be half of this guard. They are not any more: a
    /// parked draft is device-local and queues nothing, so there is no in-flight
    /// window for a pull to race. Only the transfer wishes, which are real
    /// server state, still need protecting.
    fn pending_held_ids(&self) -> Vec<String> {
        let Ok(items) = self.store.pending() else {
            return Vec::new();
        };
        items
            .iter()
            .filter_map(|i| match i.op_type.as_str() {
                "create_table_transfer" | "cancel_table_transfer" | "fulfill_table_transfer" => {
                    serde_json::from_str::<held::TransferOpCommand>(&i.payload)
                        .ok()
                        .map(|c| c.transfer_id)
                }
                _ => None,
            })
            .collect()
    }

    /// The org's logo URL for the current branch, from the durable kv mirror
    /// (`cache_numbering_context`/`refresh_catalog` persist it from `get_branch`).
    /// `None` until the first online branch fetch. The host reads this as the
    /// source of truth for the receipt logo, so it survives restarts + offline and
    /// refreshes on a manual data sync.
    pub fn org_logo_url(&self) -> Option<String> {
        self.store
            .kv_get(checkout::KEY_ORG_LOGO_URL)
            .ok()
            .flatten()
            .filter(|s| !s.is_empty())
    }

    /// Local file path of the cached org logo (downloaded by the image phase
    /// of `refresh_catalog`) — `None` until the first successful sync. The
    /// host renders the receipt-preview logo from this, fully offline.
    pub fn org_logo_local_path(&self) -> Option<String> {
        self.org_logo_url()
            .and_then(|u| self.images.path_if_cached(&u))
    }

    /// Place the current cart as an order: price it (client-authoritative),
    /// queue an idempotent `create_order` command, clear the cart, and try to
    /// send now. Works offline — the order stays queued and `queued_offline` is
    /// `true` on the receipt until it syncs. Errors if there's no open shift,
    /// the cart is empty, or the payment method is unknown.
    pub async fn checkout(
        &self,
        table_id: Option<String>,
        input: checkout::CheckoutInput,
    ) -> Result<checkout::ReceiptView, CoreError> {
        let (branch_id, tax_policy, teller_name) = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })?;
            let branch = s
                .snapshot
                .branch_id
                .clone()
                .ok_or_else(|| CoreError::Validation {
                    field: "branch_id".into(),
                    detail: "session has no branch".into(),
                })?;
            (
                branch,
                s.snapshot.counter_policy(),
                s.snapshot.display_name.clone(),
            )
        };
        self.refuse_sale_while_signed_out()?;
        let shift = till::current(&self.store)?
            .filter(|s| s.is_open)
            .ok_or_else(|| CoreError::Validation {
                field: "shift".into(),
                detail: "no open shift".into(),
            })?;
        // "Who's serving?": on a branch that asks at Charge, no sale without
        // someone who can ring sales here. Before anything is checked online
        // or queued. A branch that asks at the handover names nobody here: the
        // sale's handover does (`serve_pick`).
        let at_handover = self.serve_ask() == teller_pick::ServeAsk::AtHandover;
        let picked = if at_handover {
            None
        } else {
            self.resolve_sold_by(input.sold_by.as_deref(), false)?
        };

        // One person per sale: the member spending a balance and the customer
        // it is for are never two people (see `one_person`).
        let mut input = input;
        (input.customer_id, input.loyalty_customer_id) =
            self.one_person(input.customer_id.take(), input.loyalty_customer_id.take());

        // Rewards give away goods against a balance any till can spend: refused
        // offline, and re-checked against the server's current card first.
        if !input.loyalty_redemptions.is_empty() {
            let lines = cart::lines(&self.store, table_id.as_deref())?;
            self.verify_rewards(
                input.loyalty_customer_id.as_deref(),
                &loyalty::reward_lines_from_cart(&lines),
                &input.loyalty_redemptions,
            )
            .await?;
        }

        self.ensure_methods_available(
            std::iter::once(input.payment_method_id.as_str())
                .chain(input.splits.iter().map(|s| s.payment_method_id.as_str()))
                .chain(input.tip_payment_method_id.as_deref()),
        )?;
        // Staff drinks, re-decided on the catalogue and the pool's list as they
        // stand NOW. A mark that had to go changes the total the teller was
        // shown, so the charge stops and says why; the cart is already right
        // and the next tap rings it. Nothing is lost.
        if let Some(why) = self
            .refresh_staff_marks(table_id.as_deref())
            .into_iter()
            .next()
        {
            return Err(CoreError::Validation {
                field: "staff_drink".into(),
                detail: why,
            });
        }
        let now = self.corrected_now().rfc3339();
        let prepared = checkout::prepare(
            &self.store,
            table_id.as_deref(),
            &self.current_locale(),
            &branch_id,
            &shift.id,
            &input,
            &tax_policy,
            now,
        )?;

        let mut prepared = prepared;
        // The sale split across the people who served it ("Split by item"),
        // over the lines as this sale prices them. Refused here, before
        // anything is queued, unless every unit has a person and the tip adds
        // up. One person for everything is that person's sale; a split names
        // its lead as `sold_by`.
        let serve = if at_handover {
            None
        } else {
            self.resolve_serve_split(
                &prepared.serve_lines,
                input.serve_split.as_ref(),
                input.tip_minor,
            )?
        };
        let picked = self.picked_for_split(picked, serve.as_ref());
        // Each staff line against the pool, in order; their ledger rows ride
        // the sale's transaction below.
        let (staff_rows, staff_pool_after) = self.settle_staff_lines(&mut prepared, &shift.id)?;
        // The discount, re-decided on the sale's REAL figures (the cart may have
        // grown since it was applied): allowed, covered by the manager approval
        // kept with the cart, or refused before anything is committed.
        if let Some(kind) = prepared.command.request.discount_kind.clone().flatten() {
            let r = &prepared.command.request;
            let amount = r.discount_amount.flatten();
            let bps = r.discount_percent_bps.flatten().map(i64::from);
            if let Some(req) = discounts::discount_request(&kind, amount, bps) {
                let kept = cart::discount_approval(&self.store, table_id.as_deref())?;
                let approval = self.discount_authority(&req, kept)?;
                let (me, _) = self.outbox_meta();
                let r = &mut prepared.command.request;
                r.discount_applied_by = me
                    .as_deref()
                    .and_then(|u| uuid::Uuid::parse_str(u).ok())
                    .map(Some);
                r.discount_approval_id = approval
                    .as_ref()
                    .and_then(|a| uuid::Uuid::parse_str(&a.id).ok())
                    .map(Some);
                prepared.command.approval = approval.as_ref().map(approvals::approval_wire);
            }
        }
        // Per-device numbering (contract §4.7): the minted RRRR is the order number,
        // sent with the device code and the till's verification.
        // Started by someone else and resumed here: both people ride the sale
        // (queue.rs rule 5). A resume approval only overrides a discount
        // approval already set above when one was actually needed — a sale
        // can carry at most one approval on the wire, and a resumed order
        // with its own discount is the rarer case that would need both; the
        // resume approval wins there since it is the one gating the sale
        // being replayed at all.
        let (started_by, resume_approval) = self.sale_started_by(table_id.as_deref());
        prepared.command.started_by = started_by;
        // The picked person rides INSIDE the request (the replay envelope's
        // `request` body), attribution only; `teller_id` stays the signed-in
        // person. Nobody picked: the key is left out, as before.
        prepared.command.request.sold_by = picked.as_ref().map(|p| Some(p.id));
        // Named at the handover: the server keeps the sale's basis and credits
        // it from the handover's pick.
        if at_handover {
            prepared.command.request.serve_at_handover = Some(Some(true));
        }
        // The split rides beside it: each cart line by its position in
        // `items`, and the tip by person exactly as the sheet showed it.
        if let Some(serve_split::Resolved::Split(split)) = &serve {
            prepared.command.request.serve_split =
                Some(Some(Box::new(split.wire(|i, _| {
                    u32::try_from(i).ok().map(serve_split::LineName::Index)
                }))));
        }
        if resume_approval.is_some() {
            prepared.command.approval = resume_approval;
        }
        // The manager approval that unlocked a staff drink rides the same one
        // slot, when nothing above needed it (the server flags a pooled line
        // whose author lacks the act and brought no approval — it never
        // refuses a replayed sale over it).
        if prepared.command.approval.is_none() {
            prepared.command.approval = prepared
                .staff_lines
                .iter()
                .find_map(|s| s.approval.as_ref())
                .map(approvals::approval_wire);
        }
        let dev = self.lan_device_id();
        let code = checkout::device_code_or_default(&self.store);
        if let Some(n) = prepared.receipt.order_number {
            prepared.command.request.order_number = Some(Some(n as i32));
            prepared.command.device = Some(checkout::OrderDeviceStamp {
                device_id: dev.clone(),
                device_code: code.clone(),
                order_number: n,
                verification: match shift.verification.as_str() {
                    "server" | "lan" => shift.verification.clone(),
                    _ => "unverified".into(),
                },
            });
            prepared.receipt.display_number = checkout::display_number(&code, n);
        }
        // Queue the durable command. Idempotent on the client order UUID (both
        // the outbox `id` and the in-body `idempotency_key`), gated behind the
        // till's open if that hasn't synced yet.
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let okey = prepared.order_id.to_string();
        let op = store::NewOutboxOp {
            id: okey.clone(),
            op_type: "create_order".into(),
            idempotency_key: okey.clone(),
            payload: serde_json::to_string(&prepared.command)?,
            event_at: prepared.event_at.clone(),
            // Behind the till's open; else behind the customer the sale names
            // when that customer was added on this till and is still queued,
            // so the server knows the customer before it attaches it.
            depends_on_seq: match self.store.live_seq_of(&shift.id)? {
                Some(seq) => Some(seq),
                None => match input.customer_id.as_deref() {
                    Some(c) => self.store.live_seq_of(&format!("customer:{c}"))?,
                    None => None,
                },
            },
            user_id: user_id.clone(),
            clock_offset_ms,
            till_id: Some(shift.id.clone()),
            entity_type: Some(ledger::T_ORDER.into()),
            entity_id: Some(okey.clone()),
            ..Default::default()
        };
        // The sale's row and its outbox op commit together (offline plan B §5):
        // the history, the drawer and the Z report see it the instant it is rung.
        let picked_id = picked.as_ref().map(teller_pick::Picked::id_string);
        // Printed as "Served by" in place of the signed-in teller: the one
        // person, or a split's people largest first ("Ahmed, Sara").
        prepared.receipt.served_by_name = match &serve {
            Some(serve_split::Resolved::Split(split)) => self.serve_split_names(split),
            _ => None,
        }
        .or_else(|| picked.as_ref().and_then(|p| p.name.clone()));
        let mut row = ledger::local::order_json(
            &prepared.command,
            &okey,
            &ledger::local::Ringer {
                teller_id: user_id.as_deref().unwrap_or(""),
                teller_name: &teller_name,
                sold_by: picked_id.as_deref(),
                sold_by_name: picked.as_ref().and_then(|p| p.name.as_deref()),
            },
            &ledger::views::payment_method_rows(&self.store),
        );
        // A split sale's row carries each person's part, as the feed's will:
        // the till's own "By person" credits them at once, offline included.
        if let (Some(serve_split::Resolved::Split(split)), Some(obj)) =
            (&serve, row.as_object_mut())
        {
            let r = &prepared.receipt;
            obj.insert(
                "serve_shares".into(),
                self.serve_shares_json(
                    split,
                    &madar_money::serve::Figures {
                        subtotal: madar_money::Minor::new(r.subtotal_minor),
                        discount: madar_money::Minor::new(r.discount_minor),
                        tax: madar_money::Minor::new(r.tax_minor),
                        service_charge: madar_money::Minor::new(r.service_charge_minor),
                        delivery_fee: madar_money::Minor::new(r.delivery_fee_minor),
                        total: madar_money::Minor::new(r.total_minor),
                        tip: madar_money::Minor::new(r.tip_minor),
                    },
                ),
            );
        }
        // A sale named at the handover keeps its basis on its row, as the
        // server's will: each line by its position, under the sale's own unit
        // (derived from its key, so it is known offline).
        if at_handover {
            if let (Some(obj), Ok(key)) = (row.as_object_mut(), uuid::Uuid::parse_str(&okey)) {
                let unit = madar_flow::ids::unit_id(key).to_string();
                obj.insert(
                    "serve_basis".into(),
                    serve_pick::basis_of(
                        &prepared.serve_lines,
                        |i, _| i.to_string(),
                        |_, _| Some(unit.clone()),
                    ),
                );
            }
        }
        // The receipt this sale printed travels with its row, so it can be
        // previewed before it syncs — offline, from the device's own ledger,
        // through the same renderer the printer used.
        ledger::local::stash_receipt(&mut row, &prepared.receipt);
        // The cart is spent WITH the sale, in its transaction (TILL-U1): a
        // clear after the commit could fail, or the app die, between the two,
        // leaving a rung sale behind a "failed" Charge with its cart still
        // full, and the next tap rang it twice. What emptying the cart
        // writes is captured from `cart::clear` itself, so the two can never
        // drift; the held order in hand is read before it goes.
        let in_hand = cart::draft_in_hand(&self.store, table_id.as_deref());
        // What the kitchen is told was sold (T6), read before the cart is spent.
        let sold_lines = cart::lines(&self.store, table_id.as_deref()).unwrap_or_default();
        let ((), spent_cart) = self
            .store
            .kv_capture(|| cart::clear(&self.store, table_id.as_deref()))?;
        self.store.with_tx_touch(|tx, touched| {
            ledger::local::commit_order(tx, &op, &row)?;
            // The pool entries land WITH the sale: counted the instant it is
            // rung, offline or not, and never for a cart that was abandoned.
            for drink in &staff_rows {
                ledger::staff_drinks::upsert(tx, drink, "local")?;
            }
            store::apply_kv_writes(tx, &spent_cart)?;
            touched.extend(changes::tables_for_op("create_order"));
            if !staff_rows.is_empty() {
                touched.extend(changes::tables_for_op(ledger::staff_drinks::T_STAFF_DRINK));
            }
            Ok(())
        })?;
        // The sale is committed locally and its cart is spent: from here on
        // nothing reports the charge as failed. A held order it was resumed
        // from is completed HERE, with the sale, not only by the host's
        // `complete_draft` afterwards (which is then a no-op).
        if let Some(id) = in_hand {
            let _ = self.complete_draft(id, None);
        }
        self.publish_counter_sale_to_kitchen(&okey, &sold_lines, &prepared)
            .await;
        // The counter's other till must not spend the same drink: the peers
        // hear each one now. No replay op of its own — the drink rides the
        // ORDER's envelope, which the LAN already carries.
        for drink in &staff_rows {
            self.lan_publish("orders", "staff_drink.recorded", drink.to_string(), None)
                .await;
        }

        // Sent in the background: the sale is committed locally, so the
        // receipt returns now (queued) and the ack folds in when it lands.
        let order_id = prepared.order_id.to_string();
        self.send_in_background(vec![order_id.clone()]);
        // Unreadable now means "say queued", never an error: the sale is rung.
        let still_pending = self
            .store
            .pending()
            .map_or(true, |p| p.iter().any(|i| i.id == order_id));
        let mut receipt = prepared.receipt;
        receipt.queued_offline = still_pending;
        receipt.teller_name = Some(teller_name).filter(|s| !s.trim().is_empty());
        receipt.loyalty_notice = self.loyalty_refusal(order_id.clone());
        // How the pool stands after this sale's staff drinks — or, when the
        // answer already came from a server that cannot price them, that.
        receipt.staff_notice = self
            .staff_old_server_notice(order_id)
            .or_else(|| staff_pool_after.as_ref().map(|p| self.staff_done_label(p)));
        Ok(receipt)
    }

    /// A replayed sale whose rewards the server recorded without points: kept
    /// for the screen that rang it ([`Self::loyalty_refusal`]) and said in the
    /// sync log, never swallowed.
    fn note_loyalty_refusal(&self, op_id: &str, ack: &serde_json::Value) {
        if let Some(why) = ack
            .get("loyalty_redemption_refused")
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
        {
            let _ = self.store.kv_put(&loyalty_refusal_key(op_id), why);
            self.push_diag("warn", format!("reward recorded without points: {why}"));
        }
    }

    /// Force a sync now — drains the outbox. Cancellable/idempotent.
    pub(crate) async fn push_and_refresh(&self) -> Result<(), CoreError> {
        // An explicit push should recover a SPURIOUSLY parked queue — but only on
        // proof that the bearer is good, never on the assumption that an unexpired
        // one must be. A token the backend refuses stays parked, and the banner
        // now says so instead of waiting for it to lapse.
        self.unpark_if_token_accepted().await;
        // Adopt any new tax policy BEFORE pricing anything else: a till that
        // has been running since before a rate change would otherwise keep
        // building bills the server will refuse. The feed carries it
        // (`branch_settings.tax_policy`, adopted with every pull); only a feed
        // without it asks `/auth/me`, and only on this explicit sync.
        let branch = self.session_branch_id().unwrap_or_default();
        if crate::sync_pull::branch_setting(&self.store, &branch, "tax_policy").is_none() {
            self.refresh_tax_policy().await;
        }
        // An explicit sync clears the offline (no-count) backoff so a backlog built
        // during an outage flushes NOW, not after the ~15s network-retry window.
        let _ = self.store.clear_network_backoff();
        let drained = self.drain_outbox().await;
        // Before the branch's first full snapshot the floor still comes from its
        // own endpoints; after it, the pull that follows this push carries it.
        if !self.pull_feed_complete(&branch) {
            self.refresh_floor_and_held().await;
        }
        drained
    }

    /// Re-read the branch's tax policy from the backend and adopt it.
    ///
    /// This is what makes a rate changed in the dashboard reach a till. The
    /// policy used to be cached once, at online login, and never looked at
    /// again — so a device that stayed signed in for a month priced every bill
    /// under whatever the rate was when someone last signed in. That was
    /// merely wrong before. It is now an OUTAGE: the server refuses an order
    /// whose total disagrees with its own, so a till holding a stale rate
    /// cannot complete a sale until it signs in again.
    ///
    /// Best-effort and silent. Offline, the cached policy is still the best
    /// answer available, and failing a sync over it would be worse than
    /// pricing under yesterday's rate for one more shift.
    async fn refresh_tax_policy(&self) {
        use madar_api::apis::auth_api;
        // Only with a live bearer: an offline-unlocked session has no token,
        // and there is nothing to ask.
        let has_token = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            g.as_ref().map(|s| s.token.is_some()).unwrap_or(false)
        };
        if !has_token {
            return;
        }
        let Ok(me) = auth_api::me(&self.api.config()).await else {
            return;
        };
        self.remember_plan(me.plan.as_deref());
        // Dawam is offered only once the server has said the module is on; a
        // till that never kept that answer asks again here (an explicit sync).
        if !self.org_modules_known() {
            if let Some(org_id) = self.current_session().and_then(|s| s.org_id) {
                self.remember_org_modules(&org_id).await;
            }
        }
        let p = &me.tax_policy;
        self.adopt_tax_policy(
            p.tax_rate,
            p.tax_inclusive,
            p.service_charge_rate,
            p.service_charge_taxable,
            me.require_table_for_orders.unwrap_or(false),
        );
    }

    /// Adopt a tax policy (and the require-table switch) the shop changed since
    /// sign-in: the session, its blob, and the offline cache.
    pub(crate) fn adopt_tax_policy(
        &self,
        tax_rate: f64,
        tax_inclusive: bool,
        service_charge_rate: f64,
        service_charge_taxable: bool,
        requires_table: bool,
    ) {
        let blob = {
            let mut g = self.session.write().unwrap_or_else(|e| e.into_inner());
            match g.as_mut() {
                Some(s) => {
                    let changed = s.snapshot.tax_rate != tax_rate
                        || s.snapshot.tax_inclusive != tax_inclusive
                        || s.snapshot.service_charge_rate != service_charge_rate
                        || s.snapshot.service_charge_taxable != service_charge_taxable
                        || s.snapshot.require_table_for_orders != requires_table;
                    if !changed {
                        None
                    } else {
                        s.snapshot.tax_rate = tax_rate;
                        s.snapshot.tax_inclusive = tax_inclusive;
                        s.snapshot.service_charge_rate = service_charge_rate;
                        s.snapshot.service_charge_taxable = service_charge_taxable;
                        // Switching this on changes the till's HOME SCREEN, so
                        // it has to arrive the same way a rate does — on sync,
                        // not on the next sign-in.
                        s.snapshot.require_table_for_orders = requires_table;
                        Some((s.to_blob(), s.snapshot.clone()))
                    }
                }
                None => None,
            }
        };
        if let Some((blob, snapshot)) = blob {
            let _ = self.store.blob_put(session::K_SESSION_BLOB, &blob);
            // And the offline cache, so the next unlock without a network
            // starts from the new policy rather than the one it was born with.
            session::cache_org_config(&self.store, &snapshot);
        }
    }

    /// Requeue every dead command (clearing its error) and try to send now.
    /// Best-effort — offline just leaves them pending again.
    pub async fn retry_outbox(&self) -> Result<(), CoreError> {
        self.unpark_if_token_accepted().await;
        self.store.requeue_dead()?;
        self.drain_outbox().await
    }

    /// The connectivity heartbeat: ping the backend, update the live `online`
    /// flag + clock skew, and drain the outbox on success. The host calls this on
    /// foreground + on a timer so the offline/clock-skew banners and the sync
    /// chip reflect reality without waiting for the next deliberate action.
    /// Returns the new online state.
    /// If the live session is authenticated (holds a token) but its permissions
    /// never loaded — a blip during sign-in left `permissions_loaded == false`, so
    /// `has_permission` stays optimistically OPEN for the session lifetime (audit
    /// #26) — re-fetch them now and lock the gate to the real grants. A token-LESS
    /// offline-unlock can't fetch (no bearer); its security is enforced server-side
    /// at `/sync/replay` instead (audit #12).
    async fn refresh_permissions_if_needed(&self) {
        use madar_api::apis::auth_api;
        let needs = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            g.as_ref()
                .map(|s| s.token.is_some() && !s.snapshot.permissions_loaded)
                .unwrap_or(false)
        };
        if !needs {
            return;
        }
        let Ok(p) = auth_api::get_my_permissions(&self.api.config()).await else {
            return;
        };
        let perms = session::permissions_from(&p);
        let branch = self.current_session().and_then(|s| s.branch_id);
        let authz = self.fetch_authz(branch).await;
        // Update under the write lock, capture the blob, then RELEASE before
        // the store write (keep lock scopes minimal; the store has its own).
        let blob = {
            let mut g = self.session.write().unwrap_or_else(|e| e.into_inner());
            match g.as_mut() {
                Some(s) if s.token.is_some() && !s.snapshot.permissions_loaded => {
                    s.permissions = perms;
                    if authz.is_some() {
                        s.authz = authz;
                    }
                    s.snapshot.permissions_loaded = true;
                    Some(s.to_blob())
                }
                _ => None,
            }
        };
        if let Some(blob) = blob {
            let _ = self.store.blob_put(session::K_SESSION_BLOB, &blob);
        }
    }

    /// The FAST half of a connectivity check: one `/health` probe and nothing
    /// else. A reachable server flips `online` at once (and un-gates the
    /// backlog) so the pill can say so immediately; the drain and the pull that
    /// follow a reconnect are [`refresh_connectivity`]'s job and can take
    /// minutes on a big backlog. A failed probe changes nothing here — one
    /// blip is not proof of offline; `refresh_connectivity` confirms that.
    pub async fn probe_connectivity(&self) -> bool {
        match self.api.ping().await {
            Ok(skew) => {
                if let Some(s) = skew {
                    self.clock_skew_secs
                        .store(s, std::sync::atomic::Ordering::Relaxed);
                    let _ = self.store.kv_put("clock_skew_secs", &s.to_string());
                }
                self.set_online(true);
                let _ = self.store.clear_network_backoff();
                true
            }
            Err(_) => false,
        }
    }

    pub async fn refresh_connectivity(&self) -> bool {
        let was_online = self.current_session().map(|s| s.online).unwrap_or(false);
        match self.api.ping().await {
            Ok(skew) => {
                if let Some(s) = skew {
                    self.clock_skew_secs
                        .store(s, std::sync::atomic::Ordering::Relaxed);
                    // Persist so a later cold offline boot stamps corrected times.
                    let _ = self.store.kv_put("clock_skew_secs", &s.to_string());
                }
                // /health reached a server → online (a fast recovery signal; also
                // resets the unconfirmed-failure streak).
                self.set_online(true);
                // Connectivity is CONFIRMED, so this is the moment a park can be
                // tested rather than guessed at: one authenticated request says
                // whether the bearer is still good. Accepted ⇒ the park was a portal
                // blip and the queue resumes; refused ⇒ it was real, the park holds,
                // and the banner is now up asking for a re-login.
                self.unpark_if_token_accepted().await;
                // Connectivity is CONFIRMED — un-gate the offline backlog so it
                // drains on this pass instead of waiting out the network window.
                let _ = self.store.clear_network_backoff();
                let _ = self.drain_outbox().await; // best-effort
                                                   // Reconnect: one incremental changefeed pull (§10.3 A7). A check
                                                   // while already online only drains: an ack nudges its own pull,
                                                   // realtime nudges the rest, and the scheduler's fallback poll
                                                   // covers a dropped stream — so the host's drain timer and every
                                                   // screen that checks connectivity on entry ask nothing more.
                if !was_online
                    || (!self.realtime_live()
                        && !self
                            .scheduler
                            .poll_running
                            .load(std::sync::atomic::Ordering::SeqCst))
                {
                    let _ = self.pull(false).await;
                }
                // Lock the client permission gate to the REAL grants if a sign-in
                // perms-blip left it optimistically open (audit #26) — now that
                // connectivity is confirmed, re-fetch.
                self.refresh_permissions_if_needed().await;
                true
            }
            Err(_) => {
                use std::sync::atomic::Ordering::Relaxed;
                // A lone failed /health probe is NOT proof we're offline: a waking
                // radio / DNS-TLS-not-ready right after a resume or rotation errs the
                // first request, then recovers. CONFIRM against a REAL network op
                // before dropping the banner: drain the backlog, and let the SEND
                // outcome decide (`drain_outbox` sets `online` from it — an ack ⇒
                // online, a transport failure ⇒ offline).
                //
                // The failed probe is ONE piece of evidence and always counts. A
                // backlog whose every row is inside its backoff gate (or waiting on
                // a dependency) sends nothing, and treating "there is a backlog" as
                // "the drain will tell us" left the banner reading online forever
                // while the network was gone (OFFLINE_B_DESIGN §0, audit row 4).
                //
                // The drain that follows then adds its OWN evidence through the same
                // counter (`drain_outbox` → `note_connectivity`): a send that also
                // lost its transport is a second failure, so probe-fail + send-fail
                // reaches K_OFFLINE_CONFIRM on this very pass and the banner drops
                // without waiting for another round. An ACK instead proves the probe
                // was the blip — `note_connectivity(true)` resets the streak and we
                // stay online. Either way it takes TWO samples to go offline and ONE
                // to come back.
                self.note_connectivity(false);
                let flushable = self.api.has_bearer() && !self.auth_paused.load(Relaxed);
                if flushable {
                    let _ = self.drain_outbox().await;
                }
                self.current_session().map(|s| s.online).unwrap_or(false)
            }
        }
    }

    /// Connectivity evidence from a request that is not an outbox send (a probe
    /// or a changefeed pull): success confirms online at once; a failure counts
    /// toward [`K_OFFLINE_CONFIRM`] so one blip cannot flap the banner.
    pub(crate) fn note_connectivity(&self, reachable: bool) {
        use std::sync::atomic::Ordering::Relaxed;
        if reachable {
            self.set_online(true);
        } else if self.offline_probe_fails.fetch_add(1, Relaxed) + 1 >= K_OFFLINE_CONFIRM {
            self.set_online(false);
        }
    }

    /// Is the device's SSE stream connected right now?
    pub(crate) fn realtime_live(&self) -> bool {
        self.realtime_connected
            .load(std::sync::atomic::Ordering::Relaxed)
    }

    /// Fetch a synced order's full detail (lines + modifiers) — the expanded
    /// history row. Offline-durable for any order seen online (cached).
    pub async fn order_detail(
        &self,
        order_id: String,
    ) -> Result<orders::OrderDetailView, CoreError> {
        let o = self.order_full_for(&order_id).await?;
        Ok(orders::order_detail_view(&o, &self.current_locale()))
    }

    // ── Loyalty ─────────────────────────────────────────────────────────────
    // Identify the member at the till and, when they have earned it, hand over a
    // reward. Points are never awarded here: earning rides in the order's own
    // payload (`CheckoutInput::loyalty_customer_id`) and the server computes it
    // from the sale's totals, on the live path and on replay alike.

    /// The branch's programme: is there one, what does it collect, what is it
    /// called. Write-through cached, so a till that opens a tender screen
    /// offline still knows whether to draw the *Member ›* control at all.
    ///
    /// Unlike a BALANCE this is safe to serve stale: a programme's name and
    /// mode change about once, and drawing yesterday's name beats hiding a
    /// working feature because the link is down. A shop that has never
    /// reached the server since binding reads the wire default — disabled —
    /// which errs towards showing nothing rather than a control that fails.
    pub async fn loyalty_settings(&self) -> Result<loyalty::LoyaltyProgrammeView, CoreError> {
        use madar_api::apis::loyalty_api;
        // The branch's EFFECTIVE programme rides its synced settings row.
        let src = self.branch_field::<serde_json::Value>(branch_reads::F_LOYALTY)?;
        if matches!(src, branch_reads::Source::Fill(_)) {
            self.fill_branch_field_once(branch_reads::F_LOYALTY, |me, branch_id| async move {
                let config = me.api.config();
                let s = ledger_ops::within(loyalty_api::get_loyalty_settings(
                    &config,
                    loyalty_api::GetLoyaltySettingsParams {
                        branch_id: Some(branch_id),
                    },
                ))
                .await?;
                Ok(serde_json::to_value(s)?)
            });
        }
        let settings = loyalty::settings_from_value(src.value().as_ref());
        Ok(loyalty::programme_view(&settings, &self.current_locale()))
    }

    /// Look a member up from a scanned pass barcode, or by phone when their
    /// phone is dead.
    ///
    /// Online-only, deliberately: a balance is shared state that any till in the
    /// org can move, and showing a stale number to a customer is worse than
    /// asking the teller to reconnect. The error says exactly that.
    pub async fn loyalty_lookup(
        &self,
        token: Option<String>,
        phone: Option<String>,
    ) -> Result<loyalty::LoyaltyScanView, CoreError> {
        use madar_api::apis::loyalty_api;
        let branch = self.session_branch_id()?;
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(CoreError::Offline {
                detail: "a points balance can only be looked up online".into(),
            });
        }
        let branch_uuid = uuid::Uuid::parse_str(&branch).map_err(|_| CoreError::Validation {
            field: "branch_id".into(),
            detail: "session branch is not a uuid".into(),
        })?;
        let mut request = madar_api::models::LookupRequest::new(branch_uuid);
        // Trimmed, and empty treated as absent: a barcode field that lost focus
        // must not be sent as a token the server then reports as "no member".
        request.token = token
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .map(Some);
        request.phone = phone
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty())
            .map(Some);
        if request.token.is_none() && request.phone.is_none() {
            return Err(CoreError::Validation {
                field: "token".into(),
                detail: "scan a card or type a phone number".into(),
            });
        }
        let config = self.api.config();
        let result = ledger_ops::within(loyalty_api::loyalty_lookup(
            &config,
            loyalty_api::LoyaltyLookupParams {
                lookup_request: request,
            },
        ))
        .await?;
        Ok(loyalty::scan_view(
            &result,
            self.corrected_now(),
            &self.current_locale(),
        ))
    }

    /// Re-read a member already attached to this sale, by id: the balance, the
    /// catalogue and the shop's per-order cap as the server holds them NOW.
    /// Online-only, like the scan.
    pub async fn loyalty_refresh(
        &self,
        customer_id: String,
    ) -> Result<loyalty::LoyaltyScanView, CoreError> {
        use madar_api::apis::loyalty_api;
        let branch = self.session_branch_id()?;
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(CoreError::Validation {
                field: String::new(),
                detail: REWARD_OFFLINE.into(),
            });
        }
        let bad = |f: &str| CoreError::Validation {
            field: f.into(),
            detail: "not a uuid".into(),
        };
        let branch_uuid = uuid::Uuid::parse_str(&branch).map_err(|_| bad("branch_id"))?;
        let member = uuid::Uuid::parse_str(&customer_id).map_err(|_| bad("customer_id"))?;
        let mut request = madar_api::models::LookupRequest::new(branch_uuid);
        request.customer_id = Some(Some(member));
        let config = self.api.config();
        let result = ledger_ops::within(loyalty_api::loyalty_lookup(
            &config,
            loyalty_api::LoyaltyLookupParams {
                lookup_request: request,
            },
        ))
        .await?;
        Ok(loyalty::scan_view(
            &result,
            self.corrected_now(),
            &self.current_locale(),
        ))
    }

    /// Add a sale's points to a member's balance — the button on the receipt,
    /// and on a past order in the history.
    ///
    /// Unlike the lookup this is a WRITE, so it works offline (owner,
    /// 2026-12-01): with no connection, or when the round trip fails, the press
    /// is stamped and queued, and drains through `/sync/replay` into the very
    /// same server code. That is why the window is anchored to when the button
    /// was pressed rather than when the op arrived: a till that was offline for
    /// two days still credits an award its teller made in time.
    ///
    /// The queued press keeps whatever named the member: the card as scanned,
    /// the typed phone, or the customer already on the sale. The card is NOT
    /// looked up here (this till holds no card tokens); the server says whose
    /// it is on drain. The outcome names the customer when this till's own
    /// list knows them, and never a balance.
    ///
    /// A refusal from the server is never queued: it reaches the teller worded
    /// in their language when the server sent a code
    /// (`loyalty::AWARD_REFUSAL_CODES`); an older server's sentence is shown as
    /// it always was. A queued press the server later refuses is a stuck row
    /// with that same reason (`Idem::No` in `replay_envelope`).
    ///
    /// The window is checked here as well as on the server. This copy stops a
    /// pointless queued op; the server's copy is the one that decides.
    pub async fn loyalty_award(
        &self,
        order_id: Option<String>,
        order_key: Option<String>,
        order_created_at: String,
        token: Option<String>,
        phone: Option<String>,
        // The member already identified for this sale, if the card was scanned
        // at the till. Then collecting the points needs no second scan.
        customer_id: Option<String>,
    ) -> Result<loyalty::LoyaltyAwardOutcome, CoreError> {
        use madar_api::apis::loyalty_api;
        let branch = self.session_branch_id()?;
        let locale = self.current_locale();
        let now = loyalty::award_pressed_at(self.corrected_now(), &order_created_at);
        if !loyalty::award_window_open(&order_created_at, &now.rfc3339()) {
            return Err(CoreError::Validation {
                field: "order".into(),
                detail: format!(
                    "points can only be added within {} hours of a sale",
                    loyalty::AWARD_WINDOW_HOURS
                ),
            });
        }
        let branch_uuid = uuid::Uuid::parse_str(&branch).map_err(|_| CoreError::Validation {
            field: "branch_id".into(),
            detail: "session branch is not a uuid".into(),
        })?;

        let mut request = madar_api::models::AwardRequest::new(branch_uuid);
        request.order_id = order_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(Some);
        request.order_key = order_key
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(Some);
        request.token = token
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty())
            .map(Some);
        request.phone = phone
            .map(|p| p.trim().to_string())
            .filter(|p| !p.is_empty())
            .map(Some);
        request.customer_id = customer_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(Some);
        if request.order_id.is_none() && request.order_key.is_none() {
            return Err(CoreError::Validation {
                field: "order".into(),
                detail: "no order to add points to".into(),
            });
        }
        // A card scanned at the till already named the customer, and the order
        // remembers it. Requiring a SECOND scan to collect the points for the
        // same sale is what made this read as two unrelated features standing
        // at one counter.
        if request.token.is_none() && request.phone.is_none() && request.customer_id.is_none() {
            return Err(CoreError::Validation {
                field: "token".into(),
                detail: "scan a card or type a phone number".into(),
            });
        }
        // The moment of the press, on the device's corrected clock. The drain
        // rebases it again by the measured offset before sending, so a till with
        // a wrong clock is not punished by the server's bounds.
        request.requested_at = Some(Some(time_compat::serde_text(now)));

        // The sale, or a table bill's settle (`{ticket}:settle`, SYNC-6), while
        // it is still in this till's queue.
        let sale_on_its_way = || -> Result<Option<i64>, CoreError> {
            let Some(key) = order_key.as_deref() else {
                return Ok(None);
            };
            Ok(self
                .store
                .live_seq_of(key)?
                .max(self.store.live_seq_of(&format!("{key}:settle"))?))
        };
        // The Done card asks the moment the sale is queued: give the sale a
        // moment to land, so the teller gets the real balance.
        if sale_on_its_way()?.is_some() {
            self.send_soon(Vec::new()).await;
        }
        // Still on its way: the server would say it knows no such sale. The
        // press queues behind it.
        let depends_on_seq = sale_on_its_way()?;
        if depends_on_seq.is_none() && self.current_session().map(|s| s.online).unwrap_or(false) {
            match loyalty_api::loyalty_award(
                &self.api.config(),
                loyalty_api::LoyaltyAwardParams {
                    award_request: request.clone(),
                },
            )
            .await
            {
                // `already_awarded` rides back out with the balance: a second
                // press on the same sale is safe (the ledger is unique per
                // order), and the teller is told it was already collected
                // rather than shown a second "added".
                Ok(result) => return Ok(loyalty::award_outcome(&locale, &result)),
                Err(e) => {
                    // A refusal the server gave a code for is worded in the
                    // teller's language, from the same table the stuck list uses.
                    if let madar_api::apis::Error::ResponseError(rc) = &e {
                        if let Some((code, words)) =
                            loyalty::award_refusal_words(&locale, &rc.content)
                        {
                            return Err(CoreError::Server {
                                status: rc.status.as_u16(),
                                code,
                                detail: words,
                            });
                        }
                    }
                    match net::map_api_error(e) {
                        // The session said online but the round trip failed:
                        // the offline case arriving a moment late. Queue the
                        // press rather than losing it.
                        CoreError::Offline { .. } | CoreError::Transient { .. } => {}
                        // Anything else is a real answer from the server (the
                        // window has closed, the card is not ours, the program
                        // is off) and must reach the teller instead of being
                        // queued to fail again later.
                        other => return Err(other),
                    }
                }
            }
        }

        // Who the press is for, as far as this till can say without the server.
        let name_of = |r: &madar_api::models::AwardRequest| {
            self.known_customer_name(
                r.customer_id.flatten().map(|id| id.to_string()).as_deref(),
                r.phone.clone().flatten().as_deref(),
            )
        };
        let name = name_of(&request);

        // One waiting press per sale, or the stuck list shows the sale twice:
        // a new press takes the waiting one's place (the number may have been
        // corrected). One already on its way stands, and so does its name.
        let sale =
            |r: &madar_api::models::AwardRequest| (r.order_id.flatten(), r.order_key.flatten());
        let waiting = self
            .store
            .list_active_of_types(&["award_loyalty_points"])?
            .into_iter()
            .filter_map(|op| {
                let cmd = serde_json::from_str::<loyalty::AwardCommand>(&op.payload).ok()?;
                (sale(&cmd.request) == sale(&request)).then_some((op.id, cmd.request))
            })
            .next();

        // Gated behind the SALE when that sale is itself still queued
        // (`depends_on_seq` above): the order's outbox id is its client-minted
        // key, the same `order_key` this award names.
        let cmd = loyalty::AwardCommand { request };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("loyalty_award:{}", uuid::Uuid::new_v4());
        let op = store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "award_loyalty_points".into(),
            idempotency_key: op_id,
            payload: serde_json::to_string(&cmd)?,
            event_at: now.rfc3339(),
            depends_on_seq,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        };
        let queued = self.store.with_tx_touch(|tx, touched| {
            if let Some((id, _)) = &waiting {
                let on_its_way =
                    "SELECT EXISTS(SELECT 1 FROM outbox WHERE id=?1 AND status='inflight')";
                if tx.query_row(on_its_way, [id], |r| r.get(0))? {
                    return Ok(false);
                }
                tx.execute("DELETE FROM outbox WHERE id=?1 AND status<>'acked'", [id])?;
            }
            store::enqueue_on(tx, &op)?;
            touched.extend(changes::tables_for_op(&op.op_type));
            Ok(true)
        })?;
        if let (false, Some((_, first))) = (queued, &waiting) {
            let name = name_of(first);
            return Ok(loyalty::award_queued(&locale, name.as_deref()));
        }
        // Try to send it straight away; offline simply leaves it queued.
        self.send_in_background(Vec::new());
        // Queued: there is no balance to show yet. The outcome says so in as
        // many words rather than inventing a number.
        Ok(loyalty::award_queued(&locale, name.as_deref()))
    }

    /// Re-render a synced order as a receipt for reprint — same ESC/POS path as a
    /// fresh receipt. Offline-durable for any order seen online (cached).
    pub async fn render_order_receipt(
        &self,
        order_id: String,
        store_name: String,
        currency: String,
        width: u32,
        brand: receipt::PrinterBrand,
    ) -> Result<Vec<u8>, CoreError> {
        let receipt = self.receipt_view_for(&order_id).await?;
        Ok(self.render_receipt(receipt, store_name, currency, width, brand))
    }

    /// Project a synced order into a ReceiptView (no bytes) — for an on-screen
    /// receipt preview before reprinting. Offline-durable for any order seen online.
    pub async fn order_receipt_view(
        &self,
        order_id: String,
    ) -> Result<checkout::ReceiptView, CoreError> {
        self.receipt_view_for(&order_id).await
    }

    /// THE one way a receipt is resolved, for the preview and for the printer
    /// alike — so what a teller looks at is what came out of the printer.
    ///
    /// Local rows first, network last (the network rule): a sale this device
    /// holds in full projects straight from its row; a sale it RANG but has not
    /// synced answers from the receipt stashed on that row, which is the only
    /// record of it that exists anywhere yet; only a sale this device has never
    /// seen goes to the server, and that is the one case that still fails
    /// offline, in the core's words.
    async fn receipt_view_for(&self, order_id: &str) -> Result<checkout::ReceiptView, CoreError> {
        let old_server = self.staff_old_server_notice(order_id.to_string());
        let locale = self.current_locale();
        let names = loyalty::feed_track_names(
            &self.store,
            &self.session_branch_id().unwrap_or_default(),
            &locale,
        );
        if let Some(full) = ledger::views::order_full(&self.store, order_id)? {
            let mut r = orders::order_to_receipt_with(&full, &locale, &names);
            r.staff_notice = old_server;
            self.name_payments(&mut r);
            return Ok(r);
        }
        if let Some(receipt) = ledger::local::queued_receipt(&self.store, order_id)? {
            return Ok(receipt);
        }
        let o = self.order_full_for(order_id).await?;
        let mut r = orders::order_to_receipt_with(&o, &locale, &names);
        r.staff_notice = old_server;
        self.name_payments(&mut r);
        Ok(r)
    }

    /// A server's order names its payments by code (`card`); the first receipt
    /// printed their names in the till's language, so this one does too.
    fn name_payments(&self, r: &mut checkout::ReceiptView) {
        r.payment_label = self.payment_method_label(std::mem::take(&mut r.payment_label));
        for p in &mut r.payments {
            p.label = self.payment_method_label(std::mem::take(&mut p.label));
        }
    }

    /// Search the branch's orders ACROSS shifts (history lookup) with optional
    /// filters (status / teller / payment method / from-to dates) + pagination
    /// (50/page, 1-based). Online-only — the shift-scoped list is the offline path,
    /// so a Server/Network error surfaces rather than returning a stale snapshot.
    pub async fn search_orders(
        &self,
        status: Option<String>,
        teller_name: Option<String>,
        payment_method: Option<String>,
        from: Option<String>,
        to: Option<String>,
        page: u32,
    ) -> Result<orders::OrderSearchPage, CoreError> {
        use madar_api::apis::orders_api;
        let branch_id = {
            let g = self.session.read().unwrap_or_else(|e| e.into_inner());
            let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
                detail: "not signed in".into(),
            })?;
            s.snapshot
                .branch_id
                .clone()
                .ok_or_else(|| CoreError::Validation {
                    field: "branch_id".into(),
                    detail: "session has no branch".into(),
                })?
        };
        let blank = |s: Option<String>| s.filter(|x| !x.is_empty());
        let date = |s: Option<String>| {
            s.filter(|x| !x.is_empty())
                .and_then(|x| madar_time::wire::parse_rfc3339(&x))
        };
        let f_status = blank(status);
        let f_teller = blank(teller_name);
        let f_payment = blank(payment_method);
        let f_from = date(from);
        let f_to = date(to);
        let per_page = 50i64;
        let params = orders_api::ListOrdersParams {
            customer_id: None,
            branch_id: Some(branch_id),
            till_id: None,
            updated_after: None,
            page: Some(page.max(1) as i64),
            per_page: Some(per_page),
            teller_name: f_teller.clone(),
            waiter_name: None,
            payment_method: f_payment.clone(),
            status: f_status.clone(),
            // As the old generated client wrote the parsed value: chrono's
            // `Display` at the caller's offset.
            from: f_from.map(time_compat::query_display),
            to: f_to.map(time_compat::query_display),
            order_type: None,
            service_mode: None,
            exclude_items: None,
            channel: None,
            include_items: Some(false),
        };
        // Online by nature (every till in the branch, any age): refused offline
        // at once, and never waits past the read timeout.
        if !self.current_session().map(|s| s.online).unwrap_or(false) {
            return Err(CoreError::Offline {
                detail: "searching every till needs a connection".into(),
            });
        }
        let config = self.api.config();
        let resp = ledger_ops::within(orders_api::list_orders(&config, params)).await?;
        if let Some(o) = resp.data.first() {
            timefmt::remember_payload_tz(&self.store, &o.timezone);
        }
        let mut orders: Vec<_> = resp.data.iter().map(orders::from_server).collect();
        let mut total = resp.total.max(0) as u32;
        let has_more = resp.page * resp.per_page < resp.total;
        // Surface still-queued OFFLINE orders on page 1, else search history is
        // silently missing them. Apply the data-driven filters (status / payment /
        // date); a teller filter excludes them (no echoed teller name yet). Dedup
        // by order_ref against the server page (an order that just synced is there).
        if page.max(1) == 1 && f_teller.is_none() {
            let unsent = ledger::views::unsent_orders(&self.store)?;
            let q: Vec<orders::OrderSummaryView> = unsent
                .into_iter()
                .filter(|o| {
                    f_status.as_deref().is_none_or(|s| o.status == s)
                        && f_payment.as_deref().is_none_or(|p| o.payment_label == p)
                        && {
                            let c = madar_time::wire::parse_rfc3339(&o.created_at);
                            f_from.is_none_or(|f| c.is_some_and(|c| c >= f))
                                && f_to.is_none_or(|t| c.is_some_and(|c| c <= t))
                        }
                })
                .collect();
            let server_len = orders.len();
            orders = orders::merge_for_view(q, orders);
            total += (orders.len() - server_len) as u32; // count the queued ones we added
        }
        Ok(orders::OrderSearchPage {
            orders,
            page: page.max(1),
            total,
            has_more,
        })
    }

    /// Void a synced order (mistake/refund). Queues an idempotent `void_order`
    /// command keyed `{order_id}:void` and tries to send now; works offline.
    /// History reflects it immediately via the pending-void overlay. Only synced
    /// orders (with a server id) can be voided — a queued order isn't on the
    /// server yet.
    pub async fn void_order(
        &self,
        order_id: String,
        reason: String,
        note: Option<String>,
        restore_inventory: bool,
    ) -> Result<(), CoreError> {
        self.void_order_approved(order_id, reason, note, restore_inventory, None)
            .await
    }

    /// [`Self::void_order`] carrying a manager's approval (phase 5).
    /// What this till holds as refunded against a sale, named by its server id
    /// or its client key: every refund row, queued or synced.
    fn refunded_on(&self, order_id: &str) -> Result<i64, CoreError> {
        self.store.with_conn(|c| {
            use rusqlite::OptionalExtension;
            let server_id: Option<String> = c
                .query_row(
                    "SELECT server_id FROM ledger_orders WHERE (okey=?1 OR server_id=?1) \
                       AND server_id IS NOT NULL LIMIT 1",
                    [order_id],
                    |r| r.get(0),
                )
                .optional()?;
            let sid = server_id.unwrap_or_else(|| order_id.to_string());
            Ok(c.query_row(
                "SELECT COALESCE(SUM(amount), 0) FROM ledger_refunds WHERE order_id IN (?1, ?2)",
                [order_id, sid.as_str()],
                |r| r.get::<_, i64>(0),
            )?)
        })
    }

    pub async fn void_order_approved(
        &self,
        order_id: String,
        reason: String,
        note: Option<String>,
        restore_inventory: bool,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<(), CoreError> {
        // Must be signed in (the replay needs a token).
        if !self.is_authenticated() {
            return Err(CoreError::Unauthenticated {
                detail: "not signed in".into(),
            });
        }
        // A sale that has given money back demonstrably happened (TILL-5): the
        // server refuses its void (`ORDER_REFUNDED`), so voiding it here took
        // it off this till's drawer and history at once and left a stuck row
        // the counter could not understand, hours later. Any refund this till
        // holds for it — queued or synced — refuses the void now, in the
        // server's own words.
        if self.refunded_on(&order_id)? > 0 {
            return Err(CoreError::Validation {
                field: "order_id".into(),
                detail: i18n::tr(&self.current_locale(), "sync.err_order_refunded"),
            });
        }
        let voided_at = self.corrected_now();
        // Translate the host reason key to the backend's accepted vocabulary — an
        // unmapped value (e.g. the old "mistake"/"customer"/"quality") would 400 and
        // dead-letter the void, leaving the refunded order counted as revenue.
        let mapped = map_void_reason(&reason);
        let note = note_for_reason(
            &reason,
            mapped == madar_api::models::VoidReason::Other,
            note,
        )?;
        let mut request = madar_api::models::VoidOrderRequest::new(mapped.to_string());
        request.note = Some(note);
        // A VOID ALWAYS RESTORES STOCK: the sale never happened, so nothing
        // was made or handed over. `restore_inventory` is kept on the
        // signature for older callers and ignored; the server ignores the
        // field too. Made-and-served food is a REFUND (its stock is waste).
        let _ = restore_inventory;
        request.restore_inventory = Some(Some(true));
        request.voided_at = Some(Some(time_compat::serde_text(voided_at)));

        // The void targets a SYNCED order (server id), so it has no queued
        // create_order to gate behind. If that order was created offline and is
        // still queued, the void depends on it (and the drain's 404-on-void
        // handling protects against the order never landing).
        let cmd = orders::VoidOrderCommand {
            order_id: order_id.clone(),
            request,
            approval: approval.as_ref().map(approvals::approval_wire),
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        // The void is held against the sale's ONE row, whatever id the screen
        // named it by (the server id of a synced sale, the client key of a
        // queued one).
        let okey = self
            .store
            .with_conn(|c| ledger::order_key_for(c, &order_id))?
            .unwrap_or_else(|| order_id.clone());
        let reason_word = cmd.request.reason.clone();
        let note = cmd.request.note.clone().flatten();
        let op = store::NewOutboxOp {
            id: format!("{order_id}:void"),
            op_type: "void_order".into(),
            idempotency_key: format!("{order_id}:void"),
            payload: serde_json::to_string(&cmd)?,
            event_at: voided_at.rfc3339_own(),
            depends_on_seq: self.store.live_seq_of(&order_id)?,
            user_id,
            clock_offset_ms,
            // Stamp the void with the current shift so the close-last gate
            // (`has_live_till_writes`, which lists `void_order`) holds this
            // shift's close back until the void has synced. Without it the close
            // could replay before the void and freeze the Z-report's
            // closing_cash_system too high (the voided sale still counted).
            till_id: till::current(&self.store)?.map(|s| s.id),
            entity_type: Some(ledger::T_ORDER.into()),
            entity_id: Some(okey.clone()),
            ..Default::default()
        };
        let at = voided_at.rfc3339_own();
        self.store.with_tx_touch(|tx, touched| {
            ledger::local::commit_void(tx, &op, &at, &reason_word, note.as_deref())?;
            touched.extend(changes::tables_for_op("void_order"));
            Ok(())
        })?;
        // The kitchen screens that heard the sale over the shop's network let
        // it go now, not when the void lands.
        if let Some(kt) = kds::derive_kitchen_ticket_id(&okey) {
            let _ = self.store.kv_delete(&format!("{K_KDS_PROJECTED}{kt}"));
            self.withdraw_kitchen_ticket(&kt);
        }
        for id in [&okey, &order_id] {
            self.call_off_in_kitchen(serde_json::json!({ "op": "void_order", "order_id": id }));
        }
        self.cancel_sale_papers(&order_id);
        self.send_in_background(vec![format!("{order_id}:void")]);
        Ok(())
    }

    /// Add the refunds still in the outbox for this order, and take them off
    /// the refundable remainder. The server will reach the same figure when
    /// they drain; until then the till must not offer money it has already
    /// handed over.
    fn with_pending_refunds(&self, mut view: orders::OrderRefundsView) -> orders::OrderRefundsView {
        let teller = self
            .current_session()
            .map(|s| s.display_name)
            .unwrap_or_default();
        let Ok(pending) = orders::pending_refunds(&self.store, &view.order_id, &teller) else {
            return view;
        };
        let queued_total: i64 = pending.iter().map(|r| r.amount_minor).sum();
        view.refunded_minor += queued_total;
        view.refundable_remaining_minor = (view.refundable_remaining_minor - queued_total).max(0);
        view.refunds.extend(pending);
        view
    }

    /// Refund money already taken, against a synced order.
    ///
    /// A VOID CORRECTS A MISTAKE; A REFUND RETURNS MONEY. Voiding a settled
    /// sale tells the books it never happened — but it did: the food was made,
    /// the tax was charged, the drawer took the cash, the points were earned,
    /// and then some of the money went back out. The till has been voiding
    /// settled sales to express a refund, which is why a report cannot answer
    /// "how much did we give back last month".
    ///
    /// Offline-first like every other write here: queued on a client-minted
    /// key, replayed through the same envelope, idempotent on the server.
    ///
    /// The SHIFT travels with it. A refund is cash leaving a drawer, so the
    /// server must credit it to the shift that was open when the money went
    /// back — not the one open when the network returned. A drain hours later
    /// would otherwise short the wrong Z-report.
    #[allow(clippy::too_many_arguments)]
    pub async fn refund_order(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
    ) -> Result<(), CoreError> {
        self.refund_order_approved(order_id, amount_minor, method, reason, note, None)
            .await
    }

    /// [`Self::refund_order`] carrying a manager's approval (phase 5).
    pub async fn refund_order_approved(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<(), CoreError> {
        self.refund_order_lines_approved(
            order_id,
            amount_minor,
            method,
            reason,
            note,
            Vec::new(),
            approval,
        )
        .await
    }

    /// A refund naming the ITEMS it is for (`lines`, from
    /// [`Self::refundable_lines`]). A refunded item was made and served, so
    /// its stock is not restored: the server logs its share of the sale's
    /// deductions as waste (reason `refund`), proportionally per unit. With no
    /// lines the refund is money only, unless it returns the whole rest of the
    /// sale (then every unit not already refunded is waste).
    #[allow(clippy::too_many_arguments)]
    pub async fn refund_order_lines_approved(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
        lines: Vec<orders::RefundLinePick>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<(), CoreError> {
        if !self.is_authenticated() {
            return Err(CoreError::Unauthenticated {
                detail: "not signed in".into(),
            });
        }
        let order_uuid = uuid::Uuid::parse_str(&order_id).map_err(|_| CoreError::Validation {
            field: "order_id".into(),
            detail: "a refund names a SYNCED sale; a queued one has no server id yet".into(),
        })?;
        // A refund belongs to a drawer. Without an open shift there is nothing
        // to take the money out of, and the server refuses it — so refuse here
        // rather than queueing something that will dead-letter.
        let Some(open_till) = till::current(&self.store)?.filter(|t| t.is_open) else {
            return Err(CoreError::Validation {
                field: "shift".into(),
                detail: "a refund is cash leaving a drawer; open a shift first".into(),
            });
        };
        let issued_at = self.corrected_now();
        // The key is the client's, so a retried drain lands once. Amount and
        // method are in it: two partial refunds of the same sale are two
        // events, and keying on the order alone would collapse them into one.
        let client_ref = uuid::Uuid::new_v5(
            &uuid::Uuid::NAMESPACE_OID,
            format!(
                "refund:{order_id}:{amount_minor}:{method}:{}",
                issued_at.rfc3339_own()
            )
            .as_bytes(),
        );

        let mut request = madar_api::models::CreateRefundRequest::new(
            checkout::wire_money(amount_minor, "amount")?,
            method,
            order_uuid,
            map_refund_reason(&reason),
        );
        // The picked lines, each with its share of the amount. Only lines the
        // sale holds and that still have units left; the server re-checks.
        let picks: Vec<orders::RefundLinePick> = lines.into_iter().filter(|l| l.qty > 0).collect();
        let mut line_rows: Vec<serde_json::Value> = Vec::new();
        if !picks.is_empty() {
            let offered = self.refundable_lines(order_id.clone()).await?;
            let mut chosen: Vec<(&orders::RefundableLineView, i32)> = Vec::new();
            for p in &picks {
                let Some(l) = offered.iter().find(|l| l.order_item_id == p.order_item_id) else {
                    return Err(CoreError::Validation {
                        field: "lines".into(),
                        detail: "that item is not on this sale".into(),
                    });
                };
                if p.qty > l.refundable_qty {
                    return Err(CoreError::Validation {
                        field: "lines".into(),
                        detail: format!(
                            "only {} of {} can still be refunded",
                            l.refundable_qty, l.name
                        ),
                    });
                }
                chosen.push((l, p.qty));
            }
            let amounts = orders::refund_line_amounts(
                &chosen
                    .iter()
                    .map(|(l, q)| (l.unit_share_minor, *q))
                    .collect::<Vec<_>>(),
                amount_minor,
            );
            let mut inputs = Vec::new();
            for ((l, q), amount) in chosen.iter().zip(amounts) {
                let item =
                    uuid::Uuid::parse_str(&l.order_item_id).map_err(|_| CoreError::Validation {
                        field: "lines".into(),
                        detail: "the sale's line has no server id".into(),
                    })?;
                inputs.push(madar_api::models::RefundLineInput::new(
                    checkout::wire_money(amount, "lines")?,
                    item,
                    *q,
                ));
                line_rows.push(serde_json::json!({
                    "order_item_id": l.order_item_id, "item_name": l.name,
                    "quantity": q, "amount": amount, "restock": false,
                }));
            }
            request.lines = Some(inputs);
        }
        let note = note_for_reason(
            &reason,
            request.reason == madar_api::models::RefundReason::Other,
            note,
        )?;
        request.note = Some(note);
        request.issued_at = Some(Some(time_compat::serde_text(issued_at)));
        request.client_ref = Some(Some(client_ref));
        // The till that took it (and any approval for it): a LAN peer relaying
        // the refund keeps that till's approval (MadarRust T1b, R4-S1).
        request.device_id = uuid::Uuid::parse_str(&self.lan_device_id()).ok().map(Some);
        request.till_id = Some(Some(uuid::Uuid::parse_str(&open_till.id).map_err(
            |_| CoreError::Validation {
                field: "till_id".into(),
                detail: "the open shift has no server id".into(),
            },
        )?));

        let methods = ledger::views::payment_method_rows(&self.store);
        let row = serde_json::json!({
            "id": client_ref.to_string(),
            "client_ref": client_ref.to_string(),
            "order_id": order_id,
            "branch_id": open_till.branch_id,
            "till_id": open_till.id,
            "amount": amount_minor,
            "method": request.method,
            "is_cash": ledger::local::is_cash_of(&methods, &request.method),
            "reason": request.reason.to_string(),
            "note": request.note.clone().flatten(),
            "issued_by_name": self.current_session().map(|s| s.display_name).unwrap_or_default(),
            "issued_at": issued_at.rfc3339_own(),
            "created_at": issued_at.rfc3339_own(),
            "lines": line_rows,
        });
        let cmd = orders::RefundOrderCommand {
            request,
            approval: approval.as_ref().map(approvals::approval_wire),
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op = store::NewOutboxOp {
            id: format!("{order_id}:refund:{client_ref}"),
            op_type: "refund_order".into(),
            idempotency_key: client_ref.to_string(),
            payload: serde_json::to_string(&cmd)?,
            event_at: issued_at.rfc3339_own(),
            depends_on_seq: self.store.live_seq_of(&order_id)?,
            user_id,
            clock_offset_ms,
            // Same reasoning as a void: the close must wait for it, or the
            // Z-report freezes a drawer that still counts money since given back.
            till_id: Some(open_till.id),
            entity_type: Some(ledger::T_REFUND.into()),
            entity_id: Some(client_ref.to_string()),
            ..Default::default()
        };
        self.store.with_tx_touch(|tx, touched| {
            ledger::local::commit_refund(tx, &op, &row)?;
            touched.extend(changes::tables_for_op("refund_order"));
            Ok(())
        })?;
        self.send_in_background(vec![format!("{order_id}:refund:{client_ref}")]);
        Ok(())
    }

    /// Sweep ledger history past its retention window (`ledger::retention`), so
    /// a till that runs for a year does not carry a year of history in its
    /// SQLite file. Never a row an op still holds. Returns how many rows went.
    pub fn prune_stale_caches(&self) -> Result<u32, CoreError> {
        let mut n = 0;
        // The ledger rows past retention, never a row an op still holds.
        let now = madar_time::OffsetDateTime::now_utc().unix_millis();
        n += self.store.with_tx_touch(|tx, touched| {
            let k = ledger::retention::sweep(tx, now)?;
            if k > 0 {
                touched.extend([
                    changes::TILLS,
                    changes::ORDERS,
                    changes::CASH_MOVEMENTS,
                    changes::REFUNDS,
                ]);
            }
            Ok(k)
        })?;
        // Deleting rows only frees pages inside the file; hand them back to the
        // device, or the retention window buys space nobody can use.
        if n > 0 {
            let _ = self.store.reclaim_free_pages();
        }
        Ok(n)
    }

    /// Print pre-rendered ESC/POS bytes to the DEVICE's configured printer (from the
    /// core device config — the host passes no host:port). Errors if no printer is
    /// bound. Thin wrapper over `send_to_printer`; the device binding is the source
    /// of truth so the hosts hold no printer state.
    pub async fn print_to_device(&self, bytes: Vec<u8>) -> Result<(), CoreError> {
        let cfg = device::load(&self.store);
        let host =
            cfg.printer_host
                .filter(|s| !s.is_empty())
                .ok_or_else(|| CoreError::Validation {
                    field: "printer".into(),
                    detail: "no printer configured for this device".into(),
                })?;
        let port = cfg.printer_port.unwrap_or(9100);
        self.send_to_printer(host, port, bytes).await
    }

    /// Best-effort raw-TCP send of pre-rendered ESC/POS bytes to a network
    /// (JetDirect / port 9100) thermal printer. Opens a short-lived socket,
    /// writes, flushes. Errors map to `Transient` so the host can offer a retry.
    ///
    /// NOTE: unverifiable here without hardware — the rendered bytes are the
    /// tested contract (`receipt` module); delivery is the host's to confirm.
    pub async fn send_to_printer(
        &self,
        host: String,
        port: u16,
        bytes: Vec<u8>,
    ) -> Result<(), CoreError> {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::time::{sleep, timeout, Duration};
        let addr = format!("{host}:{port}");

        // Connect with a short retry. The auto-print fires the instant checkout
        // finishes, when the FIRST connect can transiently fail — the printer is
        // still finishing the previous job (single-session #9100), the ARP entry is
        // cold, or the post-sale backend sync is saturating the link. A manual
        // reprint a moment later always succeeds, so a couple of quick retries make
        // the automatic print as reliable as the manual one. Only the CONNECT is
        // retried; the write is never replayed, so a partial send can't double-print.
        let mut stream = {
            let mut last: Option<CoreError> = None;
            let mut ok = None;
            for attempt in 0..3u32 {
                if attempt > 0 {
                    sleep(Duration::from_millis(300)).await;
                }
                match timeout(
                    Duration::from_secs(4),
                    tokio::net::TcpStream::connect(&addr),
                )
                .await
                {
                    Ok(Ok(s)) => {
                        ok = Some(s);
                        break;
                    }
                    Ok(Err(e)) => {
                        last = Some(CoreError::Transient {
                            detail: format!("printer connect: {e}"),
                        })
                    }
                    Err(_) => {
                        last = Some(CoreError::Transient {
                            detail: format!("printer timeout: {addr}"),
                        })
                    }
                }
            }
            match ok {
                Some(s) => s,
                None => return Err(last.unwrap()),
            }
        };

        // Star printers (TSP143IIILAN and friends) continuously push ASB status
        // bytes back to the host. If we only write and never read, the printer's
        // TX buffer fills, which back-pressures its RX and stalls the job *before
        // it prints* — a silent "connection succeeds, nothing prints" failure,
        // confirmed on hardware. So we drain (and discard) the status channel
        // concurrently with the write. This is what the Star SDK does, and it
        // works whether or not the printer's "#9100 Multi Session" option is on.
        let (mut rd, mut wr) = stream.split();
        let write_job = async {
            wr.write_all(&bytes).await?;
            wr.flush().await
        };
        let drain = async {
            let mut buf = [0u8; 512];
            // Read until the printer stops sending or closes; bytes are discarded.
            while let Ok(n) = rd.read(&mut buf).await {
                if n == 0 {
                    break;
                }
            }
        };
        tokio::pin!(drain);
        // Completing the write is success; keep draining throughout so the job is
        // never starved. (A printer that closes first hits the drain branch.)
        tokio::select! {
            w = write_job => w.map_err(|e| CoreError::Transient {
                detail: format!("printer write: {e}"),
            })?,
            _ = &mut drain => {}
        }
        // The write completing means every byte was accepted by the printer (the
        // concurrent drain kept its RX from stalling), so the job will print from
        // its buffer regardless of when we close. A brief final drain consumes any
        // trailing status without making the UI wait — the old 2s grace was the
        // ~3s "loading" the teller saw on every sale.
        let _ = timeout(Duration::from_millis(200), drain).await;
        Ok(())
    }
}

// ── delivery-order management (online; teller works the live branch queue) ───
impl MadarCore {
    /// The signed-in session's branch id, or a validation error.
    /// Whether the branch taxes its service charge — the one part of a bill's
    /// policy the wire does not freeze onto the bill itself.
    /// The session's `service_charge_taxable`, the fallback for a bill from a
    /// server that did not freeze it. Signed out it is `TaxPolicy::default()`'s
    /// `true` — the same default the engine and the dashboard use.
    fn service_charge_taxable(&self) -> bool {
        self.current_session()
            .map(|s| s.service_charge_taxable)
            .unwrap_or_else(|| crate::tax::TaxPolicy::default().service_charge_taxable)
    }

    pub(crate) fn session_branch_id(&self) -> Result<String, CoreError> {
        let g = self.session.read().unwrap_or_else(|e| e.into_inner());
        let s = g.as_ref().ok_or_else(|| CoreError::Unauthenticated {
            detail: "not signed in".into(),
        })?;
        s.snapshot
            .branch_id
            .clone()
            .ok_or_else(|| CoreError::Validation {
                field: "branch_id".into(),
                detail: "session has no branch".into(),
            })
    }
}

// ── waiter open tickets (fire-now-pay-later via the outbox) ───────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// FIRE the current cart as a new dine-in open ticket (round 1). Prices the
    /// cart client-authoritatively (same engine as checkout), enqueues the durable
    /// fire op (offline-first), clears the cart, and best-effort drains. Returns a
    /// slim "sent to kitchen" confirmation — NOT a money receipt. The branch must
    /// be operating (the server enforces an open till at fire time).
    /// Seat a party: take the table, and nothing else.
    ///
    /// Sitting down is not a bill. This used to open an EMPTY TICKET, which put
    /// a zero-value tab in every report and made a party who changed their mind
    /// and left something you had to void. Occupancy travels on its own now, on
    /// the same `hold_table` op a parked cart uses, and the tab starts with the
    /// party's first round — which claims the table they are already sitting at.
    ///
    /// Optimistic-local + queued, so a party can be seated with no network.
    pub async fn seat_table(&self, table_id: String, covers: Option<i32>) -> Result<(), CoreError> {
        self.session_branch_id()?;
        let covers = covers.filter(|n| *n > 0);
        let seated_now = self.corrected_now().rfc3339();
        held::set_table_state_local(
            &self.store,
            &table_id,
            Some("seated"),
            None,
            false,
            Some(&seated_now),
        )?;
        if let Some(n) = covers {
            held::set_table_covers_local(&self.store, &table_id, n)?;
        }
        // The same `hold_table` op a parked cart sends, carrying WHEN the party
        // sat down — so a second device's clock reads the seating, not the
        // moment it happened to pull — and how many sat, so every device and
        // the bill's first round know the covers. A server that does not know
        // a field yet ignores it.
        let mut request = serde_json::json!({ "seated_at": seated_now });
        if let Some(n) = covers {
            request["party_size"] = serde_json::json!(n);
        }
        let cmd = held::TableStateCommand {
            table_id: table_id.clone(),
            request,
        };
        self.enqueue_held_op(
            "hold_table",
            format!("table-hold:{table_id}:{}", uuid::Uuid::new_v4()),
            &serde_json::to_string(&cmd)?,
        )?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    /// Give a table back without a sale: the party left before ordering, or the
    /// teller seated the wrong one. Frees it outright — nobody ate, so there is
    /// nothing to bus.
    pub async fn unseat_table(&self, table_id: String) -> Result<(), CoreError> {
        self.session_branch_id()?;
        held::set_table_state_local(&self.store, &table_id, Some("free"), None, false, None)?;
        self.sync_hold_occupancy(Some(table_id), None, false)?;
        self.send_in_background(Vec::new());
        Ok(())
    }

    pub async fn fire_ticket(
        &self,
        table_id: Option<String>,
        customer_name: Option<String>,
        notes: Option<String>,
        guest_count: Option<i32>,
        booking_id: Option<String>,
        // The customer the bill is for, when one was chosen before the first
        // round. Sent only by someone holding `customers.attach` (the server
        // ignores it from anyone else); never a reason to refuse a fire.
        customer_id: Option<String>,
    ) -> Result<tickets::TicketFiredView, CoreError> {
        self.tap_gate()?;
        let branch_id = self.session_branch_id()?;
        let branch_uuid = uuid::Uuid::parse_str(&branch_id).map_err(|_| CoreError::Validation {
            field: "branch_id".into(),
            detail: "bad branch id".into(),
        })?;
        // A ticket never carries a staff drink (the server refuses the fire):
        // whatever was marked rings in full, and the teller is told.
        self.drop_staff_marks_for_bill(table_id.clone());
        self.drop_deals_for_bill(table_id.as_deref())?;
        let lines = cart::lines(&self.store, table_id.as_deref())?;
        if lines.is_empty() {
            return Err(CoreError::Validation {
                field: "cart".into(),
                detail: "cart is empty".into(),
            });
        }
        let items = checkout::lines_to_wire_items(&lines)?;
        // A note passed in wins; otherwise the cart's order note rides the ticket.
        let notes = notes
            .filter(|s| !s.trim().is_empty())
            .or(cart::note(&self.store, table_id.as_deref())?);
        let ticket_id = uuid::Uuid::new_v4();
        let round_id = uuid::Uuid::new_v4();
        let table_uuid = table_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok());
        // What the caller passes wins; what it left out comes from the cart's
        // own meta, kept here in the core. The host passes these from its copy
        // of the meta, which can be stale or never loaded: a fire without the
        // booking never linked or seated it (the table kept showing reserved),
        // one without the customer earned no points.
        let meta = cart::meta(&self.store, table_id.as_deref())?;
        let booking_id = booking_id
            .filter(|b| !b.trim().is_empty())
            .or(meta.booking_id.clone());
        let customer_name = customer_name
            .filter(|n| !n.trim().is_empty())
            .or(Some(meta.name.clone()).filter(|n| !n.trim().is_empty()))
            .or(meta.guest_name.clone().filter(|n| !n.trim().is_empty()));
        let guest_count = guest_count.or(meta.covers);
        let booking_uuid = booking_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok());
        // The caller's pick, else the one kept with the cart.
        let customer_id = customer_id
            .filter(|c| !c.trim().is_empty())
            .or(meta.customer_id.clone());
        let customer_uuid = customer_id
            .as_deref()
            .filter(|_| self.can("customers.attach".into()))
            .and_then(|s| uuid::Uuid::parse_str(s.trim()).ok());
        let mut request = tickets::build_fire_request(
            branch_uuid,
            items,
            ticket_id,
            round_id,
            table_uuid,
            customer_name,
            notes,
            guest_count,
            booking_uuid,
            customer_uuid,
        );
        // The cart's discount goes with it. Charge asks again whether the
        // person taking the money may give it.
        let kind = match cart::discount(&self.store, table_id.as_deref())? {
            (pricing::DiscountKind::Percentage, v) => Some(("percentage", v)),
            (pricing::DiscountKind::Fixed, v) => Some(("fixed", v)),
            (pricing::DiscountKind::None, _) => None,
        };
        if let Some((kind, value)) = kind {
            request.discount_id = cart::discount_id(&self.store, table_id.as_deref())?
                .and_then(|id| uuid::Uuid::parse_str(&id).ok())
                .map(Some);
            request.discount_type = Some(Some(kind.into()));
            request.discount_value = Some(Some(value));
        }
        // Read now: sending empties the cart they are written on.
        let order_note = request.notes.clone().flatten();
        let kitchen_note = cart::kitchen_note(&self.store, table_id.as_deref())?;
        let for_kitchen = kds::kitchen_notes(&lines, kitchen_note.as_deref());
        let on_screen = kds::noted(&lines, order_note.as_deref(), &for_kitchen);
        request.kitchen_notes = (!for_kitchen.is_empty()).then_some(for_kitchen);
        let cmd = tickets::FireTicketCommand {
            ticket_id: ticket_id.to_string(),
            request,
        };

        let (user_id, clock_offset_ms) = self.outbox_meta();
        let teller = user_id.clone();
        let op = store::NewOutboxOp {
            id: ticket_id.to_string(),
            op_type: "open_ticket".into(),
            idempotency_key: ticket_id.to_string(),
            payload: serde_json::to_string(&cmd)?,
            event_at: self.corrected_now().rfc3339(),
            // A ticket floats free of any shift/till; it waits only for a
            // customer added on this till whom the server has not heard of yet.
            depends_on_seq: match customer_uuid {
                Some(c) => self.store.live_seq_of(&format!("customer:{c}"))?,
                None => None,
            },
            user_id,
            clock_offset_ms,
            till_id: None, // the waiter holds no shift
            ..Default::default()
        };
        let papers = self.round_papers(
            &round_id.to_string(),
            &ticket_id.to_string(),
            1,
            &lines,
            table_id.as_deref(),
            None,
            receipt::top_notes(order_note, kitchen_note),
        );
        // One write, as a charge is: cut short between the two, the items were
        // still in the cart and the next press sent them a second time.
        self.store.kv_atomic(|| {
            self.keep_papers(&papers);
            // The booked party sat down: reflect it locally before the server does.
            if let Some(bid) = booking_id.as_deref() {
                let _ = held::set_booking_status_local(&self.store, bid, "seated");
            }
            self.store.enqueue(&op)?;
            // A held order resumed onto this table is on the bill now.
            let _ = self.retire_draft_in(table_id.as_deref());
            cart::clear(&self.store, table_id.as_deref())
        })?;
        // Instant LAN delivery → the KDS sees the fire NOW. `data` is a projection of
        // the ticket with the SAME derived ids the server will mint (so it dedups on
        // reconnect); `replay_op` lets a kitchen peer mirror it for durability. The
        // outbox stays the truth.
        // Routed as the server will route it, with the table's name (sweep
        // APPS-W2-5): a screen bound to one section sees its lines, offline too.
        self.say_papers(&papers);
        let projection = kds::build_fire_projection(
            &round_id.to_string(),
            &on_screen,
            held::table_label(&self.store, table_id.as_deref()),
            1,
            self.corrected_now().rfc3339(),
            &self.projection_routing(),
        );
        if let Some(p) = &projection {
            self.watch_projection(&p.id);
        }
        let data = projection
            .as_ref()
            .and_then(|p| serde_json::to_string(p).ok())
            .unwrap_or_else(|| "{}".into());
        let envelope = serde_json::json!({
            "op": "fire_open_ticket", "teller_id": teller, "request": cmd.request,
            "origin_device_id": self.lan_device_id(), "occurred_at": self.corrected_now().rfc3339()
        })
        .to_string();
        self.lan_publish("kitchen", "kitchen.fired", data, Some(envelope))
            .await;
        self.send_in_background(Vec::new());

        let tid = ticket_id.to_string();
        let queued_offline = self.store.pending()?.iter().any(|i| i.id == tid);
        Ok(tickets::TicketFiredView {
            ticket_id: tid,
            ticket_ref: None,
            queued_offline,
        })
    }

    /// Add a ROUND of the current cart to an existing open ticket. Same offline-first
    /// path as `fire_ticket`; gated behind the original fire if it hasn't synced.
    pub async fn add_ticket_round(
        &self,
        table_id: Option<String>,
        ticket_id: String,
    ) -> Result<tickets::TicketFiredView, CoreError> {
        self.tap_gate()?;
        self.drop_staff_marks_for_bill(table_id.clone());
        self.drop_deals_for_bill(table_id.as_deref())?;
        let lines = cart::lines(&self.store, table_id.as_deref())?;
        if lines.is_empty() {
            return Err(CoreError::Validation {
                field: "cart".into(),
                detail: "cart is empty".into(),
            });
        }
        let items = checkout::lines_to_wire_items(&lines)?;
        // The round's number as the server will give it, read before this
        // round joins the bill: an added round is never the first.
        let round_number = self
            .cached_ticket(&ticket_id)
            .and_then(|(_, bill)| bill.lines.iter().map(|l| l.round_number).max())
            .map_or(2, |r| r + 1)
            .max(2);
        let round_id = uuid::Uuid::new_v4();
        let note = cart::note(&self.store, table_id.as_deref())?;
        let kitchen_note = cart::kitchen_note(&self.store, table_id.as_deref())?;
        let for_kitchen = kds::kitchen_notes(&lines, kitchen_note.as_deref());
        let on_screen = kds::noted(&lines, note.as_deref(), &for_kitchen);
        let mut request = tickets::build_round_request(items, round_id, note.clone());
        request.kitchen_notes = (!for_kitchen.is_empty()).then_some(for_kitchen);
        let cmd = tickets::AddRoundCommand {
            ticket_id: ticket_id.clone(),
            round_id: round_id.to_string(),
            request,
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let teller = user_id.clone();
        let op = store::NewOutboxOp {
            id: round_id.to_string(),
            op_type: "ticket_add_round".into(),
            idempotency_key: round_id.to_string(),
            payload: serde_json::to_string(&cmd)?,
            event_at: self.corrected_now().rfc3339(),
            // The round can't land before the ticket exists — gate on the queued
            // fire (a peer's bill: `Store::bill_backup_in_flight`).
            depends_on_seq: self.store.live_seq_of(&ticket_id)?,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        };
        let papers = self.round_papers(
            &round_id.to_string(),
            &ticket_id,
            round_number,
            &lines,
            table_id.as_deref(),
            self.cached_ticket(&ticket_id)
                .and_then(|(_, bill)| bill.ticket_ref),
            receipt::top_notes(note, kitchen_note),
        );
        // One write, as in `fire_ticket`.
        self.store.kv_atomic(|| {
            self.keep_papers(&papers);
            self.store.enqueue(&op)?;
            // A held order resumed onto this table is on the bill now.
            let _ = self.retire_draft_in(table_id.as_deref());
            cart::clear(&self.store, table_id.as_deref())
        })?;
        // Instant LAN delivery of the new round — its own kitchen ticket (derived
        // from THIS round's id), projected for offline visibility + a mirror envelope.
        self.say_papers(&papers);
        let projection = kds::build_fire_projection(
            &round_id.to_string(),
            &on_screen,
            held::table_label(&self.store, table_id.as_deref()),
            round_number,
            self.corrected_now().rfc3339(),
            &self.projection_routing(),
        );
        if let Some(p) = &projection {
            self.watch_projection(&p.id);
        }
        let data = projection
            .as_ref()
            .and_then(|p| serde_json::to_string(p).ok())
            .unwrap_or_else(|| "{}".into());
        let envelope = serde_json::json!({
            "op": "add_ticket_round", "teller_id": teller, "ticket_id": ticket_id, "request": cmd.request,
            "origin_device_id": self.lan_device_id(), "occurred_at": self.corrected_now().rfc3339()
        })
        .to_string();
        self.lan_publish("kitchen", "kitchen.fired", data, Some(envelope))
            .await;
        self.send_in_background(Vec::new());
        let rid = round_id.to_string();
        let queued_offline = self.store.pending()?.iter().any(|i| i.id == rid);
        Ok(tickets::TicketFiredView {
            ticket_id,
            ticket_ref: None,
            queued_offline,
        })
    }

    /// Allowed, needs a manager, or refused: may the signed-in person void a
    /// bill, or one of its lines (`tickets.void`, TILL-6)? Offline. A waiter
    /// needs a manager in every shop (owner, 2026-12-28).
    pub fn decide_ticket_void(
        &self,
        ticket_id: String,
        item_id: Option<String>,
    ) -> approvals::ActDecisionView {
        let item_id = item_id.filter(|i| !i.is_empty());
        let ask = self.ticket_void_ask(&ticket_id, item_id.as_deref());
        let mut d = self.decide_request(&ask.request());
        if d.outcome == "needs_approval" {
            d.reason = i18n::tr(&self.current_locale(), "approval.why_ticket_void");
        }
        d
    }

    /// `tickets.void` held, or a manager's approval for it: else refused and
    /// nothing is queued (TILL-6). Both acts were offered to everyone, applied
    /// on the till at once, and refused by the server for good when the
    /// person did not hold it — the bill came off on one tablet only.
    fn ticket_void_allowed(
        &self,
        ticket_id: &str,
        item_id: Option<&str>,
        approval: Option<&approvals::ApprovalView>,
    ) -> Result<(), CoreError> {
        let d = self.decide_ticket_void(ticket_id.to_string(), item_id.map(str::to_string));
        if d.outcome == "allow" {
            return Ok(());
        }
        match approval {
            Some(a) if a.capability == TICKETS_VOID => Ok(()),
            _ => Err(CoreError::Forbidden {
                resource: if d.outcome == "needs_approval" {
                    "approval".into()
                } else {
                    "tickets".into()
                },
                action: d.reason,
            }),
        }
    }

    /// VOID an open ticket (and pull its kitchen tickets off the KDS). Offline-first.
    pub async fn void_ticket(
        &self,
        ticket_id: String,
        reason: Option<String>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<bool, CoreError> {
        self.ticket_void_allowed(&ticket_id, None, approval.as_ref())?;
        let ticket_id = self.queued_bill_id(&ticket_id, "void")?;
        let mut request = madar_api::models::VoidOpenTicketRequest::new();
        // The wire takes the backend's enum now; the host's friendlier keys go
        // through the same map as an order void. A key that maps to `other`
        // keeps its original wording as the note — the backend requires one
        // with `other`, and the wording is the only thing that says why.
        if let Some(raw) = reason.filter(|s| !s.trim().is_empty()) {
            let mapped = map_void_reason(raw.trim());
            if mapped == madar_api::models::VoidReason::Other && raw.trim() != "other" {
                request.note = Some(Some(raw.trim().to_string()));
            }
            request.reason = Some(Some(mapped));
        }
        let cmd = tickets::VoidTicketCommand {
            ticket_id: ticket_id.clone(),
            request,
            approval: approval.as_ref().map(approvals::approval_wire),
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("{ticket_id}:void");
        // The bill as it stood: once the void is queued it reads as gone.
        let bill = self.cached_ticket(&ticket_id).map(|(_, bill)| bill);
        self.store.enqueue(&store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "void_ticket".into(),
            idempotency_key: op_id.clone(),
            payload: serde_json::to_string(&cmd)?,
            event_at: self.corrected_now().rfc3339(),
            depends_on_seq: self.store.live_seq_of(&ticket_id)?,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        // The kitchen screens let the whole bill go now, not when the void
        // lands: what the server had sent them, and what they heard over the
        // shop's network, still on its way or sent a moment ago.
        let server_id = self.server_ticket_id(&ticket_id);
        self.call_off_in_kitchen(
            serde_json::json!({ "op": "void_open_ticket", "ticket_id": server_id }),
        );
        let own = self.store.id_map_client("open_ticket", &ticket_id)?;
        for item in self.store.fires()? {
            let of = serde_json::from_str::<serde_json::Value>(&item.payload).unwrap_or_default();
            let of = of["ticket_id"].as_str();
            if of == Some(ticket_id.as_str()) || (of.is_some() && of == own.as_deref()) {
                self.retract_kitchen_projection(&item);
            }
        }
        // A kitchen with only paper is told on paper.
        self.cancel_bill_papers(bill.as_ref(), &ticket_id, None);
        self.send_in_background(vec![op_id.clone()]);
        Ok(self.store.pending()?.iter().any(|i| i.id == op_id))
    }

    /// Take ONE line off an open bill — "they changed their mind about the
    /// calamari", or it came back.
    ///
    /// Not a refund and not a ticket void. A refund returns money already
    /// taken; this bill has not been paid. A ticket void tears the whole thing
    /// up, which the till has been using to express "one thing was wrong" —
    /// losing the round's timestamps and telling the kitchen to start the
    /// entire table again over one plate.
    ///
    /// Outbox-first like every other write here, and keyed on the LINE: a
    /// retried drain of the same void is a server-side no-op, which is what
    /// stops the bill's running subtotal being reduced twice. Returns true
    /// while it is still queued.
    pub async fn void_ticket_line(
        &self,
        ticket_id: String,
        item_id: String,
        reason: Option<String>,
        approval: Option<approvals::ApprovalView>,
    ) -> Result<bool, CoreError> {
        self.ticket_void_allowed(&ticket_id, Some(&item_id), approval.as_ref())?;
        // A dish still on its way has no id at the server to be taken off by.
        if item_id.trim().is_empty() {
            return Err(CoreError::Validation {
                field: String::new(),
                detail: i18n::tr(&self.current_locale(), "tables.line_not_sent_yet"),
            });
        }
        let mut request = madar_api::models::VoidOpenTicketRequest::new();
        // Same mapping as a ticket void: a host key that lands on `other`
        // keeps its wording as the note, because `other` on its own tells a
        // report nothing and the backend insists on a note with it.
        if let Some(raw) = reason.filter(|s| !s.trim().is_empty()) {
            let mapped = map_void_reason(raw.trim());
            if mapped == madar_api::models::VoidReason::Other && raw.trim() != "other" {
                request.note = Some(Some(raw.trim().to_string()));
            }
            request.reason = Some(Some(mapped));
        }
        let cmd = tickets::VoidTicketLineCommand {
            ticket_id: ticket_id.clone(),
            item_id: item_id.clone(),
            request,
            approval: approval.as_ref().map(approvals::approval_wire),
        };
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("{item_id}:void_line");
        let bill = self.cached_ticket(&ticket_id).map(|(_, bill)| bill);
        self.store.enqueue(&store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "void_ticket_line".into(),
            idempotency_key: op_id.clone(),
            payload: serde_json::to_string(&cmd)?,
            // After the fire that created the line: voiding a line the server
            // has not been told about yet would 404 and dead-letter.
            depends_on_seq: self.store.live_seq_of(&ticket_id)?,
            event_at: self.corrected_now().rfc3339(),
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        self.call_off_in_kitchen(
            serde_json::json!({ "op": "void_ticket_line", "item_id": item_id }),
        );
        self.cancel_bill_papers(bill.as_ref(), &ticket_id, Some(&item_id));
        self.send_in_background(vec![op_id.clone()]);
        Ok(self.store.pending()?.iter().any(|i| i.id == op_id))
    }

    /// SETTLE an open ticket into a paid order in the cashier's shift (a till
    /// action). Offline-first: the order is materialized server-side at replay,
    /// deduped on the ticket id. Returns true when still queued (offline). The
    /// cashier's settle-time discount/tip override the ticket's own.
    #[allow(clippy::too_many_arguments)]
    pub async fn settle_ticket(
        &self,
        ticket_id: String,
        till_id: String,
        // The host passes payment-method IDS (like checkout); the core resolves the
        // raw method NAME the backend validates against.
        payment_method_id: String,
        amount_tendered_minor: Option<i64>,
        tip_minor: Option<i64>,
        tip_payment_method_id: Option<String>,
        discount_id: Option<String>,
        discount_type: Option<String>,
        // A FRACTION when `discount_type` is `percentage` (0.10 = 10%), minor
        // units when `fixed` — the same convention as `tax_rate`.
        discount_value: Option<f64>,
        // The member spending a balance on this bill, and which of its LINES
        // their rewards cover. Empty for a settle with no rewards, which is
        // almost all of them.
        loyalty_customer_id: Option<String>,
        loyalty_redemptions: Vec<checkout::CheckoutRedemption>,
        // How the table actually paid, when it was not one method. A counter
        // sale has carried its legs since splits existed; a TABLE could not,
        // so four people settling one bill between a card and two notes were
        // recorded as whichever method the cashier happened to tap — and the
        // drawer reconciled against a card line that never moved. Empty means
        // one method, which is nearly every bill.
        splits: Vec<checkout::CheckoutSplit>,
        // Remove the service charge from this bill. Offered only to a PIN user
        // whose effective permissions include `orders:waive_service`, and
        // refused here for anyone else — the server refuses it again.
        waive_service: bool,
        // A manager's PIN approval for this bill's discount, when it is over
        // the cashier's cap. The settle sheet asks for it with `askManagerWith`
        // BEFORE settling, exactly as the cart does, and it rides to the server
        // on the queued settle where it is verified again.
        discount_approval: Option<crate::approvals::ApprovalView>,
        // Who the bill is for. Without one, the choice this device holds for
        // the bill (`set_ticket_customer`); without that either, the server
        // carries the bill's own customer onto the sale. It rides the settle
        // itself — a queued `attach_customer` is only for a choice made later.
        customer_id: Option<String>,
        // Who was picked as serving ("Who's serving?"); required on a branch
        // that asks, attribution only. The signed-in cashier stays the teller.
        sold_by: Option<String>,
    ) -> Result<Option<String>, CoreError> {
        self.settle_ticket_split(
            ticket_id,
            till_id,
            payment_method_id,
            amount_tendered_minor,
            tip_minor,
            tip_payment_method_id,
            discount_id,
            discount_type,
            discount_value,
            loyalty_customer_id,
            loyalty_redemptions,
            splits,
            waive_service,
            discount_approval,
            customer_id,
            sold_by,
            None,
            None,
        )
        .await
    }

    /// [`Self::settle_ticket`], with the bill split across the people who
    /// served it (`serve_split`), and the total the Charge sheet showed.
    #[allow(clippy::too_many_arguments)]
    pub async fn settle_ticket_split(
        &self,
        ticket_id: String,
        till_id: String,
        // The host passes payment-method IDS (like checkout); the core resolves the
        // raw method NAME the backend validates against.
        payment_method_id: String,
        amount_tendered_minor: Option<i64>,
        tip_minor: Option<i64>,
        tip_payment_method_id: Option<String>,
        discount_id: Option<String>,
        discount_type: Option<String>,
        // A FRACTION when `discount_type` is `percentage` (0.10 = 10%), minor
        // units when `fixed` — the same convention as `tax_rate`.
        discount_value: Option<f64>,
        // The member spending a balance on this bill, and which of its LINES
        // their rewards cover. Empty for a settle with no rewards, which is
        // almost all of them.
        loyalty_customer_id: Option<String>,
        loyalty_redemptions: Vec<checkout::CheckoutRedemption>,
        // How the table actually paid, when it was not one method. A counter
        // sale has carried its legs since splits existed; a TABLE could not,
        // so four people settling one bill between a card and two notes were
        // recorded as whichever method the cashier happened to tap — and the
        // drawer reconciled against a card line that never moved. Empty means
        // one method, which is nearly every bill.
        splits: Vec<checkout::CheckoutSplit>,
        // Remove the service charge from this bill. Offered only to a PIN user
        // whose effective permissions include `orders:waive_service`, and
        // refused here for anyone else — the server refuses it again.
        waive_service: bool,
        // A manager's PIN approval for this bill's discount, when it is over
        // the cashier's cap. The settle sheet asks for it with `askManagerWith`
        // BEFORE settling, exactly as the cart does, and it rides to the server
        // on the queued settle where it is verified again.
        discount_approval: Option<crate::approvals::ApprovalView>,
        // Who the bill is for. Without one, the choice this device holds for
        // the bill (`set_ticket_customer`); without that either, the server
        // carries the bill's own customer onto the sale. It rides the settle
        // itself — a queued `attach_customer` is only for a choice made later.
        customer_id: Option<String>,
        // Who was picked as serving ("Who's serving?"); required on a branch
        // that asks, attribution only. The signed-in cashier stays the teller.
        sold_by: Option<String>,
        // The bill split across the people who served it ("Split by item"):
        // the teller's answer over [`Self::serve_lines_ticket`]. `None`, or a
        // split with nothing given: the bill is `sold_by`'s.
        serve_split: Option<serve_split::ServeDraft>,
        // The bill total the Charge sheet SHOWED and collected (TILL-1). The
        // sheet froze the bill when it opened; a round fired or a line voided
        // on another device while it was up moved the bill under it, and the
        // settle used to send the moved figure as what the drawer took. A
        // different figure now refuses the settle (nothing is queued) so the
        // sheet can show the new bill before the money is taken. `None` (older
        // hosts): not checked, as before.
        expected_total_minor: Option<i64>,
    ) -> Result<Option<String>, CoreError> {
        self.refuse_sale_while_signed_out()?;
        // A branch that asks at the handover names each round when it is
        // handed over (`serve_pick`); the settle names nobody.
        let at_handover = self.serve_ask() == teller_pick::ServeAsk::AtHandover;
        let picked = if at_handover {
            None
        } else {
            self.resolve_sold_by(sold_by.as_deref(), false)?
        };
        // The bill split across the people who served it, over its live
        // lines: whole, and its tip adding up, or refused before the settle
        // is queued.
        let serve = if at_handover {
            None
        } else {
            self.resolve_serve_split(
                &self.serve_lines_ticket(ticket_id.clone()),
                serve_split.as_ref(),
                tip_minor.unwrap_or(0),
            )?
        };
        let picked = self.picked_for_split(picked, serve.as_ref());
        if waive_service && !self.can_waive_service_charge() {
            return Err(CoreError::Validation {
                field: "waive_service".into(),
                detail: "removing the service charge needs the waive service charge permission"
                    .into(),
            });
        }
        let shift_uuid = uuid::Uuid::parse_str(&till_id).map_err(|_| CoreError::Validation {
            field: "till_id".into(),
            detail: "bad shift id".into(),
        })?;
        // Redeeming gives away goods against a balance any till can spend, so it
        // cannot be settled blind. Refused here rather than queued: a queued
        // redemption would be discovered to be unaffordable long after the
        // customer walked out with the item.
        if !loyalty_redemptions.is_empty() {
            let lines = self
                .cached_ticket(&ticket_id)
                .map(|(raw, view)| loyalty::reward_lines_from_ticket(&view.lines, raw.as_ref()))
                .unwrap_or_default();
            self.verify_rewards(loyalty_customer_id.as_deref(), &lines, &loyalty_redemptions)
                .await?;
        }
        self.ensure_methods_available(
            std::iter::once(payment_method_id.as_str())
                .chain(splits.iter().map(|s| s.payment_method_id.as_str()))
                .chain(tip_payment_method_id.as_deref()),
        )?;
        let payment_method = checkout::raw_payment_method(&self.store, &payment_method_id)?
            .map(|p| p.name)
            .ok_or_else(|| CoreError::Validation {
                field: "payment_method".into(),
                detail: "unknown payment method".into(),
            })?;
        let tip_method = tip_payment_method_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .and_then(|id| checkout::raw_payment_method(&self.store, id).ok().flatten())
            .map(|p| p.name);
        let mut request =
            madar_api::models::SettleOpenTicketRequest::new(payment_method, shift_uuid);
        request.sold_by = picked.as_ref().map(|p| Some(p.id));
        if at_handover {
            request.serve_at_handover = Some(Some(true));
        }
        // The split names each line by its id (`open_ticket_items.id`): the
        // till cannot see the order the server flattens the rounds into.
        if let Some(serve_split::Resolved::Split(split)) = &serve {
            request.serve_split = Some(Some(Box::new(split.wire(|_, key| {
                uuid::Uuid::parse_str(key)
                    .ok()
                    .map(serve_split::LineName::TicketLine)
            }))));
        }
        request.amount_tendered = amount_tendered_minor
            .map(|v| checkout::wire_money(v, "amount_tendered").map(Some))
            .transpose()?;
        request.tip_amount = tip_minor
            .filter(|v| *v > 0)
            .map(|v| checkout::wire_money(v, "tip_amount").map(Some))
            .transpose()?;
        request.tip_payment_method = tip_method.map(Some);
        request.discount_id = discount_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(Some);
        let discount_type_for_row = discount_type.clone();
        let mut bill_discount_approval: Option<crate::approvals::ApprovalView> = None;
        request.discount_type = discount_type
            .clone()
            .filter(|s| !s.trim().is_empty())
            .map(Some);
        request.discount_value = discount_value.map(Some);

        // A DISCOUNT ON A BILL IS A DISCOUNT. Same three capabilities, same
        // per-person caps, same manager PIN as at the counter — and it is asked
        // BEFORE the settle is queued, so an over-cap bill never leaves the
        // device unapproved. It is judged on what is CHARGED: a waiter's
        // discount inherited in silence counts, because the drawer takes less
        // money either way.
        //
        // Per SETTLE, not per party: a split bill and a partial settle each
        // carry their own ask and their own approval.
        if let Some((view, req)) = self.bill_discount_act(
            &ticket_id,
            discount_id.as_deref(),
            discount_type.as_deref(),
            discount_value,
        ) {
            let approval = self.discount_authority(&req, discount_approval)?;
            bill_discount_approval = approval.clone();
            request.discount_kind = Some(Some(view.kind.clone()));
            request.discount_percent_bps = view.percent_bps.map(|b| Some(b as i32));
            // The figure the drawer really takes off. This is also what a
            // replayed bill keeps if its preset is switched off meanwhile.
            request.discount_amount = Some(Some(checkout::wire_money(
                view.amount_minor,
                "discount_amount",
            )?));
            request.discount_applied_by = self
                .outbox_meta()
                .0
                .as_deref()
                .and_then(|s| uuid::Uuid::parse_str(s).ok())
                .map(Some);
            request.discount_approval_id = approval
                .as_ref()
                .and_then(|a| uuid::Uuid::parse_str(&a.id).ok())
                .map(Some);
        }
        request.loyalty_customer_id = loyalty_customer_id
            .as_deref()
            .and_then(|s| uuid::Uuid::parse_str(s).ok())
            .map(Some);
        // One person per sale, here too: a member spending their balance IS
        // the customer, whoever else was picked.
        let bill_customer = match request.loyalty_customer_id.flatten() {
            Some(member) => match self.one_person(customer_id, Some(member.to_string())).0 {
                Some(c) => self.settle_customer(&ticket_id, Some(c)),
                // A member this till holds no row for: the server attaches
                // them from the loyalty id, as it always has.
                None => customers::BillCustomer::Unsaid,
            },
            None => self.settle_customer(&ticket_id, customer_id),
        };
        if let customers::BillCustomer::Chosen(c) = &bill_customer {
            request.customer_id = Some(Some(*c));
        }
        // Each leg's method id resolved to the raw NAME the backend validates,
        // the same way the cart's legs are resolved — a leg whose method no
        // longer exists is dropped rather than sent as a name nothing matches,
        // which would 400 the whole settle over one stale button.
        if !splits.is_empty() {
            // A leg past i32 refuses the sale (`wire_money`), as the whole-sale
            // figures do; it used to wrap into a different amount.
            let legs: Vec<madar_api::models::PaymentSplitInput> = splits
                .iter()
                .filter_map(|s| {
                    let name = checkout::raw_payment_method(&self.store, &s.payment_method_id)
                        .ok()
                        .flatten()?
                        .name;
                    Some(
                        checkout::wire_money(s.amount_minor, "splits").map(|amount| {
                            madar_api::models::PaymentSplitInput {
                                amount,
                                method: name,
                                reference: None,
                            }
                        }),
                    )
                })
                .collect::<Result<Vec<_>, CoreError>>()?;
            if !legs.is_empty() {
                request.payment_splits = Some(Some(legs));
            }
        }
        let (gift, rewards) = checkout::split_gift(&loyalty_redemptions);
        if let Some(g) = gift {
            request.loyalty_birthday_gift =
                Some(Some(Box::new(madar_api::models::LoyaltyGiftInput {
                    item_index: None,
                    ticket_line_id: g
                        .ticket_line_id
                        .as_deref()
                        .and_then(|s| uuid::Uuid::parse_str(s).ok())
                        .map(Some),
                })));
        }
        if !rewards.is_empty() {
            request.loyalty_redemptions = Some(
                rewards
                    .iter()
                    .map(|r| madar_api::models::LoyaltyRedemptionInput {
                        // A ticket names its LINE; the server resolves the index.
                        item_index: None,
                        ticket_line_id: r
                            .ticket_line_id
                            .as_deref()
                            .and_then(|s| uuid::Uuid::parse_str(s).ok())
                            .map(Some),
                        units: Some(Some(r.units)),
                        track: r.track.filter(|t| *t > 1).map(Some),
                    })
                    .collect(),
            );
        }
        // The paid order this settle produces, as a local row keyed by the ticket
        // (the server's idempotency key for it): the drawer holds the money the
        // moment the cashier takes it, offline too.
        let methods = ledger::views::payment_method_rows(&self.store);
        // A bill this till cannot find (paid, voided or merged elsewhere while the
        // sheet was up) has no price here, and is never charged as if it cost
        // nothing: the sheet reads it again before any money is taken.
        let queued_as = self.queued_bill_id(&ticket_id, "settle")?;
        let paying = format!("{queued_as}:settle");
        if self.cached_ticket(&ticket_id).is_none()
            && !self.store.pending()?.iter().any(|i| i.id == paying)
        {
            return Err(CoreError::Validation {
                field: "bill_changed".into(),
                detail: i18n::tr(&self.current_locale(), "checkout.bill_changed"),
            });
        }
        // The bill the drawer collects: rewards, then the discount, then the
        // service charge (or none, waived), then tax — the Charge sheet's figure.
        let priced_bill = self
            .bill_with_rewards(
                ticket_id.clone(),
                loyalty_redemptions.clone(),
                discount_type_for_row.clone(),
                discount_value,
                waive_service,
            )
            .ok()
            .flatten();
        if let (Some(expected), Some(b)) = (expected_total_minor, priced_bill.as_ref()) {
            if b.total_minor != expected {
                return Err(CoreError::Validation {
                    field: "bill_changed".into(),
                    detail: i18n::tr(&self.current_locale(), "checkout.bill_changed"),
                });
            }
        }
        // The till's figure goes through the server's drift check, as a counter
        // sale's does — for a bill the server priced, rewards or not (S2): a
        // reward settle whose bill moved meanwhile is then booked at what the
        // drawer took and flagged, instead of at the server's figure in silence
        // (or a dead-lettered split). An older server ignores it with rewards.
        if let Some(b) = priced_bill.as_ref() {
            request.total_amount = Some(Some(checkout::wire_money(b.total_minor, "total_amount")?));
        }
        // The legs must cover the bill the drawer collects, exactly — the
        // server refuses anything else, after the table has left the board.
        if let (Some(legs), Some(b)) = (
            request.payment_splits.clone().flatten(),
            priced_bill.as_ref(),
        ) {
            let sum: i64 = legs.iter().map(|l| l.amount).sum();
            if sum != b.total_minor {
                return Err(CoreError::Validation {
                    field: "splits".into(),
                    detail: format!(
                        "split payments ({sum}) must sum to the total ({})",
                        b.total_minor
                    ),
                });
            }
        }
        if waive_service {
            request.waive_service_charge = Some(true);
        }
        // When the bill was paid (SYNC-1): an offline settle replayed hours
        // later keeps its real time on the order and the ticket, instead of
        // the moment the queue drained — tomorrow's books, after the till's
        // own close. The same instant stamps the local row below.
        let paid_at = self.corrected_now();
        request.settled_at = Some(Some(time_compat::serde_text(paid_at)));
        // A ticket fired offline has no server price yet. Its local row is
        // priced under the session's policy as a dine-in bill — tax and service
        // charge included — rather than at the bare subtotal, so the drawer and
        // the local Z are right until the server's row replaces it.
        let settle_bill = priced_bill.unwrap_or_else(|| {
            let subtotal = self
                .cached_ticket(&ticket_id)
                .map(|(_, v)| v.subtotal_minor)
                .unwrap_or(0);
            let policy = self
                .current_session()
                .map(|s| s.tax_policy())
                .unwrap_or_default();
            use rust_decimal::prelude::ToPrimitive;
            let unpriced = tickets::TicketBillView {
                subtotal_minor: subtotal,
                discount_minor: 0,
                service_charge_minor: 0,
                tax_minor: 0,
                total_minor: subtotal,
                tax_rate: policy.tax_rate.to_f64().unwrap_or(0.0),
                service_charge_rate: policy.service_charge_rate.to_f64().unwrap_or(0.0),
                tax_inclusive: policy.tax_inclusive,
                service_charge_taxable: policy.service_charge_taxable,
                service_charge_waived_minor: 0,
            };
            let (dtype, dvalue) = match discount_type_for_row.as_deref() {
                Some("none") => (None, None),
                Some(_) => (discount_type_for_row.clone(), discount_value),
                None => self
                    .cached_ticket(&ticket_id)
                    .and_then(|(raw, _)| raw.as_ref().map(|v| self.waiter_discount_of(v)))
                    .unwrap_or((None, None)),
            };
            tickets::reprice_with(&unpriced, subtotal, dtype.as_deref(), dvalue, waive_service)
        });
        // The tip is the shop's money, not change (TILL-7): with no change
        // figure the server derived `tendered − total`, which handed a cash tip
        // back as "change" on the Done card and the receipt. The change the
        // teller gave is sent, as a counter sale sends it.
        if let Some(tendered) = amount_tendered_minor.filter(|t| *t > 0) {
            let tip_is_cash = match tip_payment_method_id.as_deref().filter(|s| !s.is_empty()) {
                Some(id) => checkout::raw_payment_method(&self.store, id)?
                    .map(|p| p.is_cash)
                    .unwrap_or(false),
                None => checkout::raw_payment_method(&self.store, &payment_method_id)?
                    .map(|p| p.is_cash)
                    .unwrap_or(false),
            };
            let cash_tip = if tip_is_cash {
                tip_minor.unwrap_or(0).max(0)
            } else {
                0
            };
            // The bill this drawer collected: the server's priced bill, or
            // this till's own estimate for a bill fired offline.
            let change = madar_money::bill::change_due(
                Some(madar_money::Minor::new(tendered)),
                madar_money::Minor::new(settle_bill.total_minor),
                madar_money::Minor::new(cash_tip),
            );
            request.change_given = Some(Some(checkout::wire_money(change.get(), "change_given")?));
        }
        let ticket_id = queued_as;
        let (settle_user, _) = self.outbox_meta();
        let teller_name = self
            .current_session()
            .map(|s| s.display_name)
            .unwrap_or_default();
        let picked_id = picked.as_ref().map(teller_pick::Picked::id_string);
        let settle_legs: Vec<(String, i64)> = request
            .payment_splits
            .clone()
            .flatten()
            .unwrap_or_default()
            .iter()
            .map(|l| (l.method.clone(), l.amount))
            .collect();
        let mut settle_row = ledger::local::settle_json(
            &ticket_id,
            &self.session_branch_id().unwrap_or_default(),
            &till_id,
            &ledger::local::Ringer {
                teller_id: settle_user.as_deref().unwrap_or(""),
                teller_name: &teller_name,
                sold_by: picked_id.as_deref(),
                sold_by_name: picked.as_ref().and_then(|p| p.name.as_deref()),
            },
            &request.payment_method,
            &settle_legs,
            &settle_bill,
            waive_service.then_some(settle_user.as_deref().unwrap_or("")),
            request.tip_amount.flatten().unwrap_or(0),
            request.tip_payment_method.clone().flatten().as_deref(),
            &paid_at.rfc3339(),
            &methods,
        );
        // The guest it is for: History shows the sale, and finds it, by them.
        settle_row["customer_name"] = serde_json::json!(self
            .cached_ticket(&ticket_id)
            .and_then(|(_, view)| view.customer_name));
        // A split bill's row carries each person's part, as the feed's will.
        if let (Some(serve_split::Resolved::Split(split)), Some(obj)) =
            (&serve, settle_row.as_object_mut())
        {
            obj.insert(
                "serve_shares".into(),
                self.serve_shares_json(
                    split,
                    &madar_money::serve::Figures {
                        subtotal: madar_money::Minor::new(settle_bill.subtotal_minor),
                        discount: madar_money::Minor::new(settle_bill.discount_minor),
                        tax: madar_money::Minor::new(settle_bill.tax_minor),
                        service_charge: madar_money::Minor::new(settle_bill.service_charge_minor),
                        delivery_fee: madar_money::Minor::ZERO,
                        total: madar_money::Minor::new(settle_bill.total_minor),
                        tip: madar_money::Minor::new(request.tip_amount.flatten().unwrap_or(0)),
                    },
                ),
            );
        }
        // Named at the handover: the bill's basis, each live line by its id
        // under its round's unit, as the server keeps it.
        if at_handover {
            if let (Some((_, view)), Some(obj)) =
                (self.cached_ticket(&ticket_id), settle_row.as_object_mut())
            {
                let lines = serve_split::ticket_serve_lines(&view.lines);
                let rounds: Vec<i32> = view
                    .lines
                    .iter()
                    .filter(|l| !l.voided)
                    .map(|l| l.round_number)
                    .collect();
                let units = self.round_units_of_ticket(&ticket_id);
                obj.insert(
                    "serve_basis".into(),
                    serve_pick::basis_of(
                        &lines,
                        |_, l| l.key.clone(),
                        |i, _| rounds.get(i).and_then(|r| units.get(r)).cloned(),
                    ),
                );
            }
        }
        let cmd = tickets::SettleTicketCommand {
            ticket_id: ticket_id.clone(),
            request,
            approval: bill_discount_approval
                .as_ref()
                .map(crate::approvals::approval_wire),
        };

        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = format!("{ticket_id}:settle");
        let settle_op = store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "settle_open_ticket".into(),
            idempotency_key: op_id.clone(),
            payload: serde_json::to_string(&cmd)?,
            event_at: self.corrected_now().rfc3339(),
            // Settle has TWO prerequisites: the ticket's fire must have landed (else
            // the backend 404s and — now that settle is non-idempotent — dead-letters
            // the paid sale), AND it attaches to the cashier's shift's open. Gate on
            // whichever is enqueued later; `Store::must_wait` asks for the others
            // at drain time. When the fire was rung on another device it isn't in
            // this outbox and is server-side, so the shift gate alone applies, unless
            // this device holds its LAN backup (a peer's bill not landed yet): then
            // the settle waits for that at drain time while it is on its way
            // (`Store::bill_backup_in_flight`, kitchen review rounds 2 and 3). The bill's own queued rounds and line voids
            // are waited for by `Store::must_wait` (SYNC-5), and only while they can
            // still land.
            depends_on_seq: [
                self.store.live_seq_of(&ticket_id)?,
                self.store.live_seq_of(&till_id)?,
                // … and a customer added on this till must reach the server
                // before the settle that names them.
                match &bill_customer {
                    customers::BillCustomer::Chosen(c) => {
                        self.store.live_seq_of(&format!("customer:{c}"))?
                    }
                    _ => None,
                },
            ]
            .into_iter()
            .flatten()
            .max(),
            user_id,
            clock_offset_ms,
            till_id: Some(till_id.clone()),
            entity_type: Some(ledger::T_ORDER.into()),
            entity_id: Some(ticket_id.clone()),
            ..Default::default()
        };
        self.store.with_tx_touch(|tx, touched| {
            ledger::local::commit_order(tx, &settle_op, &settle_row)?;
            Self::record_settled_customer(tx, &ticket_id, &bill_customer, &settle_op.event_at)?;
            touched.extend(changes::tables_for_op("settle_open_ticket"));
            Ok(())
        })?;
        // Rounds already handed over here are credited at once.
        if at_handover {
            self.reattribute_order(&ticket_id, &self.local_picks());
        }
        // Taking the customer OFF a bill that had one cannot ride the settle
        // (no customer there means "the bill's own"), so it follows it.
        if bill_customer == customers::BillCustomer::Removed {
            if let Err(e) = self.queue_attach(&ticket_id, None) {
                obs::capture_bg_warning("customers.settle_removed", e.to_string());
            }
        }
        // A settle's receipt prints from the paid order the server returns, so
        // wait for it briefly when the device is online. Offline (or a slow
        // link) never holds the teller: it stays queued and sends in the
        // background.
        self.send_soon(vec![op_id.clone()]).await;
        // The paid order the settle produced, when it acked — that is what a
        // receipt prints from. `None` means the settle is still queued: there
        // is no order yet, and inventing one would print a receipt for a sale
        // the server has not accepted.
        self.settled_order_id(op_id)
    }

    /// The paid order a settle produced, once it has acked.
    ///
    /// `settle_ticket` answers "is this still queued" and nothing else, and by
    /// the time it returns the ticket has left the board — so this is how a
    /// receipt gets printed after settling. `None` while the settle is still
    /// queued offline: there is no order yet, and inventing one would print a
    /// receipt for a sale the server has not accepted.
    pub fn settled_order_id(&self, settle_op_id: String) -> Result<Option<String>, CoreError> {
        self.store.id_map_get("order", &settle_op_id)
    }
}

// ── Kitchen Display System (station feed + bump) ─────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// The branch's kitchen stations (the KDS device-setup / chit-routing picker),
    /// from the synced settings row. No network.
    pub async fn kds_list_stations(&self) -> Result<Vec<kds::KdsStationView>, CoreError> {
        use madar_api::apis::kitchen_api as k;
        let src =
            self.branch_field::<Vec<madar_api::models::KitchenStation>>(branch_reads::F_STATIONS)?;
        if matches!(src, branch_reads::Source::Fill(_)) {
            self.fill_branch_field_once(branch_reads::F_STATIONS, |me, branch_id| async move {
                let config = me.api.config();
                let list = ledger_ops::within(k::list_stations(
                    &config,
                    k::ListStationsParams { branch_id },
                ))
                .await?;
                Ok(serde_json::to_value(list)?)
            });
        }
        // No stations known yet reads as none (the picker shows an empty list).
        Ok(src
            .value()
            .unwrap_or_default()
            .iter()
            .map(kds::station_view)
            .collect())
    }

    /// The counter cart's "Send to kitchen" (from madar #21): puts the cart on
    /// the kitchen screens before it is charged, where the branch has them
    /// (`kds` / `both` and a registered screen: the server's rule for a
    /// counter sale, review S3). Over the LAN at once, and to the server
    /// through the queue (`send_cart_to_kitchen`), which reaches a screen on
    /// another network and pushes a closed one. The ticket is keyed by the
    /// cart's kitchen key, which the sale takes as its own: sending again
    /// updates the ticket, and charging takes it over instead of adding a
    /// second. `false` when nothing went (no kitchen screen here, a table's
    /// cart, an empty cart, nothing a station takes).
    ///
    /// shortcut: counter carts only; a table's cart reaches the screen by its
    /// fire, whose round key is its own. Upgrade if tables need an early send.
    pub async fn kitchen_send_cart(&self, table_id: Option<String>) -> Result<bool, CoreError> {
        if table_id.is_some() {
            return Ok(false);
        }
        let branch = self.session_branch_id()?;
        if !self.branch_has_kitchen_screen(&branch) {
            return Ok(false);
        }
        let routing = self.projection_routing();
        if !matches!(routing.mode.as_deref(), Some("kds") | Some("both")) {
            return Ok(false);
        }
        let lines = cart::lines(&self.store, None)?;
        if lines.is_empty() {
            return Ok(false);
        }
        // The board's lines carry the order's notes, as the sale's own will.
        let kitchen_note = cart::kitchen_note(&self.store, None)?;
        let lines = kds::noted(
            &lines,
            cart::note(&self.store, None)?.as_deref(),
            &kds::kitchen_notes(&lines, kitchen_note.as_deref()),
        );
        let key = cart::kitchen_key_or_new(&self.store, None)?.to_string();
        let now = self.corrected_now().rfc3339();
        let Some(mut t) = kds::build_fire_projection(&key, &lines, None, 1, now.clone(), &routing)
        else {
            return Ok(false);
        };
        t.source_type = "order".into();
        self.stamp_after_last_send(&mut t);
        let Some(request) = kds::cart_send_request(&branch, &key, &lines, None, &now) else {
            return Ok(false);
        };
        // Each send is its own op; the server updates the cart's ticket.
        let (user_id, clock_offset_ms) = self.outbox_meta();
        let op_id = uuid::Uuid::new_v4().to_string();
        self.store.enqueue(&store::NewOutboxOp {
            id: op_id.clone(),
            op_type: "send_cart_to_kitchen".into(),
            idempotency_key: op_id,
            payload: request.to_string(),
            event_at: now,
            depends_on_seq: None,
            user_id,
            clock_offset_ms,
            till_id: None,
            ..Default::default()
        })?;
        // What went: the automatic chits after the receipt leave these out.
        cart::mark_kitchen_sent(&self.store, None)?;
        self.watch_projection(&t.id);
        // The board's copy only: the op stays this till's to send.
        self.lan_publish("kitchen", "kitchen.fired", serde_json::to_string(&t)?, None)
            .await;
        self.send_in_background(Vec::new());
        Ok(true)
    }

    /// The whole-cart kitchen chit printed (the paper half of "Send to
    /// kitchen"): what it carried is sent, so the automatic chits after the
    /// receipt leave it out (Release B; no line reaches the kitchen twice).
    pub fn cart_mark_kitchen_sent(&self, table_id: Option<String>) -> Result<(), CoreError> {
        cart::mark_kitchen_sent(&self.store, table_id.as_deref())
    }

    /// The cart's lines the kitchen has not had yet ([`cart::lines_unsent_to_kitchen`]):
    /// what the automatic chits after a counter sale's receipt print.
    pub fn cart_lines_unsent_to_kitchen(
        &self,
        table_id: Option<String>,
    ) -> Result<Vec<cart::CartLineView>, CoreError> {
        cart::lines_unsent_to_kitchen(&self.store, table_id.as_deref())
    }

    /// Bump a kitchen line (mark it done at its station). OUTBOX-FIRST (Phase E §2):
    /// the bump is written to the durable replay queue, then drained immediately —
    /// online-direct when connected, queued through a network blip otherwise. A
    /// ticket goes "ready" server-side once all its lines are bumped; the board
    /// reflects this tap instantly via the pending-bump overlay.
    pub async fn kds_bump(&self, item_id: String) -> Result<(), CoreError> {
        self.enqueue_bump(item_id, true).await
    }

    /// Un-bump a kitchen line (undo a mistaken bump). Same outbox-first path.
    pub async fn kds_unbump(&self, item_id: String) -> Result<(), CoreError> {
        self.enqueue_bump(item_id, false).await
    }

    /// Where the branch expects a fired round to be SEEN: `kds` (a screen in
    /// the kitchen), `till` (the counter bumps it itself), `both`, or `off`
    /// (nothing is routed at all).
    ///
    /// `None` means this device has never reached the server since it was
    /// bound — not a mode. Ask [`kds::till_shows_kitchen`] rather than
    /// comparing strings at the call site; the safe answer to `None` is
    /// different for each question.
    ///
    /// Read from the branch's synced settings row (the feed re-emits it when the
    /// mode or a station changes), because this decides whether a till may show
    /// kitchen work at all: a shop that moves its kitchen onto a screen must not
    /// leave tills bumping for another shift. No network.
    /// How this device routes a LAN projection (sweep APPS-W2-5): the synced
    /// mode, stations and routes, and each menu item's category: the inputs of
    /// the server's own `resolve_stations`. Whatever is not synced reads as
    /// unknown (no station; the mode inferred as the server would).
    pub(crate) fn projection_routing(&self) -> kds::ProjectionRouting {
        let mode = self
            .branch_field::<String>(branch_reads::F_ROUTING)
            .ok()
            .and_then(|s| s.value());
        let stations = self.routing_stations();
        let routes = self
            .branch_field::<madar_api::models::StationRoutes>(kds::F_ROUTES)
            .ok()
            .and_then(|s| s.value());
        let categories = menu::menu_items(&self.store, &self.current_locale())
            .unwrap_or_default()
            .into_iter()
            .filter_map(|i| i.category_id.map(|c| (i.id, c)))
            .collect();
        kds::ProjectionRouting {
            mode,
            stations,
            routes,
            categories,
        }
    }

    /// The branch's stations as synced (no menu read).
    pub(crate) fn routing_stations(&self) -> Vec<kds::KdsStationView> {
        self.branch_field::<Vec<madar_api::models::KitchenStation>>(branch_reads::F_STATIONS)
            .ok()
            .and_then(|s| s.value())
            .unwrap_or_default()
            .iter()
            .map(kds::station_view)
            .collect()
    }

    pub async fn kitchen_routing_mode(&self) -> Result<Option<String>, CoreError> {
        let src = self.branch_field::<String>(branch_reads::F_ROUTING)?;
        if matches!(src, branch_reads::Source::Fill(_)) {
            self.fill_branch_field_once(branch_reads::F_ROUTING, |me, branch_id| async move {
                me.fetch_routing_mode(&branch_id)
                    .await
                    .map(serde_json::Value::String)
                    .ok_or_else(|| CoreError::Offline {
                        detail: "routing mode unavailable".into(),
                    })
            });
        }
        Ok(src.value())
    }

    /// Ask the server for the effective routing mode (the legacy fill for a feed
    /// without it). `None` when offline or unauthorised.
    async fn fetch_routing_mode(&self, branch_id: &str) -> Option<String> {
        use madar_api::apis::kitchen_api as k;
        let config = self.api.config();
        let resp = ledger_ops::within(k::get_routing_mode(
            &config,
            k::GetRoutingModeParams {
                branch_id: branch_id.to_string(),
            },
        ))
        .await
        .ok()?;
        // `effective`, not `mode`: `mode` is null whenever the branch is on
        // auto, and auto is a real answer (kds-if-stations-else-till) that the
        // server has already resolved.
        Some(resp.effective)
    }

    /// Set the branch's routing mode. `None` clears the override back to auto.
    /// Online-only and immediate — this is a manager changing how the shop
    /// runs, not a sale, so it must fail loudly rather than queue.
    pub async fn set_kitchen_routing_mode(
        &self,
        mode: Option<String>,
    ) -> Result<String, CoreError> {
        use madar_api::apis::kitchen_api as k;
        let branch_id = self.session_branch_id()?;
        if let Some(m) = mode.as_deref() {
            if !matches!(m, "kds" | "till" | "both" | "off") {
                return Err(CoreError::Validation {
                    field: "mode".into(),
                    detail: "mode must be kds, till, both, or off".into(),
                });
            }
        }
        let branch_uuid = reservations::parse_uuid("branch_id", &branch_id)?;
        let resp = k::set_routing_mode(
            &self.api.config(),
            k::SetRoutingModeParams {
                set_routing_mode_request: madar_api::models::SetRoutingModeRequest {
                    branch_id: branch_uuid,
                    // `Some(None)` is the wire's "clear the override", which is
                    // not the same as omitting the field.
                    mode: Some(mode),
                },
            },
        )
        .await
        .map_err(net::map_api_error)?;
        self.patch_branch_field(
            branch_reads::F_ROUTING,
            &serde_json::Value::String(resp.effective.clone()),
        );
        Ok(resp.effective)
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// A single delivery order by id.
    pub async fn delivery_order_detail(
        &self,
        id: String,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        use madar_api::apis::delivery_api as d;
        // The queue's rows hold every live delivery: read there first.
        if let Some(v) = self
            .list_delivery_orders(None)
            .await?
            .into_iter()
            .find(|o| o.id == id)
        {
            return Ok(v);
        }
        let loc = self.current_locale();
        let config = self.api.config();
        let o = ledger_ops::within(d::get_delivery_order(
            &config,
            d::GetDeliveryOrderParams { id },
        ))
        .await?;
        Ok(self.localize_delivery(delivery::order_view(&o, &loc, self.cached_prep_minutes())))
    }

    /// What an order names by its id or code on the wire (how the customer
    /// said they pay, how it was already paid, its zone), in the till's
    /// language. A zone the branch no longer has is not shown.
    fn localize_delivery(&self, mut v: delivery::DeliveryOrderView) -> delivery::DeliveryOrderView {
        if let Some(code) = v.payment_hint.take() {
            v.payment_hint = Some(self.payment_method_label(code));
        }
        if let Some(name) = v.prepaid_label.take() {
            v.prepaid_label = Some(self.payment_method_label(name));
        }
        if let Some(id) = v.zone_name.take() {
            v.zone_name = self
                .delivery_zones()
                .into_iter()
                .find(|z| z.id == id)
                .map(|z| z.name);
        }
        v
    }

    /// Set a delivery order's status to an explicit wire value. `from` is the
    /// step on screen: an order that has moved since is a conflict instead of
    /// a second step, and only with it may an order go BACK. An older server
    /// ignores it.
    pub async fn delivery_set_status(
        &self,
        id: String,
        status: String,
        from: Option<String>,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        use madar_api::apis::delivery_api as d;
        let loc = self.current_locale();
        let mut input = madar_api::models::StatusInput::new(status);
        input.from = from.map(Some);
        let o = d::set_status(
            &self.api.config(),
            d::SetStatusParams {
                id,
                status_input: input,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        self.fold_delivery_answer(&o);
        Ok(self.localize_delivery(delivery::order_view(&o, &loc, self.cached_prep_minutes())))
    }

    /// Advance one step in the lifecycle from `current` (received→confirmed→…→
    /// delivered). Errors if there's no further forward step.
    pub async fn delivery_advance_status(
        &self,
        id: String,
        current: String,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        let next = delivery::next_status(&current).ok_or_else(|| CoreError::Validation {
            field: "status".into(),
            detail: "no further status".into(),
        })?;
        self.delivery_set_status(id, next.to_string(), Some(current))
            .await
    }

    /// Set the per-order extra prep time (non-negative multiple of 5 minutes).
    pub async fn delivery_set_prep_time(
        &self,
        id: String,
        extra_minutes: i32,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        use madar_api::apis::delivery_api as d;
        let loc = self.current_locale();
        let o = d::set_prep_time(
            &self.api.config(),
            d::SetPrepTimeParams {
                id,
                prep_time_input: madar_api::models::PrepTimeInput::new(extra_minutes),
            },
        )
        .await
        .map_err(|e| match net::map_api_error(e) {
            // An order past preparing (DELIVERY_PAST_PREPARING): the core's
            // words, in the till's language (customer sweep review F4).
            CoreError::Server {
                status,
                code,
                detail,
            } => {
                let detail = api_raw::core_code_words(&loc, &code).unwrap_or(detail);
                CoreError::Server {
                    status,
                    code,
                    detail,
                }
            }
            e => e,
        })?;
        self.fold_delivery_answer(&o);
        Ok(self.localize_delivery(delivery::order_view(&o, &loc, self.cached_prep_minutes())))
    }

    /// Cancel a delivery order. `restore_inventory = false` means the food was
    /// made and is wasted (the frozen plan is deducted + logged as waste).
    pub async fn delivery_cancel(
        &self,
        id: String,
        reason: Option<String>,
        restore_inventory: bool,
    ) -> Result<delivery::DeliveryOrderView, CoreError> {
        use madar_api::apis::delivery_api as d;
        let loc = self.current_locale();
        let mut input = madar_api::models::CancelInput::new();
        input.reason = Some(reason.filter(|s| !s.trim().is_empty()));
        input.restore_inventory = Some(restore_inventory);
        let o = d::cancel_delivery_order(
            &self.api.config(),
            d::CancelDeliveryOrderParams {
                id,
                cancel_input: input,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        self.fold_delivery_answer(&o);
        Ok(self.localize_delivery(delivery::order_view(&o, &loc, self.cached_prep_minutes())))
    }

    /// Finalize a delivery order into a real completed sale on the current open
    /// shift — replays the frozen snapshot. `payment_method_id` resolves to the
    /// raw wire method. Returns the new order id/ref + any oversold warnings.
    pub async fn delivery_finalize(
        &self,
        id: String,
        payment_method_id: String,
        // Who was picked as serving; required on a branch that asks (an online
        // order charged at the till is money taken here too).
        sold_by: Option<String>,
    ) -> Result<delivery::DeliveryFinalizeView, CoreError> {
        self.delivery_finalize_split(id, payment_method_id, sold_by, None)
            .await
    }

    /// [`Self::delivery_finalize`], with the order split across the people
    /// who served it ("Split by item"): the teller's answer over
    /// [`Self::serve_lines_delivery`]. `None`, or a split with nothing given:
    /// the order is `sold_by`'s.
    pub async fn delivery_finalize_split(
        &self,
        id: String,
        payment_method_id: String,
        sold_by: Option<String>,
        serve_split: Option<serve_split::ServeDraft>,
    ) -> Result<delivery::DeliveryFinalizeView, CoreError> {
        use madar_api::apis::delivery_api as d;
        // An online order has no handover on the till: asked at Charge
        // whenever the branch asks at all.
        let picked = self.resolve_sold_by(sold_by.as_deref(), true)?;
        // The order split across the people who served it, over its frozen
        // lines (a finalize books no tip).
        let serve = self.resolve_serve_split(
            &self.serve_lines_delivery(id.clone()),
            serve_split.as_ref(),
            0,
        )?;
        let picked = self.picked_for_split(picked, serve.as_ref());
        let raw =
            checkout::raw_payment_method(&self.store, &payment_method_id)?.ok_or_else(|| {
                CoreError::Validation {
                    field: "payment_method".into(),
                    detail: "unknown payment method".into(),
                }
            })?;
        self.refuse_sale_while_signed_out()?;
        let shift = till::current(&self.store)?
            .filter(|s| s.is_open)
            .ok_or_else(|| CoreError::Validation {
                field: "shift".into(),
                detail: "no open shift".into(),
            })?;
        let shift_uuid = uuid::Uuid::parse_str(&shift.id).map_err(|_| CoreError::Validation {
            field: "till_id".into(),
            detail: "bad shift id".into(),
        })?;
        let mut input = madar_api::models::FinalizeInput::new(raw.name, shift_uuid);
        input.sold_by = picked.as_ref().map(|p| Some(p.id));
        // Each line by its place in the order's `cart.lines`.
        if let Some(serve_split::Resolved::Split(split)) = &serve {
            input.serve_split =
                Some(Some(Box::new(split.wire(|_, key| {
                    key.parse::<u32>().ok().map(serve_split::LineName::Index)
                }))));
        }
        let res = d::finalize_delivery_order(
            &self.api.config(),
            d::FinalizeDeliveryOrderParams {
                id,
                finalize_input: input,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        // The card leaves the queue now, not when the pull brings `delivered`.
        self.fold_delivery_answer(&res.delivery_order);
        Ok(delivery::DeliveryFinalizeView {
            order_id: res.order_id.to_string(),
            order_ref: res.order_ref.flatten().filter(|s| !s.is_empty()),
            warnings: res.warnings,
        })
    }

    /// The branch's delivery settings + accepting overrides, from the synced
    /// settings row (the feed re-emits it on every change). No network.
    pub async fn delivery_settings(&self) -> Result<delivery::DeliverySettingsView, CoreError> {
        use madar_api::apis::delivery_api as d;
        let src = self.branch_field::<serde_json::Value>(branch_reads::F_DELIVERY)?;
        if matches!(src, branch_reads::Source::Fill(_)) {
            self.fill_branch_field_once(branch_reads::F_DELIVERY, |me, branch_id| async move {
                let config = me.api.config();
                let s = ledger_ops::within(d::get_branch_settings(
                    &config,
                    d::GetBranchSettingsParams { branch_id },
                ))
                .await?;
                Ok(serde_json::to_value(s)?)
            });
        }
        let view = delivery::settings_view_from_value(src.value().as_ref());
        let _ = self
            .store
            .kv_put(K_DELIVERY_PREP_MINUTES, &view.prep_time_minutes.to_string());
        Ok(view)
    }

    /// The branch's base prep time as last seen. `0` before the settings have
    /// ever been read — a promise of "ready now" that the extra minutes still
    /// move, which is better than inventing a number the shop never set.
    fn cached_prep_minutes(&self) -> i64 {
        self.store
            .kv_get(K_DELIVERY_PREP_MINUTES)
            .ok()
            .flatten()
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0)
    }

    /// Set a channel's accepting override. `channel` = "in_mall"/"outside",
    /// `mode` = "auto"/"open"/"closed". 409 if opening a dashboard-disabled channel.
    pub async fn delivery_set_accepting(
        &self,
        channel: String,
        mode: String,
    ) -> Result<delivery::DeliverySettingsView, CoreError> {
        use madar_api::apis::delivery_api as d;
        let branch = self.session_branch_id()?;
        let branch_uuid = uuid::Uuid::parse_str(&branch).map_err(|_| CoreError::Validation {
            field: "branch_id".into(),
            detail: "bad branch id".into(),
        })?;
        let input = madar_api::models::AcceptingInput::new(branch_uuid, channel, mode);
        let s = d::set_accepting(
            &self.api.config(),
            d::SetAcceptingParams {
                accepting_input: input,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        if let Ok(v) = serde_json::to_value(&s) {
            self.patch_branch_field(branch_reads::F_DELIVERY, &v);
        }
        Ok(delivery::settings_view(&s))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn greet_includes_version() {
        let msg = greet("Teller".into());
        assert!(msg.contains("Teller"));
        assert!(msg.contains(&core_version()));
    }

    #[test]
    fn backoff_is_exponential_capped_and_jittered() {
        // BASE·2^(n-1): 2s, 4s, 8s … then capped at 5min.
        assert!((2_000..3_000).contains(&compute_backoff_ms(1, 7)));
        assert!((4_000..5_000).contains(&compute_backoff_ms(2, 7)));
        assert!((8_000..9_000).contains(&compute_backoff_ms(3, 7)));
        // Far out it saturates at the 5-minute cap (never overflows).
        assert_eq!(compute_backoff_ms(40, 7), K_MAX_BACKOFF_MS);
        assert_eq!(compute_backoff_ms(100, 1), K_MAX_BACKOFF_MS);
        // Jitter spreads two different items apart at the same attempt.
        assert_ne!(compute_backoff_ms(1, 1), compute_backoff_ms(1, 999));
    }

    #[test]
    fn backoff_edge_cases_clamp_attempts_and_stay_in_band() {
        // attempts <= 0 are clamped to the first step (shift 0) → BASE band.
        assert!((2_000..3_000).contains(&compute_backoff_ms(0, 7)));
        assert!((2_000..3_000).contains(&compute_backoff_ms(-5, 7)));
        // Jitter is bounded to [0, 1000) and added on top of the (capped) base.
        let j = compute_backoff_ms(1, 7) - K_BASE_BACKOFF_MS;
        assert!((0..1000).contains(&j));
        // Same (attempts, seq) is deterministic — no RNG.
        assert_eq!(compute_backoff_ms(3, 42), compute_backoff_ms(3, 42));
        // The capped value never exceeds the max even with jitter added.
        assert!(compute_backoff_ms(8, 999_999) <= K_MAX_BACKOFF_MS);
    }

    #[test]
    fn rebase_dopt_shifts_a_present_timestamp_by_the_delta() {
        // The queued text is what chrono's serde wrote (`Z` for UTC), and the
        // re-based text is written the same way.
        let mut field = Some(Some("2026-06-20T12:00:00Z".to_string()));
        rebase_dopt(&mut field, 60_000); // +1 minute
        assert_eq!(field, Some(Some("2026-06-20T12:01:00Z".to_string())));
        // A negative delta walks it back.
        rebase_dopt(&mut field, -120_000); // -2 minutes from the new value
        assert_eq!(field, Some(Some("2026-06-20T11:59:00Z".to_string())));
    }

    #[test]
    fn rebase_dopt_zero_delta_is_a_noop() {
        let mut field = Some(Some("2026-06-20T12:00:00.250Z".to_string()));
        rebase_dopt(&mut field, 0);
        assert_eq!(field, Some(Some("2026-06-20T12:00:00.250Z".to_string())));
        // chrono re-wrote what it read: `+00:00` went out as `Z`, as before.
        let mut field = Some(Some("2026-06-20T12:00:00+00:00".to_string()));
        rebase_dopt(&mut field, 0);
        assert_eq!(field, Some(Some("2026-06-20T12:00:00Z".to_string())));
    }

    #[test]
    fn rebase_dopt_tolerates_absent_double_option_levels() {
        // Outer None (field omitted) — must not panic, stays None.
        let mut none: Option<Option<String>> = None;
        rebase_dopt(&mut none, 60_000);
        assert_eq!(none, None);
        // Inner None (explicit null) — stays Some(None).
        let mut inner_none: Option<Option<String>> = Some(None);
        rebase_dopt(&mut inner_none, 60_000);
        assert_eq!(inner_none, Some(None));
    }

    #[test]
    fn clock_skew_minutes_divides_seconds_truncating_toward_zero() {
        let core = MadarCore::from_env().unwrap();
        // Default is 0.
        assert_eq!(core.clock_skew_minutes(), 0);
        // 125s → 2 min (truncated).
        core.clock_skew_secs
            .store(125, std::sync::atomic::Ordering::Relaxed);
        assert_eq!(core.clock_skew_minutes(), 2);
        // Negative skew truncates toward zero too: -125s → -2 min.
        core.clock_skew_secs
            .store(-125, std::sync::atomic::Ordering::Relaxed);
        assert_eq!(core.clock_skew_minutes(), -2);
        // Under a minute → 0.
        core.clock_skew_secs
            .store(59, std::sync::atomic::Ordering::Relaxed);
        assert_eq!(core.clock_skew_minutes(), 0);
    }

    /// A sale read back from the server names its payments by code: the paper
    /// says their names, in the till's language.
    #[test]
    fn a_reprint_names_its_payments_in_the_tills_language() {
        let core = MadarCore::from_env().unwrap();
        core.set_locale("ar".into());
        let method = |id: &str, name: &str, ar: &str| {
            serde_json::json!({"id": id, "org_id": id, "name": name, "is_cash": name == "cash",
                "label_translations": {"ar": ar}, "color": "#000", "icon": name, "is_active": true,
                "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z"})
        };
        let methods = [
            method("00000000-0000-0000-0000-0000000000e1", "cash", "نقدي"),
            method("00000000-0000-0000-0000-0000000000e2", "card", "بطاقة"),
        ];
        core.store
            .kv_put(
                menu::K_PAYMENT_METHODS,
                &serde_json::json!(methods).to_string(),
            )
            .unwrap();
        let leg = |code: &str| checkout::ReceiptPaymentView {
            label: code.into(),
            amount_minor: 1000,
        };
        let mut r = checkout::ReceiptView {
            payment_label: "card".into(),
            payments: vec![leg("card"), leg("cash")],
            ..Default::default()
        };
        core.name_payments(&mut r);
        assert_eq!(r.payment_label, "بطاقة");
        let legs: Vec<_> = r.payments.iter().map(|p| p.label.clone()).collect();
        assert_eq!(legs, ["بطاقة", "نقدي"]);
    }

    /// A device 12 minutes fast or an hour slow: an order's age by its own
    /// clock is the real one, and a sale of a minute ago can earn its points.
    #[test]
    fn a_wrong_device_clock_changes_no_age_and_hides_no_award() {
        let core = MadarCore::from_env().unwrap();
        for skew in [0i64, -12 * 60, 3600] {
            core.clock_skew_secs
                .store(skew, std::sync::atomic::Ordering::Relaxed);
            let real =
                |mins: i64| (core.corrected_now() - madar_time::Duration::minutes(mins)).rfc3339();
            let seen = madar_time::wire::parse_rfc3339(&core.on_device_clock(real(11))).unwrap();
            let age = madar_time::OffsetDateTime::now_utc() - seen;
            assert!((age.whole_seconds() - 11 * 60).abs() <= 1, "skew {skew}");
            assert!(core.loyalty_award_window_open(&real(1)), "skew {skew}");
            assert!(
                !core.loyalty_award_window_open(&real(25 * 60)),
                "skew {skew}"
            );
        }
    }

    #[test]
    fn sync_status_reflects_outbox_counts_and_default_flags() {
        // Signed out, empty outbox → all zero, offline, not auth-paused.
        let core = MadarCore::from_env().unwrap();
        let s = core.sync_status();
        assert_eq!(
            (
                s.pending_outbox,
                s.dead_outbox,
                s.blocked,
                s.online,
                s.auth_paused
            ),
            (0, 0, 0, false, false)
        );
    }

    #[test]
    fn classify_send_maps_every_status_correctly() {
        let dead = |o: &SendOutcome| matches!(o, SendOutcome::Dead(_));
        let ack = |o: &SendOutcome| matches!(o, SendOutcome::Acked(_));
        let retry = |o: &SendOutcome| matches!(o, SendOutcome::Retry(_));

        // Connectivity / auth / server-error.
        assert!(matches!(
            classify_send(CoreError::Offline { detail: "x".into() }, Idem::No, None),
            SendOutcome::Offline
        ));
        assert!(matches!(
            classify_send(
                CoreError::Unauthenticated { detail: "x".into() },
                Idem::No,
                None
            ),
            SendOutcome::AuthExpired
        ));
        assert!(retry(&classify_send(
            CoreError::Transient {
                detail: "503".into()
            },
            Idem::No,
            None
        )));
        // Permanent validation / permission → dead.
        assert!(dead(&classify_send(
            CoreError::Validation {
                field: "".into(),
                detail: "bad".into()
            },
            Idem::No,
            None
        )));
        // A 403 is permanent too, but it is dead-lettered as a REFUSAL so the
        // till can offer it under "needs a manager" and re-send it with an
        // approval (`till_review`) instead of it just sitting there.
        assert!(matches!(
            classify_send(
                CoreError::Forbidden {
                    resource: "api".into(),
                    action: "no".into()
                },
                Idem::No,
                None
            ),
            SendOutcome::Refused(_)
        ));
        // ...but a 403 a firewall or WAF sent in our backend's place is not a
        // refusal: the sale waits and goes again, like any other blocked link.
        for idem in [Idem::No, Idem::Yes(&[]), Idem::Void] {
            assert!(matches!(
                classify_send(
                    net::status_to_error(403, "<html>Access denied</html>"),
                    idem,
                    None
                ),
                SendOutcome::Offline
            ));
        }
        // 409 is a refusal unless the server says, with a code this op knows,
        // that this exact op is already on record. No code (an older server),
        // an unknown one, or a refusal's code: stuck, never acked.
        let landed = Some(conflict_code::REPLAY_ALREADY_APPLIED);
        assert!(dead(&classify_send(srv(409), Idem::No, landed)));
        assert!(dead(&classify_send(srv(409), Idem::Yes(&[]), None)));
        assert!(dead(&classify_send(srv(409), Idem::Yes(&[]), landed)));
        assert!(dead(&classify_send(
            srv(409),
            Idem::Yes(conflict_acks("fire_open_ticket")),
            None
        )));
        assert!(dead(&classify_send(
            srv(409),
            Idem::Yes(conflict_acks("fire_open_ticket")),
            Some("BOOKING_NOT_ACTIVE")
        )));
        assert!(ack(&classify_send(
            srv(409),
            Idem::Yes(conflict_acks("fire_open_ticket")),
            landed
        )));
        // The server never had a 409 for an already-voided sale (it is a 200).
        assert!(dead(&classify_send(srv(409), Idem::Void, None)));
        assert!(dead(&classify_send(
            srv(409),
            Idem::Void,
            Some("ORDER_REFUNDED")
        )));
        assert!(dead(&classify_send(srv(409), Idem::Void, landed)));
        // 404 is NEVER an ack. It says the server does not have something the
        // op needed, which means the op did not apply — so acking it destroyed
        // the work: a `lan_mirror` backup died on exactly the failure it exists
        // to survive, and a `close_till` for a till the server had not seen
        // left the drawer open server-side with nothing left to close it.
        // Dead-lettering keeps it visible and retryable instead.
        assert!(dead(&classify_send(srv(404), Idem::Yes(&[]), None)));
        assert!(dead(&classify_send(srv(404), Idem::Void, None)));
        assert!(dead(&classify_send(srv(404), Idem::No, None)));
        // 429: paced, never dead, whatever the endpoint.
        for idem in [Idem::No, Idem::Yes(&[]), Idem::Void] {
            assert!(matches!(
                classify_send(srv(429), idem, None),
                SendOutcome::Throttled(_)
            ));
        }
    }

    fn srv(status: u16) -> CoreError {
        CoreError::Server {
            status,
            code: "x".into(),
            detail: "boom".into(),
        }
    }

    #[test]
    fn replay_backend_object_rejects_captive_portal_and_non_objects() {
        // A Wi-Fi login page served as 200 text/html — NOT our backend. The whole
        // point: this must NOT be acked, or a queued sale is silently lost.
        assert!(
            replay_backend_object("<!DOCTYPE html><html><body>Sign in to WiFi</body></html>")
                .is_none()
        );
        // Empty body and whitespace (some proxies return 200 with no payload).
        assert!(replay_backend_object("").is_none());
        assert!(replay_backend_object("   ").is_none());
        // Bare JSON array / scalar / string are valid JSON but not our object shape.
        assert!(replay_backend_object("[1,2,3]").is_none());
        assert!(replay_backend_object("42").is_none());
        assert!(replay_backend_object("\"ok\"").is_none());
        // A genuine backend object passes (even an empty one — shape, not contents).
        assert!(replay_backend_object("{}").is_some());
        let order = replay_backend_object(r#"{"id":"abc-123","total_amount":1500}"#).unwrap();
        assert_eq!(order.get("id").and_then(|v| v.as_str()), Some("abc-123"));
    }

    #[test]
    fn diag_ring_buffer_caps_and_orders_newest_first() {
        let core = MadarCore::from_env().unwrap();
        assert!(core.recent_logs().is_empty());
        for i in 0..250 {
            core.push_diag("warn", format!("m{i}"));
        }
        let logs = core.recent_logs();
        assert_eq!(logs.len(), 200); // capped at 200
        assert_eq!(logs[0].message, "m249"); // newest first
        assert_eq!(logs[0].level, "warn");
        core.clear_logs();
        assert!(core.recent_logs().is_empty());
    }

    #[test]
    fn catalog_snapshot_caches_until_invalidated_and_rekeys_on_locale() {
        let item_json = |name: &str, name_ar: &str| {
            format!(
                r#"[{{"base_price":4200,"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z",
                 "id":"00000000-0000-0000-0000-0000000000a2","org_id":"00000000-0000-0000-0000-0000000000ff",
                 "is_active":true,"name":"{name}","name_translations":{{"en":"{name}","ar":"{name_ar}"}},
                 "description_translations":{{}},"addon_slots":[],"allowed_addon_ids":[],
                 "optional_fields":[],"recipes":[],"sizes":[]}}]"#
            )
        };
        let core = MadarCore::from_env().unwrap();
        core.store
            .kv_put(menu::K_MENU_ITEMS, &item_json("Espresso", "اسبريسو"))
            .unwrap();
        assert_eq!(core.list_menu_items().unwrap()[0].name, "Espresso");
        // A raw kv rewrite WITHOUT invalidation keeps serving the snapshot —
        // that's the cache working (only `refresh_catalog` writes these keys
        // in production, and it invalidates right after).
        core.store
            .kv_put(menu::K_MENU_ITEMS, &item_json("Latte", "لاتيه"))
            .unwrap();
        assert_eq!(core.list_menu_items().unwrap()[0].name, "Espresso");
        core.invalidate_catalog_cache();
        assert_eq!(core.list_menu_items().unwrap()[0].name, "Latte");
        // A locale switch re-projects lazily — no explicit invalidation needed.
        core.set_locale("ar".into());
        assert_eq!(core.list_menu_items().unwrap()[0].name, "لاتيه");
    }

    #[test]
    fn the_menu_is_listed_by_category_then_a_to_z_in_the_tills_language() {
        // Owner, 2026-12-04. Categories in the manager's order: Food (0),
        // then Hot (1); Old (2) is switched off. The cached rows arrive in
        // another order (a server older than the rule sends them A to Z).
        let item = |id: u8, name: &str, ar: &str, cat: Option<u8>| {
            serde_json::json!({
                "base_price": 4200, "created_at": "2026-06-19T10:00:00Z", "updated_at": "2026-06-19T10:00:00Z",
                "id": format!("00000000-0000-0000-0000-0000000000a{id}"),
                "org_id": "00000000-0000-0000-0000-0000000000ff",
                "is_active": true, "name": name, "name_translations": {"en": name, "ar": ar},
                "category_id": cat.map(|c| format!("00000000-0000-0000-0000-0000000000c{c}")),
                "description_translations": {}, "addon_slots": [], "allowed_addon_ids": [],
                "optional_fields": [], "recipes": [], "sizes": []
            })
        };
        let category = |id: u8, name: &str, ar: &str, order: i32, on: bool| {
            serde_json::json!({
                "id": format!("00000000-0000-0000-0000-0000000000c{id}"), "is_active": on,
                "name": name, "name_translations": {"ar": ar}, "display_order": order
            })
        };
        let core = MadarCore::from_env().unwrap();
        let put_categories = |food: i32, hot: i32| {
            core.store
                .kv_put(
                    menu::K_CATEGORIES,
                    &serde_json::json!([
                        category(1, "Hot", "ساخن", hot, true),
                        category(2, "Food", "مأكولات", food, true),
                        category(3, "Old", "قديم", 2, false),
                    ])
                    .to_string(),
                )
                .unwrap();
        };
        put_categories(0, 1);
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                &serde_json::json!([
                    item(1, "Americano", "أمريكانو", Some(1)),
                    item(2, "Bag", "كيس", None),
                    item(3, "Coffee", "قهوة", Some(1)),
                    item(4, "Retro shake", "مخفوق", Some(3)),
                    item(5, "Salad", "سلطة", Some(2)),
                    item(6, "Tea", "شاي", Some(1)),
                    item(7, "Toast", "توست", Some(2)),
                ])
                .to_string(),
            )
            .unwrap();
        let names = |core: &MadarCore| -> Vec<String> {
            core.list_menu_items()
                .unwrap()
                .into_iter()
                .map(|i| i.name)
                .collect()
        };
        // English: Food (Salad, Toast), Hot (Americano, Coffee, Tea), then
        // what holds no place: Bag (no category), Retro shake (Old is off).
        assert_eq!(
            names(&core),
            [
                "Salad",
                "Toast",
                "Americano",
                "Coffee",
                "Tea",
                "Bag",
                "Retro shake"
            ]
        );
        // Arabic: the same categories, each A to Z by its Arabic names.
        // Food: توست (ت U+062A) < سلطة (س U+0633). Hot: أمريكانو (أ U+0623)
        // < شاي (ش U+0634) < قهوة (ق U+0642). Last: كيس (ك U+0643) < مخفوق
        // (م U+0645).
        core.set_locale("ar".into());
        assert_eq!(
            names(&core),
            ["توست", "سلطة", "أمريكانو", "شاي", "قهوة", "كيس", "مخفوق"]
        );
        // The manager moves Hot above Food: after the refresh (which drops
        // the snapshot), Hot's items come first.
        put_categories(1, 0);
        core.invalidate_catalog_cache();
        assert_eq!(
            names(&core),
            ["أمريكانو", "شاي", "قهوة", "توست", "سلطة", "كيس", "مخفوق"]
        );
    }

    #[test]
    fn core_reads_env_config() {
        let core = MadarCore::from_env().unwrap();
        assert!(core.base_url().starts_with("http"));
        assert!(!core.environment().is_empty());
        assert_eq!(core.pending_outbox_count().unwrap(), 0);
    }

    #[test]
    fn surface_version_is_pinned() {
        // 1: realtime SSE + AppRoute payload variants. 2: core-owned device config.
        // 3: LAN offline relay surface. 4: core-driven realtime (start_realtime +
        // RealtimePlayer). Every breaking FFI change MUST bump this and this assertion.
        assert_eq!(ffi_surface_version(), 6);
    }

    #[test]
    fn mirror_replay_op_enqueues_a_dedup_keyed_backup() {
        let store = store::Store::open("").unwrap();
        // A received LAN bump → mirrored into our outbox as a `lan_mirror` backup,
        // attributed to the ORIGINAL teller, keyed for server-side dedup.
        let env =
            serde_json::json!({ "op": "bump_kitchen_item", "teller_id": "t1", "item_id": "k9" })
                .to_string();
        mirror_replay_op(&store, &env);
        let pending = store.pending().unwrap();
        assert_eq!(pending.len(), 1);
        assert_eq!(pending[0].op_type, "lan_mirror");
        assert_eq!(pending[0].payload, env, "the envelope posts verbatim");
        assert_eq!(
            pending[0].user_id.as_deref(),
            Some("t1"),
            "original actor preserved"
        );
        // A re-received duplicate (gossip / both paths) collapses to one row.
        mirror_replay_op(&store, &env);
        assert_eq!(
            store.pending().unwrap().len(),
            1,
            "idempotent on the op handle"
        );
        // A fire envelope keys on its request idempotency_key.
        let fire = serde_json::json!({
            "op": "fire_open_ticket", "teller_id": "w2",
            "request": { "idempotency_key": "tic-1", "items": [] }
        })
        .to_string();
        mirror_replay_op(&store, &fire);
        assert_eq!(
            store.pending().unwrap().len(),
            2,
            "distinct op → distinct backup"
        );
    }

    #[test]
    fn mirror_kitchen_toggle_keeps_the_latest_tap() {
        let store = store::Store::open("").unwrap();
        let bump =
            serde_json::json!({ "op": "bump_kitchen_item", "teller_id": "t1", "item_id": "k9" })
                .to_string();
        let unbump =
            serde_json::json!({ "op": "unbump_kitchen_item", "teller_id": "t1", "item_id": "k9" })
                .to_string();
        // bump → unbump → bump on ONE line collapses to a single line-scoped backup
        // that ends on the LATEST tap (bump) — NOT the first bump with the unbump still
        // queued behind it (which would replay a stale state if the device died).
        mirror_replay_op(&store, &bump);
        mirror_replay_op(&store, &unbump);
        mirror_replay_op(&store, &bump);
        let pending = store.pending().unwrap();
        assert_eq!(pending.len(), 1, "one line-scoped backup, not three");
        assert_eq!(pending[0].payload, bump, "backup reflects the LATEST tap");
        // A different line keeps its own backup.
        let other =
            serde_json::json!({ "op": "bump_kitchen_item", "teller_id": "t1", "item_id": "k7" })
                .to_string();
        mirror_replay_op(&store, &other);
        assert_eq!(
            store.pending().unwrap().len(),
            2,
            "a different line → its own backup"
        );
    }

    #[tokio::test]
    async fn image_sync_survives_an_unreachable_host() {
        let dir = std::env::temp_dir().join(format!("madar-img-sync-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(), // nothing listening
            environment: "dev".into(),
            db_path: dir.join("madar.db").to_string_lossy().into_owned(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        core.store
            .kv_put(checkout::KEY_ORG_LOGO_URL, "http://127.0.0.1:1/logo.png")
            .unwrap();
        // Every download fails (connect refused) — the image phase must still
        // return cleanly (it can never fail the catalog) with nothing cached.
        core.sync_catalog_images().await;
        assert_eq!(core.org_logo_local_path(), None);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn step_animations_download_only_what_the_menu_uses() {
        let dir = std::env::temp_dir().join(format!("madar-anim-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(), // nothing listening
            environment: "dev".into(),
            db_path: dir.join("madar.db").to_string_lossy().into_owned(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        // One item using one preset step and one written step.
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                r#"[{
                  "id": "00000000-0000-0000-0000-0000000000a1",
                  "org_id": "00000000-0000-0000-0000-000000000001",
                  "name": "Latte", "name_translations": {}, "base_price": 5000,
                  "is_active": true, "allowed_addon_ids": [],
                  "recipe_steps": [
                    {"kind": "preset", "name": "Steam milk", "name_ar": "",
                     "animation_url": "/static/step-animations/steam_milk.json?v=abc"},
                    {"kind": "custom", "name": "Serve", "name_ar": "", "animation_url": null}
                  ]
                }]"#,
            )
            .unwrap();

        // The referenced animation, made absolute against the API base — and
        // ONLY that one. The library the server holds is never enumerated here.
        let urls = core.step_animation_urls();
        assert_eq!(urls.len(), 1, "a written step pulls nothing");
        assert!(urls.contains("http://127.0.0.1:1/static/step-animations/steam_milk.json?v=abc"));

        // Every download fails (connect refused): the phase still returns
        // cleanly and the step simply has no local file to draw.
        core.sync_step_animations().await;
        let items = core.list_menu_items().unwrap();
        assert_eq!(items[0].recipe_steps[0].local_animation_path, None);

        // A file that IS cached resolves onto the projected step, and the
        // animation cache is separate from the image one, so evicting the
        // orphans of either never deletes the other's files.
        let url = "http://127.0.0.1:1/static/step-animations/steam_milk.json?v=abc";
        core.animations
            .store(url, br#"{"v":"5.7.4","layers":[]}"#)
            .unwrap();
        core.images
            .store("http://127.0.0.1:1/x.png", b"photo")
            .unwrap();
        core.invalidate_catalog_cache();
        let items = core.list_menu_items().unwrap();
        assert!(
            items[0].recipe_steps[0]
                .local_animation_path
                .as_deref()
                .is_some_and(|p| p.ends_with(".json")),
            "the cached animation resolves to a local path"
        );
        assert_eq!(items[0].recipe_steps[1].local_animation_path, None);

        // Re-syncing with the SAME menu keeps it; the image store is untouched.
        core.sync_step_animations().await;
        assert!(core.animations.is_cached(url), "still referenced, so kept");
        assert!(core.images.is_cached("http://127.0.0.1:1/x.png"));

        // Drop the step from the menu: the next sync evicts its animation.
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                r#"[{
                  "id": "00000000-0000-0000-0000-0000000000a1",
                  "org_id": "00000000-0000-0000-0000-000000000001",
                  "name": "Latte", "name_translations": {}, "base_price": 5000,
                  "is_active": true, "allowed_addon_ids": [], "recipe_steps": []
                }]"#,
            )
            .unwrap();
        core.invalidate_catalog_cache();
        core.sync_step_animations().await;
        assert!(
            !core.animations.is_cached(url),
            "unreferenced animations are swept"
        );
        assert!(
            core.images.is_cached("http://127.0.0.1:1/x.png"),
            "the image cache is its own"
        );
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn set_locale_changes_strings_and_rtl_at_runtime() {
        let core = MadarCore::from_env().unwrap();
        core.set_locale("en".into());
        assert_eq!(core.tr("login.sign_in".into()), "Sign in");
        assert!(!core.is_rtl());
        core.set_locale("ar".into());
        assert_eq!(core.tr("login.sign_in".into()), "تسجيل الدخول");
        assert!(core.is_rtl());
        assert_eq!(core.locale(), "ar");
    }

    #[tokio::test]
    async fn an_activation_code_binds_the_device_and_a_bad_one_is_one_refusal() {
        use std::io::{Read, Write};
        // A one-shot HTTP server per answer: enough to pin the wire and the
        // local effects without a backend.
        fn serve(status: &str, body: &'static str) -> String {
            let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let status = status.to_string();
            std::thread::spawn(move || {
                let (mut sock, _) = listener.accept().unwrap();
                let mut buf = [0u8; 8192];
                let _ = sock.read(&mut buf);
                let resp = format!(
                    "HTTP/1.1 {status}\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                    body.len()
                );
                let _ = sock.write_all(resp.as_bytes());
            });
            format!("http://{addr}")
        }
        let core_at = |url: String| {
            MadarCore::new(MadarConfig {
                base_url: url,
                environment: "dev".into(),
                db_path: String::new(),
                locale: "en".into(),
                app_version: None,
            })
            .unwrap()
        };

        let ok = core_at(serve(
            "200 OK",
            r#"{"org_id":"o","org_name":"Rue","branch_id":"b-1","branch_name":"Maadi","device":{},"device_token":"tok"}"#,
        ));
        let branch = ok.activate_device("4072 1958".into()).await.unwrap();
        assert_eq!(branch.id, "b-1");
        assert_eq!(ok.device_config().branch_id.as_deref(), Some("b-1"));
        assert_eq!(ok.device_config().branch_name.as_deref(), Some("Maadi"));
        assert_eq!(
            ok.store.kv_get(K_DEVICE_CREDENTIAL).unwrap().as_deref(),
            Some("tok")
        );

        let bad = core_at(serve(
            "404 Not Found",
            r#"{"error":"That code is not valid.","code":"ACTIVATION_CODE_INVALID"}"#,
        ));
        match bad.activate_device("00000000".into()).await {
            Err(CoreError::Validation { detail, .. }) => {
                assert_eq!(detail, ACTIVATION_CODE_INVALID_DETAIL)
            }
            other => panic!("expected the one refusal, got {other:?}"),
        }
        assert!(bad.device_config().branch_id.is_none());
        // A short code never reaches the server.
        assert!(matches!(
            bad.activate_device("123".into()).await,
            Err(CoreError::Validation { .. })
        ));
    }

    /// A code made for the other app says which app to type it in, in the
    /// device's language, and binds nothing.
    #[tokio::test]
    async fn a_code_for_the_other_app_says_which_one() {
        for (locale, app, words) in [
            ("en", "pos/0.31.0", "Madar Kitchen"),
            ("ar", "pos/0.31.0", "مطبخ مدار"),
            ("en", "kds/0.2.0", "for a till"),
            ("ar", "kds/0.2.0", "لنقطة بيع"),
        ] {
            let stub = crate::testkit::Stub::start(|_| {
                Some(
                    crate::testkit::StubResponse::json(
                        409,
                        serde_json::json!({ "error": "x", "code": "ACTIVATION_CODE_OTHER_APP" }),
                    )
                    .on_auth(),
                )
            })
            .await;
            let core = MadarCore::new(MadarConfig {
                base_url: stub.base.clone(),
                environment: "dev".into(),
                db_path: String::new(),
                locale: locale.into(),
                app_version: Some(app.into()),
            })
            .unwrap();
            match core.activate_device("40721958".into()).await {
                Err(CoreError::Server { detail, .. }) => {
                    assert!(detail.contains(words), "{app} {locale}: {detail}")
                }
                other => panic!("{other:?}"),
            }
            assert!(core.device_config().branch_id.is_none());
        }
    }

    /// A factory person has nothing on a till: the sign-in says where their
    /// work is, in the till's language, and nobody is signed in.
    #[tokio::test]
    async fn a_production_person_never_lands_on_a_till() {
        for (locale, words) in [("en", "Production by Madar"), ("ar", "إنتاج مدار")] {
            let stub = crate::testkit::Stub::start(|r| {
                r.path.ends_with("/login").then(|| {
                    crate::testkit::StubResponse::json(
                        403,
                        serde_json::json!({ "error": "use the other app",
                                            "code": "PRODUCTION_APP_ONLY" }),
                    )
                    .on_auth()
                })
            })
            .await;
            let core = MadarCore::new(MadarConfig {
                base_url: stub.base.clone(),
                environment: "dev".into(),
                db_path: String::new(),
                locale: locale.into(),
                app_version: Some("pos/0.30.0".into()),
            })
            .unwrap();
            core.set_device_branch(crate::testkit::BRANCH.into(), Some("Maadi".into()))
                .unwrap();
            let refused = core
                .sign_in(session::LoginRequest {
                    mode: session::LoginMode::Pin,
                    name: None,
                    pin: Some("1234".into()),
                    branch_id: Some(crate::testkit::BRANCH.into()),
                    email: None,
                    password: None,
                    org_id: None,
                })
                .await;
            match refused {
                Err(CoreError::Forbidden { resource, action }) => {
                    assert_eq!(resource, "PRODUCTION_APP_ONLY");
                    assert!(action.contains(words), "{action}");
                }
                other => panic!("{other:?}"),
            }
            assert!(!core.is_authenticated());
            assert_eq!(core.app_route(), AppRoute::Login);
        }
    }

    /// The shop removed this till: the sign-in says so and the till goes back
    /// to set-up (its binding is kept, nothing is wiped); a new code brings it
    /// back.
    #[tokio::test]
    async fn a_retired_till_goes_back_to_set_up() {
        for (locale, words) in [("en", "new code"), ("ar", "رمزًا جديدًا")] {
            let stub = crate::testkit::Stub::start(|r| {
                let answer = if r.path.ends_with("/activate-device") {
                    crate::testkit::StubResponse::json(
                        200,
                        serde_json::json!({ "branch_id": crate::testkit::BRANCH, "branch_name": "Maadi",
                                            "device_token": "tok" }),
                    )
                } else if r.path.ends_with("/login") {
                    crate::testkit::StubResponse::json(
                        403,
                        serde_json::json!({ "error": "removed", "code": "DEVICE_RETIRED" }),
                    )
                } else {
                    return None;
                };
                Some(answer.on_auth())
            })
            .await;
            let core = MadarCore::new(MadarConfig {
                base_url: stub.base.clone(),
                environment: "dev".into(),
                db_path: String::new(),
                locale: locale.into(),
                app_version: Some("pos/0.31.0".into()),
            })
            .unwrap();
            core.set_device_branch(crate::testkit::BRANCH.into(), Some("Maadi".into()))
                .unwrap();
            assert_eq!(core.app_route(), AppRoute::Login);
            let refused = core
                .sign_in(session::LoginRequest {
                    mode: session::LoginMode::Pin,
                    name: None,
                    pin: Some("1234".into()),
                    branch_id: Some(crate::testkit::BRANCH.into()),
                    email: None,
                    password: None,
                    org_id: None,
                })
                .await;
            match refused {
                Err(CoreError::Forbidden { resource, action }) => {
                    assert_eq!(resource, "DEVICE_RETIRED");
                    assert!(action.contains(words), "{action}");
                }
                other => panic!("{other:?}"),
            }
            assert_eq!(core.app_route(), AppRoute::DeviceSetup);
            assert_eq!(
                core.device_config().branch_id.as_deref(),
                Some(crate::testkit::BRANCH)
            );
            core.activate_device("40721958".into()).await.unwrap();
            assert_eq!(core.app_route(), AppRoute::Login, "set up again");
        }
    }

    /// sign_in falls back to an offline unlock when the network is unreachable
    /// and a cached bundle holds the teller's PIN. Points the core at a dead
    /// port so the online `login` fails fast with `Offline`.
    #[tokio::test]
    async fn sign_in_falls_back_to_offline_unlock_when_network_down() {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(), // nothing listening → connect refused
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();

        // Seed the org bundle the offline unlock verifies against.
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        let bundle = serde_json::json!({
            "org_id": "00000000-0000-0000-0000-0000000000aa",
            "generated_at": "2026-06-19T10:00:00Z",
            "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
            "tellers": [{
                "user_id": "00000000-0000-0000-0000-0000000000bb",
                "name": "Sara", "role": "teller", "is_active": true,
                "offline_pin_hash": phc,
            }]
        });
        core.store
            .kv_put(session::BUNDLE_KEY, &bundle.to_string())
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();

        let req = session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        };
        let snap = core
            .sign_in(req)
            .await
            .expect("offline fallback should sign in");
        assert_eq!(snap.display_name, "Sara");
        assert!(!snap.online);
        assert!(core.is_authenticated());

        // A wrong PIN offline (still network-down) must NOT sign in.
        let bad = session::LoginRequest {
            pin: Some("0000".into()),
            ..session::LoginRequest {
                mode: session::LoginMode::Pin,
                name: Some("Sara".into()),
                pin: None,
                branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
                email: None,
                password: None,
                org_id: None,
            }
        };
        assert!(core.sign_in(bad).await.is_err());
    }

    /// The offline banner must NOT flap on a transient probe failure (a waking radio
    /// / DNS-TLS-not-ready right after a resume or rotation errs the first /health
    /// ping, then recovers). A single failed probe holds the banner; only two
    /// consecutive UNCONFIRMED failures (empty outbox → no real send can prove it)
    /// drop it, and a confirmed reachability resets the streak.
    #[tokio::test]
    async fn refresh_connectivity_debounces_transient_probe_failures() {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(), // nothing listening → every ping errs
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();

        // Establish a session via the offline unlock (no bearer, empty outbox).
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        let bundle = serde_json::json!({
            "org_id": "00000000-0000-0000-0000-0000000000aa",
            "generated_at": "2026-06-19T10:00:00Z",
            "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
            "tellers": [{
                "user_id": "00000000-0000-0000-0000-0000000000bb",
                "name": "Sara", "role": "teller", "is_active": true,
                "offline_pin_hash": phc,
            }]
        });
        core.store
            .kv_put(session::BUNDLE_KEY, &bundle.to_string())
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();
        core.sign_in(session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .expect("offline sign-in");

        let online = || core.current_session().map(|s| s.online).unwrap_or(false);

        // Simulate having been online before the transient blip.
        core.set_online(true);
        assert!(online());

        // One failed probe (empty outbox, no bearer to flush) — banner HOLDS.
        assert!(
            core.refresh_connectivity().await,
            "a single blip keeps us online"
        );
        assert!(online(), "still online after one failed probe");

        // A second consecutive failed probe confirms we're genuinely offline.
        assert!(
            !core.refresh_connectivity().await,
            "two consecutive blips → offline"
        );
        assert!(!online());

        // A confirmed reachability resets the streak → it again tolerates one blip.
        core.set_online(true);
        assert!(
            core.refresh_connectivity().await,
            "streak reset → one blip tolerated again"
        );
        assert!(online());
    }

    /// The ONE authoritative signal's state machine, driven through
    /// `note_connectivity` — the single funnel every piece of connectivity
    /// evidence now goes through (the `/health` probe, a changefeed pull, AND an
    /// outbox send). Pinned here because the drain used to bypass it with a bare
    /// `set_online(false)`, so ONE send that lost its transport dropped the whole
    /// UI to offline while the probe a moment later still said online.
    ///
    /// The contract: TWO consecutive failures to go offline, ONE success to come
    /// back, and any success resets the streak.
    #[tokio::test]
    async fn connectivity_needs_two_failures_to_drop_and_one_success_to_recover() {
        let core = signed_in_core_for_connectivity().await;
        let online = || core.current_session().map(|s| s.online).unwrap_or(false);

        core.set_online(true);

        // ── Hysteresis: one failure is not proof. ────────────────────────────
        core.note_connectivity(false);
        assert!(online(), "one failed request must not flip the whole UI");
        core.note_connectivity(false);
        assert!(!online(), "two consecutive failures confirm offline");

        // ── Recovery is immediate: one good call is enough. ──────────────────
        core.note_connectivity(true);
        assert!(online(), "a single success recovers at once");

        // ── Flapping: a success between failures resets the streak, so an
        //    alternating link never latches offline.
        for _ in 0..5 {
            core.note_connectivity(false);
            core.note_connectivity(true);
            assert!(online(), "fail/succeed flapping must stay online");
        }

        // ── And the streak really is reset — it takes two AGAIN, not one. ────
        core.note_connectivity(false);
        assert!(online(), "streak was reset by the success");
        core.note_connectivity(false);
        assert!(!online());
    }

    /// A flip of `online` tells the host (the `sync` table), and ONLY a flip: the
    /// till's one connection state re-reads on it, so a drain or a background
    /// pull that confirms offline reaches the screen at once, while the steady
    /// stream of "still online" evidence stays silent.
    #[tokio::test]
    async fn an_online_flip_announces_the_sync_table_and_a_repeat_does_not() {
        use std::time::Duration;
        let core = signed_in_core_for_connectivity().await;
        core.set_online(true);
        let mut sub = core.store.subscribe_changes();
        async fn next(sub: &mut crate::changes::TableChangeSubscription) -> Option<Vec<String>> {
            tokio::time::timeout(Duration::from_millis(50), sub.next(Duration::ZERO))
                .await
                .ok()
                .flatten()
        }

        // Already online: no news.
        core.set_online(true);
        core.note_connectivity(true);
        assert_eq!(next(&mut sub).await, None, "no flip, no notification");

        // One failure is not a flip (hysteresis); the second is.
        core.note_connectivity(false);
        assert_eq!(
            next(&mut sub).await,
            None,
            "an unconfirmed failure stays silent"
        );
        core.note_connectivity(false);
        assert_eq!(next(&mut sub).await, Some(vec![changes::SYNC.to_string()]));

        // Back online: told again.
        core.note_connectivity(true);
        assert_eq!(next(&mut sub).await, Some(vec![changes::SYNC.to_string()]));
    }

    /// `sync_status().online` and the session snapshot are the SAME fact — the
    /// status bar and every screen must never be able to disagree because they
    /// asked different accessors.
    #[tokio::test]
    async fn sync_status_and_session_report_one_and_the_same_online_fact() {
        let core = signed_in_core_for_connectivity().await;
        for want in [true, false, true] {
            core.set_online(want);
            assert_eq!(core.sync_status().online, want);
            assert_eq!(core.current_session().map(|s| s.online), Some(want));
        }
        // Offline is NOT "there is queued work": an empty-queue device that
        // cannot reach the server is offline, and a reachable device with a
        // backlog is online. The two axes are independent.
        core.set_online(true);
        let s = core.sync_status();
        assert!(s.online && s.pending_outbox == 0);
    }

    /// A signed-in core pointed at a dead port — the shared fixture for the
    /// connectivity state-machine tests above.
    async fn signed_in_core_for_connectivity() -> std::sync::Arc<MadarCore> {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        let bundle = serde_json::json!({
            "org_id": "00000000-0000-0000-0000-0000000000aa",
            "generated_at": "2026-06-19T10:00:00Z",
            "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
            "tellers": [{
                "user_id": "00000000-0000-0000-0000-0000000000bb",
                "name": "Sara", "role": "teller", "is_active": true,
                "offline_pin_hash": phc,
            }]
        });
        core.store
            .kv_put(session::BUNDLE_KEY, &bundle.to_string())
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();
        core.sign_in(session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .expect("offline sign-in");
        core
    }
}

/// Routing-lifecycle tests — the class of bug behind the open-shift "bounce".
/// These poke the private session/store (same-crate) to drive `app_route`
/// through every transition without a network.
#[cfg(test)]
mod lifecycle_tests {
    use super::*;

    fn teller_session(user_id: &str, branch: Option<&str>) -> session::SessionState {
        session::SessionState {
            snapshot: session::SessionSnapshot {
                user_id: user_id.into(),
                display_name: "Sara".into(),
                role: "teller".into(),
                org_id: Some("org-1".into()),
                branch_id: branch.map(Into::into),
                currency_code: "EGP".into(),
                tax_rate: 0.14,
                tax_inclusive: false,
                service_charge_rate: 0.0,
                service_charge_taxable: true,
                require_table_for_orders: false,
                online: true,
                permissions_loaded: true,
            },
            permissions: [
                ("orders", "create"),
                ("payments", "create"),
                ("tills", "create"),
            ]
            .into_iter()
            .map(|(r, a)| session::PermissionEntry {
                resource: r.into(),
                action: a.into(),
                granted: true,
            })
            .collect(),
            token: None,
            authz: None,
        }
    }

    fn kitchen_session(user_id: &str, branch: Option<&str>) -> session::SessionState {
        let mut s = teller_session(user_id, branch);
        s.snapshot.role = "kitchen".into();
        s.permissions = vec![session::PermissionEntry {
            resource: "kitchen_orders".into(),
            action: "read".into(),
            granted: true,
        }];
        s
    }

    fn set_session(core: &MadarCore, state: Option<session::SessionState>) {
        let _ = till::set_active_user(
            &core.store,
            state.as_ref().map(|s| s.snapshot.user_id.as_str()),
        );
        *core.session.write().unwrap_or_else(|e| e.into_inner()) = state;
    }

    /// An asset-pipeline picture (the menu row has `image_hash`, the file came in
    /// the branch bundle, `image_url` points at a legacy redirect) shows from the
    /// bundle's file, and the per-URL image phase does not request it again.
    #[tokio::test]
    async fn menu_pictures_come_from_the_asset_bundle_files() {
        use sha2::Digest;
        let dir = std::env::temp_dir().join(format!("madar-img-hash-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: dir.join("madar.db").to_string_lossy().into_owned(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        set_session(&core, Some(teller_session("u-1", Some("B"))));
        let item = "00000000-0000-0000-0000-0000000000a1";
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                &format!(
                    r#"[{{"id":"{item}","org_id":"00000000-0000-0000-0000-000000000001",
                    "name":"Latte","name_translations":{{}},"base_price":5000,"is_active":true,
                    "allowed_addon_ids":[],
                    "image_url":"http://127.0.0.1:1/uploads/o/menu-items/g.webp"}}]"#
                ),
            )
            .unwrap();
        let bytes = b"RIFFwebp-bytes";
        let hash: String = sha2::Sha256::digest(bytes)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('menu_item',?1,'B',1,?2)",
                    rusqlite::params![item, serde_json::json!({ "image_hash": hash }).to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        assert!(assets::save_verified(
            &core.store,
            &core.assets_dir(),
            &hash,
            assets::EXT_IMAGE,
            bytes
        )
        .unwrap());

        let snap = core.catalog().unwrap();
        let path = snap.items[0]
            .local_image_path
            .clone()
            .expect("picture from the bundle file");
        assert!(
            path.ends_with(&assets::file_name(&hash, assets::EXT_IMAGE)),
            "{path}"
        );
        assert!(
            !core
                .catalog_image_urls()
                .contains("http://127.0.0.1:1/uploads/o/menu-items/g.webp"),
            "a row with a content hash costs no per-image request"
        );
        let _ = std::fs::remove_dir_all(dir);
    }

    /// A category's picture is what the SERVER resolved, found on this
    /// device: the catalogue's art by kind, the shop's upload and an item's
    /// picture from their files. The feed's row is fresher than the list the
    /// last refresh read, and a picture whose file is not here yet shows none.
    #[tokio::test]
    async fn category_pictures_are_the_servers_answer_found_on_this_device() {
        use sha2::Digest;
        let dir = std::env::temp_dir().join(format!("madar-cat-img-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: dir.join("madar.db").to_string_lossy().into_owned(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        set_session(&core, Some(teller_session("u-1", Some("B"))));
        let save = |bytes: &[u8]| {
            let hash: String = sha2::Sha256::digest(bytes)
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect();
            assert!(assets::save_verified(
                &core.store,
                &core.assets_dir(),
                &hash,
                assets::EXT_IMAGE,
                bytes
            )
            .unwrap());
            hash
        };
        let own = save(b"RIFFwebp-the-shops-own");
        let lent = save(b"RIFFwebp-an-items");
        let not_here = "f".repeat(64);
        let cat = |n: u8| format!("00000000-0000-0000-0000-0000000000c{n}");
        let item = "00000000-0000-0000-0000-0000000000a1";
        let row = |n: u8, name: &str, extra: String| {
            format!(
                r#"{{"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z",
                "id":"{}","org_id":"00000000-0000-0000-0000-0000000000ff","is_active":true,
                "name":"{name}","name_translations":{{}},"deleted_at":null,"display_order":{n}{extra}}}"#,
                cat(n)
            )
        };
        core.store
            .kv_put(
                menu::K_CATEGORIES,
                &format!(
                    "[{}]",
                    [
                        row(1, "Hot Drinks", r#","resolved_image":{"source":"matched","catalog_key":"hot_drinks"}"#.into()),
                        row(2, "Ours", format!(r#","resolved_image":{{"source":"override_upload","image_hash":"{own}"}}"#)),
                        row(3, "Zone A", format!(r#","resolved_image":{{"source":"item","item_id":"{item}"}}"#)),
                        row(4, "Not here yet", format!(r#","resolved_image":{{"source":"override_upload","image_hash":"{not_here}"}}"#)),
                        row(5, "Stale list", r#","resolved_image":{"source":"matched","catalog_key":"coffee"}"#.into()),
                        row(6, "Bare URL", r#","image_url":"http://127.0.0.1:1/uploads/o/categories/c.jpg","resolved_image":{"source":"override_upload"}"#.into()),
                        row(7, "Nothing", r#","resolved_image":{"source":"none"}"#.into()),
                        row(8, "Old server", String::new()),
                    ]
                    .join(",")
                ),
            )
            .unwrap();
        core.store
            .kv_put(
                menu::K_MENU_ITEMS,
                &format!(
                    r#"[{{"id":"{item}","org_id":"00000000-0000-0000-0000-000000000001","category_id":"{}",
                    "name":"Dune","name_translations":{{}},"base_price":5000,"is_active":true,"allowed_addon_ids":[]}}]"#,
                    cat(3)
                ),
            )
            .unwrap();
        let put = |ty: &str, id: &str, data: serde_json::Value| {
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,'B',1,?3)",
                        rusqlite::params![ty, id, data.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
        };
        put("menu_item", item, serde_json::json!({ "image_hash": lent }));
        // The feed heard of the shop's pick after the list was read.
        put(
            "category",
            &cat(5),
            serde_json::json!({ "resolved_image": { "source": "override_catalog", "catalog_key": "pizza" } }),
        );
        // A feed row from a server older than the feature decides nothing.
        put(
            "category",
            &cat(1),
            serde_json::json!({ "name": "Hot Drinks", "image_hash": null }),
        );

        let cats = core.list_categories().unwrap();
        let by = |n: u8| cats.iter().find(|c| c.id == cat(n)).unwrap();
        let file = |h: &str| assets::file_name(h, assets::EXT_IMAGE);

        assert_eq!(by(1).image_source, "matched");
        assert_eq!(by(1).image_catalog_key.as_deref(), Some("hot_drinks"));
        assert_eq!(by(1).local_image_path, None);

        assert_eq!(by(2).image_source, "override_upload");
        assert_eq!(by(2).image_catalog_key, None);
        assert!(by(2)
            .local_image_path
            .as_deref()
            .unwrap()
            .ends_with(&file(&own)));

        assert_eq!(by(3).image_source, "item");
        assert!(by(3)
            .local_image_path
            .as_deref()
            .unwrap()
            .ends_with(&file(&lent)));

        // Resolved, but the file has not arrived: the box stays as it was.
        assert_eq!(by(4).image_source, "override_upload");
        assert_eq!(
            (
                by(4).image_catalog_key.clone(),
                by(4).local_image_path.clone()
            ),
            (None, None)
        );

        assert_eq!(by(5).image_source, "override_catalog");
        assert_eq!(by(5).image_catalog_key.as_deref(), Some("pizza"));

        for n in [7, 8] {
            assert_eq!(by(n).image_source, "none", "{n}");
            assert_eq!(
                (
                    by(n).image_catalog_key.clone(),
                    by(n).local_image_path.clone()
                ),
                (None, None),
                "{n}"
            );
        }

        // A bare-URL picture is on the image phase's list (and none with a hash is).
        let urls = core.catalog_image_urls();
        assert!(
            urls.contains("http://127.0.0.1:1/uploads/o/categories/c.jpg"),
            "{urls:?}"
        );
        assert_eq!(urls.len(), 1, "{urls:?}");
        // Once the image phase has stored it, the box shows it from disk.
        assert_eq!(by(6).local_image_path, None);
        core.images
            .store(
                "http://127.0.0.1:1/uploads/o/categories/c.jpg",
                b"jpeg-bytes",
            )
            .unwrap();
        core.invalidate_catalog_cache();
        let cats = core.list_categories().unwrap();
        assert!(cats
            .iter()
            .find(|c| c.id == cat(6))
            .unwrap()
            .local_image_path
            .is_some());

        // The art itself: the pinned catalogue's bytes, none for a stranger.
        assert_eq!(
            core.category_art("hot_drinks".into()).as_deref(),
            madar_catalog::category_image::art("hot_drinks")
        );
        assert!(core
            .category_art("hot_drinks".into())
            .unwrap()
            .starts_with("<svg "));
        assert_eq!(core.category_art("a_kind_from_next_year".into()), None);
        let _ = std::fs::remove_dir_all(dir);
    }

    /// Every kind of the pinned catalogue has art the till can hand the host.
    #[test]
    fn every_catalogue_kind_has_art_in_this_build() {
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        assert!(madar_catalog::category_image::KINDS.len() >= 40);
        for kind in madar_catalog::category_image::KINDS {
            assert_eq!(
                core.category_art(kind.key.into()).as_deref(),
                Some(kind.art),
                "{}",
                kind.key
            );
        }
    }

    fn seed_shift(core: &MadarCore, teller: uuid::Uuid, status: &str) {
        let _ = seed_shift_returning_id(core, teller, status);
    }

    fn seed_shift_returning_id(core: &MadarCore, teller: uuid::Uuid, status: &str) -> String {
        let id = uuid::Uuid::new_v4();
        let s = till::TillRecord {
            id: id.to_string(),
            branch_id: uuid::Uuid::new_v4().to_string(),
            teller_id: teller.to_string(),
            teller_name: "Sara".into(),
            opening_cash: 50000,
            status: status.into(),
            ..Default::default()
        };
        till::save(&core.store, &s).unwrap();
        id.to_string()
    }

    /// A real signed-in core pinned OFFLINE (dead url), against a cached bundle —
    /// for driving the genuine open/close/checkout FFI paths with no network.
    /// Parking a cart used to queue a `park_held_order` op that no drain arm
    /// could send, so every park wrote a permanent stuck row into the sync
    /// screen's list. A parked draft is device-local: it must queue NOTHING.
    #[tokio::test]
    async fn parking_a_cart_queues_nothing_and_leaves_no_stuck_row() {
        let core = signed_in_offline_core().await;
        let before = core.store.pending().unwrap().len();

        // A cart with something in it — parking refuses an empty one.
        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Table 5".into(), None, None, None)
            .unwrap();

        assert_eq!(
            core.store.pending().unwrap().len(),
            before,
            "a parked draft is device-local and must queue no op"
        );
        assert_eq!(
            core.store.dead_count().unwrap(),
            0,
            "and therefore cannot leave a stuck row behind"
        );
    }

    /// EVERY hold operation is device-local, not just the park.
    ///
    /// A hold is this till's own parked cart. Nothing about it belongs to the
    /// server — the `held_orders` table it used to sync to is gone — and the
    /// only thing that ever reaches the backend is the ORDER it becomes at
    /// checkout, through the ordinary create path.
    ///
    /// Parking alone was pinned. Assigning a table, resuming, releasing,
    /// discarding and completing were not, and each of them writes to the same
    /// mirror; any one of them queuing an op would put a permanent stuck row
    /// in the sync screen that no drain arm could ever clear.
    #[tokio::test]
    async fn no_hold_operation_ever_queues_anything() {
        let core = signed_in_offline_core().await;
        let before = core.store.pending().unwrap().len();

        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Table 5".into(), None, None, None)
            .unwrap();

        let id = core
            .list_drafts()
            .unwrap()
            .first()
            .expect("the draft exists")
            .id
            .clone();

        // Every remaining verb, in the order a teller would reach them.
        core.assign_draft_table(id.clone(), None).unwrap();
        core.restore_draft(None, id.clone()).unwrap();
        core.release_draft(id.clone()).unwrap();
        core.restore_draft(None, id.clone()).unwrap();
        core.complete_draft(id.clone(), None).unwrap();

        assert_eq!(
            core.store.pending().unwrap().len(),
            before,
            "a hold with no table is device-local from park to checkout — \
             nothing at all is queued"
        );
        assert_eq!(
            core.store.dead_count().unwrap(),
            0,
            "so no hold can leave a stuck row nobody can clear"
        );
    }

    /// Discarding is device-local too, and it is the other way a hold ends.
    #[tokio::test]
    async fn discarding_a_hold_queues_nothing_either() {
        let core = signed_in_offline_core().await;
        let before = core.store.pending().unwrap().len();
        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Table 9".into(), None, None, None)
            .unwrap();
        let id = core.list_drafts().unwrap().first().unwrap().id.clone();

        core.discard_draft(id).unwrap();

        assert_eq!(core.store.pending().unwrap().len(), before);
        assert_eq!(core.store.dead_count().unwrap(), 0);
    }

    fn put_one_line(core: &MadarCore, name: &str) {
        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "item_id": format!("item-{name}"),
                    "name": name, "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
    }

    fn park_as(name: &str, draft_id: Option<String>) -> cart::HeldParkInput {
        cart::HeldParkInput {
            name: name.into(),
            draft_id,
            started_at: None,
        }
    }

    /// Switching to a parked order parks the cart in hand ONCE and brings the
    /// other one in, in one call.
    #[tokio::test]
    async fn switch_to_draft_parks_the_cart_in_hand_once_and_restores_the_other() {
        let core = signed_in_offline_core().await;
        put_one_line(&core, "Latte");
        core.hold_cart_on_table(None, "A".into(), None, None, None)
            .unwrap();
        let a = core.list_drafts().unwrap()[0].id.clone();
        put_one_line(&core, "Tea");

        let view = core
            .switch_to_draft(None, a.clone(), Some(park_as("B", None)), None)
            .unwrap();
        assert_eq!(view.lines.len(), 1);
        assert_eq!(view.lines[0].name, "Latte");
        assert_eq!(view.name, "A");
        let drafts = core.list_drafts().unwrap();
        assert_eq!(
            drafts.len(),
            1,
            "only B is parked; A is in hand: {drafts:?}"
        );
        assert_eq!(drafts[0].name, "B");

        // A second tap on the same chip parks nothing more.
        let again = core
            .switch_to_draft(None, a.clone(), Some(park_as("A", Some(a.clone()))), None)
            .unwrap();
        assert_eq!(again.lines[0].name, "Latte");
        assert_eq!(core.list_drafts().unwrap().len(), 1, "no ghost draft");
    }

    /// Resuming a table's parked order fills THAT table's cart and meta and
    /// names the context back; the takeaway cart the host was on is untouched.
    #[tokio::test]
    async fn switch_to_draft_returns_the_context_it_filled() {
        let core = signed_in_offline_core().await;
        seed_two_tables(&core);
        let t1 = "t1".to_string();
        core.cart_add(Some(t1.clone()), "a".into(), "Latte".into(), 5000)
            .unwrap();
        core.hold_cart_on_table(
            Some(t1.clone()),
            "Sara".into(),
            None,
            None,
            Some(t1.clone()),
        )
        .unwrap();
        assert!(core.cart_lines(Some(t1.clone())).unwrap().is_empty());
        let id = core.list_drafts().unwrap()[0].id.clone();
        put_one_line(&core, "Tea");

        let view = core.switch_to_draft(None, id.clone(), None, None).unwrap();
        assert_eq!(view.table_id.as_deref(), Some(t1.as_str()));
        assert_eq!(core.cart_lines(Some(t1.clone())).unwrap()[0].name, "Latte");
        assert_eq!(core.cart_lines(None).unwrap()[0].name, "Tea");
        let meta = core.cart_meta(Some(t1.clone())).unwrap();
        assert_eq!(meta.draft_id.as_deref(), Some(id.as_str()));
        assert_eq!(meta.name, "Sara");
        assert_eq!(
            core.cart_meta(None).unwrap().without_epoch(),
            cart::CartMeta::default()
        );

        // Sign-out empties both.
        core.cart_clear_all().unwrap();
        assert!(core.cart_lines(None).unwrap().is_empty());
        assert!(core.cart_lines(Some(t1)).unwrap().is_empty());
    }

    /// A resume that cannot succeed touches nothing — the cart in hand stays.
    #[tokio::test]
    async fn switch_to_a_missing_draft_leaves_the_cart_in_hand() {
        let core = signed_in_offline_core().await;
        put_one_line(&core, "Tea");
        let err = core.switch_to_draft(None, "nope".into(), Some(park_as("B", None)), None);
        assert!(err.is_err());
        assert_eq!(
            core.cart_lines(None).unwrap().len(),
            1,
            "Tea is still in hand"
        );
        assert!(core.list_drafts().unwrap().is_empty(), "nothing was parked");
    }

    /// A parked order's name can be taken back off; the chip then reads its time.
    #[tokio::test]
    async fn a_parked_order_name_can_be_cleared() {
        let core = signed_in_offline_core().await;
        put_one_line(&core, "Tea");
        core.hold_cart_on_table(None, "Wrong".into(), None, None, None)
            .unwrap();
        let id = core.list_drafts().unwrap()[0].id.clone();
        core.rename_draft(id, "  ".into()).unwrap();
        assert_eq!(core.list_drafts().unwrap()[0].name, "");
    }

    /// Two free tables in the floor mirror — enough for the occupancy to have
    /// somewhere to go.
    fn seed_two_tables(core: &MadarCore) {
        core.store
            .kv_put(
                held::K_FLOOR_TABLES,
                r#"[{"id":"t1","section_id":"s","label":"T1","seats":4,"shape":"rect","status":"free","pos_x":0,"pos_y":0,"width":80,"height":80,"rotation":0,"is_active":true},
                    {"id":"t2","section_id":"s","label":"T2","seats":2,"shape":"rect","status":"free","pos_x":9,"pos_y":9,"width":80,"height":80,"rotation":0,"is_active":true}]"#,
            )
            .unwrap();
    }

    /// The one thing a hold DOES push, and the exact shape of it: the table is
    /// taken, then given back. Never the order — not its lines, not its money,
    /// not its name — because the room is shared and the draft is not.
    #[tokio::test]
    async fn a_hold_on_a_table_pushes_the_occupancy_and_only_that() {
        let core = signed_in_offline_core().await;
        let (t1, t2) = ("t1".to_string(), "t2".to_string());
        seed_two_tables(&core);
        let before = core.store.pending().unwrap().len();

        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Sara".into(), None, None, Some(t1.clone()))
            .unwrap();
        let id = core.list_drafts().unwrap().first().unwrap().id.clone();

        // Move it, then check it out (resumed first: only an order open on
        // this till is completed).
        core.assign_draft_table(id.clone(), Some(t2.clone()))
            .unwrap();
        core.switch_to_draft(None, id.clone(), None, None).unwrap();
        core.complete_draft(id.clone(), None).unwrap();

        let ops: Vec<(String, String)> = core.store.pending().unwrap()[before..]
            .iter()
            .map(|i| (i.op_type.clone(), i.payload.clone()))
            .collect();
        let kinds: Vec<&str> = ops.iter().map(|(k, _)| k.as_str()).collect();
        assert_eq!(
            kinds,
            vec!["hold_table", "release_table", "hold_table", "release_table"],
            "take t1; move = give t1 back then take t2; checkout gives t2 back"
        );
        // FIFO carries the move: the release of the old table is queued before
        // the hold of the new one, so the server never sees the party on two.
        assert!(ops[0].1.contains(&t1));
        assert!(ops[1].1.contains(&t1));
        assert!(ops[2].1.contains(&t2));
        assert!(ops[3].1.contains(&t2));

        // A move is not a meal: t1 goes back to the room. The checkout IS one.
        assert!(
            ops[1].1.contains("\"bus\":false"),
            "moving off a table does not dirty it: {}",
            ops[1].1
        );
        assert!(
            ops[3].1.contains("\"bus\":true"),
            "the party ate — the table needs a cloth: {}",
            ops[3].1
        );

        // And nothing of the ORDER itself rode along.
        for (_, payload) in &ops {
            assert!(!payload.contains("Sara"), "the guest's name stayed home");
            assert!(!payload.contains("Latte"), "the lines stayed home");
            assert!(!payload.contains("5000"), "the money stayed home");
            assert!(!payload.contains(&id), "the draft id stayed home");
        }
    }

    /// A swap carries a parked draft along with its table, and the server
    /// carries the table's hold the same way now — so the swap is the ONE op.
    /// The release/hold "corrections" that used to follow it would free the
    /// party the server just moved onto the other table.
    #[tokio::test]
    async fn swapping_a_parked_draft_is_one_op() {
        let core = signed_in_offline_core().await;
        seed_two_tables(&core);
        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Sara".into(), None, None, Some("t1".into()))
            .unwrap();
        let before = core.store.pending().unwrap().len();

        core.swap_tables("t1".into(), "t2".into()).await.unwrap();

        let kinds: Vec<String> = core.store.pending().unwrap()[before..]
            .iter()
            .map(|i| i.op_type.clone())
            .collect();
        assert_eq!(kinds, vec!["swap_tables"]);
        assert_eq!(
            core.list_drafts().unwrap()[0].table_id.as_deref(),
            Some("t2"),
            "the draft went with its table"
        );
    }

    const TA: &str = "00000000-0000-0000-0000-00000000a001";
    const TB: &str = "00000000-0000-0000-0000-00000000b002";

    /// T-A seated 40 minutes ago with 3 covers and a bill; T-B free.
    fn seed_party_on_a(core: &MadarCore, b_status: &str) {
        core.store
            .kv_put(
                held::K_FLOOR_TABLES,
                &serde_json::json!([
                    {"id": TA, "label": "A", "seats": 4, "shape": "rect", "status": "seated",
                     "seated_at": "2026-09-13T18:00:00+00:00", "party_size": 3},
                    {"id": TB, "label": "B", "seats": 4, "shape": "rect", "status": b_status}
                ])
                .to_string(),
            )
            .unwrap();
        let mut bill: madar_api::models::OpenTicketView =
            serde_json::from_value(serde_json::json!({
                "id": "00000000-0000-0000-0000-0000000000f1",
                "branch_id": "00000000-0000-0000-0000-000000000001",
                "table_id": TA, "status": "open", "ready": true,
                "opened_by": "00000000-0000-0000-0000-0000000000bb",
                "subtotal": 1000, "opened_at": "2026-09-13T18:05:00+00:00", "items": []
            }))
            .unwrap();
        bill.ticket_ref = Some(Some("T-1".into()));
        let branch = core.session_branch_id().unwrap();
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('open_ticket',?1,?2,1,?3)",
                    rusqlite::params![bill.id.to_string(), branch, serde_json::to_string(&bill)?],
                )?;
                Ok(())
            })
            .unwrap();
    }

    fn table(core: &MadarCore, id: &str) -> held::FloorTableStateView {
        core.floor_layout()
            .unwrap()
            .tables
            .into_iter()
            .find(|t| t.id == id)
            .unwrap()
    }

    /// Moving a party changes the room on THIS till at once, offline too: the
    /// party's status, its seating clock, its covers and its bill all land on
    /// the new table, and the old one is free.
    #[tokio::test]
    async fn a_move_carries_the_party_its_clock_its_covers_and_its_bill() {
        let core = signed_in_offline_core().await;
        seed_party_on_a(&core, "free");

        core.swap_tables(TA.into(), TB.into()).await.unwrap();

        let (a, b) = (table(&core, TA), table(&core, TB));
        assert_eq!(a.status, "free");
        assert_eq!((a.seated_at, a.covers), (None, None));
        assert_eq!(b.status, "seated");
        assert_eq!(b.seated_at.as_deref(), Some("2026-09-13T18:00:00+00:00"));
        assert_eq!(b.covers, Some(3));
        let bills = core.list_open_tickets().await.unwrap();
        assert_eq!(
            bills[0].table_id.as_deref(),
            Some(TB),
            "the bill followed its party"
        );
        assert!(
            core.store
                .pending()
                .unwrap()
                .iter()
                .any(|i| i.op_type == "swap_tables"),
            "offline, the move waits in the queue"
        );

        // And back: a real swap is its own inverse.
        core.swap_tables(TA.into(), TB.into()).await.unwrap();
        assert_eq!(table(&core, TA).covers, Some(3));
        assert_eq!(table(&core, TB).status, "free");
    }

    /// Ring up `qty` of an item at a table, not sent.
    fn ring(core: &MadarCore, table: &str, item: &str, qty: i64) {
        for _ in 0..qty {
            core.cart_add(Some(table.into()), item.into(), item.into(), 6000)
                .unwrap();
        }
    }

    /// What is rung up and not sent at a table.
    fn waiting(core: &MadarCore, table: &str) -> Vec<(String, i64)> {
        core.cart_lines(Some(table.into()))
            .unwrap()
            .into_iter()
            .map(|l| (l.item_id, l.qty))
            .collect()
    }

    /// Two cart taps at the same moment both count, whichever two they are.
    #[tokio::test]
    async fn two_cart_changes_at_once_both_count() {
        let core = signed_in_offline_core().await;
        let add = |id: &str| drop(core.cart_add(None, id.into(), id.into(), 6000).unwrap());
        let key = |id: &str| {
            let lines = core.cart_lines(None).unwrap();
            lines.into_iter().find(|l| l.item_id == id).unwrap().key
        };
        let together = |one: &(dyn Fn() + Sync), two: &(dyn Fn() + Sync)| {
            let gate = std::sync::Barrier::new(2);
            std::thread::scope(|s| {
                s.spawn(|| {
                    gate.wait();
                    one()
                });
                gate.wait();
                two()
            });
            let mut now: Vec<(String, i64)> = core
                .cart_lines(None)
                .unwrap()
                .into_iter()
                .map(|l| (l.item_id, l.qty))
                .collect();
            now.sort();
            now
        };
        let is = |latte: i64, tea: i64| -> Vec<(String, i64)> {
            [("latte", latte), ("tea", tea)]
                .into_iter()
                .filter(|(_, n)| *n > 0)
                .map(|(id, n)| (id.to_string(), n))
                .collect()
        };
        for round in 0..100 {
            core.cart_clear(None).unwrap();
            add("latte");
            let latte = key("latte");
            let plus = |k: &str, n: i64| drop(core.cart_set_qty(None, k.into(), n).unwrap());
            let now = together(&|| plus(&latte, 2), &|| add("tea"));
            assert_eq!(now, is(2, 1), "a plus and a tile, round {round}");
            let tea = key("tea");
            let now = together(&|| plus(&latte, 3), &|| plus(&tea, 2));
            assert_eq!(now, is(3, 2), "two pluses, round {round}");
            let gone = || drop(core.cart_remove(None, latte.clone()).unwrap());
            let now = together(&gone, &|| add("tea"));
            assert_eq!(now, is(0, 3), "a swipe and a tile, round {round}");
            let undo = || drop(core.cart_restore_removed(None).unwrap());
            let now = together(&undo, &|| add("tea"));
            assert_eq!(now, is(3, 4), "an Undo and a tile, round {round}");
        }
    }

    /// A cleared table starts empty: what the last party never got is not on
    /// the next one's bill. Another table keeps its own.
    #[tokio::test]
    async fn clearing_a_table_empties_what_was_not_sent() {
        let core = signed_in_offline_core().await;
        seed_party_on_a(&core, "dirty");
        ring(&core, TA, "tea", 1);
        ring(&core, TB, "latte", 2);
        core.clear_table(TB.into()).await.unwrap();
        assert_eq!(waiting(&core, TB), vec![]);
        assert_eq!(waiting(&core, TA), vec![("tea".to_string(), 1)]);
    }

    /// What is rung up but not sent goes with its party: the next guests at
    /// the old table never pay for it.
    #[tokio::test]
    async fn a_move_carries_what_is_not_sent_yet() {
        let core = signed_in_offline_core().await;
        seed_party_on_a(&core, "free");
        ring(&core, TA, "latte", 2);
        core.cart_set_note(Some(TA.into()), Some("no sugar".into()))
            .unwrap();
        let mut meta = core.cart_meta(Some(TA.into())).unwrap();
        meta.name = "Sara".into();
        meta.table_label = Some("A".into());
        core.cart_set_meta(Some(TA.into()), meta).unwrap();
        let seen = core.cart_meta(Some(TA.into())).unwrap().order_epoch;

        core.swap_tables(TA.into(), TB.into()).await.unwrap();

        assert_eq!(waiting(&core, TA), vec![]);
        assert_eq!(waiting(&core, TB), vec![("latte".to_string(), 2)]);
        assert_eq!(core.cart_note(Some(TA.into())).unwrap(), None);
        assert_eq!(
            core.cart_note(Some(TB.into())).unwrap().as_deref(),
            Some("no sugar")
        );
        let (a, b) = (
            core.cart_meta(Some(TA.into())).unwrap(),
            core.cart_meta(Some(TB.into())).unwrap(),
        );
        assert_eq!((a.name.as_str(), a.table_label), ("", None));
        assert_eq!(
            (b.name.as_str(), b.table_label.as_deref()),
            ("Sara", Some("B"))
        );
        assert_ne!(a.order_epoch, seen, "an old Undo no longer fits");
        let carts = core.cart_table_contexts().unwrap();
        assert_eq!(carts, vec![TB.to_string()], "a till close finds it");

        // Two parties change places: each keeps its own.
        ring(&core, TA, "tea", 1);
        core.swap_tables(TA.into(), TB.into()).await.unwrap();
        assert_eq!(waiting(&core, TA), vec![("latte".to_string(), 2)]);
        assert_eq!(waiting(&core, TB), vec![("tea".to_string(), 1)]);
    }

    #[tokio::test]
    async fn a_move_onto_plates_or_between_two_empty_tables_is_refused_here() {
        let core = signed_in_offline_core().await;
        seed_party_on_a(&core, "dirty");
        let err = core.swap_tables(TA.into(), TB.into()).await.unwrap_err();
        assert!(format!("{err:?}").contains("needs clearing"), "{err:?}");
        assert_eq!(table(&core, TA).status, "seated", "nothing moved");
        assert!(core.store.pending().unwrap().is_empty(), "nothing queued");

        let core = signed_in_offline_core().await;
        seed_two_tables(&core);
        assert!(core.swap_tables("t1".into(), "t2".into()).await.is_err());
    }

    /// A stand-in backend: `/sync/replay` answers `status` + `body` and is
    /// counted; every other path hangs up (reads as offline), so sign-in and
    /// pulls fall back to the device.
    async fn replay_stub(
        status: u16,
        body: &'static str,
    ) -> (String, Arc<std::sync::atomic::AtomicUsize>) {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let hits = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counter = hits.clone();
        tokio::spawn(async move {
            loop {
                let Ok((mut sock, _)) = listener.accept().await else {
                    return;
                };
                let counter = counter.clone();
                tokio::spawn(async move {
                    let mut buf = vec![0u8; 65536];
                    let n = sock.read(&mut buf).await.unwrap_or(0);
                    let head = String::from_utf8_lossy(&buf[..n]).to_string();
                    if !head.starts_with("POST /sync/replay") {
                        return;
                    }
                    counter.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    let resp = format!(
                        "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                });
            }
        });
        (format!("http://{addr}"), hits)
    }

    /// A kitchen's bump on a round it has only by LAN (fired offline, the feed
    /// has not brought it) waits for the round instead of reaching the server
    /// first, where replay would 204 it as done and lose it. A pull lets the
    /// held bump go, whatever its attempt count; a round that never comes, or
    /// whose own op is dead here, turns the bump into a stuck row (said in the
    /// till's words), never a bump waiting silently forever.
    #[tokio::test]
    async fn a_bump_held_for_its_round_is_released_or_given_up_visibly() {
        let core = signed_in_offline_core().await;
        let branch = core.sync_branch().unwrap();
        let round_idem = "6f0a4c1e-6e1f-4c55-9a77-1d2b3c4d5e6f";
        let kt = kds::derive_kitchen_ticket_id(round_idem).unwrap();
        let line = kds::derive_kitchen_item_id(&kt, 0);
        let lan: kds::KdsTicketView = serde_json::from_value(serde_json::json!({
            "id": kt, "kitchen_ref": null, "table_label": "T4", "round_number": 1,
            "source_type": "open_ticket", "status": "firing", "created_at": "2026-10-18T10:00:00Z",
            "items": [{ "id": line, "name": "Tea", "qty": 1, "modifiers": [], "bumped": false }],
        }))
        .unwrap();
        lan_kds_write(&core.store, &[lan], core.corrected_now_ms());
        let seq = core
            .store
            .enqueue(&store::NewOutboxOp {
                id: "bump-1".into(),
                op_type: "bump_kitchen".into(),
                idempotency_key: format!("{line}:bump"),
                payload: serde_json::json!({ "item_id": line }).to_string(),
                event_at: "2026-10-18T10:01:00Z".into(),
                ..Default::default()
            })
            .unwrap();
        let item = || {
            core.store
                .list_active_of_types(&["bump_kitchen"])
                .unwrap()
                .remove(0)
        };
        let send = |i: store::OutboxItem| {
            let core = core.clone();
            async move {
                core.send_outbox_item_body(&i, &mut None, &mut None, &mut None)
                    .await
            }
        };
        let marker = format!("{HELD_FOR_ROUND}bump-1");
        assert_eq!(
            core.bump_waits_for_its_round(&item()).as_deref(),
            Some(kt.as_str())
        );

        // Offline the wait does not start (the round may be on its way).
        assert!(matches!(send(item()).await, SendOutcome::Held(_)));
        assert!(core.store.kv_get(&marker).unwrap().is_none());
        core.set_online(true);
        assert!(matches!(send(item()).await, SendOutcome::Held(_)));
        assert!(
            core.store.kv_get(&marker).unwrap().is_some(),
            "online, the wait starts"
        );

        // Held after a counted 5xx (attempts > 0): a pull still lets it go.
        core.store
            .mark_retry(seq, "502", now_ms() + 60_000)
            .unwrap();
        core.store
            .mark_retry_no_count(seq, now_ms() + K_HELD_RETRY_MS)
            .unwrap();
        assert_eq!(item().attempts, 1);
        assert!(core.release_waiting_bumps());
        assert_eq!(item().next_attempt_at, 0);
        // A bump that is NOT held keeps its backoff.
        core.store.kv_delete(&marker).unwrap();
        core.store
            .mark_retry(seq, "502", now_ms() + 60_000)
            .unwrap();
        assert!(!core.release_waiting_bumps());

        // Online past the bound without the round: a stuck row, worded.
        core.store
            .kv_put(&marker, &(now_ms() - K_ROUND_WAIT_MS - 1).to_string())
            .unwrap();
        match send(item()).await {
            SendOutcome::Dead(why) => assert_eq!(why, i18n::tr("en", "sync.err_round_missing")),
            _ => panic!("past the bound the bump gives up"),
        }
        assert!(core.store.kv_get(&marker).unwrap().is_none());

        // The round's own op (a peer's fire mirrored here) is dead: give up now.
        let mirror = core
            .store
            .enqueue(&store::NewOutboxOp {
                id: "lanmirror:ticket_add_round:r1".into(),
                op_type: "lan_mirror".into(),
                idempotency_key: "ticket_add_round:r1".into(),
                payload: serde_json::json!({ "op": "ticket_add_round", "request": { "round_idempotency_key": round_idem } })
                    .to_string(),
                event_at: "2026-10-18T10:00:00Z".into(),
                ..Default::default()
            })
            .unwrap();
        core.store.mark_dead(mirror, "refused").unwrap();
        match send(item()).await {
            SendOutcome::Dead(why) => assert_eq!(why, i18n::tr("en", "sync.err_round_dead")),
            _ => panic!("a dead round op gives the bump up at once"),
        }

        // The feed brings the round: nothing waits any more.
        core.store
            .with_conn(|c| {
                Ok(c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('kitchen_ticket',?1,?2,1,?3)",
                    rusqlite::params![
                        kt,
                        branch,
                        serde_json::json!({ "id": kt, "source_type": "open_ticket", "source_id": "ot-1", "items": [{ "id": line }] })
                            .to_string()
                    ],
                )?)
            })
            .unwrap();
        assert!(core.bump_waits_for_its_round(&item()).is_none());
        // And a line on a synced ticket names its kitchen ticket and its bill
        // (what a LAN unbump / ready announcement carries) once no LAN copy is left.
        lan_kds_write(&core.store, &[], core.corrected_now_ms());
        assert_eq!(
            core.kitchen_ticket_of_line(&line),
            Some((kt.clone(), Some("ot-1".into())))
        );
    }

    /// A core signed in offline against `base`, holding a bearer so it drains.
    async fn draining_core(base: String) -> Arc<MadarCore> {
        let core = signed_in_offline_core_at(
            base,
            r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#,
        )
        .await;
        core.api.set_bearer(Some("test-token".into()));
        core
    }

    /// A reward is never claimed blind: an offline till refuses it with a
    /// sentence the teller can act on, and queues nothing.
    #[tokio::test]
    async fn a_reward_is_refused_offline_on_every_path() {
        let core = draining_core("http://127.0.0.1:9".into()).await;
        let lines = vec![loyalty::RewardLineInput {
            name: "Latte".into(),
            cart_index: Some(0),
            ticket_line_id: None,
            menu_item_id: Some("x".into()),
            qty: 1,
            line_total_minor: 1000,
            is_staff_drink: false,
            in_combo: false,
            in_deal: false,
        }];
        let asked = vec![checkout::CheckoutRedemption {
            track: None,
            gift: false,
            item_index: 0,
            ticket_line_id: None,
            units: 1,
        }];
        let err = core
            .verify_rewards(Some("00000000-0000-0000-0000-00000000c0de"), &lines, &asked)
            .await
            .unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { detail, .. } if detail == REWARD_OFFLINE),
            "{err:?}"
        );
        let settle = core
            .settle_ticket(
                "00000000-0000-0000-0000-0000000000f1".into(),
                "00000000-0000-0000-0000-0000000000c0".into(),
                "cash".into(),
                None,
                None,
                None,
                None,
                None,
                None,
                Some("00000000-0000-0000-0000-00000000c0de".into()),
                vec![checkout::CheckoutRedemption {
                    track: None,
                    gift: false,
                    item_index: 0,
                    ticket_line_id: Some("00000000-0000-0000-0000-0000000000f2".into()),
                    units: 1,
                }],
                vec![],
                false,
                None,
                None,
                None,
            )
            .await;
        assert!(settle.is_err());
        assert_eq!(core.store.pending().unwrap().len(), 0, "nothing queued");
        // The birthday gift alone says so in its own words.
        let gift = vec![loyalty::gift_redemption(&lines, 0).unwrap()];
        let err = core
            .verify_rewards(Some("00000000-0000-0000-0000-00000000c0de"), &lines, &gift)
            .await
            .unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { detail, .. } if detail == GIFT_OFFLINE),
            "{err:?}"
        );
        // No rewards, no check: a plain sale is never held up by loyalty.
        assert!(core.verify_rewards(None, &lines, &[]).await.is_ok());
    }

    /// A replayed sale the server recorded without points is said out loud, in
    /// the till's language, against the op that rang it.
    #[tokio::test]
    async fn a_reward_recorded_without_points_reaches_the_teller() {
        let core = draining_core("http://127.0.0.1:9".into()).await;
        core.note_loyalty_refusal(
            "order-1",
            &serde_json::json!({ "id": "x", "loyalty_redemption_refused": "Ali has 2; those rewards cost 5" }),
        );
        core.note_loyalty_refusal("order-2", &serde_json::json!({ "id": "y" }));
        let notice = core.loyalty_refusal("order-1".into()).unwrap();
        assert!(notice.starts_with("Reward given without points"));
        assert!(notice.contains("has 2"));
        assert_eq!(core.loyalty_refusal("order-2".into()), None);
    }

    // ── Earning points: live when online, queued when not ──────────────────

    /// Every row in the outbox, whatever its state: "nothing was enqueued"
    /// means this is zero, not merely that nothing is pending.
    fn outbox_rows(core: &MadarCore) -> i64 {
        core.store
            .with_conn(|c| Ok(c.query_row("SELECT COUNT(*) FROM outbox", [], |r| r.get(0))?))
            .unwrap()
    }

    /// A stand-in whose `/loyalty/award` answers `status` + `body`; every other
    /// path hangs up (reads as offline).
    async fn award_stub(status: u16, body: &'static str) -> String {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            loop {
                let Ok((mut sock, _)) = listener.accept().await else {
                    return;
                };
                tokio::spawn(async move {
                    let mut buf = vec![0u8; 65536];
                    let n = sock.read(&mut buf).await.unwrap_or(0);
                    // Only the award is answered; sign-in and pulls hang up.
                    if !String::from_utf8_lossy(&buf[..n]).starts_with("POST /loyalty/award") {
                        return;
                    }
                    let resp = format!(
                        "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                });
            }
        });
        format!("http://{addr}")
    }

    const SALE: &str = "00000000-0000-0000-0000-0000000000d1";

    async fn press(core: &MadarCore) -> Result<loyalty::LoyaltyAwardOutcome, CoreError> {
        core.loyalty_award(
            Some(SALE.into()),
            None,
            madar_time::OffsetDateTime::now_utc().rfc3339(),
            Some("Mabcdefghijklmnopqrstuv".into()),
            None,
            None,
        )
        .await
    }

    /// The award ops in the outbox, oldest first.
    fn queued_awards(core: &MadarCore) -> Vec<store::OutboxItem> {
        core.store
            .list_active_of_types(&["award_loyalty_points"])
            .unwrap()
    }

    fn award_request(op: &store::OutboxItem) -> serde_json::Value {
        serde_json::from_str::<serde_json::Value>(&op.payload).unwrap()["request"].clone()
    }

    const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
    const MONA: &str = "00000000-0000-0000-0000-0000000000a1";

    fn seed_mona(core: &MadarCore) {
        let row = serde_json::json!({
            "id": MONA, "name": "Mona Adel", "phone": "+20 100 123 4567",
            "is_member": true, "loyalty_customer_id": MONA
        });
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('customer',?1,?2,5,?3)",
                    rusqlite::params![MONA, BRANCH, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
    }

    /// Offline, the press is QUEUED (owner, 2026-12-01): the till keeps the
    /// card that was scanned and the moment of the press, and says the points
    /// go on when it reconnects. It shows no balance, because it has none.
    #[tokio::test]
    async fn adding_points_offline_queues_the_press_with_the_scanned_card() {
        let core = signed_in_offline_core().await;
        let before = madar_time::OffsetDateTime::now_utc();
        let out = press(&core)
            .await
            .expect("an offline press is queued, not refused");
        assert!(out.queued);
        assert!(out.member.is_none(), "no balance is invented offline");
        assert_eq!(out.points_awarded, 0);
        assert!(!out.already_collected);
        assert_eq!(out.headline, i18n::tr("en", "loyalty.points_queued"));
        // This till has never seen that card: the hint alone, no name.
        assert_eq!(out.detail, i18n::tr("en", "loyalty.queued_hint"));

        let ops = queued_awards(&core);
        assert_eq!(ops.len(), 1, "one award op was enqueued");
        let req = award_request(&ops[0]);
        // The card is kept exactly as scanned; the server says whose it is.
        assert_eq!(req["token"], "Mabcdefghijklmnopqrstuv");
        assert_eq!(req["order_id"], SALE);
        assert_eq!(req["branch_id"], BRANCH);
        let pressed =
            madar_time::wire::parse_rfc3339(req["requested_at"].as_str().unwrap()).unwrap();
        assert!(
            (pressed.to_offset(madar_time::UtcOffset::UTC) - before)
                .whole_seconds()
                .abs()
                < 60,
            "stamped at the press"
        );
    }

    /// The session says online but the round trip fails (a 5xx, then a dead
    /// socket): that is the offline case arriving a moment late, so the press
    /// is queued rather than lost.
    #[tokio::test]
    async fn adding_points_when_the_call_fails_queues_the_press() {
        let core = draining_core(award_stub(503, r#"{"error":"down"}"#).await).await;
        core.set_online(true);
        let out = press(&core).await.expect("transient: queued");
        assert!(out.queued);
        assert_eq!(queued_awards(&core).len(), 1);

        let core = draining_core("http://127.0.0.1:9".into()).await;
        core.set_online(true);
        let out = press(&core).await.expect("offline: queued");
        assert!(out.queued);
        assert_eq!(queued_awards(&core).len(), 1);
    }

    /// A queued press names the customer when this till's own list knows them:
    /// the one already on the sale, or the one a typed phone belongs to. The
    /// request still goes out as it was asked; the name is for the teller.
    #[tokio::test]
    async fn a_queued_press_names_the_customer_the_till_knows() {
        let hint = i18n::tr("en", "loyalty.queued_hint");

        // The sale already names its customer.
        let core = signed_in_offline_core().await;
        seed_mona(&core);
        let out = core
            .loyalty_award(
                Some(SALE.into()),
                None,
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                None,
                None,
                Some(MONA.into()),
            )
            .await
            .unwrap();
        assert!(out.queued && out.member.is_none());
        assert_eq!(out.detail, format!("Mona Adel — {hint}"));
        assert_eq!(award_request(&queued_awards(&core)[0])["customer_id"], MONA);

        // A phone typed at the counter, in any spelling of the same number.
        let core = signed_in_offline_core().await;
        seed_mona(&core);
        let out = core
            .loyalty_award(
                Some(SALE.into()),
                None,
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                None,
                Some("01001234567".into()),
                None,
            )
            .await
            .unwrap();
        assert_eq!(out.detail, format!("Mona Adel — {hint}"));
        assert_eq!(
            award_request(&queued_awards(&core)[0])["phone"],
            "01001234567"
        );

        // A phone nobody here has: queued all the same, with no name.
        let core = signed_in_offline_core().await;
        seed_mona(&core);
        let out = core
            .loyalty_award(
                Some(SALE.into()),
                None,
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                None,
                Some("01111111111".into()),
                None,
            )
            .await
            .unwrap();
        assert_eq!(out.detail, hint);
        assert_eq!(queued_awards(&core).len(), 1);
    }

    /// Pressing again while the first press is still waiting queues nothing
    /// more: the sale earns once, and the stuck list would otherwise show the
    /// same sale twice.
    #[tokio::test]
    async fn a_second_offline_press_for_the_same_sale_queues_nothing_more() {
        let core = signed_in_offline_core().await;
        assert!(press(&core).await.unwrap().queued);
        assert!(press(&core).await.unwrap().queued);
        assert_eq!(queued_awards(&core).len(), 1);

        // Another sale is another press.
        core.loyalty_award(
            Some("00000000-0000-0000-0000-0000000000d2".into()),
            None,
            madar_time::OffsetDateTime::now_utc().rfc3339(),
            Some("Mabcdefghijklmnopqrstuv".into()),
            None,
            None,
        )
        .await
        .unwrap();
        assert_eq!(queued_awards(&core).len(), 2);
    }

    /// A wrong number corrected before the first press is sent: the points go
    /// to the person the till named last. Once the first is on its way it
    /// stands, and the till says whose it is.
    #[tokio::test]
    async fn a_corrected_press_takes_the_waiting_ones_place() {
        let core = signed_in_offline_core().await;
        seed_mona(&core);
        let press = |phone: &'static str| {
            core.loyalty_award(
                Some(SALE.into()),
                None,
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                None,
                Some(phone.into()),
                None,
            )
        };
        let phones = || -> Vec<serde_json::Value> {
            let ops = queued_awards(&core);
            ops.iter()
                .map(|o| award_request(o)["phone"].clone())
                .collect()
        };
        let mark = |status: &'static str| {
            core.store
                .with_conn(|c| Ok(c.execute("UPDATE outbox SET status=?1", [status])?))
                .unwrap()
        };
        press("01111111111").await.unwrap();
        let said = press("01001234567").await.unwrap().detail;
        assert!(said.starts_with("Mona Adel"), "{said}");
        assert_eq!(phones(), ["01001234567"]);

        mark("inflight");
        let said = press("01111111111").await.unwrap().detail;
        assert!(said.starts_with("Mona Adel"), "{said}");
        assert_eq!(phones(), ["01001234567"]);

        // Refused by the server: the correction is sent, not held as refused.
        mark("dead");
        press("01111111111").await.unwrap();
        assert_eq!(phones(), ["01111111111"]);
        assert_ne!(queued_awards(&core)[0].status, "dead");
    }

    /// A press for a sale that is itself still queued waits behind that sale:
    /// the award names the sale by its client key, which is the sale's own
    /// outbox id, so it can never reach the server first.
    #[tokio::test]
    async fn a_queued_press_waits_behind_its_queued_sale() {
        let core = signed_in_offline_core().await;
        const KEY: &str = "00000000-0000-0000-0000-0000000000e9";
        core.store
            .enqueue(&store::NewOutboxOp {
                id: KEY.into(),
                op_type: "create_order".into(),
                idempotency_key: KEY.into(),
                payload: "{}".into(),
                event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
                ..Default::default()
            })
            .unwrap();
        let sale_seq = core.store.live_seq_of(KEY).unwrap().unwrap();
        let out = core
            .loyalty_award(
                None,
                Some(KEY.into()),
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                Some("Mabcdefghijklmnopqrstuv".into()),
                None,
                None,
            )
            .await
            .unwrap();
        assert!(out.queued);
        let award = &queued_awards(&core)[0];
        assert_eq!(award.depends_on_seq, Some(sale_seq));
        assert_eq!(award_request(award)["order_key"], KEY);
    }

    /// The Done card asks for the points while the sale is still being sent: the
    /// server knows no such sale yet, so the press waits behind it instead of
    /// being refused in the member's face.
    #[tokio::test]
    async fn a_press_online_waits_for_a_sale_still_on_its_way() {
        let unknown = r#"{"error":"Not found: No such sale","code":"NOT_FOUND"}"#;
        let core = draining_core(award_stub(404, unknown).await).await;
        core.set_online(true);
        const KEY: &str = "00000000-0000-0000-0000-0000000000e9";
        let press = || {
            core.loyalty_award(
                None,
                Some(KEY.into()),
                madar_time::OffsetDateTime::now_utc().rfc3339(),
                Some("Mabcdefghijklmnopqrstuv".into()),
                None,
                None,
            )
        };
        // Not waiting here: the server's answer stands.
        assert!(press().await.is_err());
        core.store
            .enqueue(&store::NewOutboxOp {
                id: format!("{KEY}:settle"),
                op_type: "settle_open_ticket".into(),
                idempotency_key: format!("{KEY}:settle"),
                payload: "{}".into(),
                event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
                ..Default::default()
            })
            .unwrap();
        assert!(press().await.unwrap().queued);
    }

    /// A press outside the window is refused before anything is queued.
    #[tokio::test]
    async fn a_press_after_the_window_is_refused_and_queues_nothing() {
        let core = signed_in_offline_core().await;
        let old =
            (madar_time::OffsetDateTime::now_utc() - madar_time::Duration::hours(25)).rfc3339();
        let err = core
            .loyalty_award(
                Some(SALE.into()),
                None,
                old,
                Some("Mabcdefghijklmnopqrstuv".into()),
                None,
                None,
            )
            .await
            .unwrap_err();
        assert!(
            matches!(err, CoreError::Validation { ref field, .. } if field == "order"),
            "{err:?}"
        );
        assert_eq!(outbox_rows(&core), 0);
    }

    /// A server that sends a code is worded in the till's language; an older
    /// one that sends none is shown as it always was.
    #[tokio::test]
    async fn a_refused_press_is_worded_by_code_and_falls_back_without_one() {
        let voided = r#"{"error":"Conflict: That sale was voided — it earns no points","code":"LOYALTY_SALE_VOIDED"}"#;
        let core = draining_core(award_stub(409, voided).await).await;
        core.set_online(true);
        let err = press(&core).await.unwrap_err();
        assert!(
            matches!(&err, CoreError::Server { status: 409, code, detail }
                if code == "LOYALTY_SALE_VOIDED" && detail == "That sale was voided"),
            "{err:?}"
        );
        assert_eq!(outbox_rows(&core), 0);

        let old = r#"{"error":"Conflict: That sale was voided — it earns no points"}"#;
        let core = draining_core(award_stub(409, old).await).await;
        core.set_online(true);
        let err = press(&core).await.unwrap_err();
        assert!(
            matches!(&err, CoreError::Server { status: 409, detail, .. } if detail.contains("voided")),
            "{err:?}"
        );
    }

    fn legacy_award(core: &MadarCore) {
        let mut request = madar_api::models::AwardRequest::new(
            uuid::Uuid::parse_str("00000000-0000-0000-0000-000000000001").unwrap(),
        );
        request.order_id = Some(Some(uuid::Uuid::parse_str(SALE).unwrap()));
        request.token = Some(Some("Mabcdefghijklmnopqrstuv".into()));
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "loyalty_award:legacy".into(),
                op_type: "award_loyalty_points".into(),
                idempotency_key: "loyalty_award:legacy".into(),
                payload: serde_json::to_string(&loyalty::AwardCommand { request }).unwrap(),
                event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
                user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
                ..Default::default()
            })
            .unwrap();
    }

    fn dead_reasons(core: &MadarCore) -> Vec<String> {
        core.store
            .with_conn(|c| {
                let mut st = c.prepare("SELECT last_error FROM outbox WHERE status='dead'")?;
                let rows = st.query_map([], |r| r.get::<_, String>(0))?;
                Ok(rows.collect::<Result<Vec<_>, _>>()?)
            })
            .unwrap()
    }

    /// An award an earlier build queued, refused with a 409, is a stuck row
    /// with the real reason. It used to be ACKED (`Idem::Yes`), silently
    /// dropping points refused for a voided sale or a switched-off programme.
    #[tokio::test]
    async fn a_legacy_queued_award_refused_with_409_is_stuck_with_the_reason() {
        for (code, key) in loyalty::AWARD_REFUSAL_CODES.iter().filter(|(c, _)| {
            *c != "LOYALTY_SALE_NOT_ON_SERVER"
                && *c != "LOYALTY_CARD_NOT_MEMBER"
                && *c != "LOYALTY_SALE_OTHER_SHOP"
        }) {
            let body: &'static str = Box::leak(
                format!(r#"{{"error":"Conflict: whatever","code":"{code}"}}"#).into_boxed_str(),
            );
            let (base, hits) = replay_stub(409, body).await;
            let core = draining_core(base).await;
            legacy_award(&core);
            core.drain_outbox().await.unwrap();
            assert_eq!(hits.load(std::sync::atomic::Ordering::SeqCst), 1, "{code}");
            assert_eq!(
                core.store.dead_count().unwrap(),
                1,
                "{code}: refused, not acked"
            );
            assert_eq!(dead_reasons(&core), vec![i18n::tr("en", key)], "{code}");
            assert!(core.store.pending().unwrap().is_empty(), "{code}");
        }
        // A server too old to send a code: still stuck, never acked.
        let (base, _) = replay_stub(
            409,
            r#"{"error":"Conflict: That sale was voided — it earns no points"}"#,
        )
        .await;
        let core = draining_core(base).await;
        legacy_award(&core);
        core.drain_outbox().await.unwrap();
        assert_eq!(core.store.dead_count().unwrap(), 1);
        assert_eq!(
            dead_reasons(&core),
            vec!["That sale was voided — it earns no points".to_string()]
        );
        // The 404 "not on the server yet" is stuck with its words too, as before.
        let (base, _) = replay_stub(404, r#"{"error":"Not found: That sale is not on the server yet","code":"LOYALTY_SALE_NOT_ON_SERVER"}"#).await;
        let core = draining_core(base).await;
        legacy_award(&core);
        core.drain_outbox().await.unwrap();
        assert_eq!(
            dead_reasons(&core),
            vec![i18n::tr("en", "sync.err_loyalty_sale_not_on_server")]
        );
    }

    /// A duplicate award is a 200 `already_awarded`, so a 200 is the only ack.
    #[tokio::test]
    async fn a_legacy_queued_award_is_acked_only_by_a_success() {
        let (base, _) = replay_stub(200, r#"{"already_awarded":true}"#).await;
        let core = draining_core(base).await;
        legacy_award(&core);
        core.drain_outbox().await.unwrap();
        assert_eq!(core.store.dead_count().unwrap(), 0);
        assert!(core.store.pending().unwrap().is_empty());
    }

    /// One queued op of every kind `/sync/replay` answers, as the outbox row
    /// an earlier build (or this one) left: `(op_type, payload)`.
    fn replay_409_ops() -> Vec<(&'static str, serde_json::Value)> {
        use serde_json::json;
        let u = |n: u8| format!("00000000-0000-0000-0000-0000000000{n:02x}");
        vec![
            (
                "close_till",
                json!({ "till_id": u(1), "request": { "closing_cash_declared": 0 } }),
            ),
            (
                "cash_movement",
                json!({ "till_id": u(1), "request": { "amount": -500, "note": "milk", "client_ref": u(2) } }),
            ),
            (
                "refund_order",
                json!({ "request": { "amount": 100, "method": "cash", "order_id": u(3), "reason": "quality_issue", "client_ref": u(4) } }),
            ),
            (
                "void_order",
                json!({ "order_id": u(3), "request": { "reason": "wrong_order" } }),
            ),
            (
                "spot_report_view",
                json!({ "till_id": u(1), "request": { "id": u(5) } }),
            ),
            (
                "create_customer",
                json!({ "id": u(6), "name": "Mona", "phone": "01000000001" }),
            ),
            (
                "attach_customer",
                json!({ "order_id": u(3), "customer_id": u(6) }),
            ),
            (
                "record_staff_drink",
                json!({ "request": { "id": u(7), "note": "tea" } }),
            ),
            (
                "open_ticket",
                json!({ "ticket_id": u(8), "request": { "branch_id": u(9), "idempotency_key": u(8), "items": [{ "quantity": 1 }] } }),
            ),
            ("void_ticket", json!({ "ticket_id": u(8), "request": {} })),
            (
                "void_ticket_line",
                json!({ "ticket_id": u(8), "item_id": u(10), "request": {} }),
            ),
            ("bump_kitchen", json!({ "item_id": u(11) })),
            ("unbump_kitchen", json!({ "item_id": u(11) })),
            (
                "create_table_transfer",
                json!({ "transfer_id": u(12), "request": { "id": u(12) } }),
            ),
            (
                "cancel_table_transfer",
                json!({ "transfer_id": u(12), "request": {} }),
            ),
            (
                "fulfill_table_transfer",
                json!({ "transfer_id": u(12), "request": { "table_id": u(13) } }),
            ),
            ("clear_table", json!({ "table_id": u(13), "request": {} })),
            ("hold_table", json!({ "table_id": u(13), "request": {} })),
            ("release_table", json!({ "table_id": u(13), "request": {} })),
            (
                "set_table_stay",
                json!({ "table_id": u(13), "request": { "id": u(15), "set_at": "2026-09-24T09:00:00Z", "end_at": null } }),
            ),
            (
                "seat_booking",
                json!({ "booking_id": u(14), "request": {} }),
            ),
            (
                "booking_arrived",
                json!({ "booking_id": u(14), "request": { "arrived_at": "2026-09-24T09:00:00Z" } }),
            ),
            (
                "unseat_booking",
                json!({ "booking_id": u(14), "request": {} }),
            ),
            ("no_show_booking", json!({ "booking_id": u(14) })),
        ]
    }

    /// The refusal the server codes for each op, where it has one.
    fn replay_409_refusal(op: &str) -> Option<&'static str> {
        Some(match op {
            "cash_movement" => "CASH_ALREADY_CORRECTED",
            "refund_order" => "ORDER_FULLY_REFUNDED",
            "void_order" => "ORDER_REFUNDED",
            "open_ticket" => "BOOKING_NOT_ACTIVE",
            "void_ticket" | "void_ticket_line" => "TICKET_SETTLED",
            "create_table_transfer" => "TRANSFER_EXISTS",
            "cancel_table_transfer" => "TRANSFER_FULFILLED",
            "fulfill_table_transfer" => "TRANSFER_CANCELLED",
            "clear_table" => "TABLE_OCCUPIED",
            "hold_table" => "TABLE_HELD",
            "seat_booking" | "booking_arrived" => "BOOKING_NOT_ACTIVE",
            "no_show_booking" => "BOOKING_SEATED",
            _ => return None,
        })
    }

    /// The codes that are the "already applied" answer for an op, by its
    /// outbox name.
    fn replay_409_acks(op: &str) -> &'static [&'static str] {
        conflict_acks(match op {
            "open_ticket" => "fire_open_ticket",
            other => other,
        })
    }

    fn queue_raw(core: &MadarCore, op_type: &str, payload: &serde_json::Value) {
        core.store
            .enqueue(&store::NewOutboxOp {
                id: format!("{op_type}:409"),
                op_type: op_type.into(),
                idempotency_key: format!("{op_type}:409"),
                payload: payload.to_string(),
                event_at: madar_time::OffsetDateTime::now_utc().rfc3339(),
                user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
                ..Default::default()
            })
            .unwrap();
    }

    /// Drain one queued op against a server that answers it with `status`
    /// and `body`; true when it was acked (gone, nothing stuck).
    async fn drained_409(
        op_type: &str,
        payload: &serde_json::Value,
        body: String,
    ) -> (bool, Vec<String>) {
        let body: &'static str = Box::leak(body.into_boxed_str());
        let (base, hits) = replay_stub(409, body).await;
        let core = draining_core(base).await;
        queue_raw(&core, op_type, payload);
        core.drain_outbox().await.unwrap();
        assert_eq!(
            hits.load(std::sync::atomic::Ordering::SeqCst),
            1,
            "{op_type} was sent"
        );
        let dead = dead_reasons(&core);
        let acked = dead.is_empty() && core.store.pending().unwrap().is_empty();
        (acked, dead)
    }

    /// A 409 used to ack every op marked idempotent, so a refund of a sale
    /// refunded elsewhere, a fire under a booking the sweep had rolled to
    /// no-show, a hold on a table another till held… vanished as if applied.
    /// Op by op now: the server's "already applied" code acks, a coded refusal
    /// is a stuck row with its reason, and an uncoded 409 (an older server)
    /// is stuck too — when unsure, never ack. The same rules hold for a row
    /// queued before this build: they are read at send time, from the op.
    #[tokio::test]
    async fn a_409_acks_only_when_the_server_says_the_op_is_already_there() {
        for (op, payload) in replay_409_ops() {
            // Uncoded: an older server, or a refusal nobody coded.
            let (acked, dead) = drained_409(
                op,
                &payload,
                r#"{"error":"Conflict: something went the other way"}"#.into(),
            )
            .await;
            assert!(!acked, "{op}: an uncoded 409 is stuck, never acked");
            assert_eq!(
                dead,
                vec!["something went the other way".to_string()],
                "{op}"
            );

            // A code that is not this op's "already applied" never acks.
            let (acked, _) = drained_409(
                op,
                &payload,
                r#"{"error":"Conflict: x","code":"SOMETHING_NEW"}"#.into(),
            )
            .await;
            assert!(!acked, "{op}: an unknown code is stuck");

            if let Some(code) = replay_409_refusal(op) {
                let (acked, dead) = drained_409(
                    op,
                    &payload,
                    format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#),
                )
                .await;
                assert!(!acked, "{op}: {code} is a refusal");
                assert_eq!(dead.len(), 1, "{op}: one stuck row");
                assert!(
                    !dead[0].starts_with("sync.") && dead[0] != "x",
                    "{op} {code}: worded, got {}",
                    dead[0]
                );
                assert_eq!(
                    dead[0],
                    outbox_words::refusal(
                        "en",
                        op,
                        409,
                        &format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#)
                    )
                );
            }

            let acks = replay_409_acks(op);
            for code in acks {
                let (acked, dead) = drained_409(
                    op,
                    &payload,
                    format!(r#"{{"error":"Conflict: x","code":"{code}"}}"#),
                )
                .await;
                assert!(
                    acked,
                    "{op}: {code} means the op is already on the server: {dead:?}"
                );
            }
            // Nobody else's "already applied" answer acks an op that has none.
            if !acks.contains(&conflict_code::REPLAY_ALREADY_APPLIED) {
                let (acked, _) = drained_409(
                    op,
                    &payload,
                    r#"{"error":"Database error: duplicate key","code":"REPLAY_ALREADY_APPLIED"}"#
                        .into(),
                )
                .await;
                assert!(
                    !acked,
                    "{op}: REPLAY_ALREADY_APPLIED is not this op's answer"
                );
            }
        }
    }

    /// The ops that have an "already applied" 409 at all, so a change to the
    /// table above is a decision, not an accident.
    #[test]
    fn only_three_ops_have_an_already_applied_409() {
        let with: Vec<&str> = replay_409_ops()
            .into_iter()
            .map(|(op, _)| op)
            .filter(|op| !replay_409_acks(op).is_empty())
            .collect();
        assert_eq!(
            with,
            vec!["open_ticket", "void_ticket_line", "create_table_transfer"]
        );
    }

    /// A LAN peer's backup of an op reads its 409 by the op it carries: it may
    /// be the only copy left when its originator never comes back.
    #[tokio::test]
    async fn a_mirrored_op_reads_its_409_by_the_op_it_carries() {
        use serde_json::json;
        let teller = "00000000-0000-0000-0000-0000000000bb";
        let refund =
            json!({ "op": "refund_order", "teller_id": teller, "request": { "order_id": "o" } });
        let fire = json!({ "op": "fire_open_ticket", "teller_id": teller, "request": { "idempotency_key": "k" } });
        let sale = json!({ "op": "create_order", "teller_id": teller, "request": { "idempotency_key": "s" } });
        let void =
            json!({ "op": "void_order", "teller_id": teller, "order_id": "o", "request": {} });
        let cases = [
            (
                &refund,
                r#"{"error":"Conflict: x","code":"ORDER_FULLY_REFUNDED"}"#,
                false,
            ),
            (&refund, r#"{"error":"Conflict: x"}"#, false),
            (
                &fire,
                r#"{"error":"Conflict: Booking is no_show","code":"BOOKING_NOT_ACTIVE"}"#,
                false,
            ),
            (
                &fire,
                r#"{"error":"Database error: dup","code":"REPLAY_ALREADY_APPLIED"}"#,
                true,
            ),
            (
                &sale,
                r#"{"error":"Conflict: x","code":"REPLAY_ALREADY_APPLIED"}"#,
                false,
            ),
            (&void, r#"{"error":"Conflict: x"}"#, false),
        ];
        for (env, body, want_ack) in cases {
            let (acked, dead) = drained_409("lan_mirror", env, body.into()).await;
            assert_eq!(acked, want_ack, "{} {body}: {dead:?}", env["op"]);
        }
    }

    /// The server said no to a move somebody asked for: they are told, with
    /// the server's reason, and no silent stuck row is left behind.
    #[tokio::test]
    async fn a_refused_move_is_an_error_not_a_dead_letter() {
        let (base, hits) = replay_stub(
            409,
            r#"{"error":"Table has not been cleared since the last party","code":"TABLE_DIRTY"}"#,
        )
        .await;
        let core = draining_core(base).await;
        seed_party_on_a(&core, "free");
        ring(&core, TA, "latte", 2);

        let err = core.swap_tables(TA.into(), TB.into()).await.unwrap_err();
        // TABLE_DIRTY has the core's own words now, in both languages.
        assert!(
            format!("{err:?}").contains(&i18n::tr("en", "sync.err_table_dirty")),
            "the server's reason reaches the person: {err:?}"
        );
        assert_eq!(
            hits.load(std::sync::atomic::Ordering::SeqCst),
            1,
            "drained at once"
        );
        assert_eq!(core.store.dead_count().unwrap(), 0, "no stuck row");
        assert_eq!(table(&core, TA).status, "seated", "the party never left A");
        assert_eq!(table(&core, TB).status, "free", "nor landed on B");
        assert_eq!(waiting(&core, TA), vec![("latte".to_string(), 2)]);
        assert_eq!(waiting(&core, TB), vec![]);
        let bills = core.bill_source();
        assert_eq!(
            bills[0]
                .table_id
                .flatten()
                .map(|u| u.to_string())
                .as_deref(),
            Some(TA),
            "the bill stays on A"
        );
    }

    /// A refused move takes back its own change only: an order parked while the
    /// answer was on its way stays parked.
    #[test]
    fn a_refused_move_keeps_what_was_parked_meanwhile() {
        let store = store::Store::open("").unwrap();
        let held = |id: &str, table: Option<&str>| {
            serde_json::json!({ "id": id, "branch_id": "b", "status": "held", "name": id,
                "table_id": table, "table_label": table.map(|_| "A") })
        };
        let put = |k: &str, v: serde_json::Value| store.kv_put(k, &v.to_string()).unwrap();
        put(
            held::K_FLOOR_TABLES,
            serde_json::json!([
                { "id": TA, "label": "A", "status": "seated", "party_size": 3 },
                { "id": TB, "label": "B", "status": "free" }
            ]),
        );
        put(
            held::K_HELD_MIRROR,
            serde_json::json!([held("party", Some(TA))]),
        );
        let before = (
            held::load_tables(&store).unwrap(),
            held::load_held(&store).unwrap(),
        );
        held::swap_local(&store, TA, TB, "2026-09-13T18:10:00+00:00").unwrap();
        let mut now = held::load_held(&store).unwrap();
        assert_eq!(now[0].table_id.as_deref(), Some(TB), "moved at once");
        now.push(serde_json::from_value(held("meanwhile", None)).unwrap());
        put(held::K_HELD_MIRROR, serde_json::to_value(&now).unwrap());

        held::unswap_local(&store, &before.0, &before.1, TA, TB).unwrap();
        let at: Vec<_> = held::load_held(&store)
            .unwrap()
            .into_iter()
            .map(|h| (h.id, h.table_id, h.table_label))
            .collect();
        assert_eq!(
            at,
            vec![
                ("party".into(), Some(TA.into()), Some("A".into())),
                ("meanwhile".into(), None, None),
            ]
        );
        assert_eq!(
            held::load_tables(&store).unwrap()[0].status,
            "seated",
            "the party is back on A"
        );
    }

    /// Clearing a table, seating a party and seating a booking reach the
    /// server NOW, not at the next heartbeat — and a seat carries its covers.
    #[tokio::test]
    async fn floor_ops_drain_immediately_and_a_seat_carries_its_covers() {
        let (base, hits) = replay_stub(200, r#"{"ok":true}"#).await;
        let core = draining_core(base).await;
        seed_party_on_a(&core, "dirty");
        let seen = || hits.load(std::sync::atomic::Ordering::SeqCst);

        core.clear_table(TB.into()).await.unwrap();
        let _ = core.drain_outbox().await; // the send runs in the background
        assert_eq!(seen(), 1, "the clear was sent");
        assert_eq!(core.store.pending_count().unwrap(), 0);

        core.seat_table(TB.into(), Some(5)).await.unwrap();
        let _ = core.drain_outbox().await; // the send runs in the background
        assert_eq!(seen(), 2, "the seat was sent");
        assert_eq!(
            table(&core, TB).covers,
            Some(5),
            "covers kept on the device"
        );
        let sent = core.store.list_active_of_types(&["hold_table"]).unwrap();
        assert!(sent.is_empty(), "acked, not waiting");

        // They are the party already sitting at A.
        core.seat_booking_at(
            "00000000-0000-0000-0000-0000000000d1".into(),
            vec![TA.into()],
            true,
            false,
        )
        .await
        .unwrap();
        let _ = core.drain_outbox().await; // the send runs in the background
        assert_eq!(seen(), 3, "the booking seat was sent");

        let (base, hits) = replay_stub(200, r#"{"ok":true}"#).await;
        let core = draining_core(base).await;
        seed_party_on_a(&core, "free");
        core.swap_tables(TA.into(), TB.into()).await.unwrap();
        assert_eq!(
            hits.load(std::sync::atomic::Ordering::SeqCst),
            1,
            "the move was sent"
        );
        assert_eq!(core.store.pending_count().unwrap(), 0);
    }

    /// The covers a seat queues ride on the hold op the server records.
    #[tokio::test]
    async fn an_offline_seat_queues_its_covers_as_party_size() {
        let core = signed_in_offline_core().await;
        seed_two_tables(&core);
        core.seat_table("t1".into(), Some(4)).await.unwrap();
        let op = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|i| i.op_type == "hold_table")
            .unwrap();
        assert!(op.payload.contains("\"party_size\":4"), "{}", op.payload);
        assert_eq!(table(&core, "t1").covers, Some(4));
    }

    /// Tills upgrading from v0.2.0 arrive carrying dead rows from the old ops.
    /// Boot clears exactly those, and nothing else — a dead row of another kind
    /// is a real failure someone may still need to see.
    #[test]
    fn boot_sweeps_the_old_dead_held_ops_and_spares_every_other_kind() {
        let store = store::Store::open("").unwrap();
        let mut seq = 0i64;
        let mut queue = |op_type: &str| {
            seq += 1;
            store
                .enqueue(&store::NewOutboxOp {
                    id: format!("{op_type}-{seq}"),
                    op_type: op_type.into(),
                    idempotency_key: format!("{op_type}-{seq}"),
                    payload: "{}".into(),
                    event_at: "2026-09-07T10:00:00Z".into(),
                    depends_on_seq: None,
                    user_id: None,
                    clock_offset_ms: None,
                    till_id: None,
                    ..Default::default()
                })
                .unwrap();
        };
        for op in [
            "park_held_order",
            "claim_held_order",
            "release_held_order",
            "discard_held_order",
            "complete_held_order",
            "create_order",
            "clear_table",
        ] {
            queue(op);
        }
        for item in store.pending().unwrap() {
            store.mark_dead(item.seq, "stale").unwrap();
        }
        assert_eq!(store.dead_count().unwrap(), 7);

        let swept = store.purge_dead_held_ops().unwrap();
        assert_eq!(swept, 5, "the five held-order ops go");
        // A dead order and a dead clear are real failures — they stay.
        assert_eq!(store.dead_count().unwrap(), 2);
        // And running it again is a no-op, so it is safe on every boot.
        assert_eq!(store.purge_dead_held_ops().unwrap(), 0);
    }

    /// The org's tax policy has to reach the price the customer is shown.
    ///
    /// Every hop already looked right on its own — the backend resolves the
    /// BRANCH's policy at login and at `/auth/me`, the snapshot carries all
    /// four fields, the offline bundle round-trips them, and the engine has its
    /// own inclusive/exclusive tests. What nothing covered was the whole chain:
    /// a shop that turns "menu prices include tax" on, and a till that then
    /// prices as though it had not.
    #[tokio::test]
    async fn the_shops_tax_policy_reaches_the_price_on_screen() {
        let line = serde_json::json!({
            "lines": [{
                "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                "name": "Latte", "unit_price_minor": 10000, "qty": 1,
                "addons": [], "optionals": []
            }]
        });

        // EXCLUSIVE: 100.00 on the menu, tax added on top.
        let core = signed_in_offline_core().await;
        cart::set_cart_payload(&core.store, None, &line).unwrap();
        let out = core.cart_totals(None).unwrap();
        assert_eq!(out.subtotal_minor, 10000);
        assert_eq!(out.tax_minor, 1400, "14% added on top");
        assert_eq!(out.total_minor, 11400);

        // INCLUSIVE, and a taxed service charge: the same shop, two switches.
        let core = signed_in_offline_core_with(
            r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP",
                "tax_rate":0.14,"tax_inclusive":true,
                "service_charge_rate":0.12,"service_charge_taxable":true}"#,
        )
        .await;
        cart::set_cart_payload(&core.store, None, &line).unwrap();
        let out = core.cart_totals(None).unwrap();
        assert_eq!(out.subtotal_minor, 10000);
        // A counter cart is a takeaway: the service charge is dine-in only, so
        // the branch's 12% does not reach it — the server prices it at zero
        // and used to refuse the till's figure with the charge on.
        assert_eq!(
            out.service_charge_minor, 0,
            "no service charge on a counter sale"
        );
        // Inclusive: the 100.00 the customer pays already contains the tax.
        assert_eq!(out.total_minor, 10000, "the menu price is what they pay");
        assert_eq!(
            out.tax_minor, 1228,
            "tax is carved OUT of the gross, not added"
        );
        let with_rewards = core.cart_totals_with_rewards(None, vec![]).unwrap();
        assert_eq!(
            (with_rewards.service_charge_minor, with_rewards.total_minor),
            (0, 10000),
            "the rewards path prices the same counter sale"
        );
    }

    async fn signed_in_offline_core() -> Arc<MadarCore> {
        signed_in_offline_core_with(
            r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#,
        )
        .await
    }

    async fn signed_in_offline_core_with(org_config: &str) -> Arc<MadarCore> {
        signed_in_offline_core_at("http://127.0.0.1:1".into(), org_config).await
    }

    async fn signed_in_offline_core_at(base_url: String, org_config: &str) -> Arc<MadarCore> {
        let core = signed_in_offline_core_unbound(base_url, org_config).await;
        core.set_device_branch("00000000-0000-0000-0000-000000000001".into(), None)
            .unwrap();
        core
    }

    async fn signed_in_offline_core_unbound(base_url: String, org_config: &str) -> Arc<MadarCore> {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};
        let core = MadarCore::new(MadarConfig {
            base_url,
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        core.store
            .kv_put(
                session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [{ "user_id": "00000000-0000-0000-0000-0000000000bb",
                        "name": "Sara", "role": "teller", "is_active": true, "offline_pin_hash": phc }]
                })
                .to_string(),
            )
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, org_config)
            .unwrap();
        core.sign_in(session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .unwrap();
        core
    }

    /// End-to-end offline: open a shift, sell nothing, then close it. The shift
    /// flips to closed locally (route → open-shift) and the close command queues
    /// behind the open (FIFO); the cart is dropped.
    #[tokio::test]
    async fn closing_a_shift_offline_routes_back_to_open_shift() {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        core.store
            .kv_put(
                session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [{ "user_id": "00000000-0000-0000-0000-0000000000bb",
                        "name": "Sara", "role": "teller", "is_active": true, "offline_pin_hash": phc }]
                })
                .to_string(),
            )
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();
        // The device is bound to its branch in the CORE store; sign-in + app_route
        // both read it from there now (no host-passed branch).
        core.set_device_branch("00000000-0000-0000-0000-000000000001".into(), None)
            .unwrap();
        core.sign_in(session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .unwrap();

        core.open_till(50000, None).await.unwrap();
        core.cart_add(None, "item-1".into(), "Latte".into(), 1000)
            .unwrap();
        assert_eq!(core.app_route(), AppRoute::Order);

        core.close_till(48000, Some("short by 20".into()), vec![])
            .await
            .unwrap();
        // Routed back to open-shift, cart dropped, and both commands queued.
        assert_eq!(core.app_route(), AppRoute::OpenTill);
        assert!(core.cart_lines(None).unwrap().is_empty());
        assert_eq!(core.pending_outbox_count().unwrap(), 2); // open + close
        assert!(core
            .store
            .list_active()
            .unwrap()
            .iter()
            .any(|i| i.op_type == "close_till"));
    }

    /// Firing a table's round spends THAT table's cart only: the table starts
    /// fresh and the counter's unfired takeaway cart survives the visit.
    #[tokio::test]
    async fn firing_a_table_clears_only_that_tables_cart() {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        core.store
            .kv_put(
                session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [{ "user_id": "00000000-0000-0000-0000-0000000000bb",
                        "name": "Sara", "role": "teller", "is_active": true, "offline_pin_hash": phc }]
                })
                .to_string(),
            )
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();
        // The device is bound to its branch in the CORE store; sign-in + app_route
        // both read it from there now (no host-passed branch).
        core.set_device_branch("00000000-0000-0000-0000-000000000001".into(), None)
            .unwrap();
        core.sign_in(session::LoginRequest {
            mode: session::LoginMode::Pin,
            name: Some("Sara".into()),
            pin: Some("1234".into()),
            branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
            email: None,
            password: None,
            org_id: None,
        })
        .await
        .unwrap();

        core.cart_add(None, "c".into(), "Cookie".into(), 300)
            .unwrap();
        let t1 = "00000000-0000-0000-0000-0000000000c1".to_string();
        let t2c = "00000000-0000-0000-0000-0000000000c3".to_string();
        core.cart_add(Some(t1.clone()), "a".into(), "Latte".into(), 5000)
            .unwrap();
        core.cart_add(Some(t2c.clone()), "b".into(), "Mocha".into(), 4000)
            .unwrap();
        core.fire_ticket(Some(t1.clone()), None, None, None, None, None)
            .await
            .unwrap();
        assert!(core.cart_lines(Some(t1.clone())).unwrap().is_empty());
        assert_eq!(core.cart_lines(Some(t2c.clone())).unwrap().len(), 1);
        let takeaway = core.cart_lines(None).unwrap();
        assert_eq!(takeaway.len(), 1);
        assert_eq!(takeaway[0].name, "Cookie");
        assert_eq!(core.cart_table_contexts().unwrap(), vec![t2c.clone()]);
        // Seating carries WHEN the party sat down on its hold op, so another
        // device reads the seating time rather than its own pull time.
        let t2 = "00000000-0000-0000-0000-0000000000c2".to_string();
        core.seat_table(t2.clone(), None).await.unwrap();
        let hold = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|o| o.op_type == "hold_table" && o.payload.contains(&t2))
            .expect("a hold_table op for the seated table");
        let payload: serde_json::Value = serde_json::from_str(&hold.payload).unwrap();
        assert!(payload["request"]["seated_at"].as_str().is_some());
    }

    // ── tills rework: lifecycle over the real FFI paths ───────────────────────

    /// A backend stand-in that ACKs every `/sync/replay` with `{"id":...}` and
    /// records each posted body; every other path hangs up (offline).
    async fn capture_stub() -> (String, Arc<std::sync::Mutex<Vec<serde_json::Value>>>) {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let bodies = Arc::new(std::sync::Mutex::new(Vec::new()));
        let sink = bodies.clone();
        tokio::spawn(async move {
            loop {
                let Ok((mut sock, _)) = listener.accept().await else {
                    return;
                };
                let sink = sink.clone();
                tokio::spawn(async move {
                    let mut buf = Vec::new();
                    let mut chunk = vec![0u8; 65536];
                    loop {
                        let n = sock.read(&mut chunk).await.unwrap_or(0);
                        if n == 0 {
                            break;
                        }
                        buf.extend_from_slice(&chunk[..n]);
                        let text = String::from_utf8_lossy(&buf).to_string();
                        if let Some(h) = text.find("\r\n\r\n") {
                            let len = text[..h]
                                .lines()
                                .find_map(|l| {
                                    l.to_ascii_lowercase()
                                        .strip_prefix("content-length:")
                                        .map(|v| v.trim().parse::<usize>().unwrap_or(0))
                                })
                                .unwrap_or(0);
                            if buf.len() >= h + 4 + len {
                                break;
                            }
                        }
                    }
                    let text = String::from_utf8_lossy(&buf).to_string();
                    if !text.starts_with("POST /sync/replay") {
                        return;
                    }
                    if let Some(h) = text.find("\r\n\r\n") {
                        if let Ok(v) = serde_json::from_str::<serde_json::Value>(&text[h + 4..]) {
                            sink.lock().unwrap().push(v);
                        }
                    }
                    let body = format!(r#"{{"id":"{}"}}"#, uuid::Uuid::new_v4());
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                        body.len()
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                });
            }
        });
        (format!("http://{addr}"), bodies)
    }

    /// OLD QUEUE REPLAY TRANSLATION: rows queued by v0.6 (`open_shift`, payloads
    /// naming `shift_id`) replay under the new names with this device's id.
    #[tokio::test]
    async fn drain_translates_open_shift_to_open_till() {
        let (base, bodies) = capture_stub().await;
        let core = draining_core(base).await;
        let sid = "00000000-0000-0000-0000-00000000c0de";
        let teller = "00000000-0000-0000-0000-0000000000bb";
        core.store
            .enqueue(&store::NewOutboxOp {
                id: sid.into(),
                op_type: "open_shift".into(),
                idempotency_key: sid.into(),
                payload: format!(
                    r#"{{"branch_id":"00000000-0000-0000-0000-000000000001","request":{{"id":"{sid}","opening_cash":500,"till_id":"00000000-0000-0000-0000-0000000000ee","opened_at":"2026-09-13T09:00:00+00:00"}}}}"#
                ),
                event_at: "2026-09-13T09:00:00+00:00".into(),
                user_id: Some(teller.into()),
                till_id: Some(sid.into()),
                ..Default::default()
            })
            .unwrap();
        core.store
            .enqueue(&store::NewOutboxOp {
                id: format!("{sid}:close"),
                op_type: "close_shift".into(),
                idempotency_key: format!("{sid}:close"),
                payload: format!(
                    r#"{{"shift_id":"{sid}","request":{{"closing_cash_declared":480}}}}"#
                ),
                event_at: "2026-09-13T18:00:00+00:00".into(),
                user_id: Some(teller.into()),
                till_id: Some(sid.into()),
                ..Default::default()
            })
            .unwrap();
        core.drain_outbox().await.unwrap();
        let sent = bodies.lock().unwrap().clone();
        let open = sent
            .iter()
            .find(|b| b["op"] == "open_till")
            .expect("open sent as open_till");
        assert_eq!(open["verification"], "unverified");
        assert_eq!(open["device_id"], core.lan_device_id());
        assert_eq!(open["request"]["id"], sid);
        let close = sent
            .iter()
            .find(|b| b["op"] == "close_till")
            .expect("close sent as close_till");
        assert_eq!(close["till_id"], sid);
        assert!(close["request"]["reconciliation"]
            .as_array()
            .unwrap()
            .is_empty());
        assert!(sent
            .iter()
            .all(|b| b["op"] != "open_shift" && b["op"] != "close_shift"));
        assert_eq!(core.pending_outbox_count().unwrap(), 0);
    }

    #[tokio::test]
    async fn drain_translates_shift_id_payloads() {
        let (base, bodies) = capture_stub().await;
        let core = draining_core(base).await;
        let sid = "00000000-0000-0000-0000-00000000c0de";
        let teller = "00000000-0000-0000-0000-0000000000bb";
        let mut req = madar_api::models::CreateOrderRequest::new(
            uuid::Uuid::parse_str("00000000-0000-0000-0000-000000000001").unwrap(),
            vec![],
            "Cash".into(),
            uuid::Uuid::parse_str(sid).unwrap(),
        );
        req.idempotency_key = Some(Some(uuid::Uuid::new_v4()));
        // A pre-rework payload: no device stamp, `shift_id` inside the request.
        let mut request = serde_json::to_value(&req).unwrap();
        let till = request.as_object_mut().unwrap().remove("till_id").unwrap();
        request
            .as_object_mut()
            .unwrap()
            .insert("shift_id".into(), till);
        let legacy = serde_json::json!({ "request": request }).to_string();
        assert!(legacy.contains("shift_id"));
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "legacy-order".into(),
                op_type: "create_order".into(),
                idempotency_key: "legacy-order".into(),
                payload: legacy,
                event_at: "2026-09-13T10:00:00+00:00".into(),
                user_id: Some(teller.into()),
                till_id: Some(sid.into()),
                ..Default::default()
            })
            .unwrap();
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "legacy-cash".into(),
                op_type: "cash_movement".into(),
                idempotency_key: "legacy-cash".into(),
                payload: format!(
                    r#"{{"shift_id":"{sid}","request":{{"amount":100,"note":"float"}}}}"#
                ),
                event_at: "2026-09-13T10:00:00+00:00".into(),
                user_id: Some(teller.into()),
                till_id: Some(sid.into()),
                ..Default::default()
            })
            .unwrap();
        core.drain_outbox().await.unwrap();
        let sent = bodies.lock().unwrap().clone();
        let order = sent.iter().find(|b| b["op"] == "create_order").unwrap();
        assert_eq!(order["request"]["till_id"], sid);
        assert!(
            order["request"].get("shift_id").is_none(),
            "never both names"
        );
        assert!(
            order["request"].get("device_code").is_none(),
            "legacy order keeps server numbering"
        );
        let cash = sent.iter().find(|b| b["op"] == "cash_movement").unwrap();
        assert_eq!(cash["till_id"], sid);
        assert!(cash.get("shift_id").is_none());
    }

    /// Decision 10: a method outside branch ∩ person ∩ device is refused before
    /// the sale is queued (replay never re-checks), with the one refusal the
    /// host words as "not available on this till".
    #[tokio::test]
    async fn restricted_payment_method_is_refused_before_queueing() {
        let core = signed_in_offline_core().await;
        let branch = core.current_session().unwrap().branch_id.unwrap();
        let (cash, card) = (
            "00000000-0000-0000-0000-00000000c001",
            "00000000-0000-0000-0000-00000000c002",
        );
        core.store
            .kv_put(
                menu::K_PAYMENT_METHODS,
                &serde_json::json!([
                    {"id": cash, "name": "Cash", "is_cash": true, "is_active": true},
                    {"id": card, "name": "CIB", "is_cash": false, "is_active": true}
                ])
                .to_string(),
            )
            .unwrap();
        assert!(
            core.ensure_methods_available([card]).is_ok(),
            "no rows: unrestricted"
        );
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows(type,id,branch_id,seq,data) VALUES('payment_availability',?1,?1,1,?2)",
                    rusqlite::params![
                        branch,
                        serde_json::json!({"id": branch, "scope": "branch", "payment_method_ids": [cash]}).to_string()
                    ],
                )?;
                Ok(())
            })
            .unwrap();
        assert!(core.ensure_methods_available([cash]).is_ok());
        match core.ensure_methods_available([cash, card]) {
            Err(CoreError::Validation { detail, .. }) => {
                assert_eq!(detail, net::PAYMENT_METHOD_UNAVAILABLE_DETAIL)
            }
            other => panic!("expected the refusal, got {other:?}"),
        }
        // A method the catalogue does not know is the caller's own error.
        assert!(core.ensure_methods_available(["nope"]).is_ok());
    }

    /// Contract §10.3 A6: once a full snapshot landed, the floor, the open bills
    /// and the payment methods are read from the synced rows — in the shapes the
    /// backend's list routes use — and nothing is rebuilt before that.
    #[tokio::test]
    async fn mirrors_read_from_sync_rows() {
        let core = signed_in_offline_core().await;
        let branch = core.current_session().unwrap().branch_id.unwrap();
        let put = |ty: &str, id: &str, data: serde_json::Value| {
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES(?1,?2,?3,1,?4)",
                        rusqlite::params![ty, id, branch, data.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
        };
        let (sec, tab, bill, cash) = (
            "00000000-0000-0000-0000-00000000f001",
            "00000000-0000-0000-0000-00000000f002",
            "00000000-0000-0000-0000-00000000f003",
            "00000000-0000-0000-0000-00000000f004",
        );
        put(
            "floor_section",
            sec,
            serde_json::json!({"id": sec, "branch_id": branch, "name": "Hall",
            "ordering": 0, "canvas_w": 1000, "canvas_h": 600}),
        );
        put(
            "floor_table",
            tab,
            serde_json::json!({"id": tab, "branch_id": branch, "section_id": sec,
            "label": "T1", "seats": 4, "shape": "square", "pos_x": 10.0, "pos_y": 10.0, "width": 80.0,
            "height": 80.0, "rotation": 0.0, "status": "seated", "is_active": true,
            "seated_at": "2026-09-13T09:00:00Z", "party_size": 2, "next_booking": null}),
        );
        put(
            "open_ticket",
            bill,
            serde_json::json!({"id": bill, "branch_id": branch, "table_id": tab,
            "status": "open", "subtotal": 4200, "opened_at": "2026-09-13T09:05:00Z",
            "opened_by": "00000000-0000-0000-0000-0000000000cc", "items": []}),
        );
        put(
            "payment_method",
            cash,
            serde_json::json!({"id": cash, "name": "Cash",
            "label_translations": {"ar": "نقدي"}, "color": "#000", "icon": "cash", "is_cash": true, "is_active": true}),
        );

        core.project_pull_mirrors(&branch);
        assert!(
            core.floor_layout().unwrap().tables.is_empty(),
            "no full snapshot yet: mirrors untouched"
        );

        core.store
            .kv_put(
                &format!("{}{branch}", sync_pull::K_LAST_FULL),
                "2026-09-13T10:00:00Z",
            )
            .unwrap();
        core.project_pull_mirrors(&branch);
        let floor = core.floor_layout().unwrap();
        assert_eq!(floor.sections.len(), 1);
        assert_eq!(floor.tables.len(), 1);
        assert_eq!(floor.tables[0].label, "T1");
        let bills = core.bill_source();
        assert_eq!(bills.len(), 1);
        assert_eq!(bills[0].subtotal, 4200);
        let methods = core.list_payment_methods().unwrap();
        assert_eq!(methods.len(), 1);
        assert!(methods[0].is_cash);
    }

    /// Who opens a till is what they may do, as the open-till form asks it: a
    /// waiter given the till opens one and it stays open; without it, refused.
    #[tokio::test]
    async fn a_waiter_opens_a_till_only_with_the_rights_for_it() {
        let core = signed_in_offline_core().await;
        let mut wael = waiter_session(
            "00000000-0000-0000-0000-0000000000dd",
            Some("00000000-0000-0000-0000-000000000001"),
        );
        set_session(&core, Some(wael.clone()));
        assert!(matches!(
            core.open_till(0, None).await,
            Err(CoreError::Forbidden { .. })
        ));
        wael.authz = Some(session::AuthzGrants {
            capabilities: vec!["till.open".into(), "payments.take".into()],
            ask_manager: vec![],
            limits: Default::default(),
            owner: false,
        });
        set_session(&core, Some(wael));
        assert_eq!(core.app_route(), AppRoute::OpenTill);
        let till = core.open_till(0, None).await.unwrap().till.unwrap();
        let shown = core.refresh_till().await.unwrap();
        assert_eq!(shown.map(|t| t.id), Some(till.id));
    }

    /// Two people, two tills, ONE device: each signs in to their own till, both
    /// stay open, and closing one never touches the other.
    #[tokio::test]
    async fn two_tills_one_device() {
        let core = signed_in_offline_core().await;
        let a = core.open_till(50_000, None).await.unwrap().till.unwrap();
        // A second person on the same device.
        let b_user = "00000000-0000-0000-0000-0000000000cc";
        let mut st = teller_session(b_user, Some("00000000-0000-0000-0000-000000000001"));
        st.snapshot.display_name = "Omar".into();
        set_session(&core, Some(st));
        assert!(
            core.current_till().unwrap().is_none(),
            "Omar has no till yet"
        );
        assert_eq!(core.app_route(), AppRoute::OpenTill);
        let b = core.open_till(20_000, None).await.unwrap().till.unwrap();
        assert_ne!(a.id, b.id);
        assert_eq!(till::open_on_device(&core.store).len(), 2);
        core.close_till(20_000, None, vec![]).await.unwrap();
        let open: Vec<String> = till::open_on_device(&core.store)
            .into_iter()
            .map(|t| t.id)
            .collect();
        assert_eq!(open, vec![a.id.clone()]);
        // Sara comes back to her still-open till.
        set_session(
            &core,
            Some(teller_session(
                "00000000-0000-0000-0000-0000000000bb",
                Some("00000000-0000-0000-0000-000000000001"),
            )),
        );
        assert_eq!(core.current_till().unwrap().unwrap().id, a.id);
        assert_eq!(core.app_route(), AppRoute::Order);
    }

    /// OFFLINE DUPLICATE TILL: the same person opens on two devices with no
    /// network and no peers. Both opens are allowed (unverified), both are queued
    /// with distinct client ids; the server keeps both and flags the later one.
    #[tokio::test]
    async fn offline_duplicate_till_is_allowed_on_both_devices() {
        let d1 = signed_in_offline_core().await;
        let d2 = signed_in_offline_core().await;
        assert_ne!(d1.device_id(), d2.device_id());
        let t1 = d1.open_till(1_000, None).await.unwrap();
        let t2 = d2.open_till(1_000, None).await.unwrap();
        assert_eq!(t1.verification, "unverified");
        assert_eq!(t2.verification, "unverified");
        assert!(t1.open_elsewhere.is_none() && t2.open_elsewhere.is_none());
        let (a, b) = (t1.till.unwrap(), t2.till.unwrap());
        assert_ne!(a.id, b.id);
        for (core, id) in [(&d1, &a.id), (&d2, &b.id)] {
            let ops = core.store.list_active_for_till(id).unwrap();
            assert_eq!(ops.len(), 1);
            let cmd: till::OpenTillCommand = serde_json::from_str(&ops[0].payload).unwrap();
            assert_eq!(cmd.verification, "unverified");
            assert_eq!(cmd.device_id, core.device_id());
        }
    }

    /// Decision 15: opening returns at once; the sync runs behind it and the
    /// strip reports a state (never blocks selling).
    #[tokio::test]
    async fn open_till_spawns_drain_then_pull_non_blocking() {
        let core = signed_in_offline_core().await;
        let started = std::time::Instant::now();
        let out = core.open_till(1_000, None).await.unwrap();
        assert!(out.till.is_some());
        assert!(started.elapsed() < std::time::Duration::from_secs(5));
        let st = core.sync_on_till_open_status();
        assert_eq!(
            st.till_id.as_deref(),
            out.till.as_ref().map(|t| t.id.as_str())
        );
        assert!(["running", "done", "stale"].contains(&st.state.as_str()));
        assert_eq!(
            core.app_route(),
            AppRoute::Order,
            "selling is available immediately"
        );
    }

    #[tokio::test]
    async fn lan_status_reports_start_errors_then_the_running_relay() {
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let st = core.lan_status();
        assert!(!st.running && st.last_error.is_none() && st.tcp_port.is_none());
        assert!(core.lan_start().await.is_err(), "no session");
        let st = core.lan_status();
        assert!(!st.running);
        assert!(
            st.last_error.as_deref().unwrap_or("").contains("sign in"),
            "{st:?}"
        );
        assert!(core.lan_advert().is_none());
        assert!(!core.lan_note_peer(
            "d".into(),
            "b".into(),
            "h".into(),
            1,
            "waiter".into(),
            None,
            None
        ));

        let core = signed_in_offline_core().await;
        core.lan_start()
            .await
            .expect("starts even if 47600 is taken");
        let st = core.lan_status();
        assert!(st.running);
        assert!(st.last_error.is_none(), "a success clears the error");
        let port = st.tcp_port.unwrap();
        assert_ne!(port, 0);
        assert!(!st.native_discovery_active);
        let ad = core.lan_advert().unwrap();
        assert_eq!(ad.tcp_port, port);
        assert_eq!(ad.branch_id, "00000000-0000-0000-0000-000000000001");
        assert!(core.lan_note_peer(
            "peer-1".into(),
            ad.branch_id.clone(),
            "127.0.0.1".into(),
            9,
            "waiter".into(),
            None,
            Some("7C".into())
        ));
        assert!(
            !core.lan_note_peer(
                ad.device_id.clone(),
                ad.branch_id.clone(),
                "127.0.0.1".into(),
                9,
                "waiter".into(),
                None,
                None
            ),
            "self skipped"
        );
        let st = core.lan_status();
        assert!(st.native_discovery_active);
        assert_eq!(st.peer_count, 1);
        core.set_device_lan_hub(Some("10.0.0.5:47600".into()))
            .unwrap();
        assert_eq!(core.lan_status().manual_hub_count, 1);
        // Another address takes its place; cleared, none is left in use.
        core.set_device_lan_hub(Some("127.0.0.2:9".into())).unwrap();
        assert_eq!(core.lan_status().manual_hub_count, 1);
        core.set_device_lan_hub(None).unwrap();
        assert_eq!(core.lan_status().manual_hub_count, 0);
        core.lan_stop();
        assert!(!core.lan_status().running);
    }

    /// Per-device order numbers: `36B-12`, sent with the device code.
    #[tokio::test]
    async fn device_order_number_display_code_dash_seq() {
        let core = signed_in_offline_core().await;
        core.store.kv_put(checkout::KEY_BRANCH_CODE, "MAA").unwrap();
        core.store.kv_put(checkout::KEY_BRANCH_TZ, "UTC").unwrap();
        core.set_device_code("36b".into());
        assert_eq!(core.device_code(), "36B");
        assert_eq!(checkout::display_number("36B", 12), "36B-12");
        assert_eq!(
            checkout::display_number_from_ref(Some("MAA-260913-36B-0012"), 12),
            "36B-12"
        );
        assert_eq!(
            checkout::display_number_from_ref(Some("MAA-260913-36B-0012~AB12"), 12),
            "36B-12~AB12"
        );
        assert_eq!(checkout::display_number_from_ref(None, 7), "7");
        let cmd = checkout::CheckoutCommand {
            request: madar_api::models::CreateOrderRequest::new(
                uuid::Uuid::new_v4(),
                vec![],
                "Cash".into(),
                uuid::Uuid::new_v4(),
            ),
            device: Some(checkout::OrderDeviceStamp {
                device_id: core.device_id(),
                device_code: "36B".into(),
                order_number: 12,
                verification: "lan".into(),
            }),
            started_by: None,
            approval: None,
        };
        let env = checkout::order_envelope(&cmd, "t", &core.device_id());
        assert_eq!(env["device_code"], "36B");
        assert_eq!(env["request"]["order_number"], 12);
        assert_eq!(env["request"]["device_code"], "36B");
        assert_eq!(env["request"]["verification"], "lan");
        assert!(env["request"].get("till_id").is_some());
    }

    #[tokio::test]
    async fn close_shift_without_an_open_shift_is_rejected() {
        let core = MadarCore::from_env().unwrap();
        let err = core.close_till(1000, None, vec![]).await;
        assert!(matches!(err, Err(CoreError::Validation { .. })));
    }

    /// The owner's report, 2026-09-18: signed in as a MANAGER, opening a till
    /// left the screen on the open-till form. `refresh_till` was gated on the
    /// literal role "teller" and answered `None` for anyone else; the Till tab
    /// asks it whenever it is online and took that as "no drawer".
    #[tokio::test]
    async fn refresh_till_keeps_the_signed_in_persons_own_till_whatever_their_role() {
        for role in ["teller", "branch_manager", "org_admin"] {
            let core = MadarCore::from_env().unwrap();
            core.set_device_branch("b".into(), None).unwrap();
            let me = uuid::Uuid::new_v4().to_string();
            let mut offline = teller_session(&me, Some("b"));
            offline.snapshot.role = role.into();
            offline.snapshot.online = false;
            set_session(&core, Some(offline.clone()));
            core.open_till(50_000, None).await.unwrap();

            // Back online — which is when the Till tab calls refresh_till.
            let mut online = offline.clone();
            online.snapshot.online = true;
            set_session(&core, Some(online));
            let got = core.refresh_till().await.unwrap();
            assert!(
                got.as_ref().map(|t| t.is_open).unwrap_or(false),
                "{role}: refresh_till dropped this person's own open till"
            );
            assert_eq!(core.app_route(), AppRoute::Order, "{role}: route");
        }

        // A waiter holds no drawer and must still get None.
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let mut w = teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"));
        w.snapshot.role = "waiter".into();
        w.snapshot.online = true;
        set_session(&core, Some(w));
        assert!(
            core.refresh_till().await.unwrap().is_none(),
            "waiter holds no drawer"
        );
    }

    #[test]
    fn route_device_setup_until_branch_bound() {
        let core = MadarCore::from_env().unwrap();
        assert_eq!(core.app_route(), AppRoute::DeviceSetup); // unbound (no device config)
        core.set_device_branch("b".into(), Some("Main".into()))
            .unwrap();
        device::update(&core.store, |c| c.reconfiguring = true).unwrap();
        assert_eq!(core.app_route(), AppRoute::DeviceSetup); // bound but mid-reconfigure
    }

    #[test]
    fn route_login_when_configured_but_signed_out() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        assert_eq!(core.app_route(), AppRoute::Login);
    }

    #[test]
    fn route_open_shift_when_signed_in_without_a_shift() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        set_session(
            &core,
            Some(teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"))),
        );
        assert_eq!(core.app_route(), AppRoute::OpenTill);
    }

    #[test]
    fn route_order_when_own_shift_is_open() {
        // The regression: a teller's own open shift routes to Order and STAYS.
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let teller = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&teller.to_string(), Some("b"))));
        seed_shift(&core, teller, "open");
        assert_eq!(core.app_route(), AppRoute::Order);
    }

    /// REPRO (owner, 2026-09-18): open a till through the real `open_till()`
    /// and the shell's route must move off OpenTill — for a manager too.
    #[tokio::test]
    async fn repro_open_till_moves_the_route_for_a_manager() {
        for role in ["teller", "branch_manager", "org_admin"] {
            let core = MadarCore::from_env().unwrap();
            core.set_device_branch("b".into(), None).unwrap();
            let me = uuid::Uuid::new_v4().to_string();
            let mut sess = teller_session(&me, Some("b"));
            sess.snapshot.role = role.into();
            sess.snapshot.online = false; // offline path: no server prefill
            set_session(&core, Some(sess));
            assert_eq!(core.app_route(), AppRoute::OpenTill, "{role}: before");
            let out = core.open_till(50000, None).await.unwrap();
            assert!(out.open_elsewhere.is_none(), "{role}: blocked unexpectedly");
            assert!(out.till.is_some(), "{role}: no till returned");
            assert_eq!(
                core.current_till().unwrap().map(|t| t.is_open),
                Some(true),
                "{role}: current_till not open"
            );
            assert_eq!(core.app_route(), AppRoute::Order, "{role}: after open_till");
        }
    }

    #[test]
    fn route_open_shift_for_a_foreign_tellers_shift() {
        // A stale shift left by a DIFFERENT teller must not route the new one in.
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let me = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&me.to_string(), Some("b"))));
        seed_shift(&core, uuid::Uuid::new_v4(), "open");
        assert_eq!(core.app_route(), AppRoute::OpenTill);
    }

    // ── the device lock (owner decision 2026-09-19) ────────────────────────

    fn waiter_session(user_id: &str, branch: Option<&str>) -> session::SessionState {
        let mut s = teller_session(user_id, branch);
        s.snapshot.role = "waiter".into();
        s.permissions = vec![session::PermissionEntry {
            resource: "orders".into(),
            action: "create".into(),
            granted: true,
        }];
        s
    }

    /// A till device with no open drawer is LOCKED, and says so in words a
    /// cashier can act on.
    #[test]
    fn till_lock_locks_a_till_device_with_no_open_till() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        set_session(
            &core,
            Some(teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"))),
        );
        let lock = core.till_lock();
        assert!(lock.locked, "a till device with no drawer is locked");
        assert_eq!(lock.reason, "no_till");
        assert!(lock.can_open, "and the person may open one");
        assert!(lock.holds_drawer);
        assert!(
            !lock.title.is_empty() && !lock.body.is_empty(),
            "never a bare error"
        );
    }

    /// Waiters and kitchen devices hold no drawer — locking them would stop
    /// table service and the kitchen.
    #[test]
    fn till_lock_never_locks_waiter_or_kitchen_devices() {
        for (kind, sess) in [
            (
                "waiter",
                waiter_session(&uuid::Uuid::new_v4().to_string(), Some("b")),
            ),
            (
                "kitchen",
                kitchen_session(&uuid::Uuid::new_v4().to_string(), Some("b")),
            ),
        ] {
            let core = MadarCore::from_env().unwrap();
            core.set_device_branch("b".into(), None).unwrap();
            set_session(&core, Some(sess));
            let lock = core.till_lock();
            assert!(!lock.locked, "{kind}: must never be locked");
            assert!(!lock.holds_drawer, "{kind}: holds no drawer");
        }
    }

    /// Signed out / unbound is login's and device setup's business, not ours.
    #[test]
    fn till_lock_is_off_before_anyone_signs_in() {
        let core = MadarCore::from_env().unwrap();
        assert!(!core.till_lock().locked, "unbound device");
        core.set_device_branch("b".into(), None).unwrap();
        assert!(!core.till_lock().locked, "signed out");
    }

    /// A stale till left by SOMEONE ELSE does not unlock this person's device.
    #[test]
    fn till_lock_ignores_a_foreign_tills_open_row() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let me = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&me.to_string(), Some("b"))));
        seed_shift(&core, uuid::Uuid::new_v4(), "open");
        assert!(core.till_lock().locked);
    }

    // ── one answer to "is a till open here?" (owner report 2026-09-25) ─────

    /// Asserts `own_open_till`, `app_route` and `till_lock` give ONE answer,
    /// and that the till they name is `open` (the current one).
    fn assert_one_till_answer(core: &MadarCore, open: Option<&str>, step: &str) {
        let own = core.own_open_till();
        assert_eq!(
            own.as_ref().map(|t| t.id.as_str()),
            open,
            "{step}: own_open_till"
        );
        assert!(
            own.as_ref().is_none_or(|t| t.is_open),
            "{step}: only an OPEN till"
        );
        let route = if open.is_some() {
            AppRoute::Order
        } else {
            AppRoute::OpenTill
        };
        assert_eq!(core.app_route(), route, "{step}: app_route");
        assert_eq!(core.till_lock().locked, open.is_none(), "{step}: till_lock");
    }

    /// `own_open_till`, `app_route` and `till_lock` are ONE answer: through
    /// no till → open → close → open again, the three never disagree, and the
    /// till they name is always the CURRENT one (the app's shell reads all
    /// three in one pass; a screen holding its own copy is how a cart said
    /// "no till" over an open one, and how a second till could settle onto the
    /// first).
    #[tokio::test]
    async fn own_open_till_route_and_lock_agree_through_open_close_open() {
        let core = signed_in_offline_core().await;
        assert_one_till_answer(&core, None, "configured, no till");

        let first = core.open_till(50_000, None).await.unwrap();
        assert!(!first.already_open, "a fresh open is not 'already open'");
        let first = first.till.unwrap().id;
        assert_one_till_answer(&core, Some(&first), "opened");

        core.close_till_confirmed(50_000, None, vec![], true)
            .await
            .unwrap();
        assert_one_till_answer(&core, None, "closed");

        let second = core.open_till(50_000, None).await.unwrap().till.unwrap().id;
        assert_ne!(second, first, "a new till, not the closed one");
        assert_one_till_answer(&core, Some(&second), "opened again");
    }

    /// A close made ELSEWHERE (the dashboard's force-close, landing by pull)
    /// moves the one answer too: the pulled row is enough, no screen reload.
    #[test]
    fn own_open_till_follows_a_close_that_arrives_by_pull() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let me = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&me.to_string(), Some("b"))));
        // A till this device holds from the server (no op of its own pending).
        let id = seed_shift_returning_id(&core, me, "open");
        assert_one_till_answer(&core, Some(&id), "held");
        // The pull writes the row WITHOUT touching this device's slot.
        let mut rec = till::record(&core.store, &id).unwrap();
        rec.status = "closed".into();
        till::update_record(&core.store, &rec).unwrap();
        assert_one_till_answer(&core, None, "force-closed by a pull");
    }

    /// A till the server force-closed is closed here even while this device's
    /// own `open_till` is still queued (or dead): that op used to keep the row
    /// open, hiding the close, and the till went on selling. Both ways a
    /// server row lands are covered: the pull and a fetched record. The lock
    /// then says a manager closed it, not the start-of-day words.
    #[tokio::test]
    async fn a_server_close_wins_over_a_queued_open_and_the_lock_says_so() {
        for by_pull in [true, false] {
            let core = signed_in_offline_core().await;
            let opened = core.open_till(50_000, None).await.unwrap().till.unwrap();
            assert!(core.own_open_till().is_some());
            assert!(
                core.store
                    .pending()
                    .unwrap()
                    .iter()
                    .any(|o| o.op_type == "open_till"),
                "the open is still queued: the row is protected"
            );
            let mut rec = till::record(&core.store, &opened.id).unwrap();
            rec.status = "force_closed".into();
            rec.force_closed_at = Some("2026-12-04T05:35:17+00:00".into());
            if by_pull {
                let row = serde_json::to_value(&rec).unwrap();
                let ctx = crate::ledger::apply::PageCtx {
                    full: false,
                    window_from: None,
                    stream_window_from: None,
                    now_ms: 0,
                    horizon: None,
                };
                core.store
                    .with_tx(|tx| {
                        crate::ledger::apply::upsert(tx, crate::ledger::T_TILL, &row, 9_000, &ctx)
                    })
                    .unwrap();
            } else {
                till::update_record(&core.store, &rec).unwrap();
            }
            assert!(
                core.own_open_till().is_none(),
                "by_pull={by_pull}: the queued open does not hide the close"
            );
            let lock = core.till_lock();
            assert_eq!(
                (lock.locked, lock.reason.as_str(), lock.can_open),
                (true, "force_closed", true)
            );
            assert_eq!(lock.title, "A manager closed your till");
        }
    }

    /// The device's OWN queued close still stands over the server's row: the
    /// till is closed here already, with the figures this device counted.
    #[tokio::test]
    async fn a_queued_close_of_this_devices_own_still_shadows_the_servers_row() {
        let core = signed_in_offline_core().await;
        let opened = core.open_till(50_000, None).await.unwrap().till.unwrap();
        core.close_till(50_000, None, vec![]).await.unwrap();
        let before = till::record(&core.store, &opened.id).unwrap();
        assert_ne!(before.status, "open");
        let mut server = before.clone();
        server.status = "force_closed".into();
        till::update_record(&core.store, &server).unwrap();
        assert_eq!(
            till::record(&core.store, &opened.id).unwrap().status,
            before.status,
            "the local close is kept"
        );
    }

    /// Opening over an open till mints NOTHING: the core answers with the till
    /// already open, flagged, and queues no second open — whatever screen asked.
    #[tokio::test]
    async fn open_till_over_an_open_till_says_already_open_and_mints_no_second() {
        let core = signed_in_offline_core().await;
        let first = core.open_till(50_000, None).await.unwrap();
        assert!(!first.already_open);
        let pending = core.store.pending().unwrap().len();

        let again = core.open_till(12_345, None).await.unwrap();
        assert!(again.already_open, "the app must be able to word it");
        assert!(again.open_elsewhere.is_none());
        assert_eq!(
            again.till.map(|t| t.id),
            first.till.map(|t| t.id),
            "the SAME till"
        );
        assert_eq!(
            core.store.pending().unwrap().len(),
            pending,
            "no second open queued"
        );
        assert_eq!(
            core.own_open_till().map(|t| t.opening_cash_minor),
            Some(50_000)
        );
    }

    /// Nobody else's till is this person's, and waiters and the kitchen hold
    /// no drawer at all.
    #[test]
    fn own_open_till_is_only_ever_this_persons_drawer() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        assert!(core.own_open_till().is_none(), "signed out");
        let me = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&me.to_string(), Some("b"))));
        seed_shift(&core, uuid::Uuid::new_v4(), "open");
        assert!(
            core.own_open_till().is_none(),
            "a foreign till left open here"
        );
        seed_shift(&core, me, "closed");
        assert!(core.own_open_till().is_none(), "my till, closed");
        seed_shift(&core, me, "open");
        assert!(core.own_open_till().is_some(), "my till, open");

        for sess in [
            waiter_session(&me.to_string(), Some("b")),
            kitchen_session(&me.to_string(), Some("b")),
        ] {
            let kind = sess.snapshot.role.clone();
            set_session(&core, Some(sess));
            assert!(core.own_open_till().is_none(), "{kind}: holds no drawer");
        }
    }

    /// Opening a till unlocks IMMEDIATELY — no restart, no server round trip.
    #[tokio::test]
    async fn till_lock_clears_the_moment_a_till_opens() {
        for role in ["teller", "branch_manager", "org_admin"] {
            let core = MadarCore::from_env().unwrap();
            core.set_device_branch("b".into(), None).unwrap();
            let mut sess = teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"));
            sess.snapshot.role = role.into();
            sess.snapshot.online = false; // offline: the local ledger decides
            set_session(&core, Some(sess));
            assert!(core.till_lock().locked, "{role}: before");
            core.open_till(50000, None).await.unwrap();
            let lock = core.till_lock();
            assert!(!lock.locked, "{role}: still locked after opening");
            assert_eq!(lock.reason, "");
            assert!(lock.holds_drawer);
        }
    }

    /// A refusal is not a dead end: the SAME locked state carries the reason.
    #[test]
    fn till_lock_explains_a_refusal_it_cannot_satisfy() {
        // 1. No permission to open a drawer at all.
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let mut sess = teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"));
        // Keeps `payments:create` (so this is still a till device) but loses
        // the one that opens a drawer.
        sess.permissions.retain(|p| p.resource != "tills");
        set_session(&core, Some(sess));
        let lock = core.till_lock();
        assert!(lock.locked);
        assert_eq!(lock.reason, "not_permitted");
        assert!(!lock.can_open, "the form is pointless for them");
        assert!(!lock.body.is_empty(), "with what to do next");

        // 2. Their till is already open on another device.
        let core = MadarCore::from_env().unwrap();
        let branch = uuid::Uuid::new_v4().to_string();
        core.set_device_branch(branch.clone(), None).unwrap();
        let me = uuid::Uuid::new_v4().to_string();
        set_session(&core, Some(teller_session(&me, Some(&branch))));
        // `update_record` writes the row WITHOUT moving this device's slot —
        // exactly how a pulled row from another device lands.
        till::update_record(
            &core.store,
            &till::TillRecord {
                id: uuid::Uuid::new_v4().to_string(),
                branch_id: branch.clone(),
                teller_id: me.clone(),
                teller_name: "Sara".into(),
                status: "open".into(),
                opened_at: "2026-09-19T08:00:00Z".into(),
                device_id: Some(uuid::Uuid::new_v4().to_string()),
                device_code: Some("D-2".into()),
                ..Default::default()
            },
        )
        .unwrap();
        let lock = core.till_lock();
        assert!(lock.locked);
        assert_eq!(lock.reason, "open_elsewhere");
        assert!(!lock.can_open);
        assert_eq!(
            lock.elsewhere.as_ref().and_then(|e| e.device_code.clone()),
            Some("D-2".into())
        );
    }

    /// The lock loses NOTHING: a parked cart and an unsynced outbox from the
    /// previous shift are still there while the device is locked, and come
    /// back the moment a till is open again.
    #[tokio::test]
    async fn held_orders_and_the_outbox_survive_the_locked_period() {
        let core = signed_in_offline_core().await;
        core.open_till(50000, None).await.unwrap();
        assert!(!core.till_lock().locked, "a drawer is open");

        cart::set_cart_payload(
            &core.store,
            None,
            &serde_json::json!({
                "lines": [{
                    "key": "k1", "item_id": "00000000-0000-0000-0000-0000000000c1",
                    "name": "Latte", "unit_price_minor": 5000, "qty": 1,
                    "addons": [], "optionals": []
                }]
            }),
        )
        .unwrap();
        core.hold_cart_on_table(None, "Table 5".into(), None, None, None)
            .unwrap();
        let drafts_before = core.list_drafts().unwrap().len();
        let pending_before = core.store.pending().unwrap().len();
        assert!(drafts_before > 0, "a parked order to survive");
        assert!(
            pending_before > 0,
            "an unsent op to survive (the open itself)"
        );

        // The shift ends: the drawer is gone from this device.
        till::clear(&core.store).unwrap();
        let lock = core.till_lock();
        assert!(lock.locked, "no drawer → locked");
        assert_eq!(lock.reason, "no_till");
        assert_eq!(
            core.list_drafts().unwrap().len(),
            drafts_before,
            "held orders untouched"
        );
        assert_eq!(
            core.store.pending().unwrap().len(),
            pending_before,
            "outbox untouched"
        );
        assert_eq!(core.store.dead_count().unwrap(), 0);

        // And they reappear the moment a till is open again.
        core.open_till(50000, None).await.unwrap();
        assert!(!core.till_lock().locked);
        assert_eq!(core.list_drafts().unwrap().len(), drafts_before);
        assert_eq!(
            core.store.pending().unwrap().len(),
            pending_before + 1,
            "only the new open"
        );
    }

    #[test]
    fn route_open_shift_when_the_shift_is_closed() {
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        let teller = uuid::Uuid::new_v4();
        set_session(&core, Some(teller_session(&teller.to_string(), Some("b"))));
        seed_shift(&core, teller, "closed");
        assert_eq!(core.app_route(), AppRoute::OpenTill);
    }

    #[test]
    fn a_kitchen_role_never_turns_the_pos_into_a_kitchen_screen() {
        // Kitchens run Madar Kitchen; a kitchen sign-in on the POS stays on
        // setup, with or without a station left over from an old build.
        let core = MadarCore::from_env().unwrap();
        core.set_device_branch("b".into(), None).unwrap();
        set_session(
            &core,
            Some(kitchen_session(
                &uuid::Uuid::new_v4().to_string(),
                Some("b"),
            )),
        );
        assert_eq!(core.app_route(), AppRoute::DeviceSetup);
        core.set_device_station(Some("grill".into())).unwrap();
        assert_eq!(core.app_route(), AppRoute::DeviceSetup);
    }

    /// End-to-end offline: sign in offline, open a shift (the open_till command
    /// can't reach the server, so it stays queued), and assert the route lands —
    /// and STAYS — on Order. This is the open-shift "bounce" reproduced E2E.
    #[tokio::test]
    async fn opening_a_shift_offline_routes_to_order_and_stays() {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};

        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(), // nothing listening → offline
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();

        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        let bundle = serde_json::json!({
            "org_id": "00000000-0000-0000-0000-0000000000aa",
            "generated_at": "2026-06-19T10:00:00Z",
            "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
            "tellers": [{
                "user_id": "00000000-0000-0000-0000-0000000000bb",
                "name": "Sara", "role": "teller", "is_active": true,
                "offline_pin_hash": phc,
            }]
        });
        core.store
            .kv_put(session::BUNDLE_KEY, &bundle.to_string())
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();

        let branch = "00000000-0000-0000-0000-000000000001";
        core.set_device_branch(branch.into(), None).unwrap();
        let snap = core
            .sign_in(session::LoginRequest {
                mode: session::LoginMode::Pin,
                name: Some("Sara".into()),
                pin: Some("1234".into()),
                branch_id: Some(branch.into()),
                email: None,
                password: None,
                org_id: None,
            })
            .await
            .expect("offline sign-in");
        assert!(!snap.online);
        // Signed in, no shift yet → open-shift.
        assert_eq!(core.app_route(), AppRoute::OpenTill);

        let shift = core
            .open_till(50000, None)
            .await
            .expect("open shift offline");
        let shift = shift.till.expect("opened");
        assert!(shift.is_open);
        assert_eq!(shift.verification, "unverified");
        // The command is queued (couldn't reach the server)…
        assert_eq!(core.pending_outbox_count().unwrap(), 1);
        // …and the route is Order — and stays there (the bounce is gone).
        assert_eq!(core.app_route(), AppRoute::Order);
        assert_eq!(core.app_route(), AppRoute::Order);
    }

    #[test]
    fn cart_totals_use_the_session_tax_rate() {
        let core = MadarCore::from_env().unwrap();
        set_session(
            &core,
            Some(teller_session(&uuid::Uuid::new_v4().to_string(), Some("b"))),
        );
        core.cart_add(None, "item-1".into(), "Latte".into(), 1000)
            .unwrap();
        core.cart_add(None, "item-1".into(), "Latte".into(), 1000)
            .unwrap(); // qty 2
        let t = core.cart_totals(None).unwrap();
        assert_eq!(t.item_count, 2);
        assert_eq!(t.subtotal_minor, 2000);
        assert_eq!(t.tax_minor, 280); // 0.14 * 2000
        assert_eq!(t.total_minor, 2280);
    }

    #[test]
    fn cart_totals_are_tax_free_when_signed_out() {
        let core = MadarCore::from_env().unwrap();
        core.cart_add(None, "i".into(), "X".into(), 1000).unwrap();
        let t = core.cart_totals(None).unwrap();
        assert_eq!(t.tax_minor, 0);
        assert_eq!(t.total_minor, 1000);
    }

    // ════════════════════════════════════════════════════════════════════════
    // OFFLINE ROBUSTNESS — JWT expiry, truthful reauth banner, auth-park recovery,
    // and the no-bearer drain guard (the fixes for "queued but nothing pushes" +
    // "forced re-login on a brief blip").
    // ════════════════════════════════════════════════════════════════════════

    /// Unpadded base64url-encode (test-only) to mint JWT payloads for the decoder.
    fn b64url(bytes: &[u8]) -> String {
        const A: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let mut out = String::new();
        for chunk in bytes.chunks(3) {
            let n = ((chunk[0] as u32) << 16)
                | ((*chunk.get(1).unwrap_or(&0) as u32) << 8)
                | (*chunk.get(2).unwrap_or(&0) as u32);
            out.push(A[((n >> 18) & 63) as usize] as char);
            out.push(A[((n >> 12) & 63) as usize] as char);
            if chunk.len() > 1 {
                out.push(A[((n >> 6) & 63) as usize] as char);
            }
            if chunk.len() > 2 {
                out.push(A[(n & 63) as usize] as char);
            }
        }
        out
    }

    /// A fake three-segment JWT carrying `{sub, exp}` (the client never verifies the
    /// signature — these are only local hints).
    fn fake_jwt_sub(sub: &str, exp_secs: i64) -> String {
        let payload = serde_json::json!({ "sub": sub, "exp": exp_secs }).to_string();
        format!("hdr.{}.sig", b64url(payload.as_bytes()))
    }
    fn fake_jwt(exp_secs: i64) -> String {
        fake_jwt_sub("u", exp_secs)
    }

    const TELLER_BB: &str = "00000000-0000-0000-0000-0000000000bb";
    const BRANCH_1: &str = "00000000-0000-0000-0000-000000000001";

    /// A dead-url core with Sara's (id `bb`) offline bundle cached but NOT signed in.
    fn offline_core_with_bundle() -> Arc<MadarCore> {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};
        let core = MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: String::new(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap();
        let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
        let phc = Argon2::default()
            .hash_password(b"1234", &salt)
            .unwrap()
            .to_string();
        core.store
            .kv_put(
                session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [{ "user_id": TELLER_BB, "name": "Sara", "role": "teller",
                                  "is_active": true, "offline_pin_hash": phc }]
                })
                .to_string(),
            )
            .unwrap();
        core.store
            .kv_put(session::ORG_CONFIG_KEY, r#"{"org_id":"00000000-0000-0000-0000-0000000000aa","currency_code":"EGP","tax_rate":0.14}"#)
            .unwrap();
        core
    }

    /// Seed a prior in-memory session whose token is minted for `token_sub`.
    fn install_prior_token(core: &MadarCore, token_sub: &str, exp_secs: i64) {
        let token = fake_jwt_sub(token_sub, exp_secs);
        let state = session::SessionState {
            snapshot: session::SessionSnapshot {
                user_id: token_sub.into(),
                display_name: "prev".into(),
                role: "teller".into(),
                org_id: Some("00000000-0000-0000-0000-0000000000aa".into()),
                branch_id: Some(BRANCH_1.into()),
                currency_code: "EGP".into(),
                tax_rate: 0.14,
                tax_inclusive: false,
                service_charge_rate: 0.0,
                service_charge_taxable: true,
                require_table_for_orders: false,
                online: false,
                permissions_loaded: true,
            },
            permissions: Vec::new(),
            token: Some(token.clone()),
            authz: None,
        };
        core.api.set_bearer(Some(token));
        core.persist_and_set(state);
    }

    /// Install a live online-style session holding `token` with the given exp.
    fn signed_in_with_token(core: &MadarCore, exp_secs: i64) {
        let token = fake_jwt(exp_secs);
        let state = session::SessionState {
            snapshot: session::SessionSnapshot {
                user_id: "00000000-0000-0000-0000-0000000000bb".into(),
                display_name: "Sara".into(),
                role: "teller".into(),
                org_id: Some("00000000-0000-0000-0000-0000000000aa".into()),
                branch_id: Some("00000000-0000-0000-0000-000000000001".into()),
                currency_code: "EGP".into(),
                tax_rate: 0.14,
                tax_inclusive: false,
                service_charge_rate: 0.0,
                service_charge_taxable: true,
                require_table_for_orders: false,
                online: false,
                permissions_loaded: true,
            },
            permissions: Vec::new(),
            token: Some(token.clone()),
            authz: None,
        };
        core.api.set_bearer(Some(token));
        core.persist_and_set(state);
    }

    #[test]
    fn jwt_exp_decode_and_expiry_check() {
        assert_eq!(jwt_exp_secs(&fake_jwt(1_900_000_000)), Some(1_900_000_000));
        assert_eq!(jwt_exp_secs("not-a-jwt"), None);
        assert_eq!(jwt_exp_secs("a..c"), None); // empty payload segment
        assert_eq!(jwt_exp_secs("hdr.bm90anNvbg.sig"), None); // payload not JSON
                                                              // past exp → expired; future exp → not; unreadable → expired (conservative).
        assert!(token_is_expired(&fake_jwt(1_000), 2_000));
        assert!(!token_is_expired(&fake_jwt(9_000), 2_000));
        assert!(token_is_expired("garbage", 2_000));
    }

    #[test]
    fn session_persists_in_the_core_store_across_restart() {
        let dir = std::env::temp_dir().join(format!("madar-vault-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = dir.join("madar.db").to_string_lossy().into_owned();
        let cfg = || MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: db.clone(),
            locale: "en".into(),
            app_version: None,
        };
        let now = madar_time::OffsetDateTime::now_utc().unix_timestamp();

        // "First run": install a live session — persist_and_set writes
        // session:blob into the core's OWN store, no host vault involved.
        let core = MadarCore::new(cfg()).unwrap();
        signed_in_with_token(&core, now + 3600);
        drop(core);

        // "Restart": a fresh handle over the same sqlite restores locally,
        // offline-until-proven-online.
        let core = MadarCore::new(cfg()).unwrap();
        let restored = core.restore_session_cached().expect("session restored");
        assert!(!restored.online, "cold restore must start offline");
        assert!(core.is_authenticated());

        // Logout wipes the persisted blob — the next restart is signed out.
        core.logout(false).unwrap();
        drop(core);
        let core = MadarCore::new(cfg()).unwrap();
        assert!(
            core.restore_session_cached().is_none(),
            "logout must clear the persisted session"
        );
        let _ = std::fs::remove_dir_all(dir);
    }

    /// A token can die without expiring, and the teller has to be told.
    ///
    /// The banner used to require the cached JWT to have passed its `exp`. A
    /// revoked token — rotated secret, deactivated user, suspended org — is
    /// refused by the server while `exp` is still hours away, so the queue parked
    /// silently, the till looked merely offline, and the only way out was to wait
    /// for a token the server had already stopped honouring.
    #[test]
    fn the_reauth_banner_shows_for_a_refused_token_even_before_it_expires() {
        use std::sync::atomic::Ordering::Relaxed;
        let core = MadarCore::from_env().unwrap();
        let now = core.corrected_now().unix_timestamp();

        // Unexpired, and refused anyway: `auth_paused` is only ever latched from a
        // 401 carrying our own error envelope, so it already means the backend
        // looked at this bearer and said no.
        signed_in_with_token(&core, now + 3600);
        core.set_online(true);
        core.auth_paused.store(true, Relaxed);
        assert!(
            core.sync_status().auth_paused,
            "a refused token must prompt a re-login without waiting for its exp"
        );

        // Still suppressed while unreachable: re-auth mints a JWT from the server,
        // so the prompt would be a dead end. The host resurfaces it on the
        // offline→online edge.
        core.set_online(false);
        assert!(
            !core.sync_status().auth_paused,
            "no re-login prompt while there is no server to re-login against"
        );

        // And an expired one, once online, behaves exactly the same.
        signed_in_with_token(&core, now - 3600);
        core.auth_paused.store(true, Relaxed);
        core.set_online(true);
        assert!(
            core.sync_status().auth_paused,
            "an expired JWT must surface the re-login banner once online"
        );
    }

    /// Un-parking is evidence, not arithmetic.
    ///
    /// With no backend to ask, the park stands — whatever the clock says about the
    /// token. The old rule cleared it on `exp` alone, which is what let a refused
    /// token loop between un-park, drain, 401 and re-park without ever prompting.
    #[tokio::test]
    async fn an_unexpired_token_does_not_unpark_itself() {
        use std::sync::atomic::Ordering::Relaxed;
        let core = MadarCore::from_env().unwrap();
        let now = core.corrected_now().unix_timestamp();

        signed_in_with_token(&core, now + 3600);
        core.auth_paused.store(true, Relaxed);
        core.unpark_if_token_accepted().await;
        assert!(
            core.auth_paused.load(Relaxed),
            "nothing confirmed the bearer, so the park must hold"
        );

        signed_in_with_token(&core, now - 3600);
        core.auth_paused.store(true, Relaxed);
        core.unpark_if_token_accepted().await;
        assert!(
            core.auth_paused.load(Relaxed),
            "expired token → park retained for re-login"
        );
    }

    #[tokio::test]
    async fn drain_holds_and_parks_without_a_bearer_when_signed_in() {
        // An offline-unlocked session has no token → the drain must HOLD the
        // backlog (never POST /sync/replay with no credential) AND latch
        // auth_paused so the host surfaces the re-login banner. The old silent
        // hold left the UI reading "syncing (N)" forever with no error — the
        // field bug. The park is recoverable: a fresh online login installs a
        // bearer and clears auth_paused (see login), then the backlog drains.
        use std::sync::atomic::Ordering::Relaxed;
        let core = signed_in_offline_core().await;
        assert!(!core.api.has_bearer(), "offline unlock holds no bearer");
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "o1".into(),
                op_type: "create_order".into(),
                idempotency_key: "o1".into(),
                payload: "{}".into(),
                event_at: "2026-06-19T10:00:00Z".into(),
                user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
                ..Default::default()
            })
            .unwrap();
        let before = core.store.pending_count().unwrap();
        core.drain_outbox().await.unwrap();
        assert_eq!(
            core.store.pending_count().unwrap(),
            before,
            "no-bearer drain leaves the queue intact"
        );
        assert!(
            core.auth_paused.load(Relaxed),
            "a live session with no bearer must park → the reauth banner shows"
        );
    }

    #[tokio::test]
    async fn drain_holds_silently_without_a_bearer_when_signed_out() {
        // Signed out entirely there is nobody to prompt — hold without the
        // park; the backlog drains on the next login.
        use std::sync::atomic::Ordering::Relaxed;
        let core = offline_core_with_bundle();
        assert!(core.current_session().is_none());
        assert!(!core.api.has_bearer());
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "o1".into(),
                op_type: "create_order".into(),
                idempotency_key: "o1".into(),
                payload: "{}".into(),
                event_at: "2026-06-19T10:00:00Z".into(),
                user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
                ..Default::default()
            })
            .unwrap();
        let before = core.store.pending_count().unwrap();
        core.drain_outbox().await.unwrap();
        assert_eq!(core.store.pending_count().unwrap(), before);
        assert!(
            !core.auth_paused.load(Relaxed),
            "signed out → no park; nobody to prompt"
        );
    }

    // ── offline unlock: the cached JWT must be OWNED by the unlocking teller ──────

    #[test]
    fn unlock_offline_keeps_own_valid_token() {
        use std::sync::atomic::Ordering::Relaxed;
        let core = offline_core_with_bundle();
        let now = core.corrected_now().unix_timestamp();
        // Prior session holds SARA's OWN, still-valid token.
        install_prior_token(&core, TELLER_BB, now + 3600);
        let snap = core
            .unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert_eq!(snap.user_id, TELLER_BB);
        assert!(
            core.api.has_bearer(),
            "own valid token is kept as the bearer"
        );
        assert!(
            !core.borrowed_token.load(Relaxed),
            "own token is not 'borrowed'"
        );
        assert!(
            !core.sync_status().auth_paused,
            "no re-login banner with an own valid token"
        );
        // The own token IS persisted (survives a restart).
        let persisted = core
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .and_then(|s| s.token.clone());
        assert!(persisted.is_some(), "own token persisted");
    }

    #[tokio::test]
    async fn unlock_offline_borrows_foreign_token_then_invalidates_after_flush() {
        use std::sync::atomic::Ordering::Relaxed;
        let core = offline_core_with_bundle();
        let now = core.corrected_now().unix_timestamp();
        // Prior session holds a DIFFERENT teller's still-valid token (shared till).
        install_prior_token(&core, "00000000-0000-0000-0000-0000000000cc", now + 3600);

        let snap = core
            .unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert_eq!(snap.user_id, TELLER_BB);
        // It's used IN MEMORY to flush, flagged borrowed, NOT persisted, no banner yet.
        assert!(
            core.api.has_bearer(),
            "foreign token kept in-memory to flush the backlog"
        );
        assert!(
            core.borrowed_token.load(Relaxed),
            "foreign token is flagged borrowed"
        );
        assert!(!core.sync_status().auth_paused, "no banner while flushing");
        let persisted = core
            .session
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
            .and_then(|s| s.token.clone());
        assert!(
            persisted.is_none(),
            "a FOREIGN token must never be persisted (no restart resurrection)"
        );

        // Queue is caught up (empty) → the drain invalidates the borrowed token and
        // requires Sara to relogin under her own account.
        core.drain_outbox().await.unwrap();
        assert!(
            !core.api.has_bearer(),
            "borrowed token invalidated once the backlog is flushed"
        );
        assert!(!core.borrowed_token.load(Relaxed));
        assert!(
            core.auth_paused.load(Relaxed),
            "re-login park latched after a borrowed flush"
        );
        // Surfaced only once online (re-auth needs the server to mint a JWT).
        core.set_online(true);
        assert!(
            core.sync_status().auth_paused,
            "re-login required after a borrowed flush, prompted once online"
        );
    }

    #[test]
    fn unlock_offline_expired_prior_token_requires_relogin() {
        let core = offline_core_with_bundle();
        let now = core.corrected_now().unix_timestamp();
        // Prior token is Sara's OWN but EXPIRED.
        install_prior_token(&core, TELLER_BB, now - 3600);
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(!core.api.has_bearer(), "an expired token is dropped");
        assert!(
            core.auth_paused.load(std::sync::atomic::Ordering::Relaxed),
            "an expired cached JWT parks the queue internally"
        );
        // The prompt stays suppressed while offline (an offline unlock IS
        // offline) — re-auth needs the server; the restore edge resurfaces it.
        assert!(
            !core.sync_status().auth_paused,
            "no re-login banner while unreachable"
        );
        core.set_online(true);
        assert!(
            core.sync_status().auth_paused,
            "the re-login banner surfaces once connectivity is confirmed"
        );
    }

    #[test]
    fn unlock_offline_adopts_the_last_known_grants_from_the_feed() {
        let core = offline_core_with_bundle();
        let row = serde_json::json!({"id": TELLER_BB, "user_id": TELLER_BB, "name": "Sara",
            "role": "teller", "is_active": true, "permissions": ["orders:create", "payments:create"]});
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH_1, TELLER_BB, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(core.has_permission("orders".into(), "create".into()));
        assert!(
            !core.has_permission("orders".into(), "delete".into()),
            "a void is not assumed"
        );
        assert!(!core.has_permission("tills".into(), "update".into()));
    }

    #[test]
    fn offline_unlock_answers_capabilities_from_the_feed_row() {
        let core = offline_core_with_bundle();
        let row = serde_json::json!({"id": TELLER_BB, "user_id": TELLER_BB, "name": "Sara",
            "role": "teller", "is_active": true, "permissions": ["orders:create", "payments:create"],
            "capabilities": ["orders.create", "payments.take", "till.cash_spot_check"],
            "ask_manager": ["refunds.create"], "limits": {"orders.discount.manual_percent": {"max_percent": 10}},
            "is_owner": false});
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH_1, TELLER_BB, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(
            core.can("till.cash_spot_check".into()),
            "a capability with no legacy cell comes from the row"
        );
        assert!(!core.can("orders.void".into()));
        assert!(core.can_ask_manager("refunds.create".into()));
        assert!(
            !core.can_ask_manager("orders.create".into()),
            "held, so nothing to ask"
        );
        assert!(!core.can("no.such.capability".into()));
        assert_eq!(core.capabilities().len(), 3);
    }

    #[test]
    fn capabilities_fall_back_to_the_legacy_grid_on_an_older_backend() {
        let core = offline_core_with_bundle();
        let row = serde_json::json!({"id": TELLER_BB, "user_id": TELLER_BB, "name": "Sara",
            "role": "teller", "is_active": true, "permissions": ["orders:create", "tills:create"]});
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                    rusqlite::params![BRANCH_1, TELLER_BB, row.to_string()],
                )?;
                Ok(())
            })
            .unwrap();
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(core.can("till.open".into()), "legacy cell tills:create");
        assert!(!core.can("orders.void".into()));
        // No legacy cell: the teller kind's registry default.
        assert!(core.can("pos.sign_in".into()));
        assert!(!core.can("till.force_close".into()));
    }

    #[test]
    fn nothing_loaded_means_only_plain_selling() {
        let core = offline_core_with_bundle();
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(core.can("orders.create".into()));
        assert!(core.can("payments.take".into()));
        assert!(!core.can("refunds.create".into()));
        assert!(!core.can("pos.sign_in".into()), "unknown means no");
    }

    #[test]
    fn unlock_offline_no_prior_token_holds_quietly() {
        let core = offline_core_with_bundle();
        // No prior session/token at all (a genuine first offline unlock).
        core.unlock_offline("Sara".into(), "1234".into(), BRANCH_1.into())
            .unwrap();
        assert!(!core.api.has_bearer(), "no token to use");
        assert!(!core
            .borrowed_token
            .load(std::sync::atomic::Ordering::Relaxed));
        assert!(
            !core.sync_status().auth_paused,
            "no banner on a fresh offline unlock (nothing expired)"
        );
    }

    // ── The CURRENT release's /sync/replay envelopes (madar-shared S2) ─────
    //
    // One queued op of every kind, built into its envelope by the real
    // `replay_envelope`, must decode as madar-shared's `madar_sync::replay::
    // ReplayOp` (the shape the server accepts) — and the committed fixture
    // (`madar_sync::vectors::REPLAY_CURRENT`, which the backend's CI
    // deserializes into its own `ReplayOp`) must be what this release writes,
    // op for op and field for field. Regenerate it into the madar-shared
    // checkout beside this one (or `$MADAR_SHARED_DIR`):
    //
    //   MADAR_WRITE_REPLAY_FIXTURE=1 cargo test -p madar-core replay_fixture
    //
    // The typed commands are this core's own payload structs; the request
    // bodies the core builds as JSON elsewhere (a customer, the floor ops, a
    // booking seat, a waste, a staff drink, a spot view) mirror those builders.

    /// Every field name of a JSON object, recursively as `a.b.c` paths — the
    /// shape an envelope has, without the values that differ run to run.
    fn shape_of(v: &serde_json::Value, at: &str, out: &mut std::collections::BTreeSet<String>) {
        if let serde_json::Value::Object(m) = v {
            for (k, x) in m {
                let p = if at.is_empty() {
                    k.clone()
                } else {
                    format!("{at}.{k}")
                };
                out.insert(p.clone());
                shape_of(x, &p, out);
            }
        }
    }

    #[tokio::test]
    async fn replay_fixture() {
        use madar_api::models;
        let core = draining_core("http://127.0.0.1:9".into()).await;
        let u = |n: u64| format!("00000000-0000-4000-8000-{n:012}");
        let uu = |n: u64| uuid::Uuid::parse_str(&u(n)).unwrap();
        let (teller, branch, device, till) = (u(1), u(2), u(3), u(4));
        let at = "2026-09-24T09:00:00+00:00";
        let when = || {
            Some(Some(time_compat::serde_text(
                madar_time::wire::parse_rfc3339(at).unwrap(),
            )))
        };
        let json = |v: serde_json::Value| v.to_string();
        let ser = |v: &dyn erased::Ser| v.to_json();

        let mut open = models::OpenTillRequest::new(50_000);
        open.opened_at = when();
        let mut order = models::CreateOrderRequest::new(uu(2), vec![], "Cash".into(), uu(4));
        order.idempotency_key = Some(Some(uu(10)));
        order.created_at = when();
        let mut void = models::VoidOrderRequest::new("wrong_order".into());
        void.voided_at = when();
        let refund = models::CreateRefundRequest::new(
            1000,
            "Cash".into(),
            uu(11),
            models::RefundReason::Goodwill,
        );
        let award = models::AwardRequest::new(uu(2));
        let mut cash = models::CashMovementRequest::new(-2000, "to the safe".into());
        cash.created_at = when();
        let fire = models::CreateOpenTicketRequest::new(uu(2), vec![]);
        let round = models::AddRoundRequest::new(vec![]);
        // As the till settles a bill today: when it was paid (SYNC-1) and
        // the change the drawer handed back (TILL-7).
        let mut settle = models::SettleOpenTicketRequest::new("Cash".into(), uu(4));
        settle.settled_at = when();
        settle.change_given = Some(Some(500));
        let void_ticket = models::VoidOpenTicketRequest::new();

        let ops: Vec<(&str, String)> = vec![
            (
                "open_till",
                ser(&till::OpenTillCommand {
                    branch_id: branch.clone(),
                    device_id: device.clone(),
                    device_code: "36B".into(),
                    verification: "server".into(),
                    request: open,
                }),
            ),
            (
                "close_till",
                ser(&till::CloseTillCommand {
                    till_id: till.clone(),
                    device_id: Some(device.clone()),
                    request: models::CloseTillRequest::new(48_000),
                }),
            ),
            (
                "create_order",
                ser(&checkout::CheckoutCommand {
                    request: order,
                    device: Some(checkout::OrderDeviceStamp {
                        device_id: device.clone(),
                        device_code: "36B".into(),
                        order_number: 12,
                        verification: "server".into(),
                    }),
                    started_by: None,
                    approval: None,
                }),
            ),
            (
                "void_order",
                ser(&orders::VoidOrderCommand {
                    order_id: u(11),
                    request: void,
                    approval: None,
                }),
            ),
            (
                "create_customer",
                json(
                    serde_json::json!({ "id": u(12), "name": "Mona", "phone": "201001234567", "branch_id": branch }),
                ),
            ),
            // A customer edited at the till (`update_customer`, the Customers
            // tab): the payload `customers::update_customer` queues.
            (
                "update_customer",
                json(
                    serde_json::json!({ "customer_id": u(12), "edit_id": u(45), "branch_id": branch,
                "edited_at": at, "request": { "name": "Mona Adel", "phone": "201001234568" } }),
                ),
            ),
            (
                "attach_customer",
                json(serde_json::json!({ "order_id": u(11), "customer_id": u(12) })),
            ),
            (
                "set_ticket_customer",
                json(serde_json::json!({ "ticket_id": u(13), "customer_id": u(12) })),
            ),
            (
                "record_waste",
                json(serde_json::json!({ "request": {
                "id": u(14), "branch_id": branch, "subject_kind": "ingredient", "subject_id": u(15),
                "size_label": null, "quantity": 250.0, "unit": "ml", "reason": "spoiled", "note": null,
                "occurred_at": at, "device_id": device, "till_id": till }, "approval": null })),
            ),
            (
                "record_staff_drink",
                json(serde_json::json!({ "request": {
                "id": u(16), "branch_id": branch, "till_id": till, "menu_item_id": u(17),
                "item_name": "Latte", "size_label": "M", "quantity": 1, "note": "Omar", "recorded_at": at } })),
            ),
            (
                "order_flow_event",
                json(
                    serde_json::json!({ "branch_id": branch, "event_id": u(41), "action": "hand_over",
                "unit_id": u(42), "track_token": null, "at": at }),
                ),
            ),
            (
                "award_loyalty_points",
                ser(&loyalty::AwardCommand { request: award }),
            ),
            (
                "refund_order",
                ser(&orders::RefundOrderCommand {
                    request: refund,
                    approval: None,
                }),
            ),
            (
                "spot_report_view",
                ser(&cash_spot::SpotViewCommand {
                    till_id: till.clone(),
                    device_id: Some(device.clone()),
                    request: serde_json::json!({ "id": u(18), "printed": false, "viewed_at": at }),
                    approval: None,
                }),
            ),
            (
                "cash_movement",
                ser(&till::CashMovementCommand {
                    till_id: till.clone(),
                    device_id: Some(device.clone()),
                    request: cash,
                }),
            ),
            (
                "open_ticket",
                ser(&tickets::FireTicketCommand {
                    ticket_id: u(13),
                    request: fire,
                }),
            ),
            (
                "ticket_add_round",
                ser(&tickets::AddRoundCommand {
                    ticket_id: u(13),
                    round_id: u(19),
                    request: round,
                }),
            ),
            (
                "settle_open_ticket",
                ser(&tickets::SettleTicketCommand {
                    ticket_id: u(13),
                    request: settle,
                    approval: None,
                }),
            ),
            (
                "void_ticket",
                ser(&tickets::VoidTicketCommand {
                    ticket_id: u(13),
                    request: void_ticket.clone(),
                    approval: None,
                }),
            ),
            (
                "void_ticket_line",
                ser(&tickets::VoidTicketLineCommand {
                    ticket_id: u(13),
                    item_id: u(20),
                    request: void_ticket,
                    approval: None,
                }),
            ),
            (
                "bump_kitchen",
                ser(&kds::BumpCommand {
                    item_id: u(21),
                    dish: None,
                }),
            ),
            (
                "unbump_kitchen",
                ser(&kds::BumpCommand {
                    item_id: u(21),
                    dish: None,
                }),
            ),
            (
                "send_cart_to_kitchen",
                json(serde_json::json!({
                    "branch_id": branch, "cart_key": u(22), "kitchen_ref": null, "sent_at": at,
                    "lines": [{ "menu_item_id": u(23), "name": "Latte", "qty": 1, "size_label": null, "modifiers": [], "notes": null }]
                })),
            ),
            (
                "swap_tables",
                ser(&held::SwapCommand {
                    bills: Default::default(),
                    // The swap's own id rides the request (SYNC-2).
                    request: serde_json::json!({ "branch_id": branch, "table_a": u(22), "table_b": u(23), "id": u(26) }),
                }),
            ),
            (
                "create_table_transfer",
                ser(&held::CreateTransferCommand {
                    transfer_id: u(24),
                    request: serde_json::json!({ "id": u(24), "branch_id": branch, "occupant_kind": "ticket", "occupant_id": u(13), "target_table_id": u(23) }),
                }),
            ),
            (
                "cancel_table_transfer",
                ser(&held::TransferOpCommand {
                    transfer_id: u(24),
                    request: serde_json::json!({}),
                }),
            ),
            (
                "fulfill_table_transfer",
                ser(&held::TransferOpCommand {
                    transfer_id: u(24),
                    request: serde_json::json!({ "table_id": u(23) }),
                }),
            ),
            (
                "clear_table",
                ser(&held::TableStateCommand {
                    table_id: u(22),
                    request: serde_json::json!({}),
                }),
            ),
            (
                "hold_table",
                ser(&held::TableStateCommand {
                    table_id: u(22),
                    request: serde_json::json!({}),
                }),
            ),
            (
                "release_table",
                ser(&held::TableStateCommand {
                    table_id: u(22),
                    request: serde_json::json!({ "bus": true }),
                }),
            ),
            (
                "set_table_stay",
                ser(&held::TableStateCommand {
                    table_id: u(22),
                    request: serde_json::json!({
                        "id": u(27), "set_at": "2026-09-24T09:00:00Z", "end_at": "2026-09-24T10:30:00Z"
                    }),
                }),
            ),
            (
                "seat_booking",
                ser(&bookings::SeatBookingCommand {
                    booking_id: u(25),
                    request: serde_json::json!({
                        "table_ids": [u(22)], "seated_at": "2026-09-24T09:00:00Z"
                    }),
                    gone_bills: Vec::new(),
                }),
            ),
            (
                "unseat_booking",
                ser(&bookings::UnseatBookingCommand {
                    booking_id: u(25),
                    request: serde_json::json!({ "keep_table": true }),
                    freed: Vec::new(),
                    back_to: vec![u(22)],
                    gone_bills: Vec::new(),
                }),
            ),
            (
                "booking_arrived",
                ser(&bookings::SeatBookingCommand {
                    booking_id: u(25),
                    request: serde_json::json!({ "arrived_at": "2026-09-24T09:00:00Z" }),
                    gone_bills: Vec::new(),
                }),
            ),
            (
                "no_show_booking",
                ser(&bookings::NoShowBookingCommand { booking_id: u(25) }),
            ),
            // The till's "Open drawer" record (`record_drawer_open`) and the
            // record of a refused sale thrown away (`discard_record`).
            (
                "drawer_opened",
                json(serde_json::json!({ "till_id": till, "device_id": device,
                "request": { "id": u(43), "opened_at": at, "device_id": device } })),
            ),
            (
                "record_discard",
                json(
                    serde_json::json!({ "branch_id": branch, "approval": null, "request": {
                "id": u(44), "op_type": "create_order", "capability": "orders.create",
                "amount_minor": 1000, "last_error": "refused", "envelope": null,
                "till_id": till, "subject_id": null, "discarded_at": at } }),
                ),
            ),
        ];

        let kinds_built: std::collections::BTreeSet<&str> = ops.iter().map(|(k, _)| *k).collect();
        let mut envelopes = Vec::new();
        for (op_type, payload) in ops {
            let item = store::OutboxItem {
                seq: 0,
                id: op_type.into(),
                op_type: op_type.into(),
                idempotency_key: op_type.into(),
                payload,
                event_at: at.into(),
                status: "pending".into(),
                attempts: 0,
                last_error: None,
                server_id: None,
                depends_on_seq: None,
                next_attempt_at: 0,
                user_id: Some(teller.clone()),
                clock_offset_ms: None,
                till_id: Some(till.clone()),
                device_id: Some(device.clone()),
                entity_type: None,
                entity_id: None,
                enq_wall_ms: None,
                enq_boot_ms: None,
            };
            let (env, _) = match core.replay_envelope(&item) {
                Ok(x) => x,
                Err(_) => panic!("{op_type}: no envelope"),
            };
            let parsed: madar_sync::replay::ReplayOp = serde_json::from_value(env.clone())
                .unwrap_or_else(|e| {
                    panic!("{op_type}: madar-shared cannot read the envelope: {e}\n{env}")
                });
            assert_eq!(parsed.op(), env["op"].as_str().unwrap(), "{op_type}");
            envelopes.push(env);
        }
        let ops_sent: std::collections::BTreeSet<&str> = envelopes
            .iter()
            .map(|e| e["op"].as_str().unwrap())
            .collect();
        for op in madar_sync::replay::OPS {
            assert!(ops_sent.contains(op), "the fixture lacks {op}");
        }
        // And the other way round: every kind `replay_envelope` can send is in
        // this fixture. The server's tests/late_and_twice_tests.rs sends each
        // of madar-shared's ops late and twice, so a kind missing here would
        // be missing there too.
        let source = include_str!("lib.rs");
        let sends = source
            .split_once("let (mut envelope, idem) = match item.op_type.as_str() {")
            .and_then(|(_, rest)| rest.split_once("other => return Err"))
            .unwrap()
            .0;
        // Old names of two kinds, and a LAN copy of another kind.
        const NOT_OWN: [&str; 3] = ["open_shift", "close_shift", "lan_mirror"];
        for arm in sends.lines().filter(|l| l.starts_with("            \"")) {
            let names = arm.split("=>").next().unwrap();
            for kind in names.split('"').skip(1).step_by(2) {
                assert!(
                    NOT_OWN.contains(&kind) || kinds_built.contains(kind),
                    "replay_envelope sends {kind}: add one to `ops` above, then give it a case in the \
                     server's tests/late_and_twice_tests.rs"
                );
            }
        }

        // The device id is this install's; pin the file to a fixed one.
        let lan = core.lan_device_id();
        let mut doc = serde_json::json!({
            "about": "One /sync/replay envelope per op, as the CURRENT madar-core writes them \
                      (madar-core lib.rs replay_fixture). The backend deserializes every one.",
            "envelopes": envelopes,
        });
        let text = serde_json::to_string_pretty(&doc)
            .unwrap()
            .replace(&lan, &device)
            + "\n";
        doc = serde_json::from_str(&text).unwrap();
        if std::env::var("MADAR_WRITE_REPLAY_FIXTURE").is_ok() {
            let shared = std::env::var("MADAR_SHARED_DIR").unwrap_or_else(|_| {
                concat!(env!("CARGO_MANIFEST_DIR"), "/../../../../madar-shared").into()
            });
            std::fs::write(
                std::path::Path::new(&shared).join("crates/madar-sync/vectors/replay_current.json"),
                &text,
            )
            .unwrap();
            return;
        }
        let committed: serde_json::Value =
            serde_json::from_str(madar_sync::vectors::REPLAY_CURRENT).unwrap();
        let by_op = |d: &serde_json::Value| -> std::collections::BTreeMap<String, std::collections::BTreeSet<String>> {
            d["envelopes"]
                .as_array()
                .unwrap()
                .iter()
                .map(|e| {
                    let mut shape = std::collections::BTreeSet::new();
                    shape_of(e, "", &mut shape);
                    (e["op"].as_str().unwrap().to_string(), shape)
                })
                .collect()
        };
        // Additive fields this release sends that madar-shared's committed
        // fixture does not have yet, as `(op, path)` (follow-up: regenerate it
        // with MADAR_WRITE_REPLAY_FIXTURE before the next madar-shared tag).
        // Empty since the sweep's regeneration (T9, 2026-12-12). Every other
        // difference fails.
        const NOT_YET_SHARED: &[(&str, &str)] = &[];
        let committed_shapes = by_op(&committed);
        let mut ours = by_op(&doc);
        for (op, path) in NOT_YET_SHARED {
            let shared_has = committed_shapes.get(*op).is_some_and(|s| s.contains(*path));
            if let (false, Some(shape)) = (shared_has, ours.get_mut(*op)) {
                shape.remove(*path);
            }
        }
        assert_eq!(
            committed_shapes,
            ours,
            "this release's replay envelopes changed shape: regenerate madar-shared's replay_current.json"
        );
    }

    // ── Sweep 2026-12-11, settle track: what a queued settle says ──────────

    const S_BILL: &str = "00000000-0000-0000-0000-0000000005f1";
    const S_TILL: &str = "00000000-0000-0000-0000-0000000005c0";
    const S_CASH: &str = "00000000-0000-0000-0000-00000000c001";
    const S_CARD: &str = "00000000-0000-0000-0000-00000000c002";

    /// A table bill the server priced at `total` (no tax, no service), and a
    /// cash and a card method on this till.
    fn seed_priced_bill(core: &MadarCore, total: i64) {
        core.store
            .kv_put(
                menu::K_PAYMENT_METHODS,
                &serde_json::json!([
                    {"id": S_CASH, "name": "Cash", "is_cash": true, "is_active": true},
                    {"id": S_CARD, "name": "Card", "is_cash": false, "is_active": true}
                ])
                .to_string(),
            )
            .unwrap();
        let bill: madar_api::models::OpenTicketView = serde_json::from_value(serde_json::json!({
            "id": S_BILL,
            "branch_id": "00000000-0000-0000-0000-000000000001",
            "status": "open", "ready": false,
            "opened_by": "00000000-0000-0000-0000-0000000000bb",
            "subtotal": total, "opened_at": "2026-09-13T18:05:00+00:00", "items": [],
            "bill": {
                "subtotal": total, "discount_amount": 0, "service_charge_amount": 0,
                "tax_amount": 0, "tax_inclusive": false, "total": total,
                "tax_rate": 0.0, "service_charge_rate": 0.0, "service_charge_taxable": true
            }
        }))
        .unwrap();
        let branch = core.session_branch_id().unwrap();
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT OR REPLACE INTO sync_rows(type,id,branch_id,seq,data) VALUES('open_ticket',?1,?2,1,?3)",
                    rusqlite::params![S_BILL, branch, serde_json::to_string(&bill)?],
                )?;
                Ok(())
            })
            .unwrap();
    }

    async fn settle_cash(core: &MadarCore, tendered: Option<i64>, tip: Option<i64>) {
        core.settle_ticket(
            S_BILL.into(),
            S_TILL.into(),
            S_CASH.into(),
            tendered,
            tip,
            tip.map(|_| S_CASH.to_string()),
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
        )
        .await
        .unwrap();
    }

    fn queued_settle(core: &MadarCore) -> (store::OutboxItem, tickets::SettleTicketCommand) {
        let item = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|i| i.op_type == "settle_open_ticket")
            .expect("a queued settle");
        let cmd = serde_json::from_str(&item.payload).unwrap();
        (item, cmd)
    }

    /// MadarRust T1b, R4-S1: every op that carries an approval names the till
    /// that rang it WHERE THE SERVER READS IT (`ReplayOp::device_hint`), in the
    /// envelope this core builds from what its own actions queued. A LAN peer
    /// relays that envelope as built, so the approval the till took holds on
    /// the relayed copy. A bill's void (queued as `void_ticket`) and a refund
    /// did not name it.
    ///
    /// `MADAR_WRITE_RELAY_FIXTURE=<path>` writes these envelopes for the
    /// server's test (MadarRust `tests/fixtures/core_relay_envelopes.json`).
    #[tokio::test]
    async fn every_approval_carrying_envelope_names_its_till_where_the_server_reads_it() {
        use crate::trust_tests::approval;
        let core = signed_in_offline_core().await;
        let dev = core.lan_device_id();
        let u = |n: u64| format!("00000000-0000-4000-8000-{n:012}");
        seed_priced_bill(&core, 20_000);
        core.open_till(50_000, None).await.unwrap();
        // A sale, a bill settled, a sale voided, a sale refunded, a bill
        // voided, a line taken off, a spot look and a refused sale thrown
        // away: each by the till's own action, with a manager's approval where
        // one is asked.
        core.cart_add(None, u(36), "Tea".into(), 3_000).unwrap();
        core.checkout(
            None,
            checkout::CheckoutInput {
                sold_by: None,
                serve_split: None,
                payment_method_id: S_CASH.into(),
                amount_tendered_minor: 10_000,
                tip_minor: 0,
                tip_payment_method_id: None,
                customer_name: None,
                notes: None,
                splits: vec![],
                loyalty_customer_id: None,
                dine_in: false,
                customer_id: None,
                loyalty_redemptions: vec![],
            },
        )
        .await
        .unwrap();
        settle_cash(&core, Some(20_000), None).await;
        let reason = |r: &str| r.to_string();
        core.void_order_approved(
            u(30),
            reason("customer_request"),
            None,
            true,
            Some(approval("orders.void")),
        )
        .await
        .unwrap();
        let refund = Some(approval("refunds.create"));
        core.refund_order_approved(
            u(31),
            20,
            "Cash".into(),
            reason("quality_issue"),
            None,
            refund,
        )
        .await
        .unwrap();
        core.void_ticket(
            u(33),
            Some("wrong_order".into()),
            Some(approval("tickets.void")),
        )
        .await
        .unwrap();
        core.void_ticket_line(
            u(34),
            u(35),
            Some("quality_issue".into()),
            Some(approval("tickets.void")),
        )
        .await
        .unwrap();
        // The unlock `approve_cash_spot` keeps until the look spends it.
        let unlock = approval("till.cash_spot_check");
        core.store
            .kv_put(
                &format!("cash_spot:approval:{}", unlock.id),
                &serde_json::to_string(&unlock).unwrap(),
            )
            .unwrap();
        core.cash_spot_view(Some(unlock)).await.unwrap();
        let dead = u(39);
        let seq = core
            .store
            .enqueue(&store::NewOutboxOp {
                id: dead.clone(),
                op_type: "create_order".into(),
                idempotency_key: dead.clone(),
                payload:
                    serde_json::json!({ "request": { "branch_id": core.session_branch_id().unwrap(),
                    "total_amount": 500, "payment_method": "Cash", "items": [] } })
                    .to_string(),
                event_at: "2026-12-12T09:00:00Z".into(),
                user_id: core.current_session().map(|s| s.user_id),
                ..Default::default()
            })
            .unwrap();
        core.store.mark_dead(seq, "the till was closed").unwrap();
        core.discard_outbox_item(dead, Some(approval("approvals.review")))
            .unwrap();

        let mut envelopes = Vec::new();
        for op_type in [
            "create_order",
            "settle_open_ticket",
            "void_order",
            "refund_order",
            "void_ticket",
            "void_ticket_line",
            "spot_report_view",
            "record_discard",
        ] {
            let item = core
                .store
                .list_active()
                .unwrap()
                .into_iter()
                .find(|i| i.op_type == op_type)
                .unwrap_or_else(|| panic!("{op_type} queued"));
            let (env, _) = core
                .replay_envelope(&item)
                .unwrap_or_else(|_| panic!("{op_type} builds"));
            let named = match env["op"].as_str().unwrap() {
                "refund_order" | "record_waste" | "record_staff_drink" => {
                    &env["request"]["device_id"]
                }
                _ => &env["device_id"],
            };
            assert_eq!(named, &serde_json::json!(dev), "{op_type}: {env}");
            envelopes.push(env);
        }
        // A refund queued before this release named no till: its envelope
        // names it now.
        let mut old = core
            .store
            .list_active()
            .unwrap()
            .into_iter()
            .find(|i| i.op_type == "refund_order")
            .unwrap();
        let mut cmd: serde_json::Value = serde_json::from_str(&old.payload).unwrap();
        cmd["request"].as_object_mut().unwrap().remove("device_id");
        old.payload = cmd.to_string();
        let (env, _) = core
            .replay_envelope(&old)
            .unwrap_or_else(|_| panic!("old refund builds"));
        assert_eq!(env["request"]["device_id"], serde_json::json!(dev));

        if let Ok(path) = std::env::var("MADAR_WRITE_RELAY_FIXTURE") {
            let doc = serde_json::json!({
                "about": "Approval-carrying /sync/replay envelopes exactly as madar-core builds them \
                          from what its own actions queued (madar-core lib.rs, \
                          every_approval_carrying_envelope_names_its_till_where_the_server_reads_it). \
                          The server test swaps in real ids and a server-minted token; the till's \
                          device stays where the core put it.",
                "device_id": dev,
                "envelopes": envelopes,
            });
            std::fs::write(path, serde_json::to_string_pretty(&doc).unwrap() + "\n").unwrap();
        }
    }

    /// A queued refund's `issued_at` is re-based for clock skew like every
    /// other queued stamp (sweep sync, unconfirmed item): it was the one left out.
    #[tokio::test]
    async fn a_queued_refund_is_rebased_like_every_other_stamp() {
        let core = signed_in_offline_core().await;
        let mut request = madar_api::models::CreateRefundRequest::new(
            1000,
            "Cash".into(),
            uuid::Uuid::nil(),
            madar_api::models::RefundReason::CustomerRequest,
        );
        request.issued_at = Some(Some("2026-09-13T18:00:00Z".into()));
        let item = store::OutboxItem {
            seq: 1,
            id: "refund-1".into(),
            op_type: "refund_order".into(),
            idempotency_key: "refund-1".into(),
            payload: serde_json::to_string(&orders::RefundOrderCommand {
                request,
                approval: None,
            })
            .unwrap(),
            event_at: "2026-09-13T18:00:00Z".into(),
            status: "pending".into(),
            attempts: 0,
            last_error: None,
            server_id: None,
            depends_on_seq: None,
            next_attempt_at: 0,
            user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
            // Stamped when the till was an hour behind the server; it now knows.
            clock_offset_ms: Some(-3_600_000),
            till_id: None,
            device_id: None,
            entity_type: None,
            entity_id: None,
            enq_wall_ms: None,
            enq_boot_ms: None,
        };
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        assert_eq!(
            env["request"]["issued_at"]
                .as_str()
                .and_then(time_compat::api_instant),
            time_compat::api_instant("2026-09-13T19:00:00Z")
        );
    }

    /// The same for the acts queued as plain JSON: a look at the cash and its
    /// print, a press of Open drawer, a discarded sale. Unknown skew: as queued.
    #[tokio::test]
    async fn queued_looks_drawer_opens_and_discards_are_rebased_too() {
        let core = signed_in_offline_core().await;
        let at = "2026-09-13T18:00:00Z";
        for (op, keys) in [
            ("spot_report_view", &["viewed_at", "printed_at"][..]),
            ("drawer_opened", &["opened_at"]),
            ("record_discard", &["discarded_at"]),
        ] {
            for (offset, sent) in [(None, at), (Some(-3_600_000), "2026-09-13T19:00:00Z")] {
                let mut request = serde_json::json!({ "id": "x" });
                keys.iter().for_each(|k| request[*k] = at.into());
                let item = store::OutboxItem {
                    seq: 1,
                    id: "x".into(),
                    op_type: op.into(),
                    idempotency_key: "x".into(),
                    payload: serde_json::json!({ "till_id": "t", "request": request }).to_string(),
                    event_at: at.into(),
                    status: "pending".into(),
                    attempts: 0,
                    last_error: None,
                    server_id: None,
                    depends_on_seq: None,
                    next_attempt_at: 0,
                    user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
                    clock_offset_ms: offset,
                    till_id: None,
                    device_id: None,
                    entity_type: None,
                    entity_id: None,
                    enq_wall_ms: None,
                    enq_boot_ms: None,
                };
                let (env, _) = core
                    .replay_envelope(&item)
                    .unwrap_or_else(|_| panic!("envelope"));
                for key in keys {
                    assert_eq!(env["request"][*key], sent, "{op} {key}");
                }
            }
        }
    }

    /// TILL-7: a cash tip on a table bill is a tip, not change. 200.00 bill,
    /// 20.00 cash tip, 250.00 handed over: 30.00 back, and the settle says so
    /// (the server used to derive `tendered − total` = 50.00 "change").
    #[tokio::test]
    async fn a_cash_tip_on_a_bill_is_not_sent_as_change() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 20_000);
        settle_cash(&core, Some(25_000), Some(2_000)).await;
        let (_, cmd) = queued_settle(&core);
        assert_eq!(cmd.request.amount_tendered.flatten(), Some(25_000));
        assert_eq!(cmd.request.total_amount.flatten(), Some(20_000));
        assert_eq!(cmd.request.change_given.flatten(), Some(3_000));
    }

    /// TILL-1: the Charge sheet froze the bill at 200.00; a round fired on
    /// another device moved it to 250.00 before the tap. The settle is
    /// refused (nothing queued) instead of booking 250.00 against the 200.00
    /// the drawer took; at the figure the bill really is, it goes through.
    #[tokio::test]
    async fn a_bill_that_moved_under_the_charge_sheet_is_not_settled_blind() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 25_000);
        let settle = |expected: i64| {
            core.settle_ticket_split(
                S_BILL.into(),
                S_TILL.into(),
                S_CASH.into(),
                Some(expected),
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
                Some(expected),
            )
        };
        let err = settle(20_000).await.unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { field, .. } if field == "bill_changed"),
            "{err:?}"
        );
        assert!(core.store.pending().unwrap().is_empty(), "nothing queued");
        settle(25_000).await.unwrap();
        let (_, cmd) = queued_settle(&core);
        assert_eq!(cmd.request.total_amount.flatten(), Some(25_000));
    }

    /// N2: a bill whose discount is a PRESET (an id, no typed fields) is the
    /// server's bill at Charge; the "bill changed" check used to re-price it
    /// without the discount and refuse it on every tap.
    #[tokio::test]
    async fn a_bill_with_a_preset_discount_is_not_refused_as_changed() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 18_000);
        let preset = "00000000-0000-0000-0000-0000000000d5";
        core.store
            .kv_put(
                menu::K_DISCOUNTS,
                &serde_json::json!([{
                    "id": preset, "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "name": "Ten off", "dtype": "percentage", "value": 10, "is_active": true,
                    "name_translations": {}, "value_rate": 0.10,
                    "created_at": "2026-09-01T00:00:00Z", "updated_at": "2026-09-01T00:00:00Z"
                }])
                .to_string(),
            )
            .unwrap();
        let branch = core.session_branch_id().unwrap();
        core.store
            .with_conn(|c| {
                let data: String =
                    c.query_row("SELECT data FROM sync_rows WHERE id=?1", [S_BILL], |r| {
                        r.get(0)
                    })?;
                let mut v: serde_json::Value = serde_json::from_str(&data)?;
                v["discount_id"] = serde_json::json!(preset);
                v["subtotal"] = serde_json::json!(20_000);
                v["bill"]["subtotal"] = serde_json::json!(20_000);
                v["bill"]["discount_amount"] = serde_json::json!(2_000);
                c.execute(
                    "UPDATE sync_rows SET data=?1 WHERE id=?2 AND branch_id=?3",
                    rusqlite::params![v.to_string(), S_BILL, branch],
                )?;
                Ok(())
            })
            .unwrap();
        // What the Charge check compares with the sheet: the server's 180.00,
        // as is, and — re-priced (here: waiving a service charge of nothing) —
        // under the PRESET's 10%, not as an undiscounted 200.00.
        let as_is = core
            .bill_with_rewards(S_BILL.into(), vec![], None, None, false)
            .unwrap()
            .unwrap();
        assert_eq!(as_is.total_minor, 18_000);
        let repriced = core
            .bill_with_rewards(S_BILL.into(), vec![], None, None, true)
            .unwrap()
            .unwrap();
        assert_eq!(
            (repriced.discount_minor, repriced.total_minor),
            (2_000, 18_000)
        );
    }

    /// SYNC-1: a settle says when the bill was paid, and the drain re-bases it
    /// for clock skew like a sale's `created_at` — it is not booked at the
    /// moment the queue happens to drain.
    #[tokio::test]
    async fn an_offline_settle_carries_the_moment_it_was_paid() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 20_000);
        let before = core.corrected_now();
        settle_cash(&core, Some(20_000), None).await;
        let (item, cmd) = queued_settle(&core);
        let paid = cmd
            .request
            .settled_at
            .clone()
            .flatten()
            .and_then(|t| time_compat::api_instant(&t))
            .expect("settled_at sent");
        assert!(paid >= before - madar_time::Duration::seconds(1) && paid <= core.corrected_now());
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        let sent = env["request"]["settled_at"]
            .as_str()
            .and_then(time_compat::api_instant);
        assert_eq!(sent, Some(paid), "no skew to re-base: the same instant");
    }

    /// SETTLE-F2: a settle an older build queued (no `settled_at`, before
    /// SYNC-1) and a newer build drains says when the bill was paid: its
    /// outbox `event_at`, the same `corrected_now()` instant. A stamp the
    /// server would refuse as from the future never goes: it is the drain's
    /// moment (or left off), as it always was.
    #[tokio::test]
    async fn an_older_builds_queued_settle_says_when_the_bill_was_paid() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 20_000);
        settle_cash(&core, Some(20_000), None).await;
        let (mut item, mut cmd) = queued_settle(&core);
        // What a 0.19–0.23 till queued: the same command, no `settled_at`.
        cmd.request.settled_at = None;
        item.payload = serde_json::to_string(&cmd).unwrap();
        item.clock_offset_ms = None;
        let paid = core.corrected_now() - madar_time::Duration::hours(2);
        item.event_at = paid.rfc3339();
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        let sent = env["request"]["settled_at"]
            .as_str()
            .and_then(time_compat::api_instant);
        assert_eq!(
            sent,
            Some(paid),
            "the bill was paid two hours ago, not at the drain"
        );

        // A till clock an hour fast with no skew known: never sent as a time
        // the server would refuse as from the future. Since SYNC-U1's cap
        // (`rebase_delta`: no op is stamped after the moment it is sent) the
        // stamp is the drain's moment, which is what leaving it off gave.
        item.event_at = (core.corrected_now() + madar_time::Duration::hours(1)).rfc3339();
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        let sent = env["request"]["settled_at"]
            .as_str()
            .and_then(time_compat::api_instant);
        assert!(
            sent.is_none_or(|t| t <= core.corrected_now() + madar_time::Duration::minutes(1)),
            "a future stamp would be refused: {env}"
        );
    }

    /// A till whose session the server has refused takes no money for a bill
    /// either, as it rings no counter sale. Offline it takes both.
    #[tokio::test]
    async fn a_bill_is_not_charged_on_a_till_the_server_signed_out() {
        use std::sync::atomic::Ordering::Relaxed;
        let core = draining_core("http://127.0.0.1:1".into()).await;
        seed_priced_bill(&core, 20_000);
        core.auth_paused.store(true, Relaxed);
        core.set_online(true);
        let charge = || {
            core.settle_ticket(
                S_BILL.into(),
                S_TILL.into(),
                S_CASH.into(),
                Some(20_000),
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
            )
        };
        let refused = charge().await;
        assert!(
            matches!(&refused, Err(CoreError::Unauthenticated { .. })),
            "{refused:?}"
        );
        assert!(core.store.pending().unwrap().is_empty(), "nothing queued");
        core.set_online(false);
        charge().await.expect("offline there is nobody to ask");
        queued_settle(&core);
    }

    /// SYNC-5: a settle waits for its own bill's rounds and line voids still
    /// on their way; overtaking one booked a bill without it.
    #[tokio::test]
    async fn a_settle_waits_behind_its_bills_queued_round() {
        let core = signed_in_offline_core().await;
        seed_priced_bill(&core, 20_000);
        let round_seq = core
            .store
            .enqueue(&store::NewOutboxOp {
                id: "round-1".into(),
                op_type: "ticket_add_round".into(),
                idempotency_key: "round-1".into(),
                payload: serde_json::json!({ "ticket_id": S_BILL, "round_id": "round-1", "request": { "items": [] } })
                    .to_string(),
                event_at: core.corrected_now().rfc3339(),
                ..Default::default()
            })
            .unwrap();
        // Another bill's round is no reason to wait.
        core.store
            .enqueue(&store::NewOutboxOp {
                id: "round-2".into(),
                op_type: "ticket_add_round".into(),
                idempotency_key: "round-2".into(),
                payload: serde_json::json!({ "ticket_id": "other", "round_id": "round-2", "request": { "items": [] } })
                    .to_string(),
                event_at: core.corrected_now().rfc3339(),
                ..Default::default()
            })
            .unwrap();
        settle_cash(&core, Some(20_000), None).await;
        let (item, _) = queued_settle(&core);
        assert!(core.store.must_wait(&item).unwrap(), "behind its own round");
        // The round dies after the settle was queued (B1): the settle goes.
        core.store.mark_dead(round_seq, "409").unwrap();
        assert!(
            !core.store.must_wait(&item).unwrap(),
            "a dead round holds nothing"
        );
    }

    /// TILL-5: a sale that has given money back is not voided here (the server
    /// refuses it with ORDER_REFUNDED); nothing is queued or taken off.
    #[tokio::test]
    async fn a_refunded_sale_is_not_voided() {
        let core = signed_in_offline_core().await;
        let order = "00000000-0000-0000-0000-0000000000d1";
        core.store
            .with_conn(|c| {
                c.execute(
                    "INSERT INTO ledger_refunds(rkey, order_id, till_id, amount, method, is_cash, issued_at, raw, origin, local_updated_at) \
                     VALUES('r-1', ?1, ?2, 3000, 'Cash', 1, '2026-09-13T18:05:00+00:00', '{}', 'local', 0)",
                    rusqlite::params![order, S_TILL],
                )?;
                Ok(())
            })
            .unwrap();
        let err = core
            .void_order_approved(order.into(), "customer_request".into(), None, true, None)
            .await
            .unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { detail, .. } if detail.contains("refund")),
            "{err:?}"
        );
        assert!(core.store.pending().unwrap().is_empty(), "nothing queued");
    }

    /// SYNC-2: a swap names itself, so a resend after a lost answer cannot
    /// swap the parties back; one queued before carries its outbox id.
    #[tokio::test]
    async fn a_swap_carries_its_own_id() {
        let core = signed_in_offline_core().await;
        seed_party_on_a(&core, "free");
        core.swap_tables(TA.into(), TB.into()).await.unwrap();
        let item = core
            .store
            .pending()
            .unwrap()
            .into_iter()
            .find(|i| i.op_type == "swap_tables")
            .unwrap();
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        assert_eq!(
            Some(format!("swap:{}", env["request"]["id"].as_str().unwrap())),
            Some(item.id.clone())
        );
        // An older queued swap: the id comes from its outbox row.
        let mut old = item.clone();
        old.payload =
            serde_json::json!({ "request": { "branch_id": "b", "table_a": TA, "table_b": TB } })
                .to_string();
        let (env, _) = core
            .replay_envelope(&old)
            .unwrap_or_else(|_| panic!("envelope"));
        assert_eq!(
            format!("swap:{}", env["request"]["id"].as_str().unwrap()),
            item.id
        );
    }

    /// A table given back or cleared names itself by its outbox row, one queued
    /// before this too, and still says what it said.
    #[tokio::test]
    async fn a_table_given_back_or_cleared_carries_its_own_id() {
        let core = signed_in_offline_core().await;
        core.clear_table(TA.into()).await.unwrap();
        core.sync_hold_occupancy(Some(TB.into()), None, true)
            .unwrap();
        let queued = core.store.pending().unwrap();
        assert_eq!(queued.len(), 2);
        for item in queued {
            let (env, _) = core
                .replay_envelope(&item)
                .unwrap_or_else(|_| panic!("envelope"));
            let id = env["request"]["id"].as_str().unwrap();
            assert!(item.id.ends_with(id), "{} / {id}", item.id);
            let ate = (item.op_type == "release_table").then_some(true);
            assert_eq!(env["request"]["bus"].as_bool(), ate);
        }
    }

    /// SYNC-6: "Add points" on a table bill fired and settled offline names
    /// the bill by this device's ticket id, which the server never stores; the
    /// press is sent under the server's key for that bill.
    #[tokio::test]
    async fn an_award_on_an_offline_bill_names_the_servers_sale() {
        let core = signed_in_offline_core().await;
        let local = "00000000-0000-0000-0000-00000000aaa1";
        let server = "00000000-0000-0000-0000-00000000bbb1";
        core.store.id_map_put("open_ticket", local, server).unwrap();
        let mut request = madar_api::models::AwardRequest::new(uuid::Uuid::nil());
        request.order_key = Some(Some(uuid::Uuid::parse_str(local).unwrap()));
        request.customer_id = Some(Some(uuid::Uuid::nil()));
        let item = store::OutboxItem {
            seq: 1,
            id: "award-1".into(),
            op_type: "award_loyalty_points".into(),
            idempotency_key: "award-1".into(),
            payload: serde_json::to_string(&loyalty::AwardCommand { request }).unwrap(),
            event_at: core.corrected_now().rfc3339(),
            status: "pending".into(),
            attempts: 0,
            last_error: None,
            server_id: None,
            depends_on_seq: None,
            next_attempt_at: 0,
            user_id: Some("00000000-0000-0000-0000-0000000000bb".into()),
            clock_offset_ms: None,
            till_id: None,
            device_id: None,
            entity_type: None,
            entity_id: None,
            enq_wall_ms: None,
            enq_boot_ms: None,
        };
        let (env, _) = core
            .replay_envelope(&item)
            .unwrap_or_else(|_| panic!("envelope"));
        assert_eq!(env["request"]["order_key"].as_str(), Some(server));
    }

    /// `to_json` for any serializable payload (a boxed trait object keeps the
    /// fixture table above one `vec!` of mixed command types).
    mod erased {
        pub trait Ser {
            fn to_json(&self) -> String;
        }
        impl<T: serde::Serialize> Ser for T {
            fn to_json(&self) -> String {
                serde_json::to_string(self).unwrap()
            }
        }
    }
}

// ── Reservations & floor plan (host operations) ───────────────────────────────
// View types + conversions live in `reservations.rs`; these exported methods are
// here so they can reach MadarCore's private `api` + session via `self`. These
// are LIVE host actions (not offline outbox ops) — direct calls to the backend.
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Floor sections for the signed-in branch (dashboard-authored geometry).
    pub async fn list_floor_sections(
        &self,
    ) -> Result<Vec<reservations::FloorSectionView>, CoreError> {
        use madar_api::apis::reservations_api;
        let branch_id = self.reservations_branch()?;
        let rows = reservations_api::list_sections(
            &self.api.config(),
            reservations_api::ListSectionsParams { branch_id },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(Into::into).collect())
    }

    /// Tables (geometry + live status) for the signed-in branch.
    pub async fn list_floor_tables(&self) -> Result<Vec<reservations::FloorTableView>, CoreError> {
        use madar_api::apis::reservations_api;
        let branch_id = self.reservations_branch()?;
        let rows = reservations_api::list_floor_tables(
            &self.api.config(),
            reservations_api::ListFloorTablesParams { branch_id },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(Into::into).collect())
    }

    // A ticket-addressed move (`PATCH /open-tickets/{id}/table`) lived here
    // and reached nothing: the floor's gesture is table-to-table, and
    // [`Self::swap_tables`] already covers it — one empty side IS a move, and
    // it is optimistic-local + queued where the direct route is online-only.
    // A till that moves a party while the link is down is the whole point.
}

// ── Bookings at service time ─────────────────────────────────────────────────
#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// Pull today's active bookings (the arrivals list) into the offline cache.
    /// Best-effort like `refresh_floor`: offline / 403 leaves the cache as is.
    /// Queued seat / no-show answers stay applied on top.
    /// What a table has done, and what it earns.
    ///
    /// ONLINE ONLY, and deliberately not mirrored. Every other floor read in
    /// this core is cached because a till has to keep selling with the
    /// network down; a table's history is something a manager looks at
    /// between services, and a stale copy of it would be worse than an
    /// honest "not now" — it would quietly answer a question about money
    /// with last week's numbers.
    pub async fn table_history(
        &self,
        table_id: String,
    ) -> Result<madar_api::models::TableHistory, CoreError> {
        use madar_api::apis::floor_api;
        let config = self.api.config();
        // The real reason: offline, not allowed, no such table, or a reply
        // this build cannot read. Calling all of them "offline" sent a
        // manager to check the wifi over a permissions problem.
        ledger_ops::within(floor_api::table_history(
            &config,
            floor_api::TableHistoryParams {
                id: table_id,
                from: None,
                to: None,
            },
        ))
        .await
    }

    /// Bring today's bookings up to date. They arrive through the changefeed
    /// like every other board, so this asks for a pull soon and returns at once;
    /// the arrivals list re-reads on the table change.
    pub async fn refresh_arrivals(&self) -> Result<(), CoreError> {
        self.refresh_floor().await
    }

    /// The party arrived: mark the booking seated (optionally on another
    /// table). Optimistic-local + queued; the ticket the waiter fires next
    /// carries the booking id and links itself server-side. A table that is
    /// not free is refused ([`Self::seat_booking_at`]).
    pub async fn seat_booking(
        &self,
        booking_id: String,
        table_id: Option<String>,
    ) -> Result<(), CoreError> {
        self.seat_booking_at(booking_id, table_id.into_iter().collect(), false, false)
            .await
    }

    /// The party never came: release the table. Optimistic-local + queued.
    pub fn no_show_booking(&self, booking_id: String) -> Result<(), CoreError> {
        if self.queued_booking_answers().get(&booking_id) == Some(&"no_show") {
            return Ok(());
        }
        held::set_booking_status_local(&self.store, &booking_id, "no_show")?;
        let cmd = bookings::NoShowBookingCommand {
            booking_id: booking_id.clone(),
        };
        self.enqueue_held_op(
            "no_show_booking",
            // Its own id each time: one brought back may be a no-show again.
            format!(
                "booking-no-show:{booking_id}:{}",
                self.corrected_now_ms()
            ),
            &serde_json::to_string(&cmd)?,
        )
    }
}

// Non-exported helper: the signed-in branch id, required for reservations calls.
impl MadarCore {
    fn reservations_branch(&self) -> Result<String, CoreError> {
        let (_, branch) = self.org_branch()?;
        branch.ok_or_else(|| CoreError::Validation {
            field: "branch_id".into(),
            detail: "no branch selected in this session".into(),
        })
    }
}

// ── Staff (employee self-service) surface ────────────────────────────────────
// Plain, NON-uniffi-exported methods consumed ONLY by the staff FRB crate
// (`madar-frb-staff`). Kept off the uniffi surface and off `madar-frb` so
// neither the POS natives nor the teller binary carry an HR surface.
//
// Every method here is ONLINE-ONLY and deliberately so. Clocking in is a claim
// about where and when someone was; letting it queue in the outbox would mean
// accepting a timestamp and a location the device chose, which is exactly what
// the geofence exists to prevent. A failed check-in must be visibly failed.
impl MadarCore {
    /// Employee sign-in. Same email/password path as the dashboard: no device
    /// pin, no shift, no offline bundle.
    pub async fn staff_sign_in(
        &self,
        email: String,
        password: String,
    ) -> Result<session::SessionSnapshot, CoreError> {
        self.dashboard_sign_in(email, password, None).await
    }

    /// Dawam sign-in, step 1: send a WhatsApp code to `phone`. Returns the code
    /// itself only on a debug server with `MADAR_DEV_OTP_ECHO=1`.
    pub async fn staff_otp_request(&self, phone: String) -> Result<Option<String>, CoreError> {
        let body = self
            .api
            .send_json_raw(
                reqwest::Method::POST,
                "/auth/staff/otp/request",
                Some(&serde_json::json!({ "phone": phone })),
            )
            .await
            // A suspended person or business is told why (minor #13), a
            // number nobody added or a code asked again too soon (CODES).
            .map_err(|(e, raw)| self.staff_refusal(e, raw))?;
        let v: serde_json::Value = serde_json::from_str(&body).unwrap_or_default();
        Ok(v["dev_code"].as_str().map(str::to_string))
    }

    /// Dawam sign-in, step 2. On success the session is live and this phone is
    /// the account's one bound device (RO-4). With two businesses and no
    /// `org_id` it returns `needs_org` and the choices instead (RO-5). The raw
    /// server JSON comes back either way.
    pub async fn staff_otp_verify(
        &self,
        phone: String,
        code: String,
        org_id: Option<String>,
        platform: Option<String>,
        model: Option<String>,
    ) -> Result<String, CoreError> {
        use std::sync::atomic::Ordering::Relaxed;
        let body = self
            .api
            .send_json_raw(
                reqwest::Method::POST,
                "/auth/staff/otp/verify",
                Some(&serde_json::json!({
                    "phone": phone, "code": code, "org_id": org_id,
                    "platform": platform, "model": model,
                    "install_id": self.staff_install_id(),
                })),
            )
            .await
            .map_err(|(e, raw)| self.staff_refusal(e, raw))?;
        let v: serde_json::Value =
            serde_json::from_str(&body).map_err(|e| CoreError::Internal {
                detail: format!("decode: {e}"),
            })?;
        let (Some(token), Some(device)) = (v["token"].as_str(), v["device_token"].as_str()) else {
            return Ok(body);
        };
        self.api.set_bearer(Some(token.to_string()));
        self.api.set_staff_device(Some(device.to_string()))?;
        // The device token goes to the platform's secure storage, never this
        // store (RO-3): the host takes it with `staff_take_device_token`.
        let _ = self.store.blob_delete(staff::K_STAFF_DEVICE);
        *self
            .staff_vault_pending
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = Some(device.to_string());
        let expires = v["token_expires_at"].as_str();
        self.api.set_staff_expiry(expires);
        let _ = self
            .store
            .kv_put(staff::K_STAFF_EXPIRES, expires.unwrap_or_default());
        self.unpark_outbox();
        self.borrowed_token.store(false, Relaxed);
        // The employee is who signed in: "me" everywhere in Dawam is their
        // employee id. A staff token opens `/staff/*` only, so no
        // `/auth/permissions` or `/authz/me` here (both would 401): what they
        // may do comes with `/staff/me/context` (`caps`).
        let snapshot = session::SessionSnapshot {
            user_id: v["employee_id"].as_str().unwrap_or_default().to_string(),
            display_name: v["name"].as_str().unwrap_or_default().to_string(),
            role: v["role"].as_str().unwrap_or("employee").to_string(),
            org_id: v["org_id"].as_str().map(str::to_string),
            branch_id: None,
            currency_code: "EGP".into(),
            tax_rate: 0.0,
            tax_inclusive: false,
            service_charge_rate: 0.0,
            service_charge_taxable: false,
            require_table_for_orders: false,
            online: true,
            permissions_loaded: true,
        };
        self.persist_and_set(session::SessionState {
            snapshot,
            permissions: Vec::new(),
            token: Some(token.to_string()),
            authz: None,
        });
        // The server just answered: online, with a clean count of failed
        // calls. The last session's lone blip must not make this one's first
        // blip read as offline (E2E roster m3).
        self.set_online(true);
        // The host gets the session, never its secrets: the staff token and
        // the device token stay in the core (06 bug 14).
        let mut out = v;
        if let Some(o) = out.as_object_mut() {
            for k in ["token", "device_token", "refresh_token"] {
                o.remove(k);
            }
        }
        Ok(out.to_string())
    }

    /// This install of the staff app: made once and kept across sign-outs, so
    /// the server keeps one device per person per install and a punch parked
    /// at sign-out still carries a signed time that verifies (review N2).
    pub(crate) fn staff_install_id(&self) -> String {
        const K_INSTALL: &str = "staff:install_id";
        if let Some(id) = self
            .store
            .kv_get(K_INSTALL)
            .ok()
            .flatten()
            .filter(|s| !s.is_empty())
        {
            return id;
        }
        let id = uuid::Uuid::new_v4().to_string();
        let _ = self.store.kv_put(K_INSTALL, &id);
        id
    }

    /// The Dawam device token for the host to keep in the platform's secure
    /// storage (Keychain / Android Keystore, RO-3), handed over once after a
    /// sign-in (or once after an older build's store was read); `None` the
    /// rest of the time.
    pub fn staff_take_device_token(&self) -> Option<String> {
        let token = self
            .staff_vault_pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .take()?;
        let _ = self.store.blob_delete(staff::K_STAFF_DEVICE);
        Some(token)
    }

    /// Bind this phone's Dawam device token, read back from the platform's
    /// secure storage at a cold start (before or after `restore_session_cached`).
    /// Every later call carries it (`X-Staff-Device`).
    pub fn staff_bind_device(&self, token: String) -> Result<(), CoreError> {
        let token = token.trim().to_string();
        if token.is_empty() {
            return Ok(());
        }
        self.api.set_staff_device(Some(token))?;
        let at = self
            .store
            .kv_get(staff::K_STAFF_EXPIRES)
            .ok()
            .flatten()
            .filter(|x| !x.is_empty());
        self.api.set_staff_expiry(at.as_deref());
        Ok(())
    }

    /// One authenticated Dawam call: `method` + a `/staff/...` path + an
    /// optional JSON body, returning the server's JSON. The Dawam screens
    /// decode the payloads themselves.
    // ponytail: one passthrough instead of ~40 typed wrappers; promote a call to
    // a typed method + FRB mirror when the POS core needs it offline.
    pub async fn staff_call(
        &self,
        method: String,
        path: String,
        body: Option<String>,
    ) -> Result<String, CoreError> {
        if !path.starts_with("/staff/") {
            return Err(CoreError::Validation {
                field: "path".into(),
                detail: "only /staff/* is reachable here".into(),
            });
        }
        let method =
            reqwest::Method::from_bytes(method.to_ascii_uppercase().as_bytes()).map_err(|_| {
                CoreError::Validation {
                    field: "method".into(),
                    detail: "unknown HTTP method".into(),
                }
            })?;
        let body = match body {
            Some(b) => Some(serde_json::from_str::<serde_json::Value>(&b).map_err(|e| {
                CoreError::Validation {
                    field: "body".into(),
                    detail: format!("not JSON: {e}"),
                }
            })?),
            None => None,
        };
        let text = self.staff_send(method, &path, body.as_ref()).await?;
        Ok(if text.is_empty() { "null".into() } else { text })
    }

    /// A `/staff/*` call with the staff token: the client refreshes an expired
    /// token and retries once; a refreshed token is kept for the next start,
    /// and a staff refusal comes back in the person's language.
    pub(crate) async fn staff_send(
        &self,
        method: reqwest::Method,
        path: &str,
        body: Option<&serde_json::Value>,
    ) -> Result<String, CoreError> {
        let m = method.as_str().to_string();
        let r = self.api.send_json_raw(method, path, body).await;
        self.keep_staff_token();
        r.map_err(|(e, raw)| match self.staff_refusal(e, raw) {
            // A reason asked for what was sent (A5): the server's code says
            // only that one is missing.
            CoreError::Server { status, code, .. } if code == "REASON_REQUIRED" => {
                let detail = i18n::tr(&self.current_locale(), dawam::reason_required_key(&m, path));
                CoreError::Server {
                    status,
                    code,
                    detail,
                }
            }
            e => e,
        })
    }

    /// A staff refusal in the person's language: a coded one from the
    /// server's own body with its vars (`dawam::refusal_words`), the rest as
    /// [`Self::staff_error`] words them.
    pub(crate) fn staff_refusal(&self, e: CoreError, raw: Option<(u16, String)>) -> CoreError {
        if let Some((status, body)) = raw {
            if let Some(code) = net::extract_error_code(&body)
                .filter(|c| dawam::REFUSAL_CODES.contains(&c.as_str()))
            {
                let detail = dawam::refusal_words(&self.current_locale(), &code, &body);
                return CoreError::Server {
                    status,
                    code,
                    detail,
                };
            }
        }
        self.staff_error(e)
    }

    /// Store the bearer a refresh put in place, so a cold start resumes with it.
    fn keep_staff_token(&self) {
        let Some(token) = self.api.bearer() else {
            return;
        };
        let blob = {
            let mut g = self.session.write().unwrap_or_else(|e| e.into_inner());
            match g.as_mut() {
                Some(s) if s.token.as_deref() != Some(token.as_str()) => {
                    s.token = Some(token);
                    Some(s.to_blob())
                }
                _ => None,
            }
        };
        if let Some(blob) = blob {
            let _ = self.store.blob_put(session::K_SESSION_BLOB, &blob);
            if let Some(ms) = self.api.staff_expires_ms() {
                let at = madar_time::wire::from_unix_millis(ms).map(|t| t.rfc3339());
                let _ = self
                    .store
                    .kv_put(staff::K_STAFF_EXPIRES, at.as_deref().unwrap_or_default());
            }
        }
    }

    /// A staff principal's coded refusal, worded for the person. `DEVICE_REVOKED`
    /// and a `TOKEN_EXPIRED` the refresh could not fix stay `Unauthenticated`,
    /// which signs the app out.
    pub(crate) fn staff_error(&self, e: CoreError) -> CoreError {
        let key = |code: &str| match code {
            net::DEVICE_REVOKED => Some("staff.err_device_revoked"),
            net::TOKEN_EXPIRED => Some("staff.err_token_expired"),
            "DAWAM_OFF" => Some("staff.err_dawam_off"),
            "EMPLOYEE_INACTIVE" => Some("staff.err_employee_inactive"),
            "MANAGER_ACCOUNT_NEEDED" => Some("staff.err_manager_account_needed"),
            "STAFF_APP_ONLY" => Some("staff.err_staff_app_only"),
            dawam::PRIVACY_NOT_ACCEPTED => Some("staff.err_privacy_not_accepted"),
            "PERIOD_CLOSED" => Some("staff.err_period_closed"),
            "OWN_DECISION" => Some("staff.err_own_decision"),
            "LEAVE_PAY_REQUIRED" => Some("staff.err_leave_pay_required"),
            "REQUEST_ALREADY_DECIDED" => Some("staff.err_request_already_decided"),
            "OVERLAPPING_REQUEST" => Some("staff.err_overlapping_request"),
            "FLAG_HANDLED" => Some("staff.err_flag_handled"),
            "FLAG_COVER_CONFIRM_OR_REJECT" => Some("staff.err_flag_cover_confirm_or_reject"),
            "OWNER_ONLY" => Some("staff.err_owner_only"),
            "ORG_SUSPENDED" => Some("staff.err_org_suspended"),
            "REASON_REQUIRED" => Some("staff.err_reason_required"),
            _ => None,
        };
        let locale = self.current_locale();
        match e {
            CoreError::Unauthenticated { detail } => match key(&detail) {
                Some(k) => CoreError::Unauthenticated {
                    detail: i18n::tr(&locale, k),
                },
                None => CoreError::Unauthenticated { detail },
            },
            CoreError::Forbidden { resource, action } => match key(&resource) {
                Some(k) => CoreError::Forbidden {
                    action: i18n::tr(&locale, k),
                    resource,
                },
                None => CoreError::Forbidden { resource, action },
            },
            // The server's limiter (addendum 2): slow down, never "can't
            // reach the server". A PIN throttle keeps its own wait.
            CoreError::Server {
                status: 429, code, ..
            } if code != net::PIN_THROTTLED => CoreError::Server {
                status: 429,
                code: RATE_LIMITED.into(),
                detail: i18n::tr(&locale, "staff.err_rate_limited"),
            },
            CoreError::Server {
                status,
                code,
                detail,
            } => match key(&code) {
                Some(k) => CoreError::Server {
                    status,
                    detail: i18n::tr(&locale, k),
                    code,
                },
                None => CoreError::Server {
                    status,
                    code,
                    detail,
                },
            },
            e => e,
        }
    }

    /// The home screen: today's business date, the open record, what is rostered,
    /// and whether the buttons should be live.
    pub async fn staff_today(&self) -> Result<staff::TodayView, CoreError> {
        use madar_api::apis::staff_api;
        let t = staff_api::my_today(&self.api.config())
            .await
            .map_err(net::map_api_error)?;
        timefmt::remember_payload_tz(&self.store, &t.timezone);
        Ok(staff::today_view(t))
    }

    /// Clock in at `branch_id` from the device's current position.
    ///
    /// The coordinates are EVIDENCE, not a decision: the server measures the
    /// distance itself and refuses the punch when it falls outside the branch's
    /// fence. A refusal surfaces as a `CoreError` carrying the server's own
    /// wording (which includes the measured distance), so the host can show it
    /// verbatim rather than inventing a message.
    pub async fn staff_check_in(
        &self,
        branch_id: String,
        latitude: Option<f64>,
        longitude: Option<f64>,
    ) -> Result<staff::AttendanceRecordView, CoreError> {
        use madar_api::apis::staff_api;
        let branch = uuid::Uuid::parse_str(&branch_id).map_err(|_| CoreError::Validation {
            field: "branch_id".into(),
            detail: "not a valid id".into(),
        })?;
        let mut body = madar_api::models::CheckInRequest::new(branch);
        body.latitude = latitude.map(Some);
        body.longitude = longitude.map(Some);
        let rec = staff_api::check_in(
            &self.api.config(),
            staff_api::CheckInParams {
                check_in_request: body,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::record_view(rec))
    }

    /// Clock out of whichever record is currently open. The server picks it —
    /// the app never names a record, so it cannot close the wrong one.
    pub async fn staff_check_out(
        &self,
        latitude: Option<f64>,
        longitude: Option<f64>,
    ) -> Result<staff::AttendanceRecordView, CoreError> {
        use madar_api::apis::staff_api;
        let mut body = madar_api::models::CheckOutRequest::new();
        body.latitude = latitude.map(Some);
        body.longitude = longitude.map(Some);
        let rec = staff_api::check_out(
            &self.api.config(),
            staff_api::CheckOutParams {
                check_out_request: body,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::record_view(rec))
    }

    /// The employee's own attendance over `[from, to]` (ISO `yyyy-mm-dd`).
    pub async fn staff_attendance(
        &self,
        from: String,
        to: String,
    ) -> Result<Vec<staff::AttendanceRecordView>, CoreError> {
        use madar_api::apis::staff_api;
        let parse = parse_ymd;
        let rows = staff_api::my_attendance(
            &self.api.config(),
            staff_api::MyAttendanceParams {
                from: parse(&from, "from")?,
                to: parse(&to, "to")?,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::record_view).collect())
    }

    /// Own requests of every kind, newest first.
    pub async fn staff_requests(&self) -> Result<Vec<staff::StaffRequestView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::my_requests(&self.api.config())
            .await
            .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::request_view).collect())
    }

    /// File a request of any kind. It lands as `pending`; a manager decides.
    ///
    /// The server validates the SHAPE per kind (a late arrival needs a time, a
    /// permission needs both ends, and so on) and returns a message naming what
    /// is missing — so the app does not carry a second copy of those rules.
    /// `from_time` / `to_time` are `HH:MM` in the branch's local clock.
    #[allow(clippy::too_many_arguments)]
    pub async fn staff_create_request(
        &self,
        kind: String,
        on_date: String,
        end_date: Option<String>,
        from_time: Option<String>,
        to_time: Option<String>,
        leave_type_id: Option<String>,
        is_half_day: bool,
        title: Option<String>,
        reason: Option<String>,
        // `correction` only — the record whose punch is wrong.
        attendance_record_id: Option<String>,
    ) -> Result<staff::StaffRequestView, CoreError> {
        use madar_api::apis::staff_api;
        let parse_date = parse_ymd;
        // The wire wants `HH:MM:SS`; the UI works in minutes.
        let with_seconds = |t: String| if t.len() == 5 { format!("{t}:00") } else { t };

        let mut body =
            madar_api::models::CreateStaffRequest::new(kind, parse_date(&on_date, "on_date")?);
        body.end_date = end_date
            .map(|d| parse_date(&d, "end_date"))
            .transpose()?
            .map(Some);
        body.from_time = from_time.map(with_seconds).map(Some);
        body.to_time = to_time.map(with_seconds).map(Some);
        body.leave_type_id = leave_type_id
            .map(|id| {
                uuid::Uuid::parse_str(&id).map_err(|_| CoreError::Validation {
                    field: "leave_type_id".into(),
                    detail: "not a valid id".into(),
                })
            })
            .transpose()?
            .map(Some);
        body.is_half_day = Some(Some(is_half_day));
        body.title = title.map(Some);
        body.reason = reason.map(Some);
        body.attendance_record_id = attendance_record_id
            .map(|id| {
                uuid::Uuid::parse_str(&id).map_err(|_| CoreError::Validation {
                    field: "attendance_record_id".into(),
                    detail: "not a valid id".into(),
                })
            })
            .transpose()?
            .map(Some);

        let row = staff_api::create_my_request(
            &self.api.config(),
            staff_api::CreateMyRequestParams {
                create_staff_request: body,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::request_view(row))
    }

    /// Remaining entitlement per leave type for `year` (defaults to the current
    /// calendar year server-side when `None`).
    pub async fn staff_leave_balances(
        &self,
        year: Option<i64>,
    ) -> Result<Vec<staff::LeaveBalanceView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::my_leave_balances(
            &self.api.config(),
            staff_api::MyLeaveBalancesParams {
                employee_id: None,
                year: year.map(|y| y as i32),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::leave_balance_view).collect())
    }

    /// The employee's own payslips. Only finalised periods are returned, so a
    /// half-finished regeneration never flashes numbers at them.
    pub async fn staff_payslips(&self) -> Result<Vec<staff::PayslipView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::my_payslips(&self.api.config())
            .await
            .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::payslip_view).collect())
    }

    /// The employee's own salary advances and what is still owed.
    pub async fn staff_advances(&self) -> Result<Vec<staff::SalaryAdvanceView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::my_advances(&self.api.config())
            .await
            .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::advance_view).collect())
    }

    /// Request a salary advance, repaid over `installments` months. Lands as
    /// `pending` until someone with payroll access approves it.
    pub async fn staff_request_advance(
        &self,
        amount_minor: i64,
        installments: i64,
        reason: Option<String>,
    ) -> Result<staff::SalaryAdvanceView, CoreError> {
        use madar_api::apis::staff_api;
        if amount_minor <= 0 {
            return Err(CoreError::Validation {
                field: "amount".into(),
                detail: "must be greater than zero".into(),
            });
        }
        let mut body = madar_api::models::CreateAdvanceRequest::new(amount_minor);
        body.installments = Some(Some(installments.max(1) as i32));
        body.reason = reason.map(Some);
        let row = staff_api::create_my_advance(
            &self.api.config(),
            staff_api::CreateMyAdvanceParams {
                create_advance_request: body,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::advance_view(row))
    }

    // ── Manager surface ──────────────────────────────────────────
    //
    // Every one of these is permission-checked SERVER-SIDE. The app hides the
    // tabs when `has_permission` says no, but that is a courtesy: a forged
    // client reaching these endpoints still gets a 403.

    /// The employee's own roster for a date range — the Shifts tab.
    pub async fn staff_schedule(
        &self,
        from: String,
        to: String,
    ) -> Result<Vec<staff::ScheduledDayView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::my_schedule(
            &self.api.config(),
            staff_api::MyScheduleParams {
                from: parse_ymd(&from, "from")?,
                to: parse_ymd(&to, "to")?,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::scheduled_day_view).collect())
    }

    /// Who is in, late, absent or on leave right now.
    pub async fn manager_team_presence(
        &self,
        branch_id: Option<String>,
    ) -> Result<staff::TeamPresenceView, CoreError> {
        use madar_api::apis::staff_api;
        let row = staff_api::team_presence(
            &self.api.config(),
            staff_api::TeamPresenceParams { branch_id },
        )
        .await
        .map_err(net::map_api_error)?;
        timefmt::remember_payload_tz(&self.store, &row.timezone);
        Ok(staff::team_presence_view(row))
    }

    /// The approvals queue, or any slice of it.
    pub async fn manager_requests(
        &self,
        status: Option<String>,
        kind: Option<String>,
    ) -> Result<Vec<staff::StaffRequestView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::list_requests(
            &self.api.config(),
            staff_api::ListRequestsParams {
                branch_id: None,
                employee_id: None,
                kind,
                status,
                from: None,
                to: None,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::request_view).collect())
    }

    /// Approve or reject a request. `is_paid` only bites on `excuse` and
    /// `early_departure`; the server resolves it from the org default otherwise.
    pub async fn manager_decide_request(
        &self,
        request_id: String,
        approve: bool,
        note: Option<String>,
        is_paid: Option<bool>,
    ) -> Result<staff::StaffRequestView, CoreError> {
        use madar_api::apis::staff_api;
        let mut body = madar_api::models::RequestDecision::new(
            if approve { "approved" } else { "rejected" }.to_string(),
        );
        body.note = note.map(Some);
        body.is_paid = is_paid.map(Some);
        let row = staff_api::decide_request(
            &self.api.config(),
            staff_api::DecideRequestParams {
                id: request_id,
                request_decision: body,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::request_view(row))
    }

    /// The roster, optionally filtered by a search string.
    pub async fn manager_employees(
        &self,
        search: Option<String>,
    ) -> Result<Vec<staff::EmployeeView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::list_employees(
            &self.api.config(),
            staff_api::ListEmployeesParams {
                department_id: None,
                employment_status: None,
                search,
                branch_id: None,
                kind: None,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::employee_view).collect())
    }

    /// Payroll periods, newest first.
    pub async fn manager_payroll_periods(
        &self,
    ) -> Result<Vec<staff::PayrollPeriodView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::list_periods(&self.api.config())
            .await
            .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::period_view).collect())
    }

    /// What generating this period WOULD pay — the run screen's table.
    ///
    /// Read-only: this is the same computation the generator runs, so the
    /// figures a manager approves are the figures that get written.
    pub async fn manager_payroll_preview(
        &self,
        period_id: String,
    ) -> Result<Vec<staff::PayrollLineView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::preview_period(
            &self.api.config(),
            staff_api::PreviewPeriodParams { id: period_id },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::payroll_line_view).collect())
    }

    /// Approve the run: generate the payslips and freeze the figures.
    pub async fn manager_payroll_generate(&self, period_id: String) -> Result<i64, CoreError> {
        use madar_api::apis::staff_api;
        let slips = staff_api::generate_period(
            &self.api.config(),
            staff_api::GeneratePeriodParams { id: period_id },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(slips.len() as i64)
    }

    /// Move a generated period to `paid` (or `closed`).
    pub async fn manager_payroll_set_status(
        &self,
        period_id: String,
        status: String,
    ) -> Result<staff::PayrollPeriodView, CoreError> {
        use madar_api::apis::staff_api;
        let row = staff_api::set_period_status(
            &self.api.config(),
            staff_api::SetPeriodStatusParams {
                id: period_id,
                period_status_request: madar_api::models::PeriodStatusRequest::new(status),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::period_view(row))
    }

    // ── Payroll adjustments ──────────────────────────────────────

    /// Bonuses or deductions over a window, newest first.
    ///
    /// `base_salary_minor` resolves percent-of-base rows into piastres — pass
    /// the employee's base when listing one person, 0 when listing everyone
    /// (a percentage row then reads as 0 rather than as a wrong number).
    pub async fn manager_adjustments(
        &self,
        deductions: bool,
        user_id: Option<String>,
        from: Option<String>,
        to: Option<String>,
        base_salary_minor: i64,
    ) -> Result<Vec<staff::AdjustmentView>, CoreError> {
        use madar_api::apis::staff_api;
        let from = from.map(|d| parse_ymd(&d, "from")).transpose()?;
        let to = to.map(|d| parse_ymd(&d, "to")).transpose()?;
        // `map_err` inside each arm: the generated client gives every operation
        // its own error enum, so the two branches have no common type until
        // they are both mapped to `CoreError`.
        let rows = if deductions {
            staff_api::list_deductions(
                &self.api.config(),
                staff_api::ListDeductionsParams {
                    branch_id: None,
                    employee_id: user_id,
                    from,
                    to,
                },
            )
            .await
            .map_err(net::map_api_error)?
        } else {
            staff_api::list_bonuses(
                &self.api.config(),
                staff_api::ListBonusesParams {
                    branch_id: None,
                    employee_id: user_id,
                    from,
                    to,
                },
            )
            .await
            .map_err(net::map_api_error)?
        };
        Ok(rows
            .into_iter()
            .map(|r| staff::adjustment_view(r, base_salary_minor))
            .collect())
    }

    /// Delete a hand-entered adjustment. The server refuses on rule-generated
    /// rows — those are waived or overridden, never erased.
    pub async fn manager_delete_adjustment(
        &self,
        deductions: bool,
        id: String,
    ) -> Result<(), CoreError> {
        use madar_api::apis::staff_api;
        if deductions {
            staff_api::delete_deduction(
                &self.api.config(),
                staff_api::DeleteDeductionParams { id },
            )
            .await
            .map_err(net::map_api_error)?;
        } else {
            staff_api::delete_bonus(&self.api.config(), staff_api::DeleteBonusParams { id })
                .await
                .map_err(net::map_api_error)?;
        }
        Ok(())
    }

    /// Charge a different figure than the rule computed. The original is kept.
    pub async fn manager_override_deduction(
        &self,
        id: String,
        amount_minor: i64,
        reason: String,
    ) -> Result<staff::AdjustmentView, CoreError> {
        use madar_api::apis::staff_api;
        if reason.trim().is_empty() {
            return Err(CoreError::Validation {
                field: "reason".into(),
                detail: "required — an override with no reason is indistinguishable from a mistake"
                    .into(),
            });
        }
        let row = staff_api::override_deduction(
            &self.api.config(),
            staff_api::OverrideDeductionParams {
                id,
                override_deduction_request: madar_api::models::OverrideDeductionRequest::new(
                    amount_minor,
                    reason,
                ),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::adjustment_view(row, 0))
    }

    /// Cancel a deduction without erasing it — it stays visible, payroll skips it.
    pub async fn manager_waive_deduction(
        &self,
        id: String,
        reason: String,
    ) -> Result<staff::AdjustmentView, CoreError> {
        use madar_api::apis::staff_api;
        if reason.trim().is_empty() {
            return Err(CoreError::Validation {
                field: "reason".into(),
                detail: "required".into(),
            });
        }
        let row = staff_api::waive_deduction(
            &self.api.config(),
            staff_api::WaiveDeductionParams {
                id,
                waive_deduction_request: madar_api::models::WaiveDeductionRequest::new(reason),
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(staff::adjustment_view(row, 0))
    }

    /// Every salary advance in the org.
    pub async fn manager_advances(&self) -> Result<Vec<staff::SalaryAdvanceView>, CoreError> {
        use madar_api::apis::staff_api;
        let rows = staff_api::list_advances(
            &self.api.config(),
            staff_api::ListAdvancesParams {
                branch_id: None,
                employee_id: None,
                from: None,
                to: None,
            },
        )
        .await
        .map_err(net::map_api_error)?;
        Ok(rows.into_iter().map(staff::advance_view).collect())
    }
}

/// `yyyy-mm-dd` → the date as the API takes it (the generated client's `date`
/// is text), with a field-named error the UI can show. Read as chrono's
/// `parse_from_str(.., "%Y-%m-%d")` and written back as it wrote a `NaiveDate`,
/// so `2026-1-5` still goes out as `2026-01-05`.
fn parse_ymd(value: &str, field: &str) -> Result<String, CoreError> {
    madar_time::wire::parse_date_ymd(value)
        .map(|d| d.ymd())
        .ok_or_else(|| CoreError::Validation {
            field: field.to_string(),
            detail: "expected yyyy-mm-dd".into(),
        })
}
