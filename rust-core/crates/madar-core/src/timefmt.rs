//! Branch-timezone-aware timestamp formatting for DISPLAY.
//!
//! The core RECORDS timestamps in corrected UTC (`corrected_now` = device clock +
//! server skew), so the recorded instant is right regardless of the device clock.
//! But DISPLAY must use the BRANCH's timezone — a Cairo store shows Cairo time on
//! a device sitting in London — mirroring Flutter's `AppTz.local()`. Centralising
//! this in the core (madar-time's zones) makes Swift + Kotlin render identically and
//! handles DST correctly, instead of each host formatting in its own device-local zone.

use madar_time::ext::DateExt;
use madar_time::{wire, Date, Month, OffsetDateTime, PrimitiveDateTime, Time, Tz};
use serde::{Deserialize, Serialize};

use crate::checkout::KEY_BRANCH_TZ;
use crate::store::Store;

/// Display styles, mirroring Flutter's `formatting.dart` helpers + the receipt stamp.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimeStyle {
    /// `hh:mm a` — a clock time (Flutter `timeShort`). Order/cash rows.
    Time,
    /// `MMM d` — a short date (Flutter `dateShort`).
    DateShort,
    /// `MMM d, hh:mm a` — date + time (Flutter `dateTime`). Shift open/close.
    DateTime,
    /// `dd/MM/yyyy hh:mm a` — the receipt stamp.
    Receipt,
}

pub(crate) use madar_time::week_start;
/// The first day of a week, everywhere (owner rule, 2026-09-17): SATURDAY, and
/// the branch-local day the week holding a day starts on. One copy with the
/// backend, in madar-shared (`madar_time`); the dashboard (`lib/week.ts`)
/// carries the same rule. Every week preset reads it through [`week_start`].
pub use madar_time::WEEK_START;

/// A branch-local calendar day as bounds, midnight to midnight, at the zone's
/// offset — madar-shared's `madar_time::day_bounds` (the backend's
/// `service_day_bounds`), gap rule included: when a DST change swallows
/// midnight (Cairo, Beirut) the day starts at the first wall-clock time that
/// exists.
pub(crate) fn local_day_bounds(tz: Tz, date: Date) -> (OffsetDateTime, OffsetDateTime) {
    let (start, end) = madar_time::day_bounds(tz, date);
    (madar_time::in_zone(tz, start), madar_time::in_zone(tz, end))
}

/// The branch's IANA timezone (cached at login from `get_branch`, refreshed from
/// every order/shift payload that carries `timezone`), or
/// [`madar_time::DEFAULT_ZONE`] (Cairo) — the product-home default, matching
/// Flutter's fallback. Falling back is flagged (once per process) so a till
/// printing in the default zone is visible.
pub(crate) fn branch_tz(store: &Store) -> Tz {
    let cached = store.kv_get(KEY_BRANCH_TZ).ok().flatten();
    zone_or_flag(
        cached.as_deref(),
        "timefmt.fallback_tz",
        "no cached branch timezone",
    )
}

/// `name` as a zone (madar-time's `zone_or_default`); when it is missing or
/// not an IANA name, [`madar_time::DEFAULT_ZONE`] through [`fallback_zone`].
pub(crate) fn zone_or_flag(name: Option<&str>, site: &'static str, why: &str) -> Tz {
    let zone = madar_time::zone_or_default(name);
    if zone.fell_back {
        fallback_zone(site, why)
    } else {
        zone.tz
    }
}

/// [`madar_time::DEFAULT_ZONE`] for a read that found no zone of its own, said
/// once per process for each `site`: a till or a phone showing a branch in the
/// default zone is otherwise invisible.
pub(crate) fn fallback_zone(site: &'static str, why: &str) -> Tz {
    if first_fallback(site) {
        crate::obs::capture_bg_warning(
            site,
            format!("{why}; using {}", madar_time::DEFAULT_ZONE_NAME),
        );
    }
    madar_time::DEFAULT_ZONE
}

