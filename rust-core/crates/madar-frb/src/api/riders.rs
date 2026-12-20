//! Phone orders and delivery riders (Tayar) on the till.
//! Binding only: every method is a one-line delegation into madar-core.
use crate::api::bridge::MadarBridge;
use crate::api::delivery::DeliveryOrderView;
use crate::api::error::MadarError;
use flutter_rust_bridge::frb;

pub use madar_core::riders::{PhoneOrderDraft, PhoneQuoteView, PhoneZoneView, RideView, RiderView};

/// A delivery zone the teller can pick for a phone order.
#[frb(mirror(PhoneZoneView))]
pub struct _PhoneZoneView {
    pub id: String,
    pub name: String,
    pub fee_minor: i64,
}

/// What a phone order will cost, priced by the server.
#[frb(mirror(PhoneQuoteView))]
pub struct _PhoneQuoteView {
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub tax_inclusive: bool,
    pub delivery_fee_minor: i64,
    pub total_minor: i64,
}

/// What the teller typed for a phone order.
#[frb(mirror(PhoneOrderDraft))]
pub struct _PhoneOrderDraft {
    pub zone_id: String,
    pub customer_name: String,
    pub customer_phone: String,
    pub address: String,
    pub landmark: Option<String>,
    pub notes: Option<String>,
    /// "cash" | "card".
    pub payment_hint: String,
    /// The total read out to the customer; another one now is refused.
    pub quoted_total_minor: Option<i64>,
    /// One per order form: sending it again never makes a second order.
    pub key: String,
}

/// A rider who delivers for this branch.
#[frb(mirror(RiderView))]
pub struct _RiderView {
    pub id: String,
    pub name: String,
    pub phone: String,
    pub online: bool,
    /// Orders of this business in their hands now.
    pub carrying: i64,
}

/// An order's latest rider, and how far they took it.
#[frb(mirror(RideView))]
pub struct _RideView {
    pub order_id: String,
    pub rider_id: String,
    pub rider_name: String,
    pub rider_phone: String,
    /// offered | accepted | picked_up | delivered | returning | declined |
    /// expired | withdrawn | returned.
    pub status: String,
    /// They have it or were asked: no one else can be, until it is taken back.
    pub is_live: bool,
    /// The teller may take the order back (it is not with the customer).
    pub can_take_back: bool,
    pub fail_reason: Option<String>,
    /// When an unanswered offer lapses (RFC 3339).
    pub expires_at: String,
}

impl MadarBridge {
    /// A key for one phone order form (see `PhoneOrderDraft.key`).
    #[frb(sync)]
    pub fn phone_order_key(&self) -> String {
        self.inner.phone_order_key()
    }

    /// The branch's delivery zones, nearest first.
    pub async fn phone_order_zones(&self) -> Result<Vec<PhoneZoneView>, MadarError> {
        self.inner
            .phone_order_zones()
            .await
            .map_err(MadarError::from)
    }

    /// Price this cart as a phone order to `zone_id`.
    pub async fn phone_order_quote(
        &self,
        table_id: Option<String>,
        zone_id: String,
    ) -> Result<PhoneQuoteView, MadarError> {
        self.inner
            .phone_order_quote(table_id, zone_id)
            .await
            .map_err(MadarError::from)
    }

    /// Save this cart as a phone order; the cart empties once the server has it.
    pub async fn phone_order_create(
        &self,
        table_id: Option<String>,
        draft: PhoneOrderDraft,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .phone_order_create(table_id, draft)
            .await
            .map_err(MadarError::from)
    }

    /// The riders who deliver for this branch: online first.
    pub async fn available_riders(&self) -> Result<Vec<RiderView>, MadarError> {
        self.inner.available_riders().await.map_err(MadarError::from)
    }

    /// The latest ride of every order on the branch's line.
    pub async fn delivery_rides(&self) -> Result<Vec<RideView>, MadarError> {
        self.inner.delivery_rides().await.map_err(MadarError::from)
    }

    /// Offer an order to a rider; they have two minutes to answer.
    pub async fn rider_assign(
        &self,
        order_id: String,
        rider_id: String,
    ) -> Result<RideView, MadarError> {
        self.inner
            .rider_assign(order_id, rider_id)
            .await
            .map_err(MadarError::from)
    }

    /// Take an order back from its rider.
    pub async fn rider_take_back(&self, order_id: String) -> Result<(), MadarError> {
        self.inner
            .rider_take_back(order_id)
            .await
            .map_err(MadarError::from)
    }
}
