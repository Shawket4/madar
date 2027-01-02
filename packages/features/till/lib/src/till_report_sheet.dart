/// The X / Z report — a till's figures on screen, with Print.
///
/// On the spec (docs/design/SPEC.md §15): the kit header (the report, whose
/// till, when it opened, whether the figures are the server's), stat cards
/// for the takings and the drawer, the payment methods and the drawer's cash
/// movements as tables, the arithmetic as summary lines, and the till's
/// orders — collapsed until asked for — in the same table Orders uses.
///
/// It used to be a picture of thermal paper: 11–13 pt figures, fixed ink in
/// both themes, and hand-built rows that agreed with no other screen. The
/// PRINTED report is still the core's (`renderTillReport`); this is the one
/// a person reads. Report, orders and print state live in
/// [tillReportProvider].
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show ReceiptSheet, moneyLegsText;
import 'package:feature_history/feature_history.dart' show OrdersTable;
import 'package:feature_till/src/figures_hidden.dart';
import 'package:feature_till/src/payout_fix_sheet.dart';
import 'package:feature_till/src/till_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The report sheet — Print WITHOUT closing the till. Shows the CURRENT
/// till's report by default, a pre-fetched [report] (Past tills), or a
/// named [tillId]'s (the till just closed). Works with no printer.
class TillReportSheet extends ConsumerStatefulWidget {
  /// Creates the report; a null [report] loads it.
  const TillReportSheet({
    super.key,
    this.report,
    this.tillId,
    this.closed = false,
    this.titleKey,
    this.onPrinted,
  });

  /// The pop-up's cap: room for the tables with the drawer beside them.
  static const double width = 1040;

  /// The header's i18n key instead of the report's own (Cash spot).
  final String? titleKey;

  /// Called once the report has printed (Cash spot records the print).
  final VoidCallback? onPrinted;

  /// Shown straight after a close: the title says the till is closed.
  final bool closed;

  /// A pre-fetched report, or null to load one on entry.
  final TillReportView? report;

  /// The till whose orders (and, with no [report], figures) are shown; null
  /// is the current till.
  final String? tillId;

  @override
  ConsumerState<TillReportSheet> createState() => _TillReportSheetState();
}

class _TillReportSheetState extends ConsumerState<TillReportSheet> {
  /// The presentation's provider key, minted once so the family state is
  /// stable across rebuilds.
  late final TillReportRequest _request = TillReportRequest(
    report: widget.report,
    tillId: widget.tillId,
  );

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final state = ref.watch(tillReportProvider(_request));
    final offline = ref.watch(
      tillConnectionProvider.select((c) => c.isOffline),
    );
    final notifier = ref.read(tillReportProvider(_request).notifier);
    final report = state.report;
    final layout = context.madarLayout;
    final subtitle = report == null
        ? null
        : [
            report.tellerName,
            '${t('till.open_since')} ${MadarFormat.isolate(bridge.formatStamp(rfc3339: report.openedAt))}',
          ].join(' · ');

