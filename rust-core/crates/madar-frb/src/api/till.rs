//! Till domain (TILLS_CONTRACT §4.8): a person's sales session on this device —
//! open (server / LAN verification, unverified fallback), cash, close with per-
//! method reconciliation, force-close, Z-reports, history, branch open tills,
//! payment-method availability. Delegation to madar-core only.
use flutter_rust_bridge::frb;

use crate::api::approvals::ApprovalView;
use crate::api::bridge::MadarBridge;
use crate::api::giveback::MoneyLeg;
use crate::api::error::MadarError;
use crate::api::orders::OrderSummaryView;
use crate::api::types::TillView;

use crate::api::cash_spot::SpotViewLineView;
use crate::api::catalog::PaymentMethodView;
pub use madar_core::orders::TillStatsView;
pub use madar_core::queue::{ClosePreflightView, HeldLeftOpenView};

/// One order a till close would leave open.
#[frb(mirror(HeldLeftOpenView))]
pub struct _HeldLeftOpenView {
    pub id: String,
    pub label: String,
    pub started_by_name: Option<String>,
    pub item_count: i64,
    pub total_minor: i64,
    pub in_hand: bool,
}

/// What a till close warns about before it counts anything.
#[frb(mirror(ClosePreflightView))]
pub struct _ClosePreflightView {
    pub held_count: i64,
    pub held_total_minor: i64,
    pub held: Vec<HeldLeftOpenView>,
    pub title: String,
    pub body: String,
}
pub use madar_core::till::{
    BranchOpenTillView, CashMovementView, CloseTillMethodView, CloseTillOutcomeView,
    CloseTillPreviewView, LastTillWarningView, OpenBillsNoticeView, OpenTillOutcome,
    ReconciliationInput, ReconciliationLineView, TillElsewhereView, TillLockView,
    TillPersonLineView, TillReportCashLine, TillReportPaymentLine, TillReportView, TillSummaryView,
};

/// Is this device walled to the open-till screen, and why? ONE answer the
/// shell reads — no screen decides this for itself.
#[frb(mirror(TillLockView))]
pub struct _TillLockView {
    pub locked: bool,
    /// `""` | `"no_till"` | `"not_permitted"` | `"open_elsewhere"`.
    pub reason: String,
    pub title: String,
    pub body: String,
    pub can_open: bool,
    pub holds_drawer: bool,
    pub elsewhere: Option<TillElsewhereView>,
}

#[frb(mirror(CashMovementView))]
pub struct _CashMovementView {
    pub id: String,
    /// `pay_in` | `pay_out` | `safe_drop` | `correction`.
    pub kind: String,
    pub amount_minor: i64,
    pub note: String,
    pub moved_by_name: String,
    pub created_at: String,
    /// What a pay-out was for (`expense` | `stock_purchase` |
    /// `owner_withdrawal` | `staff_payment` | `bank_deposit`); none when not
    /// said. A label: no figure reads it.
    pub payout_type: Option<String>,
    /// A stock purchase's inventory item, by name.
    pub payout_item_name: Option<String>,
    /// How a pay-out stands and whether it may be fixed here; none for any
    /// other movement.
    pub payout: Option<PayoutStateView>,
    /// The cash of it.
    pub cash_minor: i64,
    /// The ways it went when it was not cash alone; empty when it was.
    pub legs: Vec<MoneyLeg>,
}

pub use madar_core::payout_fix::{
    PayoutChangeView, PayoutEditView, PayoutFields, PayoutFixOutcome, PayoutStateView,
};

/// What a person can change on a pay-out. The amount is positive.
#[frb(mirror(PayoutFields))]
pub struct _PayoutFields {
    pub amount_minor: i64,
    pub payout_type: Option<String>,
    pub payout_item_id: Option<String>,
    pub payout_item_name: Option<String>,
    pub note: String,
    /// The ways it went when it was not cash alone; empty when it was.
    pub legs: Vec<MoneyLeg>,
}

/// A listed pay-out as it stands, and whether this person may fix it now.
#[frb(mirror(PayoutStateView))]
pub struct _PayoutStateView {
    pub till_id: String,
    /// The server's id; empty while it waits to be sent.
    pub movement_id: String,
    pub fields: PayoutFields,
    /// Fixed or cancelled: listed, struck through.
    pub struck: bool,
    /// Why it is struck through, worded.
    pub status: Option<String>,
    /// It has a history to show.
    pub edited: bool,
    /// `ready` | `offline` | `unsent` | `none`.
    pub offer: String,
    pub can_fix_amount: bool,
    pub can_fix_labels: bool,
    /// Why the amount can't change while the rest can, worded.
    pub amount_lock: Option<String>,
}

