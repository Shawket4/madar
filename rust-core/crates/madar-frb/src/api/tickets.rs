//! Waiter open tickets (fire-now-pay-later) — FRB delegation over
//! `madar_core::MadarCore` plus the ticket view mirrors. Binding code only.
use flutter_rust_bridge::frb;

use crate::api::bridge::MadarBridge;
use crate::api::error::MadarError;
use madar_core::approvals::ApprovalView;

pub use madar_core::one_bill::PaidTwiceView;
pub use madar_core::refused_bill::RefusedBillView;
pub use madar_core::tickets::{TicketBillView, TicketFiredView, TicketLineView, TicketView};

/// The slim "sent to kitchen" confirmation after a fire/round — deliberately NOT
/// a money-laden receipt (a fired ticket has no payment yet). `queued_offline` is
/// true when the fire is still in the outbox (no network) — the UI shows "queued".
#[frb(mirror(TicketFiredView))]
pub struct _TicketFiredView {
    /// The client ticket id (idempotency key) — stable across the offline→online
    /// transition, so the UI can track the ticket before the server view arrives.
    pub ticket_id: String,
    /// The server-minted human ref (`T-…`), once known (None while queued offline).
    pub ticket_ref: Option<String>,
    pub queued_offline: bool,
    /// It does not go by itself: the server refused it, or the order it belongs
    /// to. It stays in Sync until somebody tries it again or discards it.
    pub refused: bool,
}

/// An open ticket for the waiter list / detail screens.
#[frb(mirror(TicketView))]
pub struct _TicketView {
    pub id: String,
    pub ticket_ref: Option<String>,
    pub table_id: Option<String>,
    /// The bill: open | settled | voided | queued (still in the outbox).
    pub status: String,
    /// The kitchen has plated every round — the floor's "ready" state.
    pub ready: bool,
    pub customer_name: Option<String>,
    /// The customer the bill is for: this device's choice, else the server's.
    pub customer_id: Option<String>,
    /// The WAITER who opened this ticket (`open_tickets.opened_by` → user name),
    /// so the teller can see who took the table. `null` if the name is unknown.
    pub waiter_name: Option<String>,
    /// The waiter's user id: how a waiter's own bills are told apart from a
    /// namesake's. `null` on a bill fired here and not yet back.
    pub waiter_id: Option<String>,
    pub guest_count: Option<i32>,
    /// The lines before discount — the bill's first line, not the bill.
    pub subtotal_minor: i64,
    /// What the drawer must collect, priced by the server. `None` only for a
    /// fire still in the outbox, which nothing has priced yet.
    pub bill: Option<TicketBillView>,
    pub order_id: Option<String>,
    pub opened_at: String,
    pub queued_offline: bool,
    pub lines: Vec<TicketLineView>,
    /// "Added after payment": the table (or the bill's reference) of the paid
    /// bill whose late round opened this one. `None` on every other bill.
    pub added_after_payment: Option<String>,
    /// `true`: that bill was voided, not paid.
    pub added_after_void: Option<bool>,
    /// The server refused this bill, or a round of it.
    pub refused: Option<RefusedBillView>,
    /// Sent, never answered, and the server was read since: it may be on the
    /// list a second time, as the server's copy.
    #[frb(default = false)]
    pub maybe_there: bool,
    /// Its guest has paid: no money is taken for it.
    #[frb(default = false)]
    pub already_paid: bool,
}

/// A payment answered with a sale that is not its own, or may not be. It waits
/// in the list of what needs a person until somebody says what became of it.
#[frb(mirror(PaidTwiceView))]
pub struct _PaidTwiceView {
    /// Its row in the outbox.
    pub id: String,
    pub till_id: String,
    /// `true`: taken twice, `amount_minor` goes back to the guest. `false`: the
    /// sale only reads differently from what was taken here, to be looked at.
    pub certain: bool,
    /// What the guest handed over with it, the tip included.
    pub amount_minor: i64,
    /// The part of it that is in the drawer.
    pub cash_minor: i64,
    /// What to say, in the till's language.
    pub words: String,
    /// The same in a few words, for the close of the till.
    pub short: String,
    /// Who can clear it, in the till's language; empty when the person signed
    /// in can.
    pub who: String,
}

