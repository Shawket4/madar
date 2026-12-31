//! Device binding + LAN relay bindings — the per-device config (branch / till /
//! station / printer / managed code), reconfigure/clear flows, the Phase E LAN
//! relay controls, and the device-setup branch picker. Pure delegation to
//! madar-core; owns the `DeviceConfigView` and `BranchView` mirrors.
use flutter_rust_bridge::frb;

use crate::api::approvals::ApprovalView;
use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use crate::api::orders::CheckoutRedemption;
use crate::api::till::HeldLeftOpenView;

pub use madar_core::branch_hub::HubSetupView;
pub use madar_core::device::DeviceConfigView;
pub use madar_core::hub_run::{HubBillView, HubPaymentView, HubStatusView, HubUnfinishedView};
pub use madar_core::lan::{LanAdvertView, LanStatusView};
pub use madar_core::reconfigure::{ReconfigureBlockerView, ReconfigureReadinessView};
pub use madar_core::session::BranchView;

/// One reason reconfigure is blocked (a localized `label` with its live count).
#[frb(mirror(ReconfigureBlockerView))]
pub struct _ReconfigureBlockerView {
    pub kind: String,
    pub count: u32,
    pub label: String,
    pub till_id: Option<String>,
    pub owner_name: Option<String>,
}

/// Whether the device may be reconfigured, and what stands in the way.
#[frb(mirror(ReconfigureReadinessView))]
pub struct _ReconfigureReadinessView {
    pub allowed: bool,
    pub blockers: Vec<ReconfigureBlockerView>,
    pub outbox_total: u32,
}

/// The FFI view the host reads to render device-setup / Settings (and to know which
/// screen chrome to show). `configured` is the derived "ready to use" bit.
#[frb(mirror(DeviceConfigView))]
pub struct _DeviceConfigView {
    pub branch_id: Option<String>,
    pub branch_name: Option<String>,
    pub station_id: Option<String>,
    pub printer_host: Option<String>,
    pub printer_port: Option<u16>,
    pub printer_brand: Option<String>,
    pub printer_transport: Option<String>,
    pub printer_bt_address: Option<String>,
    pub printer_bt_name: Option<String>,
    pub printer_usb_id: Option<String>,
    pub printer_usb_name: Option<String>,
    pub printer_usb_baud: Option<u32>,
    pub printer_paper_dots: Option<u32>,
    pub reconfiguring: bool,
    pub lan_hub: Option<String>,
    pub scan_camera: Option<String>,
    #[frb(default = true)]
    pub receipt_stub: bool,
    #[frb(default = true)]
    pub receipt_get_madar: bool,
    /// Free prints the footer whatever the device chose: both flags above read
    /// true and Settings shows them locked on.
    #[frb(default = false)]
    pub receipt_footer_locked: bool,
    pub configured: bool,
}

#[frb(mirror(HubStatusView))]
pub struct _HubStatusView {
    pub is_on: bool,
    pub main_device: Option<String>,
    pub here: bool,
    pub ready: bool,
    pub problem: String,
}

#[frb(mirror(HubBillView))]
pub struct _HubBillView {
    pub bill_key: String,
    pub ticket_id: String,
    pub state: String,
    pub here: bool,
    pub card: bool,
    pub way_out: Option<String>,
    pub words: String,
}

#[frb(mirror(HubPaymentView))]
pub struct _HubPaymentView {
    pub payment_id: String,
    pub device: String,
    pub time: String,
    pub amount_minor: i64,
    pub left_minor: i64,
    pub is_sale: bool,
    pub method: String,
    pub drawer: String,
}

#[frb(mirror(HubUnfinishedView))]
pub struct _HubUnfinishedView {
    pub key: String,
    pub order_id: String,
    pub amount_minor: i64,
    pub words: String,
}

#[frb(mirror(HubSetupView))]
pub struct _HubSetupView {
    pub asked: bool,
    pub is_on: bool,
    pub needs_secret: bool,
    pub key_listed: bool,
    pub keep_awake: bool,
    pub screen_on: bool,
    pub links: u32,
}

/// The LAN relay's health (Settings → Device → LAN, and the host's retry loop).
#[frb(mirror(LanStatusView))]
pub struct _LanStatusView {
    pub running: bool,
    pub peer_count: u32,
    pub manual_hub_count: u32,
    pub last_error: Option<String>,
    pub tcp_port: Option<u16>,
    pub beacon_active: bool,
    pub mdns_active: bool,
    pub native_discovery_active: bool,
    /// Largest clock difference seen against a branch peer, in signed minutes.
    pub peer_skew_minutes: i64,
}

