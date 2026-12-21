//! Device configuration — the per-device binding, owned by the CORE (not the host).
//!
//! THE ONE RULE (see lib.rs): all real logic + state lives in Rust. So the device's
//! branch, till (drawer), kitchen station, printer, and the reconfigure flag are
//! persisted HERE, in the core's SQLite kv store — NOT in Swift `UserDefaults` /
//! Kotlin `SharedPreferences`. The hosts only call the getters/setters and render.
//!
//! `app_route`, `open_till`, `refresh_till`, `sign_in` and printing all read this
//! config instead of taking host-passed parameters. One JSON blob under one kv key
//! keeps it a simple singleton (there is exactly one device binding per install).

use serde::{Deserialize, Serialize};

use crate::error::CoreResult;
use crate::store::Store;

/// kv key holding the device-config JSON blob.
const KEY: &str = "device_config";

/// Default raster width (dots @ 203 dpi) for a Bluetooth printer — a 58 mm
/// portable (the P300 class), ~48 mm / 384 printable dots.
const BT_PAPER_DOTS: u32 = 384;
/// Default raster width for a LAN printer — a 72 mm desktop head (Epson/Star),
/// 576 dots. Matches `render::PRINT_WIDTH`, the historical hardcoded value.
const LAN_PAPER_DOTS: u32 = 576;
/// Default raster width for a USB printer: a desktop 80 mm head, 576 dots,
/// same as LAN. A 58 mm USB head pins 384 with the paper toggle.
const USB_PAPER_DOTS: u32 = 576;

/// The persisted device binding. All-`Option` because a fresh install has none of
/// it; the device-setup flow fills branch (+ till for a POS, or station for a KDS).
#[derive(Serialize, Deserialize, Default, Clone, Debug)]
pub(crate) struct DeviceConfig {
    /// The branch this device is bound to (the org is derived from it at login).
    pub branch_id: Option<String>,
    /// Cached branch display name (so the login screen shows it offline).
    pub branch_name: Option<String>,
    /// The kitchen station a KDS device displays. Required to route a kitchen-role
    /// session to the board; unused by POS/waiter devices.
    pub station_id: Option<String>,
    /// The device's own receipt/chit printer (host:port).
    pub printer_host: Option<String>,
    pub printer_port: Option<u16>,
    /// Printer command dialect — `"epson"` (ESC/POS) or `"star"` (Star Line Mode).
    /// The two are not byte-compatible; the host maps this to the render brand.
    pub printer_brand: Option<String>,
    /// Which transport carries the rendered receipt bytes — `"lan"` (raw-TCP
    /// JetDirect, the default when `None`), `"bluetooth"` (Classic SPP to a
    /// paired device) or `"usb"` (a USB printer, serial bridge or Windows
    /// queue). Picks the active binding; the three coexist so switching
    /// back doesn't lose the other's address.
    #[serde(default)]
    pub printer_transport: Option<String>,
    /// The paired Bluetooth printer's MAC address (an Android bonded device).
    /// The CORE never opens the socket — the Flutter transport does — but the
    /// binding lives here beside the network printer for one source of truth.
    #[serde(default)]
    pub printer_bt_address: Option<String>,
    /// Cached Bluetooth printer display name (so Settings shows it offline).
    #[serde(default)]
    pub printer_bt_name: Option<String>,
    /// The chosen USB printer, a `madar_usbprint::PrinterId` string. The CORE
    /// never opens the device — the host transport does — but the binding
    /// lives here beside the others for one source of truth. Local only.
    #[serde(default)]
    pub printer_usb_id: Option<String>,
    /// Cached USB printer display name (so Settings shows it while unplugged).
    #[serde(default)]
    pub printer_usb_name: Option<String>,
    /// Serial speed for a USB-serial printer; `None` = the crate default
    /// (9600). Other USB kinds ignore it.
    #[serde(default)]
    pub printer_usb_baud: Option<u32>,
    /// Raster width in dots for the rendered receipt bitmap. `None` = resolve from
    /// the active transport (Bluetooth → 384 / 58 mm, LAN and USB → 576 / 72-80 mm); an
    /// explicit value (the Settings paper-size toggle) always wins. Lets a 58 mm
    /// portable and an 80 mm desktop head coexist with no re-render path.
    #[serde(default)]
    pub printer_paper_dots: Option<u32>,
    /// `true` while the manager is re-running device setup — forces `DeviceSetup`
    /// even though a branch is already bound.
    #[serde(default)]
    pub reconfiguring: bool,
    /// Manual LAN-relay hub address (`host` or `host:port`), the always-works
    /// discovery fallback when mDNS + the UDP beacon are both filtered. Empty/None =
    /// rely on auto-discovery. (Phase E.)
    #[serde(default)]
    pub lan_hub: Option<String>,
    /// The camera the loyalty scanner opens on: `"front"` or `"back"`; `None`
    /// = back. A tablet on a counter stand faces the teller with its front
    /// camera, so the shop picks per device; the scanner's flip is one-off.
    #[serde(default)]
    pub scan_camera: Option<String>,
    /// The Settings toggle for the "Powered by madar" stub at the foot of a
    /// printed receipt. Stored inverted so a fresh install, and a config saved
    /// before the toggle existed, print it.
    #[serde(default)]
    pub hide_receipt_stub: bool,
    /// The sub-toggle under it: the tagline, QR and web address printed under
    /// the stub. Stored inverted too, so it prints until someone turns it off.
    #[serde(default)]
    pub hide_receipt_get_madar: bool,
    /// This till's say on automatic kitchen chits after a sale: `"follow"`
    /// (the branch's rule), `"always"` or `"never"`. `None` = follow. Never
    /// on the wire.
    #[serde(default)]
    pub kitchen_chit_override: Option<String>,
}

