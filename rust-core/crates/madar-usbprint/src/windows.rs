//! USB printers on Windows, plug and play with no vendor driver:
//! - usbprint.sys interfaces (kind Printer), written through the device path;
//! - USB COM ports (kind Serial), written as a serial port at a baud rate;
//! - spooler queues on a USB port (kind Queue), written RAW through the spooler
//!   (printers only reachable through their vendor driver).

use std::ptr::{null, null_mut};

use windows_sys::core::GUID;
use windows_sys::Win32::Devices::Communication::{
    GetCommState, SetCommState, SetCommTimeouts, COMMTIMEOUTS, DCB, NOPARITY, ONESTOPBIT,
};
use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    SetupDiDestroyDeviceInfoList, SetupDiEnumDeviceInterfaces, SetupDiGetClassDevsW,
    SetupDiGetDeviceInstanceIdW, SetupDiGetDeviceInterfaceDetailW, SetupDiGetDevicePropertyW,
    SetupDiGetDeviceRegistryPropertyW, SetupDiOpenDevRegKey, DICS_FLAG_GLOBAL,
    DIGCF_DEVICEINTERFACE, DIGCF_PRESENT, DIREG_DEV, HDEVINFO, SPDRP_DEVICEDESC,
    SP_DEVICE_INTERFACE_DATA, SP_DEVICE_INTERFACE_DETAIL_DATA_W, SP_DEVINFO_DATA,
};
use windows_sys::Win32::Devices::Properties::{
    DEVPKEY_Device_BusReportedDeviceDesc, DEVPROPTYPE, DEVPROP_TYPE_STRING,
};
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_IO_PENDING, GENERIC_READ, GENERIC_WRITE, HANDLE,
    INVALID_HANDLE_VALUE, WAIT_OBJECT_0, WAIT_TIMEOUT,
};
use windows_sys::Win32::Graphics::Printing::{
    ClosePrinter, EndDocPrinter, EndPagePrinter, EnumPrintersW, OpenPrinterW, StartDocPrinterW,
    StartPagePrinter, WritePrinter, DOC_INFO_1W, PRINTER_ENUM_CONNECTIONS, PRINTER_ENUM_LOCAL,
    PRINTER_HANDLE, PRINTER_INFO_2W,
};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, WriteFile, FILE_FLAG_OVERLAPPED, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
};
use windows_sys::Win32::System::Registry::{RegCloseKey, RegQueryValueExW, HKEY, KEY_READ};
use windows_sys::Win32::System::Threading::{CreateEventW, WaitForSingleObject};
use windows_sys::Win32::System::IO::{CancelIoEx, GetOverlappedResult, OVERLAPPED};

use crate::model::{self, Kind, PrinterId};
use crate::winparse;
use crate::{PrintError, UsbPrinter, WRITE_TIMEOUT};

/// usbprint.sys device interface class.
const GUID_USBPRINT: GUID = GUID::from_u128(0x28d78fad_5a12_11d1_ae5b_0000f803a8c2);
/// Serial (COM port) device interface class.
const GUID_COMPORT: GUID = GUID::from_u128(0x86e0d1e0_8089_11d0_9ce4_08003e301f73);
/// `SPDRP_FRIENDLYNAME`.
const SPDRP_FRIENDLY: u32 = 12;
/// The name Windows gives every usbprint device; useless to a manager.
const GENERIC_NAME: &str = "USB Printing Support";

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn from_wide(buf: &[u16]) -> String {
    let end = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    String::from_utf16_lossy(&buf[..end])
}

/// A NUL-terminated UTF-16 string at `p` (null gives an empty string).
fn read_pwstr(p: *const u16) -> String {
    if p.is_null() {
        return String::new();
    }
    let mut len = 0usize;
    // SAFETY: `p` points at a NUL-terminated string inside a buffer the OS
    // filled; we stop at the terminator.
    unsafe {
        while *p.add(len) != 0 {
            len += 1;
        }
        String::from_utf16_lossy(std::slice::from_raw_parts(p, len))
    }
}

