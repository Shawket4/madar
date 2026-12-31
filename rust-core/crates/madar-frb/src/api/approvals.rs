//! Manager approval on the till (phase 5). Pure delegation to madar-core;
//! owns the `ActDecisionView` and `ApprovalView` mirrors.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::approvals::{ActDecisionView, ApprovalView};

/// What the till may do about an act right now.
#[frb(mirror(ActDecisionView))]
pub struct _ActDecisionView {
    pub outcome: String,
    pub reason: String,
}

/// A manager's approval, to pass to the act it was asked for.
#[frb(mirror(ApprovalView))]
pub struct _ApprovalView {
    pub id: String,
    pub capability: String,
    pub approver_id: String,
    pub approver_name: String,
    pub amount_minor: Option<i64>,
    pub value_minor: Option<i64>,
    pub percent_bps: Option<i64>,
    /// The server's signed approval (online only); opaque to the host.
    pub token: Option<String>,
}

pub use madar_core::discounts::{BillDiscountView, CartDiscountView};

/// A table bill's discount as the settle sheet and the manager prompt see it.
#[frb(mirror(BillDiscountView))]
pub struct _BillDiscountView {
    pub kind: String,
    pub preset_id: Option<String>,
    pub amount_minor: i64,
    pub percent_bps: Option<i64>,
}

/// The cart's discount as the tender screen shows it.
#[frb(mirror(CartDiscountView))]
pub struct _CartDiscountView {
    pub kind: String,
    pub preset_id: Option<String>,
    pub amount_minor: Option<i64>,
    pub percent_bps: Option<i64>,
    pub off_minor: i64,
    pub approved_by_name: Option<String>,
}

impl MadarBridge {
    /// Allowed / needs a manager / refused for a discount on the cart
    /// (`kind`: preset | manual_amount | manual_percent). Offline.
    #[frb(sync)]
    pub fn decide_discount(
        &self,
        table_id: Option<String>,
        kind: String,
        preset_id: Option<String>,
        amount_minor: Option<i64>,
        percent_bps: Option<i64>,
    ) -> ActDecisionView {
        self.inner
            .decide_discount(table_id, kind, preset_id, amount_minor, percent_bps)
    }

    /// A manager approves a discount on the cart with their PIN.
    pub fn approve_discount(
        &self,
        approver_pin: String,
        table_id: Option<String>,
        kind: String,
        preset_id: Option<String>,
        amount_minor: Option<i64>,
        percent_bps: Option<i64>,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_discount(
                approver_pin,
                table_id,
                kind,
                preset_id,
                amount_minor,
                percent_bps,
            )
            .map_err(MadarError::from)
    }

    /// Put a discount on the cart; refused unless allowed or approved.
    pub fn apply_discount(
        &self,
        table_id: Option<String>,
        kind: String,
        preset_id: Option<String>,
        amount_minor: Option<i64>,
        percent_bps: Option<i64>,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .apply_discount(
                table_id,
                kind,
                preset_id,
                amount_minor,
                percent_bps,
                approval,
            )
            .map_err(MadarError::from)
    }

    // ── a TABLE'S BILL ────────────────────────────────────────────────────
    //
    // A bill is a sale, gated by the same three capabilities and the same
    // per-person caps. The settle sheet asks `decide_bill_discount` before it
    // charges and runs the manager prompt when the answer says so; the
    // approval then rides on the queued settle, where the server re-checks it.

    /// Allowed / needs a manager / refused for the discount this settle would
    /// charge — the cashier's, or the waiter's inherited from the ticket when
    /// the cashier picks nothing. `allow` for a bill with no discount at all.
    #[frb(sync)]
    pub fn decide_bill_discount(
        &self,
        ticket_id: String,
        discount_id: Option<String>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
    ) -> ActDecisionView {
        self.inner
            .decide_bill_discount(ticket_id, discount_id, discount_type, discount_value)
    }

    /// A manager approves this bill's discount with their PIN on this device.
    pub fn approve_bill_discount(
        &self,
        approver_pin: String,
        ticket_id: String,
        discount_id: Option<String>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_bill_discount(
                approver_pin,
                ticket_id,
                discount_id,
                discount_type,
                discount_value,
            )
            .map_err(MadarError::from)
    }

    /// What the bill's discount really takes off, so the manager prompt shows
    /// the figure they are approving rather than a rule.
    #[frb(sync)]
    pub fn bill_discount(
        &self,
        ticket_id: String,
        discount_id: Option<String>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
    ) -> BillDiscountView {
        self.inner
            .bill_discount(ticket_id, discount_id, discount_type, discount_value)
    }

