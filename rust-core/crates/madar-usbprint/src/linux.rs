//! USB printers on Linux. `list` merges three sources, none of which needs a
//! permission to read:
//! 1. `usblp` nodes (`/dev/usb/lpN`), found through `/sys/class/usbmisc`;
//! 2. USB-serial ports (`/dev/ttyUSB*`, `/dev/ttyACM*`) through `/sys/class/tty`;
//! 3. printers with no `usblp` node (module missing or blacklisted, or a
//!    vendor-class head), read from each device's raw `descriptors` file in
//!    `/sys/bus/usb/devices` and written straight over USB through nusb.
//!
//! Only the write needs a permission (`lp` / `dialout` group, or a udev rule
//! for the direct case); `needs_permission` says so before a test print fails.

use std::collections::HashSet;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use crate::model::{self, from_io, EndpointInfo, InterfaceInfo, Kind, PrinterId, UsbPrinter};
use crate::{serial_unix, usbdev, PrintError};

/// Every USB printer on this machine now (any order; lib.rs sorts and dedups).
pub(crate) fn list() -> Vec<UsbPrinter> {
    list_in(Path::new("/sys"), Path::new("/dev"))
}

/// Write `bytes` to `printer` (already re-found), in chunks with a timeout.
/// `baud` is for a serial printer.
pub(crate) fn write(printer: &UsbPrinter, bytes: &[u8], baud: u32) -> Result<(), PrintError> {
    let hint = printer.id.hint.as_str();
    match printer.id.kind {
        Kind::Serial => serial_unix::write(hint, bytes, baud),
        Kind::Printer | Kind::Vendor if hint.starts_with("usb:") => {
            usbdev::write(printer, bytes, true)
        }
        // A usblp node (`/dev/usb/lpN`; any other path is just a file).
        Kind::Printer | Kind::Vendor => write_node(hint, bytes),
        Kind::Queue => Err(PrintError::Unsupported),
    }
}

/// Write to a `usblp` node (or any file): non-blocking, polled, so a printer
/// that stops taking data is a [`PrintError::Timeout`] and not a hang.
fn write_node(path: &str, bytes: &[u8]) -> Result<(), PrintError> {
    let file = OpenOptions::new()
        .write(true)
        .custom_flags(libc::O_NONBLOCK)
        .open(path)
        .map_err(|e| from_io(&e, path))?;
    serial_unix::write_all_poll(file.as_raw_fd(), path, bytes)
}

fn writable(path: &Path) -> bool {
    match CString::new(path.as_os_str().as_bytes()) {
        // SAFETY: `c` is a valid NUL-terminated path.
        Ok(c) => unsafe { libc::access(c.as_ptr(), libc::W_OK) == 0 },
        Err(_) => false,
    }
}

fn read_attr(dir: &Path, name: &str) -> Option<String> {
    let s = fs::read_to_string(dir.join(name)).ok()?;
    let s = s.trim();
    (!s.is_empty()).then(|| s.to_string())
}

fn hex16(s: Option<String>) -> Option<u16> {
    u16::from_str_radix(s?.trim(), 16).ok()
}

/// The USB device directory at or above `dir` (the first with `idVendor`).
fn usb_device_dir(dir: &Path) -> Option<PathBuf> {
    let mut cur = fs::canonicalize(dir).ok()?;
    loop {
        if cur.join("idVendor").is_file() {
            return Some(cur);
        }
        if !cur.pop() || cur.as_os_str().is_empty() || cur == Path::new("/") {
            return None;
        }
    }
}

/// What a sysfs USB device directory says about itself.
struct UsbDev {
    dir: PathBuf,
    vid: u16,
    pid: u16,
    serial: Option<String>,
    manufacturer: Option<String>,
    product: Option<String>,
    bus: Option<u32>,
    num: Option<u32>,
}

