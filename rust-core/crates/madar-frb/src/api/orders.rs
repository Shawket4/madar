//! Orders domain — checkout + order history reads/void, delegated to
//! madar-core. Mirrors the order view DTOs (`orders.rs`) and the
//! checkout/receipt DTOs (`checkout.rs`); binding code only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;

pub use madar_core::checkout::{
    CashQuickTenderView, CheckoutInput, CheckoutSplit, ReceiptDealView, ReceiptLineView,
    ReceiptModifierView, ReceiptPartView, ReceiptPaymentView, ReceiptView,
    ReceiptVoidedLineView, ReceiptVoidedView, TenderSummaryView,
};
pub use madar_core::orders::{
    OrderDetailLineView, OrderDetailView, OrderRefundsView, OrderSearchPage, OrderSummaryView,
    RefundLinePick, RefundLineView, RefundView, RefundableLineView, TillRefundsView,
};

/// One line of a sale as the refund sheet offers it.
#[frb(mirror(RefundableLineView))]
pub struct _RefundableLineView {
    pub order_item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub sold_qty: i32,
    /// Units not yet named by an earlier refund.
    pub refundable_qty: i32,
    /// One unit's share of the line total, minor units.
    pub unit_share_minor: i64,
}

/// A line picked on the refund sheet.
#[frb(mirror(RefundLinePick))]
pub struct _RefundLinePick {
    pub order_item_id: String,
    pub qty: i32,
}

/// What has already been given back against one sale.
#[frb(mirror(OrderRefundsView))]
pub struct _OrderRefundsView {
    pub order_id: String,
    /// The sale's own status — `voided` means there is nothing left to refund.
    pub order_status: String,
    pub total_minor: i64,
    pub refunded_minor: i64,
    /// The cash slice of it — what actually left a drawer.
    pub refunded_cash_minor: i64,
    /// What may still be given back. The server's arithmetic, not the till's.
    pub refundable_remaining_minor: i64,
    /// What a voided sale still holds; it goes back as one refund of exactly
    /// this. Zero on every other sale.
    pub still_held_minor: i64,
    pub refunds: Vec<RefundView>,
}

/// Every refund issued during one shift — the Z-report's line.
#[frb(mirror(TillRefundsView))]
pub struct _TillRefundsView {
    pub till_id: String,
    pub refund_count: i64,
    pub refunded_minor: i64,
    /// What left the drawer. The rest went back the way it came.
    pub refunded_cash_minor: i64,
    pub refunds: Vec<RefundView>,
}

/// One refund, as a receipt row.
#[frb(mirror(RefundView))]
pub struct _RefundView {
    pub id: String,
    pub order_id: String,
    pub amount_minor: i64,
    pub method: String,
    /// `true` when it left the drawer.
    pub is_cash: bool,
    /// `customer_request` | `wrong_order` | `quality_issue` | `other`.
    pub reason: String,
    pub note: Option<String>,
    pub issued_at: String,
    pub issued_by_name: String,
    /// Empty is not "no items" — it is "the whole sale".
    pub lines: Vec<RefundLineView>,
    /// Still in the outbox: the money went back, the server has not heard.
    pub queued: bool,
    /// `refund` | `void`: items voided on the paid sale.
    pub kind: String,
    /// What the rows of one press share, when it went back several ways.
    pub act_id: Option<String>,
    /// The guest's tip in the amount.
    pub tip_minor: i64,
}

#[frb(mirror(RefundLineView))]
pub struct _RefundLineView {
    pub order_item_id: String,
    pub item_name: String,
    pub qty: i32,
    pub amount_minor: i64,
    pub restocked: bool,
}

// ── checkout / receipt DTO mirrors (madar-core/src/checkout.rs) ─────────────

/// A priced modifier on a receipt line (an addon or a chosen optional).
#[frb(mirror(ReceiptModifierView))]
pub struct _ReceiptModifierView {
    pub name: String,
    pub price_minor: i64,
}

