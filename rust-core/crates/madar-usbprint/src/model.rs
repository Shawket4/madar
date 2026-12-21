//! The pure half of USB printing, the same on every platform and tested
//! without hardware: the saved id, which devices are printers, the chunked
//! write loop, re-finding a printer after a replug, and OS errors in plain
//! reasons. The platform modules only read the OS and call into this.
//!
//! The Android channel (`apps/madar/android/.../UsbPrinter.kt`) mirrors
//! [`PrinterId`]'s string form, [`classify`], [`is_serial_bridge`] and
//! [`refind`]; change them together.

use crate::{PrintError, MAX_CHUNK};

/// This build's platform word in a [`PrinterId`].
pub const PLATFORM: &str = if cfg!(target_os = "linux") {
    "linux"
} else if cfg!(target_os = "macos") {
    "macos"
} else if cfg!(windows) {
    "windows"
} else if cfg!(target_os = "android") {
    "android"
} else {
    "other"
};

/// How the printer is reached. See the crate docs.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Kind {
    /// USB printer class (7), bulk OUT.
    Printer,
    /// Vendor-specific interface (0xFF), bulk OUT.
    Vendor,
    /// A USB-serial bridge, written as a serial port at a baud rate.
    Serial,
    /// A Windows printer queue, printed RAW through the spooler.
    Queue,
}

impl Kind {
    /// The word in a [`PrinterId`] string and on the bridge.
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Printer => "printer",
            Kind::Vendor => "vendor",
            Kind::Serial => "serial",
            Kind::Queue => "queue",
        }
    }

    /// Parse [`Self::as_str`].
    pub fn parse(s: &str) -> Option<Kind> {
        match s {
            "printer" => Some(Kind::Printer),
            "vendor" => Some(Kind::Vendor),
            "serial" => Some(Kind::Serial),
            "queue" => Some(Kind::Queue),
            _ => None,
        }
    }

    /// Kinds that can be the same physical printer seen another way: on Linux
    /// a class-7 head shows through `usblp` or, without it, straight over USB.
    fn family(self) -> u8 {
        match self {
            Kind::Printer | Kind::Vendor => 0,
            Kind::Serial => 1,
            Kind::Queue => 2,
        }
    }
}

/// A saved printer: what the device config keeps, as one string
/// ([`Self::encode`]). `hint` is the OS path or port it was on (`/dev/usb/lp0`,
/// `COM3`, a usbprint interface path, a queue name, a bus location); only a
/// hint, because a replug can change it. For [`Kind::Queue`] it is the queue
/// name and the whole identity.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PrinterId {
    pub platform: String,
    pub kind: Kind,
    pub vid: Option<u16>,
    pub pid: Option<u16>,
    pub serial: Option<String>,
    pub hint: String,
}

/// The string form's version tag.
const ID_TAG: &str = "usb1";

impl PrinterId {
    /// `usb1;<platform>;<kind>;<vid>;<pid>;<serial>;<hint>`. vid/pid are four
    /// lowercase hex digits or empty; `%` and `;` in serial and hint are
    /// percent-escaped. Kotlin writes the same form.
    pub fn encode(&self) -> String {
        let hex = |v: Option<u16>| v.map(|v| format!("{v:04x}")).unwrap_or_default();
        format!(
            "{ID_TAG};{};{};{};{};{};{}",
            escape(&self.platform),
            self.kind.as_str(),
            hex(self.vid),
            hex(self.pid),
            escape(self.serial.as_deref().unwrap_or("")),
            escape(&self.hint),
        )
    }

    /// Parse [`Self::encode`]; `None` for anything else.
    pub fn decode(s: &str) -> Option<PrinterId> {
        let parts: Vec<&str> = s.split(';').collect();
        if parts.len() != 7 || parts[0] != ID_TAG {
            return None;
        }
        let hex = |p: &str| -> Option<Option<u16>> {
            if p.is_empty() {
                Some(None)
            } else {
                u16::from_str_radix(p, 16).ok().map(Some)
            }
        };
        let serial = unescape(parts[5]);
        Some(PrinterId {
            platform: unescape(parts[1]),
            kind: Kind::parse(parts[2])?,
            vid: hex(parts[3])?,
            pid: hex(parts[4])?,
            serial: (!serial.is_empty()).then_some(serial),
            hint: unescape(parts[6]),
        })
    }
}