/// How a fix or cancel ended. Not `done`: what was on screen is old; the
/// message says why and the list has been asked for again.
#[frb(mirror(PayoutFixOutcome))]
pub struct _PayoutFixOutcome {
    pub done: bool,
    pub message: String,
}

/// One line of a pay-out's history.
#[frb(mirror(PayoutEditView))]
pub struct _PayoutEditView {
    pub id: String,
    pub edited_by_name: String,
    pub edited_at: String,
    /// `Cancelled: <reason>`, when it was cancelled.
    pub cancelled: Option<String>,
    pub changes: Vec<PayoutChangeView>,
}

/// One thing a fix changed, worded and formatted.
#[frb(mirror(PayoutChangeView))]
pub struct _PayoutChangeView {
    pub label: String,
    pub from: String,
    pub to: String,
}

pub use madar_core::pay_out::{PayoutItemView, PayoutTypeView};

/// A pay-out type the cash sheet offers, worded.
#[frb(mirror(PayoutTypeView))]
pub struct _PayoutTypeView {
    pub key: String,
    pub label: String,
}

/// An inventory item a stock purchase may name (a label: no stock moves).
#[frb(mirror(PayoutItemView))]
pub struct _PayoutItemView {
    pub id: String,
    pub name: String,
    pub unit: String,
}

/// A past till, projected for the history list.
#[frb(mirror(TillSummaryView))]
pub struct _TillSummaryView {
    pub id: String,
    pub branch_name: Option<String>,
    pub teller_name: Option<String>,
    pub opened_at: String,
    pub closed_at: Option<String>,
    pub opening_cash_minor: i64,
    pub closing_declared_minor: Option<i64>,
    pub closing_system_minor: Option<i64>,
    pub discrepancy_minor: Option<i64>,
    pub status: String,
    pub is_open: bool,
    pub device_code: Option<String>,
    pub verification: String,
    pub opened_while_another_open: bool,
    pub reconciliation_status: Option<String>,
}

#[frb(mirror(TillReportPaymentLine))]
pub struct _TillReportPaymentLine {
    pub method: String,
    pub is_cash: bool,
    pub order_count: i64,
    pub total_minor: i64,
}

#[frb(mirror(TillReportCashLine))]
pub struct _TillReportCashLine {
    pub id: String,
    pub amount_minor: i64,
    pub note: String,
    pub moved_by_name: String,
    pub created_at: String,
    pub payout_type: Option<String>,
    pub payout_item_name: Option<String>,
    /// How a pay-out stands and whether it may be fixed here.
    pub payout: Option<PayoutStateView>,
    /// The cash of it.
    pub cash_minor: i64,
    /// The ways it went when it was not cash alone; empty when it was.
    pub legs: Vec<MoneyLeg>,
}