/// `true` the first time `site` falls back in this process.
fn first_fallback(site: &'static str) -> bool {
    use std::collections::HashSet;
    use std::sync::{Mutex, OnceLock};
    static FLAGGED: OnceLock<Mutex<HashSet<&'static str>>> = OnceLock::new();
    FLAGGED
        .get_or_init(Default::default)
        .lock()
        .map(|mut f| f.insert(site))
        .unwrap_or(false)
}

/// Cache a server-sent effective timezone (ignored when not a valid IANA name).
pub(crate) fn remember_tz(store: &Store, iana: &str) {
    if madar_time::parse_zone(iana).is_some()
        && store.kv_get(KEY_BRANCH_TZ).ok().flatten().as_deref() != Some(iana)
    {
        let _ = store.kv_put(KEY_BRANCH_TZ, iana);
    }
}

/// [`remember_tz`] for a generated-client `timezone` field (absent / null skip).
pub(crate) fn remember_payload_tz(store: &Store, tz: &Option<Option<String>>) {
    if let Some(Some(name)) = tz {
        remember_tz(store, name);
    }
}

/// Format a stored timestamp in the branch timezone for display, in `locale`.
/// Unparseable input passes through unchanged (never panics on a malformed string).
pub(crate) fn format(store: &Store, rfc3339: &str, style: TimeStyle, locale: &str) -> String {
    format_in(branch_tz(store), rfc3339, style, locale)
}

/// [`format`] in an explicit zone — what the printers use (the zone is resolved
/// once by the caller, from the payload or the cache).
pub(crate) fn format_in(tz: Tz, rfc3339: &str, style: TimeStyle, locale: &str) -> String {
    let pat = match style {
        TimeStyle::Time => "%I:%M %p",
        TimeStyle::DateShort => "%b %-d",
        TimeStyle::DateTime => "%b %-d, %I:%M %p",
        TimeStyle::Receipt => "%d/%m/%Y %I:%M %p",
    };
    format_pat_in(tz, rfc3339, pat, locale)
}

/// The printed calendar date `dd/MM/yyyy` of an instant in `tz`.
pub(crate) fn date_in(tz: Tz, rfc3339: &str) -> String {
    format_pat_in(tz, rfc3339, "%d/%m/%Y", "en")
}

/// A bare clock time of an instant in `tz`, 12-hour: `06:02 PM` (Arabic
/// `06:02 م`); `None` when unparsable. Every time of day the app SHOWS is
/// 12-hour — see `docs/design/SPEC.md` §Formats.
pub(crate) fn hhmm_in(tz: Tz, rfc3339: &str, locale: &str) -> Option<String> {
    let at = wire::parse_rfc3339(rfc3339)?;
    Some(strftime_in(
        madar_time::local_datetime(tz, at),
        "%I:%M %p",
        locale,
    ))
}

/// `yyMMdd` of an instant in `tz` (the order-ref date segment;
/// `madar_time::yymmdd_in`, the backend's rule).
pub(crate) fn yymmdd_in(tz: Tz, rfc3339: &str) -> Option<String> {
    let at = wire::parse_rfc3339(rfc3339)?;
    Some(madar_time::yymmdd_in(tz, at))
}

fn format_pat_in(tz: Tz, rfc3339: &str, pat: &str, locale: &str) -> String {
    match wire::parse_rfc3339(rfc3339) {
        Some(d) => strftime_in(madar_time::local_datetime(tz, d), pat, locale),
        None => rfc3339.to_string(),
    }
}

/// A table row's stamp in the branch zone, 12-hour: `06:02 PM` on the same
/// branch-local day as `now`, else `Sep 12 · 06:02 PM` (see `display::format_stamp`).
/// Unparseable input passes through unchanged.
pub(crate) fn format_stamp(
    store: &Store,
    rfc3339: &str,
    locale: &str,
    now: OffsetDateTime,
) -> String {
    let tz = branch_tz(store);
    match wire::parse_rfc3339(rfc3339) {
        Some(d) => crate::display::format_stamp(
            madar_time::local_datetime(tz, d),
            madar_time::local_datetime(tz, now),
            locale,
        ),
        None => rfc3339.to_string(),
    }
}

