//! The shop's own riders: FRB delegation over `madar_core::riders` plus the
//! view mirrors. Binding code only: the core says who has what and every
//! figure of a count; the host shows it and taps.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use madar_core::delivery::DeliveryOrderView;
pub use madar_core::riders::{
    CountLine, CountMethod, CountRow, CountTotal, RiderCountView, RiderLinkView, RiderTakenView,
    RiderView,
};

/// A rider, and what they have now.
#[frb(mirror(RiderView))]
pub struct _RiderView {
    pub id: String,
    pub name: String,
    pub phone: Option<String>,
    /// `false`: stopped since, but still has orders.
    pub on_list: bool,
    pub orders_out: i64,
    /// When the earliest of their orders left.
    pub out_since: Option<String>,
    /// What they bring: as they said at each door, the rest as the customers
    /// said.
    pub cash_minor: i64,
    /// Delivered today at this branch: what a shop pays riders by.
    pub today_orders: i64,
    pub today_fees_minor: i64,
    /// A count was sent and never answered; their pane opens with it.
    pub unsaved: bool,
    /// Of the orders they have, how many they said the end of.
    pub done: Option<i64>,
    /// And of those, how many were not handed over.
    pub coming_back: Option<i64>,
    /// A phone with Tayar, the riders' app, is connected to them. `None`: an
    /// older server, which connects none.
    pub app: Option<bool>,
}

/// What became of one order, as the teller says it.
#[frb(mirror(CountLine))]
pub struct _CountLine {
    pub order_id: String,
    /// `delivered` | `back` | `still_out`.
    pub outcome: String,
    /// The method's NAME, when delivered.
    pub method: Option<String>,
    /// The part in cash beside a method that is not cash.
    pub cash_minor: Option<i64>,
    /// The order's "already paid" mark as this line was drawn. The core
    /// compares it with the order's own; a screen only hands it back.
    pub prepaid: Option<String>,
    /// The teller tapped this row, so it stands. `false`: the core filled it
    /// in, and does so again at every redraw. Absent: the teller's.
    pub touched: Option<bool>,
}

/// One order of the count, ready to draw.
#[frb(mirror(CountRow))]
pub struct _CountRow {
    pub line: CountLine,
    pub order: DeliveryOrderView,
    pub method_label: Option<String>,
    /// How the customer said they would pay.
    pub said: Option<String>,
    /// What the rider said at the door, as a sentence, where it is not what
    /// the customer said or not what this row says ("Ahmed said InstaPay").
    pub rider_said: Option<String>,
    /// When they said it.
    pub door_at: Option<String>,
}

/// A method an order may be paid with here: its wire name, and its word in the
/// till's language.
#[frb(mirror(CountMethod))]
pub struct _CountMethod {
    pub name: String,
    pub label: String,
    pub is_cash: bool,
    pub icon: String,
    pub color: String,
}

#[frb(mirror(CountTotal))]
pub struct _CountTotal {
    pub label: String,
    pub amount_minor: i64,
}

/// The whole count, redrawn by every edit.
#[frb(mirror(RiderCountView))]
pub struct _RiderCountView {
    pub rider: RiderView,
    pub rows: Vec<CountRow>,
    pub methods: Vec<CountMethod>,
    pub expected_minor: i64,
    pub counted_minor: i64,
    pub short_minor: i64,
    pub over_minor: i64,
    /// Paid another way, by method: check it arrived.
    pub other: Vec<CountTotal>,
    pub delivered: i64,
    pub back: i64,
    pub still_out: i64,
    /// Why the bar is off, in words.
    pub block: Option<String>,
}

/// A count the server booked.
#[frb(mirror(RiderTakenView))]
pub struct _RiderTakenView {
    pub rider_name: String,
    pub taken_minor: i64,
    pub short_minor: i64,
    pub warnings: Vec<String>,
}

/// The address of a rider's page, as a code to scan: Tayar reads the key in it
/// and connects, a phone's own camera opens the page. Never printed, never
/// logged.
#[frb(mirror(RiderLinkView))]
pub struct _RiderLinkView {
    /// The QR, as `order_flow::qr_rows` draws it.
    pub rows: Vec<String>,
    pub ends_at: String,
}

