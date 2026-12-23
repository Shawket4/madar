//! Thermal-receipt rendering (ESC/POS) — all of it in the core so both hosts
//! print byte-identical receipts.
//!
//! The work splits in two so it stays testable without hardware:
//!   1. `layout` — a `ReceiptView` + context → a vector of `Line`s (text +
//!      alignment + weight + size). Pure, human-readable, golden-tested.
//!   2. `encode` — `Line`s → ESC/POS bytes (init, justify, emphasize, size,
//!      feed, cut). The byte protocol; golden-tested against a known fixture.
//!
//! `escpos` is just `encode(layout(..))`. The actual TCP send to a network
//! printer lives in `lib.rs` (async) — unverifiable here without a printer, so
//! the contract this module pins down is the bytes, not the delivery.

use crate::checkout::{ReceiptModifierView, ReceiptView};
use crate::till::TillReportView;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Align {
    Left,
    Center,
    Right,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Size {
    Normal,
    Double,
}

/// Which thermal-printer command dialect to emit. Epson (ESC/POS) and Star
/// (Star Line Mode) are NOT byte-compatible — different alignment, character
/// size, cut and drawer-kick commands. The host picks this in Settings.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PrinterBrand {
    Epson,
    Star,
}

/// One printed line: visible text plus how to render it.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Line {
    pub text: String,
    pub align: Align,
    pub bold: bool,
    pub size: Size,
}

impl Line {
    fn plain(text: impl Into<String>) -> Self {
        Line {
            text: text.into(),
            align: Align::Left,
            bold: false,
            size: Size::Normal,
        }
    }
    fn centered(text: impl Into<String>) -> Self {
        Line {
            text: text.into(),
            align: Align::Center,
            bold: false,
            size: Size::Normal,
        }
    }
}

/// Localized strings + presentation knobs for one receipt. The FFI fills
/// `labels` from the i18n table so this module stays string-literal-free.
pub struct EscPosCtx {
    pub store_name: String,
    pub currency: String,
    /// Receipt width in monospace columns (58mm ≈ 32, 80mm ≈ 48).
    pub width: u32,
    pub labels: ReceiptLabels,
}

/// The localized labels the layout needs — resolved once by the caller. Mirrors
/// every label printed by Flutter's `printer_service.dart` receipt.
pub struct ReceiptLabels {
    pub order: String,
    pub reference: String,
    pub voided: String,
    pub delivery: String,
    pub channel_in_mall: String,
    pub channel_outside: String,
    pub customer: String,
    pub phone: String,
    pub address: String,
    pub zone: String,
    pub delivery_ref: String,
    pub payment_hint: String,
    pub notes: String,
    pub subtotal: String,
    pub discount: String,
    pub service_charge: String,
    pub tax: String,
    /// The tax line's label when prices include it — it is inside the total,
    /// so the lines still add up.
    pub vat_included: String,
    pub prices_include_vat: String,
    pub service_waived: String,
    pub delivery_fee: String,
    pub total: String,
    pub tip: String,
    pub cash: String,
    pub change: String,
    pub payment: String,
    pub teller: String,
    pub served_by: String,
    pub queued: String,
    /// Pickup / Dine in, printed on every receipt.
    pub pickup: String,
    pub dine_in: String,
    pub thank_you: String,
    /// The "Powered by" over the madar wordmark in the stub at the foot;
    /// `None` when the device turned the stub off (Settings › Printer).
    pub powered_by: Option<String>,
    /// Under the stub, the tagline, QR and web address (Settings › Printer's
    /// sub-toggle); printed only with the stub.
    pub get_madar: bool,
    /// "Track your order", over the order flow's tracking QR.
    pub track_caption: String,
    /// The address the tracking QR holds; `None` prints none (the branch's
    /// order flow or its receipt QR is off, or this sale is not in the flow).
    pub track_url: Option<String>,
    /// The language the labels are in — the date's AM/PM follows it.
    pub locale: String,
    /// The zone every printed time is shown in (the branch's effective zone).
    pub tz: madar_time::Tz,
}

/// The printed word for an order's service mode: `dine_in` is Dine in,
/// `takeaway` is Pickup; anything else (absent, a mode a newer server
/// invented) prints nothing rather than a guess.
pub fn service_word<'a>(mode: Option<&str>, pickup: &'a str, dine_in: &'a str) -> Option<&'a str> {
    match mode {
        Some("dine_in") => Some(dine_in),
        Some("takeaway") => Some(pickup),
        _ => None,
    }
}

/// Render a receipt to ESC/POS bytes ready to stream to a printer.
pub fn escpos(receipt: &ReceiptView, ctx: &EscPosCtx, brand: PrinterBrand) -> Vec<u8> {
    encode_for(brand, &layout(receipt, ctx))
}

/// Build the visible line list — pure, no bytes. Golden-tested. Reproduces the
/// Flutter `printer_service.dart` receipt structure top-to-bottom: header +
/// delivery flag, order meta, delivery block, item lines with their full
/// modifier breakdown, totals, payment/teller footer, thank-you.
pub fn layout(receipt: &ReceiptView, ctx: &EscPosCtx) -> Vec<Line> {
    let w = ctx.width.max(16) as usize;
    let cur = &ctx.currency;
    let lab = &ctx.labels;
    let mut out: Vec<Line> = Vec::new();
    let bold_left = |text: String| Line {
        text,
        align: Align::Left,
        bold: true,
        size: Size::Normal,
    };
    let bold_center = |text: String| Line {
        text,
        align: Align::Center,
        bold: true,
        size: Size::Normal,
    };

    // ── header ──────────────────────────────────────────────────────────────
    // Branch name as the brand (big + bold), then a delivery flag for delivery.
    out.push(Line {
        text: ctx.store_name.clone(),
        align: Align::Center,
        bold: true,
        size: Size::Double,
    });
    if receipt.is_delivery {
        let chan = match receipt.delivery_channel.as_deref() {
            Some("in_mall") => Some(lab.channel_in_mall.as_str()),
            Some("outside") => Some(lab.channel_outside.as_str()),
            _ => None,
        };
        let flag = match chan {
            Some(c) => format!("*** {} — {} ***", lab.delivery, c),
            None => format!("*** {} ***", lab.delivery),
        };
        out.push(bold_center(flag));
    }
    out.push(Line::plain(divider(w)));

    // ── order meta ──────────────────────────────────────────────────────────
    if receipt.is_voided {
        out.push(bold_center(format!("*** {} ***", lab.voided)));
    }
    let dt = crate::timefmt::format_in(
        lab.tz,
        &receipt.created_at,
        crate::timefmt::TimeStyle::Receipt,
        &lab.locale,
    );
    let id_label = match receipt.order_number {
        _ if !receipt.display_number.is_empty() => {
            format!("{} #{}", lab.order, receipt.display_number)
        }
        Some(n) => format!("{} #{}", lab.order, n),
        None => format!("{} {}", lab.order, short_id(&receipt.local_order_id)),
    };
    out.push(bold_left(row(&id_label, &dt, w)));
    if let Some(r) = &receipt.order_ref {
        out.push(bold_left(row(&format!("{} {}", lab.reference, r), &dt, w)));
    }
    // Pickup / Dine in, on every plan. A delivery says so in its own flag.
    if !receipt.is_delivery {
        if let Some(word) = service_word(receipt.service_mode.as_deref(), &lab.pickup, &lab.dine_in)
        {
            out.push(bold_left(word.to_string()));
        }
    }
    out.push(Line::plain(divider(w)));

    // ── delivery block ──────────────────────────────────────────────────────
    if receipt.is_delivery {
        if let Some(v) = &receipt.customer_name {
            out.push(Line::plain(row(&lab.customer, v, w)));
        }
        if let Some(v) = &receipt.customer_phone {
            out.push(Line::plain(row(&lab.phone, v, w)));
        }
        if let Some(v) = &receipt.delivery_address {
            out.push(Line::plain(format!("{} {}", lab.address, v)));
        }
        if let Some(v) = &receipt.delivery_zone {
            out.push(Line::plain(row(&lab.zone, v, w)));
        }
        if let Some(v) = &receipt.delivery_ref {
            out.push(Line::plain(row(&lab.delivery_ref, v, w)));
        }
        if let Some(v) = &receipt.payment_hint {
            out.push(Line::plain(row(&lab.payment_hint, v, w)));
        }
        if let Some(v) = &receipt.delivery_notes {
            out.push(Line::plain(format!("{} {}", lab.notes, v)));
        }
        out.push(Line::plain(divider(w)));
    }

    // ── items ───────────────────────────────────────────────────────────────
    for l in &receipt.lines {
        // A combo (C12): `n × <name> …… n×P`, then each item indented with
        // its size, `+surcharge` when it cost more, and its add-ons under it.
        if l.kind == crate::menu::KIND_COMBO {
            out.push(bold_left(row(
                &format!("{}x {}", l.qty, l.name),
                &money(l.unit_price_minor * l.qty, cur),
                w,
            )));
            for p in &l.parts {
                let name = match crate::cart::real_size(p.size_label.clone()) {
                    Some(s) => format!("{} ({})", p.name, s),
                    None => p.name.clone(),
                };
                let left = format!("  {}x {}", p.qty, name);
                if p.surcharge_minor > 0 {
                    out.push(Line::plain(row(
                        &left,
                        &format!("+{}", money(p.surcharge_minor, cur)),
                        w,
                    )));
                } else {
                    out.push(Line::plain(left));
                }
                for m in p.addons.iter().chain(p.optionals.iter()) {
                    push_modifier(&mut out, "    + ", m, cur, w);
                }
                if let Some(n) = &p.note {
                    out.push(Line::plain(format!("    {} {n}", lab.notes)));
                }
            }
            if let Some(n) = &l.note {
                out.push(Line::plain(format!("  {} {n}", lab.notes)));
            }
            continue;
        }
        let name = match crate::cart::real_size(l.size_label.clone()) {
            Some(s) => format!("{} ({})", l.name, s),
            None => l.name.clone(),
        };
        out.push(bold_left(row(
            &format!("{}x {}", l.qty, name),
            &money(l.line_total_minor, cur),
            w,
        )));
        if let Some(reward) = &l.reward_label {
            out.push(Line::plain(format!("  * {reward}")));
        }
        // A staff drink: the line above is its NORMAL price; the pool's comp
        // is a line discount under it (already off the subtotal below).
        if let Some(staff) = &l.staff_label {
            out.push(Line::plain(row(
                &format!("  * {staff}"),
                &format!("-{}", money(l.staff_comp_minor, cur)),
                w,
            )));
        }
        for m in &l.addons {
            push_modifier(&mut out, "  + ", m, cur, w);
        }
        for m in &l.optionals {
            push_modifier(&mut out, "  + ", m, cur, w);
        }
        if let Some(n) = &l.note {
            out.push(Line::plain(format!("  {} {n}", lab.notes)));
        }
    }
    // The order's note, once, under everything it applies to.
    if let Some(n) = &receipt.note {
        out.push(Line::plain(format!("{} {n}", lab.notes)));
    }
    out.push(Line::plain(divider(w)));

    // ── totals ──────────────────────────────────────────────────────────────
    // With deals, the subtotal row is the lines at their normal prices and
    // each deal prints under it as its own discount (C8).
    if receipt.discount_minor > 0 || receipt.delivery_fee_minor > 0 || !receipt.deals.is_empty() {
        out.push(Line::plain(row(
            &lab.subtotal,
            &money(receipt.gross_subtotal_minor(), cur),
            w,
        )));
    }
    for d in &receipt.deals {
        out.push(Line::plain(row(&d.name, &money(-d.discount_minor, cur), w)));
    }
    if receipt.discount_minor > 0 {
        out.push(Line::plain(row(
            &lab.discount,
            &money(-receipt.discount_minor, cur),
            w,
        )));
    }
    // Before the tax: a service charge is part of what is being taxed (where
    // the policy says so), and a bill reads in the order the money is added.
    if receipt.service_charge_minor > 0 {
        out.push(Line::plain(row(
            &lab.service_charge,
            &money(receipt.service_charge_minor, cur),
            w,
        )));
    }
    // The tax line is printed whenever the bill carries tax — in BOTH modes:
    // an inclusive shop's receipt states the VAT inside its prices — and says
    // "included" when it is, so the lines add up either way: exclusive,
    // subtotal − discount + service + tax is the total; inclusive, the tax is
    // already inside subtotal − discount + service. A tax-free bill has none.
    if receipt.tax_minor > 0 {
        out.push(Line::plain(row(
            if receipt.tax_inclusive {
                &lab.vat_included
            } else {
                &lab.tax
            },
            &money(receipt.tax_minor, cur),
            w,
        )));
    }
    if receipt.delivery_fee_minor > 0 {
        out.push(Line::plain(row(
            &lab.delivery_fee,
            &money(receipt.delivery_fee_minor, cur),
            w,
        )));
    }
    out.push(bold_left(row(
        &lab.total,
        &money(receipt.total_minor, cur),
        w,
    )));
    if receipt.tax_inclusive {
        out.push(Line::plain(lab.prices_include_vat.clone()));
    }
    if receipt.service_charge_waived_minor > 0 {
        out.push(Line::plain(row(
            &lab.service_waived,
            &money(-receipt.service_charge_waived_minor, cur),
            w,
        )));
        // Who removed it, on its own line so a long name is never cut.
        if let Some(name) = receipt.service_charge_waived_by_name.as_deref() {
            out.push(Line::plain(format!("  {name}")));
        }
    }
    out.push(Line::plain(divider(w)));

    // ── footer ──────────────────────────────────────────────────────────────
    out.push(Line::plain(row(&lab.payment, &receipt.payment_label, w)));
    // A split lists what each method paid, indented under the payment line.
    for leg in &receipt.payments {
        out.push(Line::plain(row(
            &format!("  {}", leg.label),
            &money(leg.amount_minor, cur),
            w,
        )));
    }
    if !receipt.is_delivery {
        if let Some(v) = &receipt.customer_name {
            out.push(Line::plain(row(&lab.customer, v, w)));
        }
    }
    // The person picked as serving, IN PLACE OF the signed-in teller: one
    // person on the paper. Nobody picked: the teller row, as before.
    match receipt
        .served_by_name
        .as_deref()
        .filter(|n| !n.trim().is_empty())
    {
        Some(by) => out.push(Line::plain(row(&lab.served_by, by, w))),
        None => {
            if let Some(v) = &receipt.teller_name {
                out.push(Line::plain(row(&lab.teller, v, w)));
            }
        }
    }
    if receipt.queued_offline {
        out.push(Line::centered(lab.queued.clone()));
    }
    out.push(Line::centered(lab.thank_you.clone()));
    out
}

/// Push one modifier (addon/optional) line: `{prefix}{name}` with the charge
/// right-aligned when it's priced, else just the name.
fn push_modifier(out: &mut Vec<Line>, prefix: &str, m: &ReceiptModifierView, cur: &str, w: usize) {
    let left = format!("{}{}", prefix, m.name);
    if m.price_minor > 0 {
        out.push(Line::plain(row(
            &left,
            &format!("+{}", money(m.price_minor, cur)),
            w,
        )));
    } else {
        out.push(Line::plain(left));
    }
}

// ── shift report (Z-report) ──────────────────────────────────────────────────