/// What the host advertises as `_madar._tcp` over native Bonjour/NSD (TXT keys
/// match the core's mDNS advert).
#[frb(mirror(LanAdvertView))]
pub struct _LanAdvertView {
    pub device_id: String,
    pub branch_id: String,
    pub role: String,
    pub station_id: Option<String>,
    pub device_code: Option<String>,
    pub tcp_port: u16,
}

/// A selectable branch (device-setup picker).
#[frb(mirror(BranchView))]
pub struct _BranchView {
    pub id: String,
    pub name: String,
    pub is_active: bool,
    pub org_logo_url: Option<String>,
}

impl MadarBridge {
    // ── device binding (branch / till / station / printer) ────────────────

    /// The device's current binding (for device-setup / Settings + screen chrome).
    #[frb(sync)]
    pub fn device_config(&self) -> DeviceConfigView {
        self.inner.device_config()
    }

    /// Bind the device to a branch (device setup). Clears the reconfigure flag.
    pub fn set_device_branch(
        &self,
        branch_id: String,
        branch_name: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .set_device_branch(branch_id, branch_name)
            .map_err(MadarError::from)
    }

    /// Bind the device's kitchen station (a KDS device). `None` clears it.
    pub fn set_device_station(&self, station_id: Option<String>) -> Result<(), MadarError> {
        self.inner
            .set_device_station(station_id)
            .map_err(MadarError::from)
    }

    /// Set the device's receipt/chit printer (host:port + brand `"epson"`/`"star"`).
    /// `None` host clears it.
    pub fn set_device_printer(
        &self,
        host: Option<String>,
        port: Option<u16>,
        brand: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .set_device_printer(host, port, brand)
            .map_err(MadarError::from)
    }

    /// Pick the printer transport — `"bluetooth"` (Classic SPP), `"usb"` or
    /// `"lan"` (raw-TCP, the default; anything unknown reads as `"lan"`). Only the active transport's binding is used at
    /// print time; the other is retained so switching back is lossless.
    pub fn set_device_printer_transport(&self, kind: String) -> Result<(), MadarError> {
        self.inner
            .set_device_printer_transport(kind)
            .map_err(MadarError::from)
    }

    /// Bind the paired Bluetooth printer (MAC `address` + cached display `name`).
    /// `None` address clears it. The core stores the binding; the Flutter
    /// transport opens the socket.
    pub fn set_device_printer_bt(
        &self,
        address: Option<String>,
        name: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .set_device_printer_bt(address, name)
            .map_err(MadarError::from)
    }

    /// Bind the USB printer (`id` is a USB printer id string from
    /// `usb_printers` + cached display `name`). `None`/empty id clears it. The
    /// core stores the binding; the host opens the device.
    pub fn set_device_printer_usb(
        &self,
        id: Option<String>,
        name: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .set_device_printer_usb(id, name)
            .map_err(MadarError::from)
    }

    /// The serial speed of a USB-serial printer: 9600, 19200, 38400, 57600 or
    /// 115200. Anything else (or `None`) clears it to the default (9600).
    pub fn set_device_printer_usb_baud(&self, baud: Option<u32>) -> Result<(), MadarError> {
        self.inner
            .set_device_printer_usb_baud(baud)
            .map_err(MadarError::from)
    }

    /// Pin the receipt raster width in dots (Settings paper-size toggle): 384 for
    /// a 58 mm roll, 576 for 80 mm. `None` clears it → the width falls back to the
    /// transport default (Bluetooth → 384, LAN → 576).
    pub fn set_device_printer_paper(&self, dots: Option<u32>) -> Result<(), MadarError> {
        self.inner
            .set_device_printer_paper(dots)
            .map_err(MadarError::from)
    }

    /// The camera the loyalty scanner opens on: `"front"` or `"back"`;
    /// anything else (or `None`) clears it back to the back camera.
    pub fn set_device_scan_camera(&self, facing: Option<String>) -> Result<(), MadarError> {
        self.inner
            .set_device_scan_camera(facing)
            .map_err(MadarError::from)
    }

    /// Print the "Powered by madar" stub at the foot of receipts; on by
    /// default. The on-screen preview follows it too.
    pub fn set_device_receipt_stub(&self, enabled: bool) -> Result<(), MadarError> {
        self.inner
            .set_device_receipt_stub(enabled)
            .map_err(MadarError::from)
    }

