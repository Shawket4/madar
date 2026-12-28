//! Bookings at service time — FRB delegation over `madar_core::MadarCore`
//! plus the booking view mirror. Binding code only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::booking_desk::{
    BookingDayView, BookingTimeView, NewBookingInput, SeatOptionView, SeatOptionsView,
    SeatTakenView, UnseatView,
};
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
}

/// What was typed for a new booking.
#[frb(mirror(NewBookingInput))]
pub struct _NewBookingInput {
    /// A uuid made once per booking: saved twice, it is one.
    pub client_ref: String,
    pub guest_name: String,
    pub guest_phone: String,
    pub party_size: i32,
    /// A time from [`BookingDayView`].
    pub starts_at: String,
    /// Empty: the server picks the best fit.
    pub table_ids: Vec<String>,
    pub notes: Option<String>,
    /// "Book anyway" when no table fits (`bookings.force`).
    pub force: bool,
}

/// One time of the day.
#[frb(mirror(BookingTimeView))]
pub struct _BookingTimeView {
    pub starts_at: String,
    /// "06:00 PM", in the branch's zone and the till's language.
    pub label: String,
    pub available: bool,
    /// The best fit, as the server would pick it.
    pub table_ids: Vec<String>,
    pub table_label: String,
    /// Two tables nobody has said can be pushed together: look first.
    pub note: Option<String>,
}

/// A day's times for a party, as the server offers them.
#[frb(mirror(BookingDayView))]
pub struct _BookingDayView {
    /// `YYYY-MM-DD`, the branch's day.
    pub date: String,
    pub times: Vec<BookingTimeView>,
}

/// A table (or two pushed together) a party could have.
#[frb(mirror(SeatOptionView))]
pub struct _SeatOptionView {
    pub table_ids: Vec<String>,
    /// "T5", or "T2 + T6".
    pub label: String,
    pub seats: i32,
    /// Fewer seats than the party: allowed, and said.
    pub too_small: bool,
    /// "Booked at 08:00 PM for Omar.", when someone else has it soon.
    pub note: Option<String>,
}

/// A table the system calls taken that may be empty, given in one tap.
#[frb(mirror(SeatTakenView))]
pub struct _SeatTakenView {
    pub table_ids: Vec<String>,
    pub label: String,
    /// "They've left, seat here", or "It's cleared, seat here".
    pub action: String,
    /// An unpaid bill stays open.
    pub note: Option<String>,
}

/// What "Not here yet" finds before it changes anything.
#[frb(mirror(UnseatView))]
pub struct _UnseatView {
    pub booking_id: String,
    pub guest_name: String,
    /// "T6"; empty when they are at no table.
    pub table_label: String,
    /// "T6 has an unpaid bill or an order.", when it has: ask whose it is.
    pub owed: Option<String>,
}

/// Where a booked party can sit, from what this device holds.
#[frb(mirror(SeatOptionsView))]
pub struct _SeatOptionsView {
    pub booking_id: String,
    pub guest_name: String,
    pub party_size: i32,
    /// The tables booked for them; empty when none was.
    pub table_ids: Vec<String>,
    pub table_label: String,
    /// Why their own table cannot be used now; `None` when it is free.
    pub busy: Option<String>,
    /// Every other free table, best fit first.
    pub options: Vec<SeatOptionView>,
    /// Tables with a party at them, for "They're already here".
    pub sitting: Vec<SeatOptionView>,
    /// Taken by what the till knows: their own table, or every taken one when
    /// none is free.
    pub taken: Vec<SeatTakenView>,
}

impl MadarBridge {
    /// Seating a walk-in at `table_id` now: the table's next booking when it
    /// starts within 90 minutes, else `None`. A local read on the corrected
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
    /// to link it. A table that is not free is refused
    /// (`BOOKED_TABLE_BUSY`).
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

    /// What "Not here yet" finds at the party's table. A local read.
    pub async fn unseat_check(&self, booking_id: String) -> Result<UnseatView, MadarError> {
        self.inner
            .unseat_check(booking_id)
            .map_err(MadarError::from)
    }

    /// "Not here yet": seated by mistake, so the booking waits again. `false`
    /// when its table was taken meanwhile. `keep_table`: somebody else sits
    /// there and keeps the table and the bill. Optimistic-local + queued.
    pub async fn unseat_booking(
        &self,
        booking_id: String,
        keep_table: bool,
    ) -> Result<bool, MadarError> {
        self.inner
            .unseat_booking(booking_id, keep_table)
            .await
            .map_err(MadarError::from)
    }

    /// The party never came: release the table. Optimistic-local + queued.
    pub fn no_show_booking(&self, booking_id: String) -> Result<(), MadarError> {
        self.inner
            .no_show_booking(booking_id)
            .map_err(MadarError::from)
    }

    /// The times a day (today when `None`) offers a party, with the table each
    /// would get. Asks the server; offline it says so.
    pub async fn booking_times(
        &self,
        date: Option<String>,
        party_size: i32,
        moving: Option<String>,
    ) -> Result<BookingDayView, MadarError> {
        self.inner
            .booking_times(date, party_size, moving)
            .await
            .map_err(MadarError::from)
    }

    /// Take a booking. Asks the server and never queues: with no answer no
    /// booking is taken.
    pub async fn create_booking(&self, input: NewBookingInput) -> Result<BookingView, MadarError> {
        self.inner
            .create_booking(input)
            .await
            .map_err(MadarError::from)
    }

    /// Move a booking to another time, table or party size. An empty
    /// `table_ids` keeps the table when it still fits. Asks the server.
    pub async fn move_booking(
        &self,
        booking_id: String,
        starts_at: Option<String>,
        party_size: Option<i32>,
        table_ids: Vec<String>,
        force: bool,
    ) -> Result<BookingView, MadarError> {
        self.inner
            .move_booking(booking_id, starts_at, party_size, table_ids, force)
            .await
            .map_err(MadarError::from)
    }

    /// Where a booked party can sit now: why their own table cannot be used,
    /// the free ones best fit first, and the tables with people at them. A
    /// local read.
    pub fn seat_options(&self, booking_id: String) -> Result<SeatOptionsView, MadarError> {
        self.inner
            .seat_options(booking_id)
            .map_err(MadarError::from)
    }

    /// Seat a booked party at these tables (two when pushed together; empty:
    /// the ones booked). A table that is not free is refused with the code
    /// `BOOKED_TABLE_BUSY`. `already_here`: the people sitting there are this
    /// party. `they_left`: nobody is there any more; an unpaid bill comes off
    /// the table and stays open. Optimistic-local + queued.
    pub async fn seat_booking_at(
        &self,
        booking_id: String,
        table_ids: Vec<String>,
        already_here: bool,
        they_left: bool,
    ) -> Result<(), MadarError> {
        self.inner
            .seat_booking_at(booking_id, table_ids, already_here, they_left)
            .await
            .map_err(MadarError::from)
    }
}