fn escape(s: &str) -> String {
    s.replace('%', "%25").replace(';', "%3B")
}

fn unescape(s: &str) -> String {
    s.replace("%3B", ";").replace("%25", "%")
}

/// One printer on a USB cable now: how to find it again, what Settings
/// calls it, and whether this user may write to it yet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UsbPrinter {
    pub id: PrinterId,
    pub name: String,
    /// The OS will refuse a write now (Linux: the node is not writable by
    /// this user, so Settings shows the `lp` / `dialout` fix before a test
    /// print fails). `false` when unknown.
    pub needs_permission: bool,
}

/// One endpoint of an interface, as the descriptors give it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct EndpointInfo {
    /// bEndpointAddress: bit 7 set = IN, clear = OUT.
    pub address: u8,
    /// Transfer type is bulk.
    pub bulk: bool,
}

impl EndpointInfo {
    fn is_bulk_out(&self) -> bool {
        self.bulk && self.address & 0x80 == 0
    }
}

/// One interface (alternate setting) of the active configuration.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterfaceInfo {
    pub number: u8,
    pub alt: u8,
    pub class: u8,
    pub subclass: u8,
    pub protocol: u8,
    pub endpoints: Vec<EndpointInfo>,
}

/// Where to write on a device [`classify`] took: the kind, the interface
/// (and alternate setting) to claim, and its bulk OUT endpoint address.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Route {
    pub kind: Kind,
    pub interface: u8,
    pub alt: u8,
    pub endpoint: u8,
}

/// USB class codes.
const CLASS_PRINTER: u8 = 0x07;
const CLASS_VENDOR: u8 = 0xFF;

/// Interface classes that mark a device as something other than a printer
/// (audio, CDC, HID, image/MTP, mass storage, hub, CDC data, smart card,
/// video, wireless). A vendor-specific interface on such a device is its
/// own business, not a print pipe.
const NOT_PRINTER_CLASSES: [u8; 10] = [0x01, 0x02, 0x03, 0x06, 0x08, 0x09, 0x0A, 0x0B, 0x0E, 0xE0];

/// Vendors whose vendor-specific interfaces are phones and tablets (ADB,
/// iAP), never receipt printers: Apple, Google.
const NOT_PRINTER_VENDORS: [u16; 2] = [0x05ac, 0x18d1];

/// Whether `vid` makes USB-serial bridge chips: WCH (CH340/CH341/CH9102),
/// Silicon Labs (CP210x), FTDI, Prolific (PL2303). A printer on one of these
/// is written as a serial port, never over raw bulk.
pub fn is_serial_bridge(vid: u16) -> bool {
    serial_chip(vid).is_some()
}

/// The bridge chip family for a serial-bridge vendor id, for the name
/// Settings shows.
pub fn serial_chip(vid: u16) -> Option<&'static str> {
    match vid {
        0x1a86 => Some("CH340"),
        0x10c4 => Some("CP210x"),
        0x0403 => Some("FTDI"),
        0x067b => Some("PL2303"),
        _ => None,
    }
}