/// Localized labels for the Z-report — resolved once by the FFI caller. Covers
/// the full detailed layout (shift header, payments, drawer ops, reconciliation)
/// matching the Flutter Z-report. (`cash_moves`/`by_method` are retained for the
/// legacy text `layout_till_report`, now unused by the FFI.)
pub struct TillReportLabels {
    pub title: String,
    pub business_date: String,
    pub printed_at: String,
    pub teller: String,
    pub opened: String,
    pub closed: String,
    pub interim: String,
    pub payments: String,
    pub orders: String,
    pub total_collected: String,
    pub drawer_ops: String,
    pub cash_in: String,
    pub cash_out: String,
    pub cash_recon: String,
    pub opening: String,
    pub opening_mismatch: String,
    pub opening_reason: String,
    pub expected: String,
    pub actual: String,
    pub not_closed: String,
    pub difference: String,
    pub short_by: String,
    pub over_by: String,
    pub voided: String,
    pub refunds: String,
    pub refunds_cash: String,
    pub cash_in_refunded: String,
    pub total_tax: String,
    pub total_service: String,
    pub service_waived: String,
    pub transactions: String,
    pub end_of_report: String,
    pub cash_moves: String,
    pub by_method: String,
    /// The language the labels are in — dates' AM/PM follow it.
    pub locale: String,
    /// The zone every printed time is shown in (the branch's effective zone).
    pub tz: madar_time::Tz,
}

/// Render the shift report (Z-report) to ESC/POS bytes.
pub fn escpos_till_report(
    report: &TillReportView,
    store: &str,
    currency: &str,
    width: u32,
    labels: &TillReportLabels,
    brand: PrinterBrand,
) -> Vec<u8> {
    encode_for(
        brand,
        &layout_till_report(report, store, currency, width, labels),
    )
}

/// Build the Z-report's visible lines — pure, no bytes. Golden-tested.
pub fn layout_till_report(
    report: &TillReportView,
    store: &str,
    currency: &str,
    width: u32,
    labels: &TillReportLabels,
) -> Vec<Line> {
    let w = (width.max(16)) as usize;
    let cur = currency;
    let mut out: Vec<Line> = vec![
        Line {
            text: store.to_string(),
            align: Align::Center,
            bold: true,
            size: Size::Double,
        },
        Line::centered(labels.title.clone()),
        Line::plain(divider(w)),
    ];

    // Drawer reconciliation — opening, sales, then pay-in / pay-out separately.
    out.push(Line::plain(row(
        &labels.opening,
        &money(report.opening_cash_minor, cur),
        w,
    )));
    out.push(Line::plain(row(
        &labels.payments,
        &money(report.net_payments_minor, cur),
        w,
    )));
    if report.cash_in_minor > 0 {
        out.push(Line::plain(row(
            &labels.cash_in,
            &money(report.cash_in_minor, cur),
            w,
        )));
    }
    if report.cash_out_minor > 0 {
        out.push(Line::plain(row(
            &labels.cash_out,
            &money(-report.cash_out_minor, cur),
            w,
        )));
    }
    out.push(Line {
        text: row(&labels.expected, &money(report.expected_cash_minor, cur), w),
        align: Align::Left,
        bold: true,
        size: Size::Normal,
    });

    // Itemised cash movements (each pay-in/out with its note).
    if !report.cash_movements.is_empty() {
        out.push(Line::plain(divider(w)));
        out.push(Line::plain(labels.cash_moves.clone()));
        for m in &report.cash_movements {
            let label = crate::pay_out::cash_line_label(
                &labels.locale,
                m.payout_type.as_deref(),
                m.payout_item_name.as_deref(),
                &m.note,
                &m.moved_by_name,
            );
            out.push(Line::plain(row(
                &format!("  {label}"),
                &money(m.amount_minor, cur),
                w,
            )));
        }
    }
    out.push(Line::plain(divider(w)));

    // Payment breakdown — "method (n orders)" left, total right.
    out.push(Line::plain(labels.by_method.clone()));
    for pl in &report.payment_lines {
        let left = format!("{} ({})", pl.method, pl.order_count);
        out.push(Line::plain(row(&left, &money(pl.total_minor, cur), w)));
    }
    if report.voided_amount_minor > 0 {
        out.push(Line::plain(divider(w)));
        out.push(Line::plain(row(
            &labels.voided,
            &money(report.voided_amount_minor, cur),
            w,
        )));
    }
    // Money given back from this drawer, on the paper as on the screen. A
    // Z-report the teller signs must name the returns; a drawer that is light
    // by the day's refunds and says nothing about them reads as a shortage.
    if report.refunds_issued_minor > 0 {
        out.push(Line::plain(divider(w)));
        out.push(Line::plain(row(
            &format!("{} ({})", labels.refunds, report.refunds_issued_count),
            &money(-report.refunds_issued_minor, cur),
            w,
        )));
        if report.refunds_issued_cash_minor != report.refunds_issued_minor {
            out.push(Line::plain(row(
                &labels.refunds_cash,
                &money(-report.refunds_issued_cash_minor, cur),
                w,
            )));
        }
    }
    if report.cash_in_refunded_sales_minor > 0 {
        out.push(Line::plain(row(
            &labels.cash_in_refunded,
            &money(report.cash_in_refunded_sales_minor, cur),
            w,
        )));
    }
    // Tax and service charge on the till's sales, net of what their refunds
    // took back; and the service charges someone waived.
    if report.total_tax_minor != 0
        || report.total_service_charge_minor != 0
        || report.service_charge_waived_count > 0
    {
        out.push(Line::plain(divider(w)));
        out.push(Line::plain(row(
            &labels.total_tax,
            &money(report.total_tax_minor, cur),
            w,
        )));
        if report.total_service_charge_minor != 0 {
            out.push(Line::plain(row(
                &labels.total_service,
                &money(report.total_service_charge_minor, cur),
                w,
            )));
        }
        if report.service_charge_waived_count > 0 {
            out.push(Line::plain(row(
                &format!(
                    "{} ({})",
                    labels.service_waived, report.service_charge_waived_count
                ),
                &money(report.service_charge_waived_minor, cur),
                w,
            )));
        }
    }
    out
}

// ── ESC/POS byte protocol ────────────────────────────────────────────────────
const ESC: u8 = 0x1B;
const GS: u8 = 0x1D;
const LF: u8 = 0x0A;

/// ESC/POS cash-drawer kick: `ESC p m t1 t2` pulses connector pin 2 (the
/// standard drawer line). Sent right after a CASH sale prints so the till pops.
/// Star and Epson both honour this; m=0 = pin 2, t1/t2 = on/off pulse widths.
pub fn drawer_kick_bytes() -> Vec<u8> {
    vec![ESC, b'p', 0x00, 0x19, 0xFA]
}

/// Encode visible lines to ESC/POS: init, then per-line justify/emphasize/size,
/// then feed + a partial cut. Deterministic — golden-tested.
pub fn encode(lines: &[Line]) -> Vec<u8> {
    let mut b: Vec<u8> = Vec::new();
    b.extend_from_slice(&[ESC, b'@']); // ESC @  — initialize
    for line in lines {
        let a = match line.align {
            Align::Left => 0,
            Align::Center => 1,
            Align::Right => 2,
        };
        b.extend_from_slice(&[ESC, b'a', a]); // ESC a n — justification
        b.extend_from_slice(&[ESC, b'E', line.bold as u8]); // ESC E n — emphasize
        let sz = match line.size {
            Size::Normal => 0x00,
            Size::Double => 0x11, // double width | double height
        };
        b.extend_from_slice(&[GS, b'!', sz]); // GS ! n — character size
        b.extend_from_slice(line.text.as_bytes());
        b.push(LF);
    }
    // Reset to a sane state, feed, partial cut.
    b.extend_from_slice(&[ESC, b'a', 0]);
    b.extend_from_slice(&[ESC, b'E', 0]);
    b.extend_from_slice(&[GS, b'!', 0]);
    b.extend_from_slice(&[LF, LF, LF]);
    b.extend_from_slice(&[GS, b'V', 66, 0]); // GS V 66 n — partial cut, feed n
    b
}

/// Dispatch to the right printer dialect.
pub fn encode_for(brand: PrinterBrand, lines: &[Line]) -> Vec<u8> {
    match brand {
        PrinterBrand::Epson => encode(lines),
        PrinterBrand::Star => encode_star(lines),
    }
}

/// Cash-drawer kick for the chosen dialect.
pub fn drawer_kick_for(brand: PrinterBrand) -> Vec<u8> {
    match brand {
        PrinterBrand::Epson => drawer_kick_bytes(),
        PrinterBrand::Star => drawer_kick_star(),
    }
}

/// Encode visible lines to **Star Line Mode** — Star's command set is NOT
/// ESC/POS: alignment is `ESC GS a n` (not `ESC a`), character size is
/// `ESC i h w` (not `GS !`), bold is `ESC E`/`ESC F` (a separate cancel code,
/// not `ESC E n`), and the cut is `ESC d 3` (not `GS V`). `ESC @` init is shared.
/// Deterministic — golden-tested. (Per Star's "Star Line Mode Command
/// Specifications"; values match the StarPRNT / node-thermal-printer STAR set.)
pub fn encode_star(lines: &[Line]) -> Vec<u8> {
    let mut b: Vec<u8> = Vec::new();
    b.extend_from_slice(&[ESC, b'@']); // ESC @ — initialize
    for line in lines {
        let a = match line.align {
            Align::Left => 0,
            Align::Center => 1,
            Align::Right => 2,
        };
        b.extend_from_slice(&[ESC, GS, b'a', a]); // ESC GS a n — Star justification
                                                  // Star uses two codes: ESC E enables emphasis, ESC F cancels it.
        b.extend_from_slice(&[ESC, if line.bold { b'E' } else { b'F' }]);
        let (h, w) = match line.size {
            Size::Normal => (0u8, 0u8),
            Size::Double => (1u8, 1u8),
        };
        b.extend_from_slice(&[ESC, b'i', h, w]); // ESC i h w — Star character expansion
        b.extend_from_slice(line.text.as_bytes());
        b.push(LF);
    }
    // Reset to a sane state, feed, partial cut.
    b.extend_from_slice(&[ESC, GS, b'a', 0]);
    b.extend_from_slice(&[ESC, b'F']);
    b.extend_from_slice(&[ESC, b'i', 0, 0]);
    b.extend_from_slice(&[LF, LF, LF]);
    b.extend_from_slice(&[ESC, b'd', 3]); // ESC d 3 — Star partial cut
    b
}

/// Star cash-drawer kick: a bare `BEL` (0x07) is the "external device 1 drive"
/// instruction that actually fires the drawer (per STAR Graphic Mode; `ESC BEL
/// n1 n2` only *sets* the pulse width and never drives). This matches the Flutter
/// app's confirmed-working kick (`socket.add([0x07])`) on the TSP143III.
pub fn drawer_kick_star() -> Vec<u8> {
    vec![0x07] // BEL — drive external device 1 (the drawer)
}

// ── raster (bitmap) protocol ─────────────────────────────────────────────────
//
// The TSP143III (and any logo/Arabic receipt) can't be driven by text commands —
// the whole receipt is rendered to a 1-bit bitmap and shipped as raster. These
// wrappers take the rendered bitmap and frame it for each brand. Both confirmed
// against real hardware; the framing is deterministic and golden-tested here,
// while the pixel rendering lives in the (font-dependent) layout layer.

/// A 1-bit raster image: `width` dots across, `rows` tall, rows packed MSB-first
/// (leftmost dot = 0x80), `1` = black. `bytes.len() == row_bytes() * rows`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Bitmap {
    pub width: u32,
    pub rows: u32,
    pub bytes: Vec<u8>,
}

impl Bitmap {
    /// Bytes per packed row.
    pub fn row_bytes(&self) -> usize {
        (self.width as usize).div_ceil(8)
    }
}

/// Wrap a 1-bit bitmap in **Star Graphic (raster) Mode** for a TSP100/TSP143
/// printer. Sequence (per STAR Graphic Mode Command Specifications, confirmed on
/// a TSP143IIILAN): init, enter raster, continuous page, EOT = partial cut+feed,
/// one `b` (auto-line-feed) command per dot row, execute EOT (print + cut), quit.
/// Note the dual encoding: `ESC * r …` params are ASCII digits + NUL, but the
/// `b` length `n1 n2` is binary.
pub fn star_raster(bmp: &Bitmap) -> Vec<u8> {
    let wb = bmp.row_bytes();
    let mut b: Vec<u8> = Vec::with_capacity(bmp.bytes.len() + bmp.rows as usize * 3 + 24);
    b.extend_from_slice(&[ESC, b'@']); // ESC @ — initialize
    b.extend_from_slice(&[ESC, b'*', b'r', b'A']); // ESC * r A — enter raster mode
    b.extend_from_slice(&[ESC, b'*', b'r', b'P', b'0', 0x00]); // ESC * r P "0" NUL — continuous
    b.extend_from_slice(&[ESC, b'*', b'r', b'E', b'1', b'3', 0x00]); // ESC * r E "13" NUL — partial cut + feed
    for row in bmp.bytes.chunks(wb) {
        b.push(b'b'); // transfer raster data, auto line feed
        b.push((wb & 0xFF) as u8); // n1 (binary)
        b.push(((wb >> 8) & 0xFF) as u8); // n2 (binary)
        b.extend_from_slice(row);
    }
    b.extend_from_slice(&[ESC, 0x0C, 0x04]); // ESC FF EOT — print buffer + execute EOT (cut)
    b.extend_from_slice(&[ESC, b'*', b'r', b'B']); // ESC * r B — quit raster mode
    b
}

/// Max dot-rows per `GS v 0` block. A portable head (e.g. the Xprinter P300) has
/// a small input buffer and can silently drop a single monolithic raster; shipping
/// the image in short bands bounds buffer use so each band prints before the next
/// arrives (the same reason RawBT bands). Desktop heads render banded output
/// identically, so this is unconditional.
const RASTER_BAND_ROWS: u32 = 128;

/// Wrap a 1-bit bitmap in **ESC/POS `GS v 0`** raster for an Epson printer (or a
/// Star unit in ESC/POS emulation). Init, the raster shipped as one `GS v 0` block
/// per band of ≤ [`RASTER_BAND_ROWS`] rows (`m`=0, `xL xH` = bytes/row, `yL yH` =
/// rows in the band), then a feed and — only when the head has a cutter (`cut`) —
/// a partial cut. Mirrors the Flutter `_pngToEscPos` epilogue (`ESC d 5`,
/// `GS V 65 5`); a cutterless portable just feeds so the ticket clears the tear bar.
///
/// NB: shipping the FULL raster (blank rows included) is deliberate — feeding past
/// blank runs with `ESC J`/`ESC d` to save bytes was tried and reverted, because
/// portable heads like the P300 ignore those feeds and collapse the line spacing.
pub fn escpos_raster(bmp: &Bitmap, cut: bool) -> Vec<u8> {
    let wb = bmp.row_bytes();
    let mut b: Vec<u8> = Vec::with_capacity(bmp.bytes.len() + 32);
    b.extend_from_slice(&[ESC, b'@']); // ESC @ — initialize
    let mut row = 0u32;
    while row < bmp.rows {
        let band = (bmp.rows - row).min(RASTER_BAND_ROWS);
        let start = row as usize * wb;
        let end = start + band as usize * wb;
        b.extend_from_slice(&[
            GS,
            b'v',
            b'0',
            0x00, // m — normal
            (wb & 0xFF) as u8,
            ((wb >> 8) & 0xFF) as u8, // xL xH — bytes per row
            (band & 0xFF) as u8,
            ((band >> 8) & 0xFF) as u8, // yL yH — rows in this band
        ]);
        b.extend_from_slice(&bmp.bytes[start..end]);
        row += band;
    }
    b.extend_from_slice(&[ESC, b'd', 0x05]); // ESC d 5 — feed 5 lines
    if cut {
        b.extend_from_slice(&[GS, b'V', 0x41, 0x05]); // GS V 65 5 — partial cut with feed
    }
    b
}

/// Wrap a rendered bitmap for the chosen brand. `cut` requests an auto-cut —
/// honored on cutter-equipped desktop heads (ESC/POS), ignored on the Star path
/// (always a desktop TSP with a cutter).
pub fn raster_for(brand: PrinterBrand, bmp: &Bitmap, cut: bool) -> Vec<u8> {
    match brand {
        PrinterBrand::Epson => escpos_raster(bmp, cut),
        PrinterBrand::Star => star_raster(bmp),
    }
}