fn last_error(path: &str) -> PrintError {
    // SAFETY: GetLastError has no preconditions.
    let code = unsafe { GetLastError() } as i32;
    model::from_io(&std::io::Error::from_raw_os_error(code), path)
}

/// Closes a Win32 HANDLE on drop.
struct Handle(HANDLE);
impl Drop for Handle {
    fn drop(&mut self) {
        // SAFETY: the handle was returned by a successful Create* call and is
        // closed exactly once, here.
        unsafe { CloseHandle(self.0) };
    }
}

/// Frees a SetupDi device information set on drop.
struct DevInfo(HDEVINFO);
impl Drop for DevInfo {
    fn drop(&mut self) {
        // SAFETY: the set came from SetupDiGetClassDevsW and is freed once.
        unsafe { SetupDiDestroyDeviceInfoList(self.0) };
    }
}

fn open_class(guid: &GUID) -> Option<DevInfo> {
    // SAFETY: `guid` is valid for the call; null enumerator and parent.
    let set = unsafe {
        SetupDiGetClassDevsW(
            guid,
            null(),
            null_mut(),
            DIGCF_PRESENT | DIGCF_DEVICEINTERFACE,
        )
    };
    if set == INVALID_HANDLE_VALUE as HDEVINFO {
        None
    } else {
        Some(DevInfo(set))
    }
}

/// One present device of an interface class.
struct Found {
    /// The interface path (usbprint only; empty for COM ports).
    path: String,
    info: SP_DEVINFO_DATA,
}

fn enum_class(set: &DevInfo, guid: &GUID) -> Vec<Found> {
    let mut out = Vec::new();
    let mut index = 0u32;
    loop {
        // SAFETY: plain C structs, zero is a valid starting state.
        let mut iface: SP_DEVICE_INTERFACE_DATA = unsafe { std::mem::zeroed() };
        iface.cbSize = std::mem::size_of::<SP_DEVICE_INTERFACE_DATA>() as u32;
        // SAFETY: `set` is live, `iface` has its cbSize set.
        let ok = unsafe { SetupDiEnumDeviceInterfaces(set.0, null(), guid, index, &mut iface) };
        if ok == 0 {
            break; // ERROR_NO_MORE_ITEMS (or any failure): done
        }
        index += 1;

        // First call asks for the size of the detail record.
        let mut needed = 0u32;
        // SAFETY: null detail buffer with size 0 is the documented size query.
        unsafe {
            SetupDiGetDeviceInterfaceDetailW(set.0, &iface, null_mut(), 0, &mut needed, null_mut())
        };
        if (needed as usize) < std::mem::size_of::<SP_DEVICE_INTERFACE_DETAIL_DATA_W>() {
            continue;
        }
        // u32 storage keeps the buffer 4-byte aligned like the struct.
        let mut buf = vec![0u32; (needed as usize).div_ceil(4)];
        let detail = buf.as_mut_ptr() as *mut SP_DEVICE_INTERFACE_DETAIL_DATA_W;
        // SAFETY: `buf` is at least `needed` bytes and aligned for the struct.
        unsafe {
            (*detail).cbSize = std::mem::size_of::<SP_DEVICE_INTERFACE_DETAIL_DATA_W>() as u32
        };
        // SAFETY: zeroed SP_DEVINFO_DATA with cbSize set, as documented.
        let mut info: SP_DEVINFO_DATA = unsafe { std::mem::zeroed() };
        info.cbSize = std::mem::size_of::<SP_DEVINFO_DATA>() as u32;
        // SAFETY: `detail` points at `needed` writable bytes; `info` is valid.
        let ok = unsafe {
            SetupDiGetDeviceInterfaceDetailW(set.0, &iface, detail, needed, null_mut(), &mut info)
        };
        if ok == 0 {
            continue;
        }
        // SAFETY: DevicePath is the NUL-terminated string at the end of the
        // record we just got filled in `buf`.
        let path = unsafe { read_pwstr(std::ptr::addr_of!((*detail).DevicePath) as *const u16) };
        out.push(Found { path, info });
    }
    out
}

