/// The sale — the settled order opened from the Orders table.
///
/// [SalePanel] is the one body, in the pane beside the table on a wide page
/// and inside [SaleScreen] where it is pushed: a header (the sale, and when,
/// what, who and how it was paid), the lines as rows, the totals under them,
/// what was already given back, and the actions — Reprint, Preview, Add
/// points, and Void and Refund as buttons you can see. They used to live
/// behind a ⋯ tile that scrolled away with the header.
///
/// A REFUND IS NOT A VOID, and the two sheets say so: a void corrects a
/// mistake, the sale is removed as if it never happened; a refund returns
/// money already taken and the sale stands. When one does not apply the
/// button is disabled and the reason is written under it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_history/src/approval_sheet.dart';
import 'package:feature_history/src/history_provider.dart';
import 'package:feature_history/src/history_strings.dart';
import 'package:feature_history/src/orders_table.dart';
import 'package:feature_history/src/widgets.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The void and refund sheets' width cap.
const double _sheetMaxWidth = 520;

/// "Other" says nothing by itself.
const UiText _noteForOther = UiText.key('err.note_for_other');

/// "19:31 · Dine-in · Sara · Cash" — the facts under a sale's title. A sale
/// whose server was picked at checkout names them ("Served by Mona"), as its
/// receipt does, in place of whoever was signed in.
String _saleMeta(MadarBridge bridge, OrderSummaryView o) => [
  MadarFormat.isolate(bridge.formatStamp(rfc3339: o.createdAt)),
  if (o.orderRef case final ref?) ltrIsland(ref),
  orderTypeLabel(bridge, o.orderType),
  if (o.soldByName case final by?)
    '${bridge.tr(key: 'receipt.served_by')} $by'
  else
    ?o.tellerName,
  bridge.paymentMethodLabel(code: o.paymentLabel),
  ?o.customerName,
].join(' · ');

/// Why neither Void nor Refund applies to [o], in words — or null when they
/// do. The one refusal the till cannot see ahead (a closed till) comes back
/// from the server and lands in the sheet's banner.
String? _blocked(MadarBridge bridge, OrderSummaryView o) =>
    switch (SaleState.of(o)) {
      SaleState.voided => historyTr(bridge, 'history.void_cannot_voided'),
      SaleState.failed => historyTr(bridge, 'history.void_cannot_failed'),
      // Waiting to be sent: its void waits behind it.
      SaleState.queued || null => null,
    };

/// The sale, as a body: fills whatever the host gives it. [onClose] draws a
/// close tile in the pane's header; a pushed [SaleScreen] has its own back.
class SalePanel extends ConsumerWidget {
  /// Creates the panel for [order]; its detail comes from [historyProvider].
  const SalePanel({
    required this.order,
    this.onClose,
    this.header = true,
    super.key,
  });

  /// The selected row.
  final OrderSummaryView order;

  /// Closes the pane.
  final VoidCallback? onClose;

  /// Draw the panel's own header. Off inside [SaleScreen], whose page header
  /// already names the sale.
  final bool header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final detail = ref.watch(historyProvider.select((s) => s.detail));
    final receipt = ref.watch(historyProvider.select((s) => s.receipt));
    final refunds = ref.watch(historyProvider.select((s) => s.refunds));
    final loading = ref.watch(historyProvider.select((s) => s.detailLoading));
    final session = ref.watch(shellProvider.select((s) => s.session));
    final currency = session?.currencyCode ?? '';
    final o = order;
    final state = SaleState.of(o);
    String t(String key) => historyTr(bridge, key);

    Widget note(MadarStatus status, String text) => Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: Space.card),
      child: Row(
        spacing: Space.md,
        children: [
          MadarStatusPill(status),
          Expanded(
            child: Text(
              text,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              Space.card,
              Space.md,
              Space.md,
              0,
            ),
            child: MadarHeader(
              title: saleTitle(bridge, o),
              subtitle: _saleMeta(bridge, o),
              actions: [
                if (onClose != null)
                  MadarHeaderAction(
                    glyph: MadarGlyph.close,
                    tooltip: t('common.close'),
                    onTap: onClose!,
                  ),
              ],
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.only(
              top: Space.lg,
              bottom: Space.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                if (!header)
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: Space.card,
                    ),
                    child: Text(
                      _saleMeta(bridge, o),
                      style: MadarType.bodySm.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                if (state != null)
                  note(orderStatus(bridge, o), state.hint(bridge)),
                // Always on the sale, even beside a state, because this is
                // the screen somebody opens to find out what happened to it.
                if (o.priceFlagged)
                  note(
                    MadarStatus(
                      t('history.price_flagged'),
                      tone: MadarTone.warning,
                      glyph: MadarGlyph.percent,
                    ),
                    t('history.price_flagged_hint'),
                  ),
                if (loading)
                  const Padding(
                    padding: EdgeInsetsDirectional.symmetric(
                      horizontal: Space.card,
                    ),
                    child: SkeletonList(count: 3),
                  )
                else if (detail != null && detail.lines.isNotEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const MadarHairline.row(),
                      for (final line in detail.lines) ...[
                        // A combo's items sit indented under it (C12); the
                        // combo's own row carries their total.
                        Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: line.kind == 'combo_part' ? Space.xl : 0,
                          ),
                          child: MadarListRow.bill(
                            title:
                                '${MadarFormat.times(line.qty)} ${line.name}',
                            meta: _mods(line, bridge, currency),
                            minor: line.lineTotalMinor,
                            currency: currency,
                            chevron: false,
                          ),
                        ),
                        const MadarHairline.row(),
                      ],
                    ],
                  ),
                Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: Space.card,
                  ),
                  child: _Totals(
                    order: o,
                    detail: detail,
                    receipt: receipt,
                    currency: currency,
                    bridge: bridge,
                  ),
                ),
                _SaleCustomer(key: ValueKey(o.id), order: o),
                // What has already gone back, before anything is offered
                // about giving more back.
                if (refunds != null && refunds.refundedMinor > 0)
                  _Refunded(order: o, refunds: refunds, currency: currency),
              ],
            ),
          ),
        ),
        const MadarHairline(),
        _Actions(order: o, receipt: receipt),
      ],
    );
  }

  /// "Large · Oat Milk +EGP 80.00": the size, then each add-on and optional
  /// field with what it added to the line (B6) — a free one is just named.
  static String? _mods(
    OrderDetailLineView line,
    MadarBridge bridge,
    String currency,
  ) {
    String priced(ReceiptModifierView m) => m.priceMinor > 0
        ? '${m.name} ${bridge.formatMoney(minor: m.priceMinor, currency: currency, signed: true)}'
        : m.name;
    final mods = <String>[
      ?line.sizeLabel,
      for (final m in [...line.addons, ...line.optionals]) priced(m),
    ];
    return mods.isEmpty ? null : mods.join(' · ');
  }
}

/// Who the sale was for, and the way to say so after the fact: pick a
/// customer for a sale already rung, or take them off. Local and offline —
/// the core queues the change behind the sale and answers at once.
class _SaleCustomer extends ConsumerStatefulWidget {
  const _SaleCustomer({required this.order, super.key});

  final OrderSummaryView order;

  @override
  ConsumerState<_SaleCustomer> createState() => _SaleCustomerState();
}

class _SaleCustomerState extends ConsumerState<_SaleCustomer> {
  CustomerView? _read(MadarBridge bridge) {
    try {
      return bridge.orderCustomer(orderId: widget.order.id);
    } on MadarError {
      return null;
    }
  }

  void _set(CustomerView? customer) {
    final bridge = ref.read(bridgeProvider);
    final notifier = ref.read(historyProvider.notifier);
    try {
      bridge.attachCustomer(orderId: widget.order.id, customerId: customer?.id);
      if (customer != null) {
        notifier.showToast(
          bridge.tr(key: 'customers.attached'),
          tone: ChipTone.success,
        );
      }
    } on MadarError catch (e) {
      notifier.surfaceError(e);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final customer = _read(bridge);
    final may = bridge.can(cap: Cap.customersAttach);
    if (customer == null && !may) return const SizedBox.shrink();
    final phone = customer?.phone ?? customer?.phoneHint;
    return MadarListRow.nav(
      title: bridge.tr(key: 'customers.attach'),
      valueText: customer == null
          ? bridge.tr(key: 'customers.search_hint')
          : customer.isMember
          ? '${customer.name} · ${bridge.tr(key: 'customers.member')}'
          : customer.name,
      meta: phone == null ? null : MadarFormat.ltr(phone),
      // Somebody is on the sale: the row opens their card. Nobody: it picks.
      onTap: customer != null
          ? () => unawaited(showCustomerCard(context, customer))
          : !may
          ? null
          : () => unawaited(
              showMadarSheet<void>(
                context,
                size: SheetSize.hug,
                maxWidth: Responsive.sheetCompactMaxWidth,
                builder: (_) => CustomerSheet(
                  title: bridge.tr(key: 'customers.history_title'),
                  onPicked: _set,
                ),
              ),
            ),
      trailing: may && customer != null
          ? MadarGlyphTile(
              glyph: MadarGlyph.close,
              semanticLabel: bridge.tr(key: 'customers.remove'),
              onTap: () => _set(null),
            )
          : null,
    );
  }
}

/// Subtotal · Deals · Discount · Service · Tax · Total · Tip. The detail view
/// has subtotal / deals / discount / tax / total — with deals, the subtotal is
/// the lines at their normal prices and each deal comes off under it as its
/// own row, as on the receipt (B5); the receipt projection adds the
/// service charge and the tip, so those lines appear only once it is in
/// hand and only when non-zero. Tax reads "VAT included" under an inclusive
/// policy and sits under the total because it added nothing.
class _Totals extends StatelessWidget {
  const _Totals({
    required this.order,
    required this.detail,
    required this.receipt,
    required this.currency,
    required this.bridge,
  });

