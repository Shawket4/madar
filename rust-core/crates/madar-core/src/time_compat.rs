//! The ways the core wrote and read an instant that madar-time's `wire` does
//! not name, each byte for byte what chrono 0.4.45 did. They live in
//! madar-shared now (`madar_time::compat`, v0.24, pinned there by the vectors
//! recorded from chrono); this module keeps the names the core calls them by.
//!
//! - [`OwnOffset::rfc3339_own`]: an instant AT ITS OWN OFFSET, chrono's
//!   `to_rfc3339()` of a `DateTime<FixedOffset>` (on API text: read as
//!   chrono's serde read it, then written back).
//! - [`api_instant`] / [`api_ymd`]: API text read as chrono's serde read it.
//! - [`serde_text`] / [`rebase_text`]: what chrono's serde wrote for a
//!   request's `DateTime<FixedOffset>` (and the same, moved).
//! - [`query_display`]: chrono's `Display` of a `DateTime<FixedOffset>`, what
//!   the old generated client put in a `date-time` query parameter.
//! - [`utc`]: chrono's `with_timezone(&Utc)`.
pub use madar_time::compat::OwnOffset;
pub(crate) use madar_time::compat::{
    api_instant, api_ymd, query_display, rebase_text, serde_text, to_utc as utc,
};

/// Zones, instants and dates for tests, read the way the old tests wrote
/// them with chrono.
#[cfg(test)]
pub(crate) mod testing {
    use madar_time::{wire, Date, OffsetDateTime, Tz};

    /// An IANA zone by name (chrono-tz's `chrono_tz::Africa::Cairo`).
    pub(crate) fn zone(name: &str) -> Tz {
        name.parse().unwrap_or_else(|_| panic!("{name} is a zone"))
    }

    /// chrono's `DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)`.
    pub(crate) fn instant(s: &str) -> OffsetDateTime {
        super::utc(wire::parse_rfc3339(s).unwrap_or_else(|| panic!("{s} is RFC 3339")))
    }

    /// chrono's `NaiveDate::parse_from_str(s, "%Y-%m-%d").unwrap()`.
    pub(crate) fn date(s: &str) -> Date {
        wire::parse_date_ymd(s).unwrap_or_else(|| panic!("{s} is a date"))
    }
}
