//! The arrivals list's extras: the edition's bridge only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;

pub use madar_core::arrival_trips::ArrivalTripView;

/// One arrival's extras, already in the app's language.
#[frb(mirror(ArrivalTripView))]
pub struct _ArrivalTripView {
    pub booking_id: String,
    /// Where they booked; empty when unknown.
    pub booked_by: String,
    pub away: String,
    pub overdue: bool,
    pub located: bool,
}

impl MadarBridge {
    /// The extras of today's arrivals. Empty offline and on any failure.
    pub async fn arrival_trips(&self) -> Vec<ArrivalTripView> {
        self.inner.arrival_trips().await
    }
}