impl MadarBridge {
    /// The branch's riders, and anyone stopped who still has orders: longest
    /// out first, then by name. Local; the host re-reads on the `catalog` and
    /// `delivery` ticks.
    #[frb(sync)]
    pub fn riders(&self) -> Vec<RiderView> {
        self.inner.riders()
    }

    /// The count for one rider. Empty `lines` opens it; each row the teller
    /// tapped stands, the others follow the orders and what the rider says at
    /// the door. `counted_minor` is the typed figure, `None` while it is what is
    /// expected. `None`: they have nothing. Local.
    #[frb(sync)]
    pub fn rider_count(
        &self,
        rider_id: String,
        lines: Vec<CountLine>,
        counted_minor: Option<i64>,
    ) -> Option<RiderCountView> {
        self.inner.rider_count(rider_id, lines, counted_minor)
    }

    /// What an order may be paid with at this till, cash first. Local; the host
    /// re-reads on the `catalog` tick.
    #[frb(sync)]
    pub fn delivery_methods(&self) -> Vec<CountMethod> {
        self.inner.delivery_methods()
    }

    /// These orders leave with this rider: all of them or none. `from_rider`:
    /// they are taken from that rider, as the screen showed; `None`: they are
    /// in the shop. Live.
    pub async fn send_with_rider(
        &self,
        rider_id: String,
        order_ids: Vec<String>,
        from_rider: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .send_with_rider(rider_id, order_ids, from_rider)
            .await
            .map_err(MadarError::from)
    }

    /// Book the count on this till: the delivered orders become sales, the
    /// others are back at the shop. `difference`: `owes` | `pay`, why the cash
    /// is short. Not answered: it is kept, and the same call sends the same
    /// count. Live.
    pub async fn rider_take_cash(
        &self,
        rider_id: String,
        lines: Vec<CountLine>,
        expected_minor: i64,
        counted_minor: i64,
        difference: Option<String>,
    ) -> Result<RiderTakenView, MadarError> {
        self.inner
            .rider_take_cash(rider_id, lines, expected_minor, counted_minor, difference)
            .await
            .map_err(MadarError::from)
    }

    /// The count that got no answer, if the rows have since said it was booked:
    /// what the teller was not told then. Said once. Local.
    #[frb(sync)]
    pub fn rider_count_booked(&self, rider_id: String) -> Option<RiderTakenView> {
        self.inner.rider_count_booked(rider_id)
    }

    /// Add a rider; the name of someone stopped starts them again. Live.
    pub async fn add_rider(
        &self,
        name: String,
        phone: Option<String>,
    ) -> Result<RiderView, MadarError> {
        self.inner
            .add_rider(name, phone)
            .await
            .map_err(MadarError::from)
    }

    /// Change a rider's name or phone (`None`: no number). Live.
    pub async fn update_rider(
        &self,
        rider_id: String,
        name: String,
        phone: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .update_rider(rider_id, name, phone)
            .await
            .map_err(MadarError::from)
    }

    /// Take a rider off the list. Past orders keep their name. Live.
    pub async fn stop_rider(&self, rider_id: String) -> Result<(), MadarError> {
        self.inner
            .stop_rider(rider_id)
            .await
            .map_err(MadarError::from)
    }

    /// Sign the riders' app out on their phone; a new code connects it again.
    /// Live.
    pub async fn disconnect_rider_phone(&self, rider_id: String) -> Result<(), MadarError> {
        self.inner
            .disconnect_rider_phone(rider_id)
            .await
            .map_err(MadarError::from)
    }

    /// The code that connects Tayar on the rider's phone, or opens their page
    /// in its browser. Live.
    pub async fn rider_link(&self, rider_id: String) -> Result<RiderLinkView, MadarError> {
        self.inner
            .rider_link(rider_id)
            .await
            .map_err(MadarError::from)
    }

    /// Mark an order already paid with this method (its wire name), or not
    /// (`None`). Live.
    pub async fn delivery_set_prepaid(
        &self,
        order_id: String,
        method: Option<String>,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_set_prepaid(order_id, method)
            .await
            .map_err(MadarError::from)
    }
}
