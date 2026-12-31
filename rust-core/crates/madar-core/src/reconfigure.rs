//! Device reconfigure: moving a device to another branch or org is a COMPLETE
//! FRESH INSTALL, and it is only allowed once nothing on the device can be lost.
//!
//! **The gate** ([`MadarCore::reconfigure_readiness`], local only — no network):
//! - the outbox holds no pending, inflight or dead row, `lan_mirror` peer backups
//!   included (a dead row is retried to success or discarded first);
//! - a "Push now" ([`MadarCore::reconfigure_push_now`]) in the last
//!   [`CHECK_FRESH_MS`] reached the server, drained, and ran a final `/sync/pull`
//!   (skipped only when nobody is signed in, since the pull needs a session);
//! - no till is open on this device.
//!
//! **The wipe** ([`MadarCore::start_reconfigure`], refused unless allowed):
//! every table of the store in one transaction, the image / step-animation /
//! asset directories, the session and token, permissions, the offline-auth bundle
//! (PIN hashes + LAN secret), the device binding and device code, and the LAN
//! device id (a new one is minted). The realtime stream and the LAN relay stop;
//! peers are not told — their TTL expires the old id. In-memory state (catalog
//! cache, sync state, fills, alerts, diagnostics) is reset.
//!
//! **Kept:** the printer settings (LAN host/port/brand, transport, the paired
//! Bluetooth printer, paper width). They describe the physical device and its
//! attached hardware, not the branch, and re-pairing a printer after a move is
//! pure friction.
//!
//! **Crash safety:** the wipe first writes a marker file beside the database
//! (carrying the kept printer settings). Boot finds a marker and finishes the
//! wipe before anything reads the store. The store half is one transaction, the
//! file half idempotent, so an interrupted wipe never leaves a half state.

use madar_time::ext::*;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::device::{self, DeviceConfig};
use crate::error::{CoreError, CoreResult};
use crate::store::Store;
use crate::MadarCore;

/// How long a successful "Push now" confirms the device is caught up.
pub(crate) const CHECK_FRESH_MS: i64 = 5 * 60 * 1000;

/// The outcome of the last "Push now".
#[derive(Clone, Copy, Debug)]
pub(crate) struct PushCheck {
    /// `/health` answered.
    pub online: bool,
    /// The final pull succeeded (or there was no session to pull with).
    pub pulled: bool,
    pub at_ms: i64,
}

/// One reason reconfigure is blocked.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct ReconfigureBlockerView {
    /// `pending` | `inflight` | `dead` | `lan_mirror` | `till_open` | `offline`
    /// | `unconfirmed`.
    pub kind: String,
    /// Rows behind this blocker (1 for a till / offline / unconfirmed).
    pub count: u32,
    /// The localized sentence to show ("3 sales still uploading").
    pub label: String,
    /// The open till (`till_open` only).
    pub till_id: Option<String>,
    /// Who holds that till (`till_open` only).
    pub owner_name: Option<String>,
}

/// Whether the device may be reconfigured, and what stands in the way.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct ReconfigureReadinessView {
    pub allowed: bool,
    pub blockers: Vec<ReconfigureBlockerView>,
    /// Unsent rows of every kind (the live count beside "Push now").
    pub outbox_total: u32,
}

/// The marker file an unfinished wipe leaves beside the database.
fn marker_path(db_path: &str) -> Option<PathBuf> {
    (!db_path.is_empty()).then(|| PathBuf::from(format!("{db_path}.reconfigure-wipe")))
}

/// What a wipe keeps, carried in the marker so a resumed wipe keeps it too.
#[derive(Serialize, Deserialize, Default)]
struct Kept {
    printer: DeviceConfig,
}

/// Only the hardware half of a device config: the printer, and the camera
/// the scanner opens on.
fn printer_only(c: &DeviceConfig) -> DeviceConfig {
    DeviceConfig {
        printer_host: c.printer_host.clone(),
        printer_port: c.printer_port,
        printer_brand: c.printer_brand.clone(),
        printer_transport: c.printer_transport.clone(),
        printer_bt_address: c.printer_bt_address.clone(),
        printer_bt_name: c.printer_bt_name.clone(),
        printer_usb_id: c.printer_usb_id.clone(),
        printer_usb_name: c.printer_usb_name.clone(),
        printer_usb_baud: c.printer_usb_baud,
        printer_paper_dots: c.printer_paper_dots,
        scan_camera: c.scan_camera.clone(),
        hide_receipt_stub: c.hide_receipt_stub,
        hide_receipt_get_madar: c.hide_receipt_get_madar,
        kitchen_chit_override: c.kitchen_chit_override.clone(),
        ..DeviceConfig::default()
    }
}

/// The on-disk caches a fresh install does not have.
fn cache_dirs(db_path: &str) -> Vec<PathBuf> {
    let Some(dir) = Path::new(db_path).parent().filter(|_| !db_path.is_empty()) else {
        return Vec::new();
    };
    ["images", "animations", "assets"]
        .iter()
        .map(|k| dir.join(k))
        .collect()
}

/// The persistent half of the wipe: the store (one transaction), then the marker
/// goes, then the cache directories. Idempotent — boot re-runs it from the marker.
/// Returns the new LAN device id.
fn wipe_persistent(
    store: &Store,
    db_path: &str,
    kept: &Kept,
    extra_dirs: &[PathBuf],
) -> CoreResult<String> {
    let device_id = uuid::Uuid::new_v4().to_string();
    let cfg = serde_json::to_string(&kept.printer).map_err(|e| CoreError::Internal {
        detail: format!("device cfg: {e}"),
    })?;
    store.wipe_all(&[("device_config", &cfg), ("lan_device_id", &device_id)])?;
    // The device is a new one from here: a marker left behind would wipe what it
    // sells next. A picture folder that will not go (a file in use) is no reason
    // to keep it.
    drop_marker(db_path);
    for d in cache_dirs(db_path).iter().chain(extra_dirs) {
        let _ = std::fs::remove_dir_all(d);
    }
    Ok(device_id)
}

fn drop_marker(db_path: &str) {
    if let Some(m) = marker_path(db_path) {
        let _ = std::fs::remove_file(m);
    }
}

/// Every till open on this device, with its holder.
fn open_tills(store: &Store) -> Vec<(String, String)> {
    let mut out: Vec<(String, String)> = store
        .kv_list_prefix(crate::till::DEVICE_TILL_PREFIX)
        .unwrap_or_default()
        .into_iter()
        .filter_map(|(_, till_id)| crate::till::record(store, &till_id))
        .filter(|t| t.status == "open")
        .map(|t| (t.id, t.teller_name))
        .collect();
    out.sort();
    out.dedup_by(|a, b| a.0 == b.0);
    out
}