/// One line on the receipt the host shows after placing an order.
#[frb(mirror(ReceiptLineView))]
pub struct _ReceiptLineView {
    pub name: String,
    pub qty: i64,
    /// Size variant ("(Large)"), printed inline after the name when present.
    pub size_label: Option<String>,
    pub line_total_minor: i64,
    pub reward_label: Option<String>,
    /// "Staff drink" when the pool comped this line: it shows at its NORMAL
    /// price, then this label as a line discount of `staff_comp_minor`.
    pub staff_label: Option<String>,
    pub staff_comp_minor: i64,
    pub addons: Vec<ReceiptModifierView>,
    pub optionals: Vec<ReceiptModifierView>,
    /// `"item"` or `"combo"`: a combo prints `n × <name> …… n×P`, then its
    /// items indented.
    pub kind: String,
    /// One unit before its extras (a combo's P).
    pub unit_price_minor: i64,
    pub parts: Vec<ReceiptPartView>,
    /// What a deal took off this line; the line prints at its normal price.
    pub deal_minor: i64,
    /// The line's own note, printed under it (never its kitchen-only note).
    pub note: Option<String>,
}

/// One item of a combo on the receipt (whole-line figures).
#[frb(mirror(ReceiptPartView))]
pub struct _ReceiptPartView {
    pub name: String,
    pub qty: i64,
    pub size_label: Option<String>,
    pub slot_name: Option<String>,
    pub surcharge_minor: i64,
    pub addons: Vec<ReceiptModifierView>,
    pub optionals: Vec<ReceiptModifierView>,
    /// This item's own note, printed under it.
    pub note: Option<String>,
}

/// A deal row, printed under the subtotal.
#[frb(mirror(ReceiptDealView))]
pub struct _ReceiptDealView {
    pub name: String,
    pub discount_minor: i64,
}

/// The order confirmation / receipt summary.
#[frb(mirror(ReceiptView))]
pub struct _ReceiptView {
    /// Client-generated order id (the outbox idempotency key).
    pub local_order_id: String,
    /// Human order number (server-assigned); `None` for a freshly-queued sale.
    pub order_number: Option<i64>,
    /// What people read: `36B-12` (device code + per-device number).
    pub display_number: String,
    /// Cross-channel order reference (e.g. delivery ticket id), printed when set.
    pub order_ref: Option<String>,
    /// `true` when the order is voided — prints a `*** VOIDED ***` stamp.
    pub is_voided: bool,
    pub lines: Vec<ReceiptLineView>,
    /// Localized payment-method label for display.
    pub payment_label: String,
    pub subtotal_minor: i64,
    /// Discount applied before tax (0 when none).
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub service_charge_minor: i64,
    /// Prices already contained the tax: "Prices include VAT", tax as included.
    pub tax_inclusive: bool,
    /// The rate THIS bill was taxed at, frozen at ring-up (`0.14` = 14%) — a
    /// reprint shows this, never today's policy.
    pub tax_rate: f64,
    /// A service charge removed from this table's bill, and by whom.
    pub service_charge_waived_minor: i64,
    pub service_charge_waived_by_name: Option<String>,
    /// Delivery fee (0 for dine-in).
    pub delivery_fee_minor: i64,
    pub total_minor: i64,
    /// Gratuity added on top of the total (0 when none).
    pub tip_minor: i64,
    pub amount_tendered_minor: i64,
    pub change_minor: i64,
    pub is_cash: bool,
    /// Customer name (dine-in pickup or delivery); printed when present.
    pub customer_name: Option<String>,
    /// Teller who rang the sale; printed in the footer when present.
    pub teller_name: Option<String>,
    /// Who was picked as serving at checkout; printed as "Served by" in place
    /// of the teller. `None` on a branch that does not ask.
    pub served_by_name: Option<String>,
    /// Delivery block — populated only for delivery orders.
    pub is_delivery: bool,
    pub delivery_channel: Option<String>,
    pub customer_phone: Option<String>,
    pub delivery_address: Option<String>,
    pub delivery_zone: Option<String>,
    pub delivery_ref: Option<String>,
    pub payment_hint: Option<String>,
    pub delivery_notes: Option<String>,
    /// The order's note, printed once under the items.
    pub note: Option<String>,
    /// `true` while the order is still queued (offline); `false` once sent.
    pub queued_offline: bool,
    pub created_at: String,
    /// Every tender of a split sale; empty for a single payment.
    pub payments: Vec<ReceiptPaymentView>,
    /// A sale whose rewards the server recorded without points, said for the teller.
    pub loyalty_notice: Option<String>,
    /// After a sale with staff drinks: how the pool stands, or that this server
    /// does not support free staff drinks yet. For the done card; never printed.
    pub staff_notice: Option<String>,
    /// The deals on the order; `subtotal_minor` is net of them.
    pub deals: Vec<ReceiptDealView>,
    /// `takeaway` | `dine_in`, printed on the receipt; `None` prints nothing.
    pub service_mode: Option<String>,
    /// Items voided on the paid sale, under its total; none when there were
    /// none.
    pub voided: Option<ReceiptVoidedView>,
}

