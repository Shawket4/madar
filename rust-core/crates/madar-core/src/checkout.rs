//! Checkout — turn the cart into an order and place it through the durable
//! outbox (offline-safe), mirroring the `open_till` pattern in `lib.rs`.
//!
//! Pricing is client-authoritative: `pricing::price_cart` is the money source of
//! truth and the server records our subtotal/tax/total **verbatim** (so the DB
//! equals the printed receipt even if the POS was offline or its menu cache was
//! stale). Like `open_till`, the wire has no client idempotency key, so true
//! exactly-once isn't available: we key the OUTBOX row by a client order UUID
//! (the local queue won't double-enqueue) and ack on 2xx. A duplicate is only
//! possible if the server commits but its response is lost — the same known
//! limitation the shift command carries.
//!
//! Pure assembly lives in `prepare` (store reads only, no network) so it's
//! unit-testable; the FFI in `lib.rs` enqueues, clears the cart, and drains.

use madar_api::models;
use serde::{Deserialize, Serialize};

use crate::cart;
use crate::error::{CoreError, CoreResult};
use crate::menu;
use crate::pricing::{self, DiscountKind, PriceCartInput};
use crate::store::Store;

/// The outbox payload for a queued order (op_type `"create_order"`).
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct CheckoutCommand {
    #[serde(deserialize_with = "crate::till::de_legacy_till_request")]
    pub request: models::CreateOrderRequest,
    /// Per-device numbering + till verification (TILLS_CONTRACT §3 R4). Absent on
    /// orders queued before the tills rework — those keep server numbering.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<OrderDeviceStamp>,
    /// Who started the order when it is not the person ringing it: a held
    /// order resumed after a teller switch (queue.rs rule 5). Absent on every
    /// older queued sale and on one's own.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub started_by: Option<String>,
    /// The manager's approval that let this person resume it, or that let the
    /// sale's discount (phase 6) through. Absent on older queued sales.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub approval: Option<serde_json::Value>,
}

/// What a device-numbered order carries beside the generated request.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct OrderDeviceStamp {
    pub device_id: String,
    pub device_code: String,
    /// The device's per-business-day sequence (the `RRRR` of `order_ref`).
    pub order_number: i64,
    /// `server` | `lan` | `unverified` — the till's verification at ring-up.
    pub verification: String,
}

/// `"36B-12"` — the number people read (contract §4.7). madar-shared's
/// `madar_ids::order_ref::display_number`.
pub fn display_number(device_code: &str, order_number: i64) -> String {
    madar_ids::order_ref::display_number(device_code, order_number)
}

/// The number to show for a server order: the server's own `display_number`
/// (the tills-rework backend sends it on every order response), else — an older
/// backend, or a cache from before the `order_ref` backfill reached this sale —
/// derived from `order_ref` by [`display_number_from_ref`], else straight from
/// the order's own `device_code` (stored with the order independently of the
/// backfill, so it survives when `order_ref` doesn't) — all local, never a
/// reason to hit the network for a number the row already carries.
pub fn server_display_number(
    display_number: Option<&str>,
    order_ref: Option<&str>,
    device_code: Option<&str>,
    order_number: i64,
) -> String {
    match display_number.map(str::trim).filter(|s| !s.is_empty()) {
        Some(d) => d.to_string(),
        None => match order_ref {
            Some(_) => display_number_from_ref(order_ref, order_number),
            None => match device_code.map(str::trim).filter(|s| !s.is_empty()) {
                Some(code) => self::display_number(code, order_number),
                None => order_number.to_string(),
            },
        },
    }
}

/// The display number for an order the server sent with only `order_number` +
/// `order_ref`: a device-numbered order's ref is `<BR>-<YYMMDD>-<DEV>-<RRRR>` with
/// `RRRR == order_number`, so the device code is read back from the ref. When two
/// devices shared a code offline the server stored the second ref as
/// `…~<4 hex of its device>` (contract §3 R5); that suffix stays on the number,
/// or the two sales would read as the same `36B-12`.
pub fn display_number_from_ref(order_ref: Option<&str>, order_number: i64) -> String {
    madar_ids::order_ref::display_number_from_ref(order_ref, order_number)
}

/// The `/sync/replay` envelope for a queued order: the generated request with
/// the device stamp merged in.
pub(crate) fn order_envelope(
    cmd: &CheckoutCommand,
    teller_id: &str,
    this_device_id: &str,
) -> serde_json::Value {
    let mut request = serde_json::to_value(&cmd.request).unwrap_or(serde_json::Value::Null);
    if let Some(obj) = request.as_object_mut() {
        match &cmd.device {
            Some(d) => {
                obj.insert("device_id".into(), d.device_id.clone().into());
                obj.insert("device_code".into(), d.device_code.clone().into());
                obj.insert("order_number".into(), d.order_number.into());
                obj.insert("verification".into(), d.verification.clone().into());
            }
            None => {
                obj.insert("device_id".into(), this_device_id.into());
            }
        }
    }
    let (device_id, device_code) = match &cmd.device {
        Some(d) => (d.device_id.clone(), Some(d.device_code.clone())),
        None => (this_device_id.to_string(), None),
    };
    if let (Some(by), Some(obj)) = (&cmd.started_by, request.as_object_mut()) {
        obj.insert("started_by".into(), by.clone().into());
    }
    let mut envelope = serde_json::json!({ "op": "create_order", "teller_id": teller_id, "device_id": device_id,
        "device_code": device_code, "request": request });
    if let (Some(a), Some(obj)) = (&cmd.approval, envelope.as_object_mut()) {
        obj.insert("approval".into(), a.clone());
    }
    envelope
}

/// A priced modifier on a receipt line (an addon or a chosen optional). The
/// layout prints `+ name` and, when `price_minor > 0`, the charge. Mirrors the
/// Flutter receipt's addon/optional rows.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
// Serialised ONLY to ride along with a queued sale's ledger row
// (`ledger::local::LOCAL_RECEIPT`), so a receipt can be previewed
// offline before it syncs. `default` keeps a stash written by an
// older build readable after a field is added.
#[serde(default)]
pub struct ReceiptModifierView {
    pub name: String,
    pub price_minor: i64,
}

/// One line on the receipt the host shows after placing an order. Carries the
/// full modifier breakdown so the printed receipt matches Flutter's
/// `printer_service.dart` item block exactly.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
// Serialised ONLY to ride along with a queued sale's ledger row
// (`ledger::local::LOCAL_RECEIPT`), so a receipt can be previewed
// offline before it syncs. `default` keeps a stash written by an
// older build readable after a field is added.
#[serde(default)]
pub struct ReceiptLineView {
    pub name: String,
    pub qty: i64,
    /// Size variant ("(Large)"), printed inline after the name when present.
    pub size_label: Option<String>,
    pub line_total_minor: i64,
    /// "Reward" (or "Reward ×2") when a loyalty reward paid for units of this
    /// line — printed under it, on the receipt and the kitchen chit alike.
    pub reward_label: Option<String>,
    /// "Staff drink" when the branch's pool comped this line. The line prints
    /// at its NORMAL price, then this label as a line discount of
    /// `staff_comp_minor` — the comp is already off the receipt's subtotal.
    pub staff_label: Option<String>,
    /// What the pool took off the whole line (0 on a paid line).
    pub staff_comp_minor: i64,
    pub addons: Vec<ReceiptModifierView>,
    pub optionals: Vec<ReceiptModifierView>,
    /// `"item"` or `"combo"` (COMBOS_CONTRACT §3.3, C12). A combo prints
    /// `n × <name> …… n×P`, then its parts indented.
    pub kind: String,
    /// One unit's price before its extras: a combo's P, an item's size price.
    pub unit_price_minor: i64,
    /// A combo's items, in slot order (empty for an item).
    pub parts: Vec<ReceiptPartView>,
    /// What a deal took off this line; `line_total_minor` stays the NORMAL
    /// price and the deal prints as its own row under the subtotal.
    pub deal_minor: i64,
    /// The line's own note ("no onions"), printed under it. Never its
    /// kitchen-only note: that one is for the kitchen and stays off the paper.
    pub note: Option<String>,
}

/// One item of a combo on the receipt, printed indented under the combo:
/// its name and size, `+surcharge` when the pick cost more (a bigger size, a
/// premium choice), and its add-ons indented once more. Every figure is for
/// the WHOLE line (all its combo units), so the rows add up on paper.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct ReceiptPartView {
    pub name: String,
    /// Units of the item on the whole line.
    pub qty: i64,
    pub size_label: Option<String>,
    pub slot_name: Option<String>,
    pub surcharge_minor: i64,
    pub addons: Vec<ReceiptModifierView>,
    pub optionals: Vec<ReceiptModifierView>,
    /// This item's own note, printed under it.
    pub note: Option<String>,
}

/// A deal on the receipt: printed as `<deal name> −discount` under the
/// subtotal (C8). The lines above print at their normal prices.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct ReceiptDealView {
    pub name: String,
    pub discount_minor: i64,
}

/// The order confirmation / receipt summary.
// `Eq` dropped: `tax_rate: f64` (the bill's own frozen rate) doesn't implement it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Default, serde::Serialize, serde::Deserialize)]
// Serialised ONLY to ride along with a queued sale's ledger row
// (`ledger::local::LOCAL_RECEIPT`), so a receipt can be previewed
// offline before it syncs. `default` keeps a stash written by an
// older build readable after a field is added.
#[serde(default)]
pub struct ReceiptView {
    /// Client-generated order id (the outbox idempotency key). The server id
    /// lands later via sync; this identifies the order locally meanwhile.
    pub local_order_id: String,
    /// Human order number (server-assigned). `None` for a freshly-queued sale
    /// that hasn't synced — the layout falls back to the short local id then.
    pub order_number: Option<i64>,
    /// Cross-channel order reference (e.g. delivery ticket id), printed when set.
    pub order_ref: Option<String>,
    /// What people read: `36B-12` (empty until numbered).
    pub display_number: String,
    /// `true` when the order is voided — prints a `*** VOIDED ***` stamp.
    pub is_voided: bool,
    pub lines: Vec<ReceiptLineView>,
    /// Localized payment-method label for display.
    pub payment_label: String,
    pub subtotal_minor: i64,
    /// Discount applied before tax (0 when none). Shown on the printed receipt.
    pub discount_minor: i64,
    pub tax_minor: i64,
    /// The service charge on this bill; `0` where the branch charges none. Its
    /// own line on the receipt: a charge the customer did not choose is stated
    /// separately from the tax, not folded into it.
    pub service_charge_minor: i64,
    /// Whether the prices already contained the tax: the receipt then says
    /// "Prices include VAT" and the tax line reads as included, not added.
    pub tax_inclusive: bool,
    /// The rate this BILL was taxed at, frozen at the time it was rung up —
    /// a fraction (`0.14` is 14%), never today's policy: a reprint of an
    /// older sale must show the rate that actually applied to it, even if
    /// the branch's rate has since changed. Printed as `"VAT (14%)"`.
    pub tax_rate: f64,
    /// A service charge someone removed from this table's bill (`0` when
    /// none), and who. Printed as its own note; not part of the total.
    pub service_charge_waived_minor: i64,
    pub service_charge_waived_by_name: Option<String>,
    /// Delivery fee (0 for dine-in). Adds a line and forces a subtotal row.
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
    /// Who was picked as serving at checkout (`sold_by`), on a branch that
    /// asks. Printed as "Served by", in place of the signed-in teller; `None`
    /// everywhere else, and the receipt reads exactly as before.
    pub served_by_name: Option<String>,
    /// Delivery block — populated only for delivery orders. When `is_delivery`,
    /// the header prints a `*** DELIVERY — {channel} ***` flag and the address
    /// block prints between the meta and item sections.
    pub is_delivery: bool,
    pub delivery_channel: Option<String>,
    pub customer_phone: Option<String>,
    pub delivery_address: Option<String>,
    pub delivery_zone: Option<String>,
    pub delivery_ref: Option<String>,
    pub payment_hint: Option<String>,
    pub delivery_notes: Option<String>,
    /// The order's note, printed once under the items. Never the cart's
    /// kitchen-only note.
    pub note: Option<String>,
    /// `true` when the order is still queued (offline); `false` once it's been
    /// sent to the server. The host hints "saved — will sync" vs "sent".
    pub queued_offline: bool,
    pub created_at: String,
    /// Every tender of a SPLIT sale, in order — empty for a single payment.
    /// A split paid partly in cash has no one "cash tendered" figure, so the
    /// receipt lists the legs instead of a `Cash 0.00 / Change 0.00` pair.
    pub payments: Vec<ReceiptPaymentView>,
    /// Set when the server recorded this sale's rewards WITHOUT taking points
    /// (the balance was spent elsewhere first, or the programme was switched
    /// off). The sale stands at what was collected; the teller should know.
    pub loyalty_notice: Option<String>,
    /// After a sale that carried staff drinks: how the branch's pool stands
    /// ("Staff drinks: 3 left today" / "… 1 over today's allowance"), or that
    /// this server does not support free staff drinks yet. Shown on the done
    /// card; never printed.
    pub staff_notice: Option<String>,
    /// The deals applied on the order, printed under the subtotal. The
    /// subtotal (`subtotal_minor`) is NET of them, as the server stores it;
    /// a renderer prints the lines' sum above them.
    pub deals: Vec<ReceiptDealView>,
    /// How the customer takes the order: `takeaway` (Pickup) or `dine_in`,
    /// the cart's toggle, stored on every order of every plan. Printed on the
    /// receipt; `None` on a stash from before it was recorded (nothing
    /// prints), and never printed on a delivery.
    pub service_mode: Option<String>,
    /// Items voided on the paid sale, printed under its total; `None` when
    /// there were none.
    pub voided: Option<ReceiptVoidedView>,
}

/// What was voided on a paid sale: the items, how the money went back, and
/// what the sale comes to after it.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct ReceiptVoidedView {
    pub lines: Vec<ReceiptVoidedLineView>,
    /// The guest's tip that went back with them.
    pub tip_minor: i64,
    /// By way of paying, the tip in it.
    pub ways: Vec<ReceiptPaymentView>,
    pub total_left_minor: i64,
}

#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct ReceiptVoidedLineView {
    pub name: String,
    pub qty: i64,
    pub amount_minor: i64,
}

impl ReceiptVoidedView {
    /// From what went back on a sale of `total_minor`; refunds are not in it.
    pub(crate) fn of(
        refunds: &[crate::orders::RefundView],
        total_minor: i64,
    ) -> Option<ReceiptVoidedView> {
        let mut out = ReceiptVoidedView {
            total_left_minor: total_minor,
            ..Default::default()
        };
        let mut any = false;
        for r in refunds.iter().filter(|r| r.kind == "void") {
            any = true;
            out.tip_minor += r.tip_minor;
            out.total_left_minor -= r.amount_minor - r.tip_minor;
            for l in &r.lines {
                out.lines.push(ReceiptVoidedLineView {
                    name: l.item_name.clone(),
                    qty: i64::from(l.qty),
                    amount_minor: l.amount_minor,
                });
            }
            match out.ways.iter_mut().find(|w| w.label == r.method) {
                Some(w) => w.amount_minor += r.amount_minor,
                None if r.amount_minor != 0 => out.ways.push(ReceiptPaymentView {
                    label: r.method.clone(),
                    amount_minor: r.amount_minor,
                }),
                None => {}
            }
        }
        any.then_some(out)
    }
}

impl ReceiptView {
    /// The lines at their normal prices: the subtotal plus what the deals
    /// took off (the row the deal rows print under).
    pub fn gross_subtotal_minor(&self) -> i64 {
        crate::tax::Minor::new(self.subtotal_minor)
            .saturating_add(crate::tax::Minor::saturating_sum(
                self.deals
                    .iter()
                    .map(|d| crate::tax::Minor::new(d.discount_minor)),
            ))
            .get()
    }
}

/// One tender on a split receipt: the method as the customer reads it, and
/// what it paid.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
// Serialised ONLY to ride along with a queued sale's ledger row
// (`ledger::local::LOCAL_RECEIPT`), so a receipt can be previewed
// offline before it syncs. `default` keeps a stash written by an
// older build readable after a field is added.
#[serde(default)]
pub struct ReceiptPaymentView {
    pub label: String,
    pub amount_minor: i64,
}

/// One leg of a split payment (a method + the amount paid on it).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CheckoutSplit {
    pub payment_method_id: String,
    pub amount_minor: i64,
}