/// Boot: finish a wipe a crash interrupted. `true` when one was finished.
///
/// A move starts only with nothing unsent and no till open, so a device that
/// has either was sold on after its move failed: the marker is dropped and
/// nothing is wiped. A store that cannot be read is left alone.
pub(crate) fn resume_interrupted_wipe(store: &Store, db_path: &str) -> bool {
    let Some(marker) = marker_path(db_path) else {
        return false;
    };
    let Ok(raw) = std::fs::read_to_string(&marker) else {
        return false;
    };
    match store.list_active() {
        Ok(unsent) if unsent.is_empty() && open_tills(store).is_empty() => {}
        Ok(_) => {
            drop_marker(db_path);
            return false;
        }
        Err(_) => return false,
    }
    // A torn marker still means "a wipe was starting": finish it, keeping only
    // what the store still says about the printer.
    let kept = serde_json::from_str::<Kept>(&raw).unwrap_or_else(|_| Kept {
        printer: printer_only(&device::load(store)),
    });
    wipe_persistent(store, db_path, &kept, &[]).is_ok()
}

/// The localized noun group an outbox op belongs to.
fn noun_of(op_type: &str) -> &'static str {
    match op_type {
        "create_order" | "settle_open_ticket" => "sale",
        "refund_order" | crate::giveback::REFUND_SPLIT => "refund",
        "void_order" | "void_ticket" | "void_ticket_line" | crate::giveback::VOID_LINES => "void",
        "cash_movement" | "spot_report_view" | crate::giveback::PAY_OUT => "cash",
        "open_till" | "close_till" | "open_shift" | "close_shift" | "force_close_till" => "till",
        _ => "change",
    }
}

/// `{n}` / `{name}` substitution into a localized template.
fn fill(locale: &str, key: &str, n: u32, name: &str) -> String {
    crate::i18n::tr(locale, key)
        .replace("{n}", &n.to_string())
        .replace("{name}", name)
}