/// The till report (Z report / close figures).
#[frb(mirror(TillReportView))]
pub struct _TillReportView {
    pub teller_name: String,
    pub opened_at: String,
    pub closed_at: Option<String>,
    pub printed_at: String,
    pub is_open: bool,
    pub expected_cash_minor: i64,
    pub opening_cash_minor: i64,
    pub opening_cash_was_edited: bool,
    pub opening_cash_original_minor: Option<i64>,
    pub opening_cash_edit_reason: Option<String>,
    pub closing_cash_declared_minor: Option<i64>,
    pub total_payments_minor: i64,
    pub net_payments_minor: i64,
    pub voided_amount_minor: i64,
    pub refunds_issued_minor: i64,
    pub refunds_issued_cash_minor: i64,
    pub refunds_issued_count: i64,
    /// Items voided on paid sales, out of this drawer; not in the refunds.
    pub voids_issued_minor: i64,
    pub voids_issued_cash_minor: i64,
    pub voids_issued_count: i64,
    /// Paid out of this till by ways that are not cash, by way.
    pub payouts_other: Vec<MoneyLeg>,
    pub cash_in_refunded_sales_minor: i64,
    /// Cash tips: in expected cash, never in the payment lines.
    pub cash_tips_minor: i64,
    /// Tax / service charge on this till's sales, net of their refunds.
    pub total_tax_minor: i64,
    pub total_service_charge_minor: i64,
    /// Table bills whose service charge was waived, and what it came to.
    pub service_charge_waived_count: i64,
    pub service_charge_waived_minor: i64,
    pub cash_movements_net_minor: i64,
    pub cash_in_minor: i64,
    pub cash_out_minor: i64,
    pub payment_lines: Vec<TillReportPaymentLine>,
    pub cash_movements: Vec<TillReportCashLine>,
    pub from_server: bool,
    pub device_code: Option<String>,
    pub order_number_first: Option<i64>,
    pub order_number_last: Option<i64>,
    pub reconciliation: Vec<ReconciliationLineView>,
    pub old_bills_count: Option<i64>,
    pub open_bills_count: Option<i64>,
    pub held_orders_left_open: Option<i64>,
    pub held_orders_left_open_total_minor: Option<i64>,
    pub opened_while_another_open: bool,
    pub verification: String,
    pub spot_views: Vec<SpotViewLineView>,
    /// The till's sales by who served them ("Sales by person"); empty unless
    /// someone on this till was picked at checkout.
    pub by_person: Vec<TillPersonLineView>,
}

/// One person's share of a till's sold sales on the Z report.
#[frb(mirror(TillPersonLineView))]
pub struct _TillPersonLineView {
    /// `None` for sales with nobody on them (an old row).
    pub person_id: Option<String>,
    /// From the teller rows (or the server's report); "—" when unknown.
    pub name: String,
    pub order_count: i64,
    pub total_minor: i64,
    pub tips_minor: i64,
}

#[frb(mirror(TillStatsView))]
pub struct _TillStatsView {
    pub sales_minor: i64,
    pub order_count: i64,
}

#[frb(mirror(TillElsewhereView))]
pub struct _TillElsewhereView {
    pub till_id: String,
    pub device_code: Option<String>,
    pub device_label: Option<String>,
    pub opened_at: String,
    /// `server` | `lan`.
    pub source: String,
}

#[frb(mirror(OpenTillOutcome))]
pub struct _OpenTillOutcome {
    pub till: Option<TillView>,
    pub verification: String,
    pub open_elsewhere: Option<TillElsewhereView>,
    /// Nothing new was opened: this person's till here was already open, and
    /// `till` is that till. The app words it; it is never a second till.
    pub already_open: bool,
}

#[frb(mirror(OpenBillsNoticeView))]
pub struct _OpenBillsNoticeView {
    pub open_bills_count: i64,
    pub open_bills_amount_minor: i64,
    pub oldest_opened_at: Option<String>,
    pub old_bills_count: i64,
    pub old_bill_hours: i64,
    pub seated_tables_count: i64,
    pub since: Option<String>,
}

#[frb(mirror(ReconciliationInput))]
pub struct _ReconciliationInput {
    pub method: String,
    /// `checked` | `disagreed`.
    pub status: String,
    pub declared_amount_minor: Option<i64>,
    pub note: Option<String>,
}

#[frb(mirror(CloseTillMethodView))]
pub struct _CloseTillMethodView {
    pub method: String,
    pub label: String,
    pub is_cash: bool,
    pub system_total_minor: i64,
    pub order_count: i64,
}

#[frb(mirror(LastTillWarningView))]
pub struct _LastTillWarningView {
    pub open_bills_count: i64,
    pub open_bills_amount_minor: i64,
    pub seated_tables_count: i64,
}

#[frb(mirror(CloseTillPreviewView))]
pub struct _CloseTillPreviewView {
    pub till: TillView,
    pub expected_cash_minor: i64,
    pub methods: Vec<CloseTillMethodView>,
    pub last_till_warning: Option<LastTillWarningView>,
    pub from_server: bool,
    pub figures_hidden: bool,
}

#[frb(mirror(ReconciliationLineView))]
pub struct _ReconciliationLineView {
    pub method: String,
    pub label: String,
    pub is_cash: bool,
    pub system_total_minor: i64,
    pub status: String,
    pub declared_amount_minor: Option<i64>,
    pub note: Option<String>,
    pub changed_after_close: bool,
}