/// `strftime` of a wall clock with the words in `locale`: for Arabic, `%p`
/// becomes ص / م and `%b` the Arabic month. Figures stay Western, like every
/// figure the app shows and prints (money included) — only the words change.
/// Every other language keeps chrono's English (`AM` / `PM`, `Jan`).
///
/// `%I` (the 12-hour clock, `01`–`12`) and `%p` are written here, as chrono
/// wrote them; the rest is madar-time's `wire::strftime`, chrono's own output
/// for its specifiers.
pub(crate) fn strftime_in(dt: PrimitiveDateTime, pat: &str, locale: &str) -> String {
    let arabic = crate::i18n::is_arabic(locale);
    let morning = dt.hour() < 12;
    let ampm = match (arabic, morning) {
        (true, true) => "ص",
        (true, false) => "م",
        (false, true) => "AM",
        (false, false) => "PM",
    };
    let h12 = match dt.hour() % 12 {
        0 => 12,
        h => h,
    };
    let mut pat = pat.replace("%I", &format!("{h12:02}")).replace("%p", ampm);
    if arabic {
        pat = pat.replace(
            "%b",
            crate::display::AR_MONTHS[usize::from(u8::from(dt.month())) - 1],
        );
    }
    wire::strftime(dt, &pat)
}

/// A branch-local instant as the sale-window rule reads it: `YYYY-MM-DD` and
/// `HH:MM:SS` on the branch's wall clock (madar-catalog `LocalNow`):
/// madar-time's `wall_clock`.
pub(crate) fn wall_clock_in(now: OffsetDateTime, tz: Tz) -> (String, String) {
    madar_time::wall_clock(tz, now)
}

// ── The date-range picker's chrome ───────────────────────────────────────────

/// Everything a date-range picker needs to draw a branch-local calendar: what
/// day it is IN THE BRANCH (the future-date guard), which weekday a week starts
/// on, and the month / weekday words in the till's language.
///
/// The picker lays out its own grid — pure civil-date arithmetic, which is
/// presentation — but every question that is not arithmetic (today, the week
/// start, the words) is answered here, so the POS and the dashboard cut days
/// the same way and a calendar cell never disagrees with the range label
/// beside it.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct DatePickerChromeView {
    /// Today in the branch timezone, `YYYY-MM-DD`.
    pub today: String,
    /// The weekday a week starts on: 0 = Sunday … 6 = Saturday (see
    /// [`WEEK_START`] — the owner's rule is Saturday).
    pub week_start: i32,
    /// The seven column headings, already rotated so index 0 is `week_start`.
    pub weekdays: Vec<String>,
    /// The twelve months in full, January first — the calendar's own header.
    pub months: Vec<String>,
    /// The twelve months as a DATE shows them ([`TimeStyle::DateShort`]), so a
    /// day the picker labels reads exactly like the screen's range label.
    pub months_short: Vec<String>,
}

/// [`crate::MadarCore::date_picker_chrome`] with the zone, the instant and the
/// locale given — what the tests drive.
pub(crate) fn date_picker_chrome_in(
    tz: Tz,
    now: OffsetDateTime,
    locale: &str,
) -> DatePickerChromeView {
    let arabic = crate::i18n::is_arabic(locale);
    let first = usize::from(WEEK_START.number_days_from_sunday());
    let weekdays = if arabic {
        crate::display::AR_WEEKDAYS_SHORT
    } else {
        crate::display::EN_WEEKDAYS_SHORT
    };
    DatePickerChromeView {
        today: madar_time::today_in(tz, now).ymd(),
        week_start: i32::from(WEEK_START.number_days_from_sunday()),
        weekdays: (0..7)
            .map(|i| weekdays[(first + i) % 7].to_string())
            .collect(),
        months: if arabic {
            crate::display::AR_MONTHS
                .iter()
                .map(|m| m.to_string())
                .collect()
        } else {
            crate::display::EN_MONTHS_LONG
                .iter()
                .map(|m| m.to_string())
                .collect()
        },
        months_short: (1..=12u8)
            .map(|m| {
                let month = Month::try_from(m).expect("a month number");
                let d = Date::from_calendar_date(2024, month, 1).expect("a first of the month");
                strftime_in(
                    PrimitiveDateTime::new(d, Time::from_hms(12, 0, 0).expect("noon")),
                    "%b",
                    locale,
                )
            })
            .collect(),
    }
}