    /// The cart's discount: kind, figures, what it takes off, who approved.
    pub fn cart_discount(&self, table_id: Option<String>) -> Result<CartDiscountView, MadarError> {
        self.inner.cart_discount(table_id).map_err(MadarError::from)
    }

    /// Allowed, needs a manager, or refused — for the signed-in person, offline.
    #[frb(sync)]
    pub fn decide_act(
        &self,
        cap_key: String,
        amount_minor: Option<i64>,
        age_minutes: Option<i64>,
        own: Option<bool>,
    ) -> ActDecisionView {
        self.inner
            .decide_act(cap_key, amount_minor, age_minutes, own)
    }

    /// A manager approves the act with their own PIN on this device.
    pub fn approve_act(
        &self,
        approver_pin: String,
        cap_key: String,
        amount_minor: Option<i64>,
        age_minutes: Option<i64>,
        own: Option<bool>,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_act(approver_pin, cap_key, amount_minor, age_minutes, own)
            .map_err(MadarError::from)
    }

    /// Allowed / needs a manager / refused for an act on one sale (whose sale
    /// and how old come from the core's ledger).
    #[frb(sync)]
    pub fn decide_order_act(
        &self,
        cap_key: String,
        order_id: String,
        amount_minor: Option<i64>,
    ) -> ActDecisionView {
        self.inner.decide_order_act(cap_key, order_id, amount_minor)
    }

    /// Allowed / needs a manager / refused for a queue act (`"resume"` |
    /// `"discard"`) on a held order — whose it is and how old come from the core.
    #[frb(sync)]
    pub fn decide_draft_act(&self, act: String, id: String) -> ActDecisionView {
        self.inner.decide_draft_act(act, id)
    }

    /// A manager approves a queue act on a held order with their PIN.
    pub fn approve_draft_act(
        &self,
        approver_pin: String,
        act: String,
        id: String,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_draft_act(approver_pin, act, id)
            .map_err(MadarError::from)
    }

    /// Allowed / needs a manager / refused for voiding a bill or one of its
    /// lines (`tickets.void`), judged on that bill's figures. Offline.
    #[frb(sync)]
    pub fn decide_ticket_void(
        &self,
        ticket_id: String,
        item_id: Option<String>,
    ) -> ActDecisionView {
        self.inner.decide_ticket_void(ticket_id, item_id)
    }

    /// A manager approves voiding a bill (`item_id` none) or one of its
    /// lines with their PIN; online the server binds it to that bill or line.
    pub fn approve_ticket_void(
        &self,
        approver_pin: String,
        ticket_id: String,
        item_id: Option<String>,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_ticket_void(approver_pin, ticket_id, item_id)
            .map_err(MadarError::from)
    }

    /// Allowed / needs a manager for throwing away the dead op `id` (a
    /// refused money record needs `approvals.review` or a manager).
    #[frb(sync)]
    pub fn decide_discard(&self, id: String) -> ActDecisionView {
        self.inner.decide_discard(id)
    }

    /// A manager approves throwing away a refused money record with their PIN.
    pub fn approve_discard(
        &self,
        id: String,
        approver_pin: String,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_discard(id, approver_pin)
            .map_err(MadarError::from)
    }

    /// A manager approves an act on one sale with their PIN.
    pub fn approve_order_act(
        &self,
        approver_pin: String,
        cap_key: String,
        order_id: String,
        amount_minor: Option<i64>,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_order_act(approver_pin, cap_key, order_id, amount_minor)
            .map_err(MadarError::from)
    }

    /// Void a sale with a manager's approval.
    pub async fn void_order_approved(
        &self,
        order_id: String,
        reason: String,
        note: Option<String>,
        restore_inventory: bool,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .void_order_approved(order_id, reason, note, restore_inventory, approval)
            .await
            .map_err(MadarError::from)
    }

    /// Refund with a manager's approval.
    pub async fn refund_order_approved(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .refund_order_approved(order_id, amount_minor, method, reason, note, approval)
            .await
            .map_err(MadarError::from)
    }

    /// Refund naming the items it is for (their stock is logged as waste),
    /// with a manager's approval when one was needed. `payment_id`: the one that
    /// is given back, when two tills were paid for the bill (`hub_payments`).
    #[allow(clippy::too_many_arguments)]
    pub async fn refund_order_lines_approved(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
        lines: Vec<crate::api::orders::RefundLinePick>,
        approval: Option<ApprovalView>,
        payment_id: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .refund_payment_approved(
                order_id,
                amount_minor,
                method,
                reason,
                note,
                lines,
                approval,
                payment_id,
            )
            .await
            .map_err(MadarError::from)
    }
}
