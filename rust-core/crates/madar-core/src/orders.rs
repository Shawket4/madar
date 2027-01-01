//! Order history reads. The shift's orders = the server's synced orders (online)
//! UNIONed with the locally-queued `create_order` commands still in the outbox
//! (shown as `queued`), so a teller always sees the sale they just rang even
//! before it syncs, and the whole list degrades to just the queued ones offline.
//! Projection is pure (store/outbox in, view DTOs out) so it's unit-testable.

use crate::time_compat::OwnOffset;
use madar_api::models;
use serde::{Deserialize, Serialize};

use crate::error::CoreResult;
use crate::store::Store;

/// Outbox payload for a void-order command — carries the path `order_id`.
#[derive(Serialize, Deserialize)]
pub(crate) struct VoidOrderCommand {
    pub order_id: String,
    pub request: models::VoidOrderRequest,
    /// Which void this is ([`madar_hub::cloud::void_name`]). Absent on every
    /// older queued void: it goes as it was.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub void_id: Option<String>,
    /// What the guest is handed, without the tip (`request.amount` on the
    /// wire). Absent on every older queued void: the server takes the sale's.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub amount: Option<i64>,
    /// A manager's approval (phase 5); absent on every older queued void.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub approval: Option<serde_json::Value>,
}

/// The two movements of [`PaidFrom::moves`], by name.
pub(crate) const VOID_LEGS: [&str; 2] = ["paid_from", "still_in"];

/// A void whose money was handed over from another drawer than the sale's.
pub(crate) struct PaidFrom<'a> {
    /// The drawer it came from.
    pub from: &'a str,
    /// The void's own id.
    pub void: &'a str,
    pub at: &'a str,
    pub by: Option<String>,
    pub device: &'a str,
    pub locale: &'a str,
}

impl PaidFrom<'_> {
    /// The two movements the server makes of it (MadarRust `refunds::named`),
    /// by its keys: out of the drawer it came from, and back into the sale's,
    /// which a void takes the sale's cash out of though it is still in there.
    /// None when both are one, the sale is not on this device, or no cash was
    /// taken. A drawer that is closed keeps the sale: nothing goes back in it.
    pub(crate) fn moves(
        &self,
        c: &rusqlite::Connection,
        okey: &str,
    ) -> CoreResult<Vec<serde_json::Value>> {
        use rusqlite::OptionalExtension;
        let sql = "SELECT o.till_id, o.order_ref, t.status FROM ledger_orders o \
                   LEFT JOIN ledger_tills t ON t.id = o.till_id WHERE o.okey = ?1";
        type Row = (Option<String>, Option<String>, Option<String>);
        let sale: Option<Row> = c
            .query_row(sql, [okey], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .optional()?;
        let Some((Some(own), order_ref, status)) = sale else {
            return Ok(Vec::new());
        };
        let cash = crate::ledger::report::cash_in_of(c, &own, okey)?;
        let Ok(void) = uuid::Uuid::parse_str(self.void) else {
            return Ok(Vec::new());
        };
        if own.eq_ignore_ascii_case(self.from) || cash == 0 {
            return Ok(Vec::new());
        }
        let row = |leg: &str, till: &str, amount: i64, words: &str| {
            let key = uuid::Uuid::new_v5(&void, leg.as_bytes()).to_string();
            let note = crate::i18n::tr(self.locale, words);
            serde_json::json!({
                "id": key, "client_ref": key, "till_id": till, "amount": amount,
                "kind": if amount < 0 { "pay_out" } else { "pay_in" },
                "note": note.replace("{sale}", order_ref.as_deref().unwrap_or("-")),
                "moved_by_name": self.by, "created_at": self.at, "device_id": self.device,
                "void_id": self.void, "void_of": okey,
            })
        };
        let mut all = vec![row(VOID_LEGS[0], self.from, -cash, "till.void_paid_here")];
        if status.as_deref() == Some("open") {
            all.push(row(VOID_LEGS[1], &own, cash, "till.void_paid_elsewhere"));
        }
        Ok(all)
    }
}

/// Outbox payload for a refund. The whole request travels, including the shift
/// it was issued in: a refund is cash leaving a drawer, and a drain three hours
/// later must credit it to the shift that was open when the money went back,
/// not the one open when the network returned.
#[derive(Serialize, Deserialize)]
pub(crate) struct RefundOrderCommand {
    #[serde(deserialize_with = "crate::till::de_legacy_till_request")]
    pub request: models::CreateRefundRequest,
    /// A manager's approval (phase 5); absent on every older queued refund.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub approval: Option<serde_json::Value>,
    /// The lines of a sale the server did not have yet, to know them again by.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub named: Option<Vec<crate::giveback::Named>>,
}

/// Refunds for one order still waiting in the outbox, newest last.
///
/// A refund handed over while the link is down is real: the cash left the
/// drawer. Until it drains the server knows nothing about it, so the sale's
/// refund list would show it as untouched and invite a second one. These rows
/// stand in until the real ones arrive.
pub(crate) fn pending_refunds(
    store: &Store,
    order_id: &str,
    teller: &str,
) -> CoreResult<Vec<RefundView>> {
    let mut out = Vec::new();
    for item in store.list_active_of_types(&["refund_order"])? {
        let Ok(cmd) = serde_json::from_str::<RefundOrderCommand>(&item.payload) else {
            continue;
        };
        if cmd.request.order_id.to_string() != order_id {
            continue;
        }
        // A second payment of the bill, given back: the sale's money is all here.
        if crate::hub_run::is_payment_extra(&item.payload) {
            continue;
        }
        // Booked as cash already, more than the sale had left: this copy of it
        // has yet to hear so.
        if crate::hub_run::payment_of(&item.payload).is_some() {
            let key = &item.idempotency_key;
            let cash = store.with_conn(|c| crate::ledger::stored(c, crate::ledger::T_CASH, key))?;
            if cash.is_some() {
                continue;
            }
        }
        out.push(RefundView {
            id: item.id.clone(),
            order_id: order_id.to_string(),
            amount_minor: cmd.request.amount,
            method: cmd.request.method.clone(),
            // Unknowable here: whether a method is cash is the server's fact,
            // and guessing it would put a wrong figure in the drawer line.
            // The Z-report reads the SERVER's cash total; this row is only
            // there so a teller can see the refund they just gave.
            is_cash: false,
            reason: format!("{:?}", cmd.request.reason).to_lowercase(),
            note: cmd
                .request
                .note
                .clone()
                .flatten()
                .filter(|s| !s.trim().is_empty()),
            issued_at: item.event_at.clone(),
            issued_by_name: teller.to_string(),
            lines: Vec::new(),
            queued: true,
            kind: kind_refund(),
            act_id: None,
            tip_minor: 0,
        });
    }
    // An act by several ways: one row per way, as the ledger has them.
    let (mut acts, ids) = store.with_conn(|c| {
        let ids = crate::ledger::order_key_for(c, order_id)?;
        let mut st = c.prepare(
            "SELECT r.rkey, r.raw FROM ledger_refunds r
              WHERE r.order_id IN (?1, ?2) AND json_extract(r.raw,'$.act_id') IN
                (SELECT idempotency_key FROM outbox WHERE op_type IN ('void_lines','refund_split')
                    AND status IN ('pending','inflight','dead'))",
        )?;
        let rows = st
            .query_map(
                rusqlite::params![order_id, ids.as_deref().unwrap_or(order_id)],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)),
            )?
            .collect::<Result<Vec<_>, _>>()?;
        let mut acts = Vec::new();
        for (key, raw) in rows {
            let v = serde_json::from_str(&raw).unwrap_or_default();
            acts.push(crate::ledger::views::refund_view(c, &key, None, &v)?);
        }
        Ok((acts, ids))
    })?;
    let _ = ids;
    out.append(&mut acts);
    out.sort_by(|a, b| a.issued_at.cmp(&b.issued_at));
    Ok(out)
}

/// A page of all-orders search results (history lookup across shifts).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OrderSearchPage {
    pub orders: Vec<OrderSummaryView>,
    /// 1-based page just returned.
    pub page: u32,
    /// Total matching orders on the server.
    pub total: u32,
    /// Whether a further page exists.
    pub has_more: bool,
}

/// One order row for the history list (+ a totals detail).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct OrderSummaryView {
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
    /// Teller who rang the order (the Teller column). `None` for queued orders
    /// (attributed to the current teller, not yet echoed by the server).
    pub teller_name: Option<String>,
    /// Who was picked as serving at checkout (`sold_by_name`), on a branch
    /// that asks — known for a queued sale too. `None` where nobody was.
    #[serde(default)]
    pub sold_by_name: Option<String>,
    /// Order origin: `dine_in` / `delivery` / … — drives the Dine-in/Delivery
    /// type filter. Queued orders default to `dine_in`.
    pub order_type: String,
    /// Optional customer name shown as a muted chip in the history row.
    pub customer_name: Option<String>,
    /// This sale was rung against a catalogue that has since moved — a line
    /// charged at a price the menu no longer says, or an item disabled at this
    /// branch. It can only happen to a sale made OFFLINE: a live sale is priced
    /// by the server, and the till has no way to name a price of its own.
    ///
    /// Shown, not hidden. The whole point of recording rather than rejecting
    /// such a sale is that somebody can find it afterwards.
    pub price_flagged: bool,
    /// Optional human order ref (server-assigned) shown under the order number.
    pub order_ref: Option<String>,
    /// The number people read: `36B-12` for a device-numbered sale (with the
    /// server's `~AB12` when two devices shared a code offline), the plain
    /// server number otherwise, empty while a legacy queued sale has none.
    #[serde(default)]
    pub display_number: String,
    /// The part of it voided since, tips apart; `None` when none was, or when
    /// this device does not know.
    #[serde(default)]
    pub voided_minor: Option<i64>,
    /// The same for what was refunded.
    #[serde(default)]
    pub refunded_minor: Option<i64>,
}

/// One line of a fetched order (item + its chosen modifiers) — the expanded
/// history detail.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct OrderDetailLineView {
    pub name: String,
    pub qty: i64,
    pub size_label: Option<String>,
    /// What the line adds to the bill, its add-ons and optionals included:
    /// an item's normal price (a deal is its own row, [`OrderDetailView::deals`]),
    /// a combo's P with its surcharges and add-ons, a part's share of it.
    pub line_total_minor: i64,
    /// Add-ons, the name already qty-suffixed ("Oat milk ×2"), each with what
    /// it adds for the whole line (0 when free).
    pub addons: Vec<crate::checkout::ReceiptModifierView>,
    /// Optional fields, each with what it adds for the whole line.
    pub optionals: Vec<crate::checkout::ReceiptModifierView>,
    /// `"item"`, `"combo"` (a combo's header: its parts follow it, and its
    /// total is theirs) or `"combo_part"` (one item of the combo above,
    /// drawn indented).
    pub kind: String,
}

/// A line's kind as the server stores it (`line_kind`); a line from an
/// older server is an item.
fn line_kind(it: &models::OrderItemFull) -> &str {
    it.line_kind.as_deref().unwrap_or(crate::menu::KIND_ITEM)
}

