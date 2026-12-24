//! Delivery domain — the teller's side of the delivery stack: list/work the
//! branch's delivery queue (advance status, prep time, cancel, finalize into a
//! real sale) plus the branch delivery settings and accepting overrides.
//! Binding only: every method is a one-line delegation into madar-core.
use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use crate::api::tickets::TicketLineView;
use flutter_rust_bridge::frb;

pub use madar_core::delivery::{DeliveryFinalizeView, DeliveryOrderView, DeliverySettingsView};

/// One delivery order, projected for the queue list + detail. Money is minor
/// units; `channel`/`status` are wire strings the host localizes.
#[frb(mirror(DeliveryOrderView))]
pub struct _DeliveryOrderView {
    pub id: String,
    pub order_ref: Option<String>,
    /// "in_mall" | "outside".
    pub channel: String,
    /// received | confirmed | preparing | ready | out_for_delivery | delivered |
    /// cancelled | rejected.
    pub status: String,
    pub customer_name: String,
    pub customer_phone: String,
    /// One-line composed address (place, line, unit, floor, landmark).
    pub address: Option<String>,
    pub delivery_notes: Option<String>,
    pub payment_hint: Option<String>,
    pub subtotal_minor: i64,
    pub discount_minor: i64,
    pub delivery_fee_minor: i64,
    /// The tax as priced at intake: added to the bill unless `tax_inclusive`.
    pub tax_minor: i64,
    pub tax_inclusive: bool,
    pub total_minor: i64,
    pub item_count: i64,
    /// The order's actual priced lines, projected from the frozen `cart.lines`
    /// snapshot into the SAME shape tickets use — so both render identically.
    pub lines: Vec<TicketLineView>,
    pub created_at: String,
    /// When the shop ACCEPTED it — the promise starts here, not at arrival.
    pub confirmed_at: Option<String>,
    /// When the kitchen started, and when it finished.
    pub preparing_at: Option<String>,
    pub ready_at: Option<String>,
    /// Minutes the teller added on top of the branch's base prep time.
    pub extra_prep_minutes: i64,
    /// When the shop said it would be ready. Null before acceptance (nothing
    /// was promised) and once `ready_at` exists (the fact replaces it).
    pub promised_ready_at: Option<String>,
    /// `true` once the order reached a terminal state (delivered/cancelled/rejected).
    pub is_terminal: bool,
    /// The customer the order belongs to, when linked. Name and phone above
    /// stay the SNAPSHOT (what the driver calls, what the receipt prints).
    pub customer_id: Option<String>,
    /// "Ordered by X for Y": the snapshot contact is not the customer's own.
    pub contact_override: bool,
    /// The number on the bag (`D42`).
    pub number: Option<String>,
    /// The delivery zone, in the till's language, while the branch has it.
    pub zone_name: Option<String>,
    /// Taken on the phone at a till, not placed by the customer online.
    pub by_phone: Option<bool>,
    /// The method it was already paid with, by name; `None`: collect the total.
    pub prepaid_method: Option<String>,
    /// `prepaid_method` in the till's language.
    pub prepaid_label: Option<String>,
    /// Who had it LAST ("Was with Ahmed"); who has it now is `with_rider`.
    pub rider_id: Option<String>,
    pub rider_name: Option<String>,
    /// That rider has it now.
    pub with_rider: Option<bool>,
    /// When it left the shop.
    pub out_at: Option<String>,
    /// A rider may take it (one another rider has is not offered).
    pub can_send: Option<bool>,
}

/// The branch's delivery configuration + the POS-owned accepting overrides.
#[frb(mirror(DeliverySettingsView))]
pub struct _DeliverySettingsView {
    pub in_mall_enabled: bool,
    /// "auto" | "open" | "closed".
    pub in_mall_override: String,
    pub in_mall_fee_minor: i64,
    pub outside_enabled: bool,
    pub outside_override: String,
    pub prep_time_minutes: i64,
}

