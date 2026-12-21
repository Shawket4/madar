//! USB printers on windows. STUB: filled by the windows task (see the brief).

use crate::{PrintError, UsbPrinter};

/// Every USB printer on this machine now (any order; lib.rs sorts and dedups).
pub(crate) fn list() -> Vec<UsbPrinter> {
    Vec::new()
}

/// Write `bytes` to `printer` (already re-found), in chunks with a timeout.
/// `baud` is for a serial printer.
pub(crate) fn write(_printer: &UsbPrinter, _bytes: &[u8], _baud: u32) -> Result<(), PrintError> {
    Err(PrintError::Unsupported)
}