/// Everything the tender screen collects for a checkout.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct CheckoutInput {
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
    /// Earning is a separate, later act — a sale that redeems nothing leaves
    /// this empty. The SAME person as `customer_id`: the core makes the pair
    /// agree before anything is queued (`MadarCore::one_person`), and the wire
    /// carries both until the server drops this one for the shared key.
    pub loyalty_customer_id: Option<String>,
    /// Where the drink is going: `true` when the customer is drinking in, so
    /// no cup, lid or straw comes off stock. Defaults to false — a pickup —
    /// which is what every build before this did. It is NOT the order type:
    /// the service charge stays tied to a table, so this never moves a total.
    pub dine_in: bool,
    /// The customer the sale is for — picked from the list, or the loyalty
    /// member who was scanned (one person, one id). The server keeps it only
    /// when the teller holds `customers.attach`; it never refuses a sale.
    pub customer_id: Option<String>,
    /// Rewards covering lines of the cart: which line, and how many of its
    /// units. The server prices them; the till only says which.
    pub loyalty_redemptions: Vec<CheckoutRedemption>,
    /// Who was picked as serving ("Who's serving?"), a user id, on a branch
    /// that asks (`pick_teller_at_checkout`). Attribution only: the signed-in
    /// person stays the sale's teller. Required there — the core refuses a
    /// sale without someone who can ring sales here — and optional elsewhere.
    pub sold_by: Option<String>,
    /// The sale split across the people who served it ("Split by item" in the
    /// Charge sheet): who has which units of which cart line, and the tip by
    /// person (`serve_split`). `None`, or a split with nothing given: the
    /// sale is `sold_by`'s, as before. On the money path it must be whole.
    pub serve_split: Option<crate::serve_split::ServeDraft>,
}

/// One reward applied to one cart line.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CheckoutRedemption {
    /// Index into the cart's lines, in the order the cart lists them. Used by
    /// the CART path only — a ticket settle names its line by id instead.
    pub item_index: u32,
    /// `open_ticket_items.id`, for a ticket settle. The server turns this into
    /// the position that line lands at, because only the server knows the order
    /// it flattens the ticket's rounds into.
    pub ticket_line_id: Option<String>,
    /// How many of that line's units the reward covers.
    pub units: i32,
    /// The stamp track (2-4) that pays; `None` = track 1. Left out of the
    /// JSON when `None`, so a track-1 sale's bytes are what they always were.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub track: Option<u32>,
    /// The member's birthday gift rather than a reward: one unit free, no
    /// balance spent; sent as `loyalty_birthday_gift`, never as a redemption.
    /// Left out of the JSON when false.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub gift: bool,
}

/// The birthday gift a sale names, if any, and its rewards (everything else).
pub(crate) fn split_gift(
    asked: &[CheckoutRedemption],
) -> (Option<&CheckoutRedemption>, Vec<&CheckoutRedemption>) {
    (
        asked.iter().find(|r| r.gift),
        asked.iter().filter(|r| !r.gift).collect(),
    )
}

/// Everything the FFI needs to commit a checkout: the queued command + the
/// receipt. The FFI enqueues `command`, clears the cart, drains, then flips
/// `receipt.queued_offline` based on whether it actually went out.
#[derive(Debug)]
pub(crate) struct Prepared {
    pub order_id: uuid::Uuid,
    pub command: CheckoutCommand,
    pub receipt: ReceiptView,
    pub event_at: String,
    /// The order's staff drinks, in cart order — the caller decides each one's
    /// overspend against the pool and writes their ledger rows with the sale.
    pub staff_lines: Vec<PreparedStaffLine>,
    /// The sale's lines as a split by person runs over them, in cart order
    /// (the same positions as `request.items`), each with what it adds to
    /// the subtotal on this sale.
    pub serve_lines: Vec<crate::serve_split::ServeLine>,
}

/// One marked line of a prepared sale.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct PreparedStaffLine {
    /// Position in `request.items`.
    pub item_index: usize,
    pub id: String,
    pub note: String,
    pub approval: Option<crate::approvals::ApprovalView>,
    pub menu_item_id: String,
    pub item_name: String,
    pub size_label: Option<String>,
    pub quantity: i64,
    /// The till's comp for the whole line, and what the line still pays.
    pub comp_minor: i64,
    pub extras_minor: i64,
}

/// Assemble an order from the current cart. Store reads only (no network).
/// Errors if the cart is empty, the payment method is unknown, or the
/// branch/shift ids are malformed.
// Branch metadata (code + IANA timezone) cached at login from `get_branch`, and
// this device's MANAGED code, so an OFFLINE checkout can MINT the exact order
// number/ref the server will store — from first boot, with no synced order needed.
pub(crate) const KEY_BRANCH_CODE: &str = "branch_code";
pub(crate) const KEY_BRANCH_TZ: &str = "branch_tz";
pub(crate) const KEY_DEVICE_CODE: &str = "device_code";
/// The org's logo URL for this branch — fetched + persisted alongside the branch
/// code/timezone (same `get_branch`, same kv store), so the receipt logo survives
/// app restarts + long offline stretches and refreshes on a manual data sync,
/// instead of living only in the host's volatile prefs from a one-time branch bind.
pub(crate) const KEY_ORG_LOGO_URL: &str = "org_logo_url";

/// The org's receipt footer (dashboard org settings), cached from the same
/// `get_branch` as the logo so an offline print still carries it. Absent →
/// the receipt prints the default "Thank you!".
pub(crate) const KEY_ORG_RECEIPT_FOOTER: &str = "org_receipt_footer";

/// Blob-cache key for the org logo's image BYTES (fetched from `KEY_ORG_LOGO_URL`
/// whenever online, in the same `get_branch` flow), so the receipt rasterizer can
/// composite the logo OFFLINE — the print path never touches the network.
pub(crate) const KEY_ORG_LOGO_PNG: &str = "org_logo_png";

/// Per-shift kv key holding the highest order_number this device has CONFIRMED is
/// on the server for the shift (the "synced base"). Seeded at login/adopt from the
/// shift's server orders and advanced on every create_order ack. The predicted
/// `order_number` is `base + (still-queued for the shift) + 1`, so it equals the
/// server's `MAX(order_number)+1` whether the order syncs immediately (online: base
/// already counts the prior orders, queued≈0) or sits in the outbox (offline: queued
/// grows). Without the base, an online receipt always predicted `#1` (queued drains
/// instantly) while the server stored the real number — the online-only mismatch.
pub(crate) fn order_base_key(till_id: &str) -> String {
    format!("order_base:{till_id}")
}

/// The synced base for a shift (0 when none recorded yet).
pub(crate) fn order_base(store: &Store, till_id: &str) -> i64 {
    store
        .kv_get(&order_base_key(till_id))
        .ok()
        .flatten()
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(0)
}

/// Raise the synced base to at least `n` (monotonic; a stale/out-of-order ack never
/// lowers it). Called when the server confirms an order's number on ack.
pub(crate) fn bump_order_base(store: &Store, till_id: &str, n: i64) {
    if n > order_base(store, till_id) {
        let _ = store.kv_put(&order_base_key(till_id), &n.to_string());
    }
}

/// This device's short code (the `<DEVICE>` segment of every order_ref). A manager
/// sets it (T1/W2/K1) in Settings; until then a stable random 3-char code is
/// auto-assigned on first use so two devices never share a default. Persisted, so
/// every order this device ever mints carries the same tag.
pub(crate) fn device_code_or_default(store: &Store) -> String {
    if let Ok(Some(c)) = store.kv_get(KEY_DEVICE_CODE) {
        if !c.is_empty() {
            return c;
        }
    }
    let gen = uuid::Uuid::new_v4().simple().to_string()[..3].to_uppercase();
    let _ = store.kv_put(KEY_DEVICE_CODE, &gen);
    gen
}

/// Mint this order's per-DEVICE number + CLIENT-AUTHORITATIVE ref (tills rework):
/// `order_number` IS the device's per-business-day sequence `RRRR` and is SENT
/// with `device_code`, so `36B-12` is the same offline, on the receipt, and on the
/// server — across people and tills on this device, with no shared counter.
/// (The old per-shift prediction below is kept only as documentation of why the
/// base counter exists for pre-rework queued orders.)
///
/// - `order_number` is PREDICTED per-shift (the order's position in its shift) to
///   match the server's `MAX(order_number)+1` exactly — one device numbers a shift,
///   so the offline receipt's `#N` equals the synced one. It is NOT sent (the
///   server owns the `UNIQUE(till_id, order_number)` column).
/// - `order_ref` = `<BRANCH>-<YYMMDD>-<DEVICE>-<RRRR>`, where RRRR is this device's
///   monotonic per-business-day sequence (INDEPENDENT of order_number, so it stays
///   globally unique across shifts and devices with no shared counter). This IS
///   sent and stored verbatim, so the ref is byte-identical at ring-up and reprint.
///
/// Returns None only before the first ONLINE login has cached the branch code
/// (impossible offline — setup is always online once); the receipt then shows the
/// local id and the server mints its deterministic fallback.
pub(crate) fn mint_order_ref(
    store: &Store,
    till_id: &str,
    now_rfc3339: &str,
) -> Option<(i64, String)> {
    let branch_code = store
        .kv_get(KEY_BRANCH_CODE)
        .ok()
        .flatten()
        .filter(|s| !s.is_empty())?;
    let tz = madar_time::parse_zone(&store.kv_get(KEY_BRANCH_TZ).ok().flatten()?)?;
    let device = device_code_or_default(store);
    let yymmdd = crate::timefmt::yymmdd_in(tz, now_rfc3339)?;
    // Per-shift display number = synced base + (still-queued for this shift) + 1,
    // which equals the server's MAX(order_number)+1 both online (base counts the
    // already-synced orders, queued≈0) and offline (base is frozen, queued grows).
    let _ = till_id;
    // Per-(device, business-day) ref sequence — its own counter, NOT order_number.
    let ref_key = format!("ref_seq:{yymmdd}");
    let ref_seq = store
        .kv_get(&ref_key)
        .ok()
        .flatten()
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(0)
        + 1;
    let _ = store.kv_put(&ref_key, &ref_seq.to_string());
    Some((
        ref_seq,
        madar_ids::order_ref::device_ref(&branch_code, &yymmdd, &device, ref_seq),
    ))
}

/// A money figure or count as the API's `i32` field. Past i32 the sale is
/// refused here: `as i32` used to wrap it into a different number, which the
/// server then recorded verbatim. Built on `madar_money::caps::stored`, the
/// same narrowing the server applies before an int4 cell.
pub(crate) fn wire_i32(v: i64, field: &str) -> CoreResult<i32> {
    madar_money::caps::stored("amount", v).map_err(|_| CoreError::Validation {
        field: field.into(),
        detail: format!("a count of {v} is too large to record"),
    })
}

/// A money figure for the (now 64-bit) wire: the same 32-bit range check as
/// [`wire_i32`] — an older till in the branch reads it in 32 bits — kept wide.
/// The detail is minor units; the app says it as money (`failure.dart`).
pub(crate) fn wire_money(v: i64, field: &str) -> CoreResult<i64> {
    madar_money::caps::till_range("amount", v).map_err(|_| CoreError::Validation {
        field: field.into(),
        detail: format!("{v} is too large to record"),
    })
}

/// Map priced cart lines to the wire `OrderItemInput`s the backend records
/// VERBATIM (client-authoritative pricing). Shared by the POS checkout AND the
/// waiter ticket-fire path (a fired round is the same cart, minus payment), so a
/// ticket settles into a byte-identical order. A line records its menu-item id,
/// size, charged unit price, addons + optionals.
pub(crate) fn lines_to_wire_items(
    lines: &[cart::CartLineView],
) -> CoreResult<Vec<models::OrderItemInput>> {
    lines
        .iter()
        .map(|l| {
            if l.kind == crate::menu::KIND_COMBO {
                return combo_wire_item(l);
            }
            // Addons carry their CHARGED unit price (swap delta / extra) verbatim.
            let addons = component_addons(&l.addons)?;
            let optional_ids: Vec<uuid::Uuid> = l
                .optionals
                .iter()
                .filter_map(|o| uuid::Uuid::parse_str(&o.optional_field_id).ok())
                .collect();
            // … and each optional field at the price it was charged (MONEY-7),
            // so a replay or a table bill does not re-price it from a menu
            // that has moved since.
            let optional_prices = charged_optionals(&l.optionals)?;
            let mut item = models::OrderItemInput::new(wire_i32(l.qty, "quantity")?);
            item.addons = Some(addons);
            item.optional_field_ids = Some(optional_ids);
            if !optional_prices.is_empty() {
                item.optional_prices = Some(optional_prices);
            }
            item.menu_item_id = uuid::Uuid::parse_str(&l.item_id).ok().map(Some);
            item.size_label = Some(l.size_label.clone());
            item.unit_price = Some(Some(wire_money(l.unit_price_minor, "unit_price")?));
            item.service_mode = line_service_mode(l);
            item.notes = note_text(l.notes.as_deref()).map(Some);
            Ok(item)
        })
        .collect()
}

/// Each paid option at the price it was charged.
fn charged_optionals(v: &[cart::CartOptionalView]) -> CoreResult<Vec<models::ChargedOptional>> {
    v.iter()
        .filter_map(|o| {
            let id = uuid::Uuid::parse_str(&o.optional_field_id).ok()?;
            Some(
                wire_money(o.price_minor, "optional price")
                    .map(|p| models::ChargedOptional::new(id, p)),
            )
        })
        .collect()
}

/// A line's own way on the wire; absent when it goes the cart's.
fn line_service_mode(l: &cart::CartLineView) -> Option<Option<String>> {
    l.dine_in
        .map(|d| Some(if d { "dine_in" } else { "takeaway" }.to_string()))
}

use rust_decimal::prelude::ToPrimitive;