fn registry_string(set: &DevInfo, info: &SP_DEVINFO_DATA, property: u32) -> Option<String> {
    let mut buf = vec![0u8; 1024];
    let mut kind = 0u32;
    // SAFETY: `buf` is writable for its length; `info` belongs to `set`.
    let ok = unsafe {
        SetupDiGetDeviceRegistryPropertyW(
            set.0,
            info,
            property,
            &mut kind,
            buf.as_mut_ptr(),
            buf.len() as u32,
            null_mut(),
        )
    };
    if ok == 0 {
        return None;
    }
    let units: Vec<u16> = buf
        .as_chunks::<2>()
        .0
        .iter()
        .map(|b| u16::from_le_bytes(*b))
        .collect();
    Some(from_wide(&units)).filter(|s| !s.trim().is_empty())
}

/// The product string the printer itself reports over USB ("XP-80", "TM-T20II"),
/// the best name for a usbprint device, whose own description is the generic
/// "USB Printing Support".
fn bus_reported_name(set: &DevInfo, info: &SP_DEVINFO_DATA) -> Option<String> {
    let mut buf = vec![0u16; 256];
    let mut kind: DEVPROPTYPE = 0;
    // SAFETY: `buf` is writable for its byte length; `info` belongs to `set`;
    // the key is a static constant.
    let ok = unsafe {
        SetupDiGetDevicePropertyW(
            set.0,
            info,
            &DEVPKEY_Device_BusReportedDeviceDesc,
            &mut kind,
            buf.as_mut_ptr() as *mut u8,
            (buf.len() * 2) as u32,
            null_mut(),
            0,
        )
    };
    (ok != 0 && kind == DEVPROP_TYPE_STRING)
        .then(|| from_wide(&buf))
        .filter(|s| !s.trim().is_empty())
}

fn instance_id(set: &DevInfo, info: &SP_DEVINFO_DATA) -> Option<String> {
    let mut buf = vec![0u16; 512];
    // SAFETY: `buf` is writable for 512 UTF-16 units.
    let ok = unsafe {
        SetupDiGetDeviceInstanceIdW(set.0, info, buf.as_mut_ptr(), buf.len() as u32, null_mut())
    };
    (ok != 0).then(|| from_wide(&buf))
}

fn make_id(
    kind: Kind,
    vid: Option<u16>,
    pid: Option<u16>,
    serial: Option<String>,
    hint: String,
) -> PrinterId {
    PrinterId {
        platform: model::PLATFORM.to_string(),
        kind,
        vid,
        pid,
        serial,
        hint,
    }
}

fn list_usbprint(out: &mut Vec<UsbPrinter>) {
    let Some(set) = open_class(&GUID_USBPRINT) else {
        return;
    };
    for f in enum_class(&set, &GUID_USBPRINT) {
        let Some(ids) = winparse::parse_usbprint_path(&f.path) else {
            continue;
        };
        let name = registry_string(&set, &f.info, SPDRP_FRIENDLY)
            .or_else(|| bus_reported_name(&set, &f.info))
            .or_else(|| registry_string(&set, &f.info, SPDRP_DEVICEDESC))
            .filter(|n| !n.eq_ignore_ascii_case(GENERIC_NAME))
            .unwrap_or_else(|| model::display_name(None, None, Some(ids.vid), Some(ids.pid)));
        out.push(UsbPrinter {
            id: make_id(
                Kind::Printer,
                Some(ids.vid),
                Some(ids.pid),
                ids.serial,
                f.path,
            ),
            name,
            needs_permission: false,
        });
    }
}