impl DeviceConfig {
    /// Whether the device is ready to use (bound to a branch and not mid-setup).
    pub fn configured(&self) -> bool {
        self.branch_id.is_some() && !self.reconfiguring
    }

    /// Effective raster width in dots. Honors an explicit `printer_paper_dots`;
    /// otherwise defaults by transport — a Bluetooth printer is assumed to be a
    /// 58 mm portable (384 dots), LAN a 72 mm desktop head (576 dots).
    pub fn paper_dots(&self) -> u32 {
        self.printer_paper_dots
            .unwrap_or(match self.printer_transport.as_deref() {
                Some("bluetooth") => BT_PAPER_DOTS,
                Some("usb") => USB_PAPER_DOTS,
                _ => LAN_PAPER_DOTS,
            })
    }

    /// Whether the active printer has an auto-cutter. Desktop (LAN) heads do;
    /// Bluetooth portables (the P300 class) don't — so the raster feeds extra
    /// paper instead of emitting a `GS V` cut the head would choke on or ignore.
    pub fn printer_has_cutter(&self) -> bool {
        match self.printer_transport.as_deref() {
            Some("bluetooth") => false,
            Some("usb") => true,
            _ => true,
        }
    }

    /// What the receipt footer prints: `(stub, get_madar)`. On a plan that
    /// locks the footer (Free) both print, whatever this device chose; the
    /// stored choice is left as it is, so an upgrade brings it back.
    pub fn receipt_footer(&self, locked: bool) -> (bool, bool) {
        if locked {
            (true, true)
        } else {
            (!self.hide_receipt_stub, !self.hide_receipt_get_madar)
        }
    }
}

/// Load the device config (an empty default when nothing's been set yet).
pub(crate) fn load(store: &Store) -> DeviceConfig {
    store
        .kv_get(KEY)
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

/// Persist the device config.
pub(crate) fn save(store: &Store, cfg: &DeviceConfig) -> CoreResult<()> {
    let json = serde_json::to_string(cfg).map_err(|e| crate::error::CoreError::Internal {
        detail: format!("device cfg: {e}"),
    })?;
    store.kv_put(KEY, &json)
}

/// Read-modify-write helper so each setter is a one-liner.
pub(crate) fn update(store: &Store, f: impl FnOnce(&mut DeviceConfig)) -> CoreResult<DeviceConfig> {
    let mut cfg = load(store);
    f(&mut cfg);
    save(store, &cfg)?;
    Ok(cfg)
}

/// The FFI view the host reads to render device-setup / Settings (and to know which
/// screen chrome to show). `configured` is the derived "ready to use" bit.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct DeviceConfigView {
    pub branch_id: Option<String>,
    pub branch_name: Option<String>,
    pub station_id: Option<String>,
    pub printer_host: Option<String>,
    pub printer_port: Option<u16>,
    pub printer_brand: Option<String>,
    pub printer_transport: Option<String>,
    pub printer_bt_address: Option<String>,
    pub printer_bt_name: Option<String>,
    /// The chosen USB printer's id string (see `DeviceConfig`), local only.
    pub printer_usb_id: Option<String>,
    pub printer_usb_name: Option<String>,
    pub printer_usb_baud: Option<u32>,
    pub printer_paper_dots: Option<u32>,
    pub reconfiguring: bool,
    pub lan_hub: Option<String>,
    pub scan_camera: Option<String>,
    /// Whether receipts print the "Powered by madar" stub (default on).
    pub receipt_stub: bool,
    /// Whether, under the stub, receipts print the tagline, QR and web
    /// address (default on; only with the stub).
    pub receipt_get_madar: bool,
    /// The plan prints the footer whatever this device chose (Free): both
    /// flags above read true and Settings shows them locked on.
    pub receipt_footer_locked: bool,
    pub configured: bool,
}