#[allow(
    clippy::too_many_arguments,
    reason = "every input of a sale, named; a struct would only rename them"
)]
pub(crate) fn prepare(
    store: &Store,
    ctx: cart::Ctx<'_>,
    locale: &str,
    branch_id: &str,
    till_id: &str,
    input: &CheckoutInput,
    policy: &crate::tax::TaxPolicy,
    now_rfc3339: String,
) -> CoreResult<Prepared> {
    let payment_method_id = &input.payment_method_id;
    let amount_tendered_minor = input.amount_tendered_minor;
    let lines = cart::lines(store, ctx)?;
    if lines.is_empty() {
        return Err(CoreError::Validation {
            field: "cart".into(),
            detail: "cart is empty".into(),
        });
    }

    let branch_uuid = parse_uuid(branch_id, "branch_id")?;
    let shift_uuid = parse_uuid(till_id, "till_id")?;
    let reward_units = reward_units_by_line(&lines, &input.loyalty_redemptions)?;
    // The cart's staff drinks.
    let staff_lines: Vec<PreparedStaffLine> = cart::staff_marked(store, ctx)?
        .into_iter()
        .map(|m| PreparedStaffLine {
            item_index: m.index,
            id: m.mark.id,
            note: m.mark.note,
            approval: m.mark.approval,
            menu_item_id: m.item_id,
            item_name: m.name,
            size_label: m.size_label,
            quantity: m.qty,
            comp_minor: m.comp_minor,
            extras_minor: m.line_total_minor - m.comp_minor,
        })
        .collect();
    let staff_at = |i: usize| staff_lines.iter().find(|s| s.item_index == i);
    // The wire wants the raw `name` column (the backend validates against it),
    // NOT the localized label — resolve from the cached payment-method catalog.
    let raw =
        raw_payment_method(store, payment_method_id)?.ok_or_else(|| CoreError::Validation {
            field: "payment_method".into(),
            detail: "unknown payment method".into(),
        })?;
    let payment_method = raw.name.clone();
    let is_cash = raw.is_cash;
    let payment_label =
        display_label(store, locale, payment_method_id).unwrap_or_else(|| raw.name.clone());

    // A tip reduces change only when it's paid IN CASH (default = the order
    // method). A card tip leaves the cash drawer untouched.
    let tip_minor = input.tip_minor.max(0);
    let tip_is_cash = match &input.tip_payment_method_id {
        Some(id) => raw_payment_method(store, id)?
            .map(|p| p.is_cash)
            .unwrap_or(is_cash),
        None => is_cash,
    };
    let cash_tip = if tip_is_cash { tip_minor } else { 0 };

    // Price through the engine (the money source of truth). Cash carries the
    // tender + change; non-cash records neither. The cart's discount applies
    // before tax (the engine clamps it).
    let (discount_kind, discount_value) = cart::discount(store, ctx)?;
    // A split has no single tender: its legs say what each method paid.
    let is_split = input.splits.iter().any(|l| l.amount_minor > 0);
    let tendered = if is_cash && !is_split {
        Some(amount_tendered_minor)
    } else {
        None
    };
    // A combo enters the bill as its parts (contract §4), a line in a
    // deal net of its cut; a reward or a staff comp only ever lands on a
    // plain line (the refusals above and in the cart see to it).
    let priced_lines: Vec<Vec<pricing::CartLine>> = lines
        .iter()
        .enumerate()
        .map(|(i, l)| {
            let mut out = cart::bill_lines_of_view(l);
            if l.kind != crate::menu::KIND_COMBO {
                if let Some(first) = out.first_mut() {
                    first.reward_units = reward_units.get(&i).copied().unwrap_or(0);
                    first.staff_comp_minor = staff_at(i).map_or(0, |s| s.comp_minor);
                }
            }
            out
        })
        .collect();
    // What each cart line adds to the subtotal on THIS sale (the reward and
    // the staff comp out): the weight of a line when the sale is split across
    // the people who served it (`serve_split`).
    let serve_lines = crate::serve_split::cart_serve_lines(&lines, |i, _| {
        priced_lines.get(i).map_or(0, |of_line| {
            crate::tax::Minor::saturating_sum(
                pricing::line_nets(of_line)
                    .into_iter()
                    .map(crate::tax::Minor::new),
            )
            .get()
        })
    });
    let priced = pricing::price_cart(PriceCartInput {
        lines: priced_lines.into_iter().flatten().collect(),
        discount_kind,
        discount_value,
        tax_rate: policy.tax_rate.to_f64().unwrap_or(0.0),
        tax_inclusive: policy.tax_inclusive,
        service_charge_rate: policy.service_charge_rate.to_f64().unwrap_or(0.0),
        service_charge_taxable: policy.service_charge_taxable,
        amount_tendered: tendered,
        cash_tip,
    });

    // NOTHING NEGATIVE ENTERS THE OUTBOX (owner, 2026-09-18).
    //
    // This is the last gate before a sale is queued, and the only one that
    // sees the WHOLE bill: `cart::reject_if_negative` catches a bad line as it
    // is put down, but a reward, a discount and a tax policy all land here. A
    // queued negative order is the worst of both worlds — the teller believes
    // it sold, and the server refuses it hours later into a dead-letter nobody
    // is standing next to. So it never enters the queue at all.
    //
    // The discount is NOT part of this: `price_cart` caps it to the subtotal
    // by the shared engine, so it cannot be what drives the bill under. Only a
    // price can, and a price the till cannot fix is not a sale it may ring.
    if crate::tax::negative_part(&crate::tax::Breakdown {
        subtotal: crate::tax::Minor::new(priced.subtotal_minor),
        discount: crate::tax::Minor::new(priced.discount_minor),
        service_charge: crate::tax::Minor::new(priced.service_charge_minor),
        tax: crate::tax::Minor::new(priced.tax_minor),
        total: crate::tax::Minor::new(priced.total_minor),
        net: crate::tax::Minor::new(priced.total_minor)
            .saturating_sub(crate::tax::Minor::new(priced.tax_minor)),
    })
    .is_some()
    {
        return Err(CoreError::Validation {
            field: "total".into(),
            detail: "This order works out to less than nothing, so it can't be rung up. Check the prices and the extras."
                .into(),
        });
    }
    // A split leg of its own. The sum check below floors each leg at zero, so a
    // leg of -500 beside one of +500 would fail it with an arithmetic message
    // about a total that looks right on screen.
    // Each leg as madar-shared's tender rules read it (`bill::Leg`); whether a
    // leg is cash does not matter to the checks made here.
    let legs: Vec<madar_money::bill::Leg> = input
        .splits
        .iter()
        .map(|l| madar_money::bill::Leg {
            amount: crate::tax::Minor::new(l.amount_minor),
            is_cash: false,
        })
        .collect();
    if let Some(bad) = madar_money::bill::negative_leg(&legs) {
        return Err(CoreError::Validation {
            field: "splits".into(),
            detail: format!(
                "a payment of {} is less than nothing — check the split",
                bad.amount
            ),
        });
    }

    // A cart already sent to the kitchen screen sells under that key: its
    // ticket there is this order's (`cart::kitchen_key`).
    let order_id = cart::kitchen_key(store, ctx)?.unwrap_or_else(uuid::Uuid::new_v4);

    let mut items = lines_to_wire_items(&lines)?;
    // A staff drink rides its order line (staff-drink-comp-contract §2): the
    // id is the `staff_drinks` row's id and its idempotency key, `comp_minor`
    // is this till's comp for the WHOLE line. Unit prices stay normal; the
    // order's subtotal and total above are already net of the comp.
    // `overspent` is the caller's to set — it holds the pool's count. Only
    // this path adds the field: a ticket's lines never carry one.
    for s in &staff_lines {
        let (Some(item), Ok(id)) = (items.get_mut(s.item_index), uuid::Uuid::parse_str(&s.id))
        else {
            continue;
        };
        let mut sd = models::StaffDrinkLine::new(id, s.note.trim().to_string());
        sd.comp_minor = Some(Some(wire_money(s.comp_minor, "comp_minor")?));
        sd.overspent = Some(Some(false));
        item.staff_drink = Some(Some(Box::new(sd)));
    }

    let mut request =
        models::CreateOrderRequest::new(branch_uuid, items, payment_method.clone(), shift_uuid);
    // Exactly-once: the in-body idempotency key IS the client order id. It rides
    // inside the persisted outbox payload, so a replay after a lost response —
    // even months later — dedups against `orders.idempotency_key` server-side.
    request.idempotency_key = Some(Some(order_id));
    request.deals = wire_deals(store, ctx)?;
    request.subtotal = Some(Some(wire_money(priced.subtotal_minor, "subtotal")?));
    request.tax_amount = Some(Some(wire_money(priced.tax_minor, "tax_amount")?));
    request.total_amount = Some(Some(wire_money(priced.total_minor, "total_amount")?));
    // Written as chrono's serde wrote the parsed value (`…Z` for this UTC
    // stamp), the text the queued payload and the wire always carried.
    request.created_at = madar_time::wire::parse_rfc3339(&now_rfc3339)
        .map(crate::time_compat::serde_text)
        .map(Some);
    // Split legs must cover the bill exactly, or the server refuses the sale
    // after it has left the till (a queued one dead-letters).
    if is_split {
        if let Err(legs) =
            madar_money::bill::legs_cover(&legs, crate::tax::Minor::new(priced.total_minor))
        {
            return Err(CoreError::Validation {
                field: "splits".into(),
                detail: format!(
                    "split payments ({legs}) must sum to the total ({})",
                    priced.total_minor
                ),
            });
        }
    }
    // A split sends no tender: a 0 here was stored as "Cash 0.00".
    if is_cash && !is_split {
        request.amount_tendered = Some(Some(wire_money(amount_tendered_minor, "amount_tendered")?));
        request.change_given = Some(Some(wire_money(priced.change_given_minor, "change_given")?));
    }
    // Tip, customer, notes (the backend prices the tip separately from the total).
    if tip_minor > 0 {
        request.tip_amount = Some(Some(wire_money(tip_minor, "tip_amount")?));
        let tip_method = input
            .tip_payment_method_id
            .as_ref()
            .and_then(|id| raw_payment_method(store, id).ok().flatten())
            .map(|p| p.name)
            .unwrap_or_else(|| payment_method.clone());
        request.tip_payment_method = Some(Some(tip_method));
    }
    // Who and which lines — never a price. The server looks the reward up in the
    // branch's catalogue, checks the balance against the WHOLE basket, and
    // refuses the sale outright if it does not cover it.
    request.service_mode = input.dine_in.then(|| Some("dine_in".to_string()));
    request.loyalty_customer_id = input
        .loyalty_customer_id
        .as_deref()
        .and_then(|id| uuid::Uuid::parse_str(id).ok())
        .map(Some);
    let (gift, rewards) = split_gift(&input.loyalty_redemptions);
    if let Some(g) = gift {
        request.loyalty_birthday_gift = Some(Some(Box::new(models::LoyaltyGiftInput {
            item_index: Some(Some(g.item_index)),
            ticket_line_id: None,
        })));
    }
    if !rewards.is_empty() {
        request.loyalty_redemptions = Some(
            rewards
                .iter()
                .map(|r| models::LoyaltyRedemptionInput {
                    item_index: Some(Some(r.item_index)),
                    ticket_line_id: None,
                    units: Some(Some(r.units)),
                    // Absent for track 1: the request every released till sends.
                    track: r.track.filter(|t| *t > 1).map(Some),
                })
                .collect(),
        );
    }
    request.customer_name = input
        .customer_name
        .clone()
        .filter(|s| !s.trim().is_empty())
        .map(Some);
    request.customer_id = input
        .customer_id
        .as_deref()
        .and_then(|id| uuid::Uuid::parse_str(id).ok())
        .map(Some);
    // The teller's typed note wins; otherwise the cart's own order note.
    request.notes = input
        .notes
        .clone()
        .filter(|s| !s.trim().is_empty())
        .or(crate::cart::note(store, ctx)?)
        .map(Some);
    // What only the kitchen reads, for its screens; its paper has it already.
    let (noted, note) = cart::noted_for_screen(store, ctx, locale)?;
    let for_kitchen = crate::kds::kitchen_notes(&noted, note.as_deref());
    request.kitchen_notes = (!for_kitchen.is_empty()).then_some(for_kitchen);
    // Split payments: resolve each leg's method to its raw name.
    if !input.splits.is_empty() {
        let legs: Vec<models::PaymentSplitInput> = input
            .splits
            .iter()
            .filter_map(|s| {
                let name = raw_payment_method(store, &s.payment_method_id)
                    .ok()
                    .flatten()?
                    .name;
                Some(
                    wire_money(s.amount_minor, "splits").map(|amount| models::PaymentSplitInput {
                        amount,
                        method: name,
                        reference: None,
                    }),
                )
            })
            .collect::<CoreResult<_>>()?;
        if !legs.is_empty() {
            request.payment_splits = Some(Some(legs));
        }
    }
    // Record the applied discount verbatim (the engine already clamped it).
    if discount_kind != DiscountKind::None {
        let dtype = match discount_kind {
            DiscountKind::Percentage => "percentage",
            DiscountKind::Fixed => "fixed",
            DiscountKind::None => "",
        };
        request.discount_id = cart::discount_id(store, ctx)?
            .and_then(|id| uuid::Uuid::parse_str(&id).ok())
            .map(Some);
        request.discount_type = Some(Some(dtype.into()));
        request.discount_value = Some(Some(discount_value));
        request.discount_amount = Some(Some(wire_money(priced.discount_minor, "discount_amount")?));
        // Which act it was (phase 6) and its percentage in basis points; who
        // applied it and the approval are stamped by the caller, which holds
        // the session.
        request.discount_kind = cart::discount_act(store, ctx)?.map(Some);
        if discount_kind == DiscountKind::Percentage {
            request.discount_percent_bps = Some(Some(wire_i32(
                crate::discounts::bps_of_rate(discount_value),
                "discount_percent_bps",
            )?));
        }
    }

    // Mint the per-shift display number (predicted, NOT sent) + the client-
    // authoritative order_ref (SENT, stored verbatim) so the offline ring-up receipt
    // is byte-identical to the synced reprint.
    let (mint_number, mint_ref) = match mint_order_ref(store, till_id, &now_rfc3339) {
        Some((n, r)) => (Some(n), Some(r)),
        None => (None, None),
    };
    request.order_ref = mint_ref.clone().map(Some);
    let track_names = if input
        .loyalty_redemptions
        .iter()
        .any(|r| r.track.is_some_and(|t| t > 1))
    {
        crate::loyalty::feed_track_names(store, branch_id, locale)
    } else {
        Vec::new()
    };
    let receipt = ReceiptView {
        voided: None,
        local_order_id: order_id.to_string(),
        order_number: mint_number,
        display_number: mint_number
            .map(|n| display_number(&device_code_or_default(store), n))
            .unwrap_or_default(),
        order_ref: mint_ref,
        is_voided: false,
        lines: lines
            .iter()
            .enumerate()
            .map(|(i, l)| {
                let mut line = receipt_line_from_cart(l);
                line.note = note_with_mode(line.note.take(), l.dine_in, input.dine_in, locale);
                let units = reward_units.get(&i).copied().unwrap_or(0);
                if units > 0 {
                    line.line_total_minor -=
                        crate::loyalty::covered_minor(l.line_total_minor, l.qty, units);
                    let asked = input
                        .loyalty_redemptions
                        .iter()
                        .find(|r| r.item_index as usize == i);
                    let track = asked.and_then(|r| r.track).filter(|t| *t > 1);
                    let name = track
                        .and_then(|t| track_names.iter().find(|(p, _)| *p == t))
                        .map(|(_, n)| n.as_str());
                    line.reward_label = Some(crate::loyalty::cover_label(
                        units,
                        name,
                        asked.is_some_and(|r| r.gift),
                        locale,
                    ));
                }
                if let Some(s) = staff_at(i) {
                    line.staff_label = Some(crate::i18n::tr(locale, "staff_pool.badge"));
                    line.staff_comp_minor = s.comp_minor;
                }
                line
            })
            .collect(),
        payment_label,
        subtotal_minor: priced.subtotal_minor,
        discount_minor: priced.discount_minor,
        tax_minor: priced.tax_minor,
        service_charge_minor: priced.service_charge_minor,
        tax_inclusive: policy.tax_inclusive,
        tax_rate: policy.tax_rate.to_f64().unwrap_or(0.0),
        service_charge_waived_minor: 0,
        service_charge_waived_by_name: None,
        delivery_fee_minor: 0,
        total_minor: priced.total_minor,
        tip_minor,
        amount_tendered_minor: if is_cash && !is_split {
            amount_tendered_minor
        } else {
            0
        },
        change_minor: priced.change_given_minor,
        is_cash,
        customer_name: input.customer_name.clone().filter(|s| !s.trim().is_empty()),
        teller_name: None,    // the FFI fills this from the session
        served_by_name: None, // and this from the person picked
        is_delivery: false,
        delivery_channel: None,
        customer_phone: None,
        delivery_address: None,
        delivery_zone: None,
        delivery_ref: None,
        payment_hint: None,
        delivery_notes: None,
        // The note this sale was sent with (the teller's, else the cart's).
        note: note_text(request.notes.clone().flatten().as_deref()),
        queued_offline: true, // the FFI flips this to false if the drain sends it now
        created_at: now_rfc3339.clone(),
        loyalty_notice: None,
        staff_notice: None,
        deals: crate::deals::load_apps(store, ctx)
            .into_iter()
            .map(|a| ReceiptDealView {
                name: a.name,
                discount_minor: a.discount,
            })
            .collect(),
        payments: input
            .splits
            .iter()
            .filter(|leg| leg.amount_minor > 0)
            .map(|leg| ReceiptPaymentView {
                label: display_label(store, locale, &leg.payment_method_id)
                    .unwrap_or_else(|| leg.payment_method_id.clone()),
                amount_minor: leg.amount_minor,
            })
            .collect(),
        service_mode: Some(if input.dine_in { "dine_in" } else { "takeaway" }.to_string()),
    };

    Ok(Prepared {
        order_id,
        command: CheckoutCommand {
            request,
            device: None,
            started_by: None,
            approval: None,
        },
        receipt,
        event_at: now_rfc3339,
        staff_lines,
        serve_lines,
    })
}

/// The reward units the checkout asks for, per cart line, checked for shape:
/// a line that exists, one reward per line, and no more
/// units than the line holds. Affordability, the catalogue and the shop's cap
/// are [`crate::loyalty::reward_board`]'s, checked against a fresh lookup
/// before the sale is queued.
/// The detail a sale refused for naming one line as both carries; the host
/// maps it to `staff_pool.not_a_reward`.
pub const STAFF_DRINK_NOT_A_REWARD: &str = "a staff drink cannot also be taken as a reward";
/// A reward named on a combo line (`combo.reward`, the server's `REWARD_IN_COMBO`).
pub const REWARD_IN_COMBO: &str = "Rewards can't be used inside a combo.";
/// A reward named on a line in a deal (`deal.reward`).
pub const REWARD_IN_DEAL: &str = "This item is in a deal, so it can't also be a reward.";

pub(crate) fn reward_units_by_line(
    lines: &[cart::CartLineView],
    asked: &[CheckoutRedemption],
) -> CoreResult<std::collections::HashMap<usize, i64>> {
    let mut out = std::collections::HashMap::new();
    for r in asked {
        let i = r.item_index as usize;
        let bad = |detail: &str| CoreError::Validation {
            field: "loyalty".into(),
            detail: detail.into(),
        };
        let line = lines
            .get(i)
            .ok_or_else(|| bad("a reward names a line that is not in the cart"))?;
        if line.staff_drink.is_some() {
            return Err(bad(STAFF_DRINK_NOT_A_REWARD));
        }
        // C7: stamps per item, but no reward inside a combo; and a line in
        // a deal is already discounted.
        if line.kind == crate::menu::KIND_COMBO {
            return Err(bad(REWARD_IN_COMBO));
        }
        if line.deal_cut_minor > 0 {
            return Err(bad(REWARD_IN_DEAL));
        }
        if r.units < 1 || r.units as i64 > line.qty {
            return Err(bad("a reward covers more units than the line holds"));
        }
        if out.insert(i, r.units as i64).is_some() {
            return Err(bad("one reward per line"));
        }
    }
    Ok(out)
}