/// Whether a device is a printer this crate writes over raw USB, and where.
/// A printer-class (7) interface with a bulk OUT endpoint wins; otherwise a
/// vendor-specific (0xFF) one, unless the device is a phone or another kind of
/// device ([`NOT_PRINTER_CLASSES`], ADB/fastboot). Serial bridges are `None`:
/// they are reached as a serial port. Within a kind, the lowest interface
/// number and then the lowest alternate setting win.
pub fn classify(vid: u16, interfaces: &[InterfaceInfo]) -> Option<Route> {
    if is_serial_bridge(vid) {
        return None;
    }
    let pick = |class: u8| -> Option<Route> {
        let mut best: Option<Route> = None;
        for i in interfaces.iter().filter(|i| i.class == class) {
            let Some(ep) = i.endpoints.iter().find(|e| e.is_bulk_out()) else {
                continue;
            };
            let better = match best {
                None => true,
                Some(b) => (i.number, i.alt) < (b.interface, b.alt),
            };
            if better {
                best = Some(Route {
                    kind: if class == CLASS_PRINTER { Kind::Printer } else { Kind::Vendor },
                    interface: i.number,
                    alt: i.alt,
                    endpoint: ep.address,
                });
            }
        }
        best
    };
    if let Some(r) = pick(CLASS_PRINTER) {
        return Some(r);
    }
    if NOT_PRINTER_VENDORS.contains(&vid) {
        return None;
    }
    let other_kind = interfaces.iter().any(|i| {
        NOT_PRINTER_CLASSES.contains(&i.class)
            // ADB (0x42/0x01) and fastboot (0x42/0x03) are vendor-class too.
            || (i.class == CLASS_VENDOR && i.subclass == 0x42)
    });
    if other_kind {
        return None;
    }
    pick(CLASS_VENDOR)
}

/// What Settings calls a printer: "Manufacturer Product" from the USB
/// strings (just the product when it already names the maker), else the ids.
pub fn display_name(
    manufacturer: Option<&str>,
    product: Option<&str>,
    vid: Option<u16>,
    pid: Option<u16>,
) -> String {
    let clean = |s: Option<&str>| {
        s.map(|s| s.trim_matches(|c: char| c.is_whitespace() || c == '\0').to_string())
            .filter(|s| !s.is_empty())
    };
    match (clean(manufacturer), clean(product)) {
        (Some(m), Some(p)) if p.to_lowercase().contains(&m.to_lowercase()) => p,
        (Some(m), Some(p)) => format!("{m} {p}"),
        (None, Some(p)) => p,
        (Some(m), None) => format!("{m} USB printer"),
        (None, None) => match (vid, pid) {
            (Some(v), Some(p)) => format!("USB printer {v:04x}:{p:04x}"),
            _ => "USB printer".to_string(),
        },
    }
}

/// Write all of `bytes` through `write`, at most [`MAX_CHUNK`] at a time.
/// `write` returns how many bytes it took (a file may take part of a chunk;
/// the rest is offered again). Taking nothing is a [`PrintError::ShortWrite`];
/// any error stops the send.
pub fn write_chunked(
    bytes: &[u8],
    mut write: impl FnMut(&[u8]) -> Result<usize, PrintError>,
) -> Result<(), PrintError> {
    let total = bytes.len();
    let mut written = 0usize;
    for chunk in bytes.chunks(MAX_CHUNK) {
        let mut rest = chunk;
        while !rest.is_empty() {
            let n = write(rest)?;
            if n == 0 || n > rest.len() {
                return Err(PrintError::ShortWrite { written, total });
            }
            written += n;
            rest = &rest[n..];
        }
    }
    Ok(())
}

/// Find the saved printer among the ones on the cables now.
/// 1. A queue is its name ([`PrinterId::hint`]), nothing else.
/// 2. The exact id (same path too).
/// 3. Same vendor + product id and kind family: the one with the saved serial
///    number; else the one on the saved path; else the first (a swapped unit of
///    the same model still prints).
/// 4. No vendor/product id saved: the same kind family on the saved path.
pub fn refind<'a>(saved: &PrinterId, now: &'a [UsbPrinter]) -> Option<&'a UsbPrinter> {
    if saved.kind == Kind::Queue {
        return now
            .iter()
            .find(|p| p.id.kind == Kind::Queue && p.id.hint == saved.hint);
    }
    if let Some(p) = now.iter().find(|p| p.id == *saved) {
        return Some(p);
    }
    let family = saved.kind.family();
    let same_family = || now.iter().filter(move |p| p.id.kind.family() == family);
    match (saved.vid, saved.pid) {
        (Some(vid), Some(pid)) => {
            let same: Vec<&UsbPrinter> = same_family()
                .filter(|p| p.id.vid == Some(vid) && p.id.pid == Some(pid))
                .collect();
            if let Some(serial) = saved.serial.as_deref() {
                if let Some(p) = same.iter().find(|p| p.id.serial.as_deref() == Some(serial)) {
                    return Some(p);
                }
            }
            same.iter()
                .find(|p| p.id.hint == saved.hint)
                .or_else(|| same.first())
                .copied()
        }
        _ => same_family().find(|p| p.id.hint == saved.hint),
    }
}