/// What was voided on a paid sale, on its receipt.
#[frb(mirror(ReceiptVoidedView))]
pub struct _ReceiptVoidedView {
    pub lines: Vec<ReceiptVoidedLineView>,
    /// The guest's tip that went back with them.
    pub tip_minor: i64,
    /// By way of paying, the tip in it.
    pub ways: Vec<ReceiptPaymentView>,
    pub total_left_minor: i64,
}

#[frb(mirror(ReceiptVoidedLineView))]
pub struct _ReceiptVoidedLineView {
    pub name: String,
    pub qty: i64,
    pub amount_minor: i64,
}

/// One tender on a split receipt.
#[frb(mirror(ReceiptPaymentView))]
pub struct _ReceiptPaymentView {
    pub label: String,
    pub amount_minor: i64,
}

/// One round-note button beside Exact on the cash tender.
#[frb(mirror(CashQuickTenderView))]
pub struct _CashQuickTenderView {
    pub amount_minor: i64,
    /// The note as a person says it: `200`, never `200.00`.
    pub label: String,
}

/// The tender screen's figures.
#[frb(mirror(TenderSummaryView))]
pub struct _TenderSummaryView {
    pub charge_total_minor: i64,
    pub due_cash_minor: i64,
    pub change_minor: i64,
    pub short_minor: i64,
    pub split_allocated_minor: i64,
    pub split_remaining_minor: i64,
    pub due_label_key: String,
    pub due_is_subtotal: bool,
    pub shows_change: bool,
}

/// One leg of a split payment (a method + the amount paid on it).
#[frb(mirror(CheckoutSplit))]
pub struct _CheckoutSplit {
    pub payment_method_id: String,
    pub amount_minor: i64,
}

/// Everything the tender screen collects for a checkout.
#[frb(mirror(CheckoutInput))]
pub struct _CheckoutInput {
    /// The (primary) payment method id.
    pub payment_method_id: String,
    /// Cash handed over (for change); 0 / ignored for non-cash.
    pub amount_tendered_minor: i64,
    /// Gratuity on top of the total (0 = none).
    pub tip_minor: i64,
    /// Which method the tip is paid on (defaults to the order method).
    pub tip_payment_method_id: Option<String>,
    pub customer_name: Option<String>,
    pub notes: Option<String>,
    /// Per-method split legs (empty = single payment).
    pub splits: Vec<CheckoutSplit>,
    /// The member spending a balance on this sale, when rewards are applied.
    pub loyalty_customer_id: Option<String>,
    /// Rewards covering lines of the cart. The till says WHICH lines; the
    /// server prices them and checks the balance.
    pub loyalty_redemptions: Vec<CheckoutRedemption>,
    /// Drinking in, so no cup, lid or straw comes off stock. Never moves a
    /// total — the service charge stays tied to a table.
    pub dine_in: bool,
    /// A manual customer attached to the sale.
    pub customer_id: Option<String>,
    /// Who was picked as serving ("Who's serving?"), on a branch that asks.
    /// Attribution only; required there, optional elsewhere.
    pub sold_by: Option<String>,
    /// The sale split across the people who served it ("Split by item"):
    /// the teller's answer as the Charge sheet holds it. `None`: the sale is
    /// `sold_by`'s. The core refuses a split that is not whole.
    pub serve_split: Option<ServeDraft>,
}