/// What a line comes to with its add-on and optional rows (the header of a
/// combo carries no money: its parts do).
fn with_extras(it: &models::OrderItemFull) -> i64 {
    let qty = it.quantity.max(1) as i64;
    let extras = it.addons.iter().map(|a| a.line_total).sum::<i64>()
        + it.optionals.iter().map(|o| o.price * qty).sum::<i64>();
    if line_kind(it) == crate::menu::KIND_ITEM {
        let charged = it.unit_price * qty + extras - it.deal_minor.unwrap_or(0).max(0);
        // A reward covers the extras too, and `line_total` stops at 0.
        let covered = it.reward_covered.unwrap_or(0);
        if covered > 0 {
            return (charged - covered).max(0);
        }
        // An online sale can be stored with its extras already inside.
        if it.line_total == charged {
            return charged;
        }
    }
    it.line_total + extras
}

/// The parts of a combo header, in the order the server returns them.
fn parts_of<'a>(
    o: &'a models::OrderFull,
    header: &models::OrderItemFull,
) -> Vec<&'a models::OrderItemFull> {
    o.items
        .iter()
        .filter(|p| p.combo_line_id.flatten() == Some(header.id))
        .collect()
}

/// A fetched order with its lines — drives the history detail + reprint.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct OrderDetailView {
    pub id: String,
    pub order_number: Option<i32>,
    pub status: String,
    pub payment_label: String,
    /// The server's subtotal, NET of the deals.
    pub subtotal_minor: i64,
    /// The lines at their normal prices: the subtotal plus what the deals
    /// took off. The row the deal rows sit under, as on the receipt (C8).
    pub gross_subtotal_minor: i64,
    pub discount_minor: i64,
    pub tax_minor: i64,
    pub total_minor: i64,
    pub created_at: String,
    pub lines: Vec<OrderDetailLineView>,
    /// Each deal on the bill, `<name> −discount` under the gross subtotal.
    pub deals: Vec<crate::checkout::ReceiptDealView>,
}

/// What has already been given back against ONE sale.
///
/// The list is the receipt trail; the figures are what a teller needs before
/// typing an amount. `refundable_remaining` is the server's own arithmetic,
/// not the till's: partial refunds accumulate, and a screen that subtracted
/// them itself would eventually disagree with the endpoint that refuses the
/// next one.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct OrderRefundsView {
    pub order_id: String,
    /// The sale's own status — `voided` means there is nothing left to refund.
    pub order_status: String,
    pub total_minor: i64,
    /// Sum of every refund against this sale.
    pub refunded_minor: i64,
    /// The cash slice of it — what actually left a drawer.
    pub refunded_cash_minor: i64,
    /// What may still be given back. Zero on a fully refunded sale.
    pub refundable_remaining_minor: i64,
    /// What a voided sale still holds, its tip and delivery fee too: two tills
    /// emptied it, each without hearing of the other. Goes back as one refund
    /// of exactly this ([`MadarCore::refund_by`]). Zero on every other sale and
    /// from a server that does not say.
    #[serde(default)]
    pub still_held_minor: i64,
    pub refunds: Vec<RefundView>,
}

/// Every refund issued during one shift — the Z-report's line, and the reason
/// the counted drawer is lighter than the sales say.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TillRefundsView {
    pub till_id: String,
    pub refund_count: i64,
    pub refunded_minor: i64,
    /// What left the drawer. The rest went back the way it came (card, wallet)
    /// and never touched the cash count.
    pub refunded_cash_minor: i64,
    pub refunds: Vec<RefundView>,
}

/// One refund, as a receipt row.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RefundView {
    pub id: String,
    pub order_id: String,
    pub amount_minor: i64,
    /// The raw payment method name the money went back through.
    pub method: String,
    /// `true` when it left the drawer.
    pub is_cash: bool,
    /// `customer_request` | `wrong_order` | `quality_issue` | `other`.
    pub reason: String,
    pub note: Option<String>,
    pub issued_at: String,
    pub issued_by_name: String,
    /// The lines it covered, when it was a line-level refund rather than a
    /// flat amount. Empty is not "no items" — it is "the whole sale".
    pub lines: Vec<RefundLineView>,
    /// Still in the outbox: the money went back across the counter, but the
    /// server has not acknowledged it yet. The row shows so the teller does
    /// not hand the same refund over twice while the link is down.
    pub queued: bool,
    /// `refund`, or `void`: items that were voided on the paid sale.
    #[serde(default = "kind_refund")]
    pub kind: String,
    /// What the rows of one press share, when it went back several ways.
    #[serde(default)]
    pub act_id: Option<String>,
    /// The guest's tip in the amount.
    #[serde(default)]
    pub tip_minor: i64,
}

fn kind_refund() -> String {
    "refund".into()
}

#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RefundLineView {
    /// The sale's line (`order_items.id`); empty on a row from an older cache.
    #[serde(default)]
    pub order_item_id: String,
    pub item_name: String,
    pub qty: i32,
    pub amount_minor: i64,
    /// The stock went back on the shelf.
    pub restocked: bool,
}

pub(crate) fn refund_view(r: &models::RefundFull) -> RefundView {
    RefundView {
        id: r.id.to_string(),
        order_id: r.order_id.to_string(),
        amount_minor: r.amount,
        method: r.method.clone(),
        is_cash: r.is_cash,
        reason: r.reason.clone(),
        note: r.note.clone().flatten().filter(|s| !s.trim().is_empty()),
        issued_at: r.issued_at.rfc3339_own(),
        issued_by_name: r.issued_by_name.clone(),
        queued: false,
        kind: r.kind.clone().flatten().unwrap_or_else(kind_refund),
        act_id: r.act_id.flatten().map(|a| a.to_string()),
        tip_minor: r.tip_amount.flatten().unwrap_or(0),
        lines: r
            .lines
            .iter()
            .map(|l| RefundLineView {
                order_item_id: l.order_item_id.to_string(),
                item_name: l.item_name.clone(),
                qty: l.quantity,
                amount_minor: l.amount,
                restocked: l.restock,
            })
            .collect(),
    }
}

/// One line of a sale as the refund sheet offers it.
///
/// A refunded item was made and served: its stock stays deducted and the
/// server logs it as waste (reason `refund`). So the sheet asks WHICH items
/// the money is for; a refund that names none is money only (an overcharge,
/// goodwill) unless it returns the whole rest of the sale.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RefundableLineView {
    pub order_item_id: String,
    pub name: String,
    pub size_label: Option<String>,
    pub sold_qty: i32,
    /// Units not yet named by an earlier refund (queued ones included).
    pub refundable_qty: i32,
    /// One unit's part of what was PAID, minor units: with its part of the
    /// bill's discount and of the tax on top, without service or delivery.
    pub unit_share_minor: i64,
}

/// A line the teller picked on the refund sheet.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RefundLinePick {
    pub order_item_id: String,
    pub qty: i32,
}

/// What was paid for the items themselves: the total less the delivery fee and
/// the service charge (with the tax on it).
fn paid_for_items(o: &models::OrderFull) -> i64 {
    paid_of(
        o.total_amount - o.delivery_fee,
        o.service_charge_amount.unwrap_or(0).max(0),
        o.subtotal - o.discount_amount,
        o.service_charge_taxable_applied.flatten(),
    )
}

/// [`refundable_lines`] of a sale the server does not have yet: `row` as this
/// device rang it, `sale` its lines by the ids the server will give them.
pub(crate) fn refundable_unsent(
    row: &serde_json::Value,
    sale: Vec<(
        madar_money::giveback::LineState,
        crate::giveback::VoidableLineView,
    )>,
    refunds: &OrderRefundsView,
) -> Vec<RefundableLineView> {
    let n = |k: &str| row[k].as_i64().unwrap_or(0);
    let paid = paid_of(
        n("total_amount") - n("delivery_fee"),
        n("service_charge_amount").max(0),
        n("subtotal") - n("discount_amount"),
        row["service_charge_taxable_applied"].as_bool(),
    );
    let priced: i64 = sale.iter().map(|(l, _)| l.weight.get()).sum();
    let done = |id: &str| -> i32 {
        let all = refunds.refunds.iter().flat_map(|r| r.lines.iter());
        all.filter(|l| l.order_item_id == id).map(|l| l.qty).sum()
    };
    sale.into_iter()
        .map(|(l, v)| RefundableLineView {
            refundable_qty: (v.sold_qty - done(&l.id)).max(0),
            unit_share_minor: l.weight.get() * paid / (priced.max(1) * l.quantity.max(1)),
            order_item_id: l.id,
            name: v.name,
            size_label: v.size_label,
            sold_qty: v.sold_qty,
        })
        .collect()
}

fn paid_of(total: i64, service: i64, goods: i64, taxable: Option<bool>) -> i64 {
    if service == 0 || goods <= 0 {
        return (total - service).max(0);
    }
    // Service untaxed: it stands in the total as it is.
    if taxable == Some(false) {
        return total - service;
    }
    total * goods / (goods + service)
}

/// The sale's lines with what is still refundable on each.
pub(crate) fn refundable_lines(
    o: &models::OrderFull,
    refunds: &OrderRefundsView,
    locale: &str,
) -> Vec<RefundableLineView> {
    let paid = paid_for_items(o);
    let priced: i64 = o.items.iter().map(with_extras).sum();
    o.items
        .iter()
        .filter(|it| it.quantity > 0)
        // C13: a combo is refunded as a whole — the sheet offers its header
        // (the server spreads a header's units over every part), never a part
        // (`COMBO_WHOLE_ONLY`).
        .filter(|it| line_kind(it) != "combo_part")
        .map(|it| {
            let id = it.id.to_string();
            let line_total = if line_kind(it) == crate::menu::KIND_COMBO {
                parts_of(o, it).iter().map(|p| with_extras(p)).sum::<i64>()
            } else {
                with_extras(it)
            };
            let done: i32 = refunds
                .refunds
                .iter()
                .flat_map(|r| r.lines.iter())
                .filter(|l| l.order_item_id == id)
                .map(|l| l.qty)
                .sum();
            RefundableLineView {
                order_item_id: id,
                name: loc(&it.name_translations, &it.item_name, locale),
                size_label: crate::cart::real_size(it.size_label.clone().flatten()),
                sold_qty: it.quantity,
                refundable_qty: (it.quantity - done).max(0),
                unit_share_minor: line_total * paid
                    / (priced.max(1) * i64::from(it.quantity.max(1))),
            }
        })
        .collect()
}

/// The sale's lines as the money-back rule reads them: a combo as one, by its
/// header. Nothing is gone from them yet.
pub(crate) fn giveback_lines(
    o: &models::OrderFull,
    locale: &str,
) -> Vec<(
    madar_money::giveback::LineState,
    crate::giveback::VoidableLineView,
)> {
    o.items
        .iter()
        .filter(|it| it.quantity > 0 && line_kind(it) != "combo_part")
        .map(|it| {
            let weight = if line_kind(it) == crate::menu::KIND_COMBO {
                parts_of(o, it).iter().map(|p| with_extras(p)).sum::<i64>()
            } else {
                with_extras(it)
            };
            let state = madar_money::giveback::LineState {
                id: it.id.to_string(),
                quantity: i64::from(it.quantity),
                gone: 0,
                weight: madar_money::Minor::new(weight.max(0)),
            };
            let view = crate::giveback::VoidableLineView {
                order_item_id: state.id.clone(),
                name: loc(&it.name_translations, &it.item_name, locale),
                size_label: crate::cart::real_size(it.size_label.clone().flatten()),
                sold_qty: it.quantity,
                left_qty: it.quantity,
            };
            (state, view)
        })
        .collect()
}