/// Why a bill the server refused is still on the floor, and what may be done
/// about it (`MadarBridge::send_bill_again` and the calls beside it).
#[frb(mirror(RefusedBillView))]
pub struct _RefusedBillView {
    /// The server's reason, in the till's language.
    pub reason: String,
    /// The bill itself was refused; `false`: only a round of it was, and the
    /// server has the rest.
    pub whole: bool,
    /// The guest has paid already and the payment waits for this bill.
    pub paid: bool,
}

/// The bill as the server prices it — the figure the drawer collects, because
/// it is the figure the settle books.
#[frb(mirror(TicketBillView))]
pub struct _TicketBillView {
    pub subtotal_minor: i64,
    /// The waiter's discount, resolved. A cashier clearing it at settle will
    /// see a different total, which is why it is shown.
    pub discount_minor: i64,
    pub service_charge_minor: i64,
    /// Inside the total when `tax_inclusive`, on top of it otherwise.
    pub tax_minor: i64,
    pub total_minor: i64,
    pub tax_rate: f64,
    pub service_charge_rate: f64,
    pub tax_inclusive: bool,
    /// Whether the service charge is taxed, frozen on the bill.
    pub service_charge_taxable: bool,
    /// The service charge a waiver removed (re-priced bills only).
    pub service_charge_waived_minor: i64,
}

/// One bill line (display projection of the frozen `StoredTicketLine`).
#[frb(mirror(TicketLineView))]
pub struct _TicketLineView {
    /// `open_ticket_items.id` — what a reward names to cover this line. Empty
    /// for a line that has not synced, which cannot be redeemed against.
    pub id: String,
    /// Which menu item this is, for matching against the reward catalogue.
    pub menu_item_id: Option<String>,
    pub name: String,
    pub qty: i32,
    pub size_label: Option<String>,
    pub modifiers: Vec<String>,
    pub line_total_minor: i64,
    pub voided: bool,
    /// Which visit to the table this line arrived on, and when (RFC3339).
    pub round_number: i32,
    pub round_fired_at: String,
    /// A combo line (no reward is taken on it).
    pub is_combo: bool,
    /// The line's own note (Release D, the handover sheet).
    pub note: Option<String>,
}

impl MadarBridge {
    // ── waiter open tickets (fire-now-pay-later via the outbox) ───────────

    /// FIRE the current cart as a new dine-in open ticket (round 1). Prices the
    /// cart client-authoritatively (same engine as checkout), enqueues the durable
    /// fire op (offline-first), clears the cart, and best-effort drains. Returns a
    /// slim "sent to kitchen" confirmation — NOT a money receipt. The branch must
    /// be operating (the server enforces an open till at fire time).
    pub async fn fire_ticket(
        &self,
        table_id: Option<String>,
        customer_name: Option<String>,
        notes: Option<String>,
        guest_count: Option<i32>,
        booking_id: Option<String>,
        // The customer the bill is for, when one was chosen before round 1.
        customer_id: Option<String>,
    ) -> Result<TicketFiredView, MadarError> {
        self.inner
            .fire_ticket(
                table_id,
                customer_name,
                notes,
                guest_count,
                booking_id,
                customer_id,
            )
            .await
            .map_err(MadarError::from)
    }

    /// Add a ROUND of the current cart to an existing open ticket. Same offline-first
    /// path as `fire_ticket`; gated behind the original fire if it hasn't synced.
    pub async fn add_ticket_round(
        &self,
        table_id: Option<String>,
        ticket_id: String,
    ) -> Result<TicketFiredView, MadarError> {
        self.inner
            .add_ticket_round(table_id, ticket_id)
            .await
            .map_err(MadarError::from)
    }