// ── helpers ──────────────────────────────────────────────────────────────────

/// A tax/service-charge rate as a percentage, for a printed VAT line:
/// `0.14` → `"14"`, `0.125` → `"12.5"`. Mirrors the design system's
/// `Money.ratePercent` so a receipt and its on-screen preview never disagree.
///
/// Rounded to a TENTH first, because `0.14 * 100.0` is `14.000000000000002`
/// in a double and `"14.0%"` on a receipt reads like a rate nobody set.
pub fn format_rate_pct(rate: f64) -> String {
    let tenths = (rate * 1000.0).round() / 10.0;
    if tenths == tenths.trunc() {
        format!("{tenths:.0}")
    } else {
        format!("{tenths:.1}")
    }
}

/// The full VAT line label a printed receipt uses, unified across the
/// exclusive/inclusive/inclusive-note cases: `"{word} ({rate}%)"`, e.g.
/// `"VAT (14%)"`. `word` is whichever i18n string the caller passes in
/// (the plain VAT word, or the "Prices include VAT" note).
pub fn vat_label(word: &str, rate: f64) -> String {
    format!("{} ({}%)", word, format_rate_pct(rate))
}

/// Minor units → "x.yy" with the currency code suffixed. Handles negatives.
pub(crate) fn money(minor: i64, currency: &str) -> String {
    let neg = minor < 0;
    let abs = minor.unsigned_abs();
    let amount = format!("{}.{:02}", abs / 100, abs % 100);
    if currency.is_empty() {
        if neg {
            format!("-{amount}")
        } else {
            amount
        }
    } else if neg {
        format!("-{amount} {currency}")
    } else {
        format!("{amount} {currency}")
    }
}

/// A full-width rule.
fn divider(width: usize) -> String {
    "-".repeat(width)
}

/// Left text + right text on one `width`-column line, right value flush-right.
/// The left is truncated (never the value) so columns always line up.
fn row(left: &str, right: &str, width: usize) -> String {
    let rc = right.chars().count();
    if rc >= width {
        return right.chars().take(width).collect();
    }
    let max_left = width - rc - 1; // keep ≥1 space between columns
    let l: String = left.chars().take(max_left).collect();
    let pad = width - l.chars().count() - rc;
    format!("{}{}{}", l, " ".repeat(pad), right)
}