/// The lines of a refund or a void with each combo as one: a part's money on
/// its header, where the header is there.
pub(crate) fn combos_in_one(o: &models::OrderFull, lines: &mut Vec<RefundLineView>) {
    let header_of = |id: &str| {
        let part = o.items.iter().find(|it| it.id.to_string() == id)?;
        part.combo_line_id.flatten().map(|h| h.to_string())
    };
    let mut parts = Vec::new();
    lines.retain(|l| match header_of(&l.order_item_id) {
        Some(header) => {
            parts.push((header, l.clone()));
            false
        }
        None => true,
    });
    for (header, part) in parts {
        match lines.iter_mut().find(|l| l.order_item_id == header) {
            Some(l) => l.amount_minor += part.amount_minor,
            None => lines.push(part),
        }
    }
}

/// Each picked line's share of a refund of `amount_minor`: unit share × qty,
/// scaled down together when they add up to more than the refund (the server
/// refuses lines that exceed it), never negative.
pub(crate) fn refund_line_amounts(shares: &[(i64, i32)], amount_minor: i64) -> Vec<i64> {
    let raw: Vec<i64> = shares
        .iter()
        .map(|(u, q)| (u * i64::from(*q)).max(0))
        .collect();
    let total: i64 = raw.iter().sum();
    if total <= amount_minor || total == 0 {
        return raw;
    }
    let out: Vec<i64> = raw
        .iter()
        .map(|r| r * amount_minor.max(0) / total)
        .collect();
    // Integer division only rounds down, so the sum never passes the amount.
    debug_assert!(out.iter().sum::<i64>() <= amount_minor.max(0));
    out
}

pub(crate) fn order_refunds_view(r: &models::OrderRefunds) -> OrderRefundsView {
    OrderRefundsView {
        order_id: r.order_id.to_string(),
        order_status: r.order_status.clone(),
        total_minor: r.total_amount,
        refunded_minor: r.refunded_amount,
        refunded_cash_minor: r.refunded_cash,
        refundable_remaining_minor: r.refundable_remaining,
        still_held_minor: r.still_held.flatten().unwrap_or(0),
        refunds: r.refunds.iter().map(refund_view).collect(),
    }
}

/// Resolve a per-order snapshot name to the device locale. Every order row
/// (item / addon / optional) freezes both the base name
/// AND its `name_translations` at sale time, so a past order reprints in
/// whatever language the device is set to now — not the language it sold in.
fn loc(translations: &serde_json::Value, base: &str, locale: &str) -> String {
    crate::menu::resolve(translations, base, locale)
}

/// Qty-suffix an addon label ("Oat milk ×2") after localizing its name.
fn addon_label(name: &str, translations: &serde_json::Value, qty: i32, locale: &str) -> String {
    let n = loc(translations, name, locale);
    if qty > 1 {
        format!("{n} ×{qty}")
    } else {
        n
    }
}

/// A line's add-ons, each with what it adds for the WHOLE line (the row's
/// own `line_total`, all units): the receipt's combo part and the history
/// detail read them the same way.
fn priced_addons(
    it: &models::OrderItemFull,
    locale: &str,
) -> Vec<crate::checkout::ReceiptModifierView> {
    it.addons
        .iter()
        .map(|a| crate::checkout::ReceiptModifierView {
            name: addon_label(&a.addon_name, &a.name_translations, a.quantity, locale),
            price_minor: a.line_total,
        })
        .collect()
}

/// A line's optional fields, each with what it adds for the whole line.
fn priced_optionals(
    it: &models::OrderItemFull,
    locale: &str,
) -> Vec<crate::checkout::ReceiptModifierView> {
    it.optionals
        .iter()
        .map(|op| crate::checkout::ReceiptModifierView {
            name: loc(&op.name_translations, &op.field_name, locale),
            price_minor: op.price * it.quantity.max(1) as i64,
        })
        .collect()
}

/// The bill's deals, `<name> −discount` (C8), in the device's language.
fn deal_views(o: &models::OrderFull, locale: &str) -> Vec<crate::checkout::ReceiptDealView> {
    o.deals
        .iter()
        .flatten()
        .map(|d| crate::checkout::ReceiptDealView {
            name: loc(&d.name_translations, &d.name, locale),
            discount_minor: d.discount,
        })
        .collect()
}

pub(crate) fn order_detail_view(o: &models::OrderFull, locale: &str) -> OrderDetailView {
    let deals = deal_views(o, locale);
    OrderDetailView {
        id: o.id.to_string(),
        order_number: Some(o.order_number),
        status: o.status.clone(),
        payment_label: o.payment_method.clone(),
        subtotal_minor: o.subtotal,
        // The lines print at their normal prices, so the subtotal they sit
        // over does too; each deal then comes off as its own row (B5).
        gross_subtotal_minor: o.subtotal + deals.iter().map(|d| d.discount_minor).sum::<i64>(),
        discount_minor: o.discount_amount,
        tax_minor: o.tax_amount,
        total_minor: o.total_amount,
        created_at: o.created_at.rfc3339_own(),
        lines: o
            .items
            .iter()
            .map(|it| OrderDetailLineView {
                name: loc(&it.name_translations, &it.item_name, locale),
                qty: it.quantity as i64,
                size_label: it
                    .size_label
                    .clone()
                    .flatten()
                    .filter(|s| !s.is_empty() && !crate::cart::is_one_size(s)),
                kind: line_kind(it).to_string(),
                // A combo's header shows what its parts come to, any other
                // line what it adds: its add-ons sit ON TOP of its
                // `line_total` (B6). A line in a deal shows its normal price
                // (the deal is its own row).
                line_total_minor: match line_kind(it) {
                    crate::menu::KIND_COMBO => parts_of(o, it).iter().map(|p| with_extras(p)).sum(),
                    "combo_part" => with_extras(it),
                    _ => with_extras(it) + it.deal_minor.unwrap_or(0).max(0),
                },
                addons: priced_addons(it, locale),
                optionals: priced_optionals(it, locale),
            })
            .collect(),
        deals,
    }
}

/// A sold line's note as a reprint shows it: its own dine in / pickup in
/// front when the line went a different way from its order.
fn line_note(o: &models::OrderFull, it: &models::OrderItemFull, locale: &str) -> Option<String> {
    let own = it.service_mode.clone().flatten().map(|m| m == "dine_in");
    let order = o.service_mode.as_deref() == Some("dine_in");
    crate::checkout::note_with_mode(
        crate::checkout::note_text(it.notes.clone().flatten().as_deref()),
        own,
        order,
        locale,
    )
}

/// A combo header and its parts as one receipt line (C12): `n × <name> ……
/// n×P`, then each part with its size, its surcharge and its add-ons — the
/// same layout the till printed when it sold it.
fn combo_receipt_line(
    o: &models::OrderFull,
    header: &models::OrderItemFull,
    locale: &str,
) -> crate::checkout::ReceiptLineView {
    use crate::checkout::{ReceiptLineView, ReceiptPartView};
    let parts = parts_of(o, header);
    ReceiptLineView {
        name: loc(&header.name_translations, &header.item_name, locale),
        qty: header.quantity as i64,
        size_label: None,
        line_total_minor: parts.iter().map(|p| with_extras(p)).sum(),
        reward_label: None,
        staff_label: None,
        staff_comp_minor: 0,
        addons: vec![],
        optionals: vec![],
        kind: crate::menu::KIND_COMBO.to_string(),
        unit_price_minor: header.combo_unit_price.flatten().unwrap_or(0),
        parts: parts
            .iter()
            .map(|p| ReceiptPartView {
                name: loc(&p.name_translations, &p.item_name, locale),
                qty: p.quantity as i64,
                size_label: p
                    .size_label
                    .clone()
                    .flatten()
                    .filter(|s| !s.is_empty() && !crate::cart::is_one_size(s)),
                // The slot as sold, in the device's language (English when
                // it was sold without an Arabic name, or before they were kept).
                slot_name: p
                    .combo_slot_name
                    .clone()
                    .flatten()
                    .as_deref()
                    .filter(|s| !s.is_empty())
                    .map(|s| {
                        loc(
                            p.combo_slot_name_translations
                                .as_ref()
                                .unwrap_or(&serde_json::Value::Null),
                            s,
                            locale,
                        )
                    }),
                surcharge_minor: p.combo_surcharge.unwrap_or(0),
                addons: priced_addons(p, locale),
                optionals: priced_optionals(p, locale),
                note: crate::checkout::note_text(p.notes.clone().flatten().as_deref()),
            })
            .collect(),
        deal_minor: 0,
        note: line_note(o, header, locale),
    }
}

/// Project a fetched order into a printable receipt (reprint from history) —
/// the full breakdown (modifiers, delivery block) so a
/// reprint is byte-identical to the original. `locale` localizes the address
/// "Unit"/"Floor" prefixes.
#[cfg(test)]
pub(crate) fn order_to_receipt(
    o: &models::OrderFull,
    locale: &str,
) -> crate::checkout::ReceiptView {
    order_to_receipt_with(o, locale, &[])
}

/// The names of the people a split sale is shared between (`serve_shares`,
/// largest share first as the API lists them); `None` on every other sale,
/// which names its one person (`sold_by_name`) as before.
fn served_names(shares: Option<&[models::ServeShare]>) -> Option<Vec<String>> {
    let shares = shares.filter(|s| s.len() > 1)?;
    let names: Vec<String> = shares
        .iter()
        .filter_map(|s| s.name.clone().flatten())
        .filter(|n| !n.trim().is_empty())
        .collect();
    Some(names).filter(|n| n.len() > 1)
}

