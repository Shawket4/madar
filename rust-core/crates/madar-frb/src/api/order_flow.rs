//! The order flow at the till (paid, preparing, ready, handed over): FRB
//! delegation over `madar_core::order_flow` plus the view mirrors. Binding
//! code only.
//!
//! Nothing here decides anything. The core holds the units (the server's rows
//! with this device's queued work applied), says which are late, which can be
//! handed over or undone, and queues a tap. The host shows them and taps.

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use flutter_rust_bridge::frb;

use crate::api::orders::{ServeDraft, ServeLine};
pub use madar_core::order_flow::{FlowLineView, FlowReceiptQr, FlowSettings, FlowUnitView};
pub use madar_core::serve_pick::ServePickInput;

/// What the handover sheet answered, on a branch that asks "Who's serving?"
/// at the handover: exactly one of the three.
#[frb(mirror(ServePickInput))]
pub struct _ServePickInput {
    /// "Who charged": the person who took the money.
    pub charger: bool,
    /// One person served everything this handover hands over.
    pub person: Option<String>,
    /// Split by item over the unit's lines.
    pub split: Option<ServeDraft>,
}

/// The branch's order-flow settings.
#[frb(mirror(FlowSettings))]
pub struct _FlowSettings {
    /// The branch's switch. Off: no strip, no list.
    pub enabled: bool,
    /// Print the tracking QR on the receipt.
    pub receipt_qr: bool,
    /// Minutes before a waiting order shows as late.
    pub late_after_minutes: i32,
    /// How long the "handed over" toast offers Undo, in seconds.
    pub undo_toast_seconds: i32,
}

/// One thing a customer waits for, as a screen shows it.
#[frb(mirror(FlowUnitView))]
pub struct _FlowUnitView {
    pub id: String,
    /// `counter`, `round` or `online`.
    pub kind: String,
    /// `preparing`, `ready`, `handed_over`, `closed_at_till_close`, `cancelled`.
    pub step: String,
    pub order_id: Option<String>,
    pub open_ticket_id: Option<String>,
    pub delivery_order_id: Option<String>,
    /// What groups a bill's rounds; "close all" names it.
    pub track_token: Option<String>,
    pub order_ref: Option<String>,
    pub order_number: Option<i32>,
    /// The number people say: a counter sale's as its receipt shows it, an
    /// online order's as its bag does (`D42`).
    pub display_number: Option<String>,
    pub customer_name: Option<String>,
    pub table_label: Option<String>,
    pub round_number: Option<i32>,
    pub started_at_ms: i64,
    pub ready_at_ms: Option<i64>,
    pub done_at_ms: Option<i64>,
    pub done_by_name: Option<String>,
    /// An online order that has left for delivery (shown as ready).
    pub on_the_way: bool,
    /// Whole seconds waited: to now while open, to the hand over once done.
    pub waited_seconds: i64,
    /// Waiting longer than the branch's threshold.
    pub late: bool,
    /// One tap hands it over. Never for an online order.
    pub can_hand_over: bool,
    /// Handed over a short while ago: the tap can still be undone.
    pub can_reopen: bool,
    /// A tap made on this device has not reached the server yet.
    pub queued: bool,
    /// The branch asks "Who's serving?" at the handover and this unit's sale
    /// is named there: hand it over through the pick sheet
    /// (`order_flow_hand_over_pick`).
    pub needs_serve_pick: bool,
    /// Who took the money for a counter sale ("Who charged"). `None` for a
    /// round: its bill is whoever charges it.
    pub charger_name: Option<String>,
    /// What it holds, in words ("2× Latte (Large), 1× Cake"); only the Orders
    /// list (`include_recent`) is given it.
    pub items: Option<String>,
    /// The same lines one by one, with their options, add-ons, dose and note
    /// (the handover sheet's rows). Filled where `items` is; empty otherwise.
    pub lines: Vec<FlowLineView>,
    /// The order's own note.
    pub order_note: Option<String>,
}

/// One line of an order on the handover sheet.
#[frb(mirror(FlowLineView))]
pub struct _FlowLineView {
    pub qty: i64,
    pub name: String,
    /// Only a real size.
    pub size_label: Option<String>,
    /// Options, add-ons, swaps and the dose, worded as the receipt words them.
    pub details: Vec<String>,
    pub note: Option<String>,
}