    final Widget body;
    if (report == null && state.figuresHidden) {
      // The till's money is not this person's to see: the one
      // hidden panel, never a half-filled report.
      body = Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: FiguresHiddenPanel(closed: widget.closed),
      );
    } else if (report == null && state.loadError != null) {
      body = ErrorState(
        message: state.loadError!.of(bridge),
        retryLabel: t('history.retry'),
        onRetry: notifier.retry,
      );
    } else if (report == null) {
      body = const Padding(
        padding: EdgeInsetsDirectional.all(Space.xl),
        child: SkeletonScope(
          child: Column(
            spacing: Space.lg,
            children: [SkeletonBlock(height: 120), SkeletonList(count: 4)],
          ),
        ),
      );
    } else {
      // Pulled: the manual sync, then the report re-read from local rows.
      body = MadarRefresh(
        onRefresh: () => pullThenReread(ref, notifier.reload),
        child: SingleChildScrollView(
          physics: MadarRefresh.physics,
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: layout.gutter,
            vertical: Space.lg,
          ),
          child: _Report(report: report, request: _request),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            layout.gutter,
            Space.md,
            layout.gutter,
            0,
          ),
          child: MadarHeader(
            title: t(
              widget.titleKey ??
                  (widget.closed
                      ? 'till.closed_report_title'
                      : 'till.report_title'),
            ),
            subtitle: subtitle,
            actions: [
              if (report != null && !report.fromServer)
                Center(
                  child: MadarStatusPill(
                    MadarStatus(
                      t(offline ? 'chrome.offline' : 'till.unconfirmed'),
                      tone: MadarTone.warning,
                    ),
                  ),
                ),
              MadarHeaderAction(
                glyph: MadarGlyph.close,
                tooltip: t('common.close'),
                onTap: () => MadarSheet.close<void>(context),
              ),
            ],
          ),
        ),
        Expanded(child: body),
        const MadarHairline(),
        Padding(
          padding: EdgeInsetsDirectional.all(layout.gutter),
          child: Row(
            spacing: Space.md,
            children: [
              Expanded(
                child: _printFeedback(state.print, t) ?? const SizedBox(),
              ),
              MadarButton(
                label: state.print == TillPrintState.printing
                    ? t('receipt.printing')
                    : t('till.print_report'),
                glyph: MadarGlyph.printer,
                size: MadarButtonSize.compact,
                loading: state.print == TillPrintState.printing,
                enabled: report != null,
                onTap: () => unawaited(() async {
                  await notifier.printReport();
                  if (mounted &&
                      ref.read(tillReportProvider(_request)).print ==
                          TillPrintState.printed) {
                    widget.onPrinted?.call();
                  }
                }()),
              ),
              MadarButton(
                label: t('common.done'),
                variant: MadarButtonVariant.secondary,
                size: MadarButtonSize.compact,
                onTap: () => MadarSheet.close<void>(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Did the report print, find no printer, or fail — in words, beside the
  /// button that did it.
  Widget? _printFeedback(TillPrintState print, String Function(String) t) {
    final status = switch (print) {
      TillPrintState.printed => MadarStatus(
        t('receipt.printed'),
        tone: MadarTone.success,
      ),
      TillPrintState.noPrinter => MadarStatus(
        t('receipt.no_printer'),
        tone: MadarTone.warning,
      ),
      TillPrintState.failed => MadarStatus(
        t('receipt.print_failed'),
        tone: MadarTone.danger,
      ),
      TillPrintState.idle || TillPrintState.printing => null,
    };
    return status == null
        ? null
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: MadarStatusPill(status),
          );
  }
}

/// The figures.
class _Report extends ConsumerWidget {
  const _Report({required this.report, required this.request});

  final TillReportView report;
  final TillReportRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final r = report;
    final phone = context.madarLayout.isPhone;
    final declared = r.closingCashDeclaredMinor;
    // Counted minus expected: negative is a shortfall.
    final diff = declared == null ? null : declared - r.expectedCashMinor;

    Widget section(String label, Widget child, {Widget? trailing}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(text: label, trailing: trailing),
        child,
      ],
    );

    final cards = <Widget>[
      MadarStatCard(
        label: t('till.payments'),
        minor: r.totalPaymentsMinor,
        currency: currency,
        compact: phone,
      ),
      MadarStatCard(
        label: t('till.expected_cash'),
        minor: r.expectedCashMinor,
        currency: currency,
        compact: phone,
      ),
      if (declared != null)
        MadarStatCard(
          label: t('till.counted_cash'),
          minor: declared,
          currency: currency,
          compact: phone,
          status: diff == 0
              ? MadarStatus(t('tills.balanced'), tone: MadarTone.success)
              : diff! < 0
              ? MadarStatus(t('tills.short'), tone: MadarTone.danger)
              : MadarStatus(t('tills.over'), tone: MadarTone.warning),
        ),
    ];

    final lines = <Widget>[
      MadarSummaryLine(
        label: t('till.opening_cash'),
        minor: r.openingCashMinor,
        currency: currency,
      ),
      if (r.openingCashWasEdited && r.openingCashOriginalMinor != null)
        MadarSummaryLine(
          label: [
            t('till.opening_mismatch'),
            if ((r.openingCashEditReason ?? '').trim().isNotEmpty)
              r.openingCashEditReason!.trim(),
          ].join(' · '),
          minor: r.openingCashMinor - r.openingCashOriginalMinor!,
          currency: currency,
          signed: true,
          tone: MadarTone.warning,
        ),
      MadarSummaryLine(
        label: t('till.payments'),
        minor: r.totalPaymentsMinor,
        currency: currency,
      ),
      if (r.cashInMinor > 0)
        MadarSummaryLine(
          label: t('till.cash_in'),
          minor: r.cashInMinor,
          currency: currency,
          signed: true,
        ),
      if (r.cashOutMinor > 0)
        MadarSummaryLine(
          label: t('till.cash_out'),
          minor: -r.cashOutMinor,
          currency: currency,
        ),
      // Paid out by ways that never touched this drawer.
      for (final p in r.payoutsOther)
        MadarSummaryLine(
          label: t(
            'till.paid_out_by',
          ).replaceAll('{method}', bridge.paymentMethodLabel(code: p.method)),
          minor: p.amountMinor,
          currency: currency,
          muted: true,
        ),
      // Money given back from this drawer — its own line, with the cash slice
      // broken out because that is the only part the count can see.
      if (r.refundsIssuedMinor > 0)
        MadarSummaryLine(
          label:
              '${t('till.refunds')} · ${MadarFormat.ltr('${r.refundsIssuedCount}')}',
          minor: -r.refundsIssuedMinor,
          currency: currency,
        ),
      if (r.refundsIssuedMinor > 0 &&
          r.refundsIssuedCashMinor != r.refundsIssuedMinor)
        MadarSummaryLine(
          label: t('till.refunds_cash'),
          minor: -r.refundsIssuedCashMinor,
          currency: currency,
          muted: true,
        ),
      // Items voided on paid sales, the same way.
      if (r.voidsIssuedMinor > 0)
        MadarSummaryLine(
          key: const ValueKey('report.voids'),
          label:
              '${t('till.voids_by_line')} · ${MadarFormat.ltr('${r.voidsIssuedCount}')}',
          minor: -r.voidsIssuedMinor,
          currency: currency,
        ),
      if (r.voidsIssuedMinor > 0 &&
          r.voidsIssuedCashMinor != r.voidsIssuedMinor)
        MadarSummaryLine(
          label: t('till.voids_by_line_cash'),
          minor: -r.voidsIssuedCashMinor,
          currency: currency,
          muted: true,
        ),
      if (r.cashInRefundedSalesMinor > 0)
        MadarSummaryLine(
          label: t('till.cash_in_refunded'),
          minor: r.cashInRefundedSalesMinor,
          currency: currency,
          muted: true,
        ),
      if (r.cashTipsMinor > 0)
        MadarSummaryLine(
          label: t('till.cash_tips'),
          minor: r.cashTipsMinor,
          currency: currency,
          muted: true,
        ),
      MadarSummaryLine(
        label: t('till.expected_cash'),
        minor: r.expectedCashMinor,
        currency: currency,
        emphasis: true,
      ),
      // Told, not taken off: a voided sale was never in the figure.
      if (r.voidedAmountMinor > 0)
        MadarSummaryLine(
          label: t('history.voided'),
          minor: r.voidedAmountMinor,
          currency: currency,
          muted: true,
        ),
      if (declared != null && diff != null) ...[
        MadarSummaryLine(
          label: t('till.counted_cash'),
          minor: declared,
          currency: currency,
        ),
        MadarSummaryLine(
          label: t('till.difference'),
          minor: diff,
          currency: currency,
          signed: true,
          tone: diff == 0
              ? MadarTone.success
              : diff < 0
              ? MadarTone.danger
              : MadarTone.warning,
        ),
      ],
    ];

    // Facts about the till that are not money: the device it ran on and its
    // order numbers, the bills still open when it closed, and its flags.
    final colors = context.madarColors;
    final facts = <String>[
      if (r.deviceCode case final code?)
        [
          '${t('till.z_device')} ${MadarFormat.ltr(code)}',
          if (r.orderNumberFirst != null && r.orderNumberLast != null)
            MadarFormat.ltr(
              '$code-${r.orderNumberFirst}…$code-${r.orderNumberLast}',
            ),
        ].join(' · '),
      if ((r.oldBillsCount ?? 0) > 0)
        '${t('till.z_old_bills')} ${MadarFormat.ltr('${r.oldBillsCount}')}',
    ];
    final flags = <MadarStatus>[
      if (r.openedWhileAnotherOpen)
        MadarStatus(t('till.flagged_badge'), tone: MadarTone.warning),
      if (r.verification == 'unverified')
        MadarStatus(t('till.unverified_badge'), tone: MadarTone.warning),
    ];

    final sales = <Widget>[
      section(
        t('till.payment_methods'),
        MadarDataTable<TillReportPaymentLine>(
          scrollable: false,
          columns: [
            MadarColumn(
              id: 'method',
              label: t('history.col_payment'),
              text: (l) => bridge.paymentMethodLabel(code: l.method),
              flex: 3,
              emphasis: true,
              phone: MadarPhoneRole.title,
            ),
            MadarColumn(
              id: 'count',
              label: t('till.orders_col'),
              text: (l) => '${l.orderCount}',
              width: 96,
              align: MadarColumnAlign.end,
              mono: true,
              muted: true,
              phone: MadarPhoneRole.meta,
            ),
            MadarColumn.money(
              id: 'total',
              label: t('order.total'),
              minor: (l) => l.totalMinor,
              currency: currency,
              width: 160,
            ),
          ],
          state: MadarTableState.data(r.paymentLines),
          rowKey: (l) => l.method,
          empty: MadarEmptyContent(title: t('till.report_no_sales')),
        ),
      ),
      // "Who's serving?": the till's sales by the person picked at checkout
      // (else whoever was signed in) — only on a till where someone was.
      // The drawer is shared; this splits the attribution, not the cash.
      if (r.byPerson.isNotEmpty)
        section(
          t('till.z_by_person'),
          MadarDataTable<TillPersonLineView>(
            scrollable: false,
            columns: [
              MadarColumn(
                id: 'person',
                label: t('receipt.served_by'),
                text: (l) => l.name,
                flex: 3,
                emphasis: true,
                phone: MadarPhoneRole.title,
              ),
              MadarColumn(
                id: 'count',
                label: t('till.orders_col'),
                text: (l) => '${l.orderCount}',
                width: 96,
                align: MadarColumnAlign.end,
                mono: true,
                muted: true,
                phone: MadarPhoneRole.meta,
              ),
              MadarColumn.money(
                id: 'tips',
                label: t('order.tip'),
                minor: (l) => l.tipsMinor,
                currency: currency,
                width: 130,
              ),
              MadarColumn.money(
                id: 'total',
                label: t('order.total'),
                minor: (l) => l.totalMinor,
                currency: currency,
                width: 160,
              ),
            ],
            state: MadarTableState.data(r.byPerson),
            rowKey: (l) => l.personId ?? l.name,
            empty: MadarEmptyContent(title: t('till.report_no_sales')),
          ),
        ),
    ];
    final tax = <Widget>[
      // Tax and service charge on the sales, net of what refunds took back
      // (a partial refund takes back its share), and the waived charges.
      if (r.totalTaxMinor != 0 ||
          r.totalServiceChargeMinor != 0 ||
          r.serviceChargeWaivedCount > 0)
        section(
          t('order.tax'),
          Column(
            children: [
              MadarSummaryLine(
                label: t('till.total_tax'),
                minor: r.totalTaxMinor,
                currency: currency,
              ),
              if (r.totalServiceChargeMinor != 0)
                MadarSummaryLine(
                  label: t('till.total_service'),
                  minor: r.totalServiceChargeMinor,
                  currency: currency,
                ),
              if (r.serviceChargeWaivedCount > 0)
                MadarSummaryLine(
                  label:
                      '${t('till.service_waived')} '
                      '(${r.serviceChargeWaivedCount})',
                  minor: r.serviceChargeWaivedMinor,
                  currency: currency,
                  muted: true,
                ),
            ],
          ),
        ),
    ];
    final moves = <Widget>[
      if (r.reconciliation.isNotEmpty)
        section(
          t('till.z_reconciliation'),
          MadarDataTable<ReconciliationLineView>(
            scrollable: false,
            columns: [
              MadarColumn(
                id: 'method',
                label: t('history.col_payment'),
                text: (l) => [
                  l.label,
                  if ((l.note ?? '').trim().isNotEmpty) l.note!.trim(),
                ].join(' · '),
                flex: 3,
                emphasis: true,
                phone: MadarPhoneRole.title,
              ),
              MadarColumn.money(
                id: 'system',
                label: t('till.reconcile_system'),
                minor: (l) => l.systemTotalMinor,
                currency: currency,
                width: 150,
              ),
              MadarColumn(
                id: 'declared',
                label: t('till.reconcile_amount'),
                // Checked means it agreed with the system's figure, and only
                // a disagreement records its own.
                text: (l) => switch (l.declaredAmountMinor ??
                    (kEdition && l.status == 'checked'
                        ? l.systemTotalMinor
                        : null)) {
                  null => '—',
                  final minor => bridge.formatMoney(
                    minor: minor,
                    currency: currency,
                    signed: false,
                  ),
                },
                width: 150,
                align: MadarColumnAlign.end,
                mono: true,
                priority: 1,
                phone: MadarPhoneRole.meta,
              ),
              MadarColumn.status(
                id: 'status',
                label: t('history.col_status'),
                status: (l) => switch (l.status) {
                  'checked' => MadarStatus(
                    t('till.reconcile_checked'),
                    tone: MadarTone.success,
                  ),
                  'disagreed' => MadarStatus(
                    t('till.reconcile_disagree'),
                    tone: MadarTone.danger,
                  ),
                  _ => MadarStatus(t('till.reconcile_unreviewed')),
                },
                width: 170,
              ),
            ],
            state: MadarTableState.data(r.reconciliation),
            rowKey: (l) => l.method,
            empty: MadarEmptyContent(title: t('till.report_no_sales')),
          ),
        ),
      if (r.cashMovements.isNotEmpty)
        section(
          t('cash.title'),
          MadarDataTable<TillReportCashLine>(
            scrollable: false,
            columns: [
              MadarColumn(
                id: 'note',
                label: t('cash.note_col'),
                // A typed pay-out leads with its type and item (the core's
                // rule, as the printed Z report).
                text: (m) => bridge.cashLineLabel(
                  payoutType: m.payoutType,
                  item: m.payoutItemName,
                  note: m.note,
                  movedByName: m.movedByName,
                ),
                flex: 3,
                phone: MadarPhoneRole.title,
              ),
              MadarColumn(
                id: 'who',
                label: t('till.teller'),
                // Why it is struck through leads, as the ledger says it.
                text: (m) => [
                  ?m.payout?.status,
                  if (m.legs.isNotEmpty)
                    moneyLegsText(bridge, m.legs, currency),
                  m.movedByName,
                ].join(' · '),
                flex: 2,
                muted: true,
                priority: 2,
                phone: MadarPhoneRole.meta,
              ),
              MadarColumn(
                id: 'time',
                label: t('history.col_time'),
                text: (m) => bridge.formatStamp(rfc3339: m.createdAt),
                width: 120,
                mono: true,
                muted: true,
                priority: 1,
                phone: MadarPhoneRole.meta,
              ),
              MadarColumn.money(
                id: 'amount',
                label: t('cash.amount_col'),
                minor: (m) => m.amountMinor,
                currency: currency,
                width: 160,
              ),
            ],
            state: MadarTableState.data(r.cashMovements),
            rowKey: (m) => '${m.id}${m.createdAt}${m.amountMinor}${m.note}',
            empty: MadarEmptyContent(title: t('cash.empty')),
            struck: (m) => m.payout?.struck ?? false,
            trailing: r.cashMovements.any((m) => m.payout.hasButton)
                ? (context, m) => PayoutFixButton.maybe(
                    m.payout,
                    tile: true,
                    onDone: ref
                        .read(tillReportProvider(request).notifier)
                        .reload,
                  )
                : null,
          ),
        ),
      if (r.cashMovements.any((m) => m.payout.hasNote))
        PayoutFixNote([for (final m in r.cashMovements) ?m.payout]),
    ];
    final drawer = section(
      t('till.drawer'),
      MadarCard.column(spacing: 0, children: lines),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (flags.isNotEmpty || facts.isNotEmpty)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final f in flags) MadarStatusPill(f),
              for (final f in facts)
                Text(
                  f,
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
            ],
          ),
        if (phone)
          Column(spacing: Space.md, children: cards)
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.lg,
            children: [for (final c in cards) Expanded(child: c)],
          ),
        // What was sold and moved, with the drawer it leaves beside it, so
        // the count is read without scrolling past every table.
        MadarSplit(
          spacing: Space.xl,
          main: [...sales, ...moves],
          side: [drawer, ...tax],
          narrow: [...sales, ...tax, ...moves, drawer],
        ),
        _Orders(request: request),
      ],
    );
  }
}