/// [`order_to_receipt`], naming a track 2-4 reward's track ("Reward · Cakes")
/// from `track_names` (the feed's, [`crate::loyalty::feed_track_names`]).
pub(crate) fn order_to_receipt_with(
    o: &models::OrderFull,
    locale: &str,
    track_names: &[(u32, String)],
) -> crate::checkout::ReceiptView {
    use crate::checkout::{ReceiptLineView, ReceiptModifierView};

    let lines = o
        .items
        .iter()
        // A combo's parts print under its header, not as lines of their own.
        .filter(|it| line_kind(it) != "combo_part")
        .map(|it| {
            if line_kind(it) == crate::menu::KIND_COMBO {
                return combo_receipt_line(o, it, locale);
            }
            let addons = it
                .addons
                .iter()
                .map(|a| ReceiptModifierView {
                    name: addon_label(&a.addon_name, &a.name_translations, a.quantity, locale),
                    price_minor: a.unit_price * a.quantity.max(1) as i64,
                })
                .collect();
            let optionals = it
                .optionals
                .iter()
                .map(|op| ReceiptModifierView {
                    name: loc(&op.name_translations, &op.field_name, locale),
                    price_minor: op.price,
                })
                .collect();
            // A staff drink: the stored figures are NET of the comp (contract
            // §3) — the size part is off `line_total`, each pick's part off
            // that pick's own row. The receipt prints the NORMAL price and
            // then the comp as one line discount, so all of it goes back on.
            // Absent from an older server: then 0.
            let staff_comp = it.staff_comp_minor.unwrap_or(0).max(0);
            ReceiptLineView {
                name: loc(&it.name_translations, &it.item_name, locale),
                qty: it.quantity as i64,
                size_label: crate::cart::real_size(it.size_label.clone().flatten()),
                line_total_minor: with_extras(it) + staff_comp,
                staff_label: (staff_comp > 0 || it.staff_drink_id.flatten().is_some())
                    .then(|| crate::i18n::tr(locale, "staff_pool.badge")),
                staff_comp_minor: staff_comp,
                reward_label: it.is_reward.unwrap_or(false).then(|| {
                    let track = it
                        .reward_track
                        .flatten()
                        .and_then(|t| u32::try_from(t).ok());
                    let name = track.and_then(|t| track_names.iter().find(|(p, _)| *p == t));
                    crate::loyalty::cover_label(
                        it.reward_units.unwrap_or(0) as i64,
                        name.map(|(_, n)| n.as_str()),
                        // api v1.24.0+ says which; an older server, a reward.
                        it.reward_source.clone().flatten().as_deref() == Some("gift"),
                        locale,
                    )
                }),
                addons,
                optionals,
                kind: crate::menu::KIND_ITEM.to_string(),
                unit_price_minor: it.unit_price,
                parts: vec![],
                deal_minor: it.deal_minor.unwrap_or(0).max(0),
                note: line_note(o, it, locale),
            }
        })
        .map(|mut l| {
            // The stored figure is net of the deal; the receipt prints the
            // normal price and the deal as its own row under the subtotal.
            l.line_total_minor += l.deal_minor;
            l
        })
        .collect();

    let is_delivery = o.order_type == "delivery";
    let dinfo = o.delivery.clone().flatten();
    let delivery_address = dinfo.as_ref().and_then(|d| {
        crate::delivery::address_line(
            locale,
            [
                &d.place_name,
                &d.address_line,
                &d.unit_number,
                &d.floor,
                &d.landmark,
            ],
        )
    });

    crate::checkout::ReceiptView {
        voided: None,
        local_order_id: o.id.to_string(),
        order_number: Some(o.order_number as i64),
        display_number: crate::checkout::server_display_number(
            o.display_number.as_deref(),
            o.order_ref.clone().flatten().as_deref(),
            o.device_code.clone().flatten().as_deref(),
            o.order_number as i64,
        ),
        order_ref: o.order_ref.clone().flatten().filter(|s| !s.is_empty()),
        is_voided: reads_voided(&o.status, &o.all_voided_at),
        lines,
        payment_label: o.payment_method.clone(),
        subtotal_minor: o.subtotal,
        discount_minor: o.discount_amount,
        tax_minor: o.tax_amount,
        service_charge_minor: o.service_charge_amount.unwrap_or(0),
        // The bill's own flag; an order from before it was recorded reads it
        // from its figures, as the till's views do.
        tax_inclusive: o.tax_inclusive.flatten().unwrap_or_else(|| {
            crate::till_views::sale_tax_inclusive(
                o.subtotal,
                o.discount_amount,
                o.service_charge_amount.unwrap_or(0),
                o.delivery_fee,
                o.tax_amount,
                o.total_amount,
            )
        }),
        // The rate that actually applied to THIS sale — a reprint must not
        // show today's rate for an older bill. Absent on an order from
        // before the backend recorded it; 0 there is a rare, honest gap
        // rather than a guess.
        tax_rate: o.tax_rate_applied.flatten().unwrap_or(0.0),
        service_charge_waived_minor: o
            .service_charge_waived_by
            .flatten()
            .map(|_| o.service_charge_waived_amount.flatten().unwrap_or(0))
            .unwrap_or(0),
        service_charge_waived_by_name: o
            .service_charge_waived_by
            .flatten()
            .and(o.service_charge_waived_by_name.clone().flatten())
            .filter(|s| !s.is_empty()),
        delivery_fee_minor: o.delivery_fee,
        total_minor: o.total_amount,
        tip_minor: o.tip_amount.flatten().unwrap_or(0),
        amount_tendered_minor: o.amount_tendered.flatten().unwrap_or(0),
        change_minor: o.change_given.flatten().unwrap_or(0),
        is_cash: o.amount_tendered.flatten().is_some(),
        customer_name: o.customer_name.clone().flatten().filter(|s| !s.is_empty()),
        teller_name: Some(o.teller_name.clone()).filter(|s| !s.is_empty()),
        // A reprint names who served it, as the first print did: the one
        // person, or everyone a split sale is shared between ("Ahmed, Sara").
        served_by_name: served_names(o.serve_shares.clone().flatten().as_deref())
            .map(|names| crate::serve_split::name_list(locale, &names))
            .or_else(|| o.sold_by_name.clone().flatten())
            .filter(|s| !s.is_empty()),
        is_delivery,
        delivery_channel: if is_delivery {
            o.delivery_channel
                .clone()
                .flatten()
                .filter(|s| !s.is_empty())
        } else {
            None
        },
        customer_phone: dinfo
            .as_ref()
            .map(|d| crate::customers::dialled(&d.customer_phone))
            .filter(|s| !s.is_empty()),
        delivery_address,
        delivery_zone: dinfo
            .as_ref()
            .and_then(|d| d.zone_name.clone().flatten())
            .filter(|s| !s.is_empty()),
        delivery_ref: dinfo
            .as_ref()
            .and_then(|d| d.delivery_ref.clone().flatten())
            .filter(|s| !s.is_empty()),
        payment_hint: dinfo
            .as_ref()
            .and_then(|d| d.payment_method_hint.clone().flatten())
            .filter(|s| !s.is_empty()),
        delivery_notes: dinfo
            .as_ref()
            .and_then(|d| d.delivery_notes.clone().flatten())
            .filter(|s| !s.is_empty()),
        note: crate::checkout::note_text(o.notes.clone().flatten().as_deref()),
        queued_offline: false,
        created_at: o.created_at.rfc3339_own(),
        // Only a SPLIT lists its legs; one leg is the payment line already.
        staff_notice: None,
        deals: deal_views(o, locale),
        // `takeaway` | `dine_in`; an older server omits it, and nothing prints.
        service_mode: o.service_mode.clone().filter(|s| !s.is_empty()),
        loyalty_notice: o
            .loyalty_redemption_refused
            .clone()
            .flatten()
            .map(|why| crate::loyalty::refusal_notice(&why, locale)),
        payments: if o.payment_legs.len() > 1 {
            o.payment_legs
                .iter()
                .map(|leg| crate::checkout::ReceiptPaymentView {
                    label: leg.method.clone(),
                    amount_minor: leg.amount,
                })
                .collect()
        } else {
            Vec::new()
        },
    }
}

/// Live shift totals for the action-bar stats pill: sales total + order count,
/// voided orders and those refunded in full excluded, as on the Z (neither is
/// a sale any more). Mirrors the Flutter pill, which sums `orderHistoryProvider` the same way.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TillStatsView {
    pub sales_minor: i64,
    pub order_count: i64,
}

/// Derive the stats pill from the orders the host already holds (synced +
/// queued, from `list_till_orders`). Pure — no store/network — so the host can
/// recompute it cheaply whenever the order list changes.
pub fn till_stats(orders: &[OrderSummaryView]) -> TillStatsView {
    let mut sales_minor = 0i64;
    let mut order_count = 0i64;
    for o in orders {
        if matches!(o.status.as_str(), "voided" | "refunded") {
            continue;
        }
        order_count += 1;
        sales_minor += o.total_minor - o.voided_minor.unwrap_or(0);
    }
    TillStatsView {
        sales_minor,
        order_count,
    }
}

/// The server keeps `refunded` for the tills that know no more, and says apart
/// that every item was voided: that reads Voided.
fn reads_voided(status: &str, all_voided_at: &Option<Option<String>>) -> bool {
    status == "voided" || all_voided_at.as_ref().is_some_and(Option::is_some)
}

/// Project a synced server order.
pub(crate) fn from_server(o: &models::Order) -> OrderSummaryView {
    OrderSummaryView {
        id: o.id.to_string(),
        order_number: Some(o.order_number),
        subtotal_minor: o.subtotal,
        tax_minor: o.tax_amount,
        total_minor: o.total_amount,
        payment_label: o.payment_method.clone(),
        status: if reads_voided(&o.status, &o.all_voided_at) {
            "voided".into()
        } else {
            o.status.clone()
        },
        created_at: o.created_at.rfc3339_own(),
        queued: false,
        teller_name: Some(o.teller_name.clone()).filter(|s| !s.is_empty()),
        // A sale split across people names them all, largest share first.
        sold_by_name: served_names(o.serve_shares.as_ref().and_then(|s| s.as_deref()))
            .map(|names| crate::serve_split::name_list_auto(&names))
            .or_else(|| o.sold_by_name.clone().flatten())
            .filter(|s| !s.is_empty()),
        order_type: o.order_type.clone(),
        price_flagged: o.price_flagged.unwrap_or(false),
        customer_name: o.customer_name.clone().flatten().filter(|s| !s.is_empty()),
        order_ref: o.order_ref.clone().flatten().filter(|s| !s.is_empty()),
        display_number: crate::checkout::server_display_number(
            o.display_number.as_deref(),
            o.order_ref.clone().flatten().as_deref(),
            o.device_code.clone().flatten().as_deref(),
            o.order_number as i64,
        ),
        voided_minor: None,
        refunded_minor: None,
    }
}

/// Merge still-queued offline orders with the synced server rows for the history
/// view. Drops any queued order whose client-minted `order_ref` ALREADY appears on
/// a server row — the inflight / lost-response window where the local outbox copy
/// and the server copy coexist. WITHOUT this dedup the order shows twice and
/// `till_stats` double-counts the shift's sales + order count (the offline/online
/// merge bug). Queued-with-no-ref (pre-first-sync edge) can't be deduped, so it's
/// kept — it isn't on the server yet anyway. Queued stay on top (newest), then server.
pub fn merge_for_view(
    queued: Vec<OrderSummaryView>,
    server: Vec<OrderSummaryView>,
) -> Vec<OrderSummaryView> {
    let synced: std::collections::HashSet<&str> = server
        .iter()
        .filter_map(|o| o.order_ref.as_deref())
        .collect();
    let mut out: Vec<OrderSummaryView> = queued
        .into_iter()
        .filter(|q| q.order_ref.as_deref().is_none_or(|r| !synced.contains(r)))
        .collect();
    out.extend(server);
    out
}

#[cfg(test)]
mod tests {
    #[test]
    fn refund_line_amounts_scale_down_to_the_refund() {
        assert_eq!(
            refund_line_amounts(&[(500, 2), (300, 1)], 5000),
            vec![1000, 300]
        );
        let scaled = refund_line_amounts(&[(500, 2), (300, 1)], 650);
        assert!(scaled.iter().sum::<i64>() <= 650);
        assert_eq!(scaled, vec![500, 150]);
        assert_eq!(refund_line_amounts(&[], 100), Vec::<i64>::new());
    }

    use super::*;
    use madar_time::ext::InstantExt;

    fn summary(total: i64, status: &str) -> OrderSummaryView {
        OrderSummaryView {
            id: "o".into(),
            order_number: None,
            subtotal_minor: total,
            tax_minor: 0,
            total_minor: total,
            payment_label: "Cash".into(),
            status: status.into(),
            created_at: "2026-06-21T10:00:00Z".into(),
            queued: status == "queued",
            teller_name: None,
            sold_by_name: None,
            order_type: "dine_in".into(),
            price_flagged: false,
            customer_name: None,
            order_ref: None,
            display_number: String::new(),
            voided_minor: None,
            refunded_minor: None,
        }
    }