pub use madar_core::serve_split::{
    ServeDraft, ServeDraftLine, ServeLine, ServeLineView, ServePersonView, ServeSplitView,
    ServeTip, ServeTipView, ServeUnits, ServeUnitsView,
};

/// One line of the sale being charged, as "Split by item" lists it.
#[frb(mirror(ServeLine))]
pub struct _ServeLine {
    /// What names the line on its own path: a cart line's key, a bill line's
    /// id, an online order's line position.
    pub key: String,
    pub name: String,
    pub size_label: Option<String>,
    /// Its units (a combo: how many combos).
    pub qty: i64,
    /// What the line adds to the subtotal.
    pub value_minor: i64,
}

/// Units of a line given to one person.
#[frb(mirror(ServeUnits))]
pub struct _ServeUnits {
    pub user_id: String,
    pub units: i64,
}

/// One line of the teller's answer.
#[frb(mirror(ServeDraftLine))]
pub struct _ServeDraftLine {
    pub key: String,
    /// Who has its units so far. A person at 0 units is an open counter.
    pub served_by: Vec<ServeUnits>,
}

/// One person's part of the tip.
#[frb(mirror(ServeTip))]
pub struct _ServeTip {
    pub user_id: String,
    pub amount_minor: i64,
}

/// The teller's answer so far: who has which units, and the tip by person
/// once the teller changed it. The sheet holds it and hands it back on every
/// call; the core keeps none of it.
#[frb(mirror(ServeDraft))]
pub struct _ServeDraft {
    pub lines: Vec<ServeDraftLine>,
    /// Empty: the tip follows the items (the pre-fill).
    pub tips: Vec<ServeTip>,
}

/// A person's units on a line, named.
#[frb(mirror(ServeUnitsView))]
pub struct _ServeUnitsView {
    pub user_id: String,
    pub name: String,
    pub units: i64,
}

/// One line of the split view.
#[frb(mirror(ServeLineView))]
pub struct _ServeLineView {
    pub key: String,
    pub name: String,
    pub size_label: Option<String>,
    pub qty: i64,
    pub value_minor: i64,
    /// Who has its units, in the order the teller gave them.
    pub served_by: Vec<ServeUnitsView>,
    /// Units still without a person.
    pub unassigned: i64,
}

/// One person of the split and what they have.
#[frb(mirror(ServePersonView))]
pub struct _ServePersonView {
    pub user_id: String,
    pub name: String,
    pub units: i64,
    /// What their units are worth.
    pub value_minor: i64,
}

/// One person's part of the tip, named.
#[frb(mirror(ServeTipView))]
pub struct _ServeTipView {
    pub user_id: String,
    pub name: String,
    pub amount_minor: i64,
}

/// What the Charge sheet's "Split by item" view shows.
#[frb(mirror(ServeSplitView))]
pub struct _ServeSplitView {
    pub lines: Vec<ServeLineView>,
    /// The people who have units, largest first.
    pub people: Vec<ServePersonView>,
    /// Units still without a person, over the whole sale.
    pub unassigned_units: i64,
    /// Every unit of every line has a person.
    pub whole: bool,
    /// More than one person has units.
    pub split: bool,
    /// The person with the largest share (what the sale's `sold_by` is).
    pub lead: Option<String>,
    pub tip_minor: i64,
    /// The tip row: present when the sale is split AND has a tip.
    pub tips: Vec<ServeTipView>,
    /// The tip less what the row gives out: 0 when it adds up.
    pub tips_left_minor: i64,
    /// The tender may open: whole, and a shown tip row adds up.
    pub ready: bool,
}