impl crate::MadarCore {
    /// The chrome a date-range picker draws itself with — see
    /// [`DatePickerChromeView`]. One cheap local read; always succeeds offline.
    pub fn date_picker_chrome(&self) -> DatePickerChromeView {
        date_picker_chrome_in(
            branch_tz(&self.store),
            self.corrected_now(),
            &self.current_locale(),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::time_compat::testing::{date, instant, zone};
    use crate::time_compat::utc;

    #[test]
    fn date_picker_chrome_is_branch_local_and_starts_the_week_on_saturday() {
        // 22:30 UTC on the 18th is already 01:30 on the 19th in Cairo (UTC+3
        // in September) — the future-date guard must use the BRANCH's day,
        // not the device's.
        let now = instant("2026-09-18T22:30:00+00:00");
        let en = date_picker_chrome_in(zone("Africa/Cairo"), now, "en");
        assert_eq!(en.today, "2026-09-19");
        assert_eq!(en.week_start, 6);
        assert_eq!(
            en.weekdays,
            ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"]
        );
        assert_eq!(en.months[8], "September");
        assert_eq!(en.months_short[8], "Sep");

        // Same instant in a zone a day behind.
        let la = date_picker_chrome_in(zone("America/Los_Angeles"), now, "en");
        assert_eq!(la.today, "2026-09-18");

        let ar = date_picker_chrome_in(zone("Africa/Cairo"), now, "ar-EG");
        assert_eq!(ar.weekdays[0], "سبت");
        assert_eq!(ar.months[8], "سبتمبر");
        // The day label the picker composes reads like the screen's range label.
        assert_eq!(
            format!("{} {}", ar.months_short[8], 17),
            format_in(
                zone("Africa/Cairo"),
                "2026-09-17T09:00:00+00:00",
                TimeStyle::DateShort,
                "ar-EG"
            )
        );
    }

    #[test]
    fn formats_in_the_branch_timezone_not_utc() {
        let store = Store::open("").unwrap();
        // Cairo is UTC+2 in January (UTC+3 from the last Friday of April to the
        // last Thursday of October): 10:00 UTC is 12:00 in Cairo — display
        // must show the BRANCH wall-clock.
        store.kv_put(KEY_BRANCH_TZ, "Africa/Cairo").unwrap();
        let utc = "2026-01-20T10:00:00+00:00";
        assert_eq!(format(&store, utc, TimeStyle::Time, "en"), "12:00 PM");
        assert_eq!(
            format(&store, utc, TimeStyle::DateTime, "en"),
            "Jan 20, 12:00 PM"
        );
        assert_eq!(format(&store, utc, TimeStyle::DateShort, "en"), "Jan 20");
        assert_eq!(
            format(&store, utc, TimeStyle::Receipt, "en"),
            "20/01/2026 12:00 PM"
        );
    }

    #[test]
    fn honors_a_different_branch_timezone() {
        let store = Store::open("").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "America/New_York").unwrap(); // UTC-5 in January
                                                                  // 10:00 UTC is 05:00 in New York.
        assert_eq!(
            format(&store, "2026-01-20T10:00:00+00:00", TimeStyle::Time, "en"),
            "05:00 AM"
        );
    }

    #[test]
    fn clock_and_dates_read_the_next_calendar_day_after_a_late_utc_instant() {
        let cairo = zone("Africa/Cairo");
        let late = "2026-09-12T23:30:00Z"; // 02:30 on Sep 13, Cairo summer (UTC+3)
        assert_eq!(hhmm_in(cairo, late, "en").as_deref(), Some("02:30 AM"));
        assert_eq!(date_in(cairo, late), "13/09/2026");
        assert_eq!(yymmdd_in(cairo, late).as_deref(), Some("260913"));
        assert_eq!(format_in(cairo, late, TimeStyle::Time, "en"), "02:30 AM");
    }

    #[test]
    fn a_payload_zone_refreshes_the_cache_and_garbage_does_not() {
        let store = Store::open("").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "Africa/Cairo").unwrap();
        remember_payload_tz(&store, &Some(Some("Asia/Dubai".into())));
        assert_eq!(branch_tz(&store), zone("Asia/Dubai"));
        remember_payload_tz(&store, &Some(Some("Not/AZone".into())));
        // An offset is not a zone: it is wrong half the year.
        remember_payload_tz(&store, &Some(Some("+03:00".into())));
        remember_payload_tz(&store, &Some(None));
        remember_payload_tz(&store, &None);
        assert_eq!(branch_tz(&store), zone("Asia/Dubai"));
    }

