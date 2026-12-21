//! USB printers on macOS: nusb (IOKit) for printer-class and vendor-class
//! heads, plus the `/dev/cu.*` serial ports. No permission prompt is needed
//! to list or write on a desktop app, so `needs_permission` is always false.

use std::fs;

use nusb::MaybeFuture;

use crate::model::{self, Kind, PrinterId, UsbPrinter};
use crate::{serial_unix, usbdev, PrintError};

/// Every USB printer on this machine now (any order; lib.rs sorts and dedups).
pub(crate) fn list() -> Vec<UsbPrinter> {
    let mut out = list_usb();
    out.extend(list_serial());
    out
}

/// Write `bytes` to `printer` (already re-found), in chunks with a timeout.
/// `baud` is for a serial printer.
pub(crate) fn write(printer: &UsbPrinter, bytes: &[u8], baud: u32) -> Result<(), PrintError> {
    match printer.id.kind {
        Kind::Serial => serial_unix::write(&printer.id.hint, bytes, baud),
        Kind::Printer | Kind::Vendor => usbdev::write(printer, bytes, false),
        Kind::Queue => Err(PrintError::Unsupported),
    }
}

fn list_usb() -> Vec<UsbPrinter> {
    let Ok(devices) = nusb::list_devices().wait() else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for info in devices {
        let vid = info.vendor_id();
        if model::is_serial_bridge(vid) {
            continue;
        }
        if !info
            .interfaces()
            .any(|i| i.class() == 7 || i.class() == 0xFF)
        {
            continue;
        }
        let Ok(device) = info.open().wait() else {
            continue;
        };
        let Ok(cfg) = device.active_configuration() else {
            continue;
        };
        let Some(route) = model::classify(vid, &usbdev::interfaces_of(&cfg)) else {
            continue;
        };
        out.push(UsbPrinter {
            id: PrinterId {
                platform: model::PLATFORM.to_string(),
                kind: route.kind,
                vid: Some(vid),
                pid: Some(info.product_id()),
                serial: info.serial_number().map(str::to_string),
                hint: format!("usb:{:x}", info.location_id()),
            },
            name: model::display_name(
                info.manufacturer_string(),
                info.product_string(),
                Some(vid),
                Some(info.product_id()),
            ),
            needs_permission: false,
        });
    }
    out
}

/// A `/dev/cu.*` name worth offering: not the Bluetooth ports or the console.
fn wanted_serial(name: &str) -> bool {
    name.starts_with("cu.")
        && name != "cu.debug-console"
        && !name.contains("Bluetooth")
        && !name.contains("debug-console")
}

/// What Settings calls a serial port, with the chip when the name shows it.
fn serial_label(name: &str) -> String {
    let chip = if name.contains("wchusbserial") {
        "CH340"
    } else if name.contains("SLAB_USBtoUART") {
        "CP210x"
    } else if name.contains("usbserial-") || name.contains("usbmodem") {
        "USB serial"
    } else {
        return name.to_string();
    };
    if chip == "USB serial" {
        format!("USB serial ({name})")
    } else {
        format!("{chip} USB serial ({name})")
    }
}

fn list_serial() -> Vec<UsbPrinter> {
    let Ok(rd) = fs::read_dir("/dev") else {
        return Vec::new();
    };
    rd.filter_map(|e| e.ok())
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|n| wanted_serial(n))
        .map(|n| UsbPrinter {
            id: PrinterId {
                platform: model::PLATFORM.to_string(),
                kind: Kind::Serial,
                vid: None,
                pid: None,
                serial: None,
                hint: format!("/dev/{n}"),
            },
            name: serial_label(&n),
            needs_permission: false,
        })
        .collect()
}