    /// The server keeps `refunded` for the tills that know no more, and says
    /// apart that every item was voided: here it reads Voided, in the list of
    /// every till's sales and on its receipt.
    #[test]
    fn a_sale_voided_item_by_item_reads_voided_as_the_server_lists_it() {
        let at = Some(Some("2026-12-31T15:00:00Z".to_string()));
        let mut o = models::Order {
            status: "refunded".into(),
            ..Default::default()
        };
        assert_eq!(from_server(&o).status, "refunded");
        o.all_voided_at = at.clone();
        assert_eq!(from_server(&o).status, "voided");

        let mut full = order_full(vec![]);
        full.status = "refunded".into();
        assert!(!order_to_receipt(&full, "en").is_voided);
        full.all_voided_at = at;
        assert!(order_to_receipt(&full, "en").is_voided);
    }

    #[test]
    fn history_rows_carry_the_device_display_number() {
        let mut o = models::Order {
            order_number: 12,
            order_ref: Some(Some("MAA-260913-36B-0012".into())),
            ..Default::default()
        };
        assert_eq!(from_server(&o).display_number, "36B-12");
        o.order_ref = Some(Some("MAA-260913-36B-0012~AB12".into()));
        assert_eq!(from_server(&o).display_number, "36B-12~AB12");
        o.order_ref = Some(Some("MAA-260913-ABCDEF-007".into()));
        o.order_number = 7;
        assert_eq!(
            from_server(&o).display_number,
            "7",
            "server-numbered (legacy) ref"
        );
        // The server's own display_number wins over the derivation.
        o.order_number = 12;
        o.order_ref = Some(Some("MAA-260913-36B-0012".into()));
        o.display_number = Some("36B-12~AB12".into());
        assert_eq!(from_server(&o).display_number, "36B-12~AB12");
        o.display_number = Some(String::new());
        assert_eq!(
            from_server(&o).display_number,
            "36B-12",
            "an empty value falls back to the ref"
        );
    }

    #[test]
    fn shift_stats_sums_nonvoided_and_excludes_voided() {
        let orders = vec![
            summary(5000, "completed"),
            summary(3000, "queued"),
            summary(9999, "voided"), // excluded from both count + total
            summary(2000, "failed"), // an unsynced sale still counts
        ];
        let s = till_stats(&orders);
        assert_eq!(s.order_count, 3);
        assert_eq!(s.sales_minor, 10000);
        // Empty list → zeros (no open-shift activity yet).
        assert_eq!(
            till_stats(&[]),
            TillStatsView {
                sales_minor: 0,
                order_count: 0
            }
        );
    }

    fn summary_ref(total: i64, status: &str, order_ref: Option<&str>) -> OrderSummaryView {
        OrderSummaryView {
            order_ref: order_ref.map(|s| s.into()),
            ..summary(total, status)
        }
    }

    #[test]
    fn merge_for_view_dedups_a_synced_queued_order_by_ref() {
        // THE offline/online merge bug: an order rung offline (queued) that has
        // since synced — same client-minted order_ref now on a server row — must
        // show ONCE, not twice, and must not double-count the shift stats pill.
        let queued = vec![
            summary_ref(2280, "queued", Some("LB1-260620-T1-0001")), // already synced
            summary_ref(1500, "queued", Some("LB1-260620-T1-0002")), // still offline
        ];
        let server = vec![summary_ref(2280, "completed", Some("LB1-260620-T1-0001"))];
        let merged = merge_for_view(queued, server);
        assert_eq!(merged.len(), 2, "the synced order must not appear twice");
        assert_eq!(
            merged
                .iter()
                .filter(|o| o.order_ref.as_deref() == Some("LB1-260620-T1-0001"))
                .count(),
            1
        );
        // till_stats over the merged list is therefore no longer double-counted.
        let st = till_stats(&merged);
        assert_eq!(st.order_count, 2, "stats must count the synced order once");
        assert_eq!(st.sales_minor, 2280 + 1500);
    }

    #[test]
    fn merge_for_view_keeps_offline_only_and_refless_orders() {
        let queued = vec![
            summary_ref(1000, "queued", None), // no ref yet → keep
            summary_ref(2000, "queued", Some("LB1-260620-T1-0009")), // offline-only → keep
        ];
        let server = vec![summary_ref(3000, "completed", Some("LB1-260620-T1-0001"))];
        assert_eq!(
            merge_for_view(queued, server).len(),
            3,
            "nothing on the server → keep all"
        );
    }

