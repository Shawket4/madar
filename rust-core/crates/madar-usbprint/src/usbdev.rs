//! Raw USB through nusb on Linux and macOS (class 7 / vendor bulk OUT):
//! find the device again, claim its printer interface, send bulk OUT chunks.

use nusb::descriptors::{ConfigurationDescriptor, TransferType};
use nusb::transfer::{Buffer, Bulk, Out, TransferError};
use nusb::{DeviceInfo, ErrorKind, MaybeFuture};

use crate::model::{self, EndpointInfo, InterfaceInfo};
use crate::{PrintError, UsbPrinter, WRITE_TIMEOUT};

/// The interfaces (every alternate setting) and endpoints of a configuration,
/// in the shape [`model::classify`] reads.
pub(crate) fn interfaces_of(cfg: &ConfigurationDescriptor<'_>) -> Vec<InterfaceInfo> {
    cfg.interface_alt_settings()
        .map(|i| InterfaceInfo {
            number: i.interface_number(),
            alt: i.alternate_setting(),
            class: i.class(),
            subclass: i.subclass(),
            protocol: i.protocol(),
            endpoints: i
                .endpoints()
                .map(|e| EndpointInfo {
                    address: e.address(),
                    bulk: e.transfer_type() == TransferType::Bulk,
                })
                .collect(),
        })
        .collect()
}

/// Whether `info` is the device a `usb:<where>` hint names: on Linux the sysfs
/// name (`1-2.3`), on macOS the location id in hex.
fn hint_matches(info: &DeviceInfo, place: &str) -> bool {
    #[cfg(target_os = "linux")]
    {
        info.sysfs_path()
            .file_name()
            .is_some_and(|n| n.to_string_lossy() == place)
    }
    #[cfg(not(target_os = "linux"))]
    {
        format!("{:x}", info.location_id()) == place
    }
}

fn nusb_err(e: &nusb::Error, path: &str) -> PrintError {
    match e.kind() {
        ErrorKind::Disconnected => PrintError::NotFound,
        ErrorKind::Busy => PrintError::Busy(path.to_string()),
        ErrorKind::PermissionDenied => PrintError::Permission(path.to_string()),
        _ => PrintError::Io(format!("{path}: {e}")),
    }
}

fn transfer_err(e: TransferError, path: &str) -> PrintError {
    match e {
        TransferError::Cancelled => PrintError::Timeout,
        TransferError::Disconnected => PrintError::NotFound,
        other => PrintError::Io(format!("{path}: {other}")),
    }
}

/// Write `bytes` to the USB printer, found again by its `usb:` hint. `detach`
/// takes the interface from a kernel driver first (Linux; macOS has no such
/// thing).
pub(crate) fn write(printer: &UsbPrinter, bytes: &[u8], detach: bool) -> Result<(), PrintError> {
    let hint = printer.id.hint.as_str();
    let place = hint
        .strip_prefix("usb:")
        .ok_or_else(|| PrintError::Io(format!("{hint}: not a USB location")))?;
    let (vid, pid) = (printer.id.vid, printer.id.pid);
    let info = nusb::list_devices()
        .wait()
        .map_err(|e| nusb_err(&e, hint))?
        .find(|d| {
            hint_matches(d, place)
                && vid.is_none_or(|v| v == d.vendor_id())
                && pid.is_none_or(|p| p == d.product_id())
        })
        .ok_or(PrintError::NotFound)?;
    let device = info.open().wait().map_err(|e| nusb_err(&e, hint))?;
    let route = {
        let cfg = device
            .active_configuration()
            .map_err(|e| PrintError::Io(format!("{hint}: {e}")))?;
        model::classify(info.vendor_id(), &interfaces_of(&cfg))
            .ok_or_else(|| PrintError::Io(format!("{hint}: no printer interface")))?
    };
    let interface = if detach {
        device.detach_and_claim_interface(route.interface).wait()
    } else {
        device.claim_interface(route.interface).wait()
    }
    .map_err(|e| nusb_err(&e, hint))?;
    if interface.get_alt_setting() != route.alt {
        interface
            .set_alt_setting(route.alt)
            .wait()
            .map_err(|e| nusb_err(&e, hint))?;
    }
    let mut ep = interface
        .endpoint::<Bulk, Out>(route.endpoint)
        .map_err(|e| nusb_err(&e, hint))?;
    model::write_chunked(bytes, |chunk| {
        let done = ep.transfer_blocking(Buffer::from(chunk), WRITE_TIMEOUT);
        done.status.map_err(|e| transfer_err(e, hint))?;
        Ok(done.actual_len)
    })
    // Dropping the endpoint and interface releases the device.
}
