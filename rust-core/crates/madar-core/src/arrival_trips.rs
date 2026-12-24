//! How far a booked party is and where they booked: only the edition's server
//! knows, so only its app asks. Asked for when a person opens the arrivals
//! list, never on a beat; without an answer the list shows without it.

use serde::Deserialize;

use crate::{i18n, ledger_ops, MadarCore};

/// One arrival's extras, already in the app's language.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ArrivalTripView {
    pub booking_id: String,
    /// Where they booked; empty when this build has no word for it.
    pub booked_by: String,
    /// "12 min away", or that they shared no location.
    pub away: String,
    /// They will not make their time.
    pub overdue: bool,
    /// They shared where they come from.
    pub located: bool,
}

#[derive(Deserialize)]
struct Row {
    booking_id: String,
    booked_by: Option<String>,
    drive_minutes: Option<i64>,
    expected_at: Option<String>,
    #[serde(default)]
    late: bool,
}

fn view(row: Row, now: madar_time::OffsetDateTime, locale: &str) -> ArrivalTripView {
    let expected = row
        .expected_at
        .as_deref()
        .and_then(crate::time_compat::api_instant)
        // A started minute still has to pass.
        .map(|at| {
            (at - now)
                .whole_seconds()
                .max(0)
                .unsigned_abs()
                .div_ceil(60) as i64
        });
    let minutes = expected.or(row.drive_minutes);
    let source = match row.booked_by.as_deref() {
        Some("website") => "arrivals.by_website",
        Some("phone") => "arrivals.by_phone",
        Some("whatsapp") => "arrivals.by_whatsapp",
        Some("instagram") => "arrivals.by_instagram",
        Some("messenger") => "arrivals.by_messenger",
        _ => "",
    };
    ArrivalTripView {
        booking_id: row.booking_id,
        booked_by: if source.is_empty() {
            String::new()
        } else {
            i18n::tr(locale, source)
        },
        away: match minutes {
            Some(0) => i18n::tr(locale, "arrivals.due"),
            Some(n) => i18n::tr(locale, "arrivals.away").replace("{n}", &n.to_string()),
            None => i18n::tr(locale, "arrivals.no_location"),
        },
        overdue: row.late && minutes.is_some(),
        located: minutes.is_some(),
    }
}

impl MadarCore {
    /// The extras of today's arrivals. Empty offline and on any failure.
    pub async fn arrival_trips(&self) -> Vec<ArrivalTripView> {
        let Ok(branch) = self.signed_in_branch() else {
            return Vec::new();
        };
        let now = self.corrected_now();
        let day = madar_time::today_in(crate::timefmt::branch_tz(&self.store), now);
        let query = [
            ("branch_id", branch),
            ("date", madar_time::ext::DateExt::ymd(day)),
        ];
        let call = self.api.get_text("/bookings/arrivals", &query);
        let Ok(Ok(body)) = tokio::time::timeout(ledger_ops::FETCH_TIMEOUT, call).await else {
            return Vec::new();
        };
        let locale = self.current_locale();
        serde_json::from_str::<Vec<Row>>(&body)
            .unwrap_or_default()
            .into_iter()
            .map(|r| view(r, now, &locale))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn minutes_come_from_the_expected_time_then_the_drive_then_nothing() {
        let now = crate::time_compat::api_instant("2026-12-23T17:00:00Z").expect("a time");
        let say = |json: &str| view(serde_json::from_str(json).expect("a row"), now, "en");
        let on_the_way = say(
            r#"{"booking_id":"a","booked_by":"instagram","drive_minutes":18,"expected_at":"2026-12-23T17:11:01Z","late":true}"#,
        );
        assert_eq!(
            (on_the_way.away.as_str(), on_the_way.booked_by.as_str()),
            ("12 min away", "Instagram")
        );
        assert!(on_the_way.overdue && on_the_way.located);
        let shared = say(r#"{"booking_id":"b","booked_by":"whatsapp","drive_minutes":18}"#);
        assert_eq!(
            (shared.away.as_str(), shared.overdue),
            ("18 min away", false)
        );
        let overdue = say(r#"{"booking_id":"c","expected_at":"2026-12-23T16:50:00Z","late":true}"#);
        assert_eq!(overdue.away, "Due now");
        let silent = say(r#"{"booking_id":"d","booked_by":"pigeon","late":true}"#);
        assert_eq!(silent.away, "No location");
        assert!(silent.booked_by.is_empty() && !silent.overdue && !silent.located);
    }
}
