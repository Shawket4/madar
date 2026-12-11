//! The few ways the core wrote and read an instant that madar-time's `wire`
//! does not name, each byte for byte what chrono 0.4.45 did (pinned by the
//! vectors in the tests below, recorded from chrono itself).
//!
//! - [`OwnOffset::rfc3339_own`]: an instant AT ITS OWN OFFSET, chrono's
//!   `to_rfc3339()` of a `DateTime<FixedOffset>` / `DateTime<Tz>`. madar-time's
//!   `.rfc3339()` is the `DateTime<Utc>` form (always `+00:00`); a value read
//!   from the server or put in the branch zone kept its offset under chrono.
//!   On API text (the generated client's dates are `String` now) it is what the
//!   old typed field wrote: the text read as chrono's serde read it, then
//!   written back with `to_rfc3339()` (`…Z` becomes `…+00:00`).
//! - [`api_instant`]: API text read as chrono's serde read a
//!   `DateTime<FixedOffset>` (lenient, offset kept).
//! - [`query_display`]: chrono's `Display` of a `DateTime<FixedOffset>`
//!   (`2026-12-11 12:07:55 +03:00`), which is what the old generated client
//!   put in a `date-time` query parameter (`param.to_string()`).
//! - [`utc`]: chrono's `with_timezone(&Utc)`.
use madar_time::wire::{self, SecondsFormat};
use madar_time::{OffsetDateTime, PrimitiveDateTime, UtcOffset};

/// An instant written at its own offset, as chrono's `to_rfc3339()` wrote a
/// `DateTime<FixedOffset>`.
pub trait OwnOffset {
    /// The instant as RFC 3339 at its own offset (see the trait).
    fn rfc3339_own(&self) -> String;
}

impl OwnOffset for OffsetDateTime {
    fn rfc3339_own(&self) -> String {
        wire::rfc3339_at_offset(*self, SecondsFormat::AutoSi, false)
    }
}

/// API text (a generated-client `date-time` field) as the typed field wrote
/// it: read as chrono's serde read it, written with `to_rfc3339()`. Text that
/// does not read as an instant (the old client failed the whole response on
/// it) is kept as sent.
impl OwnOffset for str {
    fn rfc3339_own(&self) -> String {
        api_instant(self).map_or_else(|| self.to_string(), |at| at.rfc3339_own())
    }
}

/// API date text (a generated-client `date` field) as the typed field's
/// `to_string()` wrote it: read as chrono's serde read a `NaiveDate` (lenient),
/// written `YYYY-MM-DD`. Text that does not read as a date is kept as sent.
pub(crate) fn api_ymd(s: &str) -> String {
    use madar_time::ext::DateExt;
    wire::parse_date(s).map_or_else(|| s.to_string(), |d| d.ymd())
}

/// API text read as chrono's serde read a `DateTime<FixedOffset>`: lenient
/// RFC 3339, the written offset kept.
pub(crate) fn api_instant(s: &str) -> Option<OffsetDateTime> {
    wire::parse_instant_at_offset(s)
}

/// What chrono's serde wrote for a `DateTime<FixedOffset>` (a date-time field
/// of a generated-client request): the value at its own offset, `Z` when that
/// offset is zero. For a UTC instant it is madar-time's `.rfc3339_z()`.
pub(crate) fn serde_text(at: OffsetDateTime) -> String {
    wire::rfc3339_at_offset(at, SecondsFormat::AutoSi, true)
}

/// A queued request's date-time text moved by `delta_ms`: read as chrono's
/// serde read it, moved, written as its serde wrote it (so a zero delta still
/// writes the text the old typed field did). `None` when it does not read as
/// an instant or the move leaves the calendar.
pub(crate) fn rebase_text(s: &str, delta_ms: i64) -> Option<String> {
    let at = api_instant(s)?.checked_add(madar_time::Duration::milliseconds(delta_ms))?;
    Some(serde_text(at))
}

/// chrono's `with_timezone(&Utc)`: the same instant at offset zero.
pub(crate) fn utc(at: OffsetDateTime) -> OffsetDateTime {
    at.to_offset(UtcOffset::UTC)
}

