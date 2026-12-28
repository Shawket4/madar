//! Bookings at service time — FRB delegation over `madar_core::MadarCore`
//! plus the booking view mirror. Binding code only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::bookings::{BookingView, WalkInWarningView};

/// One of today's bookings, as the floor staff see it.
#[frb(mirror(BookingView))]
pub struct _BookingView {
    pub id: String,
    /// `confirmed` | `seated` | `completed` | `no_show` | `cancelled`.
    pub status: String,
    pub party_size: i32,
    /// RFC3339 instants (UTC) — render in the branch zone.
    pub starts_at: String,
    pub ends_at: String,
    /// From here the table reads as reserved.
    pub held_from: String,
    pub guest_name: String,
    pub guest_phone: String,
    pub notes: Option<String>,
    pub table_ids: Vec<String>,
    pub table_labels: Vec<String>,
    /// Active but holding no table — pick one when seating.
    pub needs_table: bool,
    /// `public` | `host`.
    pub source: String,
}

/// Before a walk-in sits at a table booked soon: who, when, how long it is
/// free, and whether it already reads Reserved.
#[frb(mirror(WalkInWarningView))]
pub struct _WalkInWarningView {
    pub table_id: String,
    pub booking_id: String,
    pub guest_name: String,
    /// RFC3339 instant (UTC).
    pub starts_at: String,
    /// Whole minutes free before they come; 0 once they are due.
    pub free_minutes: i32,
    /// Already Reserved for them: seating someone else needs a confirm.
    pub reserved: bool,
    /// "Booked at 08:00 PM for Nadine." in the till's language.
    pub headline: String,
    /// "Free for 30 min." or "Due now."
    pub detail: String,
    /// The guest's own words and phone, as typed; only with `bookings.read`.
    pub notes: Option<String>,
    pub guest_phone: Option<String>,
    /// A free table that seats them and nobody has booked soon, if any.
    pub suggested_table_id: Option<String>,
    pub suggested_table_label: Option<String>,
}

impl MadarBridge {
    /// Before anyone is seated at `table_id`: its next booking when it starts
    /// within the branch's usual stay, and a table that would do instead.
    /// `booking_id`: the booked party being seated, whose own booking is not
    /// in their way. A local read; it never touches the network.
    #[frb(sync)]
    pub fn seating_check(
        &self,
        table_id: String,
        covers: Option<i32>,
        booking_id: Option<String>,
    ) -> Option<WalkInWarningView> {
        self.inner.seating_check(table_id, covers, booking_id)
    }

    /// Seating a walk-in at `table_id` now: the table's next booking when it
    /// starts within a usual stay, else `None`. A local read on the corrected
    /// clock; it never touches the network.
    #[frb(sync)]
    pub fn walk_in_check(&self, table_id: String) -> Option<WalkInWarningView> {
        self.inner.walk_in_check(table_id)
    }

    /// Pull today's active bookings into the offline cache (best-effort; a
    /// `refresh_floor` does this too).
    pub async fn refresh_arrivals(&self) -> Result<(), MadarError> {
        self.inner
            .refresh_arrivals()
            .await
            .map_err(MadarError::from)
    }

    /// Today's active bookings from the cache, earliest first.
    pub fn list_arrivals(&self) -> Result<Vec<BookingView>, MadarError> {
        self.inner.list_arrivals().map_err(MadarError::from)
    }

    /// The party arrived: mark the booking seated (optionally on another
    /// table). Optimistic-local + queued. Fire their ticket with `booking_id`
    /// to link it.
    pub async fn seat_booking(
        &self,
        booking_id: String,
        table_id: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .seat_booking(booking_id, table_id)
            .await
            .map_err(MadarError::from)
    }

    /// The party never came: release the table. Optimistic-local + queued.
    pub fn no_show_booking(&self, booking_id: String) -> Result<(), MadarError> {
        self.inner
            .no_show_booking(booking_id)
            .map_err(MadarError::from)
    }
}
