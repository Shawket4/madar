//! Money going back and out by any ways of paying: items voided on a paid
//! sale, a refund, a pay-out. Pure delegation to madar-core.
use flutter_rust_bridge::frb;

use crate::api::approvals::ApprovalView;
use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use crate::api::catalog::PaymentMethodView;
use crate::api::orders::RefundLinePick;

pub use madar_core::giveback::{MoneyLeg, VoidDueView, VoidSheetView, VoidableLineView};

/// One way of paying and what goes by it.
#[frb(mirror(MoneyLeg))]
pub struct _MoneyLeg {
    pub method: String,
    pub amount_minor: i64,
}

/// A line of a paid sale on the void sheet. A combo is one line.
#[frb(mirror(VoidableLineView))]
pub struct _VoidableLineView {
    pub order_item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub sold_qty: i32,
    /// Units still on the sale: neither refunded nor voided.
    pub left_qty: i32,
}

/// What the void sheet opens with.
#[frb(mirror(VoidSheetView))]
pub struct _VoidSheetView {
    pub lines: Vec<VoidableLineView>,
    /// Why items cannot be picked, worded; the whole sale can be voided.
    pub whole_only: Option<String>,
    /// Something went back on this sale already.
    pub touched: bool,
    pub nothing_left: bool,
}

/// What the picked items give back.
#[frb(mirror(VoidDueView))]
pub struct _VoidDueView {
    /// Of the sale's total.
    pub amount_minor: i64,
    /// The guest's tip going back with it.
    pub tip_minor: i64,
    /// All that is handed over.
    pub handed_minor: i64,
    /// Nothing is left on the sale after it.
    pub whole: bool,
    /// The way the guest paid: what the sheet starts with.
    pub legs: Vec<MoneyLeg>,
}

impl MadarBridge {
    /// A name for one press of a sheet that moves money: the same act sent
    /// twice is done once.
    #[frb(sync)]
    pub fn new_act(&self) -> String {
        self.inner.new_act()
    }

    /// The ways money can go back or out by, as Charge offers them; `id` is
    /// what a [`MoneyLeg`] names. `used`: ways on the sale, good though
    /// switched off since.
    #[frb(sync)]
    pub fn money_ways(&self, used: Vec<String>) -> Result<Vec<PaymentMethodView>, MadarError> {
        self.inner.money_ways(used).map_err(MadarError::from)
    }

    /// The void sheet of a paid sale: its lines and what is left of each.
    pub async fn void_sheet(&self, order_id: String) -> Result<VoidSheetView, MadarError> {
        self.inner
            .void_sheet(order_id)
            .await
            .map_err(MadarError::from)
    }

    /// What voiding `lines` gives back now; none = everything still on it.
    pub async fn void_due(
        &self,
        order_id: String,
        lines: Option<Vec<RefundLinePick>>,
    ) -> Result<VoidDueView, MadarError> {
        self.inner
            .void_due(order_id, lines)
            .await
            .map_err(MadarError::from)
    }

    /// The way the guest paid, for a refund of `amount_minor`.
    pub async fn refund_way(
        &self,
        order_id: String,
        amount_minor: i64,
    ) -> Result<Vec<MoneyLeg>, MadarError> {
        self.inner
            .refund_way(order_id, amount_minor)
            .await
            .map_err(MadarError::from)
    }

    /// Void `lines` of a paid sale (none = everything still on it), the money
    /// going back by `legs`. Offline.
    #[allow(clippy::too_many_arguments)]
    pub async fn void_lines(
        &self,
        act: String,
        order_id: String,
        lines: Option<Vec<RefundLinePick>>,
        legs: Vec<MoneyLeg>,
        reason: String,
        note: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .void_lines(act, order_id, lines, legs, reason, note, approval)
            .await
            .map_err(MadarError::from)
    }

    /// Refund by any ways of paying, together what goes back. Offline.
    #[allow(clippy::too_many_arguments)]
    pub async fn refund_by(
        &self,
        act: String,
        order_id: String,
        legs: Vec<MoneyLeg>,
        reason: String,
        note: Option<String>,
        lines: Vec<RefundLinePick>,
        approval: Option<ApprovalView>,
        payment_id: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .refund_by(
                Some(act), order_id, legs, reason, note, lines, approval, payment_id,
            )
            .await
            .map_err(MadarError::from)
    }

    /// A pay-out by any ways of paying. Only its cash leaves the drawer.
    /// Offline.
    #[allow(clippy::too_many_arguments)]
    pub async fn record_pay_out_by(
        &self,
        act: String,
        legs: Vec<MoneyLeg>,
        note: String,
        payout_type: String,
        item: Option<String>,
        advance_to: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .record_pay_out_by(act, legs, note, payout_type, item, advance_to)
            .await
            .map_err(MadarError::from)
    }
}