impl From<DeviceConfig> for DeviceConfigView {
    fn from(c: DeviceConfig) -> Self {
        DeviceConfigView::of(c, false)
    }
}

impl DeviceConfigView {
    /// The view with the receipt footer as it prints: `receipt_footer_locked`
    /// (a Free plan) prints both, whatever the device's stored choice.
    pub(crate) fn of(c: DeviceConfig, receipt_footer_locked: bool) -> Self {
        let configured = c.configured();
        let (receipt_stub, receipt_get_madar) = c.receipt_footer(receipt_footer_locked);
        DeviceConfigView {
            branch_id: c.branch_id,
            branch_name: c.branch_name,
            station_id: c.station_id,
            printer_host: c.printer_host,
            printer_port: c.printer_port,
            printer_brand: c.printer_brand,
            printer_transport: c.printer_transport,
            printer_bt_address: c.printer_bt_address,
            printer_bt_name: c.printer_bt_name,
            printer_usb_id: c.printer_usb_id,
            printer_usb_name: c.printer_usb_name,
            printer_usb_baud: c.printer_usb_baud,
            printer_paper_dots: c.printer_paper_dots,
            reconfiguring: c.reconfiguring,
            lan_hub: c.lan_hub,
            scan_camera: c.scan_camera,
            receipt_stub,
            receipt_get_madar,
            receipt_footer_locked,
            configured,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::Store;

    fn store() -> Store {
        Store::open("").unwrap() // in-memory
    }

    /// Unlocked, the footer is the device's choice; locked (Free), both print
    /// and the config itself is not changed.
    #[test]
    fn a_locked_receipt_footer_prints_both() {
        let c = DeviceConfig {
            hide_receipt_stub: true,
            hide_receipt_get_madar: true,
            ..Default::default()
        };
        assert_eq!(c.receipt_footer(false), (false, false));
        assert_eq!(c.receipt_footer(true), (true, true));
        assert!(c.hide_receipt_stub && c.hide_receipt_get_madar);
        let v = DeviceConfigView::of(c.clone(), true);
        assert!(v.receipt_stub && v.receipt_get_madar && v.receipt_footer_locked);
        let v = DeviceConfigView::from(c);
        assert!(!v.receipt_stub && !v.receipt_get_madar && !v.receipt_footer_locked);
        let only_qr_off = DeviceConfig {
            hide_receipt_get_madar: true,
            ..Default::default()
        };
        assert_eq!(only_qr_off.receipt_footer(false), (true, false));
    }

    #[test]
    fn defaults_to_unconfigured() {
        let s = store();
        let cfg = load(&s);
        assert!(cfg.branch_id.is_none());
        assert!(!cfg.configured());
    }

    #[test]
    fn round_trips_and_reconfigure_gates_configured() {
        let s = store();
        update(&s, |c| {
            c.branch_id = Some("b1".into());
            c.branch_name = Some("Main".into());
            c.station_id = Some("grill".into());
        })
        .unwrap();
        let cfg = load(&s);
        assert_eq!(cfg.branch_id.as_deref(), Some("b1"));
        assert_eq!(cfg.station_id.as_deref(), Some("grill"));
        assert!(
            cfg.configured(),
            "branch set, not reconfiguring → configured"
        );

        update(&s, |c| c.reconfiguring = true).unwrap();
        assert!(!load(&s).configured(), "mid-reconfigure → not configured");

        update(&s, |c| c.reconfiguring = false).unwrap();
        assert!(load(&s).configured());
    }

    fn with_transport(t: Option<&str>) -> DeviceConfig {
        DeviceConfig {
            printer_transport: t.map(String::from),
            ..Default::default()
        }
    }

    #[test]
    fn usb_defaults_to_80mm_with_a_cutter() {
        let c = with_transport(Some("usb"));
        assert_eq!(c.paper_dots(), 576);
        assert!(c.printer_has_cutter());
        let pinned = DeviceConfig {
            printer_paper_dots: Some(384),
            ..c
        };
        assert_eq!(pinned.paper_dots(), 384, "an explicit paper pin wins");
        assert!(pinned.printer_has_cutter());
    }

    #[test]
    fn lan_and_bluetooth_paper_and_cutter_are_unchanged() {
        for t in [None, Some("lan")] {
            let c = with_transport(t);
            assert_eq!((c.paper_dots(), c.printer_has_cutter()), (576, true));
        }
        let bt = with_transport(Some("bluetooth"));
        assert_eq!((bt.paper_dots(), bt.printer_has_cutter()), (384, false));
    }

    #[test]
    fn old_blobs_without_usb_fields_load() {
        let s = store();
        // A blob saved by a build that never had the USB (or even BT) fields.
        s.kv_put(
            KEY,
            r#"{"branch_id":"b1","printer_host":"10.0.0.9","printer_port":9100}"#,
        )
        .unwrap();
        let c = load(&s);
        assert_eq!(c.branch_id.as_deref(), Some("b1"));
        assert_eq!(c.printer_host.as_deref(), Some("10.0.0.9"));
        assert!(c.printer_usb_id.is_none() && c.printer_usb_name.is_none());
        assert!(c.printer_usb_baud.is_none());
        // And a blob with a Bluetooth binding but no USB fields.
        s.kv_put(
            KEY,
            r#"{"printer_transport":"bluetooth","printer_bt_address":"AA:BB"}"#,
        )
        .unwrap();
        let c = load(&s);
        assert_eq!(c.printer_bt_address.as_deref(), Some("AA:BB"));
        assert!(c.printer_usb_id.is_none());
    }

    #[test]
    fn the_usb_binding_round_trips_into_the_view() {
        let s = store();
        update(&s, |c| {
            c.printer_transport = Some("usb".into());
            c.printer_usb_id = Some("usb1;linux;printer;04b8;0e15;;/dev/usb/lp0".into());
            c.printer_usb_name = Some("EPSON TM-T20".into());
            c.printer_usb_baud = Some(19200);
        })
        .unwrap();
        let v = DeviceConfigView::from(load(&s));
        assert_eq!(v.printer_transport.as_deref(), Some("usb"));
        assert_eq!(v.printer_usb_name.as_deref(), Some("EPSON TM-T20"));
        assert_eq!(v.printer_usb_baud, Some(19200));
        assert!(v.printer_usb_id.unwrap().starts_with("usb1;"));
    }

    /// A USB till's receipt bytes are the LAN till's, byte for byte, for the
    /// same bitmap and paper; Bluetooth differs only by its own two inputs
    /// (384 dots, no cut). The bytes depend on nothing else the transport sets.
    #[test]
    fn usb_receipt_bytes_equal_lan_and_bt_is_unchanged() {
        use crate::receipt::{raster_for, Bitmap, PrinterBrand};
        let bmp = |width: u32| {
            let row_bytes = (width / 8) as usize;
            Bitmap {
                width,
                rows: 6,
                bytes: (0..row_bytes * 6).map(|i| (i * 7 % 251) as u8).collect(),
            }
        };
        let bytes = |c: &DeviceConfig, brand| {
            raster_for(brand, &bmp(c.paper_dots()), c.printer_has_cutter())
        };
        for brand in [PrinterBrand::Epson, PrinterBrand::Star] {
            let lan = bytes(&with_transport(Some("lan")), brand);
            assert_eq!(bytes(&with_transport(Some("usb")), brand), lan);
            assert_eq!(bytes(&with_transport(None), brand), lan);
        }
        // LAN's inputs, pinned: 576 dots with the GS V cut at the end.
        let lan = bytes(&with_transport(Some("lan")), PrinterBrand::Epson);
        assert_eq!(&lan[lan.len() - 4..], &[0x1D, b'V', 0x41, 0x05]);
        // Bluetooth: 384 dots, feeds instead of cutting.
        let bt = bytes(&with_transport(Some("bluetooth")), PrinterBrand::Epson);
        assert_ne!(&bt[bt.len() - 4..], &[0x1D, b'V', 0x41, 0x05]);
        assert_eq!(bt, raster_for(PrinterBrand::Epson, &bmp(384), false));
    }
}