fn com_port_name(set: &DevInfo, info: &SP_DEVINFO_DATA) -> Option<String> {
    // SAFETY: `info` belongs to `set`; the returned key is closed below.
    let key: HKEY =
        unsafe { SetupDiOpenDevRegKey(set.0, info, DICS_FLAG_GLOBAL, 0, DIREG_DEV, KEY_READ) };
    if std::ptr::eq(key, INVALID_HANDLE_VALUE) {
        return None;
    }
    let name = wide("PortName");
    let mut buf = vec![0u16; 64];
    let mut len = (buf.len() * 2) as u32;
    let mut kind = 0u32;
    // SAFETY: `name` is NUL-terminated; `buf` is writable for `len` bytes.
    let rc = unsafe {
        RegQueryValueExW(
            key,
            name.as_ptr(),
            null(),
            &mut kind,
            buf.as_mut_ptr() as *mut u8,
            &mut len,
        )
    };
    // SAFETY: `key` is open and closed exactly once.
    unsafe { RegCloseKey(key) };
    (rc == 0).then(|| from_wide(&buf)).filter(|s| !s.is_empty())
}

fn list_com(out: &mut Vec<UsbPrinter>) {
    let Some(set) = open_class(&GUID_COMPORT) else {
        return;
    };
    for f in enum_class(&set, &GUID_COMPORT) {
        let Some(ids) = instance_id(&set, &f.info)
            .as_deref()
            .and_then(winparse::parse_com_instance_id)
        else {
            continue; // not a USB port (built-in COM1, Bluetooth, virtual)
        };
        let Some(port) = com_port_name(&set, &f.info) else {
            continue;
        };
        let name = registry_string(&set, &f.info, SPDRP_FRIENDLY)
            .unwrap_or_else(|| format!("USB serial ({port})"));
        out.push(UsbPrinter {
            id: make_id(Kind::Serial, Some(ids.vid), Some(ids.pid), ids.serial, port),
            name,
            needs_permission: false,
        });
    }
}

fn list_queues(out: &mut Vec<UsbPrinter>) {
    let flags = PRINTER_ENUM_LOCAL | PRINTER_ENUM_CONNECTIONS;
    let (mut needed, mut returned) = (0u32, 0u32);
    // SAFETY: null buffer with size 0 is the documented size query.
    unsafe { EnumPrintersW(flags, null(), 2, null_mut(), 0, &mut needed, &mut returned) };
    if needed == 0 {
        return;
    }
    // u64 storage keeps the buffer aligned for PRINTER_INFO_2W's pointers.
    let mut buf = vec![0u64; (needed as usize).div_ceil(8)];
    // SAFETY: `buf` holds at least `needed` writable bytes.
    let ok = unsafe {
        EnumPrintersW(
            flags,
            null(),
            2,
            buf.as_mut_ptr() as *mut u8,
            (buf.len() * 8) as u32,
            &mut needed,
            &mut returned,
        )
    };
    if ok == 0 {
        return;
    }
    // SAFETY: on success the buffer starts with `returned` PRINTER_INFO_2W
    // records whose strings point inside the same buffer.
    let infos = unsafe {
        std::slice::from_raw_parts(buf.as_ptr() as *const PRINTER_INFO_2W, returned as usize)
    };
    for info in infos {
        let name = read_pwstr(info.pPrinterName);
        let port = read_pwstr(info.pPortName);
        if name.is_empty() || !port.to_ascii_uppercase().contains("USB") {
            continue;
        }
        out.push(UsbPrinter {
            id: make_id(Kind::Queue, None, None, None, name.clone()),
            name,
            needs_permission: false,
        });
    }
}

/// Every USB printer on this machine now (any order; lib.rs sorts and dedups).
pub(crate) fn list() -> Vec<UsbPrinter> {
    let mut out = Vec::new();
    list_usbprint(&mut out);
    list_com(&mut out);
    list_queues(&mut out);
    out
}

/// Write `bytes` to `printer` (already re-found), in chunks with a timeout.
/// `baud` is for a serial printer.
pub(crate) fn write(printer: &UsbPrinter, bytes: &[u8], baud: u32) -> Result<(), PrintError> {
    let hint = printer.id.hint.as_str();
    match printer.id.kind {
        Kind::Printer => write_usbprint(hint, bytes),
        Kind::Serial => write_com(hint, bytes, baud),
        Kind::Queue => write_queue(hint, bytes),
        Kind::Vendor => Err(PrintError::Unsupported),
    }
}