/// Project a cart line into its printable receipt line, carrying
/// the full modifier breakdown so the receipt matches the order.
fn receipt_line_from_cart(l: &cart::CartLineView) -> ReceiptLineView {
    let addons = l
        .addons
        .iter()
        // A dose of nothing is not a charged add-on (the kitchen chit says
        // it), unless an optional one was asked for at zero ("Sada").
        .filter(|a| !a.is_unasked_zero_dose())
        .map(|a| ReceiptModifierView {
            name: cart::addon_word(&a.name, a.qty),
            price_minor: a.price_modifier_minor * a.qty.max(1),
        })
        .collect();
    let optionals = l
        .optionals
        .iter()
        .map(|o| ReceiptModifierView {
            name: o.name.clone(),
            price_minor: o.price_minor,
        })
        .collect();
    let parts = l
        .parts
        .iter()
        .map(|p| {
            // Whole-line figures: a pick's units on the line are its count
            // per combo times the combos.
            let times = p.qty.max(1) * l.qty.max(1);
            ReceiptPartView {
                name: p.item_name.clone(),
                qty: times,
                size_label: p.size_label.clone().filter(|s| !s.is_empty()),
                slot_name: Some(p.slot_name.clone()).filter(|s| !s.is_empty()),
                surcharge_minor: p.surcharge_minor * times,
                addons: p
                    .addons
                    .iter()
                    .filter(|a| !a.is_unasked_zero_dose())
                    .map(|a| ReceiptModifierView {
                        name: cart::addon_word(&a.name, a.qty),
                        price_minor: a.price_modifier_minor * a.qty.max(1) * times,
                    })
                    .collect(),
                optionals: p
                    .optionals
                    .iter()
                    .map(|o| ReceiptModifierView {
                        name: o.name.clone(),
                        price_minor: o.price_minor * times,
                    })
                    .collect(),
                note: note_text(p.notes.as_deref()),
            }
        })
        .collect();
    ReceiptLineView {
        name: l.name.clone(),
        qty: l.qty,
        size_label: l.size_label.clone().filter(|s| !s.is_empty()),
        line_total_minor: l.line_total_minor,
        reward_label: None,
        staff_label: None,
        staff_comp_minor: 0,
        addons,
        optionals,
        kind: l.kind.clone(),
        unit_price_minor: l.unit_price_minor,
        parts,
        deal_minor: l.deal_cut_minor,
        note: note_text(l.notes.as_deref()),
    }
}

/// A note as the receipt prints it: trimmed, a blank one dropped.
pub(crate) fn note_text(note: Option<&str>) -> Option<String> {
    note.map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
}

/// A line that goes its OWN way (dine in / pickup) says so in front of its
/// note, wherever a line's note prints: the receipt, a reprint, the kitchen
/// slip. A line going the order's way (`line` absent or equal) is untouched.
pub(crate) fn note_with_mode(
    note: Option<String>,
    line: Option<bool>,
    order_dine_in: bool,
    locale: &str,
) -> Option<String> {
    let Some(dine_in) = line.filter(|d| *d != order_dine_in) else {
        return note;
    };
    let word = crate::i18n::tr(
        locale,
        if dine_in {
            "charge.dine_in"
        } else {
            "charge.pickup"
        },
    );
    Some(match note {
        Some(n) => format!("{word} — {n}"),
        None => word,
    })
}

#[cfg(test)]
mod line_mode_tests {
    use super::note_with_mode;

    #[test]
    fn a_line_going_its_own_way_says_so_in_front_of_its_note() {
        let n = |note: Option<&str>, line, order| {
            note_with_mode(note.map(str::to_string), line, order, "en")
        };
        assert_eq!(n(None, None, false), None);
        assert_eq!(
            n(Some("no sugar"), Some(false), false).as_deref(),
            Some("no sugar")
        );
        assert_eq!(n(None, Some(true), false).as_deref(), Some("Dine in"));
        assert_eq!(
            n(Some("no sugar"), Some(true), false).as_deref(),
            Some("Dine in — no sugar")
        );
        assert_eq!(n(None, Some(false), true).as_deref(), Some("Pickup"));
        assert_eq!(n(None, Some(true), true), None);
    }
}

/// A combo line on the wire (COMBOS_CONTRACT §3.1): the combo's id at its
/// price P as charged, and its picks — each with its size (explicit, so the
/// server prices the same part), its add-ons at their charged prices, and
/// the replay figures `share` and `surcharge` per combo unit. The cart holds
/// a pick's surcharge per PICK unit; a pick of two cookies at +5.00 is +10.00
/// per combo, and that is what is sent (MONEY-4: the server read the per-pick
/// figure as per combo and recorded the part 5.00 short). Live, the
/// server prices every part itself and ignores the figures; on replay it
/// keeps them and flags a difference (`menu.combos:price_mismatch`).
fn combo_wire_item(l: &cart::CartLineView) -> CoreResult<models::OrderItemInput> {
    let mut item = models::OrderItemInput::new(wire_i32(l.qty, "quantity")?);
    item.menu_item_id = uuid::Uuid::parse_str(&l.item_id).ok().map(Some);
    item.unit_price = Some(Some(wire_money(l.unit_price_minor, "unit_price")?));
    item.service_mode = line_service_mode(l);
    item.notes = note_text(l.notes.as_deref()).map(Some);
    let mut picks = Vec::with_capacity(l.parts.len());
    for p in &l.parts {
        let (Ok(item_id), Ok(slot_id)) = (
            uuid::Uuid::parse_str(&p.item_id),
            uuid::Uuid::parse_str(&p.slot_id),
        ) else {
            continue;
        };
        {
            let mut pick = models::ComboPickInput::new(item_id, slot_id);
            pick.quantity = Some(wire_i32(p.qty, "quantity")?);
            pick.size_label = Some(p.size_label.clone());
            let addons = component_addons(&p.addons)?;
            if !addons.is_empty() {
                pick.addons = Some(addons);
            }
            let optional_ids: Vec<uuid::Uuid> = p
                .optionals
                .iter()
                .filter_map(|o| uuid::Uuid::parse_str(&o.optional_field_id).ok())
                .collect();
            if !optional_ids.is_empty() {
                pick.optional_field_ids = Some(optional_ids);
                pick.optional_prices = Some(charged_optionals(&p.optionals)?);
            }
            pick.notes = p.notes.clone().map(Some);
            pick.share = Some(Some(wire_money(p.share_minor, "share")?));
            pick.surcharge = Some(Some(wire_money(p.qty * p.surcharge_minor, "surcharge")?));
            picks.push(pick);
        }
    }
    item.combo = Some(Some(Box::new(models::ComboInput::new(picks))));
    Ok(item)
}

/// What a queued wire line comes to, for a bill shown before it syncs: a
/// combo is its picks' money as the till charged it (each pick's share, its
/// surcharges, its add-ons and its paid options, per combo unit) times the
/// combos; any other line its charged unit price, add-ons and options times
/// its quantity. A pick an older build queued names its options without a
/// price: those are priced from `option_prices` (the menu's, by id).
pub(crate) fn wire_line_total(
    it: &models::OrderItemInput,
    option_prices: &std::collections::HashMap<String, i64>,
) -> i64 {
    let addons = |v: &Option<Vec<models::AddonInput>>| -> i64 {
        cart::sum_minor(v.iter().flatten().map(|a| {
            a.unit_price
                .flatten()
                .unwrap_or(0)
                .saturating_mul(i64::from(a.quantity.unwrap_or(1).max(1)))
        }))
    };
    let unit = match it.combo.clone().flatten() {
        Some(c) => cart::sum_minor(c.picks.iter().map(|p| {
            let pq = i64::from(p.quantity.unwrap_or(1).max(1));
            let options = cart::sum_minor(p.optional_field_ids.iter().flatten().filter_map(|id| {
                p.optional_prices
                    .iter()
                    .flatten()
                    .find(|o| o.optional_field_id == *id)
                    .map(|o| o.unit_price)
                    .or_else(|| option_prices.get(&id.to_string()).copied())
            }));
            // `surcharge` is per combo unit already; add-ons and options are
            // per pick unit.
            p.share
                .flatten()
                .unwrap_or(0)
                .saturating_add(p.surcharge.flatten().unwrap_or(0))
                .saturating_add(pq.saturating_mul(addons(&p.addons).saturating_add(options)))
        })),
        None => it
            .unit_price
            .flatten()
            .unwrap_or(0)
            .saturating_add(addons(&it.addons))
            .saturating_add(cart::sum_minor(
                it.optional_prices.iter().flatten().map(|o| o.unit_price),
            )),
    };
    unit.saturating_mul(i64::from(it.quantity))
}

/// The applied deals as the order carries them (§3.1): by line index, with
/// the till's discount (kept on replay).
fn wire_deals(
    store: &Store,
    ctx: cart::Ctx<'_>,
) -> CoreResult<Option<Vec<models::DealApplicationInput>>> {
    let apps = crate::deals::wire_apps(store, ctx)?;
    if apps.is_empty() {
        return Ok(None);
    }
    let mut out = Vec::with_capacity(apps.len());
    for a in apps {
        let Ok(id) = uuid::Uuid::parse_str(&a.deal_rule_id) else {
            continue;
        };
        let lines = a
            .lines
            .iter()
            .map(|l| {
                let index = i64::try_from(l.line_index).unwrap_or(i64::MAX);
                Ok(models::DealLineInput::new(
                    wire_i32(index, "line_index")?,
                    wire_i32(l.units, "units")?,
                ))
            })
            .collect::<CoreResult<_>>()?;
        let mut d = models::DealApplicationInput::new(id, lines, wire_i32(a.times, "times")?);
        d.discount = Some(Some(wire_money(a.discount, "discount")?));
        out.push(d);
    }
    Ok(Some(out))
}

/// Wire `AddonInput`s from cart addons — the CHARGED unit price recorded
/// verbatim (so an offline order equals the receipt). A dose add-on
/// (`crate::dose`) goes out as `quantity: 1` with its `amount`; an ordinary
/// add-on carries no `amount`, as before.
fn component_addons(addons: &[cart::CartAddonView]) -> CoreResult<Vec<models::AddonInput>> {
    addons
        .iter()
        .filter_map(|a| {
            let id = uuid::Uuid::parse_str(&a.addon_item_id).ok()?;
            let mut ai = models::AddonInput::new(id);
            Some((|| {
                ai.quantity = Some(wire_i32(a.qty, "quantity")?);
                ai.unit_price = Some(Some(wire_money(a.price_modifier_minor, "unit_price")?));
                // A dose says its AMOUNT, in real units, zero included: the
                // server reads a dose option without one as "nothing said"
                // and makes the drink at the size's own amount.
                if let Some(d) = a.dose {
                    ai.amount = Some(Some(madar_catalog::dose::from_ticks(d.decimals, d.ticks)));
                    // Someone dialled it: the server then takes an optional
                    // dose's zero as an asked-for "none" ("Sugar: Sada"). An
                    // older till sends no marker, and its zero is an untouched
                    // dial. A dose left at the size's own amount says nothing.
                    if d.dialled {
                        ai.amount_asked = Some(Some(true));
                    }
                }
                Ok(ai)
            })())
        })
        .collect()
}

fn parse_uuid(s: &str, field: &str) -> CoreResult<uuid::Uuid> {
    uuid::Uuid::parse_str(s).map_err(|_| CoreError::Validation {
        field: field.into(),
        detail: "bad uuid".into(),
    })
}

/// Cash physically in the drawer for ONE queued order: the cash leg(s) of the
/// sale PLUS a cash tip. A SPLIT order contributes only its cash legs (not the
/// whole total — the card/wallet legs aren't drawer cash); a single-method order
/// contributes its total only when that method is cash. The backend prices the
/// tip separately from `total_amount`, so a CASH tip (its own method, or the
/// order's method when none was chosen) is added on top.
fn order_cash_in_drawer(
    req: &models::CreateOrderRequest,
    cash_names: &std::collections::HashSet<String>,
) -> i64 {
    let sale_cash: i64 = match req.payment_splits.as_ref().and_then(|s| s.as_ref()) {
        Some(legs) if !legs.is_empty() => legs
            .iter()
            .filter(|l| cash_names.contains(&l.method))
            .map(|l| l.amount)
            .sum(),
        _ if cash_names.contains(&req.payment_method) => req.total_amount.flatten().unwrap_or(0),
        _ => 0,
    };
    let tip = req.tip_amount.flatten().unwrap_or(0);
    let tip_cash = if tip > 0 {
        let tip_method = req
            .tip_payment_method
            .as_ref()
            .and_then(|m| m.as_ref())
            .map(|s| s.as_str())
            .unwrap_or(req.payment_method.as_str());
        if cash_names.contains(tip_method) {
            tip
        } else {
            0
        }
    } else {
        0
    };
    sale_cash + tip_cash
}

/// All-shifts aggregate of still-queued cash (cash legs + cash tips + movements).
/// Production scopes per-shift via [`queued_cash_total_for`] (a prior shift's
/// undrained cash must not inflate the current drawer); this unscoped roll-up is
/// retained to exercise the shared [`order_cash_in_drawer`] aggregation.
#[cfg(test)]
pub(crate) fn queued_cash_total(store: &Store) -> CoreResult<i64> {
    let raw = menu::cached_payment_methods(store)?;
    let cash_names: std::collections::HashSet<String> = raw
        .iter()
        .filter(|p| p.is_cash)
        .map(|p| p.name.clone())
        .collect();
    let mut total = 0i64;
    for item in store.list_active_of_types(&["create_order", "cash_movement"])? {
        // `inflight` = already sent to the server, so a freshly-fetched shift report
        // already reflects it. Counting it here too would DOUBLE it in the drawer
        // during the lost-response window. `pending`/`dead` cash is in the drawer
        // but NOT on the server, so it's still added.
        if item.status == "inflight" {
            continue;
        }
        match item.op_type.as_str() {
            // A still-queued cash sale: the cash leg(s) + any cash tip are in the drawer.
            "create_order" => {
                if let Ok(cmd) = serde_json::from_str::<CheckoutCommand>(&item.payload) {
                    total += order_cash_in_drawer(&cmd.request, &cash_names);
                }
            }
            // A queued pay-in/pay-out (signed): the drawer already moved.
            "cash_movement" => {
                if let Ok(cmd) =
                    serde_json::from_str::<crate::till::CashMovementCommand>(&item.payload)
                {
                    total += cmd.request.amount;
                }
            }
            _ => {}
        }
    }
    Ok(total)
}

/// Like [`queued_cash_total`] but scoped to ONE shift — for reconstructing a past
/// OFFLINE shift's Z-report (the drawer holds that shift's queued cash sales +
/// movements). Matches the outbox row's `till_id`.
pub(crate) fn queued_cash_total_for(store: &Store, till_id: &str) -> CoreResult<i64> {
    let raw = menu::cached_payment_methods(store)?;
    let cash_names: std::collections::HashSet<String> = raw
        .iter()
        .filter(|p| p.is_cash)
        .map(|p| p.name.clone())
        .collect();
    let mut total = 0i64;
    let types = [
        "create_order",
        "cash_movement",
        crate::giveback::VOID_LINES,
        crate::giveback::REFUND_SPLIT,
        crate::giveback::PAY_OUT,
    ];
    for item in store.list_active_of_types(&types)? {
        if item.till_id.as_deref() != Some(till_id) {
            continue;
        }
        // Inflight = already sent → the synced report counts it; skip to avoid a
        // double in the lost-response window (see queued_cash_total).
        if item.status == "inflight" {
            continue;
        }
        match item.op_type.as_str() {
            "create_order" => {
                if let Ok(cmd) = serde_json::from_str::<CheckoutCommand>(&item.payload) {
                    total += order_cash_in_drawer(&cmd.request, &cash_names);
                }
            }
            "cash_movement" => {
                if let Ok(cmd) =
                    serde_json::from_str::<crate::till::CashMovementCommand>(&item.payload)
                {
                    total += cmd.request.amount;
                }
            }
            op if crate::giveback::NEW_ACTS.contains(&op) => {
                let payload = serde_json::from_str(&item.payload).unwrap_or_default();
                total -= crate::giveback::handed_by(&payload, |m| cash_names.contains(m));
            }
            _ => {}
        }
    }
    Ok(total)
}

/// The raw cached payment method (carries the untranslated `name` + `is_cash`).
pub(crate) fn raw_payment_method(
    store: &Store,
    id: &str,
) -> CoreResult<Option<menu::CachedPaymentMethod>> {
    let list = menu::cached_payment_methods(store)?;
    Ok(list.into_iter().find(|p| p.id.to_string() == id))
}

