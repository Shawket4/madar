//! Who a dump is sealed to: age X25519 PUBLIC keys only.
//!
//! The owner pastes the two keys madar-admin's "Create key" shows (the primary,
//! whose secret half stays in the owner's macOS Keychain, and the offline
//! backup, whose secret half lives in the owner's password manager). Never put
//! a secret key (`AGE-SECRET-KEY-…`) here or anywhere else in a repo.
//!
//! Empty means "not configured": sealing refuses, and the app offers no
//! diagnostics. The release workflow refuses to build while it is empty.
pub const RECIPIENTS: &[&str] = &[];
