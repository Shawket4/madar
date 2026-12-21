//! No USB printing through this crate (Android prints over OTG through its
//! Kotlin channel; iOS has no generic USB host).

use crate::{PrintError, UsbPrinter};

pub(crate) fn list() -> Vec<UsbPrinter> {
    Vec::new()
}

pub(crate) fn write(_printer: &UsbPrinter, _bytes: &[u8], _baud: u32) -> Result<(), PrintError> {
    Err(PrintError::Unsupported)
}