/// The localized label for the receipt (falls back to the raw name).
/// How many minor digits a currency's amounts carry (ISO 4217). Most carry
/// two; the Gulf's dinars three; the yen none. An unknown code is two.
pub fn currency_minor_digits(currency: &str) -> u32 {
    match currency.trim().to_ascii_uppercase().as_str() {
        "BHD" | "IQD" | "JOD" | "KWD" | "LYD" | "OMR" | "TND" => 3,
        "JPY" | "KRW" | "VND" | "CLP" | "ISK" | "UGX" | "XAF" | "XOF" => 0,
        _ => 2,
    }
}

/// One round-note button beside Exact on the cash tender.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CashQuickTenderView {
    pub amount_minor: i64,
    /// The note as a person says it: `200`, never `200.00`.
    pub label: String,
}

/// The notes people actually hand over, in major units.
const CASH_NOTES: [i64; 9] = [5, 10, 20, 50, 100, 200, 500, 1000, 2000];

/// The two smallest round notes that COVER `due_minor`, including one that is
/// exactly the due — a customer paying 50.00 with a 50 is the commonest cash
/// sale, and skipping that note offered only 100 and 200. Scaled by the
/// currency's own minor digits rather than assuming hundredths.
pub fn cash_quick_tenders(due_minor: i64, currency: &str) -> Vec<CashQuickTenderView> {
    if due_minor <= 0 {
        return Vec::new();
    }
    let scale = 10_i64.pow(currency_minor_digits(currency));
    CASH_NOTES
        .iter()
        .map(|note| note * scale)
        .filter(|amount| *amount >= due_minor)
        .take(2)
        .map(|amount| CashQuickTenderView {
            amount_minor: amount,
            label: (amount / scale).to_string(),
        })
        .collect()
}

/// The tender screen's figures for what the teller has picked and typed.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct TenderSummaryView {
    /// What the Charge bar takes: the due plus the tip, split or not — a split
    /// allocates the DUE across methods and the tip still rides on top.
    pub charge_total_minor: i64,
    /// What the cash in hand must reach: the due, plus the tip when the tip is
    /// paid in cash (it comes out of the same drawer).
    pub due_cash_minor: i64,
    pub change_minor: i64,
    pub short_minor: i64,
    pub split_allocated_minor: i64,
    /// Must reach zero before a split can charge. Negative when over-allocated.
    pub split_remaining_minor: i64,
    /// The hero's word: `order.total` for a figure someone priced (a cart, a
    /// server-priced bill, an online order); `order.subtotal` only for a fire
    /// still in the outbox that nobody has priced yet.
    pub due_label_key: String,
    pub due_is_subtotal: bool,
    /// Change is only honest when the due is the whole bill: always for a
    /// priced figure; an unpriced subtotal only when nothing goes on top.
    pub shows_change: bool,
}

/// Price the tender in hand. Pure arithmetic over what the screen holds, kept
/// here so the Charge sheet renders figures instead of computing them.
pub fn tender_summary(
    due_minor: i64,
    tip_minor: i64,
    tip_is_cash: bool,
    tendered_minor: i64,
    split_amounts: &[i64],
    due_priced: bool,
    adds_on_top: bool,
) -> TenderSummaryView {
    use crate::tax::Minor;
    let due = Minor::new(due_minor);
    let tendered = Minor::new(tendered_minor);
    let tip = Minor::new(tip_minor).max(Minor::ZERO);
    let due_cash = due.saturating_add(if tip_is_cash { tip } else { Minor::ZERO });
    let allocated = Minor::saturating_sum(
        split_amounts
            .iter()
            .copied()
            .filter(|a| *a > 0)
            .map(Minor::new),
    );
    TenderSummaryView {
        charge_total_minor: due.saturating_add(tip).get(),
        due_cash_minor: due_cash.get(),
        change_minor: tendered.saturating_sub(due_cash).max(Minor::ZERO).get(),
        short_minor: due_cash.saturating_sub(tendered).max(Minor::ZERO).get(),
        split_allocated_minor: allocated.get(),
        split_remaining_minor: due.saturating_sub(allocated).get(),
        due_label_key: if due_priced {
            "order.total"
        } else {
            "order.subtotal"
        }
        .to_string(),
        due_is_subtotal: !due_priced,
        shows_change: due_priced || !adds_on_top,
    }
}

/// "Rest here": what [target]'s leg becomes so the split covers the due —
/// its own amount plus whatever every leg together still leaves, never
/// below zero.
pub fn split_rest_here(due_minor: i64, legs: &[CheckoutSplit], target: &str) -> i64 {
    use crate::tax::Minor;
    let allocated = Minor::saturating_sum(legs.iter().map(|l| Minor::new(l.amount_minor.max(0))));
    let own = legs
        .iter()
        .find(|l| l.payment_method_id == target)
        .map_or(0, |l| l.amount_minor.max(0));
    Minor::new(own)
        .saturating_add(Minor::new(due_minor))
        .saturating_sub(allocated)
        .max(Minor::ZERO)
        .get()
}

/// A typed leg auto-fills the split: when exactly one OTHER method is still
/// open (never typed, or the leg filled automatically before), that leg
/// takes the rest. `legs` is every method in order with its amount (zero
/// when empty); `typed` the ids a person has typed into. Returns the leg to
/// fill and its amount, or none when the teller must decide.
pub fn split_auto_fill(
    due_minor: i64,
    legs: &[CheckoutSplit],
    typed: &[String],
    typed_id: &str,
) -> Option<CheckoutSplit> {
    let mut open = legs
        .iter()
        .filter(|l| l.payment_method_id != typed_id)
        .filter(|l| !typed.iter().any(|t| t == &l.payment_method_id));
    let only = open.next()?;
    if open.next().is_some() {
        return None;
    }
    Some(CheckoutSplit {
        payment_method_id: only.payment_method_id.clone(),
        amount_minor: split_rest_here(due_minor, legs, &only.payment_method_id),
    })
}

/// A way switched off while it was being charged keeps its name: the sale was
/// paid by it all the same.
fn display_label(store: &Store, locale: &str, id: &str) -> Option<String> {
    let methods = menu::cached_payment_methods(store).ok()?;
    let used = methods.iter().find(|p| p.id.to_string() == id)?;
    Some(crate::till_views::method_label(
        std::slice::from_ref(used),
        &used.name,
        locale,
    ))
}

#[cfg(test)]
mod tests {
    fn tax_policy_at(rate: f64) -> crate::tax::TaxPolicy {
        use std::str::FromStr;
        crate::tax::TaxPolicy {
            tax_rate: rust_decimal::Decimal::from_str(&rate.to_string()).unwrap(),
            ..Default::default()
        }
    }

    use super::*;

    #[test]
    fn wire_i32_takes_i32_max_and_refuses_one_past_it() {
        assert_eq!(
            wire_i32(i64::from(i32::MAX), "total_amount").unwrap(),
            i32::MAX
        );
        assert_eq!(wire_i32(-5, "x").unwrap(), -5);
        for field in ["total_amount", "splits"] {
            let err = wire_i32(i64::from(i32::MAX) + 1, field).unwrap_err();
            assert!(matches!(&err, CoreError::Validation { field: f, detail }
                if f == field && detail == "a count of 2147483648 is too large to record"));
        }
        // A split payment leg (`lib.rs`) narrows through the same fn.
        assert!(wire_i32(i64::MAX, "splits").is_err());
    }

    #[test]
    fn wire_money_keeps_the_32_bit_range_and_returns_the_figure_wide() {
        assert_eq!(
            wire_money(i64::from(i32::MAX), "total_amount").unwrap(),
            i64::from(i32::MAX)
        );
        assert_eq!(wire_money(-5, "x").unwrap(), -5);
        let err = wire_money(i64::from(i32::MAX) + 1, "total_amount").unwrap_err();
        assert!(matches!(&err, CoreError::Validation { field: f, detail }
            if f == "total_amount" && detail == "2147483648 is too large to record"));
        assert!(wire_money(i64::MAX, "splits").is_err());
    }

    /// The bug: in split mode the bar dropped the tip while the charge sent it.
    #[test]
    fn a_split_charge_total_still_carries_the_tip() {
        let t = tender_summary(17_500, 2_000, false, 0, &[10_000, 7_500], true, false);
        assert_eq!(t.charge_total_minor, 19_500);
        assert_eq!(
            t.split_remaining_minor, 0,
            "the legs cover the due, not the tip"
        );
        assert_eq!(t.split_allocated_minor, 17_500);
    }

    #[test]
    fn a_cash_tip_is_due_in_cash_and_moves_the_change() {
        let t = tender_summary(17_500, 2_000, true, 20_000, &[], true, false);
        assert_eq!(t.due_cash_minor, 19_500);
        assert_eq!(t.change_minor, 500);
        assert_eq!(t.short_minor, 0);
        let card_tip = tender_summary(17_500, 2_000, false, 17_000, &[], true, false);
        assert_eq!(card_tip.due_cash_minor, 17_500);
        assert_eq!(card_tip.short_minor, 500);
        // A negative leg never counts toward the split.
        assert_eq!(
            tender_summary(100, 0, false, 0, &[-50, 60], true, false).split_remaining_minor,
            40
        );
    }

    fn leg(id: &str, minor: i64) -> CheckoutSplit {
        CheckoutSplit {
            payment_method_id: id.into(),
            amount_minor: minor,
        }
    }

    #[test]
    fn an_unpriced_bill_says_subtotal_and_a_priced_one_total() {
        let priced = tender_summary(17_500, 0, false, 0, &[], true, true);
        assert_eq!(priced.due_label_key, "order.total");
        assert!(priced.shows_change && !priced.due_is_subtotal);
        let fire = tender_summary(17_500, 0, false, 0, &[], false, true);
        assert_eq!(fire.due_label_key, "order.subtotal");
        assert!(!fire.shows_change);
        assert!(tender_summary(1, 0, false, 0, &[], false, false).shows_change);
    }

    #[test]
    fn rest_here_tops_a_leg_up_to_the_due() {
        let legs = [leg("cash", 5_000), leg("card", 0)];
        assert_eq!(split_rest_here(17_500, &legs, "card"), 12_500);
        assert_eq!(split_rest_here(17_500, &legs, "cash"), 17_500);
        let over = [leg("cash", 20_000), leg("card", 3_000)];
        assert_eq!(split_rest_here(17_500, &over, "card"), 0);
    }

    #[test]
    fn typing_one_leg_fills_the_only_open_one() {
        let legs = [leg("cash", 5_000), leg("card", 0)];
        let typed = vec!["cash".to_string()];
        assert_eq!(
            split_auto_fill(17_500, &legs, &typed, "cash"),
            Some(leg("card", 12_500))
        );
        let three = [leg("cash", 5_000), leg("card", 0), leg("wallet", 0)];
        assert_eq!(split_auto_fill(17_500, &three, &typed, "cash"), None);
    }

    #[test]
    fn quick_tenders_include_the_note_that_is_exactly_the_due() {
        let v = cash_quick_tenders(5000, "EGP");
        let amounts: Vec<i64> = v.iter().map(|t| t.amount_minor).collect();
        assert_eq!(amounts, vec![5000, 10000]);
        assert_eq!(v[0].label, "50");
    }

    #[test]
    fn quick_tenders_cover_the_due_with_the_two_smallest_notes() {
        let v = cash_quick_tenders(17_550, "EGP");
        let labels: Vec<&str> = v.iter().map(|t| t.label.as_str()).collect();
        assert_eq!(labels, vec!["200", "500"]);
    }

    #[test]
    fn quick_tenders_scale_by_the_currency_digits() {
        // 12.500 KWD in fils: the notes are 20.000 and 50.000.
        let v = cash_quick_tenders(12_500, "KWD");
        assert_eq!(v[0].amount_minor, 20_000);
        assert_eq!(v[0].label, "20");
        // Yen carry no minor digits at all.
        let v = cash_quick_tenders(700, "JPY");
        assert_eq!(v[0].amount_minor, 1000);
        assert!(cash_quick_tenders(0, "EGP").is_empty());
        assert_eq!(currency_minor_digits("egp"), 2);
    }

    const BRANCH: &str = "00000000-0000-0000-0000-0000000000b0";
    const SHIFT: &str = "00000000-0000-0000-0000-0000000000c0";
    const ITEM: &str = "00000000-0000-0000-0000-0000000000a1";
    const CASH: &str = "00000000-0000-0000-0000-0000000000e1";
    const CARD: &str = "00000000-0000-0000-0000-0000000000e2";