pub use madar_core::teller_pick::{PickMode, PickPerson, TellerPick};

/// How the "Who's serving?" section lays its people out.
#[frb(mirror(PickMode))]
pub enum _PickMode {
    /// Clocked-in people first; the rest behind "+N more".
    Focused,
    /// Everyone at once.
    All,
}

/// One person who can ring sales here.
#[frb(mirror(PickPerson))]
pub struct _PickPerson {
    pub user_id: String,
    pub name: String,
    /// Their Dawam clock-in at this branch (RFC 3339) while clocked in.
    pub on_shift_since: Option<String>,
}

/// What the Charge sheet (and the handover sheet) shows.
#[frb(mirror(TellerPick))]
pub struct _TellerPick {
    /// A counter sale or a bill is asked at Charge: no tender until someone
    /// is picked.
    pub required: bool,
    /// An online order charged here is asked at Charge.
    pub required_online: bool,
    /// Counter sales and dine-in rounds are named when they are handed over
    /// (the order flow's handover sheet), not at Charge.
    pub at_handover: bool,
    pub mode: PickMode,
    /// Focused: the people on shift; All: everyone.
    pub primary: Vec<PickPerson>,
    /// Focused: everyone else who can ring sales; All: empty.
    pub more: Vec<PickPerson>,
}

pub use madar_core::checkout::CheckoutRedemption;

/// One reward applied to one cart line.
#[frb(mirror(CheckoutRedemption))]
pub struct _CheckoutRedemption {
    /// Index into the cart's lines, in the order the cart lists them. The CART
    /// path only.
    pub item_index: u32,
    /// `open_ticket_items.id`, for a ticket settle — the server resolves it to
    /// a position, because only the server knows the order it flattens a
    /// ticket's rounds into.
    pub ticket_line_id: Option<String>,
    /// How many of that line's units the reward covers.
    pub units: i32,
    /// The stamp track (2-4) that pays; `None` = track 1.
    pub track: Option<u32>,
    /// The member's birthday gift rather than a reward (one unit, no balance).
    pub gift: bool,
}

// ── order view mirrors (madar-core/src/orders.rs) ───────────────────────────

/// One order row for the history list (+ a totals detail).
#[frb(mirror(OrderSummaryView))]
pub struct _OrderSummaryView {
    /// Server id, or the client order uuid while queued.
    pub id: String,
    /// `None` until the server assigns it (queued orders have no number yet).
    pub order_number: Option<i32>,
    pub subtotal_minor: i64,
    pub tax_minor: i64,
    pub total_minor: i64,
    /// Raw payment-method name as recorded on the order.
    pub payment_label: String,
    /// Server status (`completed`/`voided`/…), or `queued`/`failed` for unsynced.
    pub status: String,
    pub created_at: String,
    /// `true` while the order is still in the outbox (not yet on the server).
    pub queued: bool,
    /// Teller who rang the order; `None` for queued orders.
    pub teller_name: Option<String>,
    /// Who was picked as serving at checkout, queued or synced; `None` where
    /// nobody was picked.
    pub sold_by_name: Option<String>,
    /// Order origin: `dine_in` / `delivery` / … — drives the type filter.
    pub order_type: String,
    /// Optional customer name shown as a muted chip in the history row.
    pub customer_name: Option<String>,
    /// Rung against a catalogue that has since moved — only possible for a
    /// sale made OFFLINE, since a live sale is priced by the server.
    pub price_flagged: bool,
    /// Optional human order ref (server-assigned) shown under the order number.
    pub order_ref: Option<String>,
    pub display_number: String,
    /// The part of it voided since, tips apart; `None` when none was, or when
    /// this device does not know.
    pub voided_minor: Option<i64>,
    /// The same for what was refunded.
    pub refunded_minor: Option<i64>,
}