/// First segment of the order UUID — enough to identify a ticket by eye.
pub(crate) fn short_id(id: &str) -> String {
    id.split('-').next().unwrap_or(id).to_uppercase()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::checkout::{ReceiptLineView, ReceiptPaymentView, ReceiptView};

    #[test]
    fn till_report_layout_has_drawer_lines_and_methods() {
        let report = TillReportView {
            teller_name: "Mona".into(),
            opened_at: "t".into(),
            closed_at: None,
            printed_at: "t".into(),
            is_open: true,
            opening_cash_was_edited: false,
            opening_cash_original_minor: None,
            opening_cash_edit_reason: None,
            closing_cash_declared_minor: None,
            expected_cash_minor: 15000,
            opening_cash_minor: 10000,
            total_payments_minor: 8000,
            net_payments_minor: 8000,
            voided_amount_minor: 500,
            refunds_issued_minor: 0,
            refunds_issued_cash_minor: 0,
            refunds_issued_count: 0,
            cash_in_refunded_sales_minor: 0,
            total_tax_minor: 0,
            total_service_charge_minor: 0,
            service_charge_waived_count: 0,
            service_charge_waived_minor: 0,
            cash_movements_net_minor: 1000,
            cash_in_minor: 3000,
            cash_out_minor: 2000,
            payment_lines: vec![crate::till::TillReportPaymentLine {
                method: "Cash".into(),
                is_cash: true,
                order_count: 3,
                total_minor: 5000,
            }],
            cash_movements: vec![
                crate::till::TillReportCashLine {
                    id: String::new(),
                    payout: None,
                    amount_minor: 3000,
                    note: "float".into(),
                    moved_by_name: "Mona".into(),
                    created_at: "t".into(),
                    payout_type: None,
                    payout_item_name: None,
                },
                crate::till::TillReportCashLine {
                    id: String::new(),
                    payout: None,
                    amount_minor: -2000,
                    note: "".into(),
                    moved_by_name: "Mona".into(),
                    created_at: "t".into(),
                    payout_type: None,
                    payout_item_name: None,
                },
            ],
            from_server: true,
            device_code: None,
            order_number_first: None,
            order_number_last: None,
            reconciliation: vec![],
            old_bills_count: None,
            open_bills_count: None,
            held_orders_left_open: None,
            held_orders_left_open_total_minor: None,
            opened_while_another_open: false,
            verification: "server".into(),
            spot_views: Vec::new(),
            by_person: Vec::new(),
        };
        let labels = z_labels();
        let lines = layout_till_report(&report, "Cafe Madar", "EGP", 32, &labels);
        let joined: String = lines
            .iter()
            .map(|l| l.text.clone())
            .collect::<Vec<_>>()
            .join("\n");
        assert!(joined.contains("Cafe Madar"));
        assert!(joined.contains("Opening"));
        assert!(joined.contains("Cash (3)")); // method + order count
                                              // The expected-cash line is emphasized (bold).
        assert!(lines.iter().any(|l| l.bold && l.text.contains("Expected")));
        // Separate pay-in / pay-out totals.
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Cash in") && l.text.ends_with("30.00 EGP")));
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Cash out") && l.text.ends_with("-20.00 EGP")));
        // Itemised movements: the noted one shows its note, the blank one the name.
        assert!(joined.contains("float") && joined.contains("Mona"));
    }

    #[test]
    fn the_z_report_names_what_went_back() {
        let mut report = z_report();
        report.refunds_issued_minor = 4500;
        report.refunds_issued_cash_minor = 2500;
        report.refunds_issued_count = 2;
        report.cash_in_refunded_sales_minor = 1200;
        let joined: String = layout_till_report(&report, "Cafe Madar", "EGP", 32, &z_labels())
            .iter()
            .map(|l| l.text.clone())
            .collect::<Vec<_>>()
            .join("\n");
        // Two refunds, forty-five given back, twenty-five of it out of the
        // drawer — a teller signing this can see why the notes are light.
        assert!(joined.contains("Refunds (2)"), "{joined}");
        assert!(joined.contains("-45.00 EGP"), "{joined}");
        assert!(joined.contains("Refunds in cash"), "{joined}");
        assert!(joined.contains("-25.00 EGP"), "{joined}");
        // And the notes taken on a sale later refunded in full, which the
        // payment lines leave out but the drawer still holds.
        assert!(joined.contains("Cash on refunded sales"), "{joined}");
        assert!(joined.contains("12.00 EGP"), "{joined}");
    }

    #[test]
    fn a_till_with_no_refunds_says_nothing_about_them() {
        let joined: String = layout_till_report(&z_report(), "Cafe Madar", "EGP", 32, &z_labels())
            .iter()
            .map(|l| l.text.clone())
            .collect::<Vec<_>>()
            .join("\n");
        assert!(!joined.contains("Refunds"), "an empty line is noise");
    }

    /// A minimal report with no refunds — the two tests above differ only in
    /// what they give back.
    fn z_report() -> TillReportView {
        TillReportView {
            teller_name: "Mona".into(),
            opened_at: "t".into(),
            closed_at: None,
            printed_at: "t".into(),
            is_open: true,
            opening_cash_was_edited: false,
            opening_cash_original_minor: None,
            opening_cash_edit_reason: None,
            closing_cash_declared_minor: None,
            expected_cash_minor: 15000,
            opening_cash_minor: 10000,
            total_payments_minor: 8000,
            net_payments_minor: 8000,
            voided_amount_minor: 0,
            refunds_issued_minor: 0,
            refunds_issued_cash_minor: 0,
            refunds_issued_count: 0,
            cash_in_refunded_sales_minor: 0,
            total_tax_minor: 0,
            total_service_charge_minor: 0,
            service_charge_waived_count: 0,
            service_charge_waived_minor: 0,
            cash_movements_net_minor: 0,
            cash_in_minor: 0,
            cash_out_minor: 0,
            payment_lines: Vec::new(),
            cash_movements: Vec::new(),
            from_server: true,
            device_code: None,
            order_number_first: None,
            order_number_last: None,
            reconciliation: vec![],
            old_bills_count: None,
            open_bills_count: None,
            held_orders_left_open: None,
            held_orders_left_open_total_minor: None,
            opened_while_another_open: false,
            verification: "server".into(),
            spot_views: Vec::new(),
            by_person: Vec::new(),
        }
    }

    #[test]
    fn a_receipt_says_pickup_or_dine_in_on_every_plan() {
        let text = |mode: Option<&str>, delivery: bool| -> Vec<String> {
            let mut r = cash_receipt();
            r.service_mode = mode.map(str::to_string);
            r.is_delivery = delivery;
            layout(&r, &ctx()).into_iter().map(|l| l.text).collect()
        };
        assert!(text(Some("dine_in"), false).contains(&"Dine in".to_string()));
        assert!(text(Some("takeaway"), false).contains(&"Pickup".to_string()));
        for t in [text(None, false), text(Some("from_the_future"), false)] {
            assert!(!t.iter().any(|l| l == "Pickup" || l == "Dine in"), "{t:?}");
        }
        // A delivery says so in its own flag; no Pickup beside it.
        assert!(!text(Some("takeaway"), true).contains(&"Pickup".to_string()));
    }

    fn ctx() -> EscPosCtx {
        EscPosCtx {
            store_name: "MADAR CAFE".into(),
            currency: "EGP".into(),
            width: 32,
            labels: ReceiptLabels {
                pickup: "Pickup".into(),
                dine_in: "Dine in".into(),
                order: "Order".into(),
                reference: "Ref:".into(),
                voided: "VOIDED".into(),
                delivery: "DELIVERY".into(),
                channel_in_mall: "In-Mall".into(),
                channel_outside: "Outside".into(),
                customer: "Customer".into(),
                phone: "Phone".into(),
                address: "Address:".into(),
                zone: "Zone".into(),
                delivery_ref: "Delivery Ref".into(),
                payment_hint: "Payment (hint)".into(),
                notes: "Notes:".into(),
                subtotal: "Subtotal".into(),
                discount: "Discount".into(),
                service_charge: "Service".into(),
                tax: "VAT (14%)".into(),
                vat_included: "VAT (14%)".into(),
                prices_include_vat: "Prices include VAT (14%)".into(),
                service_waived: "Service charge removed".into(),
                delivery_fee: "Delivery Fee".into(),
                total: "Total".into(),
                tip: "Tip".into(),
                cash: "Cash".into(),
                change: "Change".into(),
                payment: "Payment".into(),
                teller: "Teller".into(),
                served_by: "Served by".into(),
                queued: "Saved - will sync".into(),
                thank_you: "Thank you!".into(),
                powered_by: Some("Powered by".into()),
                get_madar: true,
                track_caption: "Track your order".into(),
                track_url: None,
                locale: "en".into(),
                tz: crate::time_compat::testing::zone("UTC"),
            },
        }
    }

    fn line(name: &str, qty: i64, total: i64) -> ReceiptLineView {
        ReceiptLineView {
            name: name.into(),
            qty,
            size_label: None,
            line_total_minor: total,
            reward_label: None,
            staff_label: None,
            staff_comp_minor: 0,
            addons: vec![],
            optionals: vec![],
            kind: "item".into(),
            unit_price_minor: total / qty.max(1),
            parts: vec![],
            deal_minor: 0,
            note: None,
        }
    }

    /// A staff drink prints at its NORMAL price, then the pool's comp as a
    /// line discount under it — the contract's receipt rule.
    #[test]
    fn a_staff_drink_prints_its_normal_price_then_the_comp_as_a_line_discount() {
        let mut r = cash_receipt();
        let mut l = line("Latte", 1, 11000);
        l.staff_label = Some("Staff drink".into());
        l.staff_comp_minor = 6500;
        r.lines = vec![l, line("Cake", 1, 4000)];
        let text: Vec<String> = layout(&r, &ctx()).into_iter().map(|l| l.text).collect();
        let at = text
            .iter()
            .position(|t| t.contains("Latte"))
            .expect("the line");
        assert!(text[at].contains("110.00"), "{}", text[at]);
        assert!(
            text[at + 1].contains("* Staff drink") && text[at + 1].contains("-EGP 65.00")
                || text[at + 1].contains("-65.00"),
            "{}",
            text[at + 1]
        );
        // A paid line grows no such row.
        assert_eq!(text.iter().filter(|t| t.contains("Staff drink")).count(), 1);
    }

    /// A line's note prints under that line, and the order's note once
    /// under every item (both were on the kitchen chit only).
    #[test]
    fn a_line_note_prints_under_its_line_and_the_order_note_under_the_items() {
        let mut r = cash_receipt();
        let mut latte = line("Latte", 1, 4500);
        latte.note = Some("no sugar".into());
        r.lines = vec![latte, line("Cake", 1, 4000)];
        r.note = Some("birthday".into());
        let text: Vec<String> = layout(&r, &ctx()).into_iter().map(|l| l.text).collect();
        let at = text
            .iter()
            .position(|t| t.contains("Latte"))
            .expect("the line");
        assert_eq!(text[at + 1].trim(), "Notes: no sugar");
        let cake = text
            .iter()
            .position(|t| t.contains("Cake"))
            .expect("the cake");
        let order = text
            .iter()
            .position(|t| t == "Notes: birthday")
            .expect("the order note");
        assert!(order > cake, "{text:?}");
        assert_eq!(text.iter().filter(|t| t.contains("Notes:")).count(), 2);
    }

    fn cash_receipt() -> ReceiptView {
        ReceiptView {
            service_mode: None,
            local_order_id: "1a2b3c4d-0000-0000-0000-000000000000".into(),
            order_number: None,
            display_number: String::new(),
            order_ref: None,
            is_voided: false,
            lines: vec![line("Latte", 2, 9000), line("Croissant", 1, 3500)],
            payment_label: "Cash".into(),
            subtotal_minor: 12500,
            discount_minor: 0,
            tax_minor: 1750,
            service_charge_minor: 0,
            tax_inclusive: false,
            tax_rate: 0.14,
            service_charge_waived_minor: 0,
            service_charge_waived_by_name: None,
            delivery_fee_minor: 0,
            total_minor: 14250,
            tip_minor: 0,
            amount_tendered_minor: 15000,
            change_minor: 750,
            is_cash: true,
            customer_name: None,
            teller_name: None,
            served_by_name: None,
            is_delivery: false,
            delivery_channel: None,
            customer_phone: None,
            delivery_address: None,
            delivery_zone: None,
            delivery_ref: None,
            payment_hint: None,
            delivery_notes: None,
            queued_offline: false,
            created_at: "2026-06-20T10:00:00Z".into(),
            loyalty_notice: None,
            staff_notice: None,
            deals: vec![],
            payments: vec![],
            note: None,
        }
    }

    /// A receipt previewed OFFLINE goes through the stash on the queued sale's
    /// ledger row (`ledger::local::LOCAL_RECEIPT`), which is a JSON round trip.
    /// It must lay out line for line exactly like the one the printer was
    /// handed — same VAT wording and rate, same inclusive note, same org
    /// footer, same Arabic — or a teller checking a receipt would be reading
    /// something other than what the customer holds.
    #[test]
    fn an_offline_preview_lays_out_identically_to_what_was_printed() {
        for mut printed in [cash_receipt(), {
            // The inclusive-VAT bill, with Arabic lines and a teller footer.
            let mut r = cash_receipt();
            r.lines = vec![line("شاورما", 2, 9000), line("عصير", 1, 3500)];
            r.payment_label = "نقدي".into();
            r.teller_name = Some("سارة".into());
            r.tax_inclusive = true;
            r
        }] {
            printed.display_number = "36B-12".into();

            // The round trip the stash performs.
            let json = serde_json::to_string(&printed).expect("stash serialises");
            let previewed: ReceiptView = serde_json::from_str(&json).expect("stash deserialises");
            assert_eq!(previewed, printed, "the stash is lossless");

            // ...and through the SAME renderer, the same paper.
            let ctx = ctx();
            let printed_lines = layout(&printed, &ctx);
            let preview_lines = layout(&previewed, &ctx);
            assert_eq!(preview_lines, printed_lines, "preview == print");

            // The things the owner names, still on it.
            let text: Vec<String> = preview_lines.iter().map(|l| l.text.clone()).collect();
            let joined = text.join("\n");
            assert!(
                joined.contains("VAT (14%)"),
                "the VAT line and its rate: {joined}"
            );
            if printed.tax_inclusive {
                assert!(
                    joined.contains("Prices include VAT (14%)"),
                    "the inclusive note: {joined}"
                );
            }
            assert!(joined.contains("Thank you!"), "the org footer: {joined}");
            if printed.teller_name.is_some() {
                assert!(
                    joined.contains("سارة"),
                    "Arabic teller in the footer: {joined}"
                );
            }
        }
    }

    #[test]
    fn money_formats_minor_units_with_currency_and_sign() {
        assert_eq!(money(14250, "EGP"), "142.50 EGP");
        assert_eq!(money(5, "EGP"), "0.05 EGP");
        assert_eq!(money(-1250, "EGP"), "-12.50 EGP");
        assert_eq!(money(0, ""), "0.00");
    }

    #[test]
    fn row_right_aligns_value_to_full_width() {
        let r = row("Total", "142.50 EGP", 32);
        assert_eq!(r.chars().count(), 32);
        assert!(r.starts_with("Total"));
        assert!(r.ends_with("142.50 EGP"));
    }

    #[test]
    fn row_truncates_long_left_never_the_value() {
        let r = row("A really really long item name here", "9.00 EGP", 24);
        assert_eq!(r.chars().count(), 24);
        assert!(r.ends_with("9.00 EGP"));
        assert!(r.contains(' ')); // at least one column gap survives
    }

    #[test]
    fn a_split_receipt_lists_each_leg() {
        let mut r = cash_receipt();
        r.payments = vec![
            ReceiptPaymentView {
                label: "Cash".into(),
                amount_minor: 10000,
            },
            ReceiptPaymentView {
                label: "Card".into(),
                amount_minor: 4250,
            },
        ];
        let lines = layout(&r, &ctx());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        assert!(text
            .iter()
            .any(|t| t.starts_with("  Cash") && t.ends_with("100.00 EGP")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("  Card") && t.ends_with("42.50 EGP")));
    }

    #[test]
    fn layout_cash_receipt_matches_flutter_structure() {
        let lines = layout(&cash_receipt(), &ctx());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        // Header (brand), then the order# + formatted datetime row, divider,
        // the two item rows, divider, Tax + Total (no Subtotal — no discount or
        // delivery fee), divider, the Payment footer row, then thanks.
        assert_eq!(text[0], "MADAR CAFE");
        let order_row = text
            .iter()
            .find(|t| t.contains("20/06/2026"))
            .expect("order row");
        assert!(order_row.starts_with("Order 1A2B3C")); // order id (right side may truncate at 32 cols)
        assert!(order_row.contains("20/06/2026")); // dd/MM/yyyy, not raw RFC3339
        assert!(text
            .iter()
            .any(|t| t.starts_with("2x Latte") && t.ends_with("90.00 EGP")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("1x Croissant") && t.ends_with("35.00 EGP")));
        // No discount/delivery fee → no Subtotal row; Tax + Total present.
        assert!(!text.iter().any(|t| t.starts_with("Subtotal")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("VAT (14%)") && t.ends_with("17.50 EGP")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("Total") && t.ends_with("142.50 EGP")));
        // Flutter prints the payment method as a labelled row, not tendered/change.
        assert!(text
            .iter()
            .any(|t| t.starts_with("Payment") && t.ends_with("Cash")));
        assert!(!text.iter().any(|t| t.contains("150.00"))); // no amount-tendered line
        assert_eq!(*text.last().unwrap(), "Thank you!");
        // Header big+bold; the order row and total are bold.
        assert_eq!(lines[0].size, Size::Double);
        assert!(lines[0].bold);
        assert!(
            lines
                .iter()
                .find(|l| l.text.contains("20/06/2026"))
                .unwrap()
                .bold
        );
        assert!(
            lines
                .iter()
                .find(|l| l.text.starts_with("Total"))
                .unwrap()
                .bold
        );
    }

    #[test]
    fn layout_shows_subtotal_discount_and_offline_hint_when_present() {
        let mut r = cash_receipt();
        r.discount_minor = 1250;
        r.queued_offline = true;
        let lines = layout(&r, &ctx());
        // A discount forces the Subtotal row to appear.
        assert!(lines.iter().any(|l| l.text.starts_with("Subtotal")));
        let discount = lines
            .iter()
            .find(|l| l.text.starts_with("Discount"))
            .expect("discount row");
        assert!(discount.text.ends_with("-12.50 EGP"));
        assert!(lines.iter().any(|l| l.text == "Saved - will sync"));
    }

    /// "Who's serving?": the picked person prints as "Served by", IN PLACE OF
    /// the signed-in teller — one person on the paper. Nobody picked: exactly
    /// the footer it always had.
    #[test]
    fn a_picked_person_prints_as_served_by_in_place_of_the_teller() {
        let mut r = cash_receipt();
        r.teller_name = Some("Sara".into());
        r.served_by_name = Some("Mona".into());
        let text: Vec<String> = layout(&r, &ctx()).into_iter().map(|l| l.text).collect();
        assert!(
            text.iter()
                .any(|l| l.starts_with("Served by") && l.ends_with("Mona")),
            "{text:?}"
        );
        assert!(
            !text
                .iter()
                .any(|l| l.starts_with("Teller") || l.contains("Sara")),
            "{text:?}"
        );

        r.served_by_name = None;
        let text: Vec<String> = layout(&r, &ctx()).into_iter().map(|l| l.text).collect();
        assert!(
            text.iter()
                .any(|l| l.starts_with("Teller") && l.ends_with("Sara")),
            "{text:?}"
        );
        assert!(!text.iter().any(|l| l.contains("Served by")), "{text:?}");
    }

    #[test]
    fn layout_voided_stamp_and_teller_footer() {
        let mut r = cash_receipt();
        r.is_voided = true;
        r.teller_name = Some("Mona".into());
        r.order_number = Some(412);
        let lines = layout(&r, &ctx());
        assert!(lines.iter().any(|l| l.text == "*** VOIDED ***" && l.bold));
        assert!(lines.iter().any(|l| l.text.starts_with("Order #412")));
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Teller") && l.text.ends_with("Mona")));
    }

    #[test]
    fn layout_delivery_with_modifiers() {
        let mut r = cash_receipt();
        r.is_delivery = true;
        r.delivery_channel = Some("outside".into());
        r.customer_name = Some("Sara".into());
        r.customer_phone = Some("0100".into());
        r.delivery_address = Some("Flat 2, Nile St".into());
        r.delivery_fee_minor = 2000;
        // A regular line with a priced addon + a free optional.
        let mut latte = line("Latte", 1, 5000);
        latte.size_label = Some("Large".into());
        latte.addons = vec![ReceiptModifierView {
            name: "Oat milk".into(),
            price_minor: 800,
        }];
        latte.optionals = vec![ReceiptModifierView {
            name: "No sugar".into(),
            price_minor: 0,
        }];
        r.lines = vec![latte];
        let lines = layout(&r, &ctx());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        // Delivery flag with the channel label.
        assert!(text.contains(&"*** DELIVERY — Outside ***"));
        // Delivery block: customer / phone / address.
        assert!(text
            .iter()
            .any(|t| t.starts_with("Customer") && t.ends_with("Sara")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("Address:") && t.contains("Nile St")));
        // Size inline on the item; a priced addon line ("+8.00") and a free optional.
        assert!(text.iter().any(|t| t.starts_with("1x Latte (Large)")));
        assert!(text
            .iter()
            .any(|t| t.trim_start().starts_with("+ Oat milk") && t.contains("+8.00 EGP")));
        assert!(text.iter().any(|t| t.trim() == "+ No sugar")); // free → no price
                                                                // Delivery fee forces a Subtotal row and prints the fee.
        assert!(text.iter().any(|t| t.starts_with("Subtotal")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("Delivery Fee") && t.ends_with("20.00 EGP")));
        // Delivery orders print customer in the block, not the footer (no dup).
        assert_eq!(text.iter().filter(|t| t.starts_with("Customer")).count(), 1);
    }

    #[test]
    fn drawer_kick_is_the_escpos_pulse_command() {
        // ESC p 0 25 250 — the standard pin-2 drawer pulse.
        assert_eq!(drawer_kick_bytes(), vec![0x1B, b'p', 0x00, 0x19, 0xFA]);
    }

    #[test]
    fn encode_frames_with_init_and_cut() {
        let bytes = encode(&[Line::centered("HI")]);
        // Starts with ESC @ (initialize).
        assert_eq!(&bytes[0..2], &[0x1B, 0x40]);
        // Ends with GS V 66 0 (partial cut).
        let n = bytes.len();
        assert_eq!(&bytes[n - 4..], &[0x1D, 0x56, 66, 0]);
        // The visible text survives verbatim.
        assert!(bytes.windows(2).any(|w| w == b"HI"));
    }

    #[test]
    fn encode_emits_size_and_emphasis_control_codes() {
        let bytes = encode(&[Line {
            text: "BIG".into(),
            align: Align::Center,
            bold: true,
            size: Size::Double,
        }]);
        // GS ! 0x11 (double) and ESC E 1 (bold) both present.
        assert!(bytes.windows(3).any(|w| w == [0x1D, b'!', 0x11]));
        assert!(bytes.windows(3).any(|w| w == [0x1B, b'E', 0x01]));
        // ESC a 1 (center).
        assert!(bytes.windows(3).any(|w| w == [0x1B, b'a', 0x01]));
    }

    // ── money() formatting: sign, no-currency, rounding boundaries ────────────

    #[test]
    fn money_handles_zero_thousands_and_exact_currency_suffix() {
        assert_eq!(money(0, "EGP"), "0.00 EGP");
        assert_eq!(money(100, "EGP"), "1.00 EGP"); // whole unit
        assert_eq!(money(99, "EGP"), "0.99 EGP"); // sub-unit, padded? 99 -> 0.99
        assert_eq!(money(1, "EGP"), "0.01 EGP"); // leading-zero on cents
        assert_eq!(money(123456, "USD"), "1234.56 USD"); // thousands, no grouping
    }

    #[test]
    fn money_no_currency_drops_the_suffix_and_keeps_sign() {
        assert_eq!(money(14250, ""), "142.50");
        assert_eq!(money(-14250, ""), "-142.50");
        assert_eq!(money(5, ""), "0.05");
        assert_eq!(money(0, ""), "0.00");
    }

    #[test]
    fn money_negative_one_cent_keeps_leading_zero() {
        // unsigned_abs path: -1 → magnitude 1 → "0.01" with a sign.
        assert_eq!(money(-1, "EGP"), "-0.01 EGP");
        assert_eq!(money(-100, "EGP"), "-1.00 EGP");
    }

    #[test]
    fn money_i64_min_does_not_panic_on_abs() {
        // unsigned_abs is used precisely so i64::MIN can't overflow .abs().
        let s = money(i64::MIN, "EGP");
        assert!(s.starts_with('-'));
        assert!(s.ends_with(" EGP"));
    }

    // ── row(): right-align, left-truncation, exact-width boundaries ───────────

    #[test]
    fn row_exact_width_value_returns_value_only() {
        // right value is exactly `width` wide → returns just the value, no left.
        let r = row("Total", "1234567890", 10);
        assert_eq!(r, "1234567890");
        assert_eq!(r.chars().count(), 10);
    }

    #[test]
    fn row_overlong_value_is_truncated_to_width() {
        // rc >= width: value is truncated from the front (take(width)).
        let r = row("L", "12345678901234", 8);
        assert_eq!(r, "12345678");
        assert_eq!(r.chars().count(), 8);
    }

    #[test]
    fn row_keeps_at_least_one_space_between_columns() {
        // max_left = width - rc - 1 guarantees a gap even when left would fill it.
        let r = row("ABCDEFGH", "XY", 10);
        assert_eq!(r.chars().count(), 10);
        assert!(r.ends_with("XY"));
        // left truncated to 7 chars (10 - 2 - 1), then a single pad space.
        assert_eq!(r, "ABCDEFG XY");
    }

    #[test]
    fn row_short_left_pads_with_spaces_to_full_width() {
        let r = row("A", "Z", 5);
        assert_eq!(r, "A   Z");
        assert_eq!(r.chars().count(), 5);
    }

    #[test]
    fn row_counts_unicode_by_chars_not_bytes() {
        // Right value is multi-byte; width accounting is by char count.
        let r = row("Total", "٥.٠٠", 12); // Arabic-Indic digits
        assert_eq!(r.chars().count(), 12);
        assert!(r.ends_with("٥.٠٠"));
    }

    // ── encode(): framing, ordering, per-line resets, empty input ─────────────

    #[test]
    fn encode_empty_lines_still_frames_init_feed_and_cut() {
        let bytes = encode(&[]);
        // ESC @ at the head.
        assert_eq!(&bytes[0..2], &[ESC, b'@']);
        // Tail reset block: ESC a 0, ESC E 0, GS ! 0, LF LF LF, GS V 66 0.
        let tail = &bytes[bytes.len() - 4..];
        assert_eq!(tail, &[GS, b'V', 66, 0]);
        assert!(bytes.windows(3).any(|w| w == [ESC, b'a', 0]));
        assert!(bytes.windows(3).any(|w| w == [ESC, b'E', 0]));
        assert!(bytes.windows(3).any(|w| w == [GS, b'!', 0]));
        assert!(bytes.windows(3).any(|w| w == [LF, LF, LF]));
    }

    #[test]
    fn encode_emits_per_line_control_sequence_in_order() {
        // For one left/plain line: ESC a 0, ESC E 0, GS ! 0, text, LF — in that
        // order, immediately after the ESC @ init.
        let bytes = encode(&[Line::plain("AB")]);
        let expected_head: Vec<u8> = vec![
            ESC, b'@', ESC, b'a', 0, ESC, b'E', 0, GS, b'!', 0, b'A', b'B', LF,
        ];
        assert_eq!(&bytes[..expected_head.len()], expected_head.as_slice());
    }

    #[test]
    fn encode_right_align_uses_code_two() {
        let bytes = encode(&[Line {
            text: "R".into(),
            align: Align::Right,
            bold: false,
            size: Size::Normal,
        }]);
        assert!(bytes.windows(3).any(|w| w == [ESC, b'a', 2]));
    }

    #[test]
    fn encode_preserves_line_order_and_count() {
        let bytes = encode(&[Line::plain("FIRST"), Line::plain("SECOND")]);
        let i_first = bytes.windows(5).position(|w| w == b"FIRST").unwrap();
        let i_second = bytes.windows(6).position(|w| w == b"SECOND").unwrap();
        assert!(i_first < i_second);
    }

    #[test]
    fn escpos_equals_encode_of_layout() {
        // The convenience wrapper is exactly encode(layout(..)) for the brand.
        let r = cash_receipt();
        let c = ctx();
        assert_eq!(escpos(&r, &c, PrinterBrand::Epson), encode(&layout(&r, &c)));
        assert_eq!(
            escpos(&r, &c, PrinterBrand::Star),
            encode_star(&layout(&r, &c))
        );
    }

    // ── drawer kick exact bytes (decimal-form assertion) ─────────────────────

    #[test]
    fn drawer_kick_decimal_form_is_esc_p_0_25_250() {
        // ESC=27, 'p'=112, m=0, on=25, off=250.
        assert_eq!(drawer_kick_bytes(), vec![27, 112, 0, 25, 250]);
    }

    // ── Star Line Mode encoder (distinct command set from ESC/POS) ───────────

    #[test]
    fn star_encode_frames_with_init_and_star_partial_cut() {
        let bytes = encode_star(&[Line::centered("HI")]);
        // ESC @ init at the head; ESC d 3 (Star partial cut) at the tail — and
        // NOT the ESC/POS GS V cut.
        assert_eq!(&bytes[0..2], &[0x1B, b'@']);
        assert_eq!(&bytes[bytes.len() - 3..], &[0x1B, b'd', 3]);
        assert!(!bytes.windows(2).any(|w| w == [GS, b'V']));
    }

    #[test]
    fn star_uses_star_alignment_size_and_bold_codes() {
        let bytes = encode_star(&[Line {
            text: "BIG".into(),
            align: Align::Right,
            bold: true,
            size: Size::Double,
        }]);
        // ESC GS a 2 (Star right-justify), ESC i 1 1 (double), ESC E (emphasize on).
        assert!(bytes.windows(4).any(|w| w == [ESC, GS, b'a', 2]));
        assert!(bytes.windows(4).any(|w| w == [ESC, b'i', 1, 1]));
        assert!(bytes.windows(2).any(|w| w == [ESC, b'E']));
        // It must NOT emit the ESC/POS alignment/size codes.
        assert!(!bytes.windows(3).any(|w| w == [ESC, b'a', 2]));
        assert!(!bytes.windows(2).any(|w| w == [GS, b'!']));
    }

    #[test]
    fn star_non_bold_emits_cancel_emphasis() {
        let bytes = encode_star(&[Line::plain("x")]);
        assert!(bytes.windows(2).any(|w| w == [ESC, b'F'])); // ESC F — cancel emphasis
    }

    #[test]
    fn star_drawer_kick_is_bare_bel() {
        // Bare BEL drives the drawer; ESC BEL n1 n2 would only set the pulse width.
        assert_eq!(drawer_kick_star(), vec![0x07]);
    }

    #[test]
    fn encode_for_dispatches_by_brand() {
        let l = [Line::centered("Z")];
        assert_eq!(encode_for(PrinterBrand::Epson, &l), encode(&l));
        assert_eq!(encode_for(PrinterBrand::Star, &l), encode_star(&l));
        assert_ne!(
            encode_for(PrinterBrand::Epson, &l),
            encode_for(PrinterBrand::Star, &l)
        );
        assert_eq!(drawer_kick_for(PrinterBrand::Epson), drawer_kick_bytes());
        assert_eq!(drawer_kick_for(PrinterBrand::Star), drawer_kick_star());
    }

    // ── layout: conditional subtotal / tax / delivery-fee gating ──────────────

    #[test]
    fn layout_no_subtotal_when_no_discount_or_fee() {
        let mut r = cash_receipt();
        r.discount_minor = 0;
        r.delivery_fee_minor = 0;
        let lines = layout(&r, &ctx());
        assert!(!lines.iter().any(|l| l.text.starts_with("Subtotal")));
    }

    #[test]
    fn layout_subtotal_appears_for_delivery_fee_alone() {
        // Delivery fee with NO discount still forces the Subtotal row.
        let mut r = cash_receipt();
        r.discount_minor = 0;
        r.delivery_fee_minor = 1500;
        let lines = layout(&r, &ctx());
        assert!(lines.iter().any(|l| l.text.starts_with("Subtotal")));
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Delivery Fee") && l.text.ends_with("15.00 EGP")));
        // No discount line when discount is zero.
        assert!(!lines.iter().any(|l| l.text.starts_with("Discount")));
    }

    /// A table's bill on paper: the service charge, the VAT stated as included
    /// in an inclusive shop, the "Prices include VAT" note and a waiver — and
    /// the lines that are ADDED sum to the total in both modes.
    #[test]
    fn layout_states_service_vat_and_the_inclusive_note_and_adds_up() {
        let amount = |lines: &[Line], label: &str| -> Option<i64> {
            let l = lines.iter().find(|l| l.text.starts_with(label))?;
            // Read digits from the RIGHTMOST numeric run only — the label
            // itself may carry digits too now (e.g. "VAT (14%)"), and those
            // must never leak into the parsed money.
            let value = l.text.strip_suffix(" EGP")?;
            let start = value
                .rfind(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-'))
                .map(|i| i + 1)
                .unwrap_or(0);
            let n: String = value[start..]
                .chars()
                .filter(|c| c.is_ascii_digit() || *c == '-')
                .collect();
            n.parse().ok()
        };
        // Exclusive: 2000 − 200 + 180 + 277 = 2257.
        let mut r = cash_receipt();
        r.subtotal_minor = 2000;
        r.discount_minor = 200;
        r.service_charge_minor = 180;
        r.tax_minor = 277;
        r.total_minor = 2257;
        let lines = layout(&r, &ctx());
        let (sub, disc, svc, tax, total) = (
            amount(&lines, "Subtotal").unwrap(),
            amount(&lines, "Discount").unwrap(),
            amount(&lines, "Service").unwrap(),
            amount(&lines, "VAT").unwrap(),
            amount(&lines, "Total").unwrap(),
        );
        assert_eq!(sub + disc + svc + tax, total, "{lines:?}");
        assert!(!lines.iter().any(|l| l.text.contains("Prices include VAT")));
        assert!(
            lines.iter().any(|l| l.text.starts_with("VAT (14%)")),
            "the VAT line names the rate: {lines:?}"
        );

        // Inclusive: the VAT is inside; 2000 − 200 + 180 = 1980, VAT 243 in it.
        r.tax_inclusive = true;
        r.tax_minor = 243;
        r.total_minor = 1980;
        r.service_charge_waived_minor = 0;
        let lines = layout(&r, &ctx());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("VAT (14%)") && l.text.ends_with("2.43 EGP")));
        assert!(lines.iter().any(|l| l.text == "Prices include VAT (14%)"));
        assert_eq!(
            amount(&lines, "Subtotal").unwrap()
                + amount(&lines, "Discount").unwrap()
                + amount(&lines, "Service").unwrap(),
            amount(&lines, "Total").unwrap()
        );

        // Waived: no service line, a note saying who removed what.
        r.service_charge_minor = 0;
        r.total_minor = 1800;
        r.tax_minor = 221;
        r.service_charge_waived_minor = 180;
        r.service_charge_waived_by_name = Some("Mona".into());
        let lines = layout(&r, &ctx());
        assert!(!lines.iter().any(
            |l| l.text.starts_with("Service") && !l.text.starts_with("Service charge removed")
        ));
        assert!(
            lines
                .iter()
                .any(|l| l.text.starts_with("Service charge removed")
                    && l.text.ends_with("-1.80 EGP")),
            "{lines:?}"
        );
        assert!(
            lines.iter().any(|l| l.text.trim() == "Mona"),
            "who removed it"
        );
    }

    #[test]
    fn layout_omits_tax_row_when_zero() {
        let mut r = cash_receipt();
        r.tax_minor = 0;
        let lines = layout(&r, &ctx());
        assert!(!lines.iter().any(|l| l.text.starts_with("VAT")));
        // Total still printed.
        assert!(lines.iter().any(|l| l.text.starts_with("Total")));
    }

    #[test]
    fn vat_label_joins_the_word_and_the_rate() {
        assert_eq!(vat_label("VAT", 0.14), "VAT (14%)");
        assert_eq!(
            vat_label("Prices include VAT", 0.125),
            "Prices include VAT (12.5%)"
        );
        assert_eq!(
            vat_label("ضريبة القيمة المضافة", 0.14),
            "ضريبة القيمة المضافة (14%)"
        );
    }

    #[test]
    fn format_rate_pct_drops_trailing_zeros_and_rounds_float_noise() {
        assert_eq!(format_rate_pct(0.14), "14");
        assert_eq!(format_rate_pct(0.125), "12.5");
        assert_eq!(format_rate_pct(0.0), "0");
        assert_eq!(format_rate_pct(0.05), "5");
    }

    #[test]
    fn layout_discount_row_is_negative_signed() {
        let mut r = cash_receipt();
        r.discount_minor = 500;
        let lines = layout(&r, &ctx());
        let d = lines
            .iter()
            .find(|l| l.text.starts_with("Discount"))
            .expect("discount row");
        assert!(d.text.ends_with("-5.00 EGP"));
    }

    // ── layout: delivery channel variants + minimal delivery block ────────────

    #[test]
    fn layout_delivery_in_mall_channel_flag() {
        let mut r = cash_receipt();
        r.is_delivery = true;
        r.delivery_channel = Some("in_mall".into());
        let lines = layout(&r, &ctx());
        assert!(lines
            .iter()
            .any(|l| l.text == "*** DELIVERY — In-Mall ***" && l.bold));
    }

    #[test]
    fn layout_delivery_unknown_channel_falls_back_to_bare_flag() {
        let mut r = cash_receipt();
        r.is_delivery = true;
        r.delivery_channel = Some("drone".into()); // unrecognized
        let lines = layout(&r, &ctx());
        assert!(lines.iter().any(|l| l.text == "*** DELIVERY ***" && l.bold));
        assert!(!lines.iter().any(|l| l.text.contains("—")));
    }

    #[test]
    fn layout_delivery_none_channel_bare_flag() {
        let mut r = cash_receipt();
        r.is_delivery = true;
        r.delivery_channel = None;
        let lines = layout(&r, &ctx());
        assert!(lines.iter().any(|l| l.text == "*** DELIVERY ***"));
    }

    #[test]
    fn layout_delivery_optional_block_fields_are_each_conditional() {
        // Only zone + delivery_ref + payment_hint + notes set; others absent.
        let mut r = cash_receipt();
        r.is_delivery = true;
        r.delivery_zone = Some("Zone 3".into());
        r.delivery_ref = Some("DLV-9".into());
        r.payment_hint = Some("COD".into());
        r.delivery_notes = Some("ring bell".into());
        let lines = layout(&r, &ctx());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        assert!(text
            .iter()
            .any(|t| t.starts_with("Zone") && t.ends_with("Zone 3")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("Delivery Ref") && t.ends_with("DLV-9")));
        assert!(text
            .iter()
            .any(|t| t.starts_with("Payment (hint)") && t.ends_with("COD")));
        // notes prints as a free-form "{label} {value}" line, not a right-aligned row.
        assert!(text
            .iter()
            .any(|t| t.starts_with("Notes:") && t.contains("ring bell")));
        // Absent customer/phone/address are not printed.
        assert!(!text.iter().any(|t| t.starts_with("Customer")));
        assert!(!text.iter().any(|t| t.starts_with("Phone")));
    }

    #[test]
    fn layout_non_delivery_prints_customer_in_footer() {
        let mut r = cash_receipt();
        r.is_delivery = false;
        r.customer_name = Some("Walk-in".into());
        let lines = layout(&r, &ctx());
        // Non-delivery: customer appears (in the footer block), exactly once.
        assert_eq!(
            lines
                .iter()
                .filter(|l| l.text.starts_with("Customer"))
                .count(),
            1
        );
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Customer") && l.text.ends_with("Walk-in")));
    }

    // ── layout: item / modifier indentation depth ─────────────────────────────

    #[test]
    fn layout_addon_indent_is_two_spaces_optional_after_addon() {
        let mut r = cash_receipt();
        let mut latte = line("Latte", 1, 5000);
        latte.addons = vec![ReceiptModifierView {
            name: "Vanilla".into(),
            price_minor: 300,
        }];
        latte.optionals = vec![ReceiptModifierView {
            name: "Extra hot".into(),
            price_minor: 0,
        }];
        r.lines = vec![latte];
        let lines = layout(&r, &ctx());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        // Modifiers use a two-space prefix "  + ".
        assert!(text
            .iter()
            .any(|t| t.starts_with("  + Vanilla") && t.contains("+3.00 EGP")));
        let free = text.iter().find(|t| t.contains("Extra hot")).unwrap();
        assert_eq!(*free, "  + Extra hot"); // free → name only, no price
                                            // Addon comes before the optional.
        let i_addon = text.iter().position(|t| t.contains("Vanilla")).unwrap();
        let i_opt = text.iter().position(|t| t.contains("Extra hot")).unwrap();
        assert!(i_addon < i_opt);
    }

    #[test]
    fn layout_item_size_label_inlined_in_name() {
        let mut r = cash_receipt();
        let mut item = line("Tea", 3, 4500);
        item.size_label = Some("Large".into());
        r.lines = vec![item];
        let lines = layout(&r, &ctx());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("3x Tea (Large)") && l.text.ends_with("45.00 EGP")));
    }

    // ── layout: order id vs order number, ref row, datetime fallback ──────────

    #[test]
    fn layout_uses_short_uppercased_id_when_no_order_number() {
        let mut r = cash_receipt();
        r.order_number = None;
        r.local_order_id = "abc12345-9999-0000-0000-000000000000".into();
        let lines = layout(&r, &ctx());
        // short_id = first dash segment, uppercased ("abc12345" → "ABC12345").
        // At width 32 the left column is truncated to 12 cols (dt = 19 + 1 gap),
        // so the rendered prefix is the uppercased id clipped — still proves casing.
        assert!(lines.iter().any(|l| l.text.starts_with("Order ABC123")));
    }

    #[test]
    fn layout_order_ref_row_present_only_when_set() {
        let mut r = cash_receipt();
        r.order_ref = Some("POS-77".into());
        let lines = layout(&r, &ctx());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Ref:") && l.text.contains("POS-77")));

        let mut r2 = cash_receipt();
        r2.order_ref = None;
        let lines2 = layout(&r2, &ctx());
        assert!(!lines2.iter().any(|l| l.text.starts_with("Ref:")));
    }

    #[test]
    fn layout_unparseable_created_at_falls_back_to_raw() {
        let mut r = cash_receipt();
        r.created_at = "not-a-date".into();
        let lines = layout(&r, &ctx());
        // fmt_dt returns the raw string; the order row carries it verbatim.
        assert!(lines.iter().any(|l| l.text.contains("not-a-date")));
    }

    // ── short_id via layout indirection already covered; divider directly ─────

    #[test]
    fn divider_is_full_width_dashes() {
        assert_eq!(divider(5), "-----");
        assert_eq!(divider(0), "");
    }

    #[test]
    fn layout_clamps_width_to_minimum_sixteen() {
        // ctx.width below 16 is clamped to 16, so dividers are 16 wide.
        let mut c = ctx();
        c.width = 4;
        let lines = layout(&cash_receipt(), &c);
        assert!(lines.iter().any(|l| l.text == "-".repeat(16)));
    }

    // ── layout_till_report: empty / conditional sections ─────────────────────

    fn z_labels() -> TillReportLabels {
        TillReportLabels {
            title: "Till Report".into(),
            business_date: "Business Date".into(),
            printed_at: "Printed at".into(),
            teller: "Teller".into(),
            opened: "Opened".into(),
            closed: "Closed".into(),
            interim: "Interim".into(),
            payments: "Payments".into(),
            orders: "orders".into(),
            total_collected: "Total Collected".into(),
            drawer_ops: "Drawer Operations".into(),
            cash_in: "Cash in".into(),
            cash_out: "Cash out".into(),
            cash_recon: "Cash Reconciliation".into(),
            opening: "Opening".into(),
            opening_mismatch: "Opening mismatch".into(),
            opening_reason: "Reason".into(),
            expected: "Expected".into(),
            actual: "Actual".into(),
            not_closed: "Not closed".into(),
            difference: "Difference".into(),
            short_by: "Short by".into(),
            over_by: "Over by".into(),
            voided: "Voided".into(),
            refunds: "Refunds".into(),
            refunds_cash: "Refunds in cash".into(),
            cash_in_refunded: "Cash on refunded sales".into(),
            total_tax: "Tax (net of refunds)".into(),
            total_service: "Service charge (net of refunds)".into(),
            service_waived: "Service charge waived".into(),
            transactions: "Transactions".into(),
            end_of_report: "End of Report".into(),
            cash_moves: "Cash moves".into(),
            by_method: "By method".into(),
            locale: "en".into(),
            tz: crate::time_compat::testing::zone("UTC"),
        }
    }

    fn empty_report() -> TillReportView {
        TillReportView {
            teller_name: "Mona".into(),
            opened_at: "t".into(),
            closed_at: None,
            printed_at: "t".into(),
            is_open: true,
            opening_cash_was_edited: false,
            opening_cash_original_minor: None,
            opening_cash_edit_reason: None,
            closing_cash_declared_minor: None,
            expected_cash_minor: 10000,
            opening_cash_minor: 10000,
            total_payments_minor: 0,
            net_payments_minor: 0,
            voided_amount_minor: 0,
            refunds_issued_minor: 0,
            refunds_issued_cash_minor: 0,
            refunds_issued_count: 0,
            cash_in_refunded_sales_minor: 0,
            total_tax_minor: 0,
            total_service_charge_minor: 0,
            service_charge_waived_count: 0,
            service_charge_waived_minor: 0,
            cash_movements_net_minor: 0,
            cash_in_minor: 0,
            cash_out_minor: 0,
            payment_lines: vec![],
            cash_movements: vec![],
            from_server: true,
            device_code: None,
            order_number_first: None,
            order_number_last: None,
            reconciliation: vec![],
            old_bills_count: None,
            open_bills_count: None,
            held_orders_left_open: None,
            held_orders_left_open_total_minor: None,
            opened_while_another_open: false,
            verification: "server".into(),
            spot_views: Vec::new(),
            by_person: Vec::new(),
        }
    }

    #[test]
    fn layout_till_report_minimal_has_core_rows_no_optional_sections() {
        let lines = layout_till_report(&empty_report(), "Cafe", "EGP", 32, &z_labels());
        let text: Vec<&str> = lines.iter().map(|l| l.text.as_str()).collect();
        // Title + opening + payments + expected always present.
        assert!(text.iter().any(|t| t.starts_with("Opening")));
        assert!(text.iter().any(|t| t.starts_with("Payments")));
        assert!(lines
            .iter()
            .any(|l| l.bold && l.text.starts_with("Expected")));
        // No cash-in/out rows (both zero), no movements block, no voided block.
        assert!(!text.iter().any(|t| t.starts_with("Cash in")));
        assert!(!text.iter().any(|t| t.starts_with("Cash out")));
        assert!(!text.contains(&"Cash moves"));
        assert!(!text.iter().any(|t| t.starts_with("Voided")));
        // The "By method" header still prints even with no payment lines.
        assert!(text.contains(&"By method"));
    }

    #[test]
    fn layout_till_report_cash_in_only_shows_in_not_out() {
        let mut rep = empty_report();
        rep.cash_in_minor = 2500;
        rep.cash_out_minor = 0;
        let lines = layout_till_report(&rep, "Cafe", "EGP", 32, &z_labels());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Cash in") && l.text.ends_with("25.00 EGP")));
        assert!(!lines.iter().any(|l| l.text.starts_with("Cash out")));
    }

    #[test]
    fn layout_till_report_cash_out_prints_negative_signed() {
        let mut rep = empty_report();
        rep.cash_out_minor = 1800; // stored positive, printed negated
        let lines = layout_till_report(&rep, "Cafe", "EGP", 32, &z_labels());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Cash out") && l.text.ends_with("-18.00 EGP")));
    }

    #[test]
    fn layout_till_report_blank_note_movement_labels_by_name() {
        let mut rep = empty_report();
        rep.cash_movements = vec![crate::till::TillReportCashLine {
            id: String::new(),
            payout: None,
            amount_minor: 500,
            note: "   ".into(),
            moved_by_name: "Mona".into(),
            created_at: "t".into(),
            payout_type: None,
            payout_item_name: None,
        }];
        let lines = layout_till_report(&rep, "Cafe", "EGP", 32, &z_labels());
        // A whitespace-only note falls back to the mover's name.
        assert!(lines
            .iter()
            .any(|l| l.text.trim_start().starts_with("Mona") && l.text.ends_with("5.00 EGP")));
        // The "Cash moves" header is emitted once movements exist.
        assert!(lines.iter().any(|l| l.text == "Cash moves"));
    }

    #[test]
    fn layout_till_report_voided_block_only_when_positive() {
        let mut rep = empty_report();
        rep.voided_amount_minor = 750;
        let lines = layout_till_report(&rep, "Cafe", "EGP", 32, &z_labels());
        assert!(lines
            .iter()
            .any(|l| l.text.starts_with("Voided") && l.text.ends_with("7.50 EGP")));

        let mut rep0 = empty_report();
        rep0.voided_amount_minor = 0;
        let lines0 = layout_till_report(&rep0, "Cafe", "EGP", 32, &z_labels());
        assert!(!lines0.iter().any(|l| l.text.starts_with("Voided")));
    }

    #[test]
    fn layout_till_report_header_is_double_size_bold() {
        let lines = layout_till_report(&empty_report(), "Cafe Madar", "EGP", 32, &z_labels());
        assert_eq!(lines[0].text, "Cafe Madar");
        assert_eq!(lines[0].size, Size::Double);
        assert!(lines[0].bold);
        assert_eq!(lines[0].align, Align::Center);
    }

    #[test]
    fn layout_till_report_clamps_width_to_sixteen() {
        let lines = layout_till_report(&empty_report(), "Cafe", "EGP", 1, &z_labels());
        // Dividers reflect the clamped 16-col width.
        assert!(lines.iter().any(|l| l.text == "-".repeat(16)));
    }

    // ── raster wrappers ──────────────────────────────────────────────────────
    // A 16-wide × 2-row bitmap: row0 = AB CD, row1 = 12 34. wb = 2.
    fn tiny_bitmap() -> Bitmap {
        Bitmap {
            width: 16,
            rows: 2,
            bytes: vec![0xAB, 0xCD, 0x12, 0x34],
        }
    }

    #[test]
    fn star_raster_frames_bitmap_exactly() {
        #[rustfmt::skip]
        let want: Vec<u8> = vec![
            0x1B, 0x40,                         // ESC @
            0x1B, 0x2A, 0x72, 0x41,             // ESC * r A
            0x1B, 0x2A, 0x72, 0x50, 0x30, 0x00, // ESC * r P "0" NUL
            0x1B, 0x2A, 0x72, 0x45, 0x31, 0x33, 0x00, // ESC * r E "13" NUL
            b'b', 0x02, 0x00, 0xAB, 0xCD,       // row 0
            b'b', 0x02, 0x00, 0x12, 0x34,       // row 1
            0x1B, 0x0C, 0x04,                   // ESC FF EOT
            0x1B, 0x2A, 0x72, 0x42,             // ESC * r B
        ];
        assert_eq!(star_raster(&tiny_bitmap()), want);
    }

    #[test]
    fn escpos_raster_frames_bitmap_exactly() {
        // 2 rows ≤ RASTER_BAND_ROWS → a single GS v 0 band; with a cutter the
        // tail is ESC d 5 + GS V 65 5 (the historical framing, unchanged).
        #[rustfmt::skip]
        let want: Vec<u8> = vec![
            0x1B, 0x40,                                     // ESC @
            0x1D, 0x76, 0x30, 0x00, 0x02, 0x00, 0x02, 0x00, // GS v 0 m xL xH yL yH
            0xAB, 0xCD, 0x12, 0x34,                         // image data
            0x1B, 0x64, 0x05,                               // ESC d 5
            0x1D, 0x56, 0x41, 0x05,                         // GS V 65 5
        ];
        assert_eq!(escpos_raster(&tiny_bitmap(), true), want);
    }

    #[test]
    fn escpos_raster_omits_cut_for_cutterless() {
        // Same single band, but no GS V (0x1D 0x56) when the head has no cutter.
        let out = escpos_raster(&tiny_bitmap(), false);
        assert!(
            out.ends_with(&[0x1B, 0x64, 0x05]),
            "cutterless tail must end at the feed, got {out:02X?}"
        );
        assert!(
            !out.windows(2).any(|w| w == [0x1D, 0x56]),
            "cutterless raster must not emit a GS V cut"
        );
    }

    #[test]
    fn escpos_raster_bands_tall_bitmaps() {
        // A bitmap taller than one band must split into multiple GS v 0 blocks
        // (130 rows → 128 + 2), each ≤ RASTER_BAND_ROWS, covering every row once.
        let rows = RASTER_BAND_ROWS + 2;
        let bmp = Bitmap {
            width: 8,
            rows,
            bytes: vec![0xFF; rows as usize], // 1 byte/row
        };
        let out = escpos_raster(&bmp, false);
        // Count GS v 0 headers and sum their declared row counts (yL yH).
        let mut headers = 0usize;
        let mut declared_rows = 0u32;
        let mut i = 0;
        while i + 8 <= out.len() {
            if out[i..i + 4] == [GS, b'v', b'0', 0x00] {
                headers += 1;
                declared_rows += out[i + 6] as u32 + ((out[i + 7] as u32) << 8);
                i += 8 + out[i + 4] as usize * (out[i + 6] as usize + ((out[i + 7] as usize) << 8));
                continue;
            }
            i += 1;
        }
        assert_eq!(headers, 2, "130 rows should split into 2 bands");
        assert_eq!(
            declared_rows, rows,
            "every row must be shipped exactly once"
        );
    }

    #[test]
    fn raster_for_dispatches_by_brand() {
        let b = tiny_bitmap();
        assert_eq!(raster_for(PrinterBrand::Star, &b, true), star_raster(&b));
        assert_eq!(
            raster_for(PrinterBrand::Epson, &b, true),
            escpos_raster(&b, true)
        );
        assert_ne!(
            raster_for(PrinterBrand::Star, &b, true),
            raster_for(PrinterBrand::Epson, &b, true)
        );
    }

    #[test]
    fn row_bytes_rounds_up_to_whole_bytes() {
        assert_eq!(
            Bitmap {
                width: 576,
                rows: 0,
                bytes: vec![]
            }
            .row_bytes(),
            72
        );
        assert_eq!(
            Bitmap {
                width: 1,
                rows: 0,
                bytes: vec![]
            }
            .row_bytes(),
            1
        );
        assert_eq!(
            Bitmap {
                width: 9,
                rows: 0,
                bytes: vec![]
            }
            .row_bytes(),
            2
        );
    }
}

