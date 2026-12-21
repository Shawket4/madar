//! USB printing domain: list the USB receipt printers on this machine and
//! write bytes to one. Pure delegation to `madar-usbprint`. Desktop only
//! (Linux, macOS, Windows); Android goes through a Kotlin channel and iOS has
//! none, so on those platforms the list is empty and a send answers
//! `unsupported`.
//!
//! These are plain `pub fn` (not `#[frb(sync)]`): FRB runs them on its worker
//! pool, so the blocking USB I/O never blocks the Dart isolate.

use crate::api::bridge::MadarBridge;

/// One USB printer found on this machine. `id` is the string the till saves
/// with `set_device_printer_usb` and hands back to `usb_printer_send`.
pub struct UsbPrinterView {
    pub id: String,
    /// Display name (model, or the Windows queue name).
    pub name: String,
    /// `printer`, `vendor`, `serial` or `queue`.
    pub kind: String,
    pub vendor_id: Option<u16>,
    pub product_id: Option<u16>,
    /// The device path or queue name the OS knows it by.
    pub path: String,
    /// The OS wants the user's permission before the till may use it.
    pub needs_permission: bool,
}

/// The outcome of a USB write. `reason` is one of `unplugged`, `permission`,
/// `busy`, `timeout`, `unsupported` or `io` when `ok` is false; `detail` is
/// the English message for the log, never shown to a customer.
pub struct UsbSendResult {
    pub ok: bool,
    pub reason: Option<String>,
    pub detail: Option<String>,
}

impl MadarBridge {
    /// The USB printers on this machine now (empty on Android and iOS).
    pub fn usb_printers(&self) -> Vec<UsbPrinterView> {
        madar_usbprint::list()
            .into_iter()
            .map(|p| UsbPrinterView {
                id: p.id.encode(),
                name: p.name,
                kind: p.id.kind.as_str().to_string(),
                vendor_id: p.id.vid,
                product_id: p.id.pid,
                path: p.id.hint,
                needs_permission: p.needs_permission,
            })
            .collect()
    }

    /// Write rendered receipt bytes to the USB printer saved as `id`.
    /// `baud` is for a USB-serial printer only. Never throws: a failure is
    /// an ordinary print failure the till reports, not a blocked sale.
    pub fn usb_printer_send(&self, id: String, bytes: Vec<u8>, baud: Option<u32>) -> UsbSendResult {
        match madar_usbprint::send(&id, &bytes, baud) {
            Ok(()) => UsbSendResult {
                ok: true,
                reason: None,
                detail: None,
            },
            Err(e) => UsbSendResult {
                ok: false,
                reason: Some(e.reason().to_string()),
                detail: Some(e.to_string()),
            },
        }
    }
}