    #[test]
    fn falls_back_to_cairo_and_passes_through_garbage() {
        let store = Store::open("").unwrap();
        // No cached tz → Cairo (UTC+2 in January): 10:00 UTC → 12:00.
        assert_eq!(branch_tz(&store), zone("Africa/Cairo"));
        assert_eq!(
            format(&store, "2026-01-20T10:00:00+00:00", TimeStyle::Time, "en"),
            "12:00 PM"
        );
        // Unparseable input is returned as-is, never panics.
        assert_eq!(
            format(&store, "not-a-date", TimeStyle::Time, "ar"),
            "not-a-date"
        );
    }

    /// A zone that is missing or not an IANA name (an offset such as `+03:00`
    /// is right half the year) reads as madar-time's default zone, and the
    /// fallback is said once per process for each site.
    #[test]
    fn a_missing_or_offset_zone_is_the_default_zone_and_said_once() {
        let site = "timefmt.test_fallback";
        for bad in [
            None,
            Some(""),
            Some("+03:00"),
            Some("UTC+3"),
            Some("EEST"),
            Some("Mars/Base"),
        ] {
            assert_eq!(
                zone_or_flag(bad, site, "a test"),
                madar_time::DEFAULT_ZONE,
                "{bad:?}"
            );
        }
        assert_eq!(
            zone_or_flag(Some("Asia/Beirut"), site, "a test"),
            zone("Asia/Beirut")
        );
        assert!(!first_fallback(site), "said the first time only");
        assert!(
            first_fallback("timefmt.test_fallback_elsewhere"),
            "each site says it once"
        );
        assert_eq!(madar_time::DEFAULT_ZONE, zone("Africa/Cairo"));
    }