#[frb(mirror(CloseTillOutcomeView))]
pub struct _CloseTillOutcomeView {
    pub queued: bool,
    pub reconciliation: Vec<ReconciliationLineView>,
    pub last_till_warning: Option<LastTillWarningView>,
}

#[frb(mirror(BranchOpenTillView))]
pub struct _BranchOpenTillView {
    pub till_id: String,
    pub teller_id: String,
    pub teller_name: String,
    pub device_code: Option<String>,
    pub device_label: Option<String>,
    pub opened_at: String,
    pub is_this_device: bool,
    /// `server` | `lan` | `both`.
    pub source: String,
}

impl MadarBridge {
    // session / open
    pub fn current_till(&self) -> Result<Option<TillView>, MadarError> {
        self.inner.current_till().map_err(MadarError::from)
    }

    /// Whether the shell must wall this device to the open-till screen, with
    /// the reason and what to do next. Sync + offline-safe.
    #[frb(sync)]
    pub fn till_lock(&self) -> TillLockView {
        self.inner.till_lock()
    }

    /// The signed-in person's OWN open till on THIS device, or `None` — the
    /// one answer to "is a till open here?" that `app_route` and `till_lock`
    /// decide from. Sync + local, so the shell reads it in the same pass as
    /// those two and every screen reads the shell, never its own copy.
    #[frb(sync)]
    pub fn own_open_till(&self) -> Option<TillView> {
        self.inner.own_open_till()
    }

    pub async fn check_till_elsewhere(&self) -> Result<Option<TillElsewhereView>, MadarError> {
        self.inner
            .check_till_elsewhere()
            .await
            .map_err(MadarError::from)
    }

    pub fn suggested_opening_cash_minor(&self) -> Result<i64, MadarError> {
        self.inner
            .suggested_opening_cash_minor()
            .map_err(MadarError::from)
    }

    /// The drawer's last declared close (0 included), or none when the
    /// suggestion is only the standard float: a different opening needs a
    /// reason only against THIS.
    pub fn opening_cash_carryover_minor(&self) -> Result<Option<i64>, MadarError> {
        self.inner
            .opening_cash_carryover_minor()
            .map_err(MadarError::from)
    }

    /// Record a press of the till's own "Open drawer" button (who, when, which
    /// till); call it before kicking the drawer.
    pub fn record_drawer_open(&self) -> Result<(), MadarError> {
        self.inner.record_drawer_open().map_err(MadarError::from)
    }

    pub async fn open_till(
        &self,
        opening_cash_minor: i64,
        opening_reason: Option<String>,
    ) -> Result<OpenTillOutcome, MadarError> {
        self.inner
            .open_till(opening_cash_minor, opening_reason)
            .await
            .map_err(MadarError::from)
    }

    pub async fn refresh_till(&self) -> Result<Option<TillView>, MadarError> {
        self.inner.refresh_till().await.map_err(MadarError::from)
    }

    /// `None` when no bills are open.
    pub async fn open_bills_notice(&self) -> Result<Option<OpenBillsNoticeView>, MadarError> {
        self.inner
            .open_bills_notice()
            .await
            .map_err(MadarError::from)
    }

    // cash
    pub async fn record_cash_movement(
        &self,
        amount_minor: i64,
        note: String,
        kind: Option<String>,
        corrects: Option<String>,
    ) -> Result<CashMovementView, MadarError> {
        self.inner
            .record_cash_movement(amount_minor, note, kind, corrects)
            .await
            .map_err(MadarError::from)
    }

    /// A pay-out from the cash sheet saying what it was for (owner,
    /// 2026-12-12): `payout_type` is a `payout_types()` key; `item` (stock
    /// purchase only, optional) a `payout_items()` id; `advance_to` tags it
    /// as an employee's expense advance. `amount_minor` is positive. Labels
    /// only: nothing touches stock, cost or the drawer figures.
    pub async fn record_pay_out(
        &self,
        amount_minor: i64,
        note: String,
        payout_type: String,
        item: Option<String>,
        advance_to: Option<String>,
    ) -> Result<CashMovementView, MadarError> {
        self.inner
            .record_pay_out(amount_minor, note, payout_type, item, advance_to)
            .await
            .map_err(MadarError::from)
    }

    /// How a movement line reads (Z report, movement list): a typed pay-out
    /// leads with its type and item, then its note; anything else reads as it
    /// always did (the note, else who moved it).
    #[frb(sync)]
    pub fn cash_line_label(
        &self,
        payout_type: Option<String>,
        item: Option<String>,
        note: String,
        moved_by_name: String,
    ) -> String {
        self.inner
            .cash_line_label(payout_type, item, note, moved_by_name)
    }