fn write_usbprint(path: &str, bytes: &[u8]) -> Result<(), PrintError> {
    let wpath = wide(path);
    // SAFETY: `wpath` is NUL-terminated; other pointers are null.
    let h = unsafe {
        CreateFileW(
            wpath.as_ptr(),
            GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            null(),
            OPEN_EXISTING,
            FILE_FLAG_OVERLAPPED,
            null_mut(),
        )
    };
    if h == INVALID_HANDLE_VALUE {
        return Err(last_error(path));
    }
    let file = Handle(h);
    // SAFETY: manual-reset, initially unset, unnamed event.
    let ev = unsafe { CreateEventW(null(), 1, 0, null()) };
    if ev.is_null() {
        return Err(last_error(path));
    }
    let event = Handle(ev);
    let timeout_ms = WRITE_TIMEOUT.as_millis() as u32;

    model::write_chunked(bytes, |chunk| {
        // SAFETY: OVERLAPPED is plain data; zero is its idle state.
        let mut ov: OVERLAPPED = unsafe { std::mem::zeroed() };
        ov.hEvent = event.0;
        let mut done = 0u32;
        // SAFETY: `chunk` and `ov` outlive the I/O: every path below either
        // sees the write complete or cancels it and waits for the cancel.
        let ok = unsafe {
            WriteFile(
                file.0,
                chunk.as_ptr(),
                chunk.len() as u32,
                null_mut(),
                &mut ov,
            )
        };
        if ok == 0 {
            // SAFETY: no preconditions.
            if unsafe { GetLastError() } != ERROR_IO_PENDING {
                return Err(last_error(path));
            }
            // SAFETY: `event` is a live event handle.
            let wait = unsafe { WaitForSingleObject(event.0, timeout_ms) };
            if wait != WAIT_OBJECT_0 {
                // Timed out (or the wait failed): cancel, then wait for the
                // kernel to let go of `chunk` and `ov` before returning.
                // SAFETY: `file` and `ov` are the pair the write was issued on.
                unsafe {
                    CancelIoEx(file.0, &ov);
                    GetOverlappedResult(file.0, &ov, &mut done, 1);
                }
                return Err(if wait == WAIT_TIMEOUT {
                    PrintError::Timeout
                } else {
                    PrintError::Io(format!("{path}: wait failed"))
                });
            }
        }
        // SAFETY: the write completed (event signalled or finished inline).
        let ok = unsafe { GetOverlappedResult(file.0, &ov, &mut done, 0) };
        if ok == 0 {
            return Err(last_error(path));
        }
        Ok(done as usize)
    })
}

/// DCB bit layout (`DCB._bitfield`, LSB first): bit 0 fBinary, bit 1 fParity,
/// 2 fOutxCtsFlow, 3 fOutxDsrFlow, 4-5 fDtrControl (1 = enable), 6
/// fDsrSensitivity, 7 fTXContinueOnXoff, 8 fOutX, 9 fInX, 10 fErrorChar,
/// 11 fNull, 12-13 fRtsControl (1 = enable), 14 fAbortOnError. We set binary,
/// DTR on and RTS on, everything else (flow control, abort on error) off.
const DCB_BITS: u32 = 1 | (1 << 4) | (1 << 12);