    /// Under the stub, print the tagline, QR and web address; on by default.
    /// The on-screen preview follows it too.
    pub fn set_device_receipt_get_madar(&self, enabled: bool) -> Result<(), MadarError> {
        self.inner
            .set_device_receipt_get_madar(enabled)
            .map_err(MadarError::from)
    }

    /// This device's managed code — the `<DEVICE>` segment of every order_ref.
    /// Auto-assigned (stable random) on first use; the manager renames it in
    /// Settings (e.g. `T1`/`W2`/`K1`) so a branch's devices are distinct.
    #[frb(sync)]
    pub fn device_code(&self) -> String {
        self.inner.device_code()
    }

    /// Set this device's managed code (Settings). Sanitized to short A-Z0-9; an
    /// empty/blank value is ignored (keeps the current code).
    #[frb(sync)]
    pub fn set_device_code(&self, code: String) {
        self.inner.set_device_code(code);
    }

    /// Whether this device may be reconfigured now, with every blocker and its
    /// live count. Local only (no network) — safe on a tick.
    #[frb(sync)]
    pub fn reconfigure_readiness(&self) -> ReconfigureReadinessView {
        self.inner.reconfigure_readiness()
    }

    /// What the reconfigure gate's `parked` blocker counts, each named: every
    /// order parked on this device and any cart holding lines. Local; works
    /// with nobody signed in.
    #[frb(sync)]
    pub fn reconfigure_parked(&self) -> Vec<HeldLeftOpenView> {
        self.inner.reconfigure_parked()
    }

    /// Discard everything the `parked` blocker counts, approved by a manager's
    /// PIN (`orders.void` at this device's branch) — so a device nobody can
    /// sign in to any more is never stuck. Returns how many went.
    pub fn reconfigure_discard_parked(&self, approver_pin: String) -> Result<u32, MadarError> {
        self.inner
            .reconfigure_discard_parked(approver_pin)
            .map_err(MadarError::from)
    }

    /// "Push now": confirm online, drain the outbox, final `/sync/pull`, and
    /// record the outcome the reconfigure gate reads.
    pub async fn reconfigure_push_now(&self) -> ReconfigureReadinessView {
        self.inner.reconfigure_push_now().await
    }

    /// Reconfigure = a gated fresh install: refused unless readiness allows it;
    /// otherwise wipes every local row, cache, the session, the offline bundle
    /// and the device id (printer settings kept) → the device-setup screen.
    pub fn start_reconfigure(&self) -> Result<(), MadarError> {
        self.inner.start_reconfigure().map_err(MadarError::from)
    }

    /// Wipe the device binding entirely (factory reset of the device config).
    pub fn clear_device(&self) -> Result<(), MadarError> {
        self.inner.clear_device().map_err(MadarError::from)
    }

    // ── LAN relay control (Phase E) ────────────────────────────────────────

    /// Persist a manual LAN hub-IP (`host` or `host:port`) in the device config and,
    /// if the relay is running, register it immediately. `None`/empty clears it.
    pub fn set_device_lan_hub(&self, hub: Option<String>) -> Result<(), MadarError> {
        self.inner.set_device_lan_hub(hub).map_err(MadarError::from)
    }

    /// Start the LAN relay for the signed-in branch (idempotent). Needs a session +
    /// the cached bundle's LAN secret; binds the embedded server, begins discovery
    /// (mDNS + UDP beacon), advertises this till's open shift, and wires any manual
    /// hub. Safe to call after every login — a no-op if already running.
    pub async fn lan_start(&self) -> Result<(), MadarError> {
        self.inner.lan_start().await.map_err(MadarError::from)
    }

    /// Stop + tear down the LAN relay (idempotent). Call on logout / branch switch.
    pub fn lan_stop(&self) {
        self.inner.lan_stop();
    }

    /// The LAN relay's health: running, peers, last start error, bound port, and
    /// which discovery layers are live.
    #[frb(sync)]
    pub fn lan_status(&self) -> LanStatusView {
        self.inner.lan_status()
    }

    // ── The branch hub (phase A2) ──────────────────────────────────────────

    /// What the app must do for the branch's hub here; all false where the
    /// branch has none.
    #[frb(sync)]
    pub fn hub_setup(&self) -> HubSetupView {
        self.inner.hub_setup()
    }

    /// A new secret for the system's key storage. Store it, read it back, and
    /// give what was read to `hub_unlock`. Never log it.
    #[frb(sync)]
    pub fn hub_new_secret(&self) -> Result<String, MadarError> {
        self.inner.hub_new_secret().map_err(MadarError::from)
    }