/// The gate itself, over plain inputs: unsent rows `(op_type, status, count)`,
/// the open tills `(id, owner)`, the last push check and the clock.
pub(crate) fn readiness(
    locale: &str,
    rows: &[(String, String, u32)],
    open_tills: &[(String, String)],
    check: Option<PushCheck>,
    now_ms: i64,
) -> ReconfigureReadinessView {
    use std::collections::BTreeMap;
    let mut blockers = Vec::new();
    let mut groups: BTreeMap<(u8, &str, &'static str), u32> = BTreeMap::new();
    let mut outbox_total = 0;
    for (op, status, n) in rows {
        outbox_total += n;
        let (order, kind) = match status.as_str() {
            _ if op == "lan_mirror" => (3, "lan_mirror"),
            "dead" => (0, "dead"),
            "inflight" => (2, "inflight"),
            _ => (1, "pending"),
        };
        let noun = if kind == "lan_mirror" {
            "backup"
        } else {
            noun_of(op)
        };
        *groups.entry((order, kind, noun)).or_default() += n;
    }
    for ((_, kind, noun), n) in groups {
        let number = if n == 1 { "one" } else { "many" };
        let key = format!("reconfigure.block.{kind}.{noun}.{number}");
        blockers.push(ReconfigureBlockerView {
            kind: kind.into(),
            count: n,
            label: fill(locale, &key, n, ""),
            till_id: None,
            owner_name: None,
        });
    }
    for (id, owner) in open_tills {
        let (key, name) = if owner.trim().is_empty() {
            ("reconfigure.block.till_open_unnamed", "")
        } else {
            ("reconfigure.block.till_open", owner.as_str())
        };
        blockers.push(ReconfigureBlockerView {
            kind: "till_open".into(),
            count: 1,
            label: fill(locale, key, 1, name),
            till_id: Some(id.clone()),
            owner_name: Some(owner.clone()).filter(|o| !o.trim().is_empty()),
        });
    }
    let fresh = check.filter(|c| now_ms - c.at_ms <= CHECK_FRESH_MS);
    let gate = match fresh {
        Some(c) if !c.online => Some("offline"),
        Some(c) if c.pulled => None,
        _ => Some("unconfirmed"),
    };
    if let Some(kind) = gate {
        blockers.push(ReconfigureBlockerView {
            kind: kind.into(),
            count: 1,
            label: crate::i18n::tr(locale, &format!("reconfigure.block.{kind}")),
            till_id: None,
            owner_name: None,
        });
    }
    ReconfigureReadinessView {
        allowed: blockers.is_empty(),
        blockers,
        outbox_total,
    }
}

impl MadarCore {
    fn unsent_rows(&self) -> CoreResult<Vec<(String, String, u32)>> {
        self.store.with_conn(|c| {
            let rows = c
                .prepare(
                    "SELECT op_type, status, COUNT(*) FROM outbox
                     WHERE status IN ('pending','inflight','dead') GROUP BY op_type, status",
                )?
                .query_map([], |r| {
                    Ok((r.get(0)?, r.get(1)?, r.get::<_, i64>(2)? as u32))
                })?
                .collect::<Result<Vec<_>, _>>()?;
            Ok(rows)
        })
    }

    /// Orders on this device nobody has rung yet: every live parked order,
    /// plus any cart holding lines that is not one of them.
    fn parked_here(&self) -> u32 {
        u32::try_from(self.reconfigure_parked().len()).unwrap_or(u32::MAX)
    }

    pub(crate) fn set_reconfigure_check(&self, check: Option<PushCheck>) {
        *self
            .reconfigure_check
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = check;
    }

    fn readiness_now(&self) -> CoreResult<ReconfigureReadinessView> {
        let check = *self
            .reconfigure_check
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let locale = self
            .locale
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let mut ready = readiness(
            &locale,
            &self.unsent_rows()?,
            &open_tills(&self.store),
            check,
            madar_time::OffsetDateTime::now_utc().unix_millis(),
        );
        // Parked orders live only on this device (`held.rs`): the wipe took
        // them with it, without a word. They are work nobody has rung yet, so
        // they hold the move like an unsent sale does.
        let parked = self.parked_here();
        if parked > 0 {
            let number = if parked == 1 { "one" } else { "many" };
            let at = ready
                .blockers
                .iter()
                .position(|b| b.kind == "offline" || b.kind == "unconfirmed")
                .unwrap_or(ready.blockers.len());
            ready.blockers.insert(
                at,
                ReconfigureBlockerView {
                    kind: "parked".into(),
                    count: parked,
                    label: fill(
                        &locale,
                        &format!("reconfigure.block.parked.{number}"),
                        parked,
                        "",
                    ),
                    till_id: None,
                    owner_name: None,
                },
            );
            ready.allowed = false;
        }
        Ok(ready)
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export)]
impl MadarCore {
    /// Whether this device may be reconfigured right now, and every reason it
    /// may not, with live counts. Local only: safe to call on a tick.
    pub fn reconfigure_readiness(&self) -> ReconfigureReadinessView {
        self.readiness_now()
            .unwrap_or_else(|e| ReconfigureReadinessView {
                allowed: false,
                blockers: vec![ReconfigureBlockerView {
                    kind: "unconfirmed".into(),
                    count: 1,
                    label: e.to_string(),
                    till_id: None,
                    owner_name: None,
                }],
                outbox_total: 0,
            })
    }

    /// Reconfigure: the gated fresh install. Refused (`Validation`, field
    /// `reconfigure`) unless [`Self::reconfigure_readiness`] allows it. On
    /// success the device is exactly a first launch (route `DeviceSetup`) with
    /// only its printer settings kept.
    pub fn start_reconfigure(&self) -> Result<(), CoreError> {
        let ready = self.readiness_now()?;
        if !ready.allowed {
            let detail = ready
                .blockers
                .iter()
                .map(|b| b.label.as_str())
                .collect::<Vec<_>>()
                .join("; ");
            return Err(CoreError::Validation {
                field: "reconfigure".into(),
                detail,
            });
        }
        self.wipe_device()
    }
}

impl MadarCore {
    /// What the `parked` blocker counts, each with its name, who started it,
    /// its items and its total: every live parked order, plus any cart
    /// holding lines that is not one of them (`in_hand`). Local; works with
    /// nobody signed in (the reconfigure sheet opens from the sign-in screen).
    pub fn reconfigure_parked(&self) -> Vec<crate::queue::HeldLeftOpenView> {
        let locale = self
            .locale
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        let this_order = crate::i18n::tr(&locale, "drafts.this_order");
        let live: Vec<crate::held::HeldWire> = crate::held::load_held(&self.store)
            .unwrap_or_default()
            .into_iter()
            .filter(|h| h.is_live())
            .collect();
        let mut out: Vec<crate::queue::HeldLeftOpenView> = live
            .iter()
            .map(|h| {
                let (item_count, total_minor) = crate::cart::payload_counts(&h.cart);
                crate::queue::HeldLeftOpenView {
                    id: h.id.clone(),
                    label: [Some(h.name.clone()), h.table_label.clone()]
                        .into_iter()
                        .flatten()
                        .find(|n| !n.trim().is_empty())
                        .unwrap_or_else(|| this_order.clone()),
                    started_by_name: h.created_by_name.clone(),
                    item_count,
                    total_minor,
                    in_hand: false,
                }
            })
            .collect();
        for ctx in crate::cart::contexts(&self.store).unwrap_or_default() {
            let ctx = ctx.as_deref();
            let lines = crate::cart::lines(&self.store, ctx).unwrap_or_default();
            if lines.is_empty()
                || crate::cart::draft_in_hand(&self.store, ctx)
                    .is_some_and(|d| live.iter().any(|h| h.id == d))
            {
                continue;
            }
            let meta = crate::cart::meta(&self.store, ctx).unwrap_or_default();
            out.push(crate::queue::HeldLeftOpenView {
                id: String::new(),
                label: [Some(meta.name), meta.table_label]
                    .into_iter()
                    .flatten()
                    .find(|n| !n.trim().is_empty())
                    .unwrap_or_else(|| this_order.clone()),
                started_by_name: crate::cart::owner(&self.store, ctx)
                    .ok()
                    .flatten()
                    .map(|o| o.name)
                    .filter(|n| !n.trim().is_empty()),
                item_count: lines.iter().map(|l| l.qty).sum(),
                total_minor: lines.iter().map(|l| l.line_total_minor).sum(),
                in_hand: true,
            });
        }
        out
    }

    /// Discard everything the `parked` blocker counts, with a manager's PIN,
    /// so a device whose staff can no longer sign in is never stuck. The PIN
    /// must belong to someone who may void orders at this device's branch
    /// (`orders.void`, someone else's work); with nobody signed in it is
    /// checked against the device's own list, as an offline sign-in is.
    /// Everything goes in ONE commit, each order's table handed back, each
    /// order logged for support (`held_cleanup_log`). Returns how many went.
    pub fn reconfigure_discard_parked(&self, approver_pin: String) -> Result<u32, CoreError> {
        let req = crate::approvals::request(madar_authz::Cap::OrdersVoid, None, None, Some(false));
        let approver = if self.current_session().is_some() {
            self.approve_request(approver_pin, &req)?.approver_name
        } else {
            let branch = device::load(&self.store).branch_id.unwrap_or_default();
            self.approve_signed_out(approver_pin.trim(), &req, &branch)?
                .1
        };
        let _guard = self.cart_ops.lock().unwrap_or_else(|e| e.into_inner());
        let gone = u32::try_from(self.reconfigure_parked().len()).unwrap_or(u32::MAX);
        let now = self.corrected_now().rfc3339();
        self.store.kv_atomic(|| {
            // The carts first: one resumed from a parked order hands its
            // claim back, and the order goes with the rest below.
            for ctx in crate::cart::contexts(&self.store)? {
                self.release_draft_in(ctx.as_deref());
            }
            crate::cart::clear_all(&self.store)?;
            for h in crate::held::load_held(&self.store)?
                .into_iter()
                .filter(|h| h.is_live())
            {
                // Whoever holds its claim (a copy an older build pulled in
                // from another till), it goes: the claim's own device.
                let claim = h.claimed_by_device.clone();
                crate::held::terminate_local(
                    &self.store,
                    &h.id,
                    "discarded",
                    claim.as_deref(),
                    &now,
                )?;
                self.sync_hold_occupancy(
                    h.table_id.clone().filter(|t| !t.is_empty()),
                    None,
                    false,
                )?;
                self.log_held_cleanup(&h, &now);
            }
            Ok(())
        })?;
        self.push_diag(
            "warn",
            format!("{gone} parked orders discarded for a reconfigure, approved by {approver}"),
        );
        Ok(gone)
    }
}

#[cfg_attr(feature = "uniffi-ffi", uniffi::export(async_runtime = "tokio"))]
impl MadarCore {
    /// "Push now": confirm connectivity, drain the outbox, run the final
    /// `/sync/pull`, drain the acks it folded in, and record the outcome the gate
    /// reads. Returns the readiness after it.
    pub async fn reconfigure_push_now(&self) -> ReconfigureReadinessView {
        let online = self.api.ping().await.is_ok();
        let mut pulled = false;
        if online {
            self.set_online(true);
            let _ = self.store.clear_network_backoff();
            let _ = self.drain_outbox().await;
            pulled = match self.current_session().and_then(|s| s.branch_id) {
                Some(_) => self.pull(false).await.is_ok(),
                None => true,
            };
            let _ = self.drain_outbox().await;
        }
        self.set_reconfigure_check(Some(PushCheck {
            online,
            pulled,
            at_ms: madar_time::OffsetDateTime::now_utc().unix_millis(),
        }));
        self.reconfigure_readiness()
    }
}

impl MadarCore {
    pub(crate) fn bound_branch(&self) -> Option<String> {
        device::load(&self.store).branch_id
    }

    /// What a wipe would lose for good, in words: unsent work and parked
    /// orders. Not an open till: the server has it, and another device closes it.
    pub(crate) fn unsent_or_parked(&self) -> CoreResult<Option<String>> {
        let holds: Vec<String> = self
            .readiness_now()?
            .blockers
            .into_iter()
            .filter(|b| !matches!(b.kind.as_str(), "offline" | "unconfirmed" | "till_open"))
            .map(|b| b.label)
            .collect();
        Ok((!holds.is_empty()).then(|| holds.join("; ")))
    }

    /// "Set it up there again first", with what is still here.
    pub(crate) fn holds_work(&self, what: &str) -> CoreError {
        CoreError::Validation {
            field: String::new(),
            detail: crate::i18n::tr(&self.current_locale(), "reconfigure.holds_work")
                .replace("{what}", what),
        }
    }

    /// The device is being set up at another branch or shop: refused while
    /// something here could be lost, else wiped.
    pub(crate) fn leave_branch(&self) -> CoreResult<()> {
        match self.unsent_or_parked()? {
            Some(what) => Err(self.holds_work(&what)),
            None => self.wipe_device(),
        }
    }

    pub(crate) fn wipe_count(&self) -> u64 {
        self.wipes.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// An answer asked for before a wipe is the old branch's: never kept.
    pub(crate) fn not_wiped_since(&self, wipes: u64) -> CoreResult<()> {
        if self.wipe_count() == wipes {
            return Ok(());
        }
        Err(CoreError::Unauthenticated {
            detail: "the device was wiped meanwhile".into(),
        })
    }

    /// The wipe itself (no gate: `start_reconfigure` and `leave_branch` have
    /// asked, and a kitchen screen removed from its branch has nothing left that
    /// could sync).
    pub(crate) fn wipe_device(&self) -> CoreResult<()> {
        self.wipes.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let kept = Kept {
            printer: printer_only(&device::load(&self.store)),
        };
        let db_path = self.config.db_path.clone();
        if let Some(m) = marker_path(&db_path) {
            let json = serde_json::to_string(&kept).map_err(|e| CoreError::Internal {
                detail: format!("marker: {e}"),
            })?;
            std::fs::write(&m, json).map_err(|e| {
                // A full disk leaves the file it could not fill.
                drop_marker(&db_path);
                CoreError::Internal {
                    detail: format!("marker: {e}"),
                }
            })?;
        }
        // Stop everything that could write while the store empties.
        self.unsubscribe_realtime();
        *self
            .unified_listener
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        self.lan_stop();
        self.hub_reset();
        self.api.set_bearer(None);
        *self.session.write().unwrap_or_else(|e| e.into_inner()) = None;
        // The in-memory store's asset dir is keyed by the OLD device id.
        let extra = if db_path.is_empty() {
            vec![self.assets_dir()]
        } else {
            Vec::new()
        };
        // Failed: nothing was wiped, the person is told, and the device stays in
        // use. Only a crash leaves the marker for the next start.
        let device_id = wipe_persistent(&self.store, &db_path, &kept, &extra)
            .inspect_err(|_| drop_marker(&db_path))?;
        let _ = self.api.set_device_id(&device_id);
        self.reset_memory();
        Ok(())
    }

    fn reset_memory(&self) {
        use std::sync::atomic::Ordering::Relaxed;
        self.invalidate_catalog_cache();
        *self.sync_state.lock().unwrap_or_else(|e| e.into_inner()) = Default::default();
        self.branch_fills.reset();
        self.auth_paused.store(false, Relaxed);
        self.borrowed_token.store(false, Relaxed);
        self.offline_probe_fails.store(0, Relaxed);
        self.realtime_connected.store(false, Relaxed);
        self.diag.lock().unwrap_or_else(|e| e.into_inner()).clear();
        *self.alert_memory.lock().unwrap_or_else(|e| e.into_inner()) =
            crate::realtime::AlertDedup::new();
        *self
            .lan_last_error
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        *self.active_scope.write().unwrap_or_else(|e| e.into_inner()) = None;
        self.set_reconfigure_check(None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::config::MadarConfig;
    use crate::store::NewOutboxOp;
    use std::sync::Arc;

    fn core_at(db: &str) -> Arc<MadarCore> {
        MadarCore::new(MadarConfig {
            base_url: "http://127.0.0.1:1".into(),
            environment: "dev".into(),
            db_path: db.into(),
            locale: "en".into(),
            app_version: None,
        })
        .unwrap()
    }

    fn temp_db() -> (PathBuf, String) {
        let dir = std::env::temp_dir().join(format!("madar-reconf-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = dir.join("madar.db").to_string_lossy().into_owned();
        (dir, db)
    }

    fn confirmed() -> Option<PushCheck> {
        Some(PushCheck {
            online: true,
            pulled: true,
            at_ms: madar_time::OffsetDateTime::now_utc().unix_millis(),
        })
    }

    fn enqueue(core: &MadarCore, op: &str) -> i64 {
        core.store
            .enqueue(&NewOutboxOp {
                id: uuid::Uuid::new_v4().to_string(),
                op_type: op.into(),
                idempotency_key: uuid::Uuid::new_v4().to_string(),
                payload: "{}".into(),
                event_at: "2026-01-01T00:00:00Z".into(),
                ..Default::default()
            })
            .unwrap()
    }

    fn kinds(v: &ReconfigureReadinessView) -> Vec<&str> {
        v.blockers.iter().map(|b| b.kind.as_str()).collect()
    }

    fn open_till(core: &MadarCore, teller: &str, name: &str) {
        let rec = serde_json::json!({
            "id": "00000000-0000-0000-0000-00000000c001", "teller_id": teller,
            "teller_name": name, "status": "open", "opened_at": "2026-01-01T00:00:00Z"
        });
        let rec: crate::till::TillRecord = serde_json::from_value(rec).unwrap();
        crate::till::save(&core.store, &rec).unwrap();
    }

    #[test]
    fn pure_gate_blocks_on_each_condition() {
        let now = 10_000_000;
        let ok = Some(PushCheck {
            online: true,
            pulled: true,
            at_ms: now,
        });
        let row = |op: &str, st: &str, n| vec![(op.to_string(), st.to_string(), n)];
        assert!(readiness("en", &[], &[], ok, now).allowed);
        for (rows, kind) in [
            (row("create_order", "pending", 3), "pending"),
            (row("create_order", "inflight", 1), "inflight"),
            (row("refund_order", "dead", 1), "dead"),
            (row("lan_mirror", "pending", 2), "lan_mirror"),
            (row("lan_mirror", "dead", 1), "lan_mirror"),
        ] {
            let v = readiness("en", &rows, &[], ok, now);
            assert!(!v.allowed);
            assert_eq!(kinds(&v), vec![kind]);
        }
        let v = readiness("en", &row("create_order", "pending", 3), &[], ok, now);
        assert_eq!(v.blockers[0].label, "3 sales still uploading");
        let v = readiness("en", &row("refund_order", "dead", 1), &[], ok, now);
        assert_eq!(v.blockers[0].label, "1 failed refund — retry or discard");
        let v = readiness("en", &[], &[("t1".into(), "Sara".into())], ok, now);
        assert_eq!(kinds(&v), vec!["till_open"]);
        assert_eq!(v.blockers[0].label, "Close Sara's till first");
        assert_eq!(v.blockers[0].owner_name.as_deref(), Some("Sara"));
        let off = Some(PushCheck {
            online: false,
            pulled: false,
            at_ms: now,
        });
        assert_eq!(kinds(&readiness("en", &[], &[], off, now)), vec!["offline"]);
        assert_eq!(
            kinds(&readiness("en", &[], &[], None, now)),
            vec!["unconfirmed"]
        );
        let stale = Some(PushCheck {
            online: true,
            pulled: true,
            at_ms: now - CHECK_FRESH_MS - 1,
        });
        assert_eq!(
            kinds(&readiness("en", &[], &[], stale, now)),
            vec!["unconfirmed"]
        );
        let no_pull = Some(PushCheck {
            online: true,
            pulled: false,
            at_ms: now,
        });
        assert_eq!(
            kinds(&readiness("en", &[], &[], no_pull, now)),
            vec!["unconfirmed"]
        );
        let ar = readiness("ar", &row("create_order", "pending", 3), &[], ok, now);
        assert!(!ar.blockers[0].label.contains("sales"), "arabic label");
    }

    #[test]
    fn core_readiness_reads_outbox_and_tills() {
        let core = core_at("");
        core.set_reconfigure_check(confirmed());
        assert!(core.reconfigure_readiness().allowed);
        let seq = enqueue(&core, "create_order");
        assert_eq!(kinds(&core.reconfigure_readiness()), vec!["pending"]);
        core.store.mark_inflight(seq).unwrap();
        assert_eq!(kinds(&core.reconfigure_readiness()), vec!["inflight"]);
        core.store.mark_dead(seq, "boom").unwrap();
        assert_eq!(kinds(&core.reconfigure_readiness()), vec!["dead"]);
        core.store.mark_acked(seq, None).unwrap();
        assert!(
            core.reconfigure_readiness().allowed,
            "acked rows do not block"
        );
        let m = enqueue(&core, "lan_mirror");
        assert_eq!(kinds(&core.reconfigure_readiness()), vec!["lan_mirror"]);
        core.store.mark_acked(m, None).unwrap();
        open_till(&core, "00000000-0000-0000-0000-0000000000bb", "Sara");
        let v = core.reconfigure_readiness();
        assert_eq!(kinds(&v), vec!["till_open"]);
        assert_eq!(v.blockers[0].label, "Close Sara's till first");
    }

    #[test]
    fn parked_orders_hold_a_reconfigure_until_they_are_rung_or_discarded() {
        let core = core_at("");
        core.set_reconfigure_check(confirmed());
        let line = serde_json::json!({ "lines": [{ "item_id": "i", "name": "Latte",
            "unit_price_minor": 5000, "qty": 1, "addons": [], "optionals": [] }] });
        crate::cart::set_cart_payload(&core.store, None, &line).unwrap();
        let v = core.reconfigure_readiness();
        assert_eq!(kinds(&v), vec!["parked"], "a cart with lines is work too");
        let entry = crate::held::park_local(
            &core.store,
            "h1",
            "b",
            "Window",
            line.clone(),
            None,
            "dev",
            "2026-01-01T00:00:00Z",
        )
        .unwrap();
        assert_eq!(entry.0.status, "held");
        let v = core.reconfigure_readiness();
        assert!(!v.allowed);
        assert_eq!(v.blockers[0].count, 2);
        assert_eq!(
            v.blockers[0].label,
            "2 parked orders on this till: sell or discard them first"
        );
        assert!(core.start_reconfigure().is_err(), "nothing parked is wiped");
        crate::cart::clear(&core.store, None).unwrap();
        crate::held::terminate_local(&core.store, "h1", "discarded", Some("dev"), "t").unwrap();
        assert!(core.reconfigure_readiness().allowed);
    }

    /// A device bound to a branch, nobody signed in, its bundle knowing a
    /// manager Mona (PIN 9999, may void) and a teller Badr (PIN 2222, may not).
    fn signed_out_device() -> Arc<MadarCore> {
        use argon2::password_hash::SaltString;
        use argon2::{Argon2, PasswordHasher};
        const BRANCH: &str = "00000000-0000-0000-0000-000000000001";
        const MONA: &str = "00000000-0000-0000-0000-0000000000c3";
        const BADR: &str = "00000000-0000-0000-0000-0000000000b2";
        let core = core_at("");
        let hash = |pin: &str| {
            let salt = SaltString::encode_b64(b"madar-test-salt").unwrap();
            Argon2::default()
                .hash_password(pin.as_bytes(), &salt)
                .unwrap()
                .to_string()
        };
        let person = |id: &str, name: &str, pin: &str| {
            serde_json::json!({ "user_id": id, "name": name, "role": "teller",
                "is_active": true, "offline_pin_hash": hash(pin) })
        };
        core.store
            .kv_put(
                crate::session::BUNDLE_KEY,
                &serde_json::json!({
                    "org_id": "00000000-0000-0000-0000-0000000000aa",
                    "generated_at": "2026-06-19T10:00:00Z",
                    "lan_secret": "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff",
                    "tellers": [person(MONA, "Mona", "9999"), person(BADR, "Badr", "2222")]
                })
                .to_string(),
            )
            .unwrap();
        for (id, name, caps) in [
            (MONA, "Mona", vec!["orders.create", "orders.void"]),
            (BADR, "Badr", vec!["orders.create"]),
        ] {
            let row = serde_json::json!({ "id": id, "user_id": id, "name": name, "role": "teller",
                "is_active": true, "capabilities": caps, "is_owner": false });
            core.store
                .with_conn(|c| {
                    c.execute(
                        "INSERT INTO sync_rows (branch_id, type, id, seq, data) VALUES (?1, 'teller', ?2, 1, ?3)",
                        rusqlite::params![BRANCH, id, row.to_string()],
                    )?;
                    Ok(())
                })
                .unwrap();
        }
        device::save(
            &core.store,
            &DeviceConfig {
                branch_id: Some(BRANCH.into()),
                ..Default::default()
            },
        )
        .unwrap();
        core.set_reconfigure_check(confirmed());
        core
    }

    fn park(core: &MadarCore, id: &str, name: &str, by: &str) {
        let line = serde_json::json!({ "lines": [{ "item_id": "i", "name": "Latte",
            "unit_price_minor": 5000, "qty": 2, "addons": [], "optionals": [] }] });
        crate::held::park_local(
            &core.store,
            id,
            "b",
            name,
            line,
            None,
            "dev",
            "2026-01-01T00:00:00Z",
        )
        .unwrap();
        crate::held::set_author_if_missing(&core.store, id, "u", by).unwrap();
    }

    #[test]
    fn a_manager_clears_the_parked_blocker_from_the_sign_in_screen() {
        let core = signed_out_device();
        assert!(core.current_session().is_none(), "nobody is signed in");
        park(&core, "h1", "Window", "Ali");
        park(&core, "h2", "", "Badr");
        let line = serde_json::json!({ "lines": [{ "item_id": "i", "name": "Tea",
            "unit_price_minor": 3000, "qty": 1, "addons": [], "optionals": [] }] });
        crate::cart::set_cart_payload(&core.store, None, &line).unwrap();

        // What would go, named, before anything goes.
        let list = core.reconfigure_parked();
        let shown: Vec<(&str, Option<&str>, i64, i64, bool)> = list
            .iter()
            .map(|h| {
                (
                    h.label.as_str(),
                    h.started_by_name.as_deref(),
                    h.item_count,
                    h.total_minor,
                    h.in_hand,
                )
            })
            .collect();
        assert_eq!(
            shown,
            vec![
                ("Window", Some("Ali"), 2, 10_000, false),
                ("this order", Some("Badr"), 2, 10_000, false),
                ("this order", None, 1, 3000, true),
            ]
        );
        assert_eq!(kinds(&core.reconfigure_readiness()), vec!["parked"]);

        // A teller cannot, a wrong PIN cannot: nothing goes.
        assert!(matches!(
            core.reconfigure_discard_parked("2222".into()),
            Err(CoreError::Forbidden { .. })
        ));
        assert!(core.reconfigure_discard_parked("0000".into()).is_err());
        assert_eq!(core.reconfigure_parked().len(), 3, "nothing discarded");

        // A manager can: everything goes, logged, and the move is free.
        assert_eq!(core.reconfigure_discard_parked("9999".into()).unwrap(), 3);
        assert!(core.reconfigure_parked().is_empty());
        assert!(core.reconfigure_readiness().allowed);
        for id in ["h1", "h2"] {
            assert_eq!(
                crate::held::get(&core.store, id).unwrap().unwrap().status,
                "discarded"
            );
        }
        assert!(crate::cart::lines(&core.store, None).unwrap().is_empty());
        let log: Vec<serde_json::Value> = serde_json::from_str(&core.held_cleanup_log()).unwrap();
        assert_eq!(log.len(), 2, "each order is logged for support");
    }

    #[tokio::test]
    async fn push_now_offline_blocks() {
        let core = core_at("");
        let v = core.reconfigure_push_now().await;
        assert!(!v.allowed);
        assert_eq!(kinds(&v), vec!["offline"]);
    }

    #[test]
    fn wipe_refuses_when_not_allowed() {
        let core = core_at("");
        enqueue(&core, "create_order");
        assert!(core.start_reconfigure().is_err(), "unconfirmed + pending");
        core.set_reconfigure_check(confirmed());
        let err = core.start_reconfigure().unwrap_err();
        assert!(matches!(err, CoreError::Validation { ref field, .. } if field == "reconfigure"));
        assert_eq!(core.store.pending_count().unwrap(), 1, "nothing wiped");
    }

    fn populate(core: &MadarCore, dir: &Path) {
        core.persist_and_set(crate::session::SessionState {
            snapshot: crate::session::SessionSnapshot {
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
            token: None,
            authz: None,
        });
        core.set_device_branch(
            "00000000-0000-0000-0000-000000000001".into(),
            Some("Downtown".into()),
        )
        .unwrap();
        core.set_device_printer(Some("10.0.0.9".into()), Some(9100), Some("star".into()))
            .unwrap();
        core.set_device_printer_paper(Some(384)).unwrap();
        core.set_device_printer_transport("usb".into()).unwrap();
        core.set_device_printer_usb(
            Some("usb1;linux;printer;04b8;0e15;;/dev/usb/lp0".into()),
            Some("TM-T20".into()),
        )
        .unwrap();
        core.set_device_printer_usb_baud(Some(19200)).unwrap();
        core.set_device_scan_camera(Some("front".into())).unwrap();
        core.set_device_receipt_stub(false).unwrap();
        core.set_device_receipt_get_madar(false).unwrap();
        core.set_device_lan_hub(Some("10.0.0.2".into())).unwrap();
        core.store
            .kv_put(crate::session::BUNDLE_KEY, r#"{"lan_secret":"00"}"#)
            .unwrap();
        core.store.kv_put("catalog:menu", "[]").unwrap();
        core.store.blob_put("logo", b"png").unwrap();
        core.store.cursor_set("orders", 7).unwrap();
        let seq = enqueue(core, "create_order");
        core.store.mark_acked(seq, Some("srv")).unwrap();
        core.store.with_conn(|c| {
            c.execute("INSERT INTO sync_rows (type,id,branch_id,seq,data) VALUES ('menu','m1','b',1,'{}')", [])?;
            Ok(())
        }).unwrap();
        for d in ["images", "animations", "assets"] {
            std::fs::create_dir_all(dir.join(d)).unwrap();
            std::fs::write(dir.join(d).join("f.bin"), b"x").unwrap();
        }
    }

    fn assert_fresh(core: &MadarCore, dir: &Path, old_id: &str) {
        let non_empty: Vec<String> = core
            .store
            .with_conn(|c| {
                let names: Vec<String> = c
                    .prepare("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")?
                    .query_map([], |r| r.get(0))?
                    .collect::<Result<_, _>>()?;
                let mut out = Vec::new();
                for n in names {
                    let q = if n == "kv" {
                        "SELECT COUNT(*) FROM kv WHERE k NOT IN ('device_config','lan_device_id') AND k NOT LIKE 'migr:%' AND k NOT LIKE 'store:%'".to_string()
                    } else {
                        format!("SELECT COUNT(*) FROM \"{n}\"")
                    };
                    let cnt: i64 = c.query_row(&q, [], |r| r.get(0))?;
                    if cnt > 0 {
                        out.push(n);
                    }
                }
                Ok(out)
            })
            .unwrap();
        // The integrity check may have queued its own kv stamp after boot.
        assert!(
            non_empty.iter().all(|n| n == "sentry_outbox"),
            "rows left in {non_empty:?}"
        );
        for d in ["images", "animations", "assets"] {
            assert!(
                !dir.join(d).exists() || std::fs::read_dir(dir.join(d)).unwrap().next().is_none(),
                "{d} not empty"
            );
        }
        assert!(core.current_session().is_none());
        assert!(core
            .store
            .kv_get(crate::session::BUNDLE_KEY)
            .unwrap()
            .is_none());
        assert!(core
            .store
            .blob_get(crate::session::K_SESSION_BLOB)
            .unwrap()
            .is_none());
        let new_id = core.store.kv_get("lan_device_id").unwrap().unwrap();
        assert_ne!(new_id, old_id);
        let cfg = core.device_config();
        assert!(cfg.branch_id.is_none() && !cfg.configured && cfg.lan_hub.is_none());
        assert_eq!(cfg.printer_host.as_deref(), Some("10.0.0.9"));
        assert_eq!(cfg.printer_brand.as_deref(), Some("star"));
        assert_eq!(cfg.printer_paper_dots, Some(384));
        // The USB binding is hardware too: a reconfigure keeps it.
        assert_eq!(cfg.printer_transport.as_deref(), Some("usb"));
        assert_eq!(cfg.printer_usb_name.as_deref(), Some("TM-T20"));
        assert_eq!(cfg.printer_usb_baud, Some(19200));
        assert!(cfg.printer_usb_id.unwrap().starts_with("usb1;"));
        // The scanner's camera is the device's hardware too: it stays.
        assert_eq!(cfg.scan_camera.as_deref(), Some("front"));
        // So is the receipt's "Powered by madar" stub setting.
        assert!(!cfg.receipt_stub);
        assert!(!cfg.receipt_get_madar);
        assert_eq!(core.app_route(), crate::AppRoute::DeviceSetup);
        assert!(!marker_path(&core.config.db_path).unwrap().exists());
    }

    /// The loyalty scanner's camera (Settings): front or back; anything
    /// else clears it back to the default, the back camera.
    #[test]
    fn the_scanner_camera_is_front_or_back_and_anything_else_clears_it() {
        let (_dir, db) = temp_db();
        let core = core_at(&db);
        assert_eq!(core.device_config().scan_camera, None);
        core.set_device_scan_camera(Some("front".into())).unwrap();
        assert_eq!(core.device_config().scan_camera.as_deref(), Some("front"));
        core.set_device_scan_camera(Some("sideways".into()))
            .unwrap();
        assert_eq!(core.device_config().scan_camera, None);
    }

    /// The receipt stub prints by default, also for a config saved before
    /// the setting existed; the Settings toggle turns it off and on.
    #[test]
    fn the_receipt_stub_is_on_by_default_and_toggles() {
        let (_dir, db) = temp_db();
        let core = core_at(&db);
        assert!(core.device_config().receipt_stub);
        core.store
            .kv_put("device_config", r#"{"branch_id":"b1"}"#)
            .unwrap();
        assert!(core.device_config().receipt_stub);
        core.set_device_receipt_stub(false).unwrap();
        assert!(!core.device_config().receipt_stub);
        core.set_device_receipt_stub(true).unwrap();
        assert!(core.device_config().receipt_stub);
    }

    /// The tagline-and-QR sub-toggle prints by default, also for a config
    /// saved before it existed, and turns off and on by itself.
    #[test]
    fn the_receipt_get_madar_is_on_by_default_and_toggles() {
        let (_dir, db) = temp_db();
        let core = core_at(&db);
        assert!(core.device_config().receipt_get_madar);
        core.store
            .kv_put(
                "device_config",
                r#"{"branch_id":"b1","hide_receipt_stub":false}"#,
            )
            .unwrap();
        assert!(core.device_config().receipt_get_madar);
        core.set_device_receipt_get_madar(false).unwrap();
        assert!(!core.device_config().receipt_get_madar);
        assert!(
            core.device_config().receipt_stub,
            "the stub keeps its own setting"
        );
        core.set_device_receipt_get_madar(true).unwrap();
        assert!(core.device_config().receipt_get_madar);
    }

    /// On Free the footer prints whatever the device chose: the view reads both
    /// on and locked, and the stored choice is left alone, so moving to Paid
    /// brings the device's own choice back.
    #[test]
    fn free_prints_the_receipt_footer_and_keeps_the_device_choice() {
        let (_dir, db) = temp_db();
        let core = core_at(&db);
        core.set_device_receipt_stub(false).unwrap();
        core.set_device_receipt_get_madar(false).unwrap();
        let paid = core.device_config();
        assert!(!paid.receipt_footer_locked);
        assert!(
            !paid.receipt_stub && !paid.receipt_get_madar,
            "Paid respects the device's choice"
        );

        core.remember_plan(Some("free"));
        let free = core.device_config();
        assert!(free.receipt_footer_locked);
        assert!(
            free.receipt_stub && free.receipt_get_madar,
            "Free prints both"
        );
        let stored = crate::device::load(&core.store);
        assert!(
            stored.hide_receipt_stub && stored.hide_receipt_get_madar,
            "the stored flags are untouched"
        );

        core.remember_plan(Some("paid"));
        let back = core.device_config();
        assert!(!back.receipt_footer_locked);
        assert!(
            !back.receipt_stub && !back.receipt_get_madar,
            "an upgrade restores the device's choice"
        );
    }

    /// The printed receipt follows the same rule: a Free till with both lines
    /// turned off prints the same paper as one with them on.
    #[test]
    fn a_free_receipt_prints_the_footer_the_device_turned_off() {
        use crate::receipt::PrinterBrand;
        let (_dir, db) = temp_db();
        let core = core_at(&db);
        let print = || {
            core.render_receipt(
                Default::default(),
                "Shop".into(),
                "EGP".into(),
                48,
                PrinterBrand::Epson,
            )
            .len()
        };
        let full = print();
        core.set_device_receipt_stub(false).unwrap();
        core.set_device_receipt_get_madar(false).unwrap();
        let bare = print();
        assert!(
            bare < full,
            "Paid: the device's choice drops the footer ({bare} < {full})"
        );
        core.remember_plan(Some("free"));
        assert_eq!(print(), full, "Free: the footer prints anyway");
        core.remember_plan(Some("paid"));
        assert_eq!(print(), bare);
    }

    #[test]
    fn wipe_is_a_fresh_install_keeping_the_printer() {
        let (dir, db) = temp_db();
        let core = core_at(&db);
        populate(&core, &dir);
        let old_id = core.store.kv_get("lan_device_id").unwrap().unwrap();
        core.set_reconfigure_check(confirmed());
        core.start_reconfigure().unwrap();
        assert_fresh(&core, &dir, &old_id);
        assert!(!core.reconfigure_readiness().allowed, "the check is spent");
        drop(core);
        let core = core_at(&db);
        assert!(core.restore_session_cached().is_none());
        assert_fresh(&core, &dir, &old_id);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn interrupted_wipe_finishes_on_boot() {
        let (dir, db) = temp_db();
        let core = core_at(&db);
        populate(&core, &dir);
        let old_id = core.store.kv_get("lan_device_id").unwrap().unwrap();
        // Crash right after the marker, before the store emptied.
        let kept = Kept {
            printer: printer_only(&device::load(&core.store)),
        };
        std::fs::write(
            marker_path(&db).unwrap(),
            serde_json::to_string(&kept).unwrap(),
        )
        .unwrap();
        drop(core);
        let core = core_at(&db);
        assert_fresh(&core, &dir, &old_id);
        drop(core);
        // A torn marker still finishes the wipe from what the store holds.
        let core = core_at(&db);
        populate(&core, &dir);
        let old_id = core.store.kv_get("lan_device_id").unwrap().unwrap();
        std::fs::write(marker_path(&db).unwrap(), "{\"prin").unwrap();
        drop(core);
        let core = core_at(&db);
        assert_fresh(&core, &dir, &old_id);
        let _ = std::fs::remove_dir_all(dir);
    }

    /// A move that failed is told to the person and over: what the device sells
    /// afterwards is still there at its next start. The same for a marker an
    /// older version left behind.
    #[test]
    fn a_failed_move_never_wipes_what_is_sold_after_it() {
        let sold_and_restarted = |core: Arc<MadarCore>, db: &str| {
            enqueue(&core, "create_order");
            drop(core);
            let core = core_at(db);
            assert_eq!(core.store.pending_count().unwrap(), 1, "the sale waits");
            assert!(!marker_path(db).unwrap().exists());
        };

        // Nothing could be wiped (a full disk).
        let (dir, db) = temp_db();
        let core = core_at(&db);
        populate(&core, &dir);
        let sql =
            |core: &MadarCore, q: &str| core.store.with_conn(|c| Ok(c.execute_batch(q)?)).unwrap();
        sql(
            &core,
            "CREATE TRIGGER full BEFORE DELETE ON kv BEGIN SELECT RAISE(ABORT, 'disk is full'); END;",
        );
        core.set_reconfigure_check(confirmed());
        assert!(core.start_reconfigure().is_err());
        sql(&core, "DROP TRIGGER full;");
        assert!(core.device_config().branch_id.is_some(), "as it was");
        sold_and_restarted(core, &db);
        let _ = std::fs::remove_dir_all(dir);

        // Wiped, but for a picture folder that would not go (here: a file).
        let (dir, db) = temp_db();
        let core = core_at(&db);
        populate(&core, &dir);
        std::fs::remove_dir_all(dir.join("images")).unwrap();
        std::fs::write(dir.join("images"), b"x").unwrap();
        core.set_reconfigure_check(confirmed());
        core.start_reconfigure().unwrap();
        assert!(core.device_config().branch_id.is_none(), "a new device");
        std::fs::remove_file(dir.join("images")).unwrap();
        sold_and_restarted(core, &db);
        let _ = std::fs::remove_dir_all(dir);

        // The marker of a move that failed before this rule.
        let (dir, db) = temp_db();
        let core = core_at(&db);
        populate(&core, &dir);
        std::fs::write(marker_path(&db).unwrap(), "{}").unwrap();
        sold_and_restarted(core, &db);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn store_wipe_is_all_or_nothing() {
        let core = core_at("");
        enqueue(&core, "create_order");
        core.store.kv_put("catalog:menu", "[]").unwrap();
        core.store
            .inject_fault(0, crate::store::FaultKind::Interrupt { steps: 1 });
        let res = core.store.wipe_all(&[("device_config", "{}")]);
        core.store.clear_faults();
        if res.is_err() {
            assert_eq!(core.store.pending_count().unwrap(), 1, "rolled back whole");
            assert!(core.store.kv_get("catalog:menu").unwrap().is_some());
        } else {
            assert_eq!(core.store.pending_count().unwrap(), 0);
        }
    }

    #[test]
    fn the_usb_setters_validate_and_round_trip() {
        let core = core_at("");
        for (given, want) in [
            ("usb", "usb"),
            ("bluetooth", "bluetooth"),
            ("lan", "lan"),
            ("serial", "lan"),
            ("", "lan"),
        ] {
            core.set_device_printer_transport(given.into()).unwrap();
            assert_eq!(
                core.device_config().printer_transport.as_deref(),
                Some(want)
            );
        }
        for b in [9600, 19200, 38400, 57600, 115200] {
            core.set_device_printer_usb_baud(Some(b)).unwrap();
            assert_eq!(core.device_config().printer_usb_baud, Some(b));
        }
        for b in [0, 1200, 9601, 230400] {
            core.set_device_printer_usb_baud(Some(19200)).unwrap();
            core.set_device_printer_usb_baud(Some(b)).unwrap();
            assert_eq!(core.device_config().printer_usb_baud, None, "{b}");
        }
        core.set_device_printer_usb_baud(None).unwrap();
        assert_eq!(core.device_config().printer_usb_baud, None);

        core.set_device_printer_usb(Some("id".into()), Some("Name".into()))
            .unwrap();
        let v = core.device_config();
        assert_eq!(v.printer_usb_id.as_deref(), Some("id"));
        assert_eq!(v.printer_usb_name.as_deref(), Some("Name"));
        core.set_device_printer_usb(Some(String::new()), Some(String::new()))
            .unwrap();
        let v = core.device_config();
        assert!(v.printer_usb_id.is_none() && v.printer_usb_name.is_none());
        core.set_device_printer_usb(Some("id".into()), None)
            .unwrap();
        core.set_device_printer_usb(None, None).unwrap();
        assert!(core.device_config().printer_usb_id.is_none());
    }
}