fn write_com(port: &str, bytes: &[u8], baud: u32) -> Result<(), PrintError> {
    let wpath = wide(&format!(r"\\.\{port}"));
    // SAFETY: `wpath` is NUL-terminated; other pointers are null.
    let h = unsafe {
        CreateFileW(
            wpath.as_ptr(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            null(),
            OPEN_EXISTING,
            0,
            null_mut(),
        )
    };
    if h == INVALID_HANDLE_VALUE {
        return Err(last_error(port));
    }
    let file = Handle(h);

    // SAFETY: DCB is plain data; DCBlength is set before the call.
    let mut dcb: DCB = unsafe { std::mem::zeroed() };
    dcb.DCBlength = std::mem::size_of::<DCB>() as u32;
    // SAFETY: `file` is an open comm handle, `dcb` is writable.
    if unsafe { GetCommState(file.0, &mut dcb) } == 0 {
        return Err(last_error(port));
    }
    dcb.BaudRate = baud;
    dcb.ByteSize = 8;
    dcb.Parity = NOPARITY;
    dcb.StopBits = ONESTOPBIT;
    dcb._bitfield = DCB_BITS;
    // SAFETY: `dcb` is fully initialised.
    if unsafe { SetCommState(file.0, &dcb) } == 0 {
        return Err(last_error(port));
    }
    let timeouts = COMMTIMEOUTS {
        ReadIntervalTimeout: 0,
        ReadTotalTimeoutMultiplier: 0,
        ReadTotalTimeoutConstant: 0,
        WriteTotalTimeoutMultiplier: winparse::write_timeout_multiplier_ms(baud),
        WriteTotalTimeoutConstant: WRITE_TIMEOUT.as_millis() as u32,
    };
    // SAFETY: `timeouts` is a valid COMMTIMEOUTS.
    if unsafe { SetCommTimeouts(file.0, &timeouts) } == 0 {
        return Err(last_error(port));
    }

    model::write_chunked(bytes, |chunk| {
        let mut done = 0u32;
        // SAFETY: synchronous write; `chunk` is valid for its length.
        let ok = unsafe {
            WriteFile(
                file.0,
                chunk.as_ptr(),
                chunk.len() as u32,
                &mut done,
                null_mut(),
            )
        };
        if ok == 0 {
            return Err(last_error(port));
        }
        if done == 0 {
            // No error but no bytes: the write timed out.
            return Err(PrintError::Timeout);
        }
        Ok(done as usize)
    })
}

/// Closes a spooler printer handle on drop.
struct Spooler(PRINTER_HANDLE);
impl Drop for Spooler {
    fn drop(&mut self) {
        // SAFETY: opened by OpenPrinterW, closed once.
        unsafe { ClosePrinter(self.0) };
    }
}

/// Ends the page and document on drop, so every path leaves the spooler clean.
struct Job<'a>(&'a Spooler, bool);
impl Drop for Job<'_> {
    fn drop(&mut self) {
        // SAFETY: the job was started by StartDocPrinterW on this handle.
        unsafe {
            if self.1 {
                EndPagePrinter((self.0).0);
            }
            EndDocPrinter((self.0).0);
        }
    }
}

fn write_queue(queue: &str, bytes: &[u8]) -> Result<(), PrintError> {
    let wname = wide(queue);
    let mut h = PRINTER_HANDLE { Value: null_mut() };
    // SAFETY: `wname` is NUL-terminated; `h` receives the handle.
    if unsafe { OpenPrinterW(wname.as_ptr(), &mut h, null()) } == 0 {
        return Err(last_error(queue));
    }
    let printer = Spooler(h);

    let mut doc_name = wide("Madar receipt");
    let mut datatype = wide("RAW");
    let doc = DOC_INFO_1W {
        pDocName: doc_name.as_mut_ptr(),
        pOutputFile: null_mut(),
        pDatatype: datatype.as_mut_ptr(),
    };
    // SAFETY: `doc` and its strings live through the call; level 1 matches.
    if unsafe { StartDocPrinterW(printer.0, 1, &doc) } == 0 {
        return Err(last_error(queue));
    }
    let mut job = Job(&printer, false);
    // SAFETY: a document is open on this handle.
    if unsafe { StartPagePrinter(printer.0) } == 0 {
        return Err(last_error(queue));
    }
    job.1 = true;

    model::write_chunked(bytes, |chunk| {
        let mut done = 0u32;
        // SAFETY: `chunk` is valid for its length; `done` is writable.
        let ok = unsafe {
            WritePrinter(
                printer.0,
                chunk.as_ptr() as *const _,
                chunk.len() as u32,
                &mut done,
            )
        };
        if ok == 0 {
            return Err(last_error(queue));
        }
        Ok(done as usize)
    })
}