  final OrderSummaryView order;
  final OrderDetailView? detail;
  final ReceiptView? receipt;
  final String currency;
  final MadarBridge bridge;

  @override
  Widget build(BuildContext context) {
    String t(String key) => historyTr(bridge, key);
    // The server's NET subtotal decides the tax policy below; the row shows
    // the gross one the deal rows come off.
    final subtotal = detail?.subtotalMinor ?? order.subtotalMinor;
    final deals = detail?.deals ?? const <ReceiptDealView>[];
    final discount = detail?.discountMinor ?? receipt?.discountMinor ?? 0;
    final tax = detail?.taxMinor ?? order.taxMinor;
    final service = receipt?.serviceChargeMinor ?? 0;
    final delivery = receipt?.deliveryFeeMinor ?? 0;
    final tip = receipt?.tipMinor ?? 0;
    // The sale's OWN tax: inclusive or not is read from its figures, and no
    // rate is printed — today's branch rate is not what an old sale paid.
    final inclusive = bridge.saleTaxInclusive(
      subtotalMinor: subtotal,
      discountMinor: discount,
      serviceMinor: service,
      deliveryMinor: delivery,
      taxMinor: tax,
      totalMinor: order.totalMinor,
    );
    final voided = order.status == 'voided';
    // Part of it was voided since: what stands is not the total.
    final part = voided ? null : order.voidedMinor;
    MadarSummaryLine line(String label, int minor, {bool muted = false}) =>
        MadarSummaryLine(
          label: label,
          minor: minor,
          currency: currency,
          muted: muted,
        );
    final vatLabel = inclusive ? t('history.vat_included') : t('order.tax');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line(t('order.subtotal'), detail?.grossSubtotalMinor ?? subtotal),
        for (final d in deals)
          MadarSummaryLine(
            key: ValueKey('sale-deal-${d.name}'),
            label: d.name,
            minor: -d.discountMinor,
            currency: currency,
            tone: MadarTone.success,
          ),
        if (discount > 0)
          MadarSummaryLine(
            label: t('order.discount'),
            minor: -discount,
            currency: currency,
            tone: MadarTone.success,
          ),
        if (service > 0) line(t('history.service'), service),
        if (!inclusive) line(vatLabel, tax),
        if (!kEdition && delivery > 0)
          line(t('receipt.delivery_fee'), delivery),
        MadarSummaryLine(
          label: t('order.total'),
          minor: order.totalMinor,
          currency: currency,
          emphasis: part == null,
          strike: voided,
        ),
        if (inclusive) line(vatLabel, tax, muted: true),
        if (part != null) ...[
          line(t('history.voided_items'), -part),
          MadarSummaryLine(
            key: const ValueKey('sale-stands'),
            label: t('receipt.total_left'),
            minor: order.totalMinor - part,
            currency: currency,
            emphasis: true,
          ),
        ],
        if (tip > 0) line(t('history.tip'), tip, muted: true),
      ],
    );
  }
}

/// What has already gone back on this sale: one ledger row per refund, and
/// what is LEFT — the server's arithmetic, not this screen's.
class _Refunded extends ConsumerWidget {
  const _Refunded({
    required this.order,
    required this.refunds,
    required this.currency,
  });

  final OrderSummaryView order;
  final OrderRefundsView refunds;
  final String currency;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => historyTr(bridge, key);
    final remaining = refunds.refundableRemainingMinor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.card,
            Space.md,
            Space.card,
            Space.md,
          ),
          child: MadarSectionHeader(
            text: t(
              refunds.refunds.isNotEmpty &&
                      refunds.refunds.every((r) => r.kind == 'void')
                  ? 'history.voided_items'
                  : 'history.refunded',
            ),
          ),
        ),
        const MadarHairline.row(),
        for (final r in refunds.refunds) ...[
          MadarListRow.ledger(
            title: [
              if (r.kind == 'void') t('history.voided_items'),
              bridge.paymentMethodLabel(code: r.method),
            ].join(' · '),
            meta: [
              for (final l in r.lines)
                '${MadarFormat.times(l.qty)} ${l.itemName}',
              r.issuedByName,
              if (r.queued) t('history.refund_queued'),
            ].where((p) => p.isNotEmpty).join(' · '),
            minor: -r.amountMinor,
            currency: currency,
          ),
          const MadarHairline.row(),
        ],
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.card,
          ),
          child: remaining <= 0
              ? MadarSummaryLine(
                  label: t(
                    order.status == 'voided'
                        ? 'history.voided'
                        : 'history.refund_all',
                  ),
                  minor: refunds.refundedMinor,
                  currency: currency,
                  muted: true,
                )
              : MadarSummaryLine(
                  label: t('history.refund_left_label'),
                  minor: remaining,
                  currency: currency,
                ),
        ),
      ],
    );
  }
}

/// Reprint · Preview · Add points, then Void and Refund — visible, each
/// disabled with its reason written under it when it does not apply.
///
/// Reprint needs the receipt projection, which a queued sale does not have
/// yet (it is not on the server); a failed sale never will. Add points is
/// offered on a queued sale too — the award names it by the client key it
/// was rung under — and disappears on its own when the core's 24-hour
/// window closes.
class _Actions extends ConsumerStatefulWidget {
  const _Actions({required this.order, required this.receipt});

  final OrderSummaryView order;
  final ReceiptView? receipt;

  @override
  ConsumerState<_Actions> createState() => _ActionsState();
}

/// How long the money buttons rest once a sheet did its act. These sit where
/// the sheet's own button was: a slow second press meant for that one opened
/// a new sheet.
const Duration _restAfterAct = Duration(seconds: 2);

class _ActionsState extends ConsumerState<_Actions> {
  OrderSummaryView get order => widget.order;
  ReceiptView? get receipt => widget.receipt;

  Timer? _rest;

