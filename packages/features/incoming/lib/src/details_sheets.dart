import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show LinkedCustomerRow, RefusedBillNotice, afterPaymentWord;
import 'package:feature_incoming/src/incoming_provider.dart'
    show incomingProvider;
import 'package:feature_incoming/src/online_segment.dart'
    show onlinePaysLabel, wasWithLabel;
import 'package:feature_incoming/src/widgets.dart'
    show ticketStatusOf, ticketTone;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

// Shared "what's actually in this order" surface for the Orders channel.
// Both the Open-tickets tab (real TicketView.lines) and the Delivery tab
// (the delivery order's lines + money breakdown + context) route through
// the SAME layout: a context header, a line-items card, and a totals
// block. Read-only — the settle / lifecycle actions live on the cards +
// the CheckoutDrawer. Port of the natives' OrderDetailsSheet.kt.

// Native metrics (OrderDetailsSheet.kt) kept verbatim.

/// Qty badge vertical inset (natives: 3.dp).
const double _qtyBadgeVPad = 3;

/// Context-chip vertical inset (natives: 6.dp).
const double _contextChipVPad = 6;

/// Delivery-notes inset vertical padding (natives: 7–8.dp band).
const double _noteVPad = 7;

/// Grand-total figure size (natives: 20.sp Black).
const double _totalSize = 20;

/// Ticket details — the covering + table/guests context, the real line
/// items (qty × name, size, modifiers, per-line price), and the total.
/// Rendered as the body of a LARGE MadarSheet; an optional [footer] (e.g.
/// the Settle CTA) pins under the scrolling details.
class TicketDetailsSheet extends ConsumerWidget {
  const TicketDetailsSheet({
    required this.ticket,
    this.footer,
    this.tableLabel,
    super.key,
  });

  final TicketView ticket;

  /// The table's name from the floor ("T5"); the raw id never reaches a
  /// person.
  final String? tableLabel;

  /// Pinned CTA under the details (stays on screen while details scroll).
  final Widget? footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String tr(String key) => bridge.tr(key: key);
    final locale = MadarFormat.localeOf(context);
    String money(int minor) =>
        MadarFormat.money(minor, currency: currency, locale: locale);
    final ctx = <(String, String)>[
      // Who took the table — the waiter who opened the ticket.
      if (ticket.waiterName case final w? when w.isNotEmpty)
        ('fork.knife', '${tr('order.waiter')}: $w'),
      if (ticket.customerName case final name? when name.isNotEmpty)
        ('person.fill', name),
      if (tableLabel case final table? when table.isNotEmpty)
        (
          'square.grid.2x2',
          '${tr('order.table')} ${MadarFormat.isolate(table)}',
        ),
      if (ticket.guestCount case final covers? when covers > 0)
        ('person.2.fill', '$covers ${tr('waiter.covers')}'),
    ];
    return _SheetScaffold(
      footer: footer,
      children: [
        // Stacked header — ticket ref title + status/queued chips below.
        _SheetHeader(
          icon: 'doc.text',
          title: ticket.ticketRef ?? tr('waiter.ticket'),
          chips: [
            MadarStatusPill(
              MadarStatus(
                tr('ticket.status.${ticketStatusOf(ticket)}'),
                tone: ticketTone(ticketStatusOf(ticket)),
              ),
            ),
            if (afterPaymentWord(
                  bridge,
                  ticket,
                  atTable: ticket.tableId != null,
                )
                case final late?)
              MadarStatusPill(
                MadarStatus(
                  late,
                  tone: MadarTone.warning,
                  glyph: MadarGlyph.receipt,
                ),
              ),
            if (ticket.queuedOffline)
              StatusChip(
                label: tr('waiter.queued'),
                tone: ChipTone.warning,
                icon: 'tray.and.arrow.up',
              ),
          ],
        ),
        if (ticket.refused != null)
          RefusedBillNotice(
            ticket: ticket,
            onChanged: (_) => unawaited(
              ref.read(incomingProvider.notifier).loadOpenTickets(),
            ),
          ),
        // Context chips — waiter / customer / table / covers, when present.
        if (ctx.isNotEmpty)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final (icon, label) in ctx)
                _ContextChip(icon: icon, label: label),
            ],
          ),
        // The customer the bill is for, when one is known on this till.
        if (ticket.customerId case final customerId?)
          LinkedCustomerRow(customerId: customerId),
        // Line items card — the real ticket lines. Voided lines strike.
        OrderLinesCard(lines: ticket.lines, currency: currency, tr: tr),
        // Totals — the server's priced bill, line by line, ending on the
        // figure Charge takes. A fire the server has not priced yet shows its
        // subtotal, and says it is one.
        if (ticket.bill case final bill?)
          TotalsBlock(
            rows: [
              (tr('order.subtotal'), money(bill.subtotalMinor)),
              if (bill.discountMinor > 0)
                (tr('order.discount'), money(-bill.discountMinor)),
              if (bill.serviceChargeMinor > 0)
                (tr('order.service_charge'), money(bill.serviceChargeMinor)),
              if (bill.taxMinor > 0)
                (
                  bill.taxInclusive
                      ? tr('charge.vat_included')
                      : tr('order.tax'),
                  money(bill.taxMinor),
                ),
            ],
            totalMinor: bill.totalMinor,
            currency: currency,
            totalLabel: tr('order.total'),
          )
        else
          TotalsBlock(
            rows: const [],
            totalMinor: ticket.subtotalMinor,
            currency: currency,
            totalLabel: tr('order.subtotal'),
          ),
      ],
    );
  }
}