    #[test]
    fn a_refund_handed_over_offline_shows_before_it_drains() {
        let store = Store::open("").unwrap();
        let order = uid(7);
        assert!(pending_refunds(&store, &order.to_string(), "Sara")
            .unwrap()
            .is_empty());

        let mut request = models::CreateRefundRequest::new(
            2500,
            "cash".into(),
            order,
            models::RefundReason::WrongOrder,
        );
        request.note = Some(Some("spilled".into()));
        let cmd = RefundOrderCommand {
            request,
            approval: None,
            named: None,
        };
        store
            .enqueue(&crate::store::NewOutboxOp {
                id: "r1".into(),
                op_type: "refund_order".into(),
                idempotency_key: "r1".into(),
                payload: serde_json::to_string(&cmd).unwrap(),
                event_at: "2026-06-20T12:00:00+00:00".into(),
                ..Default::default()
            })
            .unwrap();

        let rows = pending_refunds(&store, &order.to_string(), "Sara").unwrap();
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].amount_minor, 2500);
        assert_eq!(rows[0].reason, "wrongorder");
        assert_eq!(rows[0].note.as_deref(), Some("spilled"));
        assert_eq!(rows[0].issued_by_name, "Sara");
        assert!(rows[0].queued, "it has not reached the server yet");
        assert!(
            !rows[0].is_cash,
            "whether a method is cash is the server's fact, never guessed here"
        );

        // Another order's refund is not this order's.
        assert!(pending_refunds(&store, &uid(8).to_string(), "Sara")
            .unwrap()
            .is_empty());
    }

    // ---- builders for the wire models ----------------------------------

    fn uid(b: u8) -> uuid::Uuid {
        let mut bytes = [0u8; 16];
        bytes[15] = b;
        uuid::Uuid::from_bytes(bytes)
    }

    fn ts() -> madar_time::OffsetDateTime {
        madar_time::wire::parse_rfc3339("2026-06-21T10:00:00+00:00").unwrap()
    }

    fn addon(name: &str, qty: i32, unit_price: i64) -> models::OrderItemAddon {
        let mut a = models::OrderItemAddon::new(
            uid(1),
            name.into(),
            uid(2),
            unit_price * i64::from(qty),
            serde_json::json!({}),
            uid(3),
            qty,
            unit_price,
        );
        a.line_total = unit_price * i64::from(qty);
        a
    }

    fn optional(field: &str, price: i64) -> models::OrderItemOptional {
        models::OrderItemOptional::new(field.into(), uid(4), serde_json::json!({}), uid(5), price)
    }

    fn item(name: &str, qty: i32, line_total: i64) -> models::OrderItemFull {
        models::OrderItemFull::new(
            false,
            None,
            uid(20),
            name.into(),
            line_total,
            serde_json::json!({}),
            uid(21),
            qty,
            line_total / i64::from(qty.max(1)),
            vec![],
            vec![],
        )
    }

    fn order_full(items: Vec<models::OrderItemFull>) -> models::OrderFull {
        let mut o = models::OrderFull::new(
            uid(30),
            ts().rfc3339_z(),
            0, // delivery_fee
            0, // discount_amount
            0, // discount_value — an INTEGER on the wire again; see
            // `discounts::wire` in the backend and `cart::discount_rate`.
            uid(31),
            42, // order_number
            "dine_in".into(),
            vec![], // payment_legs — split payments aren't what these tests cover
            "Cash".into(),
            uid(32),
            "completed".into(),
            10000, // subtotal
            1400,  // tax_amount
            uid(33),
            "Tara".into(), // teller_name
            uid(32),       // till_id (same as the deprecated shift_id)
            11400,         // total_amount
            items,
        );
        o.customer_name = Some(Some("Alice".into()));
        o
    }

    fn server_order(total: i64, status: &str) -> models::Order {
        let mut o = models::Order::new(
            uid(40),
            ts().rfc3339_z(),
            0,
            0,
            0, // discount_value — an INTEGER on the wire again; see
            // `discounts::wire` in the backend and `cart::discount_rate`.
            uid(41),
            7,
            "dine_in".into(),
            vec![], // payment_legs
            "Card".into(),
            uid(42),
            status.into(),
            (total as f64 / 1.14).round() as i64,
            total - (total as f64 / 1.14).round() as i64,
            uid(43),
            "Bob".into(),
            uid(42), // till_id
            total,
        );
        o.status = status.into();
        o
    }

    fn delivery_info() -> models::OrderDeliveryInfo {
        models::OrderDeliveryInfo::new("outside".into(), "01000000000".into())
    }

    // ---- combos and deals (COMBOS_CONTRACT §3.2, C12, C13) ---------------

    /// The worked example sold twice, as the server returns it: the header
    /// (no money) first, then its parts in slot order, each at its share
    /// plus its surcharge; then a croissant line in a deal (net of it).
    fn combo_order() -> models::OrderFull {
        let header_id = uid(100);
        let mut header = item("Lunch deal", 2, 0);
        header.id = header_id;
        header.unit_price = 0;
        header.line_kind = Some("combo".into());
        header.combo_unit_price = Some(Some(15000));
        header.name_translations = serde_json::json!({ "ar": "وجبة الغداء" });
        let part =
            |id: u8, name: &str, slot: &str, size: Option<&str>, share: i64, surcharge: i64| {
                let mut p = item(name, 2, share + surcharge);
                p.id = uid(id);
                p.line_kind = Some("combo_part".into());
                p.combo_line_id = Some(Some(header_id));
                p.combo_slot_name = Some(Some(slot.into()));
                p.combo_share = Some(share);
                p.combo_surcharge = Some(surcharge);
                p.size_label = size.map(|s| Some(s.to_string()));
                p
            };
        let burger = part(101, "Burger", "Main", Some("one_size"), 17142, 0);
        let fries = part(102, "Fries", "Side", None, 5716, 0);
        let mut latte = part(103, "Latte", "Drink", Some("Large"), 7142, 2000);
        latte.addons = vec![addon("Oat milk", 1, 1500)];
        latte.addons[0].line_total = 3000; // the pick's add-on for both combos
        let mut croissant = item("Croissant", 2, 9000);
        croissant.id = uid(104);
        croissant.unit_price = 5500;
        croissant.deal_minor = Some(2000);
        let mut o = order_full(vec![header, burger, fries, latte, croissant]);
        o.deals = Some(vec![models::OrderDeal::new(
            uid(110),
            2000,
            uid(111),
            vec![models::OrderDealLine::new(2000, uid(104), 2)],
            "Any 2 bites for 90".into(),
            serde_json::json!({ "ar": "أي قطعتين بـ 90" }),
            1,
        )]);
        o
    }

    #[test]
    #[allow(
        clippy::type_complexity,
        reason = "a test's expected rows, spelled out"
    )]
    fn a_reprint_rebuilds_the_combo_from_its_header_and_parts() {
        let r = order_to_receipt(&combo_order(), "en");
        assert_eq!(
            r.lines.len(),
            2,
            "the parts print under their header, not as lines"
        );
        let c = &r.lines[0];
        assert_eq!(
            (c.kind.as_str(), c.name.as_str(), c.qty, c.unit_price_minor),
            ("combo", "Lunch deal", 2, 15000)
        );
        assert_eq!(c.line_total_minor, 17142 + 5716 + 9142 + 3000);
        let parts: Vec<(&str, i64, Option<&str>, Option<&str>, i64)> = c
            .parts
            .iter()
            .map(|p| {
                (
                    p.name.as_str(),
                    p.qty,
                    p.size_label.as_deref(),
                    p.slot_name.as_deref(),
                    p.surcharge_minor,
                )
            })
            .collect();
        assert_eq!(
            parts,
            vec![
                ("Burger", 2, None, Some("Main"), 0),
                ("Fries", 2, None, Some("Side"), 0),
                ("Latte", 2, Some("Large"), Some("Drink"), 2000),
            ]
        );
        assert_eq!(c.parts[2].addons[0].price_minor, 3000);
        // The plain line prints at its normal price; the deal is its own row.
        assert_eq!(
            (r.lines[1].line_total_minor, r.lines[1].deal_minor),
            (11000, 2000)
        );
        assert_eq!(r.deals.len(), 1);
        assert_eq!(
            (r.deals[0].name.as_str(), r.deals[0].discount_minor),
            ("Any 2 bites for 90", 2000)
        );
        // In Arabic, the frozen translations.
        let ar = order_to_receipt(&combo_order(), "ar");
        assert_eq!(ar.lines[0].name, "وجبة الغداء");
        assert_eq!(ar.deals[0].name, "أي قطعتين بـ 90");
    }

    /// Arabic slot names on a sold combo (owner, 2026-09-27): a part keeps
    /// the slot's names as sold, and the reprint names it in the device's
    /// language; a slot sold with no Arabic name (or from a server that did
    /// not keep them) reads in English.
    #[test]
    fn a_reprint_names_each_slot_in_the_devices_language() {
        let mut o = combo_order();
        o.items[1].combo_slot_name_translations =
            Some(serde_json::json!({ "ar": "الطبق الرئيسي" }));
        o.items[3].combo_slot_name_translations = Some(serde_json::json!({ "ar": "مشروب" }));
        let slots = |r: &crate::checkout::ReceiptView| -> Vec<Option<String>> {
            r.lines[0]
                .parts
                .iter()
                .map(|p| p.slot_name.clone())
                .collect()
        };
        assert_eq!(
            slots(&order_to_receipt(&o, "ar")),
            vec![
                Some("الطبق الرئيسي".to_string()),
                Some("Side".to_string()),
                Some("مشروب".to_string())
            ]
        );
        assert_eq!(
            slots(&order_to_receipt(&o, "en")),
            vec![
                Some("Main".to_string()),
                Some("Side".to_string()),
                Some("Drink".to_string())
            ]
        );
        // The stored row the feed sends parses with and without the field.
        let row = serde_json::to_value(&o.items[3]).unwrap();
        assert_eq!(row["combo_slot_name_translations"]["ar"], "مشروب");
        let mut old = row.clone();
        old.as_object_mut()
            .unwrap()
            .remove("combo_slot_name_translations");
        let old: models::OrderItemFull = serde_json::from_value(old).unwrap();
        assert_eq!(old.combo_slot_name_translations, None);
    }

    #[test]
    fn the_order_detail_shows_the_header_with_its_parts_total() {
        let v = order_detail_view(&combo_order(), "en");
        let kinds: Vec<(&str, i64)> = v
            .lines
            .iter()
            .map(|l| (l.kind.as_str(), l.line_total_minor))
            .collect();
        assert_eq!(
            kinds,
            vec![
                ("combo", 35000),
                ("combo_part", 17142),
                ("combo_part", 5716),
                // A part's add-ons are on top of its share: its row adds them.
                ("combo_part", 9142 + 3000),
                ("item", 11000)
            ]
        );
        assert_eq!(v.lines[1].size_label, None, "one_size is no size");
    }

    /// T2's bill (B5, B6): "Coffee & Treat" ×2 at P 250.00, its Latte with
    /// oat milk (+80.00 for both), a large Vanilla Soft Serve (+30.00) and
    /// Cookies (+40.00); then two pastries in "Any 2 pastries for 250"
    /// (120.00 + 180.00, −50.00). Net subtotal 900.00, tax 126.00 on top.
    fn deal_and_combo_order() -> models::OrderFull {
        let header_id = uid(120);
        let mut header = item("Coffee & Treat", 2, 0);
        header.id = header_id;
        header.unit_price = 0;
        header.line_kind = Some("combo".into());
        header.combo_unit_price = Some(Some(25000));
        let part = |id: u8, name: &str, line_total: i64, surcharge: i64| {
            let mut p = item(name, 2, line_total);
            p.id = uid(id);
            p.line_kind = Some("combo_part".into());
            p.combo_line_id = Some(Some(header_id));
            p.combo_share = Some(line_total - surcharge);
            p.combo_surcharge = Some(surcharge);
            p
        };
        let mut latte = part(121, "Latte", 14880, 0);
        latte.addons = vec![addon("Oat Milk", 1, 4000)];
        latte.addons[0].line_total = 8000; // the pick, for both combos
        latte.addons[0].name_translations = serde_json::json!({ "ar": "حليب الشوفان" });
        let mut vanilla = part(122, "Vanilla Soft Serve", 16692, 3000);
        vanilla.size_label = Some(Some("large".into()));
        let cookie_part = part(123, "Cookies", 25428, 4000);
        let mut brownies = item("Brownies", 1, 10000);
        brownies.id = uid(124);
        brownies.unit_price = 12000;
        brownies.deal_minor = Some(2000);
        let mut cookies = item("Cookies", 1, 15000);
        cookies.id = uid(125);
        cookies.unit_price = 18000;
        cookies.deal_minor = Some(3000);
        let mut o = order_full(vec![header, latte, vanilla, cookie_part, brownies, cookies]);
        o.subtotal = 90000;
        o.tax_amount = 12600;
        o.total_amount = 102600;
        o.deals = Some(vec![models::OrderDeal::new(
            uid(126),
            5000,
            uid(127),
            vec![
                models::OrderDealLine::new(2000, uid(124), 1),
                models::OrderDealLine::new(3000, uid(125), 1),
            ],
            "Any 2 pastries for 250".into(),
            serde_json::json!({ "ar": "أي قطعتين معجنات بـ ٢٥٠" }),
            1,
        )]);
        o
    }

    #[test]
    fn the_order_detail_adds_up_with_a_deal_and_combo_add_ons() {
        let v = order_detail_view(&deal_and_combo_order(), "en");
        let row = |kind: &str| -> i64 {
            v.lines
                .iter()
                .filter(|l| l.kind == kind)
                .map(|l| l.line_total_minor)
                .sum()
        };
        // B6: each part's row is what it adds, its add-ons included, so the
        // parts come to their combo's own figure (500 + 30 + 40 + 80).
        assert_eq!(row("combo"), 65000);
        assert_eq!(row("combo_part"), 65000, "the parts add up to the combo");
        let latte = &v.lines[1];
        assert_eq!(
            (latte.name.as_str(), latte.line_total_minor),
            ("Latte", 22880)
        );
        assert_eq!(
            latte
                .addons
                .iter()
                .map(|a| (a.name.as_str(), a.price_minor))
                .collect::<Vec<_>>(),
            vec![("Oat Milk", 8000)],
            "the add-on carries its price for the whole line"
        );
        // B5: the lines at their normal prices, then the deal as its own row.
        assert_eq!(
            v.lines
                .iter()
                .filter(|l| l.kind == "item")
                .map(|l| l.line_total_minor)
                .collect::<Vec<_>>(),
            vec![12000, 18000]
        );
        assert_eq!(
            v.deals
                .iter()
                .map(|d| (d.name.as_str(), d.discount_minor))
                .collect::<Vec<_>>(),
            vec![("Any 2 pastries for 250", 5000)]
        );
        // The top-level rows are the gross subtotal; less the deals, the
        // server's net one; with the tax, the total.
        assert_eq!(v.gross_subtotal_minor, row("combo") + row("item"));
        assert_eq!(v.gross_subtotal_minor, 95000);
        let deals: i64 = v.deals.iter().map(|d| d.discount_minor).sum();
        assert_eq!(v.gross_subtotal_minor - deals, v.subtotal_minor);
        assert_eq!(
            v.subtotal_minor - v.discount_minor + v.tax_minor,
            v.total_minor
        );

        // In Arabic, the frozen translations.
        let ar = order_detail_view(&deal_and_combo_order(), "ar");
        assert_eq!(ar.deals[0].name, "أي قطعتين معجنات بـ ٢٥٠");
        assert_eq!(ar.lines[1].addons[0].name, "حليب الشوفان");
        assert_eq!(ar.gross_subtotal_minor, 95000);
    }

    #[test]
    fn a_combo_is_refunded_whole_from_its_header() {
        let mut o = combo_order();
        // Paid as priced: no discount, no tax on top.
        o.subtotal = 44000;
        o.tax_amount = 0;
        o.total_amount = 44000;
        let none = OrderRefundsView {
            order_id: o.id.to_string(),
            order_status: "completed".into(),
            total_minor: 0,
            refunded_minor: 0,
            refunded_cash_minor: 0,
            refundable_remaining_minor: 0,
            still_held_minor: 0,
            refunds: vec![],
        };
        let lines = refundable_lines(&o, &none, "en");
        // C13: the header only (never a part), and the croissants.
        assert_eq!(
            lines
                .iter()
                .map(|l| (l.order_item_id.clone(), l.sold_qty, l.refundable_qty))
                .collect::<Vec<_>>(),
            vec![(uid(100).to_string(), 2, 2), (uid(104).to_string(), 2, 2)]
        );
        // One combo is its parts' money with add-ons, over the header's units.
        assert_eq!(lines[0].unit_share_minor, (17142 + 5716 + 9142 + 3000) / 2);
        // A line in a deal refunds at its net per-unit figure.
        assert_eq!(lines[1].unit_share_minor, 4500);

        // One combo already refunded (named by its header): one left.
        let mut done = none.clone();
        done.refunds = vec![RefundView {
            id: "r".into(),
            order_id: o.id.to_string(),
            amount_minor: 17500,
            method: "Cash".into(),
            is_cash: true,
            reason: "other".into(),
            note: None,
            issued_at: String::new(),
            issued_by_name: String::new(),
            lines: vec![RefundLineView {
                order_item_id: uid(100).to_string(),
                item_name: "Lunch deal".into(),
                qty: 1,
                amount_minor: 17500,
                restocked: false,
            }],
            queued: false,
            kind: "refund".into(),
            act_id: None,
            tip_minor: 0,
        }];
        let lines = refundable_lines(&o, &done, "en");
        assert_eq!(lines[0].refundable_qty, 1);
    }

    /// A croissant at 40.00 and a cookie at 25.00: an item gives back its part
    /// of what was paid, and all of them together the whole of it (less the
    /// service charge and the delivery fee).
    #[test]
    fn an_item_gives_back_its_part_of_what_was_paid() {
        let none = OrderRefundsView {
            order_id: String::new(),
            order_status: String::new(),
            total_minor: 0,
            refunded_minor: 0,
            refunded_cash_minor: 0,
            refundable_remaining_minor: 0,
            still_held_minor: 0,
            refunds: vec![],
        };
        let shares = |set: &dyn Fn(&mut models::OrderFull)| {
            let mut o = order_full(vec![item("Croissant", 1, 4000), item("Cookie", 1, 2500)]);
            o.subtotal = 6500;
            o.tax_amount = 0;
            o.total_amount = 6500;
            set(&mut o);
            refundable_lines(&o, &none, "en")
                .iter()
                .map(|l| l.unit_share_minor)
                .collect::<Vec<_>>()
        };
        assert_eq!(shares(&|_| {}), [4000, 2500], "paid as priced");
        assert_eq!(
            shares(&|o| {
                o.discount_amount = 2000;
                o.total_amount = 4500;
            }),
            [2769, 1730],
            "20.00 off"
        );
        assert_eq!(
            shares(&|o| {
                o.tax_amount = 910;
                o.total_amount = 7410;
            }),
            [4560, 2850],
            "14% on top"
        );
        assert_eq!(
            shares(&|o| {
                o.service_charge_amount = Some(650);
                o.tax_amount = 1001;
                o.total_amount = 8151;
            }),
            [4560, 2850],
            "10% service, taxed with the rest"
        );
        assert_eq!(
            shares(&|o| {
                o.service_charge_amount = Some(650);
                o.service_charge_taxable_applied = Some(Some(false));
                o.tax_amount = 910;
                o.total_amount = 8060;
            }),
            [4560, 2850],
            "10% service, not taxed"
        );
        assert_eq!(
            shares(&|o| {
                o.delivery_fee = 2000;
                o.total_amount = 8500;
            }),
            [4000, 2500],
            "a delivery fee"
        );
    }

    // ---- order_detail_view ---------------------------------------------

    #[test]
    fn order_detail_view_maps_top_level_and_money() {
        let o = order_full(vec![item("Latte", 2, 6000)]);
        let v = order_detail_view(&o, "en");
        assert_eq!(v.id, o.id.to_string());
        assert_eq!(v.order_number, Some(42));
        assert_eq!(v.status, "completed");
        assert_eq!(v.payment_label, "Cash");
        assert_eq!(v.subtotal_minor, 10000);
        assert_eq!(v.discount_minor, 0);
        assert_eq!(v.tax_minor, 1400);
        assert_eq!(v.total_minor, 11400);
        assert_eq!(v.created_at, ts().rfc3339_own());
        assert_eq!(v.lines.len(), 1);
        assert_eq!(v.lines[0].name, "Latte");
        assert_eq!(v.lines[0].qty, 2);
        assert_eq!(v.lines[0].line_total_minor, 6000);
    }

    #[test]
    fn order_detail_view_empty_size_label_becomes_none() {
        let mut it = item("Espresso", 1, 3000);
        it.size_label = Some(Some(String::new())); // blank → filtered out
        let o = order_full(vec![it]);
        let v = order_detail_view(&o, "en");
        assert_eq!(v.lines[0].size_label, None);
    }

    #[test]
    fn order_detail_view_keeps_nonempty_size_label() {
        let mut it = item("Espresso", 1, 3000);
        it.size_label = Some(Some("Large".into()));
        let o = order_full(vec![it]);
        let v = order_detail_view(&o, "en");
        assert_eq!(v.lines[0].size_label.as_deref(), Some("Large"));
    }

    /// Two lattes at 75.00 with oat milk at 15.00 each are 180.00 in History,
    /// on the reprint and in a refund (90.00 one), however the server keeps
    /// the oat milk; a reward covers its unit's oat milk too.
    #[test]
    fn a_drink_with_a_paid_extra_reads_back_at_what_it_cost() {
        let figures = |qty: i32, line_total: i64, covered: i64| {
            let mut it = item("Latte", qty, line_total);
            it.unit_price = 7500;
            it.addons = vec![addon("Oat milk", 1, 1500)];
            it.addons[0].line_total = 1500 * i64::from(qty);
            it.reward_covered = Some(covered);
            let mut o = order_full(vec![it]);
            // Paid as priced: no discount, no tax on top.
            o.subtotal = with_extras(&o.items[0]);
            o.tax_amount = 0;
            o.total_amount = o.subtotal;
            let none = OrderRefundsView {
                order_id: String::new(),
                order_status: String::new(),
                total_minor: 0,
                refunded_minor: 0,
                refunded_cash_minor: 0,
                refundable_remaining_minor: 0,
                still_held_minor: 0,
                refunds: vec![],
            };
            (
                order_detail_view(&o, "en").lines[0].line_total_minor,
                order_to_receipt(&o, "en").lines[0].line_total_minor,
                refundable_lines(&o, &none, "en")[0].unit_share_minor,
            )
        };
        assert_eq!(figures(2, 15000, 0), (18000, 18000, 9000), "till sale");
        assert_eq!(figures(2, 18000, 0), (18000, 18000, 9000), "online sale");
        assert_eq!(figures(2, 6000, 9000), (9000, 9000, 4500), "one a reward");
        assert_eq!(figures(1, 0, 9000), (0, 0, 0), "a reward");
    }

    #[test]
    fn order_detail_view_addon_qty_suffix() {
        let mut it = item("Latte", 1, 6000);
        it.addons = vec![addon("Oat milk", 2, 500), addon("Shot", 1, 700)];
        it.optionals = vec![optional("Extra hot", 0)];
        let o = order_full(vec![it]);
        let v = order_detail_view(&o, "en");
        // qty>1 gets the " ×N" suffix; qty==1 stays bare. Each carries what
        // it adds to the line.
        let named = |m: &[crate::checkout::ReceiptModifierView]| -> Vec<(String, i64)> {
            m.iter().map(|m| (m.name.clone(), m.price_minor)).collect()
        };
        assert_eq!(
            named(&v.lines[0].addons),
            vec![("Oat milk ×2".to_string(), 1000), ("Shot".to_string(), 700)]
        );
        assert_eq!(
            named(&v.lines[0].optionals),
            vec![("Extra hot".to_string(), 0)]
        );
    }

    #[test]
    fn order_detail_view_empty_order_has_no_lines() {
        let o = order_full(vec![]);
        let v = order_detail_view(&o, "en");
        assert!(v.lines.is_empty());
    }

    // ---- order_to_receipt ----------------------------------------------

    fn share(person: u8, name: Option<&str>) -> models::ServeShare {
        models::ServeShare {
            person: uid(person),
            name: Some(name.map(str::to_string)),
            ..Default::default()
        }
    }

    #[test]
    fn a_split_sales_reprint_names_everyone_who_served_it() {
        // The API lists the people largest share first, the lead at the head.
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.sold_by_name = Some(Some("Ahmed".into()));
        o.serve_shares = Some(Some(vec![
            share(50, Some("Ahmed")),
            share(51, Some("Sara")),
        ]));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.served_by_name.as_deref(), Some("Ahmed, Sara"));
        // In Arabic the names are joined with the Arabic comma.
        o.serve_shares = Some(Some(vec![share(50, Some("أحمد")), share(51, Some("سارة"))]));
        let r = order_to_receipt(&o, "ar");
        assert_eq!(r.served_by_name.as_deref(), Some("أحمد، سارة"));
        // One share, or people this server no longer names: the one person,
        // as on any sale.
        o.serve_shares = Some(Some(vec![share(50, Some("Ahmed"))]));
        assert_eq!(
            order_to_receipt(&o, "en").served_by_name.as_deref(),
            Some("Ahmed")
        );
        o.serve_shares = Some(Some(vec![share(50, Some("Ahmed")), share(51, None)]));
        assert_eq!(
            order_to_receipt(&o, "en").served_by_name.as_deref(),
            Some("Ahmed")
        );
        // Not split: exactly as before.
        o.serve_shares = None;
        assert_eq!(
            order_to_receipt(&o, "en").served_by_name.as_deref(),
            Some("Ahmed")
        );
        o.sold_by_name = None;
        assert_eq!(order_to_receipt(&o, "en").served_by_name, None);
    }

    #[test]
    fn a_split_sale_in_the_history_names_everyone_who_served_it() {
        let mut o = server_order(11400, "completed");
        o.sold_by_name = Some(Some("Ahmed".into()));
        assert_eq!(from_server(&o).sold_by_name.as_deref(), Some("Ahmed"));
        o.serve_shares = Some(Some(vec![
            share(50, Some("Ahmed")),
            share(51, Some("Sara")),
        ]));
        assert_eq!(from_server(&o).sold_by_name.as_deref(), Some("Ahmed, Sara"));
    }

    #[test]
    fn receipt_basic_fields_and_cash_flag() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_ref = Some(Some("DT-260614-0042".into()));
        o.amount_tendered = Some(Some(12000)); // cash → is_cash true, tendered carried
        o.change_given = Some(Some(600));
        o.tip_amount = Some(Some(300));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.local_order_id, o.id.to_string());
        assert_eq!(r.order_number, Some(42));
        assert_eq!(r.order_ref.as_deref(), Some("DT-260614-0042"));
        assert!(!r.is_voided);
        assert_eq!(r.payment_label, "Cash");
        assert_eq!(r.subtotal_minor, 10000);
        assert_eq!(r.tax_minor, 1400);
        assert_eq!(r.total_minor, 11400);
        assert_eq!(r.tip_minor, 300);
        assert_eq!(r.amount_tendered_minor, 12000);
        assert_eq!(r.change_minor, 600);
        assert!(r.is_cash);
        assert_eq!(r.customer_name.as_deref(), Some("Alice"));
        assert_eq!(r.teller_name.as_deref(), Some("Tara"));
        assert!(!r.queued_offline);
        assert_eq!(r.created_at, ts().rfc3339_own());
    }

    #[test]
    fn receipt_carries_the_orders_own_frozen_tax_rate() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.tax_rate_applied = Some(Some(0.125));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.tax_rate, 0.125, "a reprint must show THIS bill's rate");

        // An order from before the field existed: 0.0, not a guess.
        o.tax_rate_applied = None;
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.tax_rate, 0.0);
    }

    #[test]
    fn receipt_non_cash_when_no_tender() {
        let o = order_full(vec![item("Latte", 1, 6000)]);
        // amount_tendered None → not cash, tendered/change default to 0.
        let r = order_to_receipt(&o, "en");
        assert!(!r.is_cash);
        assert_eq!(r.amount_tendered_minor, 0);
        assert_eq!(r.change_minor, 0);
        assert_eq!(r.tip_minor, 0);
    }

    /// openapi-generator 7.28 keeps a `null` the server sent as `Some(None)`
    /// on these fields, where 7.25 read it as `None`: each still reads as
    /// absent (not cash, nothing waived, not a staff drink), parsed from the
    /// wire as the server writes it.
    #[test]
    fn a_null_the_server_sent_reads_as_absent() {
        let mut v = serde_json::to_value(order_full(vec![item("Latte", 1, 6000)])).unwrap();
        for k in [
            "amount_tendered",
            "change_given",
            "tip_amount",
            "service_charge_waived_by",
            "service_charge_waived_amount",
            "service_charge_waived_by_name",
            "customer_name",
        ] {
            v[k] = serde_json::Value::Null;
        }
        v["items"][0]["staff_drink_id"] = serde_json::Value::Null;
        v["items"][0]["size_label"] = serde_json::Value::Null;
        let o: models::OrderFull = serde_json::from_value(v).unwrap();
        assert_eq!(o.amount_tendered, Some(None), "7.28 keeps the null");
        let r = order_to_receipt(&o, "en");
        assert!(!r.is_cash);
        assert_eq!(
            (r.amount_tendered_minor, r.change_minor, r.tip_minor),
            (0, 0, 0)
        );
        assert_eq!(r.service_charge_waived_minor, 0);
        assert_eq!(r.service_charge_waived_by_name, None);
        assert_eq!(r.customer_name, None);
        assert_eq!(
            r.lines[0].staff_label, None,
            "a null staff drink is not a staff drink"
        );
        assert_eq!(r.lines[0].size_label, None);
    }

    #[test]
    fn receipt_is_cash_true_even_for_zero_tender() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.amount_tendered = Some(Some(0)); // present (Some) → cash, boundary at 0
        let r = order_to_receipt(&o, "en");
        assert!(r.is_cash);
        assert_eq!(r.amount_tendered_minor, 0);
    }

    #[test]
    fn receipt_voided_status_sets_flag() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.status = "voided".into();
        let r = order_to_receipt(&o, "en");
        assert!(r.is_voided);
    }

    #[test]
    fn receipt_blank_order_ref_and_customer_filtered() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_ref = Some(Some(String::new()));
        o.customer_name = Some(Some(String::new()));
        o.teller_name = String::new();
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.order_ref, None);
        assert_eq!(r.customer_name, None);
        assert_eq!(r.teller_name, None);
    }

    #[test]
    fn receipt_line_modifiers_with_qty_suffix() {
        let mut it = item("Latte", 1, 6000);
        it.addons = vec![addon("Oat milk", 2, 500), addon("Caramel", 1, 400)];
        it.optionals = vec![optional("No sugar", 0), optional("Extra shot", 700)];
        it.size_label = Some(Some("Large".into()));
        let o = order_full(vec![it]);
        let r = order_to_receipt(&o, "en");
        let line = &r.lines[0];
        assert_eq!(line.size_label.as_deref(), Some("Large"));
        assert_eq!(line.addons[0].name, "Oat milk ×2");
        assert_eq!(line.addons[0].price_minor, 1000); // what it adds: unit 500 × 2
        assert_eq!(line.addons[1].name, "Caramel");
        assert_eq!(line.optionals[0].name, "No sugar");
        assert_eq!(line.optionals[1].price_minor, 700);
    }

    /// A covered line on a reprint says what covered it: the birthday gift
    /// (`reward_source`, api v1.24.0+), a track's reward by the track's name,
    /// or a plain reward; an older server sends no source and reads as today.
    #[test]
    fn a_reprint_names_the_gift_and_the_track() {
        let mut gift = item("Cake", 1, 0);
        gift.is_reward = Some(true);
        gift.reward_units = Some(1);
        gift.reward_source = Some(Some("gift".into()));
        let mut track = item("Sandwich", 2, 0);
        track.is_reward = Some(true);
        track.reward_units = Some(2);
        track.reward_track = Some(Some(2));
        track.reward_source = Some(Some("reward".into()));
        let mut old = item("Latte", 1, 0);
        old.is_reward = Some(true);
        old.reward_units = Some(1);
        let o = order_full(vec![gift, track, old, item("Tea", 1, 2000)]);
        let names = [(2, "Sandwiches".to_string())];
        let labels: Vec<_> = order_to_receipt_with(&o, "en", &names)
            .lines
            .into_iter()
            .map(|l| l.reward_label)
            .collect();
        assert_eq!(
            labels,
            [
                Some("Birthday gift".into()),
                Some("Reward ×2 · Sandwiches".into()),
                Some("Reward".into()),
                None
            ]
        );
        let ar = order_to_receipt_with(&o, "ar", &names);
        assert_eq!(ar.lines[0].reward_label.as_deref(), Some("هدية عيد الميلاد"));
        // No track names known (one-track card, older feed): a plain reward.
        assert_eq!(
            order_to_receipt(&o, "en").lines[1].reward_label.as_deref(),
            Some("Reward ×2")
        );
    }

    #[test]
    fn receipt_non_delivery_has_no_delivery_block() {
        let o = order_full(vec![item("Latte", 1, 6000)]); // order_type dine_in
        let r = order_to_receipt(&o, "en");
        assert!(!r.is_delivery);
        assert_eq!(r.delivery_channel, None);
        assert_eq!(r.delivery_address, None);
        assert_eq!(r.customer_phone, None);
        assert_eq!(r.delivery_fee_minor, 0);
    }

    #[test]
    fn receipt_delivery_block_composed() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_type = "delivery".into();
        o.delivery_channel = Some(Some("outside".into()));
        o.delivery_fee = 1500;
        let mut d = delivery_info();
        d.place_name = Some(Some("Tower A".into()));
        d.address_line = Some(Some("12 Main St".into()));
        d.unit_number = Some(Some("4B".into()));
        d.floor = Some(Some("3".into()));
        d.landmark = Some(Some("Near park".into()));
        d.zone_name = Some(Some("Zone 5".into()));
        d.delivery_ref = Some(Some("D-DT-0042".into()));
        d.payment_method_hint = Some(Some("cash".into()));
        d.delivery_notes = Some(Some("Ring bell".into()));
        o.delivery = Some(Some(Box::new(d)));
        let r = order_to_receipt(&o, "en");
        assert!(r.is_delivery);
        assert_eq!(r.delivery_channel.as_deref(), Some("outside"));
        assert_eq!(r.delivery_fee_minor, 1500);
        assert_eq!(r.customer_phone.as_deref(), Some("01000000000"));
        assert_eq!(
            r.delivery_address.as_deref(),
            Some("Tower A, 12 Main St, Unit 4B, Floor 3, Near park")
        );
        assert_eq!(r.delivery_zone.as_deref(), Some("Zone 5"));
        assert_eq!(r.delivery_ref.as_deref(), Some("D-DT-0042"));
        assert_eq!(r.payment_hint.as_deref(), Some("cash"));
        assert_eq!(r.delivery_notes.as_deref(), Some("Ring bell"));
    }

    /// A reprint carries the order's note and each line's own note, blanks
    /// dropped, as the till printed them.
    #[test]
    fn receipt_carries_the_order_note_and_each_lines_note() {
        let mut latte = item("Latte", 1, 6000);
        latte.notes = Some(Some(" no onions ".into()));
        let mut cake = item("Cake", 1, 4000);
        cake.notes = Some(Some("   ".into()));
        let mut o = order_full(vec![latte, cake]);
        o.notes = Some(Some("birthday".into()));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.note.as_deref(), Some("birthday"));
        assert_eq!(r.lines[0].note.as_deref(), Some("no onions"));
        assert_eq!(r.lines[1].note, None);
    }

    #[test]
    fn receipt_delivery_channel_blank_filtered() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_type = "delivery".into();
        o.delivery_channel = Some(Some(String::new())); // blank → None even when delivery
        o.delivery = Some(Some(Box::new(delivery_info())));
        let r = order_to_receipt(&o, "en");
        assert!(r.is_delivery);
        assert_eq!(r.delivery_channel, None);
    }

    #[test]
    fn receipt_delivery_address_arabic_prefixes() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_type = "delivery".into();
        let mut d = delivery_info();
        d.unit_number = Some(Some("4B".into()));
        d.floor = Some(Some("3".into()));
        o.delivery = Some(Some(Box::new(d)));
        let r = order_to_receipt(&o, "ar");
        // A flat's Latin letter keeps its place beside its number.
        assert_eq!(
            r.delivery_address.as_deref(),
            Some("وحدة \u{2068}4B\u{2069}, طابق 3")
        );
    }

    #[test]
    fn receipt_delivery_address_none_when_all_blank() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_type = "delivery".into();
        let mut d = delivery_info();
        // explicit blanks / whitespace are skipped
        d.place_name = Some(Some("   ".into()));
        d.address_line = Some(Some(String::new()));
        d.unit_number = Some(Some(" ".into()));
        o.delivery = Some(Some(Box::new(d)));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.delivery_address, None);
    }

    #[test]
    fn receipt_delivery_address_skips_missing_middle_parts() {
        let mut o = order_full(vec![item("Latte", 1, 6000)]);
        o.order_type = "delivery".into();
        let mut d = delivery_info();
        d.place_name = Some(Some("Tower A".into()));
        // no address_line, no unit
        d.floor = Some(Some("2".into()));
        o.delivery = Some(Some(Box::new(d)));
        let r = order_to_receipt(&o, "en");
        assert_eq!(r.delivery_address.as_deref(), Some("Tower A, Floor 2"));
    }

    // ---- from_server ----------------------------------------------------

    #[test]
    fn from_server_projects_synced_order() {
        let o = server_order(11400, "completed");
        let v = from_server(&o);
        assert_eq!(v.id, o.id.to_string());
        assert_eq!(v.order_number, Some(7));
        assert_eq!(v.total_minor, 11400);
        assert_eq!(v.tax_minor, o.tax_amount);
        assert_eq!(v.subtotal_minor, o.subtotal);
        assert_eq!(v.payment_label, "Card");
        assert_eq!(v.status, "completed");
        assert_eq!(v.created_at, ts().rfc3339_own());
        assert!(!v.queued);
    }

    // ---- till_stats edge cases ----------------------------------------

    #[test]
    fn shift_stats_all_voided_is_zero() {
        let orders = vec![summary(5000, "voided"), summary(3000, "voided")];
        assert_eq!(
            till_stats(&orders),
            TillStatsView {
                sales_minor: 0,
                order_count: 0
            }
        );
    }

    #[test]
    fn shift_stats_single_completed() {
        let s = till_stats(&[summary(4200, "completed")]);
        assert_eq!(s.order_count, 1);
        assert_eq!(s.sales_minor, 4200);
    }

    // ---- queued additional coverage ------------------------------------

    // Property-based: till_stats must equal an independent re-statement (sum the
    // totals neither voided nor refunded, count those orders) for ANY mix — pins the sum
    // and the void-exclusion predicate so arithmetic/predicate mutants die.
    mod stats_proptests {
        use super::*;
        use proptest::prelude::*;

        proptest! {
            #[test]
            fn shift_stats_matches_reference(
                cases in prop::collection::vec((0i64..1_000_000, 0u8..5), 0..50)
            ) {
                let status = |k: u8| match k {
                    0 => "completed", 1 => "queued", 2 => "voided", 3 => "refunded", _ => "failed",
                };
                let views: Vec<OrderSummaryView> =
                    cases.iter().map(|(t, k)| summary(*t, status(*k))).collect();
                let got = till_stats(&views);

                let (mut exp_sales, mut exp_count) = (0i64, 0i64);
                for (t, k) in &cases {
                    if !["voided", "refunded"].contains(&status(*k)) {
                        exp_count += 1;
                        exp_sales += *t;
                    }
                }
                prop_assert_eq!(got.order_count, exp_count);
                prop_assert_eq!(got.sales_minor, exp_sales);
                prop_assert!(got.order_count <= cases.len() as i64);
            }
        }
    }
}