/// Result of finalizing a delivery order into a real sale.
#[frb(mirror(DeliveryFinalizeView))]
pub struct _DeliveryFinalizeView {
    pub order_id: String,
    pub order_ref: Option<String>,
    pub warnings: Vec<String>,
}

impl MadarBridge {
    /// The branch's delivery queue (newest first). `status` is a comma-separated
    /// wire filter (e.g. "received,confirmed"); `None` = all. Online-only.
    pub async fn list_delivery_orders(
        &self,
        status: Option<String>,
    ) -> Result<Vec<DeliveryOrderView>, MadarError> {
        self.inner
            .list_delivery_orders(status)
            .await
            .map_err(MadarError::from)
    }

    /// A single delivery order by id.
    pub async fn delivery_order_detail(&self, id: String) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_order_detail(id)
            .await
            .map_err(MadarError::from)
    }

    /// Set a delivery order's status to an explicit wire value. `from` is the
    /// step on screen: an order that has moved since is a conflict instead of
    /// a second step, and only with it may an order go BACK.
    pub async fn delivery_set_status(
        &self,
        id: String,
        status: String,
        from: Option<String>,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_set_status(id, status, from)
            .await
            .map_err(MadarError::from)
    }

    /// Advance one step in the lifecycle from `current` (received→confirmed→…→
    /// delivered). Errors if there's no further forward step.
    pub async fn delivery_advance_status(
        &self,
        id: String,
        current: String,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_advance_status(id, current)
            .await
            .map_err(MadarError::from)
    }

    /// Set the per-order extra prep time (non-negative multiple of 5 minutes).
    pub async fn delivery_set_prep_time(
        &self,
        id: String,
        extra_minutes: i32,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_set_prep_time(id, extra_minutes)
            .await
            .map_err(MadarError::from)
    }

    /// Cancel a delivery order. `restore_inventory = false` means the food was
    /// made and is wasted (the frozen plan is deducted + logged as waste).
    pub async fn delivery_cancel(
        &self,
        id: String,
        reason: Option<String>,
        restore_inventory: bool,
    ) -> Result<DeliveryOrderView, MadarError> {
        self.inner
            .delivery_cancel(id, reason, restore_inventory)
            .await
            .map_err(MadarError::from)
    }

    /// Finalize a delivery order into a real completed sale on the current open
    /// shift — replays the frozen snapshot. `payment_method_id` resolves to the
    /// raw wire method. Returns the new order id/ref + any oversold warnings.
    /// `sold_by`: who was picked as serving ("Who's serving?"); required on a
    /// branch that asks, attribution only.
    pub async fn delivery_finalize(
        &self,
        id: String,
        payment_method_id: String,
        sold_by: Option<String>,
        // The order split across the people who served it ("Split by item"),
        // over `serve_lines_delivery`. `None`: the order is `sold_by`'s.
        serve_split: Option<crate::api::orders::ServeDraft>,
    ) -> Result<DeliveryFinalizeView, MadarError> {
        self.inner
            .delivery_finalize_split(id, payment_method_id, sold_by, serve_split)
            .await
            .map_err(MadarError::from)
    }

    /// The branch's delivery settings + accepting overrides.
    pub async fn delivery_settings(&self) -> Result<DeliverySettingsView, MadarError> {
        self.inner
            .delivery_settings()
            .await
            .map_err(MadarError::from)
    }

    /// Set a channel's accepting override. `channel` = "in_mall"/"outside",
    /// `mode` = "auto"/"open"/"closed". 409 if opening a dashboard-disabled channel.
    pub async fn delivery_set_accepting(
        &self,
        channel: String,
        mode: String,
    ) -> Result<DeliverySettingsView, MadarError> {
        self.inner
            .delivery_set_accepting(channel, mode)
            .await
            .map_err(MadarError::from)
    }
}