/// Open a listed sale's receipt, or say why it cannot be read.
Future<void> previewTillOrder(
  BuildContext context,
  WidgetRef ref,
  OrderSummaryView order,
) async {
  final bridge = ref.read(bridgeProvider);
  final toasts = ref.read(appToastProvider.notifier);
  final ReceiptView receipt;
  try {
    receipt = await bridge.orderReceiptView(orderId: order.id);
  } on MadarError catch (e) {
    toasts.show(
      bridge.humanMessage(e),
      tone: ChipTone.danger,
      icon: 'xmark.circle',
    );
    return;
  }
  if (!context.mounted) return;
  await showMadarSheet<void>(
    context,
    size: SheetSize.large,
    builder: (_) => ReceiptSheet(receipt: receipt),
  );
}

/// The till's orders, collapsed until asked for — they cost a round trip
/// and a lot of rows.
class _Orders extends ConsumerWidget {
  const _Orders({required this.request});

  final TillReportRequest request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final state = ref.watch(tillReportProvider(request));
    final notifier = ref.read(tillReportProvider(request).notifier);
    final orders = state.orders;
    final MadarTableState<OrderSummaryView> table;
    if (orders == null && state.ordersError != null) {
      table = MadarTableState.error(
        message: state.ordersError!.of(bridge),
        retryLabel: t('history.retry'),
        onRetry: notifier.retry,
      );
    } else if (orders == null) {
      table = const MadarTableState.loading(rows: 3);
    } else {
      table = MadarTableState.data(orders);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(
          text: t('tills.orders'),
          trailing: MadarButton(
            label: t(state.expanded ? 'till.hide_orders' : 'till.show_orders'),
            glyph: state.expanded
                ? MadarGlyph.chevronUp
                : MadarGlyph.chevronDown,
            variant: MadarButtonVariant.ghost,
            size: MadarButtonSize.compact,
            onTap: notifier.toggleExpanded,
          ),
        ),
        if (state.expanded)
          OrdersTable(
            bridge: bridge,
            currency: bridge.currentSession()?.currencyCode ?? '',
            state: table,
            scrollable: false,
            empty: MadarEmptyContent(title: t('tills.no_orders')),
            onTap: (o) => unawaited(previewTillOrder(context, ref, o)),
            trailing: (context, o) => MadarGlyphTile(
              glyph: MadarGlyph.printer,
              semanticLabel: t('history.reprint'),
              onTap: () => unawaited(notifier.printOrder(o)),
            ),
          ),
      ],
    );
  }
}