/// One line of a fetched order (item + its chosen modifiers).
#[frb(mirror(OrderDetailLineView))]
pub struct _OrderDetailLineView {
    pub name: String,
    pub qty: i64,
    pub size_label: Option<String>,
    /// What the line adds to the bill, its add-ons included: an item at its
    /// normal price (a deal is its own row), a combo part with its add-ons.
    pub line_total_minor: i64,
    /// Add-ons ("Oat milk ×2"), each with what it adds for the whole line.
    pub addons: Vec<ReceiptModifierView>,
    /// Optional fields, each with what it adds for the whole line.
    pub optionals: Vec<ReceiptModifierView>,
    /// `"item"`, `"combo"` (its parts follow) or `"combo_part"` (indented).
    pub kind: String,
}

/// A fetched order with its lines — drives the history detail + reprint.
#[frb(mirror(OrderDetailView))]
pub struct _OrderDetailView {
    pub id: String,
    pub order_number: Option<i32>,
    pub status: String,
    pub payment_label: String,
    /// The server's subtotal, net of the deals.
    pub subtotal_minor: i64,
    /// The lines at their normal prices (subtotal + the deals): the row the
    /// deal rows sit under.
    pub gross_subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub total_minor: i64,
    pub created_at: String,
    pub lines: Vec<OrderDetailLineView>,
    /// Each deal on the bill, `<name> −discount`.
    pub deals: Vec<ReceiptDealView>,
}

/// A page of all-orders search results (history lookup across shifts).
#[frb(mirror(OrderSearchPage))]
pub struct _OrderSearchPage {
    pub orders: Vec<OrderSummaryView>,
    /// 1-based page just returned.
    pub page: u32,
    /// Total matching orders on the server.
    pub total: u32,
    /// Whether a further page exists.
    pub has_more: bool,
}

// ── delegation ───────────────────────────────────────────────────────────────

impl MadarBridge {
    /// Place the current cart as an order: price it (client-authoritative),
    /// queue an idempotent `create_order` command, clear the cart, and try to
    /// send now. Works offline — the order stays queued and `queued_offline`
    /// is `true` on the receipt until it syncs.
    /// The round notes offered beside Exact: the two smallest that cover the
    /// due (one equal to it included), scaled by the currency's minor digits.
    #[frb(sync)]
    pub fn cash_quick_tenders(&self, due_minor: i64, currency: String) -> Vec<CashQuickTenderView> {
        madar_core::checkout::cash_quick_tenders(due_minor, &currency)
    }