    /// Open this device's key with the secret the system's storage gave.
    pub async fn hub_unlock(&self, secret: String) -> Result<(), MadarError> {
        self.inner
            .hub_unlock(secret)
            .await
            .map_err(MadarError::from)
    }

    /// The same on Windows and Linux, where the core keeps the secret.
    pub async fn hub_unlock_desktop(&self) -> Result<(), MadarError> {
        self.inner
            .hub_unlock_desktop()
            .await
            .map_err(MadarError::from)
    }

    /// The app went behind another one (`false`) or came back.
    pub async fn hub_in_front(&self, front: bool) {
        self.inner.hub_in_front(front).await;
    }

    // ── The branch hub running (phase A3). All empty where there is none ───

    /// The shop's main device now.
    #[frb(sync)]
    pub fn hub_status(&self) -> HubStatusView {
        self.inner.hub_status()
    }

    /// Seconds until bills can be charged here, for a countdown.
    #[frb(sync)]
    pub fn hub_starting_seconds(&self) -> Option<u32> {
        self.inner.hub_starting_seconds()
    }

    /// Every bill someone is charging or whose payment must be looked at.
    #[frb(sync)]
    pub fn hub_bills(&self) -> Vec<HubBillView> {
        self.inner.hub_bills()
    }

    /// The Charge sheet opened, or its figures changed: nobody else can charge
    /// the bill until it is paid or let go. `checked`: the cashier looked,
    /// after "may have taken payment". What comes back is to be read before
    /// the money is taken.
    #[allow(clippy::too_many_arguments)]
    pub async fn hub_charge(
        &self,
        ticket_id: String,
        till_id: String,
        loyalty_redemptions: Vec<CheckoutRedemption>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
        waive_service: bool,
        checked: bool,
    ) -> Result<Option<String>, MadarError> {
        self.inner
            .hub_charge(
                ticket_id,
                till_id,
                loyalty_redemptions,
                discount_type,
                discount_value,
                waive_service,
                checked,
            )
            .await
            .map_err(MadarError::from)
    }

    /// The guest's card is going into the machine.
    #[frb(sync)]
    pub fn hub_card_started(&self, ticket_id: String) -> Result<(), MadarError> {
        self.inner
            .hub_card_started(ticket_id)
            .map_err(MadarError::from)
    }

    /// The sheet closed with nothing taken, or the machine declined the card.
    #[frb(sync)]
    pub fn hub_let_go(&self, ticket_id: String, declined: bool) -> Result<(), MadarError> {
        self.inner
            .hub_let_go(ticket_id, declined)
            .map_err(MadarError::from)
    }

    /// Let a bill go whose device is gone (a manager).
    pub async fn hub_release_bill(
        &self,
        ticket_id: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .hub_release_bill(ticket_id, approval)
            .await
            .map_err(MadarError::from)
    }

    /// What the card machine of a device that is gone says (a manager):
    /// `reference` is the machine's own number, `None` when it took nothing.
    pub async fn hub_resolve_payment(
        &self,
        ticket_id: String,
        payment_method_id: String,
        reference: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .hub_resolve_payment(ticket_id, payment_method_id, reference, approval)
            .await
            .map_err(MadarError::from)
    }

    /// Charge a shared bill on this till with no main device possible, by a
    /// manager's word and a reason. The next `hub_charge` and the settle go
    /// through; a phone is always refused.
    #[frb(sync)]
    pub fn hub_charge_alone(
        &self,
        ticket_id: String,
        reason: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .hub_charge_alone(ticket_id, reason, approval)
            .map_err(MadarError::from)
    }

    /// The bill on an open Charge sheet is still this device's to charge.
    /// `false`: its claim ended, and the sheet asks again.
    #[frb(sync)]
    pub fn hub_still_mine(&self, ticket_id: String) -> bool {
        self.inner.hub_still_mine(ticket_id)
    }

    /// The bill on an open Charge sheet is being asked for through the internet:
    /// what to say meanwhile. `None` otherwise.
    #[frb(sync)]
    pub fn hub_asking(&self, ticket_id: String) -> Option<String> {
        self.inner.hub_asking(ticket_id)
    }

    /// Seconds left to take the money of a bill this phone was given through
    /// the internet; it asks again by itself before that. `None` otherwise.
    #[frb(sync)]
    pub fn hub_yes_seconds(&self, ticket_id: String) -> Option<u32> {
        self.inner.hub_yes_seconds(ticket_id)
    }

