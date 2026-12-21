//! Pure string parsing for the Windows backend (no Windows imports, so the
//! tests run everywhere): vendor/product/serial out of a usbprint interface
//! path or a COM port's device instance id, and the serial write timeout.

/// What a USB device path or instance id says about the device.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct UsbIds {
    pub vid: u16,
    pub pid: u16,
    /// `None` when the device has no serial number (Windows then puts a
    /// generated instance id such as `5&2a3b&0&1` in its place).
    pub serial: Option<String>,
}

/// `VID_0FE6&PID_811E` (or `VID_0403+PID_6001`, any case, with a trailing
/// `&MI_01`): the two four-digit hex ids.
fn vid_pid(segment: &str) -> Option<(u16, u16)> {
    let lower = segment.to_ascii_lowercase();
    let hex = |key: &str| {
        let at = lower.find(key)? + key.len();
        let digits = lower.get(at..at + 4)?;
        u16::from_str_radix(digits, 16).ok()
    };
    Some((hex("vid_")?, hex("pid_")?))
}

/// A real serial number, not a generated instance id (those hold `&`).
fn real_serial(s: &str) -> Option<String> {
    let s = s.trim();
    if s.is_empty() || s.contains('&') {
        None
    } else {
        Some(s.to_string())
    }
}

/// `\\?\usb#vid_0fe6&pid_811e#<serial or instance>#{guid}`.
pub(crate) fn parse_usbprint_path(path: &str) -> Option<UsbIds> {
    let mut parts = path.split('#');
    let head = parts.next()?;
    if !head.to_ascii_lowercase().ends_with("usb") {
        return None;
    }
    let (vid, pid) = vid_pid(parts.next()?)?;
    let serial = parts.next().and_then(real_serial);
    Some(UsbIds { vid, pid, serial })
}

/// `USB\VID_1A86&PID_7523\5&2A...` or `FTDIBUS\VID_0403+PID_6001+A12345A\0000`.
/// Anything without a VID (`ACPI\PNP0501\1`) is not a USB port: `None`.
pub(crate) fn parse_com_instance_id(id: &str) -> Option<UsbIds> {
    let mut parts = id.split('\\');
    let bus = parts.next()?.to_ascii_uppercase();
    let ids = parts.next()?;
    let (vid, pid) = vid_pid(ids)?;
    let serial = if bus == "FTDIBUS" {
        // VID_0403+PID_6001+<serial>: the serial rides in the second segment.
        ids.split('+').nth(2).and_then(real_serial)
    } else if bus == "USB" {
        parts.next().and_then(real_serial)
    } else {
        return None;
    };
    Some(UsbIds { vid, pid, serial })
}

/// Milliseconds the wire needs per byte at `baud` (10 bits: start, 8 data,
/// stop), doubled for slack, at least 1. Windows adds this per byte to the
/// constant, so a 16 KiB chunk at 9600 baud (about 17 s) does not trip a flat
/// 10 s limit.
pub(crate) fn write_timeout_multiplier_ms(baud: u32) -> u32 {
    let baud = baud.max(1) as u64;
    let per_byte = 10_000u64.div_ceil(baud); // ceil(10 bits * 1000 ms / baud)
    (per_byte * 2).clamp(1, 1000) as u32
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn usbprint_with_serial() {
        let p = r"\\?\usb#vid_0fe6&pid_811e#ABC123#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}";
        let ids = parse_usbprint_path(p).unwrap();
        assert_eq!((ids.vid, ids.pid), (0x0fe6, 0x811e));
        assert_eq!(ids.serial.as_deref(), Some("ABC123"));
    }

    #[test]
    fn usbprint_instance_id_is_no_serial() {
        let p = r"\\?\usb#vid_04b8&pid_0e15#5&2a3b4c&0&2#{28d78fad-5a12-11d1-ae5b-0000f803a8c2}";
        let ids = parse_usbprint_path(p).unwrap();
        assert_eq!((ids.vid, ids.pid), (0x04b8, 0x0e15));
        assert_eq!(ids.serial, None);
    }

    #[test]
    fn usbprint_case_and_composite() {
        let p =
            r"\\?\USB#VID_0FE6&PID_811E&MI_01#7&1f&0&0001#{28D78FAD-5A12-11D1-AE5B-0000F803A8C2}";
        let ids = parse_usbprint_path(p).unwrap();
        assert_eq!((ids.vid, ids.pid), (0x0fe6, 0x811e));
        assert_eq!(ids.serial, None);
        assert!(parse_usbprint_path(r"\\?\root#foo#1#{x}").is_none());
        assert!(parse_usbprint_path("").is_none());
    }

    #[test]
    fn com_usb_ids() {
        let ids = parse_com_instance_id(r"USB\VID_1A86&PID_7523\5&2A3B4C&0&1").unwrap();
        assert_eq!((ids.vid, ids.pid, ids.serial), (0x1a86, 0x7523, None));
        let ids = parse_com_instance_id(r"USB\VID_067B&PID_2303\SN0001").unwrap();
        assert_eq!(ids.serial.as_deref(), Some("SN0001"));
    }

    #[test]
    fn com_ftdi_and_non_usb() {
        let ids = parse_com_instance_id(r"FTDIBUS\VID_0403+PID_6001+A12345A\0000").unwrap();
        assert_eq!((ids.vid, ids.pid), (0x0403, 0x6001));
        assert_eq!(ids.serial.as_deref(), Some("A12345A"));
        assert!(parse_com_instance_id(r"ACPI\PNP0501\1").is_none());
        assert!(parse_com_instance_id("").is_none());
    }

    #[test]
    fn timeout_multiplier() {
        assert_eq!(write_timeout_multiplier_ms(9600), 4);
        assert_eq!(write_timeout_multiplier_ms(115_200), 2);
        assert_eq!(write_timeout_multiplier_ms(0), 1000);
        // 16 KiB at 9600 baud fits: 16384 * 4 ms = 65 s > ~17 s on the wire.
        assert!(16384 * write_timeout_multiplier_ms(9600) as u64 > 17_000);
    }
}