/// Delivery details — customer/address/channel context, the warning-tinted
/// delivery instructions, the real priced lines (frozen cart snapshot,
/// SAME card tickets use), and the full money breakdown. An optional
/// [footer] (e.g. the Finalize CTA) pins under the scrolling details.
class DeliveryDetailsSheet extends ConsumerWidget {
  const DeliveryDetailsSheet({required this.order, this.footer, super.key});

  final DeliveryOrderView order;

  /// Pinned CTA under the details (stays on screen while details scroll).
  final Widget? footer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    String tr(String key) => bridge.tr(key: key);
    final o = order;
    final address = o.address;
    final paysBy = onlinePaysLabel(bridge, o);
    return _SheetScaffold(
      footer: footer,
      children: [
        // Stacked header — icon tile + ref title on one row, the status +
        // channel chips on their own row below, so nothing squishes on a
        // narrow sheet.
        _SheetHeader(
          icon: 'bicycle',
          title: o.number ?? o.orderRef ?? tr('delivery.title'),
          chips: [
            StatusChip(
              label: tr('delivery.status.${o.status}'),
              tone: deliveryStatusTone(o.status),
            ),
            StatusChip(label: tr('delivery.${o.channel}'), icon: 'bag.fill'),
            if (o.byPhone ?? false)
              StatusChip(label: tr('phone_order.badge'), icon: 'phone.fill'),
            if (o.zoneName case final zone?)
              StatusChip(label: zone, icon: 'mappin.and.ellipse'),
            if (wasWithLabel(bridge, o) case final was?)
              StatusChip(label: was, tone: ChipTone.warning, icon: 'bicycle'),
          ],
        ),
        // Customer hero — leading tile + name/phone, the total as the hero
        // in a tinted ink block on the trailing edge (matches the card).
        _CustomerHero(
          name: o.customerName,
          phone: o.customerPhone,
          totalMinor: o.totalMinor,
          currency: currency,
        ),
        // Whose order it is. The hero above stays the SNAPSHOT — the name and
        // number the driver calls and the receipt prints; when the order was
        // placed for someone else, this row says by whom.
        if (o.customerId case final customerId?)
          LinkedCustomerRow(
            customerId: customerId,
            orderedFor: o.contactOverride
                ? '${o.customerName} · ${MadarFormat.ltr(o.customerPhone)}'
                : null,
          ),
        // Address + payment context (only the rows that carry data).
        if ((address != null && address.isNotEmpty) || paysBy != null)
          MadarCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                if (address != null && address.isNotEmpty)
                  _DetailRow(
                    icon: 'mappin.and.ellipse',
                    label: _stripColon(tr('receipt.address')),
                    value: MadarFormat.isolate(address),
                  ),
                if (paysBy != null)
                  _DetailRow(
                    icon: 'creditcard',
                    label: tr('order.payment_method'),
                    value: paysBy,
                  ),
              ],
            ),
          ),
        // Customer delivery instructions — warning-tinted, can't be missed.
        if (o.deliveryNotes case final note? when note.isNotEmpty)
          DeliveryNoteInset(note: note),
        // Line items — through the SAME card tickets use.
        OrderLinesCard(lines: o.lines, currency: currency, tr: tr),
        // Money breakdown — the delivery projection gives a full total.
        TotalsBlock(
          rows: [
            (
              tr('order.subtotal'),
              MadarFormat.money(
                o.subtotalMinor,
                currency: currency,
                locale: MadarFormat.localeOf(context),
              ),
            ),
            if (o.discountMinor > 0)
              (
                tr('order.discount'),
                MadarFormat.money(
                  -o.discountMinor,
                  currency: currency,
                  locale: MadarFormat.localeOf(context),
                ),
              ),
            if (o.deliveryFeeMinor > 0)
              (
                tr('receipt.delivery_fee'),
                MadarFormat.money(
                  o.deliveryFeeMinor,
                  currency: currency,
                  locale: MadarFormat.localeOf(context),
                ),
              ),
            // The tax the total holds (CUST-D8), worded as a table bill's:
            // on top of the rows above, or "included" inside the prices.
            if (o.taxMinor > 0)
              (
                o.taxInclusive ? tr('charge.vat_included') : tr('order.tax'),
                MadarFormat.money(
                  o.taxMinor,
                  currency: currency,
                  locale: MadarFormat.localeOf(context),
                ),
              ),
          ],
          totalMinor: o.totalMinor,
          currency: currency,
          totalLabel: tr('order.total'),
        ),
      ],
    );
  }
}