/// The tracking QR a receipt carries.
#[frb(mirror(FlowReceiptQr))]
pub struct _FlowReceiptQr {
    /// "Track your order", in the till's language.
    pub caption: String,
    pub url: String,
    /// The code, one string per row: `#` dark, `.` light.
    pub rows: Vec<String>,
}

impl MadarBridge {
    /// The branch's order-flow settings. Local; no network. The host re-reads
    /// on the `catalog` table tick (the settings row rides it).
    #[frb(sync)]
    pub fn order_flow_settings(&self) -> FlowSettings {
        self.inner.order_flow_settings()
    }

    /// The branch's orders not yet handed over, oldest first; with
    /// `include_recent`, also those handed over recently enough to undo.
    /// Empty while the switch is off. Local; no network. The host re-reads on
    /// the `order_flow` and `delivery` table ticks, and on a slow beat while
    /// any is shown (waits and "late" move with the clock).
    #[frb(sync)]
    pub fn order_flow_units(&self, include_recent: bool) -> Vec<FlowUnitView> {
        self.inner.order_flow_units(include_recent)
    }

    /// The rounds of one bill still waiting, for "close all" right after it is
    /// charged. Local; no network.
    #[frb(sync)]
    pub fn order_flow_open_of_ticket(&self, ticket_id: String) -> Vec<FlowUnitView> {
        self.inner.order_flow_open_of_ticket(&ticket_id)
    }

    /// The tracking QR of a sale's receipt, for the on-screen preview (the
    /// printer draws the same rows). `None` exactly when the receipt prints
    /// none: the branch's order flow or its receipt QR is off, or the sale is
    /// not in the flow. Derived on the till; no network, so a sale rung
    /// offline has it too.
    #[frb(sync)]
    pub fn order_flow_receipt_qr(&self, order_id: String) -> Option<FlowReceiptQr> {
        self.inner.order_flow_receipt_qr(&order_id)
    }

    /// Hand a unit over (one tap). Queued and shown at once; it never waits
    /// on the network.
    pub async fn order_flow_hand_over(&self, unit_id: String) -> Result<(), MadarError> {
        self.inner
            .order_flow_hand_over(unit_id)
            .await
            .map_err(MadarError::from)
    }

    /// Undo a hand over. Queued and shown at once.
    pub async fn order_flow_reopen(&self, unit_id: String) -> Result<(), MadarError> {
        self.inner
            .order_flow_reopen(unit_id)
            .await
            .map_err(MadarError::from)
    }

    /// Hand over every round of one bill in one tap. Queued and shown at once.
    pub async fn order_flow_close_all(&self, track_token: String) -> Result<(), MadarError> {
        self.inner
            .order_flow_close_all(track_token)
            .await
            .map_err(MadarError::from)
    }

    /// Hand a unit over naming who served it (a unit with
    /// `needs_serve_pick`). Refused before anything is queued when nobody is
    /// named or a split leaves an item without a person. Queued and shown at
    /// once.
    pub async fn order_flow_hand_over_pick(
        &self,
        unit_id: String,
        pick: ServePickInput,
    ) -> Result<(), MadarError> {
        self.inner
            .order_flow_hand_over_pick(unit_id, pick)
            .await
            .map_err(MadarError::from)
    }

    /// "Close all" naming who served, over `serve_lines_flow_bill`.
    pub async fn order_flow_close_all_pick(
        &self,
        track_token: String,
        pick: ServePickInput,
    ) -> Result<(), MadarError> {
        self.inner
            .order_flow_close_all_pick(track_token, pick)
            .await
            .map_err(MadarError::from)
    }

    /// The lines the handover sheet lists for one unit (a counter sale's, or
    /// one round's), for its "Split by item". Local; no network.
    #[frb(sync)]
    pub fn serve_lines_flow_unit(&self, unit_id: String) -> Vec<ServeLine> {
        self.inner.serve_lines_flow_unit(unit_id)
    }

    /// The lines a bill's "close all" names people over: every round still
    /// open. Local; no network.
    #[frb(sync)]
    pub fn serve_lines_flow_bill(&self, track_token: String) -> Vec<ServeLine> {
        self.inner.serve_lines_flow_bill(track_token)
    }
}
