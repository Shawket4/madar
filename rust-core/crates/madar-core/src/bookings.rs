//! Table bookings on the POS: today's arrivals (an offline-readable cache of
//! the branch's active bookings), seating a booked party, and marking a
//! no-show. Both writes are optimistic-local + queued for `/sync/replay`, like
//! every other floor op, so a waiter can seat a party while the cloud is
//! unreachable. The floor mirror carries each table's `next_booking` (see
//! `held.rs`), which is how the canvas shows a table as reserved.

use crate::time_compat::OwnOffset;
use serde::{Deserialize, Serialize};

/// One booking as the floor staff see it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BookingView {
    pub id: String,
    /// `confirmed` | `seated` | `completed` | `no_show` | `cancelled`.
    pub status: String,
    pub party_size: i32,
    /// RFC3339 instants (UTC); the host renders them in the branch zone.
    pub starts_at: String,
    pub ends_at: String,
    /// From here the table reads as reserved.
    pub held_from: String,
    pub guest_name: String,
    /// `+20 100 123 4567`.
    pub guest_phone: String,
    pub notes: Option<String>,
    pub table_ids: Vec<String>,
    pub table_labels: Vec<String>,
    /// Active but holding no table — the host must pick one when seating.
    pub needs_table: bool,
    /// `public` (booked online) | `host`.
    pub source: String,
    /// "Chose this table", when the guest did: ask them before moving them.
    pub chosen: Option<String>,
    /// RFC3339: when staff said the guest is here, still to be seated.
    pub arrived_at: Option<String>,
    /// "On the way, about 08:10 PM", when the guest said so.
    pub on_the_way: Option<String>,
}

impl From<madar_api::models::BookingView> for BookingView {
    fn from(b: madar_api::models::BookingView) -> Self {
        Self {
            id: b.id.to_string(),
            status: b.status,
            party_size: b.party_size,
            starts_at: b.starts_at.rfc3339_own(),
            ends_at: b.ends_at.rfc3339_own(),
            held_from: b.held_from.rfc3339_own(),
            guest_name: b.guest_name,
            guest_phone: madar_ids::phone::display(&b.guest_phone),
            notes: b.notes.flatten(),
            table_ids: b.table_ids.into_iter().map(|u| u.to_string()).collect(),
            table_labels: b.table_labels,
            needs_table: b.needs_table,
            source: b.source,
            chosen: None,
            arrived_at: None,
            on_the_way: None,
        }
    }
}

/// What the till says before a walk-in sits at a table booked soon:
/// "Booked at 08:00 PM for Nadine. Free for 30 min." Read from what the till
/// holds, on the corrected clock (`MadarCore::seating_check`).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq)]
pub struct WalkInWarningView {
    pub table_id: String,
    pub booking_id: String,
    pub guest_name: String,
    /// RFC3339 instant (UTC); the headline already says it in the branch zone.
    pub starts_at: String,
    /// Whole minutes the table is free before they come; 0 once they are due.
    pub free_minutes: i32,
    /// The table is already Reserved for them: seating someone else needs a
    /// confirm.
    pub reserved: bool,
    /// "Booked at 08:00 PM for Nadine." in the till's language.
    pub headline: String,
    /// "Free for 30 min.", or "Due now." once their time has come.
    pub detail: String,
    /// The guest's own words and phone, as typed; only for a person with
    /// `bookings.read`.
    pub notes: Option<String>,
    pub guest_phone: Option<String>,
    /// A free table that seats them and nobody has booked soon, when there is
    /// one: the best fit, in the same section first.
    pub suggested_table_id: Option<String>,
    pub suggested_table_label: Option<String>,
}

/// Outbox payloads (the `/sync/replay` bodies minus the actor, which the drain adds).
#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct SeatBookingCommand {
    pub booking_id: String,
    pub request: serde_json::Value,
    /// "They've left": the bills that were on the tables, by id. Read here only
    /// ([`crate::MadarCore::overlay_bills`]); the server takes its own off.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub gone_bills: Vec<String>,
}

/// "Not here yet": a seating made by mistake is taken back.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct UnseatBookingCommand {
    pub booking_id: String,
    /// `{}` or `{"keep_table": true}`: the only part the server is sent. It
    /// decides the rest itself; what follows is this device's read until then.
    pub request: serde_json::Value,
    /// The tables freed.
    #[serde(default)]
    pub freed: Vec<String>,
    /// The tables the booking waits for again; empty when they were taken.
    #[serde(default)]
    pub back_to: Vec<String>,
    /// The bills that were on the freed tables: open, at no table.
    #[serde(default)]
    pub gone_bills: Vec<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub(crate) struct NoShowBookingCommand {
    pub booking_id: String,
}