    /// The pay-out types, in the sheet's order, in the till's language.
    #[frb(sync)]
    pub fn payout_types(&self) -> Vec<PayoutTypeView> {
        self.inner.payout_types()
    }

    /// The branch's inventory items matching `query` (offline): what a stock
    /// purchase may name.
    #[frb(sync)]
    pub fn payout_items(&self, query: String) -> Result<Vec<PayoutItemView>, MadarError> {
        self.inner.payout_items(query).map_err(MadarError::from)
    }

    /// Asks the server what the person signed in may fix on this till's
    /// pay-outs and keeps the answer. `opened`: a person just opened the list
    /// (always asks); otherwise only when a sent pay-out has no answer yet.
    /// True when the list should be read again. Never an error: the list does
    /// not depend on it.
    pub async fn refresh_payout_fixes(&self, till_id: String, opened: bool) -> bool {
        self.inner.refresh_payout_fixes(till_id, opened).await
    }

    /// Whether Save has something to send. After a Save with no answer that is
    /// so for what the sheet opened with too.
    #[frb(sync)]
    pub fn payout_fix_ready(
        &self,
        movement_id: String,
        seen: PayoutFields,
        want: PayoutFields,
    ) -> bool {
        self.inner.payout_fix_ready(movement_id, seen, want)
    }

    /// Fix a pay-out: what changed between what the person `seen` and `want`.
    /// Online only; pressing Save again after no answer is the same fix.
    pub async fn fix_payout(
        &self,
        till_id: String,
        movement_id: String,
        seen: PayoutFields,
        want: PayoutFields,
    ) -> Result<PayoutFixOutcome, MadarError> {
        self.inner
            .fix_payout(till_id, movement_id, seen, want)
            .await
            .map_err(MadarError::from)
    }

    /// Cancel a pay-out that never happened, saying why. Online only.
    pub async fn cancel_payout(
        &self,
        till_id: String,
        movement_id: String,
        reason: String,
    ) -> Result<PayoutFixOutcome, MadarError> {
        self.inner
            .cancel_payout(till_id, movement_id, reason)
            .await
            .map_err(MadarError::from)
    }

    /// Every fix and cancel of a pay-out, oldest first (the server's).
    pub async fn payout_history(
        &self,
        till_id: String,
        movement_id: String,
    ) -> Result<Vec<PayoutEditView>, MadarError> {
        self.inner
            .payout_history(till_id, movement_id)
            .await
            .map_err(MadarError::from)
    }

    /// A pay-out handed to an employee for shop purchases: their expense
    /// advance in Dawam, never deducted (AV-8). `amount_minor` is positive.
    pub async fn record_expense_advance(
        &self,
        amount_minor: i64,
        note: String,
        person: String,
    ) -> Result<CashMovementView, MadarError> {
        self.inner
            .record_expense_advance(amount_minor, note, person)
            .await
            .map_err(MadarError::from)
    }

    /// What to tell the teller about pay-outs sent since the last ask: an
    /// expense-advance tag the server refused, the pay-out itself kept (D10).
    /// Each sentence in the till's language, said once. Local; no network.
    #[frb(sync)]
    pub fn take_pay_out_notices(&self) -> Vec<String> {
        self.inner.take_pay_out_notices()
    }

    /// Dawam is on for this org: the till offers "Clock in/out" and the
    /// pay-out's "Expense advance to" (minor #40). True until the server said
    /// otherwise at sign-in. Local; no network.
    #[frb(sync)]
    pub fn till_dawam_on(&self) -> bool {
        self.inner.till_dawam_on()
    }

    /// This branch's staff, for the expense-advance picker (the last list offline).
    pub async fn branch_people(&self) -> Result<Vec<BranchPersonView>, MadarError> {
        self.inner.branch_people().await.map_err(MadarError::from)
    }

    /// A dead or forgotten phone: clock in or out with the till PIN (CL-13).
    pub async fn till_punch(&self, pin: String) -> Result<TillPunchView, MadarError> {
        self.inner.till_punch(pin).await.map_err(MadarError::from)
    }