    /// The bill on the Charge sheet was given to this device and nobody can say
    /// that it still is: what to tell the person. `None` otherwise.
    #[frb(sync)]
    pub fn hub_ran_out(&self, ticket_id: String) -> Option<String> {
        self.inner.hub_ran_out(ticket_id)
    }

    /// More money was given back on this sale than was paid: what to say.
    #[frb(sync)]
    pub fn hub_sale_warning(&self, order_id: String) -> Option<String> {
        self.inner.hub_sale_warning(order_id)
    }

    /// Two tills were paid for this sale's bill: its payments with money left,
    /// for the person to pick the one a refund gives back. Empty otherwise.
    #[frb(sync)]
    pub fn hub_payments(&self, order_id: String) -> Vec<HubPaymentView> {
        self.inner.hub_payments(order_id)
    }

    /// `HUB_PAID_ELSEWHERE`, and the cashier did take this money too: it is
    /// booked as a second payment, and flagged.
    #[frb(sync)]
    pub fn hub_took_it(&self, ticket_id: String) -> Result<(), MadarError> {
        self.inner.hub_took_it(ticket_id).map_err(MadarError::from)
    }

    /// `HUB_VOID_UNCONFIRMED` (a till was allowed to void this sale and never
    /// said it did), and the person asked the guest whether they had their money
    /// back: the next void of the sale is booked, and flagged.
    #[frb(sync)]
    pub fn hub_void_anyway(&self, order_id: String, money_back: bool) {
        self.inner.hub_void_anyway(order_id, money_back);
    }

    /// Money the main device allowed to go back, with nobody here to hear it.
    #[frb(sync)]
    pub fn hub_unfinished(&self) -> Vec<HubUnfinishedView> {
        self.inner.hub_unfinished()
    }

    /// The answer to one of `hub_unfinished`: the money went back, or never did.
    #[frb(sync)]
    pub fn hub_finish(&self, key: String, gave: bool) -> Result<(), MadarError> {
        self.inner.hub_finish(key, gave).map_err(MadarError::from)
    }

    /// The till the shop knows the signed-in person to have open somewhere.
    #[frb(sync)]
    pub fn hub_my_open_till(&self) -> Option<String> {
        self.inner.hub_my_open_till()
    }

    /// A manager's PIN lets the signed-in person work on this device though the
    /// main device's list lacks them (`HUB_PERSON`).
    pub async fn hub_let_me_in(
        &self,
        reason: String,
        approval: ApprovalView,
    ) -> Result<(), MadarError> {
        self.inner
            .hub_let_me_in(reason, approval)
            .await
            .map_err(MadarError::from)
    }

    /// This device's native Bonjour advert, or `None` while the relay is down.
    #[frb(sync)]
    pub fn lan_advert(&self) -> Option<LanAdvertView> {
        self.inner.lan_advert()
    }

    /// Feed a peer resolved by native Bonjour/NSD into the relay. Re-note live
    /// peers every few seconds so the TTL keeps them.
    #[frb(sync)]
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
        self.inner.lan_note_peer(
            device_id,
            branch_id,
            host,
            port,
            role,
            station_id,
            device_code,
        )
    }

    /// Whether the LAN relay is currently running.
    #[frb(sync)]
    pub fn lan_active(&self) -> bool {
        self.inner.lan_active()
    }

    /// Live discovered peers + manual hubs (a "LAN: N devices" diagnostics chip).
    #[frb(sync)]
    pub fn lan_peer_count(&self) -> u32 {
        self.inner.lan_peer_count()
    }

    /// The LAN shift-open gate: is a till at this branch advertising a FRESH open
    /// shift right now? The freshest "is the branch operating" signal (it beats the
    /// backend, which may not yet know a till opened/closed). `false` if not running.
    #[frb(sync)]
    pub fn lan_branch_has_open_till(&self) -> bool {
        self.inner.lan_branch_has_open_till()
    }

    // ── branches (device-setup picker) ─────────────────────────────────────

    /// Bind this device with a dashboard activation code (no manager login).
    pub async fn activate_device(&self, code: String) -> Result<BranchView, MadarError> {
        self.inner
            .activate_device(code)
            .await
            .map_err(MadarError::from)
    }

    /// List the org's active branches — for the device-setup picker. Requires a
    /// live (manager) session; online-only.
    pub async fn list_branches(&self) -> Result<Vec<BranchView>, MadarError> {
        self.inner.list_branches().await.map_err(MadarError::from)
    }
}