// ── kitchen chit ─────────────────────────────────────────────────────────────

/// One item, for the people cooking it.
///
/// A DIFFERENT DOCUMENT from a receipt, not a shorter one. A cook needs the
/// item, how many, what was changed about it, and which table it belongs to.
/// Money, tax, the shop's logo, the payment method and the thank-you are all
/// noise on a pass, and a chit that carries them wastes paper and time on a
/// line where both are short.
///
/// Printed per item on purpose: a chit follows its plate, so one line goes to
/// the grill and another to the bar without either station reading the other's
/// work.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KitchenChit {
    /// What to make.
    pub item: String,
    pub qty: i64,
    /// Size variant, printed with the name.
    pub size_label: Option<String>,
    /// Everything changed about it — added, removed, chosen. Flattened by the
    /// caller, because a cook does not care which of our three lists a
    /// modification came from.
    pub modifiers: Vec<String>,
    /// Free text the customer or teller attached to this line.
    pub note: Option<String>,
    /// Where it goes. The single most important line on the paper.
    pub table_label: Option<String>,
    /// The ticket, for a cook matching a plate back to a bill.
    pub ticket_ref: Option<String>,
    /// Already-local, already-formatted. The renderer never guesses a timezone.
    pub at: String,
    /// Who sent it — the signed-in teller or waiter, for a cook with a question.
    pub teller: Option<String>,
    /// The combo this dish is part of, already worded ("In Lunch deal"), so
    /// a station making one item of a meal knows the rest is coming (C12).
    pub combo: Option<String>,
    /// `takeaway` | `dine_in`: printed under the table, so the cook knows
    /// whether it leaves in a bag or goes to a table. `None` prints nothing.
    pub service_mode: Option<String>,
}