    /// VOID an open ticket (and pull its kitchen tickets off the KDS). Offline-first.
    pub async fn void_ticket(
        &self,
        ticket_id: String,
        reason: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<bool, MadarError> {
        self.inner
            .void_ticket(ticket_id, reason, approval)
            .await
            .map_err(MadarError::from)
    }

    /// Take ONE line off an open bill — "they sent the calamari back".
    ///
    /// Not a refund (nothing has been paid) and not a ticket void (the rest of
    /// the table's bill stands). Outbox-first and keyed on the line, so a
    /// retried drain cannot take the money off twice. Returns true while it is
    /// still queued; the line reads as voided on the bill either way.
    pub async fn void_ticket_line(
        &self,
        ticket_id: String,
        item_id: String,
        reason: Option<String>,
        approval: Option<ApprovalView>,
    ) -> Result<bool, MadarError> {
        self.inner
            .void_ticket_line(ticket_id, item_id, reason, approval)
            .await
            .map_err(MadarError::from)
    }

    /// SETTLE an open ticket into a paid order in the cashier's shift (a till
    /// action). Offline-first: the order is materialized server-side at replay,
    /// deduped on the ticket id. Returns true when still queued (offline). The
    /// cashier's settle-time discount/tip override the ticket's own.
    #[allow(clippy::too_many_arguments)]
    /// Settle a ticket into a paid order. Returns the ORDER ID once the settle
    /// has acked, so the caller can fetch its receipt and print — `None` while
    /// it is still queued offline, where no order exists yet.
    pub async fn settle_ticket(
        &self,
        ticket_id: String,
        till_id: String,
        payment_method_id: String,
        amount_tendered_minor: Option<i64>,
        tip_minor: Option<i64>,
        tip_payment_method_id: Option<String>,
        discount_id: Option<String>,
        discount_type: Option<String>,
        discount_value: Option<f64>,
        // `loyalty_customer_id` is the member spending a balance on this bill;
        // `loyalty_redemptions` names which of the ticket's LINES their rewards
        // cover — by line id, never by position (see
        // `CheckoutRedemption::ticket_line_id`).
        loyalty_customer_id: Option<String>,
        loyalty_redemptions: Vec<crate::api::orders::CheckoutRedemption>,
        // How the table actually paid, when it was not one method. Empty means
        // one method, which is nearly every bill. A counter sale has carried
        // its legs since splits existed; a table could not, so a bill settled
        // across a card and two notes was recorded under whichever method the
        // cashier tapped — and the drawer reconciled against a card line that
        // never moved.
        splits: Vec<madar_core::checkout::CheckoutSplit>,
        // Remove the service charge from this table's bill. Offer it only when
        // `has_permission("orders", "waive_service")` — never by role name.
        waive_service: bool,
        // The manager's approval for this bill's discount, when it is over the
        // cashier's cap. `decide_bill_discount` says whether one is needed and
        // `approve_bill_discount` mints it; the core refuses the settle without
        // it, and the server verifies it again at replay.
        discount_approval: Option<crate::api::approvals::ApprovalView>,
        // Who the bill is for; rides the settle. `None` falls back to the
        // choice `set_ticket_customer` holds, then to the bill's own customer.
        customer_id: Option<String>,
        // Who was picked as serving ("Who's serving?", `teller_pick`):
        // required on a branch that asks, attribution only.
        sold_by: Option<String>,
        // The bill split across the people who served it ("Split by item"),
        // over `serve_lines_ticket`. `None`: the bill is `sold_by`'s.
        serve_split: Option<crate::api::orders::ServeDraft>,
        // The bill total the Charge sheet showed and collected. A bill that
        // moved under the sheet (a round, a line voided elsewhere) is refused
        // with `Validation { field: "bill_changed" }` and nothing is queued;
        // re-read the ticket and show the new total.
        expected_total_minor: Option<i64>,
    ) -> Result<Option<String>, MadarError> {
        self.inner
            .settle_ticket_split(
                ticket_id,
                till_id,
                payment_method_id,
                amount_tendered_minor,
                tip_minor,
                tip_payment_method_id,
                discount_id,
                discount_type,
                discount_value,
                loyalty_customer_id,
                loyalty_redemptions,
                splits,
                waive_service,
                discount_approval,
                customer_id,
                sold_by,
                serve_split,
                expected_total_minor,
            )
            .await
            .map_err(MadarError::from)
    }

    /// Asked before Charge opens for a bill: has this till taken its payment
    /// already? The key of the words that say so, empty when it has not.
    #[frb(sync)]
    pub fn bill_paid_key(&self, ticket_id: String) -> String {
        self.inner.bill_paid_key(ticket_id)
    }

    /// Asked before Charge opens for a bill that may be on the list already: it
    /// is sent once more, for a moment. The key of the words that stop the
    /// payment (`bill.unsure`: a person decides), empty when it can be charged.
    pub async fn before_charge_key(&self, ticket_id: String) -> Result<String, MadarError> {
        self.inner
            .before_charge_key(ticket_id)
            .await
            .map_err(MadarError::from)
    }

    /// A person looked at the list and charges this bill all the same: this
    /// once, until [`Self::charge_over`].
    #[frb(sync)]
    pub fn charge_anyway(&self, ticket_id: String) -> Result<(), MadarError> {
        self.inner
            .charge_anyway(ticket_id)
            .map_err(MadarError::from)
    }

    /// Charge was put away, paid or not: the next one asks again.
    #[frb(sync)]
    pub fn charge_over(&self, ticket_id: String) {
        self.inner.charge_over(ticket_id);
    }

    /// The payments taken a second time, or booked differently, oldest first.
    #[frb(sync)]
    pub fn paid_twice(&self) -> Result<Vec<PaidTwiceView>, MadarError> {
        self.inner.paid_twice().map_err(MadarError::from)
    }

    /// The PIN of somebody who may say what became of the payment `id`.
    pub fn approve_second_payment(
        &self,
        id: String,
        approver_pin: String,
    ) -> Result<ApprovalView, MadarError> {
        self.inner
            .approve_second_payment(id, approver_pin)
            .map_err(MadarError::from)
    }

    /// A manager says what became of such a payment: given back, or
    /// (`in_drawer`) the guest has left and the money stays in the drawer.
    pub async fn close_second_payment(
        &self,
        id: String,
        in_drawer: bool,
        approval: Option<ApprovalView>,
    ) -> Result<bool, MadarError> {
        self.inner
            .close_second_payment(id, in_drawer, approval)
            .await
            .map_err(MadarError::from)
    }

    /// The guest pays though the server refused the bill, or a round of it: said
    /// at this Charge, until [`Self::charge_over`].
    #[frb(sync)]
    pub fn take_refused_anyway(&self, ticket_id: String) -> Result<(), MadarError> {
        self.inner
            .take_refused_anyway(ticket_id)
            .map_err(MadarError::from)
    }

    /// The guest has paid and the server refused the bill: record that payment
    /// as a sale. Answers the order once the server has it.
    pub async fn record_refused_payment(
        &self,
        ticket_id: String,
    ) -> Result<Option<String>, MadarError> {
        self.inner
            .record_refused_payment(ticket_id)
            .await
            .map_err(MadarError::from)
    }

    /// Send a bill the server refused again, or its refused rounds, under the
    /// same keys. `refused` in the answer: still not taken, and the bill's own
    /// `refused` says why. `queued_offline`: no answer yet, it goes by itself.
    pub async fn send_bill_again(&self, ticket_id: String) -> Result<TicketFiredView, MadarError> {
        self.inner
            .send_bill_again(ticket_id)
            .await
            .map_err(MadarError::from)
    }

    /// Give a refused bill another table, or none, and send it again.
    pub async fn refused_bill_table(
        &self,
        ticket_id: String,
        table_id: Option<String>,
    ) -> Result<TicketFiredView, MadarError> {
        self.inner
            .refused_bill_table(ticket_id, table_id)
            .await
            .map_err(MadarError::from)
    }

    /// The branch's OPEN/READY open tickets (newest first). Server list (write-through
    /// cached, so it survives offline) PLUS any still-queued local fires overlaid as
    /// `status = "queued"` — offline-first visibility before the fire syncs.
    pub async fn list_open_tickets(&self) -> Result<Vec<TicketView>, MadarError> {
        self.inner
            .list_open_tickets()
            .await
            .map_err(MadarError::from)
    }

    /// One open ticket by server id (the detail screen). Online; a queued (unsynced)
    /// ticket has no server id yet — read it from `list_open_tickets` instead.
    pub async fn get_ticket(&self, ticket_id: String) -> Result<TicketView, MadarError> {
        self.inner
            .get_ticket(ticket_id)
            .await
            .map_err(MadarError::from)
    }
}