  void _restNow() {
    _rest?.cancel();
    setState(() {
      _rest = Timer(_restAfterAct, () => setState(() => _rest = null));
    });
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  Future<void> _void() async {
    final voided = await showMadarSheet<bool>(
      context,
      size: SheetSize.hug,
      maxWidth: _sheetMaxWidth,
      builder: (_) => _VoidSheet(order: order),
    );
    if ((voided ?? false) && mounted) {
      _restNow();
      await ref.read(historyProvider.notifier).reloadAfterVoid();
    }
  }

  /// [restMinor]: what the voided sale still holds, the one thing to give back.
  Future<void> _refund({int? restMinor}) async {
    final refunded = await showMadarSheet<bool>(
      context,
      size: SheetSize.hug,
      maxWidth: _sheetMaxWidth,
      builder: (_) => _RefundSheet(
        order: order,
        deliveryMinor: receipt?.deliveryFeeMinor,
        restMinor: restMinor,
      ),
    );
    if ((refunded ?? false) && mounted) {
      _restNow();
      await ref.read(historyProvider.notifier).reloadAfterVoid();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final o = order;
    final state = SaleState.of(o);
    final canReprint = state != SaleState.queued && state != SaleState.failed;
    // A queued sale CAN be previewed even though it cannot be reprinted: the
    // core kept the receipt it printed on the sale's own row, so a teller can
    // look at the receipt they have just handed over with no network at all.
    // Reprint stays out until the sale is real on the server. A table's bill
    // paid offline has no such receipt: Preview waits until it is sent.
    final canPreview =
        canReprint || (state == SaleState.queued && receipt != null);
    // Money given back on this sale, as the till holds it (its refunds, the
    // sale's own status): a void would be refused by the server, and points
    // would be earned on money that went back.
    final refunds = ref.watch(historyProvider.select((s) => s.refunds));
    final refundedMinor = refunds != null && refunds.orderId == o.id
        ? refunds.refundedMinor
        : 0;
    final fullyRefunded =
        o.status == 'refunded' ||
        (refunds != null &&
            refunds.orderId == o.id &&
            refunds.refundableRemainingMinor <= 0 &&
            refundedMinor > 0);
    final canAward =
        !kEdition &&
        ref.watch(historyProvider.select((s) => s.loyaltyOffered)) &&
        state != SaleState.voided &&
        state != SaleState.failed &&
        // A sale refunded in full earns nothing (MONEY-6; the server refuses
        // it too). A partly refunded one earns on what stayed, server-side.
        !fullyRefunded &&
        bridge.loyaltyAwardWindowOpen(orderCreatedAt: o.createdAt);
    String t(String key) => historyTr(bridge, key);
    // What is still on a sale that gave some money back can be voided; with
    // nothing left on it there is nothing to void. All its money back by voids
    // alone is not that yet: a free item, and the tip, can still be on it.
    final onlyVoids =
        refunds != null &&
        refunds.orderId == o.id &&
        refunds.refunds.isNotEmpty &&
        refunds.refunds.every((r) => r.kind == 'void');
    final voidBlocked =
        _blocked(bridge, o) ??
        (fullyRefunded && !onlyVoids ? t('history.refund_all') : null);
    // Refund shares Void's three states, and adds one: a sale already given
    // back in full has nothing left to refund. One still waiting to be sent is
    // refunded like any other: the refund goes behind it.
    final nothingLeft =
        _blocked(bridge, o) ??
        switch (refunds) {
          final r? when r.orderId == o.id && r.refundableRemainingMinor <= 0 =>
            t('history.refund_all'),
          _ => null,
        };
    // Unless another till was paid for this bill too: that money is still in
    // its drawer, also when the sale is voided or given back.
    final otherPaid =
        nothingLeft != null &&
        bridge.hubStatus().isOn &&
        bridge.hubPayments(orderId: o.id).any((p) => !p.isSale);
    final refundBlocked = otherPaid ? null : nothingLeft;
    final blocked = {?voidBlocked, ?refundBlocked}.join(' ');
    // Two tills emptied it, each without hearing of the other: the tip, say,
    // never went back. By the server's own figure.
    final restMinor = refunds != null && refunds.orderId == o.id
        ? refunds.stillHeldMinor
        : 0;

    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          if (bridge.hubStatus().isOn)
            if (bridge.hubSaleWarning(orderId: o.id) case final warning?)
              NoticeBanner(
                key: const ValueKey('sale.given_back_twice'),
                text: warning,
                icon: 'exclamationmark.circle',
              ),
          if (canPreview || canAward)
            Row(
              spacing: Space.sm,
              children: [
                if (canReprint)
                  Expanded(
                    child: _ReprintButton(order: o, receipt: receipt),
                  ),
                if (canPreview)
                  Expanded(
                    child: MadarButton(
                      label: t('history.preview_receipt'),
                      glyph: MadarGlyph.receipt,
                      variant: MadarButtonVariant.ghost,
                      size: MadarButtonSize.compact,
                      onTap: () =>
                          unawaited(_previewReceipt(context, ref, o, receipt)),
                    ),
                  ),
                if (canAward)
                  Expanded(
                    child: MadarButton(
                      label: t('loyalty.add_points'),
                      variant: MadarButtonVariant.ghost,
                      size: MadarButtonSize.compact,
                      glyph: MadarGlyph.star,
                      onTap: () => unawaited(
                        showMadarSheet<bool>(
                          context,
                          builder: (_) => LoyaltyAwardSheet(
                            // A queued sale has no server id yet — it is
                            // known by the client key it was rung under.
                            orderId: o.queued ? null : o.id,
                            orderKey: o.queued ? o.id : null,
                            orderCreatedAt: o.createdAt,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: MadarButton(
                  label: t('history.refund_sale'),
                  glyph: MadarGlyph.receipt,
                  variant: MadarButtonVariant.secondary,
                  size: MadarButtonSize.compact,
                  enabled: refundBlocked == null && _rest == null,
                  onTap: () => unawaited(_refund()),
                ),
              ),
              Expanded(
                child: MadarButton(
                  label: t('history.void_sale'),
                  glyph: MadarGlyph.trash,
                  variant: MadarButtonVariant.danger,
                  size: MadarButtonSize.compact,
                  enabled: voidBlocked == null && _rest == null,
                  onTap: () => unawaited(_void()),
                ),
              ),
            ],
          ),
          if (blocked.isNotEmpty)
            Text(
              blocked,
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
          if (restMinor > 0) ...[
            NoticeBanner(
              key: const ValueKey('sale.still_held'),
              text: t('history.still_held').replaceAll(
                '{amount}',
                bridge.formatMoney(
                  minor: restMinor,
                  currency: ref.watch(
                    shellProvider.select((s) => s.session?.currencyCode ?? ''),
                  ),
                  signed: false,
                ),
              ),
              icon: 'exclamationmark.circle',
            ),
            MadarButton(
              key: const ValueKey('sale.give_rest'),
              label: t('history.give_rest'),
              glyph: MadarGlyph.receipt,
              variant: MadarButtonVariant.secondary,
              size: MadarButtonSize.compact,
              enabled: _rest == null,
              onTap: () => unawaited(_refund(restMinor: restMinor)),
            ),
          ],
        ],
      ),
    );
  }
}

/// The receipt projection is fetched with the sale's detail; if that fetch
/// lost (a first tap before it landed, or an order never seen online) ask
/// once more here and say so if the core cannot. Shared by the Reprint
/// button's long-press and the View glyph beside it, so there is exactly
/// one place this screen fetches a receipt for READING.
Future<ReceiptView?> _resolveReceipt(
  WidgetRef ref,
  OrderSummaryView order,
  ReceiptView? cached,
) async {
  if (cached != null) return cached;
  try {
    return await ref.read(bridgeProvider).orderReceiptView(orderId: order.id);
  } on MadarError catch (e) {
    ref.read(historyProvider.notifier).surfaceError(e);
    return null;
  }
}

Future<void> _previewReceipt(
  BuildContext context,
  WidgetRef ref,
  OrderSummaryView order,
  ReceiptView? cached,
) async {
  final view = await _resolveReceipt(ref, order, cached);
  if (view == null || !context.mounted) return;
  await showMadarSheet<void>(
    context,
    size: SheetSize.large,
    builder: (_) => ReceiptSheet(receipt: view),
  );
}

/// Reprint's SINGLE TAP: render the cached receipt in the core and stream it
/// to the configured printer — `kickDrawer: false`, a reprint never pops the
/// till again. LONG PRESS defers to the shared preview ([_previewReceipt]).
/// Local `_busy` because this button has no screen of its own to hold a
/// richer print-state machine, unlike the checkout session it mirrors.
class _ReprintButton extends ConsumerStatefulWidget {
  const _ReprintButton({required this.order, required this.receipt});

  final OrderSummaryView order;
  final ReceiptView? receipt;

  @override
  ConsumerState<_ReprintButton> createState() => _ReprintButtonState();
}

class _ReprintButtonState extends ConsumerState<_ReprintButton> {
  bool _busy = false;

  Future<void> _printNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    final view = await _resolveReceipt(ref, widget.order, widget.receipt);
    if (view == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    final outcome = await printReceiptView(
      ref.read(bridgeProvider),
      ref.read(printerServiceProvider),
      view,
      kickDrawer: false,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final bridge = ref.read(bridgeProvider);
    String t(String key) => historyTr(bridge, key);
    final feedback = switch (outcome) {
      PrintState.printed => (
        t('receipt.printed'),
        ChipTone.success,
        'checkmark.circle',
      ),
      PrintState.noPrinter => (
        t('receipt.no_printer'),
        ChipTone.warning,
        'exclamationmark.triangle',
      ),
      PrintState.failed => (
        t('receipt.print_failed'),
        ChipTone.danger,
        'exclamationmark.triangle',
      ),
      PrintState.idle || PrintState.printing => null,
    };
    if (feedback != null) {
      ref
          .read(historyProvider.notifier)
          .showToast(feedback.$1, tone: feedback.$2, icon: feedback.$3);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String t(String key) => historyTr(bridge, key);
    return GestureDetector(
      onLongPress: _busy
          ? null
          : () {
              MadarHaptics.impact();
              unawaited(
                _previewReceipt(context, ref, widget.order, widget.receipt),
              );
            },
      // The long press previews the receipt: a cut label must not take it
      // for a hint of its own.
      child: MadarHoldHints.off(
        child: MadarButton(
          label: t('history.reprint'),
          variant: MadarButtonVariant.secondary,
          glyph: MadarGlyph.printer,
          loading: _busy,
          onTap: () => unawaited(_printNow()),
        ),
      ),
    );
  }
}

// ── The pushed sale screen ─────────────────────────────────────────────────

/// The sale pushed over the table where there is no room beside it (a phone,
/// an iPad in portrait). Reads the selection from [historyProvider].
class SaleScreen extends ConsumerWidget {
  /// Creates the sale screen.
  const SaleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final selected = ref.watch(historyProvider.select((s) => s.selected));
    if (selected == null) {
      return MadarPageScaffold(
        title: historyTr(bridge, 'history.title'),
        width: MadarContentWidth.form,
        body: EmptyState(
          icon: 'receipt',
          title: historyTr(bridge, 'history.select_prompt'),
        ),
      );
    }
    return MadarPageScaffold(
      title: saleTitle(bridge, selected),
      width: MadarContentWidth.form,
      body: Padding(
        padding: const EdgeInsetsDirectional.only(bottom: Space.lg),
        child: MadarCard(
          padding: EdgeInsetsDirectional.zero,
          child: SalePanel(order: selected, header: false),
        ),
      ),
    );
  }
}

/// A sheet was put away while its act was on its way: why it was refused is
/// still said, over whatever is in front.
void _sayAfterSheet(ProviderContainer app, MadarError e) => app
    .read(appToastProvider.notifier)
    .show(
      UiText.error(e).of(app.read(bridgeProvider)),
      tone: ChipTone.danger,
      seconds: 6,
    );

// ── The void sheet ──────────────────────────────────────────────────────────

/// The void sheet: what is on the sale, what of it goes, and why. No restock
/// choice: a void always puts the stock back (the core and the server both
/// hold that rule).
class _VoidFormState {
  const _VoidFormState({
    this.reason,
    this.busy = false,
    this.error,
    this.partGone = false,
    this.sheet,
    this.unread = false,
    this.picked = const {},
    this.lost = false,
    this.nowWhole = false,
    this.due,
    this.shown,
    this.stuck = false,
  });

  /// Null until chosen — a void's reason is the teller's, never a default
  /// the report then attributes to them.
  final String? reason;
  final bool busy;
  final UiText? error;

  /// [error] is the main device's: part of the sale went back already, which
  /// this till may not have heard of. Only the person can say what is left.
  final bool partGone;

  /// The sale's lines and what is left of each; null while they load.
  final VoidSheetView? sheet;

  /// They cannot be read here (never opened on this till, and no connection):
  /// the whole sale can still be voided, as always.
  final bool unread;

  /// Units by line id. Opens with everything still on the sale; from then on
  /// only the person adds to it.
  final Map<String, int> picked;

  /// Nothing the person picked is left on the sale: that is no item, never all
  /// that is left of it.
  final bool lost;

  /// The items the person left on the sale are gone from it: the ones they
  /// picked have become the whole sale.
  final bool nowWhole;

  /// What [picked] gives back; null while it is worked out.
  final VoidDueView? due;

  /// The last [due], drawn while the next one is worked out so that the sheet
  /// keeps its shape.
  final VoidDueView? shown;

  /// [due] could not be worked out: the button asks for it again.
  final bool stuck;

  /// Everything still on the sale is picked.
  bool get all {
    final of = sheet;
    return of == null ||
        !lost &&
            !of.nothingLeft &&
            of.lines.every((l) => (picked[l.orderItemId] ?? 0) == l.leftQty);
  }

  /// The wire's lines: none names everything.
  List<RefundLinePick>? get lines => all
      ? null
      : [
          for (final l in sheet!.lines)
            if ((picked[l.orderItemId] ?? 0) > 0)
              RefundLinePick(
                orderItemId: l.orderItemId,
                qty: picked[l.orderItemId]!,
              ),
        ];

  /// How many units are picked; null for all of the sale.
  int? get units => all ? null : picked.values.fold<int>(0, (a, b) => a + b);

  /// Whether single items can be picked at all.
  bool get canPick =>
      !unread && sheet?.wholeOnly == null && (sheet?.lines.isNotEmpty ?? false);

  /// Nothing to press yet.
  bool get loading => !unread && due == null && !stuck && units != 0;

  static const Object _unset = Object();

  _VoidFormState copyWith({
    String? reason,
    bool? busy,
    Object? error = _unset,
    bool partGone = false,
    VoidSheetView? sheet,
    bool? unread,
    Map<String, int>? picked,
    bool? lost,
    bool? nowWhole,
    VoidDueView? Function()? due,
    bool? stuck,
  }) {
    final next = due == null ? this.due : due();
    return _VoidFormState(
      reason: reason ?? this.reason,
      busy: busy ?? this.busy,
      error: error == _unset ? this.error : error as UiText?,
      partGone: error == _unset ? this.partGone : partGone,
      sheet: sheet ?? this.sheet,
      unread: unread ?? this.unread,
      picked: picked ?? this.picked,
      lost: lost ?? this.lost,
      nowWhole: nowWhole ?? this.nowWhole,
      due: next,
      shown: next ?? shown,
      stuck: stuck ?? this.stuck,
    );
  }
}

class _VoidFormNotifier extends Notifier<_VoidFormState> {
  bool _alive = true;

  /// Only the last pick's figure is taken.
  int _asked = 0;

  @override
  _VoidFormState build() {
    _alive = true;
    ref.onDispose(() => _alive = false);
    return const _VoidFormState();
  }

  void selectReason(String reason) =>
      state = state.copyWith(reason: reason, error: null);

  /// What was said of the last press is about what was asked then.
  void changed() {
    if (state.error != null) state = state.copyWith(error: null);
  }

  /// Reads the sale. Everything on it is picked the first time only. Read
  /// again when a refusal says the sale changed ([error] stays on the sheet):
  /// what the person picked is cut to what is left of it, and never grows.
  Future<void> open(String orderId, {UiText? error}) async {
    final VoidSheetView sheet;
    try {
      sheet = await ref.read(bridgeProvider).voidSheet(orderId: orderId);
    } on MadarError catch (e) {
      if (!_alive) return;
      if (state.sheet == null) {
        state = state.copyWith(unread: true);
      } else if (!state.busy && state.due == null && state.units != 0) {
        state = state.copyWith(error: UiText.error(e), stuck: true);
      }
      return;
    }
    // Pressed again meanwhile: that press has its own answer.
    if (!_alive || state.busy) return;
    final first = state.sheet == null;
    final whole = state.all;
    final had = state.picked;
    final picked = {
      for (final l in sheet.lines)
        if (math.min(first ? l.leftQty : had[l.orderItemId] ?? 0, l.leftQty)
            case final qty when qty > 0)
          l.orderItemId: qty,
    };
    final lost = !whole && picked.isEmpty;
    final next = state.copyWith(sheet: sheet, picked: picked, lost: lost);
    final nowWhole = !whole && next.all;
    state = next.copyWith(
      nowWhole: nowWhole || next.nowWhole && next.all,
      error: sheet.nothingLeft
          ? const UiText.key('giveback.nothing_left')
          : lost && had.isNotEmpty
          ? const UiText.key('giveback.picks_gone')
          : nowWhole
          ? const UiText.key('giveback.now_whole')
          : error,
      due: () => null,
      stuck: false,
    );
    await _work(orderId);
  }

  /// [qty] units of the line [id].
  Future<void> pick(String orderId, String id, int qty) => _repick(
    orderId,
    {...state.picked, id: qty}..removeWhere((_, qty) => qty <= 0),
  );

  /// Everything still on the sale, or nothing.
  Future<void> pickAll(String orderId, {required bool on}) => _repick(orderId, {
    if (on)
      for (final l in state.sheet?.lines ?? const <VoidableLineView>[])
        if (l.leftQty > 0) l.orderItemId: l.leftQty,
  });

  /// The amount is another from here on: nothing goes out before it is known.
  Future<void> _repick(String orderId, Map<String, int> picked) {
    state = state.copyWith(
      picked: picked,
      lost: false,
      nowWhole: false,
      error: null,
      due: () => null,
      stuck: false,
    );
    return _work(orderId);
  }

  Future<void> _work(String orderId) async {
    final mine = ++_asked;
    if (state.sheet == null) return;
    final ways = ref.read(moneyWaysProvider(voidWays(orderId)).notifier);
    if (state.units == 0) {
      ways.suggest(const []);
      return;
    }
    try {
      final due = await ref
          .read(bridgeProvider)
          .voidDue(orderId: orderId, lines: state.lines);
      if (!_alive || mine != _asked) return;
      ways.suggest(due.legs);
      state = state.copyWith(due: () => due);
    } on MadarError catch (e) {
      if (!_alive || mine != _asked) return;
      state = state.copyWith(error: UiText.error(e), stuck: true);
    }
  }

  /// Void the sale — true on success (the sheet pops). A void moves the
  /// till stats, so the shell refreshes here; a refusal (the till is
  /// closed, the order is not this branch's) lands in [_VoidFormState.error]
  /// in the server's words — the till cannot pre-check them.
  ///
  /// [units] is what the pressed button said: how many items, or null for the
  /// whole sale. Nothing else goes out.
  Future<bool> confirm({
    required String orderId,
    required String note,
    required int? units,
    required Future<ApprovalView?> Function(String reason) askManager,
    required Future<bool?> Function(String question) askGuest,
  }) async {
    if (state.busy || state.loading || units != state.units) return false;
    if (state.stuck) {
      // The sale may have changed: read it, then its amount, again.
      state = state.copyWith(error: null, stuck: false);
      await open(orderId);
      return false;
    }
    final reason = state.reason;
    if (reason == null) {
      state = state.copyWith(
        error: const UiText.key('history.reason_required'),
      );
      return false;
    }
    if (reason == 'other' && note.isEmpty) {
      state = state.copyWith(error: _noteForOther);
      return false;
    }
    // Still there when the sheet is gone before the answer.
    final app = ref.container;
    final bridge = ref.read(bridgeProvider);
    final unread = state.unread;
    final ways = ref.read(moneyWaysProvider(voidWays(orderId)));
    final lines = state.lines;
    final legs = ways.legs;
    if (!unread) {
      if (units == 0) {
        state = state.copyWith(
          error: UiText.key(
            state.sheet!.nothingLeft
                ? 'giveback.nothing_left'
                : 'giveback.pick_items',
          ),
        );
        return false;
      }
      if (state.due == null) return false;
      if (legs == null) {
        state = state.copyWith(error: const UiText.key('giveback.legs_sum'));
        return false;
      }
    }
    // A button that names items never voids the sale.
    if (units != lines?.fold<int>(0, (n, l) => n + l.qty)) return false;
    final act = ref
        .read(moneyWaysProvider(voidWays(orderId)).notifier)
        .act('${state.picked}');
    changed();
    // Phase 5: the core decides (whose sale, how old, the person's limits).
    final decision = bridge.decideOrderAct(
      capKey: 'orders.void',
      orderId: orderId,
    );
    ApprovalView? approval;
    if (decision.outcome == 'deny') {
      state = state.copyWith(error: UiText.raw(decision.reason));
      return false;
    }
    state = state.copyWith(busy: true, error: null);
    if (decision.outcome == 'needs_approval') {
      approval = await askManager(decision.reason);
      if (!_alive) return false;
      if (approval == null) {
        state = state.copyWith(busy: false);
        return false;
      }
    }
    final words = note.isEmpty ? null : note;
    // Its lines are not known here: the whole sale, the way it always went.
    Future<void> send() => unread
        ? bridge.voidOrderApproved(
            orderId: orderId,
            reason: reason,
            note: words,
            restoreInventory: true,
            approval: approval,
          )
        : bridge.voidLines(
            act: act,
            orderId: orderId,
            lines: lines,
            legs: legs ?? const [],
            reason: reason,
            note: words,
            approval: approval,
          );
    try {
      try {
        await send();
      } on MadarError catch (e) {
        // Another till was allowed to void it and never said it did.
        if (hubCodeOf(e) != 'HUB_VOID_UNCONFIRMED' || !_alive) rethrow;
        final back = await askGuest(UiText.error(e).of(bridge));
        if (back == null) {
          if (_alive) state = state.copyWith(busy: false);
          return false;
        }
        bridge.hubVoidAnyway(orderId: orderId, moneyBack: back);
        await send();
      }
      // A kitchen that works from paper is told on paper.
      unawaited(
        printOwnKitchenPapers(bridge, app.read(printerServiceProvider)),
      );
      app.read(shellProvider.notifier).refresh();
      app.read(drawerTickProvider.notifier).bump();
      return true;
    } on MadarError catch (e) {
      if (e is MadarError_Unauthenticated &&
          app.read(shellProvider).session != null) {
        app.read(reauthRequestProvider.notifier).request();
      }
      if (_alive) {
        state = state.copyWith(
          busy: false,
          error: UiText.error(e),
          partGone: hubCodeOf(e) == 'HUB_REFUND_TOO_BIG',
        );
        ref.read(hubAskNowProvider.notifier).on(e);
        // Another till may have taken units off it: what is left, now. What
        // that till gave back may just have been booked here.
        if (!unread && e is MadarError_Validation) {
          ref.read(shellProvider.notifier).refresh();
          ref.read(drawerTickProvider.notifier).bump();
          unawaited(open(orderId, error: UiText.error(e)));
        }
      } else {
        _sayAfterSheet(app, e);
      }
      return false;
    }
  }
}

final NotifierProvider<_VoidFormNotifier, _VoidFormState> _voidFormProvider =
    NotifierProvider.autoDispose<_VoidFormNotifier, _VoidFormState>(
      _VoidFormNotifier.new,
    );

/// Cancel beside [confirm] while both say their words whole, else under it: a
/// label is never cut, at any text size.
class _SheetButtons extends StatelessWidget {
  const _SheetButtons({
    required this.cancel,
    required this.onCancel,
    required this.confirm,
  });

  final String cancel;

  /// Null while the sheet is busy.
  final VoidCallback? onCancel;

  final MadarButton confirm;

  @override
  Widget build(BuildContext context) {
    final back = MadarButton(
      label: cancel,
      variant: MadarButtonVariant.secondary,
      enabled: onCancel != null,
      onTap: onCancel ?? () {},
    );
    return LayoutBuilder(
      builder: (context, box) {
        final half = (box.maxWidth - Space.md) / 2;
        final beside =
            MadarButton.widthFor(context, cancel) <= half &&
            MadarButton.widthFor(
                  context,
                  confirm.label,
                  leading: confirm.glyph != null,
                ) <=
                half;
        return beside
            ? Row(
                spacing: Space.md,
                children: [
                  Expanded(child: back),
                  Expanded(child: confirm),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [confirm, back],
              );
      },
    );
  }
}

/// The ways a void of [orderId] gives its money back by.
String voidWays(String orderId) => 'void:$orderId';

// ── The refund sheet ────────────────────────────────────────────────────────

/// The refund sheet's amount after a pick changes: the picked units' shares,
/// within what is left ([cap]). With nothing picked it is what is left — the
/// figure the sheet opened with — not the last sum, which a money-only refund
/// would otherwise have used without anyone choosing it. With everything picked
/// the whole rest goes back, service charge included, less the delivery fee
/// ([deliveryMinor]); while that fee is unknown, only the last piastres the
/// shares round away.
@visibleForTesting
int refundAmountForPicks({
  required List<RefundableLineView>? lines,
  required Map<String, int> picked,
  required int cap,
  int? deliveryMinor,
}) {
  if (picked.isEmpty) return cap;
  var sum = 0;
  var sold = 0;
  var all = true;
  for (final l in lines ?? const <RefundableLineView>[]) {
    final qty = picked[l.orderItemId] ?? 0;
    sum += l.unitShareMinor * qty;
    sold += l.soldQty;
    all = all && qty >= l.refundableQty;
  }
  if (sum > cap) return cap;
  if (all && deliveryMinor != null) {
    final rest = cap - deliveryMinor;
    return rest > sum ? rest : sum;
  }
  // Each unit rounds away less than one piastre; more than that may be the
  // delivery fee, which no item gives back.
  return all && cap - sum < sold ? cap : sum;
}

/// How much goes back, by what route, and why. Pops `true` on success.
///
/// The amount defaults to the whole sale because most refunds are the whole
/// sale, and it is editable because the ones that are not are the ones worth
/// getting right. It is capped at the total: the server refuses a cumulative
/// refund above what was taken, and a till that let someone type more would be
/// queueing a failure the customer has already been promised.
///
/// No restock toggle, unlike a void. Returning money is not getting the food
/// back — the kitchen made it and it left the building. The items the money
/// is for are picked here; the server keeps their stock deducted and logs it
/// as waste (reason `refund`). Picking none is a money-only refund.
class _RefundSheet extends ConsumerStatefulWidget {
  const _RefundSheet({
    required this.order,
    required this.deliveryMinor,
    this.restMinor,
  });

  final OrderSummaryView order;

  /// The sale's delivery fee, which a refund of every item keeps; null while
  /// the sale's receipt is not loaded.
  final int? deliveryMinor;

  /// What a voided sale still holds: all of it goes back, no items, no other
  /// amount. Null for every other refund.
  final int? restMinor;

  @override
  ConsumerState<_RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends ConsumerState<_RefundSheet> {
  static const List<(String, String)> _reasons = [
    ('customer', 'history.refund_reason_customer'),
    ('wrong_order', 'history.refund_reason_wrong'),
    ('quality', 'history.refund_reason_quality'),
    ('overcharged', 'history.refund_reason_overcharged'),
    ('other', 'history.refund_reason_other'),
  ];

  /// What a voided sale still holds, read again when it changed.
  late int? _rest = widget.restMinor;
  late int _amountMinor = _rest ?? widget.order.totalMinor;
  final TextEditingController _note = TextEditingController();

  /// Null until chosen: no silent "customer asked" on the books.
  String? _reason;

  /// Whether the refund lands in a later till than the sale (the core's
  /// plan), and the sale's own way while the full answer is on its way.
  RefundMethodPlan? _plan;
  bool _busy = false;
  UiText? _error;

  /// What is still refundable, once earlier refunds are counted. Null while it
  /// loads ([_checking]: nothing goes back until then), or when it could not
  /// be read, which the sheet says: the cash is out before the server refuses.
  int? _remainingMinor;
  bool _checking = false;

  /// The cashier typed an amount: what is left no longer replaces it.
  bool _typed = false;

  /// The payments of a bill two tills were paid for, and the one the money of
  /// is given back. Empty for every other sale.
  List<HubPaymentView> _payments = const [];
  HubPaymentView? _payment;

  /// Only the sale's own payment has items: what the other till took is money.
  bool get _moneyOnly => _payment != null && !_payment!.isSale;

  int get _cap {
    if (_rest case final rest?) return rest;
    final left = _remainingMinor ?? widget.order.totalMinor;
    final payment = _payment;
    if (payment == null) return left;
    return payment.isSale
        ? math.min(left, payment.leftMinor)
        : payment.leftMinor;
  }

  void _loadPayments() {
    final bridge = ref.read(bridgeProvider);
    if (_rest != null || !bridge.hubStatus().isOn) return;
    _payments = bridge.hubPayments(orderId: widget.order.id);
    final id = _payment?.paymentId;
    _payment = _payments.length == 1
        ? _payments.single
        : _payments.where((p) => p.paymentId == id).firstOrNull;
  }

  void _pickPayment(HubPaymentView payment) => setState(() {
    _payment = payment;
    if (_moneyOnly) _picked.clear();
    _typed = false;
    _amountMinor = _picked.isEmpty
        ? _cap
        : refundAmountForPicks(
            lines: _lines,
            picked: _picked,
            cap: _cap,
            deliveryMinor: widget.deliveryMinor,
          );
    _planFor(payment);
    _error = null;
    unawaited(_follow());
  });

  /// How the money can go back, by how it was paid: the sale's own method, or
  /// that of the payment the person picked.
  void _planFor(HubPaymentView? payment) {
    final paid = payment?.method ?? '';
    try {
      _plan = ref
          .read(bridgeProvider)
          .refundMethodPlan(
            orderPaymentMethod: paid.isEmpty ? widget.order.paymentLabel : paid,
            orderCreatedAt: widget.order.createdAt,
          );
    } on MadarError catch (_) {
      _plan = null;
    }
  }

  String get _waysKey => 'refund:${widget.order.id}';
  MoneyWaysNotifier get _ways => ref.read(moneyWaysProvider(_waysKey).notifier);

  /// Only the last amount's ways are taken.
  int _asked = 0;

  /// The tiles follow the amount: the way the guest paid, unless the person
  /// chose. What another till took goes back the one way it came.
  Future<void> _follow() async {
    final mine = ++_asked;
    final minor = _amountMinor;
    final own = _payment;
    if (own != null && !own.isSale) {
      _ways.suggest([
        if (own.method.isNotEmpty)
          MoneyLeg(method: own.method, amountMinor: minor),
      ]);
      if (own.method.isEmpty) _ways.setAmount(minor);
      return;
    }
    _ways.setAmount(minor);
    List<MoneyLeg> legs;
    try {
      legs = await ref
          .read(bridgeProvider)
          .refundWay(orderId: widget.order.id, amountMinor: minor);
    } on MadarError {
      // Offline and never opened: the sale's one way, or the person picks.
      final way = _plan?.defaultCode;
      if (way == null) return;
      legs = [MoneyLeg(method: way, amountMinor: minor)];
    }
    if (mounted && mine == _asked && minor > 0) _ways.suggest(legs);
  }

  /// The sale's lines (null while loading or when they cannot be read — the
  /// refund then goes without lines) and how many units of each are picked.
  List<RefundableLineView>? _lines;
  final Map<String, int> _picked = {};

  Future<void> _loadLines() async {
    try {
      final lines = await ref
          .read(bridgeProvider)
          .refundableLines(orderId: widget.order.id);
      if (mounted) setState(() => _lines = lines);
    } on MadarError catch (_) {
      // Offline and never opened: a money-only refund still works.
    }
  }

  Future<void> _loadRemaining() async {
    int? left;
    try {
      final prior = await ref
          .read(bridgeProvider)
          .listOrderRefunds(orderId: widget.order.id);
      left = prior.refundableRemainingMinor;
    } on Object catch (_) {
      // Unread, as offline for a sale of another till: the sheet says so.
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _remainingMinor = left;
      if (_picked.isNotEmpty) {
        _amountMinor = refundAmountForPicks(
          lines: _lines,
          picked: _picked,
          cap: _cap,
          deliveryMinor: widget.deliveryMinor,
        );
      } else if (!_typed) {
        _amountMinor = _cap;
      }
    });
    unawaited(_follow());
  }

  /// Refused: what is left of the sale, now. The picks and the amount are cut
  /// to it and never grow. Unread, the sheet stays as it was.
  Future<void> _readAgain() async {
    final bridge = ref.read(bridgeProvider);
    final id = widget.order.id;
    setState(() => _checking = true);
    OrderRefundsView? prior;
    var lines = _lines;
    try {
      prior = await bridge.listOrderRefunds(orderId: id);
      if (_rest == null && lines != null) {
        lines = await bridge.refundableLines(orderId: id);
      }
    } on Object catch (_) {
      // What the server refused stays said; the same press can be made again.
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      if (prior == null) return;
      if (_rest != null) {
        _amountMinor = _rest = _remainingMinor = prior.stillHeldMinor;
      } else {
        _remainingMinor = prior.refundableRemainingMinor;
        _lines = lines;
        final had = {..._picked};
        for (final l in lines ?? const <RefundableLineView>[]) {
          final qty = math.min(had[l.orderItemId] ?? 0, l.refundableQty);
          qty > 0
              ? _picked[l.orderItemId] = qty
              : _picked.remove(l.orderItemId);
        }
        if (had.isNotEmpty && _picked.isEmpty) {
          // What is left of the sale is not what these items came to.
          _amountMinor = 0;
          _error = const UiText.key('giveback.picks_gone');
        } else {
          final most = mapEquals(had, _picked)
              ? _cap
              : refundAmountForPicks(
                  lines: lines,
                  picked: _picked,
                  cap: _cap,
                  deliveryMinor: widget.deliveryMinor,
                );
          _amountMinor = math.min(_amountMinor, most);
        }
      }
      if (_cap <= 0) {
        _error = const UiText.key('history.refund_all');
      }
    });
    unawaited(_follow());
  }

  void _pick(RefundableLineView line, int qty) {
    setState(() {
      if (qty <= 0) {
        _picked.remove(line.orderItemId);
      } else {
        _picked[line.orderItemId] = qty;
      }
      _amountMinor = refundAmountForPicks(
        lines: _lines,
        picked: _picked,
        cap: _cap,
        deliveryMinor: widget.deliveryMinor,
      );
      _error = null;
    });
    unawaited(_follow());
  }

  @override
  void initState() {
    super.initState();
    _loadPayments();
    _planFor(_payment);
    // The panel usually has this already; pressed before it does, the sheet
    // asks for itself.
    final prior = ref.read(historyProvider).refunds;
    if (_rest != null) {
      _remainingMinor = _rest;
    } else if (prior != null && prior.orderId == widget.order.id) {
      _remainingMinor = prior.refundableRemainingMinor;
      _amountMinor = _cap;
    } else {
      _checking = true;
      unawaited(_loadRemaining());
    }
    if (_rest == null) unawaited(_loadLines());
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        _ways.start(const []);
        unawaited(_follow());
      }),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// What was said of the last press is about what was asked then.
  void _changed() {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _confirm() async {
    if (_busy || _checking) return;
    // Still there when the sheet is gone before the answer.
    final app = ProviderScope.containerOf(context, listen: false);
    final bridge = ref.read(bridgeProvider);
    final minor = _amountMinor;
    if (minor <= 0) {
      setState(
        () => _error = UiText.key(
          _rest != null || _cap <= 0 ? 'history.refund_all' : 'err.amount_zero',
        ),
      );
      return;
    }
    if (_payments.isNotEmpty && _payment == null) {
      setState(() => _error = const UiText.key('hub.pick_payment'));
      return;
    }
    final reason = _reason;
    if (reason == null) {
      setState(() => _error = const UiText.key('history.reason_required'));
      return;
    }
    final note = _note.text.trim();
    if (reason == 'other' && note.isEmpty) {
      setState(() => _error = _noteForOther);
      return;
    }
    final ways = ref.read(moneyWaysProvider(_waysKey));
    final legs = ways.legs;
    if (legs == null) {
      setState(
        () => _error = UiText.key(
          ways.split ? 'giveback.legs_sum' : 'history.refund_method_pick',
        ),
      );
      return;
    }
    // Against what is LEFT, not against the sale: a second refund on a sale
    // already half given back is over by half, and the server refuses it.
    if (minor > _cap) {
      setState(() => _error = const UiText.key('history.refund_over'));
      return;
    }
    _changed();
    final decision = bridge.decideOrderAct(
      capKey: 'refunds.create',
      orderId: widget.order.id,
      amountMinor: minor,
    );
    ApprovalView? approval;
    if (decision.outcome == 'deny') {
      setState(() => _error = UiText.raw(decision.reason));
      return;
    }
    final act = _ways.act('$_picked|${_payment?.paymentId}');
    final lines = [
      for (final e in _picked.entries)
        RefundLinePick(orderItemId: e.key, qty: e.value),
    ];
    final paymentId = _payment?.paymentId;
    setState(() {
      _busy = true;
      _error = null;
    });
    if (decision.outcome == 'needs_approval') {
      approval = await askManager(
        context,
        ref,
        reason: decision.reason,
        capKey: 'refunds.create',
        orderId: widget.order.id,
        amountMinor: minor,
      );
      if (!mounted) return;
      if (approval == null) {
        setState(() => _busy = false);
        return;
      }
    }
    try {
      await bridge.refundBy(
        act: act,
        approval: approval,
        lines: lines,
        orderId: widget.order.id,
        legs: legs,
        reason: reason,
        note: note.isEmpty ? null : note,
        paymentId: paymentId,
      );
      app.read(shellProvider.notifier).refresh();
      app.read(drawerTickProvider.notifier).bump();
      if (mounted) Navigator.of(context).maybePop(true);
    } on MadarError catch (e) {
      if (e is MadarError_Unauthenticated &&
          app.read(shellProvider).session != null) {
        app.read(reauthRequestProvider.notifier).request();
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _error = UiText.error(e);
          // The other till's payment was heard of while this sheet was up.
          _loadPayments();
        });
        ref.read(hubAskNowProvider.notifier).on(e);
        if (e is MadarError_Validation) unawaited(_readAgain());
      } else {
        _sayAfterSheet(app, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    // Held for the sheet's life, whatever is drawn of it.
    ref.watch(moneyWaysProvider(_waysKey).select((_) => 0));
    final o = widget.order;
    String t(String key) => historyTr(bridge, key);
    String money(int minor) =>
        bridge.formatMoney(minor: minor, currency: currency, signed: false);

    // On a computer Enter confirms the refund, from the amount too.
    return MadarEnterKey(
      onEnter: _busy ? null : () => unawaited(_confirm()),
      child: MadarSheetForm(
        refusal: _error?.of(bridge),
        form: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            MadarHeader(
              title: t(
                _rest == null ? 'history.refund_sale' : 'history.give_rest',
              ),
              subtitle: [
                saleTitle(bridge, o),
                money(o.totalMinor),
                // What is left, whenever it differs from the sale — the
                // figure this sheet is bounded by.
                if (_remainingMinor case final left?
                    when _rest == null && left != o.totalMinor && left <= 0)
                  t('history.refund_all'),
                if (_remainingMinor case final left?
                    when _rest == null && left != o.totalMinor && left > 0)
                  t('history.refund_left').replaceAll('{amount}', money(left)),
              ].join(' · '),
              actions: [
                MadarHeaderAction(
                  glyph: MadarGlyph.close,
                  tooltip: t('common.close'),
                  enabled: !_busy,
                  onTap: () => Navigator.of(context).maybePop(false),
                ),
              ],
            ),
            Text(
              t(
                _rest == null
                    ? 'history.refund_teach'
                    : 'history.give_rest_hint',
              ),
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
            if (_payments.isNotEmpty) ...[
              MadarSectionHeader(text: t('hub.pick_payment')),
              Text(
                t('hub.pick_payment_hint'),
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                children: [
                  for (final p in _payments)
                    MadarChip(
                      key: ValueKey('refund.payment.${p.paymentId}'),
                      label: [p.device, p.time, money(p.leftMinor)].join(' · '),
                      selected: _payment?.paymentId == p.paymentId,
                      enabled: !_busy,
                      onTap: () => _pickPayment(p),
                    ),
                ],
              ),
              if (_payment case final picked?)
                Text(
                  t('hub.leaves_drawer').replaceAll('{device}', picked.drawer),
                  key: const ValueKey('refund.drawer'),
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
            ],
            if (_lines case final lines?
                when lines.isNotEmpty && !_moneyOnly) ...[
              MadarSectionHeader(text: t('history.refund_items')),
              Text(
                t('history.refund_items_hint'),
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
              for (final line in lines)
                Row(
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: Text(
                        [
                          line.name,
                          ?line.sizeLabel,
                          MadarFormat.ltr('×${line.soldQty}'),
                        ].join(' · '),
                        style: MadarType.body.copyWith(
                          color: line.refundableQty > 0
                              ? colors.textPrimary
                              : colors.textMuted,
                        ),
                      ),
                    ),
                    MadarStepper(
                      value: _picked[line.orderItemId] ?? 0,
                      max: line.refundableQty,
                      onChanged: _busy ? (_) {} : (v) => _pick(line, v),
                    ),
                  ],
                ),
            ],
            MadarSectionHeader(text: t('history.refund_amount')),
            if (_rest case final rest?)
              Text(
                money(rest),
                key: const ValueKey('refund.rest'),
                style: MadarType.title.copyWith(color: colors.textPrimary),
              )
            else
              MadarAmountField(
                amountMinor: _amountMinor,
                enabled: !_busy,
                onAmountMinor: (v) => setState(() {
                  _typed = true;
                  _amountMinor = v;
                  _error = null;
                  unawaited(_follow());
                }),
                currencyCode: currency,
              ),
            if (!_checking && _remainingMinor == null && !_moneyOnly)
              NoticeBanner(
                text: t('history.refund_unchecked'),
                icon: 'exclamationmark.triangle',
              ),
            // An old sale's refund still leaves TODAY's drawer; say so
            // before the money moves.
            if (_plan?.crossesTill ?? false)
              NoticeBanner(
                text: t('history.refund_other_shift'),
                icon: 'exclamationmark.triangle',
              ),
            MoneyGoesBack(
              sheet: _waysKey,
              title: t('history.refund_method'),
              enabled: !_busy,
              canSplit: !_moneyOnly,
              onChanged: _changed,
            ),
            MadarSectionHeader(text: t('history.refund_reason')),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final (key, label) in _reasons)
                  MadarChip(
                    label: t(label),
                    selected: _reason == key,
                    enabled: !_busy,
                    onTap: () => setState(() {
                      _reason = key;
                      _error = null;
                    }),
                  ),
              ],
            ),
            MadarAskedFor(
              when: _error == _noteForOther,
              child: MadarField(
                controller: _note,
                placeholder: t(_reason == 'other' ? 'cash.note' : 'void.note'),
                kind: MadarFieldKind.note,
                glyph: MadarGlyph.note,
                enabled: !_busy,
                onChanged: (_) => _changed(),
              ),
            ),
          ],
        ),
        buttons: _SheetButtons(
          cancel: t('void.cancel'),
          onCancel: _busy ? null : () => Navigator.of(context).maybePop(false),
          confirm: MadarButton(
            label: t('history.refund_confirm'),
            glyph: MadarGlyph.receipt,
            loading: _busy || _checking,
            onTap: () => unawaited(_confirm()),
          ),
        ),
      ),
    );
  }
}

/// Reason chips, an optional note, one danger CTA. The stock goes back.
/// Pops `true` after a successful void.
class _VoidSheet extends ConsumerStatefulWidget {
  const _VoidSheet({required this.order});

  final OrderSummaryView order;

  @override
  ConsumerState<_VoidSheet> createState() => _VoidSheetState();
}

class _VoidSheetState extends ConsumerState<_VoidSheet> {
  final TextEditingController _note = TextEditingController();
  final GlobalKey _items = GlobalKey();

  static const List<(String, String)> _reasons = [
    ('mistake', 'void.reason_mistake'),
    ('customer', 'void.reason_customer'),
    ('quality', 'void.reason_quality'),
    ('other', 'void.reason_other'),
  ];

  @override
  void initState() {
    super.initState();
    unawaited(
      Future<void>.microtask(() async {
        if (!mounted) return;
        ref
            .read(moneyWaysProvider(voidWays(widget.order.id)).notifier)
            .start(const []);
        await ref.read(_voidFormProvider.notifier).open(widget.order.id);
      }),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// [units]: what the button said when it was pressed.
  Future<void> _confirm(int? units) async {
    final ok = await ref
        .read(_voidFormProvider.notifier)
        .confirm(
          orderId: widget.order.id,
          units: units,
          note: _note.text.trim(),
          askManager: (why) => askManager(
            context,
            ref,
            reason: why,
            capKey: 'orders.void',
            orderId: widget.order.id,
          ),
          askGuest: _askGuest,
        );
    if (ok && mounted) await Navigator.of(context).maybePop(true);
  }

  /// Back to the items with none picked: what is left is the person's to say.
  void _pickLeft() {
    unawaited(
      ref.read(_voidFormProvider.notifier).pickAll(widget.order.id, on: false),
    );
    if (_items.currentContext case final items?) {
      Scrollable.ensureVisible(items);
    }
  }

  /// Whether the guest had their money from the till that never confirmed its
  /// void. Turned away from: nothing is voided.
  Future<bool?> _askGuest(String question) {
    if (!mounted) return Future.value();
    final bridge = ref.read(bridgeProvider);
    return showMadarModal<bool>(
      context,
      builder: (sheet) => MadarModalBody(
        key: const ValueKey('hub.void_unconfirmed'),
        title: historyTr(bridge, 'void.title'),
        body: question,
        secondary: MadarModalAction(
          historyTr(bridge, 'hub.void_not_back'),
          () => Navigator.of(sheet).maybePop(false),
        ),
        primary: MadarModalAction(
          historyTr(bridge, 'hub.void_yes_back'),
          () => Navigator.of(sheet).maybePop(true),
        ),
      ),
    );
  }

  /// What goes: the items with how many of each, what that gives back, and the
  /// ways it goes back by.
  List<Widget> _what(_VoidFormState form, String currency) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => historyTr(bridge, key);
    final id = widget.order.id;
    final notifier = ref.read(_voidFormProvider.notifier);
    final sheet = form.sheet;
    final quiet = MadarType.bodySm.copyWith(color: colors.textSecondary);
    if (form.unread) {
      return [Text(t('void.items_unread'), style: quiet)];
    }
    if (sheet == null) {
      return const [SkeletonScope(child: SkeletonList(count: 2))];
    }
    // The last figures stay, greyed, while the new ones are worked out.
    final due = form.units == 0 || form.stuck ? null : form.shown;
    final settled = form.due != null;
    return [
      MadarSectionHeader(
        key: _items,
        text: t('void.items'),
        trailing: sheet.nothingLeft || sheet.lines.length < 2 && !form.lost
            ? null
            : MadarButton(
                label: t(form.all ? 'void.pick_none' : 'void.pick_all'),
                variant: MadarButtonVariant.ghost,
                size: MadarButtonSize.compact,
                enabled: !form.busy,
                onTap: () => unawaited(notifier.pickAll(id, on: !form.all)),
              ),
      ),
      if (sheet.wholeOnly case final why?)
        Text(why, style: quiet)
      else if (sheet.lines.isNotEmpty)
        // It opens with every item picked, as a void always was: said, so
        // that nobody voids the sale who meant one item.
        Text(
          key: const ValueKey('void.hint'),
          t(switch (form.units) {
            // Said above the buttons until the sheet is touched, then here.
            null when form.nowWhole && form.error == null =>
              'giveback.now_whole',
            null => 'void.all_picked',
            0 => 'void.none_picked',
            _ => 'void.some_picked',
          }),
          style: quiet,
        ),
      for (final line in sheet.lines)
        Row(
          key: ValueKey('void.line.${line.orderItemId}'),
          spacing: Space.sm,
          children: [
            Expanded(
              child: Text(
                [
                  line.name,
                  ?line.sizeLabel,
                  MadarFormat.ltr('×${line.soldQty}'),
                ].join(' · '),
                style: MadarType.body.copyWith(
                  color: line.leftQty > 0
                      ? colors.textPrimary
                      : colors.textMuted,
                ),
              ),
            ),
            MadarStepper(
              value: form.picked[line.orderItemId] ?? 0,
              max: line.leftQty,
              onChanged: form.busy
                  ? (_) {}
                  : (v) => unawaited(notifier.pick(id, line.orderItemId, v)),
            ),
          ],
        ),
      if (due != null) ...[
        Opacity(
          opacity: settled ? 1 : Opacities.disabled,
          child: MadarSummaryLine(
            key: const ValueKey('void.due'),
            label: t('void.goes_back'),
            minor: due.handedMinor,
            currency: currency,
            emphasis: true,
          ),
        ),
        if (due.tipMinor > 0)
          MadarSummaryLine(
            label: t('void.tip_in_it'),
            minor: due.tipMinor,
            currency: currency,
            muted: true,
          ),
        if (due.handedMinor > 0)
          MoneyGoesBack(
            sheet: voidWays(id),
            title: t('history.refund_method'),
            enabled: settled && !form.busy,
            onChanged: notifier.changed,
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final form = ref.watch(_voidFormProvider);
    // Held for the sheet's life, whatever is drawn of it.
    ref.watch(moneyWaysProvider(voidWays(widget.order.id)).select((_) => 0));
    final currency = ref.watch(
      shellProvider.select((s) => s.session?.currencyCode ?? ''),
    );
    final o = widget.order;
    String t(String key) => historyTr(bridge, key);
    String money(int minor) =>
        bridge.formatMoney(minor: minor, currency: currency, signed: false);
    // On a computer Enter confirms the void (it still needs its reason).
    return MadarEnterKey(
      onEnter: form.busy || form.loading
          ? null
          : () => unawaited(_confirm(form.units)),
      child: MadarSheetForm(
        refusal: switch (form.error) {
          null => null,
          // Never a dead end: what to press next.
          final error => [
            error.of(bridge),
            if (form.partGone)
              t(
                form.canPick
                    ? 'void.pick_what_is_left'
                    : 'void.refund_what_is_left',
              ),
          ].join(' '),
        },
        form: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [
            MadarHeader(
              title: t('void.title'),
              subtitle: '${saleTitle(bridge, o)} · ${money(o.totalMinor)}',
              actions: [
                MadarHeaderAction(
                  glyph: MadarGlyph.close,
                  tooltip: t('common.close'),
                  enabled: !form.busy,
                  onTap: () => Navigator.of(context).maybePop(false),
                ),
              ],
            ),
            Text(
              t('history.void_teach'),
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
            ..._what(form, currency),
            MadarSectionHeader(text: t('void.reason')),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final (key, label) in _reasons)
                  MadarChip(
                    label: t(label),
                    selected: form.reason == key,
                    enabled: !form.busy,
                    onTap: () =>
                        ref.read(_voidFormProvider.notifier).selectReason(key),
                  ),
              ],
            ),
            MadarAskedFor(
              when: form.error == _noteForOther,
              child: MadarField(
                controller: _note,
                placeholder: t(
                  form.reason == 'other' ? 'cash.note' : 'void.note',
                ),
                kind: MadarFieldKind.note,
                glyph: MadarGlyph.note,
                enabled: !form.busy,
                onChanged: (_) =>
                    ref.read(_voidFormProvider.notifier).changed(),
              ),
            ),
            if (!kEdition)
              Text(
                t('history.void_stock'),
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
            if (form.partGone && form.canPick)
              MadarButton(
                key: const ValueKey('void.pick_left'),
                label: t('void.pick_items'),
                variant: MadarButtonVariant.secondary,
                enabled: !form.busy,
                onTap: _pickLeft,
              ),
          ],
        ),
        buttons: _SheetButtons(
          cancel: t('void.cancel'),
          onCancel: form.busy
              ? null
              : () => Navigator.of(context).maybePop(false),
          confirm: MadarButton(
            key: const ValueKey('void.confirm'),
            // What it does, in so many words: the sale, or how many items.
            label: switch (form.units) {
              _ when form.stuck => t('history.retry'),
              null => t('history.void_sale'),
              0 => t('void.confirm_items'),
              final n =>
                bridge
                    .trCount(key: 'void.confirm_items', n: n)
                    .replaceAll('{count}', '$n'),
            },
            variant: form.stuck
                ? MadarButtonVariant.primary
                : MadarButtonVariant.danger,
            glyph: form.stuck ? null : MadarGlyph.trash,
            loading: form.busy || form.loading,
            onTap: () => unawaited(_confirm(form.units)),
          ),
        ),
      ),
    );
  }
}