/// The words a chit needs.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct KitchenChitLabels {
    pub heading: String,
    pub table: String,
    pub note: String,
    /// Over a recipe card's ingredients, and over its steps.
    pub recipe: String,
    pub steps: String,
    /// Pickup / Dine in.
    pub pickup: String,
    pub dine_in: String,
}

/// Build a chit's line list — pure, golden-tested like `layout`.
pub fn kitchen_chit_layout(
    chit: &KitchenChit,
    labels: &KitchenChitLabels,
    width: u32,
) -> Vec<Line> {
    let w = width.max(16) as usize;
    let mut out: Vec<Line> = Vec::new();

    out.push(Line {
        text: labels.heading.clone(),
        align: Align::Center,
        bold: true,
        size: Size::Normal,
    });

    // The table, as large as the printer can set it. A cook reads this from
    // across a pass, upside down, in a hurry — it is the one thing on the chit
    // that must not need looking at twice.
    if let Some(t) = chit.table_label.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line {
            text: format!("{} {}", labels.table, t.trim()),
            align: Align::Center,
            bold: true,
            size: Size::Double,
        });
    }
    if let Some(word) = service_word(
        chit.service_mode.as_deref(),
        &labels.pickup,
        &labels.dine_in,
    ) {
        out.push(Line {
            text: word.to_string(),
            align: Align::Center,
            bold: true,
            size: Size::Normal,
        });
    }
    out.push(Line::plain("-".repeat(w)));

    // The item, big, with its count in front of it. `2x` before the name rather
    // than after: the number is what decides how many pans come out, and a cook
    // scanning a rail sees the left edge first.
    let name = match chit
        .size_label
        .as_deref()
        .filter(|s| !s.trim().is_empty() && !crate::cart::is_one_size(s))
    {
        Some(sz) => format!("{} ({})", chit.item.trim(), sz.trim()),
        None => chit.item.trim().to_string(),
    };
    out.push(Line {
        text: format!("{}x {}", chit.qty.max(1), name),
        align: Align::Left,
        bold: true,
        size: Size::Double,
    });

    if let Some(c) = chit.combo.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line {
            text: format!("  » {}", c.trim()),
            align: Align::Left,
            bold: true,
            size: Size::Normal,
        });
    }
    // Modifications, indented under what they modify.
    for m in chit.modifiers.iter().filter(|m| !m.trim().is_empty()) {
        out.push(Line::plain(format!("  - {}", m.trim())));
    }

    if let Some(n) = chit.note.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line::plain(""));
        out.push(Line {
            text: format!("{} {}", labels.note, n.trim()),
            align: Align::Left,
            bold: true,
            size: Size::Normal,
        });
    }

    out.push(Line::plain("-".repeat(w)));
    // The ticket and the time, small, at the foot: needed occasionally, never
    // urgently.
    let foot = match chit.ticket_ref.as_deref().filter(|s| !s.trim().is_empty()) {
        Some(r) => format!("{}  {}", r.trim(), chit.at),
        None => chit.at.clone(),
    };
    out.push(Line::plain(foot));
    if let Some(by) = chit.teller.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line::plain(by.trim()));
    }
    out
}

/// One printed line of a chit, for the preview sheet: the same lines the
/// printer gets, so the preview can never show a different document.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ChitLineView {
    pub text: String,
    pub centered: bool,
    pub bold: bool,
    /// Double-size print (the table, the item).
    pub large: bool,
}