/// chrono's `Display` of a `DateTime<FixedOffset>`: the wall clock at the
/// value's offset (`Display` of `NaiveDateTime`), a space, the offset
/// (`+HH:MM`, `+HH:MM:SS` when it has seconds). What the 7.25 generated
/// client sent for a `date-time` query parameter.
pub(crate) fn query_display(at: OffsetDateTime) -> String {
    let wall = PrimitiveDateTime::new(at.date(), at.time());
    let secs = at.offset().whole_seconds();
    let sign = if secs < 0 { '-' } else { '+' };
    let a = secs.unsigned_abs();
    let (h, m, s) = (a / 3600, a / 60 % 60, a % 60);
    let offset = if s == 0 { format!("{sign}{h:02}:{m:02}") } else { format!("{sign}{h:02}:{m:02}:{s:02}") };
    format!("{} {offset}", wire::naive_display(wall))
}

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

#[cfg(test)]
mod tests {
    use super::*;

    /// Recorded from chrono 0.4.45 (`DateTime::<FixedOffset>::from_str`, then
    /// `to_rfc3339()` and `to_string()`).
    const VECTORS: &[(&str, &str, &str)] = &[
        ("2026-12-11T09:07:55Z", "2026-12-11T09:07:55+00:00", "2026-12-11 09:07:55 +00:00"),
        ("2026-12-11T09:07:55.120Z", "2026-12-11T09:07:55.120+00:00", "2026-12-11 09:07:55.120 +00:00"),
        ("2026-12-11T09:07:55.123456Z", "2026-12-11T09:07:55.123456+00:00", "2026-12-11 09:07:55.123456 +00:00"),
        ("2026-12-11T09:07:55.1234567Z", "2026-12-11T09:07:55.123456700+00:00", "2026-12-11 09:07:55.123456700 +00:00"),
        ("2026-12-11T12:07:55+03:00", "2026-12-11T12:07:55+03:00", "2026-12-11 12:07:55 +03:00"),
        ("2026-12-11T00:30:00.5-04:30", "2026-12-11T00:30:00.500-04:30", "2026-12-11 00:30:00.500 -04:30"),
        ("2026-12-11 09:07:55+0200", "2026-12-11T09:07:55+02:00", "2026-12-11 09:07:55 +02:00"),
        ("2026-12-11T09:07:55+00:00", "2026-12-11T09:07:55+00:00", "2026-12-11 09:07:55 +00:00"),
    ];

    #[test]
    fn api_text_writes_and_displays_as_chrono_did() {
        for (input, rfc, display) in VECTORS {
            let at = api_instant(input).unwrap_or_else(|| panic!("{input}"));
            assert_eq!(&at.rfc3339_own(), rfc, "{input}");
            assert_eq!(&input.rfc3339_own(), rfc, "{input}");
            assert_eq!(&query_display(at), display, "{input}");
        }
        // chrono's serde of the same values: `Z` for a zero offset.
        assert_eq!(serde_text(api_instant("2026-12-11T09:07:55.120+00:00").unwrap()), "2026-12-11T09:07:55.120Z");
        assert_eq!(serde_text(api_instant("2026-12-11T12:07:55+03:00").unwrap()), "2026-12-11T12:07:55+03:00");
        assert_eq!(rebase_text("2026-12-11T09:07:55Z", 0).as_deref(), Some("2026-12-11T09:07:55Z"));
        assert_eq!(rebase_text("2026-12-11T09:07:55+00:00", -1_500).as_deref(), Some("2026-12-11T09:07:53.500Z"));
        assert_eq!(rebase_text("2026-12-11T23:59:59.900+02:00", 100).as_deref(), Some("2026-12-12T00:00:00+02:00"));
        assert_eq!(rebase_text("garbage", 5), None);
        assert_eq!("not a date".rfc3339_own(), "not a date");
    }

    #[test]
    fn api_dates_write_as_the_typed_field_did() {
        // chrono's `NaiveDate` serde read these; its `to_string()` wrote the date.
        assert_eq!(api_ymd("2026-12-11"), "2026-12-11");
        assert_eq!(api_ymd("2026-1-5"), "2026-01-05");
        assert_eq!(api_ymd(" 2026-12-11 "), "2026-12-11");
        assert_eq!(api_ymd("soon"), "soon");
    }

    #[test]
    fn utc_keeps_the_instant() {
        let at = api_instant("2026-12-11T12:07:55+03:00").unwrap();
        assert_eq!(utc(at), at);
        assert_eq!(utc(at).rfc3339_own(), "2026-12-11T09:07:55+00:00");
    }
}