/// An OS error opening or writing `path`, as a [`PrintError`].
pub fn from_io(err: &std::io::Error, path: &str) -> PrintError {
    use std::io::ErrorKind;
    if let Some(code) = err.raw_os_error() {
        if let Some(e) = from_os_code(code, path) {
            return e;
        }
    }
    match err.kind() {
        ErrorKind::PermissionDenied => PrintError::Permission(path.to_string()),
        ErrorKind::NotFound => PrintError::NotFound,
        ErrorKind::ResourceBusy => PrintError::Busy(path.to_string()),
        ErrorKind::TimedOut | ErrorKind::WouldBlock => PrintError::Timeout,
        _ => PrintError::Io(format!("{path}: {err}")),
    }
}

/// The OS error numbers [`from_io`] knows before falling back to the kind.
#[cfg(unix)]
fn from_os_code(code: i32, path: &str) -> Option<PrintError> {
    // ENOENT, ENXIO, ENODEV: the device node or the device is gone.
    // EACCES, EPERM: the user may not open it.
    // EBUSY: another driver or program holds it.
    // ETIMEDOUT (110 Linux, 60 macOS), EAGAIN (11 Linux, 35 macOS).
    let (timedout, again) = if cfg!(target_os = "macos") { (60, 35) } else { (110, 11) };
    Some(match code {
        2 | 6 | 19 => PrintError::NotFound,
        1 | 13 => PrintError::Permission(path.to_string()),
        16 => PrintError::Busy(path.to_string()),
        c if c == timedout || c == again => PrintError::Timeout,
        _ => return None,
    })
}

/// The Win32 error codes [`from_io`] knows before falling back to the kind.
#[cfg(windows)]
fn from_os_code(code: i32, path: &str) -> Option<PrintError> {
    Some(match code {
        // FILE_NOT_FOUND, PATH_NOT_FOUND, BAD_UNIT, DEV_NOT_EXIST,
        // DEVICE_NOT_CONNECTED, NO_SUCH_DEVICE: unplugged.
        2 | 3 | 20 | 55 | 1167 | 433 => PrintError::NotFound,
        // ACCESS_DENIED on a device path is another handle holding it (a COM
        // port is exclusive), SHARING_VIOLATION, BUSY: busy.
        5 | 32 | 170 => PrintError::Busy(path.to_string()),
        // SEM_TIMEOUT, WAIT_TIMEOUT, OPERATION_ABORTED (our cancel on timeout).
        121 | 258 | 995 => PrintError::Timeout,
        _ => return None,
    })
}