impl UsbDev {
    fn read(dir: &Path) -> Option<UsbDev> {
        let vid = hex16(read_attr(dir, "idVendor"))?;
        let pid = hex16(read_attr(dir, "idProduct"))?;
        let num = |n: &str| read_attr(dir, n).and_then(|s| s.parse().ok());
        Some(UsbDev {
            dir: dir.to_path_buf(),
            vid,
            pid,
            serial: read_attr(dir, "serial"),
            manufacturer: read_attr(dir, "manufacturer"),
            product: read_attr(dir, "product"),
            bus: num("busnum"),
            num: num("devnum"),
        })
    }

    fn name(&self) -> String {
        model::display_name(
            self.manufacturer.as_deref(),
            self.product.as_deref(),
            Some(self.vid),
            Some(self.pid),
        )
    }

    fn key(&self) -> Option<(u32, u32)> {
        Some((self.bus?, self.num?))
    }
}

fn sorted_entries(dir: &Path) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = fs::read_dir(dir)
        .map(|rd| rd.filter_map(|e| e.ok().map(|e| e.path())).collect())
        .unwrap_or_default();
    v.sort();
    v
}

fn file_name(p: &Path) -> String {
    p.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// [`list`] over a sysfs root and a `/dev` root (both swapped in tests).
fn list_in(sys: &Path, dev: &Path) -> Vec<UsbPrinter> {
    let mut out = Vec::new();
    let mut seen: HashSet<(u32, u32)> = HashSet::new();

    // 1. usblp nodes.
    for p in sorted_entries(&sys.join("class/usbmisc")) {
        let name = file_name(&p);
        if !name.starts_with("lp") {
            continue;
        }
        let Some(d) = usb_device_dir(&p.join("device")).and_then(|d| UsbDev::read(&d)) else {
            continue;
        };
        if let Some(k) = d.key() {
            seen.insert(k);
        }
        let node = dev.join("usb").join(&name);
        out.push(UsbPrinter {
            id: PrinterId {
                platform: model::PLATFORM.to_string(),
                kind: Kind::Printer,
                vid: Some(d.vid),
                pid: Some(d.pid),
                serial: d.serial.clone(),
                hint: node.to_string_lossy().into_owned(),
            },
            name: d.name(),
            needs_permission: !writable(&node),
        });
    }

    // 2. USB-serial ports.
    for p in sorted_entries(&sys.join("class/tty")) {
        let name = file_name(&p);
        if !(name.starts_with("ttyUSB") || name.starts_with("ttyACM")) {
            continue;
        }
        let d = usb_device_dir(&p.join("device")).and_then(|d| UsbDev::read(&d));
        if let Some(k) = d.as_ref().and_then(UsbDev::key) {
            seen.insert(k);
        }
        let node = dev.join(&name);
        let has_strings = d
            .as_ref()
            .is_some_and(|d| d.manufacturer.is_some() || d.product.is_some());
        let base = match &d {
            Some(d) if has_strings => d.name(),
            _ => "USB serial".to_string(),
        };
        let chip = d.as_ref().and_then(|d| model::serial_chip(d.vid));
        let label = match chip {
            Some(c) => format!("{base} ({c}, {name})"),
            None => format!("{base} ({name})"),
        };
        out.push(UsbPrinter {
            id: PrinterId {
                platform: model::PLATFORM.to_string(),
                kind: Kind::Serial,
                vid: d.as_ref().map(|d| d.vid),
                pid: d.as_ref().map(|d| d.pid),
                serial: d.as_ref().and_then(|d| d.serial.clone()),
                hint: node.to_string_lossy().into_owned(),
            },
            name: label,
            needs_permission: !writable(&node),
        });
    }

    // 3. Direct USB: printers no usblp node covers.
    for p in sorted_entries(&sys.join("bus/usb/devices")) {
        let Some(d) = UsbDev::read(&p) else { continue };
        if model::is_serial_bridge(d.vid) {
            continue;
        }
        if d.key().is_some_and(|k| seen.contains(&k)) {
            continue;
        }
        let Ok(raw) = fs::read(p.join("descriptors")) else {
            continue;
        };
        let Some(route) = model::classify(d.vid, &parse_descriptors(&raw)) else {
            continue;
        };
        let needs_permission = match d.key() {
            Some((b, n)) => !writable(&dev.join(format!("bus/usb/{b:03}/{n:03}"))),
            None => true,
        };
        out.push(UsbPrinter {
            id: PrinterId {
                platform: model::PLATFORM.to_string(),
                kind: route.kind,
                vid: Some(d.vid),
                pid: Some(d.pid),
                serial: d.serial.clone(),
                hint: format!("usb:{}", file_name(&d.dir)),
            },
            name: d.name(),
            needs_permission,
        });
    }
    out
}

/// The interfaces and endpoints in a sysfs `descriptors` file: the 18-byte
/// device descriptor, then the first configuration's descriptors. Walks the
/// length-prefixed list and never panics on junk: a bad length ends the walk.
pub(crate) fn parse_descriptors(buf: &[u8]) -> Vec<InterfaceInfo> {
    let mut out: Vec<InterfaceInfo> = Vec::new();
    let mut configs = 0;
    let mut i = 0usize;
    while i + 2 <= buf.len() {
        let len = buf[i] as usize;
        if len < 2 || i + len > buf.len() {
            break;
        }
        let d = &buf[i..i + len];
        match d[1] {
            // Only the first configuration: a second one repeats interfaces.
            2 => {
                configs += 1;
                if configs > 1 {
                    break;
                }
            }
            4 if len >= 9 => out.push(InterfaceInfo {
                number: d[2],
                alt: d[3],
                class: d[5],
                subclass: d[6],
                protocol: d[7],
                endpoints: Vec::new(),
            }),
            5 if len >= 7 => {
                if let Some(last) = out.last_mut() {
                    last.endpoints.push(EndpointInfo {
                        address: d[2],
                        bulk: d[3] & 3 == 2,
                    });
                }
            }
            _ => {}
        }
        i += len;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::os::unix::fs::{symlink, PermissionsExt};
    use std::sync::atomic::{AtomicU32, Ordering};

    static N: AtomicU32 = AtomicU32::new(0);

    struct Tmp(PathBuf);
    impl Tmp {
        fn new() -> Tmp {
            let p = std::env::temp_dir().join(format!(
                "madar-usbprint-{}-{}",
                std::process::id(),
                N.fetch_add(1, Ordering::SeqCst)
            ));
            let _ = fs::remove_dir_all(&p);
            fs::create_dir_all(&p).unwrap();
            Tmp(p)
        }
    }
    impl Drop for Tmp {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    /// device desc + config + interface class `class` with bulk OUT 0x01 and
    /// bulk IN 0x82.
    fn descriptors(class: u8) -> Vec<u8> {
        let mut v = vec![
            18, 1, 0x00, 0x02, 0, 0, 0, 64, 0x25, 0x04, 0x11, 0x01, 0, 1, 1, 2, 3, 1,
        ];
        v.extend([9, 2, 32, 0, 1, 1, 0, 0x80, 50]);
        v.extend([9, 4, 0, 0, 2, class, 1, 2, 0]);
        v.extend([7, 5, 0x01, 0x02, 0x40, 0, 0]);
        v.extend([7, 5, 0x82, 0x02, 0x40, 0, 0]);
        v
    }

    #[test]
    fn parses_a_printer_class_descriptor() {
        let ifs = parse_descriptors(&descriptors(7));
        assert_eq!(ifs.len(), 1);
        assert_eq!((ifs[0].number, ifs[0].alt, ifs[0].class), (0, 0, 7));
        assert_eq!(
            ifs[0].endpoints,
            vec![
                EndpointInfo {
                    address: 0x01,
                    bulk: true
                },
                EndpointInfo {
                    address: 0x82,
                    bulk: true
                }
            ]
        );
        let r = model::classify(0x04b8, &ifs).unwrap();
        assert_eq!((r.kind, r.interface, r.endpoint), (Kind::Printer, 0, 0x01));
    }

    #[test]
    fn parses_a_vendor_descriptor() {
        let r = model::classify(0x1234, &parse_descriptors(&descriptors(0xFF))).unwrap();
        assert_eq!(r.kind, Kind::Vendor);
    }

    #[test]
    fn junk_does_not_panic() {
        assert!(parse_descriptors(&[]).is_empty());
        assert!(parse_descriptors(&[0]).is_empty());
        assert!(parse_descriptors(&[1, 4, 9]).is_empty());
        let full = descriptors(7);
        for cut in 0..full.len() {
            let _ = parse_descriptors(&full[..cut]);
        }
        let _ = parse_descriptors(&[9, 4, 0, 0, 2, 7, 1, 2, 0, 200, 5, 1, 1]);
        let junk: Vec<u8> = (0..=255u8).cycle().take(2000).collect();
        let _ = parse_descriptors(&junk);
    }

    fn usb_dev(root: &Path, name: &str, vid: &str, pid: &str, bus: u32, num: u32) -> PathBuf {
        let d = root.join("sys/devices/pci0/usb").join(name);
        fs::create_dir_all(&d).unwrap();
        for (k, v) in [
            ("idVendor", vid.to_string()),
            ("idProduct", pid.to_string()),
            ("serial", "SN1".to_string()),
            ("manufacturer", "Acme".to_string()),
            ("product", "Acme POS-80".to_string()),
            ("busnum", bus.to_string()),
            ("devnum", num.to_string()),
        ] {
            fs::write(d.join(k), format!("{v}\n")).unwrap();
        }
        d
    }

    fn link_class(root: &Path, class: &str, node: &str, iface: &Path) {
        let c = root.join("sys/class").join(class).join(node);
        fs::create_dir_all(&c).unwrap();
        symlink(iface, c.join("device")).unwrap();
        // the real tree has the class entry itself as a symlink; a dir is enough.
    }

    #[test]
    fn lists_usblp_serial_and_direct_without_duplicates() {
        let t = Tmp::new();
        let root = &t.0;
        // lp0 on 1-2 (busnum 1 devnum 5), also visible in bus/usb/devices.
        let d1 = usb_dev(root, "1-2", "04b8", "0e15", 1, 5);
        let i1 = d1.join("1-2:1.0");
        fs::create_dir_all(&i1).unwrap();
        link_class(root, "usbmisc", "lp0", &i1);
        // ttyUSB0 on a CH340 (1-3).
        let d2 = usb_dev(root, "1-3", "1a86", "7523", 1, 6);
        let i2 = d2.join("1-3:1.0/ttyUSB0");
        fs::create_dir_all(&i2).unwrap();
        link_class(root, "tty", "ttyUSB0", &d2.join("1-3:1.0"));
        // a direct vendor-class head (1-4) with no usblp node.
        let d3 = usb_dev(root, "1-4", "0416", "5011", 1, 7);
        fs::write(d3.join("descriptors"), descriptors(0xFF)).unwrap();
        // the usblp device again, with printer descriptors: must not repeat.
        fs::write(d1.join("descriptors"), descriptors(7)).unwrap();
        // a phone-ish device that is not a printer.
        let d4 = usb_dev(root, "1-5", "18d1", "4ee7", 1, 8);
        fs::write(d4.join("descriptors"), descriptors(0xFF)).unwrap();
        let devs = root.join("sys/bus/usb/devices");
        fs::create_dir_all(&devs).unwrap();
        for n in ["1-2", "1-3", "1-4", "1-5"] {
            symlink(root.join("sys/devices/pci0/usb").join(n), devs.join(n)).unwrap();
        }
        // /dev with a writable lp node.
        fs::create_dir_all(root.join("dev/usb")).unwrap();
        fs::write(root.join("dev/usb/lp0"), b"").unwrap();

        let mut got = list_in(&root.join("sys"), &root.join("dev"));
        got.sort_by(|a, b| a.id.hint.cmp(&b.id.hint));
        assert_eq!(got.len(), 3, "{got:#?}");

        let direct = got.iter().find(|p| p.id.hint == "usb:1-4").unwrap();
        assert_eq!(direct.id.kind, Kind::Vendor);
        assert_eq!((direct.id.vid, direct.id.pid), (Some(0x0416), Some(0x5011)));
        assert!(direct.needs_permission);

        let lp = got
            .iter()
            .find(|p| p.id.hint.ends_with("/dev/usb/lp0"))
            .unwrap();
        assert_eq!(lp.id.kind, Kind::Printer);
        assert_eq!((lp.id.vid, lp.id.pid), (Some(0x04b8), Some(0x0e15)));
        assert_eq!(lp.id.serial.as_deref(), Some("SN1"));
        assert_eq!(lp.name, "Acme POS-80");
        assert_eq!(lp.needs_permission, !writable(&root.join("dev/usb/lp0")));

        let ser = got.iter().find(|p| p.id.kind == Kind::Serial).unwrap();
        assert!(ser.id.hint.ends_with("/dev/ttyUSB0"));
        assert!(
            ser.name.contains("CH340") && ser.name.contains("ttyUSB0"),
            "{}",
            ser.name
        );
        assert_eq!(ser.id.vid, Some(0x1a86));
    }

    #[test]
    fn direct_printer_class_is_listed_as_printer() {
        let t = Tmp::new();
        let root = &t.0;
        let d = usb_dev(root, "2-1.3", "04b8", "0202", 2, 9);
        fs::write(d.join("descriptors"), descriptors(7)).unwrap();
        let devs = root.join("sys/bus/usb/devices");
        fs::create_dir_all(&devs).unwrap();
        symlink(&d, devs.join("2-1.3")).unwrap();
        let got = list_in(&root.join("sys"), &root.join("dev"));
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].id.kind, Kind::Printer);
        assert_eq!(got[0].id.hint, "usb:2-1.3");
    }

    fn printer_at(path: &str) -> UsbPrinter {
        UsbPrinter {
            id: PrinterId {
                platform: "linux".into(),
                kind: Kind::Printer,
                vid: Some(1),
                pid: Some(2),
                serial: None,
                hint: path.to_string(),
            },
            name: "t".into(),
            needs_permission: false,
        }
    }

    #[test]
    fn usblp_write_over_a_fifo_is_byte_exact() {
        let t = Tmp::new();
        let path = t.0.join("lp0");
        let c = CString::new(path.as_os_str().as_bytes()).unwrap();
        // SAFETY: valid path.
        assert_eq!(unsafe { libc::mkfifo(c.as_ptr(), 0o600) }, 0);
        let data: Vec<u8> = (0..70_000usize).map(|i| (i % 251) as u8).collect();
        let reader = {
            let path = path.clone();
            std::thread::spawn(move || {
                let mut f = fs::File::open(path).unwrap();
                let mut got = Vec::new();
                f.read_to_end(&mut got).unwrap();
                got
            })
        };
        // Wait until the reader has the FIFO open, so our open does not ENXIO.
        let p = printer_at(path.to_str().unwrap());
        let mut r = Err(PrintError::NotFound);
        for _ in 0..200 {
            r = write(&p, &data, 9600);
            if r != Err(PrintError::NotFound) {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        r.unwrap();
        assert_eq!(reader.join().unwrap(), data);
    }

    #[test]
    fn usblp_write_to_a_file_is_byte_exact() {
        let t = Tmp::new();
        let path = t.0.join("out");
        fs::write(&path, b"").unwrap();
        let data: Vec<u8> = (0..40_000usize).map(|i| (i % 256) as u8).collect();
        write(&printer_at(path.to_str().unwrap()), &data, 9600).unwrap();
        assert_eq!(fs::read(&path).unwrap(), data);
    }

    #[test]
    fn missing_node_is_not_found() {
        let t = Tmp::new();
        let p = printer_at(t.0.join("nope").to_str().unwrap());
        assert_eq!(write(&p, b"x", 9600), Err(PrintError::NotFound));
    }

    #[test]
    fn unwritable_node_is_permission() {
        // SAFETY: plain libc call.
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        let t = Tmp::new();
        let path = t.0.join("ro");
        fs::write(&path, b"").unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o444)).unwrap();
        let p = printer_at(path.to_str().unwrap());
        assert!(matches!(
            write(&p, b"x", 9600),
            Err(PrintError::Permission(_))
        ));
    }
}
