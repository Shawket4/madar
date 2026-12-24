//! A caller's order: FRB delegation over `madar_core::phone_order` plus the
//! view mirrors. Binding code only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use madar_core::checkout::ReceiptView;
use madar_core::delivery::DeliveryOrderView;
pub use madar_core::phone_order::{DeliveryZoneView, PhoneDraft, PhonePlacedView, PhoneQuoteView};
use madar_core::receipt::{CartLineChit, PrinterBrand};

/// What was typed for the caller. Kept as it changes.
#[frb(mirror(PhoneDraft))]
pub struct _PhoneDraft {
    pub phone: String,
    pub name: String,
    pub address: String,
    /// A saved address, when one was picked.
    pub address_id: Option<String>,
    pub note: String,
    pub zone_id: Option<String>,
    pub fee_minor: Option<i64>,
    /// A method's wire name (`delivery_methods`).
    pub method: Option<String>,
    pub prepaid: bool,
}

/// One of the branch's delivery zones: a quick pick for the fee.
#[frb(mirror(DeliveryZoneView))]
pub struct _DeliveryZoneView {
    pub id: String,
    pub name: String,
    pub fee_minor: i64,
}

/// What the server says the order comes to.
#[frb(mirror(PhoneQuoteView))]
pub struct _PhoneQuoteView {
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub tax_inclusive: bool,
    pub delivery_fee_minor: i64,
    pub total_minor: i64,
    /// What differs from the cart on screen, in words.
    pub notices: Vec<String>,
}

/// The order as saved, and its paper.
#[frb(mirror(PhonePlacedView))]
pub struct _PhonePlacedView {
    pub order: DeliveryOrderView,
    /// The kitchen has it, or gets it now: a screen, these chits, or the cart
    /// was sent before. `false`: nothing prints by itself here, and the cook
    /// hears of the order when somebody prints [`Self::chits`].
    pub in_kitchen: bool,
    pub chits: Vec<CartLineChit>,
    pub slip: Option<ReceiptView>,
}

impl MadarBridge {
    /// May this till take a phone order: the plan has online orders, the
    /// person may manage them, and the branch's switch is on. Local; the host
    /// re-reads on the `catalog` tick.
    #[frb(sync)]
    pub fn phone_orders_on(&self) -> bool {
        self.inner.phone_orders_on()
    }

    /// The branch's delivery zones, cheapest first. Local.
    #[frb(sync)]
    pub fn delivery_zones(&self) -> Vec<DeliveryZoneView> {
        self.inner.delivery_zones()
    }

    /// The counter cart's caller, when it has one. Local.
    #[frb(sync)]
    pub fn phone_draft(&self) -> Option<PhoneDraft> {
        self.inner.phone_draft()
    }

    /// Keep what was typed (`None`: a counter sale again). Local.
    pub fn set_phone_draft(&self, draft: Option<PhoneDraft>) -> Result<(), MadarError> {
        self.inner.set_phone_draft(draft).map_err(MadarError::from)
    }

    /// Price the cart as this caller's order; saves nothing. Live.
    pub async fn phone_order_quote(&self) -> Result<PhoneQuoteView, MadarError> {
        self.inner
            .phone_order_quote()
            .await
            .map_err(MadarError::from)
    }

    /// Save the cart as this caller's order, at the total they were told
    /// (another total is refused as `DELIVERY_TOTAL_CHANGED`). Live.
    pub async fn place_phone_order(
        &self,
        quoted_total_minor: i64,
        width: u32,
        till_brand: PrinterBrand,
    ) -> Result<PhonePlacedView, MadarError> {
        self.inner
            .place_phone_order(quoted_total_minor, width, till_brand)
            .await
            .map_err(MadarError::from)
    }
}