#[cfg(not(any(unix, windows)))]
fn from_os_code(_code: i32, _path: &str) -> Option<PrintError> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(kind: Kind, vid: Option<u16>, pid: Option<u16>, serial: Option<&str>, hint: &str) -> PrinterId {
        PrinterId {
            platform: "linux".into(),
            kind,
            vid,
            pid,
            serial: serial.map(str::to_string),
            hint: hint.into(),
        }
    }

    fn printer(id: PrinterId) -> UsbPrinter {
        UsbPrinter { name: "p".into(), id, needs_permission: false }
    }

    fn bulk_out(address: u8) -> EndpointInfo {
        EndpointInfo { address, bulk: true }
    }

    fn bulk_in(address: u8) -> EndpointInfo {
        EndpointInfo { address: address | 0x80, bulk: true }
    }

    fn iface(number: u8, class: u8, endpoints: Vec<EndpointInfo>) -> InterfaceInfo {
        InterfaceInfo { number, alt: 0, class, subclass: 0, protocol: 0, endpoints }
    }

    #[test]
    fn id_round_trips_with_escapes() {
        let original = id(Kind::Printer, Some(0x0fe6), Some(0x811e), Some("A;B%C"), "/dev/usb/lp0");
        let s = original.encode();
        assert_eq!(s, "usb1;linux;printer;0fe6;811e;A%3BB%25C;/dev/usb/lp0");
        assert_eq!(PrinterId::decode(&s), Some(original));
    }

    #[test]
    fn id_without_usb_ids_round_trips() {
        let original = id(Kind::Queue, None, None, None, "XP-80T (copy 1)");
        assert_eq!(PrinterId::decode(&original.encode()), Some(original));
    }

    #[test]
    fn id_rejects_other_strings() {
        for bad in ["", "usb1;linux", "usb2;linux;printer;;;;x", "usb1;linux;laser;;;;x", "usb1;linux;printer;zz;;;x"] {
            assert_eq!(PrinterId::decode(bad), None, "{bad}");
        }
    }

    #[test]
    fn printer_class_with_bulk_out_is_a_printer() {
        let r = classify(0x0fe6, &[iface(0, 7, vec![bulk_out(0x02), bulk_in(0x01)])]).unwrap();
        assert_eq!(r, Route { kind: Kind::Printer, interface: 0, alt: 0, endpoint: 0x02 });
    }

    #[test]
    fn printer_class_without_bulk_out_is_not() {
        assert_eq!(classify(0x0fe6, &[iface(0, 7, vec![bulk_in(0x01)])]), None);
    }

    #[test]
    fn printer_class_beats_vendor_interface() {
        let r = classify(
            0x0483,
            &[iface(0, 0xFF, vec![bulk_out(0x01)]), iface(1, 7, vec![bulk_out(0x03)])],
        )
        .unwrap();
        assert_eq!((r.kind, r.interface, r.endpoint), (Kind::Printer, 1, 0x03));
    }

    #[test]
    fn lowest_alt_setting_wins() {
        let mut alt1 = iface(0, 7, vec![bulk_out(0x04)]);
        alt1.alt = 1;
        let r = classify(0x04b8, &[alt1, iface(0, 7, vec![bulk_out(0x02)])]).unwrap();
        assert_eq!((r.alt, r.endpoint), (0, 0x02));
    }

    #[test]
    fn vendor_interface_with_bulk_out_is_a_vendor_printer() {
        let r = classify(0x0416, &[iface(0, 0xFF, vec![bulk_in(0x01), bulk_out(0x01)])]).unwrap();
        assert_eq!(r, Route { kind: Kind::Vendor, interface: 0, alt: 0, endpoint: 0x01 });
    }

    #[test]
    fn interrupt_out_is_not_a_print_pipe() {
        let ep = EndpointInfo { address: 0x01, bulk: false };
        assert_eq!(classify(0x0416, &[iface(0, 0xFF, vec![ep])]), None);
    }

    #[test]
    fn serial_bridges_are_never_raw_bulk() {
        for vid in [0x1a86, 0x10c4, 0x0403, 0x067b] {
            assert!(is_serial_bridge(vid));
            assert_eq!(classify(vid, &[iface(0, 0xFF, vec![bulk_out(0x02)])]), None, "{vid:04x}");
            assert_eq!(classify(vid, &[iface(0, 7, vec![bulk_out(0x02)])]), None, "{vid:04x}");
        }
        assert!(!is_serial_bridge(0x0fe6));
        assert_eq!(serial_chip(0x1a86), Some("CH340"));
    }

    #[test]
    fn phones_and_other_devices_are_not_vendor_printers() {
        // ADB on any vendor.
        let mut adb = iface(1, 0xFF, vec![bulk_out(0x01)]);
        adb.subclass = 0x42;
        adb.protocol = 0x01;
        assert_eq!(classify(0x2a70, &[adb]), None);
        // Apple / Google vendor interfaces.
        assert_eq!(classify(0x05ac, &[iface(0, 0xFF, vec![bulk_out(0x01)])]), None);
        assert_eq!(classify(0x18d1, &[iface(0, 0xFF, vec![bulk_out(0x01)])]), None);
        // A webcam / HID composite with a vendor pipe.
        assert_eq!(
            classify(0x046d, &[iface(0, 0x0E, vec![]), iface(1, 0xFF, vec![bulk_out(0x01)])]),
            None
        );
        assert_eq!(classify(0x1234, &[iface(0, 3, vec![]), iface(1, 0xFF, vec![bulk_out(0x01)])]), None);
    }

    #[test]
    fn names_from_strings_then_ids() {
        assert_eq!(display_name(Some("Xprinter"), Some("XP-80T"), None, None), "Xprinter XP-80T");
        assert_eq!(display_name(Some("EPSON"), Some("EPSON TM-T20II"), None, None), "EPSON TM-T20II");
        assert_eq!(display_name(None, Some(" Printer\0"), None, None), "Printer");
        assert_eq!(display_name(Some("Rongta"), None, None, None), "Rongta USB printer");
        assert_eq!(display_name(None, None, Some(0x0fe6), Some(0x811e)), "USB printer 0fe6:811e");
        assert_eq!(display_name(Some("  "), None, None, None), "USB printer");
    }

    #[test]
    fn chunks_are_at_most_16k_and_carry_every_byte() {
        let bytes: Vec<u8> = (0..(MAX_CHUNK * 2 + 123)).map(|i| (i % 251) as u8).collect();
        let mut sizes = vec![];
        let mut got = vec![];
        write_chunked(&bytes, |c| {
            sizes.push(c.len());
            got.extend_from_slice(c);
            Ok(c.len())
        })
        .unwrap();
        assert_eq!(sizes, vec![MAX_CHUNK, MAX_CHUNK, 123]);
        assert_eq!(got, bytes);
    }

    #[test]
    fn partial_writes_are_finished() {
        let bytes = vec![7u8; 1000];
        let mut got = vec![];
        write_chunked(&bytes, |c| {
            let n = c.len().min(300);
            got.extend_from_slice(&c[..n]);
            Ok(n)
        })
        .unwrap();
        assert_eq!(got, bytes);
    }

    #[test]
    fn a_write_that_takes_nothing_is_a_short_write() {
        let bytes = vec![1u8; MAX_CHUNK + 10];
        let mut calls = 0;
        let err = write_chunked(&bytes, |c| {
            calls += 1;
            Ok(if calls == 1 { c.len() } else { 0 })
        })
        .unwrap_err();
        assert_eq!(err, PrintError::ShortWrite { written: MAX_CHUNK, total: MAX_CHUNK + 10 });
    }

    #[test]
    fn a_write_error_stops_the_send() {
        let err = write_chunked(&[1, 2, 3], |_| Err(PrintError::Timeout)).unwrap_err();
        assert_eq!(err, PrintError::Timeout);
    }

    #[test]
    fn refind_exact() {
        let saved = id(Kind::Printer, Some(1), Some(2), Some("S1"), "/dev/usb/lp0");
        let now = [printer(saved.clone())];
        assert_eq!(refind(&saved, &now).unwrap().id, saved);
    }

    #[test]
    fn refind_after_replug_on_another_path_by_serial() {
        let saved = id(Kind::Printer, Some(1), Some(2), Some("S1"), "/dev/usb/lp0");
        let now = [
            printer(id(Kind::Printer, Some(1), Some(2), Some("S2"), "/dev/usb/lp0")),
            printer(id(Kind::Printer, Some(1), Some(2), Some("S1"), "/dev/usb/lp1")),
        ];
        assert_eq!(refind(&saved, &now).unwrap().id.hint, "/dev/usb/lp1");
    }

    #[test]
    fn refind_without_serial_prefers_the_saved_path_then_the_first() {
        let saved = id(Kind::Serial, Some(0x1a86), Some(0x7523), None, "/dev/ttyUSB1");
        let a = printer(id(Kind::Serial, Some(0x1a86), Some(0x7523), None, "/dev/ttyUSB0"));
        let b = printer(id(Kind::Serial, Some(0x1a86), Some(0x7523), None, "/dev/ttyUSB1"));
        assert_eq!(refind(&saved, &[a.clone(), b]).unwrap().id.hint, "/dev/ttyUSB1");
        // Replugged into another port: the only one of that model.
        assert_eq!(refind(&saved, &[a]).unwrap().id.hint, "/dev/ttyUSB0");
    }

    #[test]
    fn refind_crosses_usblp_and_direct_usb() {
        // Saved through usblp; usblp later absent, so the same head shows direct.
        let saved = id(Kind::Printer, Some(0x0fe6), Some(0x811e), None, "/dev/usb/lp0");
        let now = [printer(id(Kind::Vendor, Some(0x0fe6), Some(0x811e), None, "usb:1-2"))];
        assert_eq!(refind(&saved, &now).unwrap().id.hint, "usb:1-2");
    }

    #[test]
    fn refind_never_crosses_serial_and_raw() {
        let saved = id(Kind::Serial, Some(0x0fe6), Some(0x811e), None, "/dev/ttyUSB0");
        let now = [printer(id(Kind::Printer, Some(0x0fe6), Some(0x811e), None, "/dev/usb/lp0"))];
        assert_eq!(refind(&saved, &now), None);
    }

    #[test]
    fn refind_unplugged_is_none() {
        let saved = id(Kind::Printer, Some(1), Some(2), None, "/dev/usb/lp0");
        let now = [printer(id(Kind::Printer, Some(1), Some(3), None, "/dev/usb/lp0"))];
        assert_eq!(refind(&saved, &now), None);
        assert_eq!(refind(&saved, &[]), None);
    }

    #[test]
    fn refind_queue_by_name_only() {
        let saved = id(Kind::Queue, None, None, None, "XP-80T");
        let now = [
            printer(id(Kind::Queue, None, None, None, "Microsoft Print to PDF")),
            printer(id(Kind::Queue, None, None, None, "XP-80T")),
        ];
        assert_eq!(refind(&saved, &now).unwrap().id.hint, "XP-80T");
        assert_eq!(refind(&saved, &now[..1]), None);
    }

    #[test]
    fn refind_without_ids_by_path() {
        let saved = id(Kind::Serial, None, None, None, "/dev/cu.usbserial-110");
        let now = [printer(id(Kind::Serial, None, None, None, "/dev/cu.usbserial-110"))];
        assert!(refind(&saved, &now).is_some());
        let moved = [printer(id(Kind::Serial, None, None, None, "/dev/cu.usbserial-120"))];
        assert_eq!(refind(&saved, &moved), None);
    }

    #[test]
    fn io_errors_read_as_plain_reasons() {
        use std::io::{Error, ErrorKind};
        let p = "/dev/usb/lp0";
        assert_eq!(from_io(&Error::from(ErrorKind::PermissionDenied), p), PrintError::Permission(p.into()));
        assert_eq!(from_io(&Error::from(ErrorKind::NotFound), p), PrintError::NotFound);
        assert_eq!(from_io(&Error::from(ErrorKind::TimedOut), p), PrintError::Timeout);
        assert_eq!(from_io(&Error::from(ErrorKind::ResourceBusy), p), PrintError::Busy(p.into()));
        assert!(matches!(from_io(&Error::other("boom"), p), PrintError::Io(_)));
    }

    #[cfg(unix)]
    #[test]
    fn unix_os_codes() {
        use std::io::Error;
        let p = "/dev/ttyUSB0";
        assert_eq!(from_io(&Error::from_raw_os_error(13), p), PrintError::Permission(p.into()));
        assert_eq!(from_io(&Error::from_raw_os_error(19), p), PrintError::NotFound);
        assert_eq!(from_io(&Error::from_raw_os_error(16), p), PrintError::Busy(p.into()));
    }

    #[test]
    fn reasons_are_the_bridge_words() {
        assert_eq!(PrintError::NotFound.reason(), "unplugged");
        assert_eq!(PrintError::Permission("x".into()).reason(), "permission");
        assert_eq!(PrintError::Busy("x".into()).reason(), "busy");
        assert_eq!(PrintError::Timeout.reason(), "timeout");
        assert_eq!(PrintError::Unsupported.reason(), "unsupported");
        assert_eq!(PrintError::ShortWrite { written: 1, total: 2 }.reason(), "io");
        assert_eq!(PrintError::BadId.reason(), "io");
    }
}
