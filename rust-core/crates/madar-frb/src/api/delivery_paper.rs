//! A delivery order's paper: the kitchen's slips and the one on the bag. FRB
//! delegation over `madar_core::delivery_paper`; the host prints what it gets.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use madar_core::checkout::ReceiptView;
use madar_core::receipt::{CartLineChit, PrinterBrand};

impl MadarBridge {
    /// The kitchen's slips for an order, each routed to its printer. `auto`:
    /// only what the branch prints by itself (none where a kitchen screen has
    /// the order); `reprint`: headed as one. Local only.
    pub fn delivery_kitchen_slips(
        &self,
        order_id: String,
        width: u32,
        till_brand: PrinterBrand,
        auto: bool,
        reprint: bool,
    ) -> Result<Vec<CartLineChit>, MadarError> {
        self.inner
            .delivery_kitchen_slips(order_id, width, till_brand, auto, reprint)
            .map_err(MadarError::from)
    }

    /// The slip on the rider's bag: number, address, items, what to collect.
    /// Printed like a receipt. Local only.
    #[frb(sync)]
    pub fn delivery_slip(&self, order_id: String) -> Option<ReceiptView> {
        self.inner.delivery_slip(order_id)
    }
}