    /// Price the tender in hand: the bar's total (tip included, split or not),
    /// the cash due, change / short, and what a split still has to allocate.
    #[frb(sync)]
    #[allow(
        clippy::too_many_arguments,
        reason = "a bridge signature: changing it means regenerating the bindings"
    )]
    pub fn tender_summary(
        &self,
        due_minor: i64,
        tip_minor: i64,
        tip_is_cash: bool,
        tendered_minor: i64,
        splits: Vec<CheckoutSplit>,
        due_priced: bool,
        adds_on_top: bool,
    ) -> TenderSummaryView {
        let amounts: Vec<i64> = splits.iter().map(|leg| leg.amount_minor).collect();
        madar_core::checkout::tender_summary(
            due_minor,
            tip_minor,
            tip_is_cash,
            tendered_minor,
            &amounts,
            due_priced,
            adds_on_top,
        )
    }

    /// "Rest here": the amount [target]'s leg takes so the split covers the due.
    #[frb(sync)]
    pub fn split_rest_here(&self, due_minor: i64, legs: Vec<CheckoutSplit>, target: String) -> i64 {
        madar_core::checkout::split_rest_here(due_minor, &legs, &target)
    }

    /// The leg a typed amount auto-fills (the only one still open), if any.
    #[frb(sync)]
    pub fn split_auto_fill(
        &self,
        due_minor: i64,
        legs: Vec<CheckoutSplit>,
        typed: Vec<String>,
        typed_id: String,
    ) -> Option<CheckoutSplit> {
        madar_core::checkout::split_auto_fill(due_minor, &legs, &typed, &typed_id)
    }

    pub async fn checkout(
        &self,
        table_id: Option<String>,
        input: CheckoutInput,
    ) -> Result<ReceiptView, MadarError> {
        self.inner
            .checkout(table_id, input)
            .await
            .map_err(MadarError::from)
    }

    /// "Who's serving?" for the Charge sheet: whether this branch asks
    /// (`pick_teller_at_checkout`) and whom to offer — people clocked in
    /// first (Focused) when Dawam's data is good enough, else everyone (All).
    /// Read from the device's own rows; never the network.
    #[frb(sync)]
    pub fn teller_pick(&self) -> TellerPick {
        self.inner.teller_pick()
    }

    /// "Split by item": the lines a counter sale's split runs over, the
    /// cart's (`table_id`: a table's own cart). Local rows only.
    #[frb(sync)]
    pub fn serve_lines_cart(&self, table_id: Option<String>) -> Result<Vec<ServeLine>, MadarError> {
        self.inner
            .serve_lines_cart(table_id)
            .map_err(MadarError::from)
    }

    /// "Split by item": a table bill's live lines. Local rows only.
    #[frb(sync)]
    pub fn serve_lines_ticket(&self, ticket_id: String) -> Vec<ServeLine> {
        self.inner.serve_lines_ticket(ticket_id)
    }

    /// "Split by item": an online order's lines. Local rows only.
    #[frb(sync)]
    pub fn serve_lines_delivery(&self, id: String) -> Vec<ServeLine> {
        self.inner.serve_lines_delivery(id)
    }

    /// What the split view shows for the teller's answer so far: who has
    /// what, what is still without a person, the tip row, and whether the
    /// tender may open (`ready`). The rule is the core's; the sheet only
    /// draws this.
    #[frb(sync)]
    pub fn serve_split_view(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        tip_minor: i64,
    ) -> ServeSplitView {
        self.inner.serve_split_view(lines, draft, tip_minor)
    }

    /// Tap a line with `user_id` active: the whole line is theirs (tapping a
    /// line that already is takes it back).
    #[frb(sync)]
    pub fn serve_split_paint(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        key: String,
        user_id: String,
    ) -> ServeDraft {
        madar_core::serve_split::paint(&lines, &draft, &key, &user_id)
    }

    /// "Rest to <person>": every unit still without a person is theirs.
    #[frb(sync)]
    pub fn serve_split_rest(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        user_id: String,
    ) -> ServeDraft {
        madar_core::serve_split::rest_to(&lines, &draft, &user_id)
    }

    /// A Divide counter: `user_id` has `units` of the line, held between 0
    /// and what the others leave. At 0 the person stays as an open counter
    /// (how another person is added to a divided line).
    #[frb(sync)]
    pub fn serve_split_set_units(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        key: String,
        user_id: String,
        units: i64,
    ) -> ServeDraft {
        madar_core::serve_split::set_units(&lines, &draft, &key, &user_id, units)
    }

    /// Take a person off a divided line.
    #[frb(sync)]
    pub fn serve_split_remove_person(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        key: String,
        user_id: String,
    ) -> ServeDraft {
        madar_core::serve_split::remove_person(&lines, &draft, &key, &user_id)
    }

    /// The tip row: `user_id` gets `amount_minor` (the others keep what they
    /// were shown).
    #[frb(sync)]
    pub fn serve_split_set_tip(
        &self,
        lines: Vec<ServeLine>,
        draft: ServeDraft,
        tip_minor: i64,
        user_id: String,
        amount_minor: i64,
    ) -> ServeDraft {
        madar_core::serve_split::set_tip(&lines, &draft, tip_minor, &user_id, amount_minor)
    }

    /// The current shift's orders — still-queued sales (offline-safe) plus
    /// the server's synced orders when online (best-effort).
    pub async fn list_till_orders(&self) -> Result<Vec<OrderSummaryView>, MadarError> {
        self.inner
            .list_till_orders()
            .await
            .map_err(MadarError::from)
    }

    /// Fetch a synced order's full detail (lines + modifiers) — the expanded
    /// history row. Offline-durable for any order seen online (cached).
    pub async fn order_detail(&self, order_id: String) -> Result<OrderDetailView, MadarError> {
        self.inner
            .order_detail(order_id)
            .await
            .map_err(MadarError::from)
    }

    /// Project a synced order into a ReceiptView (no bytes) — for an on-screen
    /// receipt preview before reprinting. Offline-durable for any order seen online.
    pub async fn order_receipt_view(&self, order_id: String) -> Result<ReceiptView, MadarError> {
        self.inner
            .order_receipt_view(order_id)
            .await
            .map_err(MadarError::from)
    }

    /// A PAST shift's synced orders (history-screen expansion). Live when
    /// online, else the last-synced snapshot.
    pub async fn list_orders_for_till(
        &self,
        till_id: String,
    ) -> Result<Vec<OrderSummaryView>, MadarError> {
        self.inner
            .list_orders_for_till(till_id)
            .await
            .map_err(MadarError::from)
    }

    /// Search the branch's orders ACROSS shifts (history lookup) with optional
    /// filters (status / teller / payment method / from-to dates) + pagination
    /// (50/page, 1-based). Online-only.
    pub async fn search_orders(
        &self,
        status: Option<String>,
        teller_name: Option<String>,
        payment_method: Option<String>,
        from: Option<String>,
        to: Option<String>,
        page: u32,
    ) -> Result<OrderSearchPage, MadarError> {
        self.inner
            .search_orders(status, teller_name, payment_method, from, to, page)
            .await
            .map_err(MadarError::from)
    }

    /// Void a synced order (mistake/refund). Queues an idempotent `void_order`
    /// command and tries to send now; works offline. History reflects it
    /// immediately via the pending-void overlay.
    pub async fn void_order(
        &self,
        order_id: String,
        reason: String,
        note: Option<String>,
        restore_inventory: bool,
    ) -> Result<(), MadarError> {
        self.inner
            .void_order(order_id, reason, note, restore_inventory)
            .await
            .map_err(MadarError::from)
    }

    /// What has already been given back against one sale, and what may still
    /// be. Cached per order, with any refund still in the outbox overlaid, so
    /// a teller offline cannot hand the same money over twice.
    pub async fn list_order_refunds(
        &self,
        order_id: String,
    ) -> Result<OrderRefundsView, MadarError> {
        self.inner
            .list_order_refunds(order_id)
            .await
            .map_err(MadarError::from)
    }

    /// The sale's lines and how many units of each may still be refunded.
    /// Refunded items were served: their stock stays deducted as waste.
    pub async fn refundable_lines(
        &self,
        order_id: String,
    ) -> Result<Vec<RefundableLineView>, MadarError> {
        self.inner
            .refundable_lines(order_id)
            .await
            .map_err(MadarError::from)
    }

    /// Every refund issued during a shift — the Z-report's line, and why the
    /// counted drawer is lighter than the sales say.
    pub async fn list_till_refunds(&self, till_id: String) -> Result<TillRefundsView, MadarError> {
        self.inner
            .list_till_refunds(till_id)
            .await
            .map_err(MadarError::from)
    }

    /// Refund money already taken, against a synced sale.
    ///
    /// NOT a void. Voiding a settled sale tells the books it never happened;
    /// this says it happened and some of the money went back. The till has
    /// been using a void to mean both, which is why no report can say what a
    /// month's refunds came to.
    ///
    /// Refused without an open shift — a refund is cash leaving a drawer.
    /// Queued and replayed like every other write, keyed so two partial
    /// refunds of one sale stay two events.
    pub async fn refund_order(
        &self,
        order_id: String,
        amount_minor: i64,
        method: String,
        reason: String,
        note: Option<String>,
    ) -> Result<(), MadarError> {
        self.inner
            .refund_order(order_id, amount_minor, method, reason, note)
            .await
            .map_err(MadarError::from)
    }
}