    pub async fn list_cash_movements(&self) -> Result<Vec<CashMovementView>, MadarError> {
        self.inner
            .list_cash_movements()
            .await
            .map_err(MadarError::from)
    }

    // close / reconciliation
    pub async fn close_till_preview(&self) -> Result<CloseTillPreviewView, MadarError> {
        self.inner
            .close_till_preview_checked()
            .await
            .map_err(MadarError::from)
    }

    pub async fn close_till(
        &self,
        closing_cash_minor: i64,
        cash_note: Option<String>,
        reconciliation: Vec<ReconciliationInput>,
        leave_held_open: bool,
    ) -> Result<CloseTillOutcomeView, MadarError> {
        self.inner
            .close_till_confirmed(
                closing_cash_minor,
                cash_note,
                reconciliation,
                leave_held_open,
            )
            .await
            .map_err(MadarError::from)
    }

    /// The held-orders warning a close shows first: every order still parked
    /// on this device (and the counter cart), with names and totals. Local.
    #[frb(sync)]
    pub fn close_preflight(&self) -> ClosePreflightView {
        self.inner.close_preflight()
    }

    /// What the till shows once it is closed (Release D, A1): `"show"` (the Z
    /// report sheet, as always) or `"hide"` ("Till closed" and the teller's
    /// own count only). The signed-in person's own rule, else the branch's,
    /// else show; the person who closes decides. Local; no network.
    #[frb(sync)]
    pub fn till_close_report(&self) -> String {
        self.inner.till_close_report()
    }

    pub async fn force_close_till(
        &self,
        till_id: String,
        reason: String,
    ) -> Result<(), MadarError> {
        self.inner
            .force_close_till(till_id, reason)
            .await
            .map_err(MadarError::from)
    }

    /// The same with a manager's PIN, for someone who may not do it alone.
    pub async fn force_close_till_approved(
        &self,
        till_id: String,
        reason: String,
        approval: Option<ApprovalView>,
    ) -> Result<(), MadarError> {
        self.inner
            .force_close_till_approved(till_id, reason, approval)
            .await
            .map_err(MadarError::from)
    }

    pub async fn till_report(&self) -> Result<TillReportView, MadarError> {
        self.inner
            .till_report_checked()
            .await
            .map_err(MadarError::from)
    }

    pub async fn till_report_for(&self, till_id: String) -> Result<TillReportView, MadarError> {
        self.inner
            .till_report_for_checked(till_id)
            .await
            .map_err(MadarError::from)
    }

    // lists
    pub async fn list_tills(&self) -> Result<Vec<TillSummaryView>, MadarError> {
        self.inner.list_tills().await.map_err(MadarError::from)
    }

    pub async fn branch_open_tills(&self) -> Result<Vec<BranchOpenTillView>, MadarError> {
        self.inner
            .branch_open_tills()
            .await
            .map_err(MadarError::from)
    }

    /// The shift totals of the PAST ORDERS screen (owner decision 3: that
    /// screen is never gated). Every other surface uses
    /// [`Self::till_stats_checked`].
    pub fn till_stats(&self, orders: Vec<OrderSummaryView>) -> TillStatsView {
        self.inner.till_stats(orders)
    }

    /// The shift totals as the signed-in person may see them: refused
    /// (`Forbidden`) without `till.cash_spot_check`, the one check the report
    /// and the close preview go through.
    pub fn till_stats_checked(
        &self,
        orders: Vec<OrderSummaryView>,
    ) -> Result<TillStatsView, MadarError> {
        self.inner
            .till_stats_checked(orders)
            .map_err(MadarError::from)
    }

    // payment methods
    pub fn available_payment_methods(&self) -> Result<Vec<PaymentMethodView>, MadarError> {
        self.inner
            .available_payment_methods()
            .map_err(MadarError::from)
    }

    // device
    #[frb(sync)]
    pub fn device_id(&self) -> String {
        self.inner.device_id()
    }
}

pub use madar_core::till_dawam::{BranchPersonView, TillPunchView};

/// Someone at this branch, for the expense-advance picker.
#[frb(mirror(BranchPersonView))]
pub struct _BranchPersonView {
    pub employee_id: String,
    pub name: String,
}

/// What a till PIN punch did, worded by the core.
#[frb(mirror(TillPunchView))]
pub struct _TillPunchView {
    pub name: String,
    /// `in` · `out`
    pub punched: String,
    pub message: String,
}