    fn seed_methods(store: &Store) {
        store
            .kv_put(
                menu::K_PAYMENT_METHODS,
                r##"[
                  {"color":"#000","created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","icon":"cash","id":"00000000-0000-0000-0000-0000000000e1","is_active":true,"is_cash":true,"name":"Cash","org_id":"00000000-0000-0000-0000-0000000000ff","label_translations":{"ar":"نقدي"}},
                  {"color":"#111","created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","icon":"card","id":"00000000-0000-0000-0000-0000000000e2","is_active":true,"is_cash":false,"name":"Card","org_id":"00000000-0000-0000-0000-0000000000ff","label_translations":null}
                ]"##,
            )
            .unwrap();
    }

    fn mk_input(method: &str, tendered: i64) -> CheckoutInput {
        CheckoutInput {
            sold_by: None,
            serve_split: None,
            payment_method_id: method.into(),
            amount_tendered_minor: tendered,
            tip_minor: 0,
            tip_payment_method_id: None,
            customer_name: None,
            notes: None,
            splits: vec![],
            loyalty_customer_id: None,
            dine_in: false,
            customer_id: None,
            loyalty_redemptions: vec![],
        }
    }

    fn prep(store: &Store, method: &str, tendered: i64) -> CoreResult<Prepared> {
        prepare(
            store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &mk_input(method, tendered),
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
    }

    #[test]
    fn cash_tip_reduces_change_and_records_tip_customer_notes() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        // total = 1000 + 14% tax = 1140; tendered 1500; cash tip 200 → change 160.
        let mut input = mk_input(CASH, 1500);
        input.tip_minor = 200;
        input.customer_name = Some("Sara".into());
        input.notes = Some("no sugar".into());
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p.receipt.tip_minor, 200);
        assert_eq!(p.receipt.change_minor, 160); // 1500 - 1140 - 200
        let r = &p.command.request;
        assert_eq!(r.tip_amount, Some(Some(200)));
        assert_eq!(r.tip_payment_method, Some(Some("Cash".into()))); // defaults to order method
        assert_eq!(r.customer_name, Some(Some("Sara".into())));
        assert_eq!(r.notes, Some(Some("no sugar".into())));
        // The receipt prints the note the sale was sent with.
        assert_eq!(p.receipt.note.as_deref(), Some("no sugar"));
    }

    #[test]
    fn cash_order_assembles_priced_with_change() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::set_qty(&store, None, ITEM, 2).unwrap(); // 2 × 1000 = 2000

        let p = prep(&store, CASH, 5000).unwrap();
        let r = &p.command.request;
        assert_eq!(r.payment_method, "Cash");
        assert_eq!(r.branch_id.to_string(), BRANCH);
        assert_eq!(r.till_id.to_string(), SHIFT);
        assert_eq!(r.items.len(), 1);
        assert_eq!(r.items[0].quantity, 2);
        assert_eq!(
            r.items[0].menu_item_id,
            Some(Some(uuid::Uuid::parse_str(ITEM).unwrap()))
        );
        assert_eq!(r.items[0].unit_price, Some(Some(1000)));
        assert_eq!(r.subtotal, Some(Some(2000)));
        assert_eq!(r.tax_amount, Some(Some(280))); // round(2000 * 0.14)
        assert_eq!(r.total_amount, Some(Some(2280)));
        assert_eq!(r.amount_tendered, Some(Some(5000)));
        assert_eq!(r.change_given, Some(Some(2720))); // 5000 - 2280

        let rc = &p.receipt;
        assert_eq!(rc.payment_label, "Cash");
        assert_eq!(rc.total_minor, 2280);
        assert_eq!(rc.change_minor, 2720);
        assert!(rc.is_cash);
        assert_eq!(rc.lines.len(), 1);
        assert_eq!(rc.lines[0].qty, 2);
        assert_eq!(rc.lines[0].line_total_minor, 2000);
    }

    /// The receipt freezes the POLICY'S rate at ring-up time, printed as
    /// `"VAT (12.5%)"` — not whatever the branch's rate happens to be later,
    /// which is exactly why a reprint must read this frozen figure and not
    /// today's session.
    #[test]
    fn the_receipt_freezes_the_policys_tax_rate() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &mk_input(CASH, 5000),
            &tax_policy_at(0.125),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p.receipt.tax_rate, 0.125);
    }

    #[test]
    fn card_order_records_no_tender_or_change() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1500).unwrap();

        let p = prep(&store, CARD, 9999).unwrap(); // tendered ignored for non-cash
        let r = &p.command.request;
        assert_eq!(r.payment_method, "Card");
        assert_eq!(r.amount_tendered, None);
        assert_eq!(r.change_given, None);
        assert!(!p.receipt.is_cash);
        assert_eq!(p.receipt.amount_tendered_minor, 0);
        assert_eq!(p.receipt.change_minor, 0);
    }

    #[test]
    fn localized_label_resolves_but_wire_uses_raw_name() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();

        let p = prepare(
            &store,
            None,
            "ar",
            BRANCH,
            SHIFT,
            &mk_input(CASH, 2000),
            &tax_policy_at(0.0),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p.command.request.payment_method, "Cash"); // raw name on the wire
        assert_eq!(p.receipt.payment_label, "نقدي"); // localized on the receipt
    }

    /// The way was switched off while the sale was being charged: the sale is
    /// booked, and still says how it was paid, alone or as part of a split.
    #[test]
    fn a_way_switched_off_during_the_charge_keeps_its_name() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        let was = store.kv_get(menu::K_PAYMENT_METHODS).unwrap().unwrap();
        let off = was
            .replace(r#""is_active":true"#, r#""is_active":false"#)
            .replace(r#""name":"Cash""#, r#""name":"cash_drawer""#);
        store.kv_put(menu::K_PAYMENT_METHODS, &off).unwrap();
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let mut split = mk_input(CASH, 0);
        split.splits = vec![CheckoutSplit {
            payment_method_id: CASH.into(),
            amount_minor: 1000,
        }];
        for (input, locale, name) in [
            (mk_input(CASH, 1000), "ar", "نقدي"),
            (split, "ar", "نقدي"),
            (mk_input(CARD, 0), "en", "Card"),
        ] {
            let p = prepare(
                &store,
                None,
                locale,
                BRANCH,
                SHIFT,
                &input,
                &tax_policy_at(0.0),
                "2026-06-20T12:00:00+00:00".into(),
            )
            .unwrap();
            assert_eq!(p.receipt.payment_label, name);
            assert!(p.receipt.payments.iter().all(|l| l.label == name));
        }
    }

    // ── Nothing negative reaches the outbox (owner, 2026-09-18) ────────

    #[test]
    fn a_negative_priced_item_never_reaches_the_cart_let_alone_the_outbox() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        let err = cart::add(&store, None, ITEM, "Latte", -1000).unwrap_err();
        assert!(
            matches!(&err, CoreError::Validation { detail, .. }
                if detail.contains("less than nothing")),
            "{err:?}"
        );
        // Refused at the point of entry: the cart is untouched, so the teller
        // never reads a wrong total out to a customer and never reaches Charge.
        assert!(cart::lines(&store, None).unwrap().is_empty());
        assert_eq!(store.pending_count().unwrap(), 0);
    }

    #[test]
    fn empty_cart_is_rejected() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        let err = prep(&store, CASH, 1000).unwrap_err();
        assert!(matches!(err, CoreError::Validation { .. }));
    }

    #[test]
    fn unknown_payment_method_is_rejected() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let err = prep(&store, "00000000-0000-0000-0000-0000000000ee", 1000).unwrap_err();
        assert!(matches!(err, CoreError::Validation { .. }));
    }

    #[test]
    fn queued_cash_total_sums_only_cash_orders() {
        let store = Store::open("").unwrap();
        seed_methods(&store); // "Cash" is_cash=true, "Card" is_cash=false
        let queue = |id: &str, method: &str, total: i64| {
            let mut req = models::CreateOrderRequest::new(
                uuid::Uuid::new_v4(),
                vec![],
                method.into(),
                uuid::Uuid::new_v4(),
            );
            req.total_amount = Some(Some(total));
            let cmd = CheckoutCommand {
                request: req,
                device: None,
                started_by: None,
                approval: None,
            };
            store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "create_order".into(),
                    idempotency_key: id.into(),
                    payload: serde_json::to_string(&cmd).unwrap(),
                    event_at: "2026-06-20T12:00:00+00:00".into(),
                    ..Default::default()
                })
                .unwrap();
        };
        assert_eq!(queued_cash_total(&store).unwrap(), 0);
        queue("o1", "Cash", 2280);
        queue("o2", "Card", 1500); // not cash → excluded
        queue("o3", "Cash", 1000);
        assert_eq!(queued_cash_total(&store).unwrap(), 3280);
    }

    #[test]
    fn queued_cash_total_counts_only_cash_legs_and_cash_tips() {
        let store = Store::open("").unwrap();
        seed_methods(&store); // "Cash" is_cash=true, "Card" is_cash=false
        let push = |id: &str, req: models::CreateOrderRequest| {
            let cmd = CheckoutCommand {
                request: req,
                device: None,
                started_by: None,
                approval: None,
            };
            store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "create_order".into(),
                    idempotency_key: id.into(),
                    payload: serde_json::to_string(&cmd).unwrap(),
                    event_at: "2026-06-20T12:00:00+00:00".into(),
                    ..Default::default()
                })
                .unwrap();
        };
        let mk = || {
            models::CreateOrderRequest::new(
                uuid::Uuid::new_v4(),
                vec![],
                "Cash".into(),
                uuid::Uuid::new_v4(),
            )
        };

        // Split: total 1000 = 600 cash + 400 card → only the 600 cash leg is drawer cash.
        let mut split = mk();
        split.total_amount = Some(Some(1000));
        split.payment_splits = Some(Some(vec![
            models::PaymentSplitInput {
                amount: 600,
                method: "Cash".into(),
                reference: None,
            },
            models::PaymentSplitInput {
                amount: 400,
                method: "Card".into(),
                reference: None,
            },
        ]));
        push("split", split);
        assert_eq!(
            queued_cash_total(&store).unwrap(),
            600,
            "split counts only the cash leg, not the whole total"
        );

        // Cash order 1000 + CASH tip 150 → both in the drawer.
        let mut cash_tip = mk();
        cash_tip.total_amount = Some(Some(1000));
        cash_tip.tip_amount = Some(Some(150));
        cash_tip.tip_payment_method = Some(Some("Cash".into()));
        push("cashtip", cash_tip);

        // Card order 2000 + CASH tip 200 → only the tip is drawer cash.
        let mut card_with_cash_tip = mk();
        card_with_cash_tip.payment_method = "Card".into();
        card_with_cash_tip.total_amount = Some(Some(2000));
        card_with_cash_tip.tip_amount = Some(Some(200));
        card_with_cash_tip.tip_payment_method = Some(Some("Cash".into()));
        push("cardtip", card_with_cash_tip);

        // Cash order 500 + CARD tip 99 → the tip is NOT drawer cash.
        let mut cash_with_card_tip = mk();
        cash_with_card_tip.total_amount = Some(Some(500));
        cash_with_card_tip.tip_amount = Some(Some(99));
        cash_with_card_tip.tip_payment_method = Some(Some("Card".into()));
        push("cashcardtip", cash_with_card_tip);

        // 600 + (1000+150) + 200 + 500 = 2450 (no card sale, no card tip).
        assert_eq!(queued_cash_total(&store).unwrap(), 600 + 1150 + 200 + 500);
    }

    // ── idempotency key ───────────────────────────────────────────────────────

    #[test]
    fn idempotency_key_is_the_local_order_id() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let p = prep(&store, CASH, 2000).unwrap();
        // The in-body idempotency key IS the client order id, and the receipt's
        // local_order_id mirrors it (the outbox keys the row by the same UUID).
        assert_eq!(p.command.request.idempotency_key, Some(Some(p.order_id)));
        assert_eq!(p.receipt.local_order_id, p.order_id.to_string());
    }

    // ── order numbering (synced base + queued prediction) ─────────────────────

    fn seed_numbering_ctx(store: &Store) {
        store.kv_put(KEY_BRANCH_CODE, "B1").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "UTC").unwrap();
        store.kv_put(KEY_DEVICE_CODE, "T1").unwrap();
    }

    #[test]
    fn order_base_defaults_zero_is_monotonic_and_per_shift() {
        let store = Store::open("").unwrap();
        assert_eq!(order_base(&store, SHIFT), 0, "no base recorded yet → 0");
        bump_order_base(&store, SHIFT, 5);
        assert_eq!(order_base(&store, SHIFT), 5);
        bump_order_base(&store, SHIFT, 3); // a stale/out-of-order ack never lowers it
        assert_eq!(
            order_base(&store, SHIFT),
            5,
            "monotonic — a lower number is ignored"
        );
        bump_order_base(&store, SHIFT, 9);
        assert_eq!(order_base(&store, SHIFT), 9);
        const OTHER: &str = "00000000-0000-0000-0000-0000000000c9";
        assert_eq!(
            order_base(&store, OTHER),
            0,
            "per-shift isolation — OTHER keeps its own base"
        );
    }

    #[test]
    fn device_number_is_the_ref_sequence_across_tills_and_people() {
        // Per-DEVICE numbering: the number is the RRRR of the ref, shared by every
        // till on this device (no per-till base, no server prediction).
        let store = Store::open("").unwrap();
        seed_numbering_ctx(&store);
        let (n1, r1) = mint_order_ref(&store, SHIFT, "2026-06-20T12:00:00+00:00").unwrap();
        let (n2, r2) = mint_order_ref(&store, "another-till", "2026-06-20T12:05:00+00:00").unwrap();
        assert_eq!((n1, n2), (1, 2));
        assert_eq!(r1, "B1-260620-T1-0001");
        assert_eq!(r2, "B1-260620-T1-0002");
        assert_eq!(display_number("T1", n2), "T1-2");
    }

    #[test]
    fn ref_seq_is_monotonic_per_day_and_independent_of_order_number() {
        // The order_ref's RRRR is this device's own per-business-day counter, NOT the
        // order_number — so it stays globally unique across shifts/devices with no
        // shared counter.
        let store = Store::open("").unwrap();
        seed_numbering_ctx(&store);
        bump_order_base(&store, SHIFT, 50); // order_number ~51, ref still starts at 0001
        let (n1, r1) = mint_order_ref(&store, SHIFT, "2026-06-20T12:00:00+00:00").expect("mint1");
        let (_n2, r2) = mint_order_ref(&store, SHIFT, "2026-06-20T18:00:00+00:00").expect("mint2");
        assert_eq!(n1, 1, "the device sequence, not a per-till base");
        assert!(r1.ends_with("-0001"), "first ref of the day = 0001: {r1}");
        assert!(
            r2.ends_with("-0002"),
            "second ref = 0002 regardless of order_number: {r2}"
        );
        let (_n3, r3) = mint_order_ref(&store, SHIFT, "2026-06-21T09:00:00+00:00").expect("mint3");
        assert!(
            r3.ends_with("-0001"),
            "ref sequence resets per business day: {r3}"
        );
    }

    #[test]
    fn mint_needs_the_branch_code_cached() {
        // Before the first online login caches the branch code, mint returns None
        // (the receipt then shows the local id; the server mints its fallback).
        let store = Store::open("").unwrap();
        store.kv_put(KEY_BRANCH_TZ, "UTC").unwrap(); // tz present, branch code absent
        assert!(mint_order_ref(&store, SHIFT, "2026-06-20T12:00:00+00:00").is_none());
    }

    #[test]
    fn device_code_autogenerates_once_and_persists() {
        // No managed code set → a stable 3-char code is auto-assigned on first use
        // and reused forever after (so every ref this device mints carries it).
        let store = Store::open("").unwrap();
        let first = device_code_or_default(&store);
        assert_eq!(first.len(), 3, "auto code is 3 chars: {first}");
        assert_eq!(device_code_or_default(&store), first, "stable across calls");
        // A manager-set code takes over.
        store.kv_put(KEY_DEVICE_CODE, "W2").unwrap();
        assert_eq!(device_code_or_default(&store), "W2");
    }

    // ── split payments ────────────────────────────────────────────────────────

    #[test]
    fn split_payments_resolve_each_legs_raw_method_name() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 2000).unwrap();
        let mut input = mk_input(CASH, 0);
        input.splits = vec![
            CheckoutSplit {
                payment_method_id: CASH.into(),
                amount_minor: 1000,
            },
            CheckoutSplit {
                payment_method_id: CARD.into(),
                amount_minor: 1280,
            },
        ];
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let legs = p
            .command
            .request
            .payment_splits
            .flatten()
            .expect("splits set");
        assert_eq!(legs.len(), 2);
        assert_eq!(legs[0].method, "Cash"); // raw wire name, not id/label
        assert_eq!(legs[0].amount, 1000);
        assert_eq!(legs[1].method, "Card");
        assert_eq!(legs[1].amount, 1280);
    }

    /// A split sends no tender (a 0 was stored as "Cash 0.00" and printed on
    /// every receipt), its receipt lists the legs, and legs that do not cover
    /// the total are refused at the till instead of dead-lettering later.
    #[test]
    fn a_split_sends_no_zero_tender_and_its_legs_must_cover_the_total() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 2000).unwrap();
        let run = |legs: &[(&str, i64)]| {
            let mut input = mk_input(CASH, 0);
            input.splits = legs
                .iter()
                .map(|(m, a)| CheckoutSplit {
                    payment_method_id: (*m).into(),
                    amount_minor: *a,
                })
                .collect();
            prepare(
                &store,
                None,
                "en",
                BRANCH,
                SHIFT,
                &input,
                &tax_policy_at(0.14),
                "2026-06-20T12:00:00+00:00".into(),
            )
        };
        let p = run(&[(CASH, 1280), (CARD, 1000)]).expect("legs cover 2280");
        let r = &p.command.request;
        assert_eq!((r.amount_tendered, r.change_given), (None, None));
        assert_eq!(
            (p.receipt.amount_tendered_minor, p.receipt.change_minor),
            (0, 0)
        );
        let legs: Vec<i64> = p.receipt.payments.iter().map(|l| l.amount_minor).collect();
        assert_eq!(legs, vec![1280, 1000]);
        assert_eq!(legs.iter().sum::<i64>(), p.receipt.total_minor);
        assert!(matches!(
            run(&[(CASH, 1000), (CARD, 1000)]),
            Err(CoreError::Validation { ref field, .. }) if field == "splits"
        ));
    }

    #[test]
    fn split_legs_with_unknown_method_are_dropped() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 2000).unwrap();
        let mut input = mk_input(CASH, 0);
        input.splits = vec![
            CheckoutSplit {
                payment_method_id: CASH.into(),
                amount_minor: 1500, // with the ghost leg, the whole 2000,
            },
            CheckoutSplit {
                payment_method_id: "00000000-0000-0000-0000-0000000000ee".into(),
                amount_minor: 500,
            },
        ];
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.0),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let legs = p
            .command
            .request
            .payment_splits
            .flatten()
            .expect("at least one good leg");
        assert_eq!(legs.len(), 1); // the ghost leg is filtered out
        assert_eq!(legs[0].method, "Cash");
    }

    #[test]
    fn no_splits_leaves_payment_splits_unset() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let p = prep(&store, CASH, 2000).unwrap();
        assert_eq!(p.command.request.payment_splits, None);
    }

    // ── tip on card leaves change untouched ───────────────────────────────────

    #[test]
    fn card_tip_does_not_reduce_cash_change() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        // Cash order (total 1140 @14%), tendered 1500, but the tip is paid on CARD
        // → change stays 360 (1500 - 1140), not reduced by the tip.
        let mut input = mk_input(CASH, 1500);
        input.tip_minor = 200;
        input.tip_payment_method_id = Some(CARD.into());
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p.receipt.tip_minor, 200);
        assert_eq!(p.receipt.change_minor, 360); // unaffected by the card tip
        assert_eq!(p.command.request.tip_amount, Some(Some(200)));
        assert_eq!(
            p.command.request.tip_payment_method,
            Some(Some("Card".into()))
        );
    }

    #[test]
    fn negative_tip_is_clamped_to_zero_and_not_recorded() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let mut input = mk_input(CASH, 2000);
        input.tip_minor = -500;
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.0),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p.receipt.tip_minor, 0);
        assert_eq!(p.command.request.tip_amount, None); // tip <= 0 → not set on the wire
    }

    // ── rewards ───────────────────────────────────────────────────────────────

    const CAKE: &str = "00000000-0000-0000-0000-0000000000a2";

    /// A track-1 reward sends what every released till sends (no `track`, in
    /// the request and in the queued op); a track 2-4 reward names its track.
    #[test]
    fn a_track_one_reward_is_byte_for_byte_todays_and_a_track_two_names_itself() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::add(&store, None, CAKE, "Cake", 2000).unwrap();
        let mut input = mk_input(CASH, 5000);
        input.loyalty_customer_id = Some("00000000-0000-0000-0000-00000000c0de".into());
        let red = |track| CheckoutRedemption {
            track,
            gift: false,
            item_index: 0,
            ticket_line_id: None,
            units: 1,
        };
        let run = |input: &CheckoutInput| {
            prepare(
                &store,
                None,
                "en",
                BRANCH,
                SHIFT,
                input,
                &tax_policy_at(0.14),
                "2026-06-20T12:00:00+00:00".into(),
            )
            .unwrap()
        };
        input.loyalty_redemptions = vec![red(None)];
        let one = run(&input);
        assert_eq!(
            serde_json::to_value(&one.command.request.loyalty_redemptions).unwrap(),
            serde_json::json!([{ "item_index": 0, "units": 1 }])
        );
        assert!(!serde_json::to_string(&one.command)
            .unwrap()
            .contains("\"track\""));
        // Track 1 named explicitly is still track 1 on the wire.
        input.loyalty_redemptions = vec![red(Some(1))];
        assert!(!serde_json::to_string(&run(&input).command)
            .unwrap()
            .contains("\"track\""));
        input.loyalty_redemptions = vec![red(Some(2))];
        assert_eq!(
            serde_json::to_value(&run(&input).command.request.loyalty_redemptions).unwrap(),
            serde_json::json!([{ "item_index": 0, "units": 1, "track": 2 }])
        );
    }

    /// The birthday gift rides as `loyalty_birthday_gift` (one unit of its
    /// line at zero), never as a redemption; the receipt says so.
    #[test]
    fn the_birthday_gift_is_its_own_field_and_prints_as_one() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::set_qty(&store, None, ITEM, 2).unwrap();
        cart::add(&store, None, CAKE, "Cake", 2000).unwrap();
        let mut input = mk_input(CASH, 5000);
        input.loyalty_customer_id = Some("00000000-0000-0000-0000-00000000c0de".into());
        input.loyalty_redemptions = vec![CheckoutRedemption {
            track: None,
            gift: true,
            item_index: 0,
            ticket_line_id: None,
            units: 1,
        }];
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let r = &p.command.request;
        assert_eq!(r.loyalty_redemptions, None, "no reward, no balance spent");
        assert_eq!(
            serde_json::to_value(&r.loyalty_birthday_gift).unwrap(),
            serde_json::json!({ "item_index": 0 })
        );
        assert_eq!(
            r.subtotal,
            Some(Some(3000)),
            "one latte free of two, the cake"
        );
        assert_eq!(
            p.receipt.lines[0].reward_label.as_deref(),
            Some("Birthday gift")
        );
        assert_eq!(p.receipt.lines[0].line_total_minor, 1000);
        // No gift: the field is not there at all.
        input.loyalty_redemptions.clear();
        let none = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert!(!serde_json::to_string(&none.command)
            .unwrap()
            .contains("birthday_gift"));
    }

    /// Three lattes (two free) and a cake, 10% off, 14% on top. The till must
    /// send — and collect — what the server records: covered first, then the
    /// discount on what is left (the order `loyalty_reward_vectors.json` pins).
    #[test]
    fn a_reward_sale_is_priced_covered_first_then_discounted() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        seed_discounts(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::set_qty(&store, None, ITEM, 3).unwrap();
        cart::add(&store, None, CAKE, "Cake", 2000).unwrap();
        cart::set_discount(&store, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let mut input = mk_input(CASH, 5000);
        input.loyalty_customer_id = Some("00000000-0000-0000-0000-00000000c0de".into());
        input.loyalty_redemptions = vec![CheckoutRedemption {
            track: None,
            gift: false,
            item_index: 0,
            ticket_line_id: None,
            units: 2,
        }];
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let r = &p.command.request;
        assert_eq!(r.subtotal, Some(Some(3000)), "1 latte + the cake");
        assert_eq!(r.discount_amount, Some(Some(300)), "10% of what is left");
        assert_eq!(r.tax_amount, Some(Some(378)));
        assert_eq!(r.total_amount, Some(Some(3078)));
        assert_eq!(
            r.change_given,
            Some(Some(1922)),
            "change on the reduced total"
        );
        assert_eq!(p.receipt.total_minor, 3078);
        assert_eq!(
            p.receipt.lines[0].reward_label.as_deref(),
            Some("Reward ×2")
        );
        assert_eq!(p.receipt.lines[0].line_total_minor, 1000);
        assert_eq!(p.receipt.lines[1].reward_label, None);
        // The Charge screen's figure is the same number.
        let units = [(0usize, 2i64)].into_iter().collect();
        let t = cart::totals_with_rewards(&store, None, &tax_policy_at(0.14), &units).unwrap();
        assert_eq!(t.total_minor, 3078);
        // Splits reconcile against it, as the server requires.
        let mut split = input.clone();
        split.splits = vec![
            CheckoutSplit {
                payment_method_id: CASH.into(),
                amount_minor: 2000,
            },
            CheckoutSplit {
                payment_method_id: CARD.into(),
                amount_minor: 1078,
            },
        ];
        let legs = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &split,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let sum: i64 = legs
            .command
            .request
            .payment_splits
            .clone()
            .flatten()
            .unwrap()
            .iter()
            .map(|l| l.amount)
            .sum();
        assert_eq!(Some(Some(sum)), legs.command.request.total_amount);
    }

    #[test]
    fn a_reward_the_cart_cannot_hold_is_refused_before_anything_is_queued() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        for (index, units) in [(0u32, 2), (3, 1), (0, 0)] {
            let mut input = mk_input(CASH, 5000);
            input.loyalty_redemptions = vec![CheckoutRedemption {
                track: None,
                gift: false,
                item_index: index,
                ticket_line_id: None,
                units,
            }];
            let err = prepare(
                &store,
                None,
                "en",
                BRANCH,
                SHIFT,
                &input,
                &tax_policy_at(0.14),
                "2026-06-20T12:00:00+00:00".into(),
            );
            assert!(matches!(err, Err(CoreError::Validation { .. })));
        }
    }

    // ── discount kinds carried verbatim onto the wire ─────────────────────────

    fn seed_discounts(store: &Store) {
        store
            .kv_put(
                menu::K_DISCOUNTS,
                r#"[
                  {"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","dtype":"percentage","id":"00000000-0000-0000-0000-0000000000d1","is_active":true,"name":"10% off","name_translations":{},"org_id":"00000000-0000-0000-0000-0000000000ff","value":10,"value_rate":0.10},
                  {"created_at":"2026-06-19T10:00:00Z","updated_at":"2026-06-19T10:00:00Z","dtype":"fixed","id":"00000000-0000-0000-0000-0000000000d2","is_active":true,"name":"250 off","name_translations":{},"org_id":"00000000-0000-0000-0000-0000000000ff","value":250,"value_rate":250}
                ]"#,
            )
            .unwrap();
    }

    #[test]
    fn percentage_discount_is_recorded_on_the_wire_and_receipt() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        seed_discounts(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::set_discount(&store, None, "00000000-0000-0000-0000-0000000000d1").unwrap();
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &mk_input(CASH, 2000),
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let r = &p.command.request;
        assert_eq!(r.discount_type, Some(Some("percentage".into())));
        assert_eq!(r.discount_value, Some(Some(0.10)));
        assert_eq!(r.discount_amount, Some(Some(100))); // 10% of 1000
        assert_eq!(
            r.discount_id,
            Some(Some(
                uuid::Uuid::parse_str("00000000-0000-0000-0000-0000000000d1").unwrap()
            ))
        );
        // subtotal 1000, discount 100, taxable 900, tax round(126), total 1026.
        assert_eq!(r.subtotal, Some(Some(1000)));
        assert_eq!(r.tax_amount, Some(Some(126)));
        assert_eq!(r.total_amount, Some(Some(1026)));
        assert_eq!(p.receipt.discount_minor, 100);
        assert_eq!(p.receipt.total_minor, 1026);
    }

    #[test]
    fn fixed_discount_is_recorded_on_the_wire() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        seed_discounts(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        cart::set_discount(&store, None, "00000000-0000-0000-0000-0000000000d2").unwrap();
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &mk_input(CASH, 2000),
            &tax_policy_at(0.0),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        let r = &p.command.request;
        assert_eq!(r.discount_type, Some(Some("fixed".into())));
        assert_eq!(r.discount_value, Some(Some(250.0)));
        assert_eq!(r.discount_amount, Some(Some(250)));
        assert_eq!(r.total_amount, Some(Some(750))); // 1000 - 250, no tax
    }

    /// A4 (madar-shared discovery): the till's "needs a manager" list maps a
    /// refused sale to the discount capability it wanted, from the REAL outbox
    /// payload — `{"request": CreateOrderRequest}` with FLAT `discount_*`
    /// fields. It looked for a nested `discount` object no payload has, so a
    /// refused discounted sale was a plain dead letter.
    #[test]
    fn a_queued_sales_real_payload_names_its_discount_capability() {
        use crate::till_review::capability_for_op;
        let payload = |set: &dyn Fn(&Store)| {
            let store = Store::open("").unwrap();
            seed_methods(&store);
            seed_discounts(&store);
            cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
            set(&store);
            let p = prepare(
                &store,
                None,
                "en",
                BRANCH,
                SHIFT,
                &mk_input(CASH, 2000),
                &tax_policy_at(0.14),
                "2026-06-20T12:00:00+00:00".into(),
            )
            .unwrap();
            // Exactly what the checkout queues as the op's payload.
            serde_json::to_string(&p.command).unwrap()
        };
        let preset_pct = payload(&|s| {
            cart::set_discount(s, None, "00000000-0000-0000-0000-0000000000d1").unwrap()
        });
        let preset_fixed = payload(&|s| {
            cart::set_discount(s, None, "00000000-0000-0000-0000-0000000000d2").unwrap()
        });
        let manual = |kind: &str, amount: Option<i64>, bps: Option<i64>| {
            let m = cart::ManualDiscount {
                kind: kind.into(),
                amount_minor: amount,
                percent_bps: bps,
            };
            payload(&move |s| cart::set_manual_discount(s, None, &m).unwrap())
        };
        let manual_pct = manual("manual_percent", None, Some(1250));
        let manual_amt = manual("manual_amount", Some(300), None);
        assert!(
            preset_pct.contains("\"discount_kind\":\"preset\""),
            "{preset_pct}"
        );

        assert_eq!(
            capability_for_op("create_order", &preset_pct),
            Some("orders.discount.preset")
        );
        assert_eq!(
            capability_for_op("create_order", &preset_fixed),
            Some("orders.discount.preset")
        );
        assert_eq!(
            capability_for_op("create_order", &manual_pct),
            Some("orders.discount.manual_percent")
        );
        assert_eq!(
            capability_for_op("create_order", &manual_amt),
            Some("orders.discount.manual_amount")
        );

        // An older till sent no `discount_kind`: the server's `ask_from`
        // fallback — a preset id means preset, else a percentage type means
        // manual percent, else manual amount.
        let without_kind = |p: &str| {
            let mut v: serde_json::Value = serde_json::from_str(p).unwrap();
            v["request"]
                .as_object_mut()
                .unwrap()
                .remove("discount_kind");
            v.to_string()
        };
        assert_eq!(
            capability_for_op("create_order", &without_kind(&preset_pct)),
            Some("orders.discount.preset")
        );
        assert_eq!(
            capability_for_op("create_order", &without_kind(&preset_fixed)),
            Some("orders.discount.preset")
        );
        assert_eq!(
            capability_for_op("create_order", &without_kind(&manual_pct)),
            Some("orders.discount.manual_percent")
        );
        assert_eq!(
            capability_for_op("create_order", &without_kind(&manual_amt)),
            Some("orders.discount.manual_amount")
        );

        // A sale with no discount is never refused for one.
        let plain = payload(&|_| ());
        assert_eq!(capability_for_op("create_order", &plain), None);
    }

    /// The same for a table bill: `settle_open_ticket`'s payload is
    /// `{"ticket_id", "request": SettleOpenTicketRequest}`, flat fields again,
    /// filled the way `settle_ticket` fills them.
    #[test]
    fn a_queued_settles_real_payload_names_its_discount_capability() {
        use crate::till_review::capability_for_op;
        let settle = |f: &dyn Fn(&mut models::SettleOpenTicketRequest)| {
            let mut request =
                models::SettleOpenTicketRequest::new("cash".into(), uuid::Uuid::nil());
            f(&mut request);
            let cmd = crate::tickets::SettleTicketCommand {
                ticket_id: "tk-1".into(),
                request,
                approval: None,
                card_reference: None,
            };
            serde_json::to_string(&cmd).unwrap()
        };
        let preset = uuid::Uuid::parse_str("00000000-0000-0000-0000-0000000000d1").unwrap();
        let with_kind = settle(&|r| {
            r.discount_id = Some(Some(preset));
            r.discount_type = Some(Some("percentage".into()));
            r.discount_value = Some(Some(0.10));
            r.discount_kind = Some(Some("preset".into()));
            r.discount_percent_bps = Some(Some(1000));
            r.discount_amount = Some(Some(500));
        });
        assert_eq!(
            capability_for_op("settle_open_ticket", &with_kind),
            Some("orders.discount.preset")
        );
        // A waiter's ad-hoc percentage, settled by a build that sent no kind.
        let adhoc_pct = settle(&|r| {
            r.discount_type = Some(Some("percentage".into()));
            r.discount_value = Some(Some(0.15));
        });
        assert_eq!(
            capability_for_op("settle_open_ticket", &adhoc_pct),
            Some("orders.discount.manual_percent")
        );
        let adhoc_fixed = settle(&|r| {
            r.discount_type = Some(Some("fixed".into()));
            r.discount_value = Some(Some(200.0));
        });
        assert_eq!(
            capability_for_op("settle_open_ticket", &adhoc_fixed),
            Some("orders.discount.manual_amount")
        );
        let preset_no_kind = settle(&|r| r.discount_id = Some(Some(preset)));
        assert_eq!(
            capability_for_op("settle_open_ticket", &preset_no_kind),
            Some("orders.discount.preset")
        );
        assert_eq!(
            capability_for_op("settle_open_ticket", &settle(&|_| ())),
            None
        );
    }

    #[test]
    fn no_discount_leaves_discount_fields_unset() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let p = prep(&store, CASH, 2000).unwrap();
        let r = &p.command.request;
        assert_eq!(r.discount_type, None);
        assert_eq!(r.discount_value, None);
        assert_eq!(r.discount_amount, None);
        assert_eq!(r.discount_id, None);
    }

    // ── queued_cash_total: signed cash_movement ops ───────────────────────────

    #[test]
    fn queued_cash_total_adds_signed_cash_movements() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        // One queued cash order (2000) plus a +500 pay-in and a -300 pay-out.
        let mut req = models::CreateOrderRequest::new(
            uuid::Uuid::new_v4(),
            vec![],
            "Cash".into(),
            uuid::Uuid::new_v4(),
        );
        req.total_amount = Some(Some(2000));
        store
            .enqueue(&crate::store::NewOutboxOp {
                id: "o1".into(),
                op_type: "create_order".into(),
                idempotency_key: "o1".into(),
                payload: serde_json::to_string(&CheckoutCommand {
                    request: req,
                    device: None,
                    started_by: None,
                    approval: None,
                })
                .unwrap(),
                event_at: "2026-06-20T12:00:00+00:00".into(),
                ..Default::default()
            })
            .unwrap();

        let mv = |id: &str, amount: i64| {
            let mut r = models::CashMovementRequest::new(amount, "drawer".into());
            r.client_ref = Some(Some(uuid::Uuid::new_v4()));
            let cmd = crate::till::CashMovementCommand {
                till_id: "s1".into(),
                device_id: None,
                request: r,
            };
            store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "cash_movement".into(),
                    idempotency_key: id.into(),
                    payload: serde_json::to_string(&cmd).unwrap(),
                    event_at: "2026-06-20T12:00:00+00:00".into(),
                    ..Default::default()
                })
                .unwrap();
        };
        mv("m1", 500); // pay-in
        mv("m2", -300); // pay-out
                        // 2000 (cash order) + 500 - 300 = 2200.
        assert_eq!(queued_cash_total(&store).unwrap(), 2200);
    }

    #[test]
    fn queued_cash_total_for_is_scoped_to_one_shift() {
        // The OFFLINE Z-report drawer figure for a PAST shift: sum only THAT shift's
        // still-queued cash sales + cash movements (scoped by the outbox row's
        // till_id), never another shift's or non-cash sales.
        let store = Store::open("").unwrap();
        seed_methods(&store);
        const A: &str = "00000000-0000-0000-0000-0000000000aa";
        const B: &str = "00000000-0000-0000-0000-0000000000bb";
        let order = |id: &str, shift: &str, method: &str, total: i64| {
            let mut req = models::CreateOrderRequest::new(
                uuid::Uuid::new_v4(),
                vec![],
                method.into(),
                uuid::Uuid::new_v4(),
            );
            req.total_amount = Some(Some(total));
            store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "create_order".into(),
                    idempotency_key: id.into(),
                    payload: serde_json::to_string(&CheckoutCommand {
                        request: req,
                        device: None,
                        started_by: None,
                        approval: None,
                    })
                    .unwrap(),
                    event_at: "2026-06-20T12:00:00+00:00".into(),
                    till_id: Some(shift.into()),
                    ..Default::default()
                })
                .unwrap();
        };
        let movement = |id: &str, shift: &str, amount: i64| {
            let mut r = models::CashMovementRequest::new(amount, "drawer".into());
            r.client_ref = Some(Some(uuid::Uuid::new_v4()));
            let cmd = crate::till::CashMovementCommand {
                till_id: shift.into(),
                device_id: None,
                request: r,
            };
            store
                .enqueue(&crate::store::NewOutboxOp {
                    id: id.into(),
                    op_type: "cash_movement".into(),
                    idempotency_key: id.into(),
                    payload: serde_json::to_string(&cmd).unwrap(),
                    event_at: "2026-06-20T12:00:00+00:00".into(),
                    till_id: Some(shift.into()),
                    ..Default::default()
                })
                .unwrap();
        };
        order("a1", A, "Cash", 2000);
        order("a2", A, "Card", 999); // not cash → excluded
        order("b1", B, "Cash", 5000); // other shift → excluded
        movement("ma", A, 300); // A pay-in
        movement("mb", B, 100); // other shift → excluded
        assert_eq!(
            queued_cash_total_for(&store, A).unwrap(),
            2300,
            "A: cash 2000 + movement 300"
        );
        assert_eq!(
            queued_cash_total_for(&store, B).unwrap(),
            5100,
            "B: cash 5000 + its own movement 100"
        );
    }

    #[test]
    fn queued_cash_total_excludes_inflight_orders() {
        // An inflight order has been SENT → a freshly-fetched shift report already
        // counts it, so queued_cash must NOT add it again (the lost-response
        // double-count the report layer was hitting). pending → still counted.
        let store = Store::open("").unwrap();
        seed_methods(&store);
        let mut req = models::CreateOrderRequest::new(
            uuid::Uuid::new_v4(),
            vec![],
            "Cash".into(),
            uuid::Uuid::new_v4(),
        );
        req.total_amount = Some(Some(2000));
        let seq = store
            .enqueue(&crate::store::NewOutboxOp {
                id: "o1".into(),
                op_type: "create_order".into(),
                idempotency_key: "o1".into(),
                payload: serde_json::to_string(&CheckoutCommand {
                    request: req,
                    device: None,
                    started_by: None,
                    approval: None,
                })
                .unwrap(),
                event_at: "2026-06-20T12:00:00+00:00".into(),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(
            queued_cash_total(&store).unwrap(),
            2000,
            "pending cash counts"
        );
        store.mark_inflight(seq).unwrap();
        assert_eq!(
            queued_cash_total(&store).unwrap(),
            0,
            "inflight excluded (the synced report has it)"
        );
    }

    #[test]
    fn queued_cash_total_ignores_unrelated_op_types() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        // An open_till op (unrelated) must contribute nothing.
        store
            .enqueue(&crate::store::NewOutboxOp {
                id: "open".into(),
                op_type: "open_till".into(),
                idempotency_key: "open".into(),
                payload: "{}".into(),
                event_at: "2026-06-20T12:00:00+00:00".into(),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(queued_cash_total(&store).unwrap(), 0);
    }

    // ── receipt projection: size / modifiers ──────────────────────────────────

    fn cfg_addon(id: &str, kind: &str, price: i64) -> menu::AddonItemView {
        menu::AddonItemView {
            id: id.into(),
            name: id.into(),
            addon_type: kind.into(),
            default_price_minor: price,
            is_active: true,
            ingredients: vec![],
        }
    }

    fn cfg_item() -> menu::MenuItemView {
        menu::MenuItemView {
            id: "latte".into(),
            name: "Latte".into(),
            description: None,
            category_id: None,
            base_price_minor: 5000,
            image_url: None,
            local_image_path: None,
            is_active: true,
            default_milk_addon_id: Some("oat".into()),
            allowed_addon_ids: vec![],
            sizes: vec![menu::ItemSizeView {
                id: "lg".into(),
                label: "Large".into(),
                price_minor: 6000,
                is_active: true,
            }],
            addon_slots: vec![],
            optional_fields: vec![menu::OptionalFieldView {
                id: "van".into(),
                name: "Vanilla".into(),
                price_minor: 300,
                is_active: true,
                ingredient_name: None,
                ingredient_unit: None,
                quantity_used: None,
                org_ingredient_id: None,
            }],
            // The recipe's milk is oat: a milk swap is charged over it (the
            // server's rule reads the recipe's ingredient).
            recipes: vec![menu::RecipeLineView {
                ingredient_name: "Oat milk".into(),
                quantity: 200.0,
                unit: "ml".into(),
                size_label: None,
                category: "milk".into(),
                org_ingredient_id: Some("ing-oat".into()),
            }],
            recipe_steps: vec![],
            kind: "item".into(),
        }
    }

    fn cfg_milk(id: &str, price: i64) -> menu::AddonItemView {
        let mut a = cfg_addon(id, "milk_type", price);
        a.ingredients = vec![menu::AddonIngredientView {
            ingredient_name: format!("{id} milk"),
            unit: "ml".into(),
            quantity: 200.0,
            org_ingredient_id: Some(format!("ing-{id}")),
        }];
        a
    }

    fn cfg_catalog() -> Vec<menu::AddonItemView> {
        vec![
            cfg_milk("oat", 1500),           // the recipe's milk: the base
            cfg_milk("almond", 2000),        // swap → +500
            cfg_addon("shot", "extra", 800), // additive → full
        ]
    }

    #[test]
    fn receipt_line_carries_size_addons_and_optionals() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        // Large + almond(+500 swap) + 2×shot(+800) + vanilla(+300).
        let line = cart::resolve_line(
            &cfg_item(),
            &cfg_catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[
                cart::AddonSelection {
                    addon_item_id: "almond".into(),
                    qty: 1,
                },
                cart::AddonSelection {
                    addon_item_id: "shot".into(),
                    qty: 2,
                },
            ],
            &["van".into()],
            1,
            None,
        );
        cart::add_resolved(&store, None, line).unwrap();
        let p = prep(&store, CASH, 20000).unwrap();
        assert_eq!(p.receipt.lines.len(), 1);
        let rl = &p.receipt.lines[0];
        assert_eq!(rl.name, "Latte");
        assert_eq!(rl.size_label.as_deref(), Some("Large"));
        // Two addons; the multi-qty one prints "name ×N".
        assert_eq!(rl.addons.len(), 2);
        let almond = rl.addons.iter().find(|a| a.name == "almond").unwrap();
        assert_eq!(almond.price_minor, 500);
        let shot = rl
            .addons
            .iter()
            .find(|a| a.name.starts_with("shot"))
            .unwrap();
        assert_eq!(shot.name, "shot ×2");
        assert_eq!(shot.price_minor, 1600); // what it adds: 800 × 2
        assert_eq!(rl.optionals.len(), 1);
        assert_eq!(rl.optionals[0].name, "Vanilla");
        assert_eq!(rl.optionals[0].price_minor, 300);
        // line total = 6000 + 500 + 800*2 + 300 = 8400.
        assert_eq!(rl.line_total_minor, 8400);
    }

    // The wire (CreateOrderRequest) parses cart ids as UUIDs, so the wire-shape
    // test needs UUID ids (the receipt projection above only copies strings).
    const ITEM_UUID: &str = "00000000-0000-0000-0000-0000000000a1";
    const ALMOND_UUID: &str = "00000000-0000-0000-0000-0000000000a2";
    const VAN_UUID: &str = "00000000-0000-0000-0000-0000000000a3";

    fn uuid_item() -> menu::MenuItemView {
        let mut it = cfg_item();
        it.id = ITEM_UUID.into();
        it.recipes.clear(); // no milk in the recipe → a milk swap charges full (simpler)
        it.optional_fields = vec![menu::OptionalFieldView {
            id: VAN_UUID.into(),
            name: "Vanilla".into(),
            price_minor: 300,
            is_active: true,
            ingredient_name: None,
            ingredient_unit: None,
            quantity_used: None,
            org_ingredient_id: None,
        }];
        it
    }

    fn uuid_catalog() -> Vec<menu::AddonItemView> {
        vec![cfg_addon(ALMOND_UUID, "extra", 800)] // additive → full 800
    }

    #[test]
    fn normal_wire_item_carries_size_and_unit_price() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        let line = cart::resolve_line(
            &uuid_item(),
            &uuid_catalog(),
            &crate::catalog_pricing::PricingMirror::default(),
            Some("Large".into()),
            &[],
            &[],
            1,
            None,
        );
        cart::add_resolved(&store, None, line).unwrap();
        let p = prep(&store, CASH, 20000).unwrap();
        let item = &p.command.request.items[0];
        assert_eq!(
            item.menu_item_id,
            Some(Some(uuid::Uuid::parse_str(ITEM_UUID).unwrap()))
        );
        assert_eq!(item.size_label, Some(Some("Large".into())));
        assert_eq!(item.unit_price, Some(Some(6000))); // Large size price recorded verbatim
    }

    // ── Receipt projection edge cases (closed test gaps found by cargo-mutants) ──

    /// A whitespace-only customer name must be filtered to None on the receipt, not
    /// printed as blank. (Kills the `!` deletion in the prepare receipt filter.)
    #[test]
    fn receipt_filters_blank_customer_name() {
        let store = Store::open("").unwrap();
        seed_methods(&store);
        cart::add(&store, None, ITEM, "Latte", 1000).unwrap();
        let mut input = mk_input(CASH, 2000);
        input.customer_name = Some("   ".into()); // whitespace only
        let p = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &input,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(
            p.receipt.customer_name, None,
            "blank name must not reach the receipt"
        );

        // A real name survives the filter.
        let mut named = mk_input(CASH, 2000);
        named.customer_name = Some("Mona".into());
        let p2 = prepare(
            &store,
            None,
            "en",
            BRANCH,
            SHIFT,
            &named,
            &tax_policy_at(0.14),
            "2026-06-20T12:00:00+00:00".into(),
        )
        .unwrap();
        assert_eq!(p2.receipt.customer_name, Some("Mona".into()));
    }

    /// The receipt prints a line's choices in the words the item sheet's
    /// summary and the cart line show: one formatter, `cart::line_words`.
    #[test]
    fn the_receipt_prints_the_summary_words() {
        let line = cart::CartLineView {
            key: "k".into(),
            item_id: "latte".into(),
            name: "Latte".into(),
            size_label: Some("Large".into()),
            addons: vec![
                cart::CartAddonView {
                    addon_item_id: "oat".into(),
                    name: "Oat".into(),
                    qty: 1,
                    price_modifier_minor: 0,
                    dose: None,
                },
                cart::CartAddonView {
                    addon_item_id: "shot".into(),
                    name: "Extra shot".into(),
                    qty: 2,
                    price_modifier_minor: 800,
                    dose: None,
                },
            ],
            optionals: vec![cart::CartOptionalView {
                optional_field_id: "ice".into(),
                name: "Less ice".into(),
                price_minor: 0,
            }],
            notes: None,
            unit_price_minor: 6000,
            qty: 1,
            line_total_minor: 7600,
            kitchen_note: None,
            staff_drink: None,
            kind: "item".into(),
            parts: vec![],
            deal_cut_minor: 0,
            deal_name: None,
            dine_in: None,
        };
        let r = receipt_line_from_cart(&line);
        let printed: Vec<String> = r
            .size_label
            .iter()
            .cloned()
            .chain(r.addons.iter().map(|m| m.name.clone()))
            .chain(r.optionals.iter().map(|m| m.name.clone()))
            .collect();
        let words: Vec<String> = cart::line_words(&line)
            .into_iter()
            .map(|w| w.text)
            .collect();
        assert_eq!(words, ["Large", "Oat", "Extra shot ×2", "Less ice"]);
        assert_eq!(printed, words);
    }

    fn plain_line(
        optionals: Vec<cart::CartOptionalView>,
        kind: &str,
        parts: Vec<cart::CartPartView>,
    ) -> cart::CartLineView {
        cart::CartLineView {
            key: "k".into(),
            item_id: "11111111-1111-1111-1111-111111111111".into(),
            name: "Box".into(),
            size_label: None,
            addons: vec![],
            optionals,
            notes: None,
            unit_price_minor: 5000,
            qty: 1,
            line_total_minor: 5000,
            kitchen_note: None,
            staff_drink: None,
            kind: kind.into(),
            parts,
            deal_cut_minor: 0,
            deal_name: None,
            dine_in: None,
        }
    }

    /// MONEY-4: a combo pick's surcharge goes on the wire PER COMBO UNIT, as
    /// the contract says and the server reads it. Two pistachio cookies at
    /// +5.00 are +10.00 per box; the till sent the per-cookie 5.00 and the
    /// server recorded the part 5.00 short (and flagged a price mismatch).
    #[test]
    fn a_combo_picks_surcharge_is_sent_per_combo_unit() {
        let part = cart::CartPartView {
            slot_id: "22222222-2222-2222-2222-222222222222".into(),
            item_id: "33333333-3333-3333-3333-333333333333".into(),
            qty: 2,
            share_minor: 3000,
            surcharge_minor: 500,
            ..Default::default()
        };
        let items = lines_to_wire_items(&[plain_line(vec![], crate::menu::KIND_COMBO, vec![part])])
            .unwrap();
        let pick = &items[0].combo.clone().flatten().unwrap().picks[0];
        assert_eq!(pick.surcharge.flatten(), Some(1000));
        assert_eq!(pick.share.flatten(), Some(3000));
        // And the till's own reading of the queued line agrees: 30 + 2 × 5.
        assert_eq!(wire_line_total(&items[0], &Default::default()), 4000);
    }

    /// MONEY-7: an optional field rides the wire at the price it was charged,
    /// so a replay or a table bill does not re-price it from a menu that moved.
    #[test]
    fn an_optional_field_is_sent_at_its_charged_price() {
        let shot = "44444444-4444-4444-4444-444444444444";
        let items = lines_to_wire_items(&[plain_line(
            vec![cart::CartOptionalView {
                optional_field_id: shot.into(),
                name: "Extra shot".into(),
                price_minor: 1000,
            }],
            "item",
            vec![],
        )])
        .unwrap();
        let prices = items[0].optional_prices.clone().unwrap();
        assert_eq!(prices.len(), 1);
        assert_eq!(prices[0].optional_field_id.to_string(), shot);
        assert_eq!(prices[0].unit_price, 1000);
    }

    /// A combo's drink sends its paid option at the price it was charged too,
    /// and a bill shown before it syncs counts that, not the menu's price now.
    #[test]
    fn a_combo_picks_optional_field_is_sent_at_its_charged_price() {
        let shot = "44444444-4444-4444-4444-444444444444";
        let part = cart::CartPartView {
            slot_id: "22222222-2222-2222-2222-222222222222".into(),
            item_id: "33333333-3333-3333-3333-333333333333".into(),
            qty: 1,
            share_minor: 3000,
            optionals: vec![cart::CartOptionalView {
                optional_field_id: shot.into(),
                name: "Extra shot".into(),
                price_minor: 1000,
            }],
            ..Default::default()
        };
        let items = lines_to_wire_items(&[plain_line(vec![], crate::menu::KIND_COMBO, vec![part])])
            .unwrap();
        let pick = &items[0].combo.clone().flatten().unwrap().picks[0];
        assert_eq!(pick.optional_prices.as_ref().unwrap()[0].unit_price, 1000);
        let menu_now = std::collections::HashMap::from([(shot.to_string(), 1500)]);
        assert_eq!(wire_line_total(&items[0], &menu_now), 4000);
    }

    /// A line's kitchen-only note must never ride the checkout wire item or
    /// the customer receipt — it is a scribble for the cook, not the order.
    #[test]
    fn a_kitchen_note_never_reaches_the_checkout_payload_or_the_receipt() {
        let mut line = cart::CartLineView {
            key: "k".into(),
            item_id: "11111111-1111-1111-1111-111111111111".into(),
            name: "Latte".into(),
            size_label: None,
            addons: vec![],
            optionals: vec![],
            notes: None,
            unit_price_minor: 5000,
            qty: 1,
            line_total_minor: 5000,
            kitchen_note: Some("no salt — allergy".into()),
            staff_drink: None,
            kind: "item".into(),
            parts: vec![],
            deal_cut_minor: 0,
            deal_name: None,
            dine_in: None,
        };
        let receipt_line = receipt_line_from_cart(&line);
        assert!(
            format!("{receipt_line:?}").contains("Latte") && !format!("{receipt_line:?}").contains("allergy"),
            "the receipt view carries no field the kitchen note could leak through: {receipt_line:?}"
        );

        let items = lines_to_wire_items(std::slice::from_ref(&line)).unwrap();
        let wire = format!("{:?}", items[0]);
        assert!(
            !wire.contains("allergy"),
            "the checkout wire item must not carry the kitchen note: {wire}"
        );

        // Clearing the kitchen note changes nothing about either path — the
        // receipt view has no field it could have flowed through anyway.
        line.kitchen_note = None;
        let receipt_line2 = receipt_line_from_cart(&line);
        assert_eq!(format!("{receipt_line:?}"), format!("{receipt_line2:?}"));
    }
}