/// A clean stacked sheet header: an accent icon tile + a bold title on the
/// top row, then the status/channel chips wrapped on their own row — so a
/// long ref and several chips never squish together on a narrow sheet.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.icon,
    required this.title,
    required this.chips,
  });

  final String icon;
  final String title;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: Space.sm,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.accentBg,
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: MadarIcon(icon, tint: colors.accent, size: IconSize.xl),
            ),
            Expanded(
              child: MadarClippedText(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MadarType.h2.copyWith(color: colors.textPrimary),
              ),
            ),
          ],
        ),
        if (chips.isNotEmpty) ...[
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: chips),
        ],
      ],
    );
  }
}

/// The delivery customer hero — leading person tile, name + phone, and the
/// order total as the hero figure in a tinted ink block on the trailing
/// edge. Mirrors the delivery card so the sheet feels like its expansion.
class _CustomerHero extends StatelessWidget {
  const _CustomerHero({
    required this.name,
    required this.phone,
    required this.totalMinor,
    required this.currency,
  });

  final String name;
  final String phone;
  final int totalMinor;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return MadarCard(
      child: Row(
        spacing: Space.sm,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surfaceAlt,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: MadarIcon(
              'person.fill',
              tint: colors.textSecondary,
              size: IconSize.lg,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs / 2,
              children: [
                MadarClippedText(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.title.copyWith(color: colors.textPrimary),
                ),
                if (phone.isNotEmpty)
                  Text(
                    phone,
                    textDirection: TextDirection.ltr,
                    style: MadarType.label.copyWith(
                      fontWeight: FontWeight.w500,
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.md,
              vertical: Space.sm,
            ),
            decoration: BoxDecoration(
              color: colors.accentBg,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: MoneyText(
              totalMinor,
              currency: currency,
              style: MadarType.money.copyWith(
                fontSize: _totalSize,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The common sheet body: the details scroll, an optional footer pins.
class _SheetScaffold extends StatelessWidget {
  const _SheetScaffold({required this.children, this.footer});

  final List<Widget> children;
  final Widget? footer;

  /// Under this height (a tablet with its keyboard up) a pinned footer would
  /// not fit: it scrolls with the rest.
  static const double _short = 360;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final pinned = c.maxHeight >= _short;
      final foot = footer;
      return Column(
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsetsDirectional.all(Space.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [...children, if (!pinned && foot != null) foot],
              ),
            ),
          ),
          if (pinned && foot != null)
            Padding(
              padding: const EdgeInsetsDirectional.all(Space.lg),
              child: foot,
            ),
        ],
      );
    },
  );
}

/// Warning-tinted delivery-instructions inset ("leave at door", "call on
/// arrival") — fulfillment-critical text the dispatcher can't miss.
class DeliveryNoteInset extends StatelessWidget {
  const DeliveryNoteInset({required this.note, super.key});

  final String note;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.sm,
        vertical: _noteVPad,
      ),
      decoration: BoxDecoration(
        color: colors.warningBg,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.xs,
        children: [
          MadarIcon('text.bubble', tint: colors.warning, size: IconSize.sm),
          Expanded(
            child: Text(
              MadarFormat.isolate(note),
              style: MadarType.label.copyWith(
                fontWeight: FontWeight.w500,
                color: colors.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Line-items card — one row per [TicketLineView]: `qty× name`, size +
/// modifiers under it, and the per-line price on the trailing edge. Voided
/// lines strike through.
class OrderLinesCard extends StatelessWidget {
  const OrderLinesCard({
    required this.lines,
    required this.currency,
    required this.tr,
    super.key,
  });

  final List<TicketLineView> lines;
  final String currency;
  final String Function(String key) tr;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return MadarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            tr('queue.col_items'),
            style: MadarType.title.copyWith(color: colors.textPrimary),
          ),
          if (lines.isEmpty)
            Text(
              tr('order.cart_empty'),
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            )
          else
            for (final line in lines)
              _OrderLineRow(line: line, currency: currency),
        ],
      ),
    );
  }
}

/// A single order line — qty badge + name (+ size / modifiers) + total.
class _OrderLineRow extends StatelessWidget {
  const _OrderLineRow({required this.line, required this.currency});

  final TicketLineView line;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final strike = line.voided ? TextDecoration.lineThrough : null;
    final nameColor = line.voided ? colors.textMuted : colors.textPrimary;
    final size = line.sizeLabel;
    final detail = <String>[
      if (size != null && size.isNotEmpty) size,
      ...line.modifiers,
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        // Qty badge — ink pill so the count reads at a glance.
        Container(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.sm,
            vertical: _qtyBadgeVPad,
          ),
          decoration: BoxDecoration(
            color: colors.accentBg,
            borderRadius: BorderRadius.circular(Radii.xs),
          ),
          child: Text(
            MadarFormat.times(line.qty),
            style: MadarType.bodySm.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.accent,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs / 2,
            children: [
              Text(
                line.name,
                style: MadarType.body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: nameColor,
                  decoration: strike,
                ),
              ),
              // Size + modifiers as a light secondary line.
              if (detail.isNotEmpty)
                Text(
                  detail.join(' · '),
                  style: MadarType.label.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.textSecondary,
                    decoration: strike,
                  ),
                ),
              if (line.note case final note? when note.trim().isNotEmpty)
                Text(
                  note.trim(),
                  style: MadarType.label.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.warning,
                    decoration: strike,
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(top: Space.xs / 2),
          child: MoneyText(
            line.lineTotalMinor,
            currency: currency,
            style: MadarType.money,
            color: nameColor,
          ),
        ),
      ],
    );
  }
}

/// Totals block — light muted breakdown rows above a ink-tinted grand
/// total (the hero figure), matching the CheckoutDrawer's summary card.
class TotalsBlock extends StatelessWidget {
  const TotalsBlock({
    required this.rows,
    required this.totalMinor,
    required this.currency,
    required this.totalLabel,
    super.key,
  });

  /// (label, formatted value) breakdown rows above the total.
  final List<(String, String)> rows;
  final int totalMinor;
  final String currency;
  final String totalLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return MadarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          for (final (label, value) in rows)
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: MadarType.bodySm.copyWith(
                      fontWeight: FontWeight.w500,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
                Text(
                  value,
                  textDirection: TextDirection.ltr,
                  style: MadarType.bodySm.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(top: Space.xs),
            child: Container(
              padding: const EdgeInsetsDirectional.all(Space.md),
              decoration: BoxDecoration(
                color: colors.accentBg,
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      totalLabel,
                      style: MadarType.body.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.accent,
                      ),
                    ),
                  ),
                  MoneyText(
                    totalMinor,
                    currency: currency,
                    style: MadarType.money.copyWith(
                      fontSize: _totalSize,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled context row — leading icon + label + end-aligned value.
class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final String icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Row(
      spacing: Space.sm,
      children: [
        MadarIcon(icon, tint: colors.textMuted),
        Text(label, style: MadarType.label.copyWith(color: colors.textMuted)),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: MadarType.bodySm.copyWith(
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

/// A pill of context (waiter / customer / table / covers) with an icon.
class _ContextChip extends StatelessWidget {
  const _ContextChip({required this.icon, required this.label});

  final String icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: Space.md,
        vertical: _contextChipVPad,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(Radii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          MadarIcon(icon, tint: colors.textSecondary, size: IconSize.sm),
          Text(
            label,
            style: MadarType.label.copyWith(color: colors.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// Ticket status → chip tone (ready → success, queued → warning, settled →
/// neutral, else accent) — the natives' ticketStatusTone.
ChipTone ticketStatusTone(String status) => switch (status) {
  'ready' => ChipTone.success,
  'queued' => ChipTone.warning,
  'settled' => ChipTone.neutral,
  _ => ChipTone.accent,
};

/// Delivery status → chip tone for the DETAILS sheet (the natives'
/// deliveryDetailTone).
ChipTone deliveryStatusTone(String status) => switch (status) {
  'ready' || 'delivered' => ChipTone.success,
  'preparing' => ChipTone.warning,
  'cancelled' || 'rejected' => ChipTone.danger,
  _ => ChipTone.accent,
};

/// "Address:" → "Address" (the natives' removeSuffix(":")).
String _stripColon(String label) =>
    label.endsWith(':') ? label.substring(0, label.length - 1) : label;