/// One item's line on a kitchen SLIP — no header, no top note: those print
/// once for the whole slip ([`KitchenSlip`]).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KitchenSlipItem {
    pub item: String,
    pub qty: i64,
    pub size_label: Option<String>,
    pub modifiers: Vec<String>,
    /// THIS item's own note (its line's order note + its kitchen-only note,
    /// joined) — never the cart-level notes, which print once at the top.
    pub note: Option<String>,
    /// The combo this dish is part of, already worded ("In Lunch deal").
    pub combo: Option<String>,
    /// The recipe card only ([`crate::MadarCore::cart_line_recipe_chit`]):
    /// what goes into ONE of this dish, already worded ("18 g Espresso").
    /// Empty on every ordinary chit.
    pub recipe: Vec<String>,
    /// The recipe card only: the item's steps in order, already worded
    /// ("Pull the shot — 25 s"). Empty on every ordinary chit.
    pub steps: Vec<String>,
}

/// A kitchen slip: one header (table/ticket/time), the notes that apply to
/// the WHOLE slip printed ONCE at the top, then one or more items each with
/// only its own note. The per-item print button and the whole-cart print
/// button both build one of these — a single row is a one-item slip, the
/// same layout throughout.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KitchenSlip {
    pub table_label: Option<String>,
    pub ticket_ref: Option<String>,
    pub at: String,
    pub teller: Option<String>,
    /// The order note, then the cart-level kitchen note — each printed
    /// once, blanks dropped. The order note is on the customer receipt too;
    /// the kitchen note never is.
    pub top_notes: Vec<String>,
    pub items: Vec<KitchenSlipItem>,
    /// `takeaway` | `dine_in`: printed under the table. `None` prints nothing.
    pub service_mode: Option<String>,
}

/// The chit's lines as the preview draws them.
pub fn kitchen_chit_preview(
    chit: &KitchenChit,
    labels: &KitchenChitLabels,
    width: u32,
) -> Vec<ChitLineView> {
    kitchen_chit_layout(chit, labels, width)
        .into_iter()
        .map(line_to_preview)
        .collect()
}

fn line_to_preview(l: Line) -> ChitLineView {
    ChitLineView {
        text: l.text,
        centered: matches!(l.align, Align::Center),
        bold: l.bold,
        large: matches!(l.size, Size::Double),
    }
}

/// Flatten one cart line's modifiers + its own note (line order note + its
/// kitchen-only note, joined) into a [`KitchenSlipItem`]. A cook does not
/// care which of the cart's three lists a modification came from.
pub fn slip_item_for_cart_line(line: &crate::cart::CartLineView) -> KitchenSlipItem {
    let mut modifiers: Vec<String> = Vec::new();
    for a in &line.addons {
        modifiers.push(if a.qty > 1 {
            format!("{} x{}", a.name, a.qty)
        } else {
            a.name.clone()
        });
    }
    for o in &line.optionals {
        modifiers.push(o.name.clone());
    }
    // This LINE's own order note (also on the receipt) and its own
    // kitchen-only note (never on the receipt, local-only) — joined so
    // neither is silently dropped when both are set. The CART-level notes
    // are a different thing entirely and never reach here.
    let order_note = line
        .notes
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let kitchen_note = line
        .kitchen_note
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let note = match (order_note, kitchen_note) {
        (Some(o), Some(k)) => Some(format!("{o} — {k}")),
        (Some(o), None) => Some(o.to_string()),
        (None, Some(k)) => Some(k.to_string()),
        (None, None) => None,
    };
    KitchenSlipItem {
        item: line.name.clone(),
        qty: line.qty,
        size_label: line.size_label.clone(),
        modifiers,
        note,
        combo: None,
        recipe: Vec::new(),
        steps: Vec::new(),
    }
}

/// One cart line's dishes for the kitchen (C12): a plain line is one; a
/// combo is one per item — its own size, add-ons and note, the count for
/// the whole line — each tagged with the combo's name, so every station
/// sees its part and knows what it belongs to. The combo's own note and
/// kitchen note ride every one of its dishes.
pub fn slip_items_for_cart_line(
    line: &crate::cart::CartLineView,
    locale: &str,
) -> Vec<KitchenSlipItem> {
    if line.kind != crate::menu::KIND_COMBO {
        return vec![slip_item_for_cart_line(line)];
    }
    let tag = crate::i18n::tr(locale, "combo.in_combo").replace("{combo}", line.name.trim());
    let line_note = slip_item_for_cart_line(line).note;
    line.parts
        .iter()
        .map(|p| {
            let mut modifiers: Vec<String> = Vec::new();
            for a in &p.addons {
                modifiers.push(if a.qty > 1 {
                    format!("{} x{}", a.name, a.qty)
                } else {
                    a.name.clone()
                });
            }
            for o in &p.optionals {
                modifiers.push(o.name.clone());
            }
            let own = p.notes.as_deref().map(str::trim).filter(|s| !s.is_empty());
            let note = match (own, line_note.as_deref()) {
                (Some(o), Some(l)) => Some(format!("{o} — {l}")),
                (Some(o), None) => Some(o.to_string()),
                (None, Some(l)) => Some(l.to_string()),
                (None, None) => None,
            };
            KitchenSlipItem {
                item: p.item_name.clone(),
                qty: p.qty.max(1) * line.qty.max(1),
                size_label: p.size_label.clone(),
                modifiers,
                note,
                combo: Some(tag.clone()),
                recipe: Vec::new(),
                steps: Vec::new(),
            }
        })
        .collect()
}

/// A cart line as the round's single-dish chits (the fire/checkout print):
/// one per dish, a combo's items each tagged with it.
pub fn chits_for_cart_line(
    line: &crate::cart::CartLineView,
    table_label: Option<String>,
    ticket_ref: Option<String>,
    at: String,
    teller: Option<String>,
    locale: &str,
) -> Vec<KitchenChit> {
    // A fired round is a table's (or a bill's): dine in.
    let service_mode =
        (table_label.is_some() || ticket_ref.is_some()).then(|| "dine_in".to_string());
    slip_items_for_cart_line(line, locale)
        .into_iter()
        .map(|it| KitchenChit {
            item: it.item,
            qty: it.qty,
            size_label: it.size_label,
            modifiers: it.modifiers,
            note: it.note,
            table_label: table_label.clone(),
            ticket_ref: ticket_ref.clone(),
            at: at.clone(),
            teller: teller.clone(),
            combo: it.combo,
            service_mode: service_mode.clone(),
        })
        .collect()
}

/// Build a ONE-ITEM slip — the per-item print button. Still the same
/// layout as a whole-cart slip: the order note and the cart-level kitchen
/// note print once at the top, above this row's own note.
#[allow(
    clippy::too_many_arguments,
    reason = "every field a slip prints, named"
)]
pub fn slip_for_cart_line(
    line: &crate::cart::CartLineView,
    table_label: Option<String>,
    ticket_ref: Option<String>,
    at: String,
    teller: Option<String>,
    order_note: Option<String>,
    cart_kitchen_note: Option<String>,
    service_mode: Option<String>,
    locale: &str,
) -> KitchenSlip {
    KitchenSlip {
        service_mode,
        table_label,
        ticket_ref,
        at,
        teller,
        top_notes: top_notes(order_note, cart_kitchen_note),
        items: slip_items_for_cart_line(line, locale),
    }
}

/// The order note, then the cart-level kitchen note, blanks dropped — the
/// slip's top section, shared by the one-item and whole-cart builders.
pub fn top_notes(order_note: Option<String>, cart_kitchen_note: Option<String>) -> Vec<String> {
    [order_note, cart_kitchen_note]
        .into_iter()
        .flatten()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect()
}

/// Lay out a whole kitchen slip: heading, table, the top notes ONCE, then
/// every item with only its own note, one footer. Rendered as ONE document
/// — [`escpos_kitchen_slip`] cuts exactly once, at the very end, however
/// many items are on it.
pub fn kitchen_slip_layout(
    slip: &KitchenSlip,
    labels: &KitchenChitLabels,
    width: u32,
) -> Vec<Line> {
    let w = width.max(16) as usize;
    let mut out: Vec<Line> = Vec::new();

    out.push(Line {
        text: labels.heading.clone(),
        align: Align::Center,
        bold: true,
        size: Size::Normal,
    });
    if let Some(t) = slip.table_label.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line {
            text: format!("{} {}", labels.table, t.trim()),
            align: Align::Center,
            bold: true,
            size: Size::Double,
        });
    }
    if let Some(word) = service_word(
        slip.service_mode.as_deref(),
        &labels.pickup,
        &labels.dine_in,
    ) {
        out.push(Line {
            text: word.to_string(),
            align: Align::Center,
            bold: true,
            size: Size::Normal,
        });
    }
    out.push(Line::plain("-".repeat(w)));

    // The notes that apply to the WHOLE slip, once — above every item, never
    // repeated per row.
    let notes: Vec<&String> = slip
        .top_notes
        .iter()
        .filter(|n| !n.trim().is_empty())
        .collect();
    for n in &notes {
        out.push(Line {
            text: format!("{} {}", labels.note, n.trim()),
            align: Align::Left,
            bold: true,
            size: Size::Normal,
        });
    }
    if !notes.is_empty() {
        out.push(Line::plain("-".repeat(w)));
    }

    for (i, item) in slip.items.iter().enumerate() {
        if i > 0 {
            // Space, not a rule and never a cut — one continuous slip.
            out.push(Line::plain(""));
        }
        let name = match item
            .size_label
            .as_deref()
            .filter(|s| !s.trim().is_empty() && !crate::cart::is_one_size(s))
        {
            Some(sz) => format!("{} ({})", item.item.trim(), sz.trim()),
            None => item.item.trim().to_string(),
        };
        out.push(Line {
            text: format!("{}x {}", item.qty.max(1), name),
            align: Align::Left,
            bold: true,
            size: Size::Double,
        });
        if let Some(c) = item.combo.as_deref().filter(|s| !s.trim().is_empty()) {
            out.push(Line {
                text: format!("  » {}", c.trim()),
                align: Align::Left,
                bold: true,
                size: Size::Normal,
            });
        }
        for m in item.modifiers.iter().filter(|m| !m.trim().is_empty()) {
            out.push(Line::plain(format!("  - {}", m.trim())));
        }
        if let Some(n) = item.note.as_deref().filter(|s| !s.trim().is_empty()) {
            out.push(Line {
                text: format!("{} {}", labels.note, n.trim()),
                align: Align::Left,
                bold: false,
                size: Size::Normal,
            });
        }
        if !item.recipe.is_empty() {
            out.push(Line {
                text: labels.recipe.clone(),
                align: Align::Left,
                bold: true,
                size: Size::Normal,
            });
            for r in &item.recipe {
                out.push(Line::plain(format!("  • {}", r.trim())));
            }
        }
        if !item.steps.is_empty() {
            out.push(Line {
                text: labels.steps.clone(),
                align: Align::Left,
                bold: true,
                size: Size::Normal,
            });
            for (n, st) in item.steps.iter().enumerate() {
                out.push(Line::plain(format!("  {}. {}", n + 1, st.trim())));
            }
        }
    }

    out.push(Line::plain("-".repeat(w)));
    let foot = match slip.ticket_ref.as_deref().filter(|s| !s.trim().is_empty()) {
        Some(r) => format!("{}  {}", r.trim(), slip.at),
        None => slip.at.clone(),
    };
    out.push(Line::plain(foot));
    if let Some(by) = slip.teller.as_deref().filter(|s| !s.trim().is_empty()) {
        out.push(Line::plain(by.trim()));
    }
    out
}

/// Adapt the legacy single-dish [`KitchenChit`] (still built directly by the
/// host for the normal fire/checkout print) into a one-item [`KitchenSlip`]
/// — so it renders through the SAME raster path as every other kitchen
/// chit, instead of the old raw-text encoder that garbled Arabic.
pub fn slip_for_kitchen_chit(chit: &KitchenChit) -> KitchenSlip {
    KitchenSlip {
        table_label: chit.table_label.clone(),
        ticket_ref: chit.ticket_ref.clone(),
        at: chit.at.clone(),
        teller: chit.teller.clone(),
        top_notes: Vec::new(),
        service_mode: chit.service_mode.clone(),
        items: vec![KitchenSlipItem {
            item: chit.item.clone(),
            qty: chit.qty,
            size_label: chit.size_label.clone(),
            modifiers: chit.modifiers.clone(),
            note: chit.note.clone(),
            combo: chit.combo.clone(),
            recipe: Vec::new(),
            steps: Vec::new(),
        }],
    }
}

/// The slip's lines as the preview draws them — the same document.
pub fn kitchen_slip_preview(
    slip: &KitchenSlip,
    labels: &KitchenChitLabels,
    width: u32,
) -> Vec<ChitLineView> {
    kitchen_slip_layout(slip, labels, width)
        .into_iter()
        .map(line_to_preview)
        .collect()
}

/// One cart line's slip, ready to print and to preview: the printer bytes
/// (in the target printer's dialect), the same document as preview lines,
/// and where it goes.
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct CartLineChit {
    pub chit: KitchenSlip,
    pub preview: Vec<ChitLineView>,
    pub bytes: Vec<u8>,
    pub target: crate::kds::ChitPrinterTarget,
}

/// The WHOLE cart printed as ONE kitchen slip — one header, the order note
/// and the cart-level kitchen note once at the top, then every line with
/// only its own note, one continuous document (one cut, at the end).
#[cfg_attr(feature = "uniffi-ffi", derive(uniffi::Record))]
#[derive(Clone, Debug)]
pub struct CartKitchenChit {
    pub slip: KitchenSlip,
    /// The cart-level kitchen note, if any (never the order note, never the
    /// receipt) — surfaced separately so the host can clear it after print
    /// without re-deriving it from `slip.top_notes`.
    pub cart_note: Option<String>,
    pub bytes: Vec<u8>,
    pub preview: Vec<ChitLineView>,
}

/// Render a kitchen chit to printer bytes.
pub fn escpos_kitchen_chit(
    chit: &KitchenChit,
    labels: &KitchenChitLabels,
    width: u32,
    brand: PrinterBrand,
) -> Vec<u8> {
    encode_for(brand, &kitchen_chit_layout(chit, labels, width))
}

#[cfg(test)]
mod kitchen_chit_tests {
    use super::*;

    #[test]
    fn a_recipe_card_prints_the_ingredients_then_the_numbered_steps() {
        let slip = KitchenSlip {
            service_mode: None,
            table_label: None,
            ticket_ref: None,
            at: "09:12".into(),
            teller: None,
            top_notes: Vec::new(),
            items: vec![KitchenSlipItem {
                item: "Latte".into(),
                qty: 2,
                size_label: Some("Large".into()),
                modifiers: vec!["Oat milk".into()],
                note: None,
                combo: None,
                recipe: vec!["18 g Espresso".into(), "240 ml Oat milk".into()],
                steps: vec!["Pull the shot".into(), "Steam the milk — 65°C".into()],
            }],
        };
        let text: Vec<String> = kitchen_slip_layout(&slip, &labels(), 32)
            .into_iter()
            .map(|l| l.text)
            .collect();
        let at = |needle: &str| {
            text.iter()
                .position(|t| t == needle)
                .unwrap_or_else(|| panic!("{needle}: {text:#?}"))
        };
        assert!(at("Recipe:") < at("  • 18 g Espresso"));
        assert!(at("  • 240 ml Oat milk") < at("Steps:"));
        assert!(at("Steps:") < at("  1. Pull the shot"));
        assert!(at("  1. Pull the shot") < at("  2. Steam the milk — 65°C"));
    }