    #[test]
    fn arabic_says_the_words_in_arabic_and_keeps_the_figures() {
        let store = Store::open("").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "Africa/Cairo").unwrap();
        let morning = "2026-01-20T08:05:00+00:00"; // 10:05 Cairo
        let evening = "2026-09-12T17:30:00+00:00"; // 20:30 Cairo (UTC+3 in summer)
        assert_eq!(format(&store, morning, TimeStyle::Time, "ar"), "10:05 ص");
        assert_eq!(
            format(&store, morning, TimeStyle::DateShort, "ar-EG"),
            "يناير 20"
        );
        assert_eq!(
            format(&store, evening, TimeStyle::Receipt, "ar"),
            "12/09/2026 08:30 م"
        );
        assert_eq!(
            format(&store, evening, TimeStyle::DateTime, "ar"),
            "سبتمبر 12, 08:30 م"
        );
        // English is untouched.
        assert_eq!(format(&store, morning, TimeStyle::Time, "en"), "10:05 AM");
    }

    #[test]
    fn stamp_reads_today_in_the_branch_zone() {
        let store = Store::open("").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "Africa/Cairo").unwrap();
        // 22:30 UTC on the 12th is 01:30 on the 13th in Cairo (UTC+3 in Sept).
        let now = instant("2026-09-12T22:30:00+00:00");
        let at = "2026-09-12T22:05:00+00:00"; // 01:05 on the 13th, Cairo
        assert_eq!(format_stamp(&store, at, "en", now), "01:05 AM");
        let yesterday = "2026-09-12T15:02:00+00:00"; // 18:02 on the 12th, Cairo
        assert_eq!(
            format_stamp(&store, yesterday, "en", now),
            "Sep 12 · 06:02 PM"
        );
        assert_eq!(
            format_stamp(&store, yesterday, "ar", now),
            "12 سبتمبر · 06:02 م"
        );
    }

    /// Guardrail: every date/time is formatted HERE, in an explicit zone. Any
    /// other source file that formats a date or time for display (`.format(`,
    /// madar-time's `strftime`; SQLite's `strftime(` in SQL text is not one)
    /// or reads the device zone (`Local::now` / `chrono::Local`,
    /// `time`'s `now_local` / `current_local_offset`) fails this test. Writing
    /// an instant for the wire (`.rfc3339()`, `.ymd()`) is not display.
    #[test]
    fn no_date_formatting_or_device_zone_outside_timefmt() {
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
        let mut bad = Vec::new();
        let mut stack = vec![dir];
        while let Some(d) = stack.pop() {
            for e in std::fs::read_dir(&d).unwrap().flatten() {
                let p = e.path();
                if p.is_dir() {
                    stack.push(p);
                    continue;
                }
                if p.extension().is_none_or(|x| x != "rs") || p.ends_with("timefmt.rs") {
                    continue;
                }
                let src = std::fs::read_to_string(&p).unwrap();
                for (n, line) in src.lines().enumerate() {
                    let code = line.split("//").next().unwrap_or("");
                    if code.contains(".format(")
                        || code.contains(".strftime(")
                        || code.contains("wire::strftime")
                        || code.contains("strftime_utc")
                        || code.contains("Local::now")
                        || code.contains("chrono::Local")
                        || code.contains("now_local")
                        || code.contains("current_local_offset")
                    {
                        bad.push(format!("{}:{}: {}", p.display(), n + 1, line.trim()));
                    }
                }
            }
        }
        assert!(
            bad.is_empty(),
            "format dates via timefmt only:\n{}",
            bad.join("\n")
        );
    }

    /// Guardrail: one zone rule. Product code never names Cairo itself (the
    /// default zone is madar-time's `DEFAULT_ZONE` / `DEFAULT_ZONE_NAME`, one
    /// place in madar-shared) and never writes a fixed offset (`+03:00`,
    /// `UTC+3`): Cairo is +03 from the last Friday of April to the last
    /// Thursday of October and +02 otherwise, so a fixed offset is wrong half
    /// the year. Test code (`#[cfg(test)]` modules and files) may, to pin a
    /// season; comments may say it.
    #[test]
    fn no_fixed_zone_or_offset_in_product_code() {
        use std::path::{Path, PathBuf};
        let banned = [
            "Africa::Cairo",
            "\"Africa/Cairo\"",
            "+03:00",
            "+02:00",
            "UTC+3",
            "UTC+2",
        ];
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("src");
        let mut files = Vec::new();
        let mut stack = vec![root];
        while let Some(d) = stack.pop() {
            for e in std::fs::read_dir(&d).unwrap().flatten() {
                let p = e.path();
                if p.is_dir() {
                    stack.push(p);
                } else if p.extension().is_some_and(|x| x == "rs") {
                    files.push(p);
                }
            }
        }
        let code = |line: &str| line.split("//").next().unwrap_or("").to_string();
        let item_is_test = |lines: &[&str], i: usize| lines[i].trim() == "#[cfg(test)]";
        // `#[cfg(test)] mod name;` makes `name.rs` (or `name/mod.rs`) test-only.
        let mut test_files: Vec<PathBuf> = Vec::new();
        for f in &files {
            let src = std::fs::read_to_string(f).unwrap();
            let lines: Vec<&str> = src.lines().collect();
            let dir = match f.file_name().and_then(|n| n.to_str()) {
                Some("lib.rs" | "mod.rs") => f.parent().unwrap().to_path_buf(),
                _ => f.with_extension(""),
            };
            for i in 0..lines.len().saturating_sub(1) {
                let next = lines[i + 1].trim();
                let module = next.strip_prefix("mod ").and_then(|m| m.strip_suffix(';'));
                if let Some(name) = module.filter(|_| item_is_test(&lines, i)) {
                    test_files.push(dir.join(format!("{name}.rs")));
                    test_files.push(dir.join(name).join("mod.rs"));
                }
            }
        }
        let mut bad = Vec::new();
        for f in files.iter().filter(|f| !test_files.contains(f)) {
            let src = std::fs::read_to_string(f).unwrap();
            let lines: Vec<&str> = src.lines().collect();
            let mut i = 0;
            while i < lines.len() {
                // A `#[cfg(test)]` item (a test module, a test-only fn or
                // field): skip it whole, to its closing brace, `;` or `,`.
                if item_is_test(&lines, i) {
                    let mut depth = 0i64;
                    let mut opened = false;
                    i += 1;
                    while i < lines.len() {
                        let c = code(lines[i]);
                        let open = c.matches(['{', '(', '[']).count() as i64;
                        depth += open - c.matches(['}', ')', ']']).count() as i64;
                        opened |= c.contains('{');
                        i += 1;
                        let end = c.trim_end().ends_with([';', ',']);
                        if depth <= 0 && (opened || end) {
                            break;
                        }
                    }
                    continue;
                }
                let c = code(lines[i]);
                if banned.iter().any(|b| c.contains(b)) {
                    bad.push(format!("{}:{}: {}", f.display(), i + 1, lines[i].trim()));
                }
                i += 1;
            }
        }
        assert!(
            bad.is_empty(),
            "use madar_time::DEFAULT_ZONE / DEFAULT_ZONE_NAME and the zone's real offset (madar_time::to_rfc3339_in):\n{}",
            bad.join("\n")
        );
    }

    /// X1 (madar-shared discovery): on a DST gap that swallows midnight the day
    /// starts at the first wall-clock time that exists — the backend's
    /// `service_day_bounds` (bookings/handlers.rs) — never at midnight read as
    /// UTC, which started Cairo's spring-forward day two hours late.
    #[test]
    fn a_dst_gap_day_starts_at_the_first_real_local_time_like_the_server() {
        let d = date;
        let at = instant;
        let cairo = zone("Africa/Cairo");
        for (day, start) in [
            ("2026-04-24", "2026-04-23T22:00:00Z"),
            ("2024-04-26", "2024-04-25T22:00:00Z"),
            ("2025-04-25", "2025-04-24T22:00:00Z"),
        ] {
            let (from, _) = local_day_bounds(cairo, d(day));
            assert_eq!(utc(from), at(start), "Cairo {day}");
            // …and the day before ends exactly there: no gap, no overlap.
            let (_, prev_end) = local_day_bounds(cairo, d(day).previous_day().unwrap());
            assert_eq!(prev_end, from, "Cairo {day}: contiguous days");
        }
        // Beirut springs forward at midnight too (last Sunday of March).
        let (from, to) = local_day_bounds(zone("Asia/Beirut"), d("2026-03-29"));
        assert_eq!(utc(from), at("2026-03-28T22:00:00Z"));
        assert_eq!(utc(to), at("2026-03-29T21:00:00Z"), "a 23-hour day");
        // An ordinary day is untouched.
        let (from, to) = local_day_bounds(cairo, d("2026-09-17"));
        assert_eq!(utc(from), at("2026-09-16T21:00:00Z"));
        assert_eq!(utc(to), at("2026-09-17T21:00:00Z"));
    }
}