    #[test]
    fn an_ordinary_chit_prints_no_recipe_section() {
        let slip = slip_for_kitchen_chit(&chit());
        let text: Vec<String> = kitchen_slip_layout(&slip, &labels(), 32)
            .into_iter()
            .map(|l| l.text)
            .collect();
        assert!(
            !text.iter().any(|t| t == "Recipe:" || t == "Steps:"),
            "{text:#?}"
        );
    }

    #[test]
    fn a_chit_says_whether_it_leaves_in_a_bag_or_goes_to_a_table() {
        let mut c = chit();
        let text = |c: &KitchenChit| -> Vec<String> {
            kitchen_slip_layout(&slip_for_kitchen_chit(c), &labels(), 32)
                .into_iter()
                .map(|l| l.text)
                .collect()
        };
        c.service_mode = Some("dine_in".into());
        let t = text(&c);
        let at = |needle: &str| {
            t.iter()
                .position(|x| x == needle)
                .unwrap_or_else(|| panic!("{needle}: {t:?}"))
        };
        assert!(at("Table T4") < at("Dine in"), "under the table: {t:?}");
        c.service_mode = Some("takeaway".into());
        assert!(text(&c).contains(&"Pickup".to_string()));
        c.service_mode = None;
        assert!(!text(&c).iter().any(|x| x == "Pickup" || x == "Dine in"));
        // The legacy single-chit layout says it too.
        c.service_mode = Some("dine_in".into());
        assert!(kitchen_chit_layout(&c, &labels(), 32)
            .iter()
            .any(|l| l.text == "Dine in"));
    }

    fn labels() -> KitchenChitLabels {
        KitchenChitLabels {
            pickup: "Pickup".into(),
            dine_in: "Dine in".into(),
            heading: "KITCHEN".into(),
            table: "Table".into(),
            note: "NOTE:".into(),
            recipe: "Recipe:".into(),
            steps: "Steps:".into(),
        }
    }

    fn chit() -> KitchenChit {
        KitchenChit {
            service_mode: None,
            item: "Flat White".into(),
            qty: 2,
            size_label: Some("Large".into()),
            modifiers: vec!["Oat milk".into(), "No sugar".into()],
            note: Some("allergy: nuts".into()),
            table_label: Some("T4".into()),
            ticket_ref: Some("T-0412".into()),
            at: "19:42".into(),
            combo: None,
            teller: Some("Mona".into()),
        }
    }

    fn text_of(lines: &[Line]) -> Vec<String> {
        lines.iter().map(|l| l.text.clone()).collect()
    }

    #[test]
    fn a_chit_carries_no_money() {
        // The whole reason it is a different document. A cook cannot act on a
        // price, and a pass is not where a bill belongs.
        let lines = kitchen_chit_layout(&chit(), &labels(), 32);
        let all = text_of(&lines).join("\n");
        for money in ["EGP", ".00", "Total", "Subtotal", "Tax", "VAT"] {
            assert!(
                !all.contains(money),
                "a kitchen chit must not print {money}:\n{all}"
            );
        }
    }

    /// A cook chit is built from cart lines that ARE priced (addons, the
    /// line's own unit price) — this is the one place money
    /// sits right next to what gets printed, so it is the one place a price
    /// could leak through by accident. `kitchen_slip_layout` is the shared
    /// structure both the preview and the raster renderer
    /// ([`render::render_kitchen_chit`]) draw from — checking it here covers
    /// the per-item button, the whole-cart print, and (via
    /// [`slip_for_kitchen_chit`]) the normal fire/checkout chit too.
    #[test]
    fn a_kitchen_chit_never_carries_a_price_currency_or_logo() {
        let line = cart_line(); // unit 120.00, addons 5.00/9.00, total 360.00
        let built = slip_for_cart_line(
            &line,
            Some("T9".into()),
            Some("R-1".into()),
            "12:00".into(),
            Some("Ken".into()),
            None,
            None,
            None,
            "en",
        );
        let preview = kitchen_slip_preview(&built, &labels(), 32);
        let text = preview
            .iter()
            .map(|l| l.text.clone())
            .collect::<Vec<_>>()
            .join("\n");
        // Every money figure this line could possibly print, plus currency,
        // VAT and logo/QR/loyalty/promo markers — none belong on a chit.
        for forbidden in [
            "EGP", "$", "5.00", "9.00", "120.00", "360.00", "Total", "Subtotal", "VAT", "Tax",
            "Discount", "QR", "logo", "loyalty", "points", "promo",
        ] {
            assert!(
                !text.to_lowercase().contains(&forbidden.to_lowercase()),
                "a kitchen chit must never show {forbidden:?}:\n{text}"
            );
        }
        // Preview and print are the SAME document, structurally — both come
        // from `kitchen_slip_layout`. The actual bytes are rasterized
        // ([`render::render_kitchen_chit`]), not tested at this layer.

        // Allowed content IS present: item, size, modifiers, qty, note,
        // table, ticket ref, time, teller — this is what a chit is FOR.
        for allowed in [
            "Burger",
            "Double",
            "Cheese",
            "well done",
            "T9",
            "R-1",
            "12:00",
            "Ken",
        ] {
            assert!(text.contains(allowed), "missing {allowed:?}:\n{text}");
        }
    }

    #[test]
    fn the_table_is_the_biggest_thing_on_it() {
        // Read from across a pass, upside down, in a hurry.
        let lines = kitchen_chit_layout(&chit(), &labels(), 32);
        let table = lines
            .iter()
            .find(|l| l.text.contains("T4"))
            .expect("the table is printed");
        assert_eq!(table.size, Size::Double);
        assert!(table.bold);
    }

    #[test]
    fn the_count_comes_before_the_name() {
        // A cook scanning a rail reads the left edge first, and the number is
        // what decides how many pans come out.
        let lines = kitchen_chit_layout(&chit(), &labels(), 32);
        let item = lines
            .iter()
            .find(|l| l.text.contains("Flat White"))
            .expect("the item is printed");
        assert!(
            item.text.starts_with("2x "),
            "expected the count first, got {:?}",
            item.text
        );
        assert!(
            item.text.contains("(Large)"),
            "the size rides with the name"
        );
        assert_eq!(item.size, Size::Double);
    }

    #[test]
    fn every_modification_is_printed() {
        let lines = kitchen_chit_layout(&chit(), &labels(), 32);
        let all = text_of(&lines).join("\n");
        assert!(all.contains("Oat milk"));
        assert!(all.contains("No sugar"));
        // A note is not a modifier and must not be lost among them.
        assert!(all.contains("allergy: nuts"));
    }

    #[test]
    fn the_thin_case_still_reads() {
        // No table, no note, no ref, no size — a counter sale of one thing.
        let bare = KitchenChit {
            service_mode: None,
            item: "Espresso".into(),
            qty: 1,
            size_label: None,
            modifiers: vec![],
            note: None,
            table_label: None,
            ticket_ref: None,
            at: "19:42".into(),
            combo: None,
            teller: None,
        };
        let lines = kitchen_chit_layout(&bare, &labels(), 32);
        let all = text_of(&lines).join("\n");
        assert!(all.contains("1x Espresso"));
        assert!(all.contains("19:42"));
        assert!(
            !all.contains("Table"),
            "no table line when there is no table"
        );
        assert!(!all.contains("NOTE:"), "no note line when there is no note");
    }

    #[test]
    fn blank_modifiers_and_whitespace_are_dropped() {
        // A trimmed-to-nothing modifier is a blank line on a pass.
        let mut c = chit();
        c.modifiers = vec!["  ".into(), "Extra hot".into(), "".into()];
        c.note = Some("   ".into());
        let lines = kitchen_chit_layout(&c, &labels(), 32);
        let mods: Vec<_> = lines
            .iter()
            .filter(|l| l.text.starts_with("  - "))
            .collect();
        assert_eq!(mods.len(), 1, "only the real modifier survives");
        assert!(!text_of(&lines).join("\n").contains("NOTE:"));
    }

    fn cart_line() -> crate::cart::CartLineView {
        use crate::cart::{CartAddonView, CartOptionalView};
        crate::cart::CartLineView {
            key: "k1".into(),
            item_id: "item-1".into(),
            name: "Burger".into(),
            size_label: Some("Double".into()),
            addons: vec![
                CartAddonView {
                    addon_item_id: "a1".into(),
                    name: "Cheese".into(),
                    qty: 2,
                    price_modifier_minor: 500,
                    dose: None,
                },
                CartAddonView {
                    addon_item_id: "a2".into(),
                    name: "Bacon".into(),
                    qty: 1,
                    price_modifier_minor: 900,
                    dose: None,
                },
            ],
            optionals: vec![CartOptionalView {
                optional_field_id: "o1".into(),
                name: "No onions".into(),
                price_minor: 0,
            }],
            notes: Some("well done".into()),
            unit_price_minor: 12_000,
            qty: 3,
            line_total_minor: 36_000,
            kitchen_note: None,
            staff_drink: None,
            kind: "item".into(),
            parts: vec![],
            deal_cut_minor: 0,
            deal_name: None,
            dine_in: None,
        }
    }

    #[test]
    fn a_single_cart_line_chit_carries_the_whole_dish() {
        let slip = slip_for_cart_line(
            &cart_line(),
            Some("T7".into()),
            Some("R-9".into()),
            "13:05".into(),
            Some("Sara".into()),
            None,
            None,
            None,
            "en",
        );
        assert_eq!(slip.items.len(), 1);
        let item = &slip.items[0];
        assert_eq!(item.item, "Burger");
        assert_eq!(item.qty, 3);
        assert_eq!(
            item.modifiers,
            vec!["Cheese x2".to_string(), "Bacon".into(), "No onions".into()]
        );
        let lines = kitchen_slip_preview(&slip, &labels(), 32);
        let all: Vec<String> = lines.iter().map(|l| l.text.clone()).collect();
        let joined = all.join("\n");
        let item_line = lines
            .iter()
            .find(|l| l.text == "3x Burger (Double)")
            .expect("item line");
        assert!(
            item_line.large && item_line.bold,
            "the dish prints big:\n{joined}"
        );
        for want in [
            "KITCHEN",
            "Table T7",
            "  - Cheese x2",
            "  - Bacon",
            "  - No onions",
            "NOTE: well done",
            "R-9  13:05",
            "Sara",
        ] {
            assert!(all.iter().any(|l| l == want), "missing {want:?}:\n{joined}");
        }
        assert!(
            !joined.contains("120") && !joined.contains("360"),
            "no money on a chit:\n{joined}"
        );
        // The preview is the printed document, line for line.
        assert_eq!(all, text_of(&kitchen_slip_layout(&slip, &labels(), 32)));
    }

    #[test]
    fn a_counter_cart_line_chit_has_no_table() {
        let mut line = cart_line();
        line.notes = None;
        let slip = slip_for_cart_line(
            &line,
            None,
            None,
            "13:05".into(),
            None,
            None,
            None,
            None,
            "en",
        );
        let joined = text_of(&kitchen_slip_layout(&slip, &labels(), 32)).join("\n");
        assert!(!joined.contains("Table"));
        assert!(!joined.contains("NOTE:"));
        assert!(joined.contains("3x Burger (Double)"));
    }

    /// Notes inherit downward: the order note and the cart-level kitchen
    /// note print ONCE at the top of the slip — never repeated per item —
    /// and each item still shows only its OWN note below it. A single row
    /// printed on its own gets the exact same layout.
    #[test]
    fn cart_and_order_notes_print_once_at_the_top_above_each_items_own_note() {
        let slip = slip_for_cart_line(
            &cart_line(), // its own note: "well done"
            Some("T7".into()),
            Some("R-9".into()),
            "13:05".into(),
            Some("Sara".into()),
            Some("Birthday — bring the cake last".into()), // the ORDER note
            Some("rush this table".into()),                // the CART-level kitchen note
            None,
            "en",
        );
        assert_eq!(
            slip.top_notes,
            vec![
                "Birthday — bring the cake last".to_string(),
                "rush this table".to_string()
            ],
            "order note first, then the cart-level kitchen note"
        );
        let lines = text_of(&kitchen_slip_layout(&slip, &labels(), 32));
        let top_idx = lines
            .iter()
            .position(|l| l.contains("Birthday"))
            .expect("order note at the top");
        let cart_idx = lines
            .iter()
            .position(|l| l.contains("rush this table"))
            .expect("cart note at the top");
        let item_idx = lines
            .iter()
            .position(|l| l.starts_with("3x Burger"))
            .expect("the item");
        let own_note_idx = lines
            .iter()
            .position(|l| l.contains("well done"))
            .expect("the row's own note");
        assert!(
            top_idx < item_idx && cart_idx < item_idx,
            "both top notes come before the item:\n{lines:?}"
        );
        assert!(
            own_note_idx > item_idx,
            "the row's own note comes AFTER the item, not among the top notes:\n{lines:?}"
        );
        // Each top note appears exactly once — never repeated per item.
        assert_eq!(lines.iter().filter(|l| l.contains("Birthday")).count(), 1);
        assert_eq!(
            lines
                .iter()
                .filter(|l| l.contains("rush this table"))
                .count(),
            1
        );
    }

    /// A whole-cart slip with NO cart-level or order note has no top
    /// section at all — each item still shows only its own note.
    #[test]
    fn a_multi_item_slip_shows_only_each_items_own_note_with_no_top_notes() {
        let mut second = cart_line();
        second.key = "k2".into();
        second.name = "Fries".into();
        second.notes = None;
        second.kitchen_note = Some("extra crispy".into());
        let slip = KitchenSlip {
            service_mode: None,
            table_label: Some("T2".into()),
            ticket_ref: None,
            at: "14:00".into(),
            teller: None,
            top_notes: top_notes(None, None),
            items: vec![
                slip_item_for_cart_line(&cart_line()),
                slip_item_for_cart_line(&second),
            ],
        };
        assert!(slip.top_notes.is_empty());
        let lines = text_of(&kitchen_slip_layout(&slip, &labels(), 32));
        assert!(
            lines.iter().any(|l| l.contains("well done")),
            "Burger's own note"
        );
        assert!(
            lines.iter().any(|l| l.contains("extra crispy")),
            "Fries' own note"
        );
        // Neither item's note leaks onto the other.
        let burger_idx = lines
            .iter()
            .position(|l| l.starts_with("3x Burger"))
            .unwrap();
        let fries_idx = lines
            .iter()
            .position(|l| l.starts_with("3x Fries"))
            .unwrap();
        let well_done_idx = lines.iter().position(|l| l.contains("well done")).unwrap();
        let crispy_idx = lines
            .iter()
            .position(|l| l.contains("extra crispy"))
            .unwrap();
        assert!(
            burger_idx < well_done_idx && well_done_idx < fries_idx,
            "{lines:?}"
        );
        assert!(fries_idx < crispy_idx, "{lines:?}");
    }

    /// A whole-cart slip is ONE continuous document: no rule/divider marks a
    /// cut between items, only the single one at the very end of the slip.
    #[test]
    fn a_multi_item_slip_has_exactly_one_closing_rule_no_cut_between_items() {
        let mut second = cart_line();
        second.key = "k2".into();
        second.name = "Fries".into();
        let slip = KitchenSlip {
            service_mode: None,
            table_label: Some("T2".into()),
            ticket_ref: Some("R-1".into()),
            at: "14:00".into(),
            teller: None,
            top_notes: vec![],
            items: vec![
                slip_item_for_cart_line(&cart_line()),
                slip_item_for_cart_line(&second),
            ],
        };
        let lines = kitchen_slip_layout(&slip, &labels(), 32);
        // Exactly two rules: under the header, and the closing one before
        // the footer — none between the two items.
        let rule_count = lines
            .iter()
            .filter(|l| l.text.starts_with('-') && l.text.chars().all(|c| c == '-'))
            .count();
        assert_eq!(rule_count, 2, "{lines:?}");
    }
}
