/// The till report (`features/tills/till-report-sheet.tsx` with
/// `reconciliation-table.tsx`, `till-spot-views.tsx`, `till-deductions.tsx`;
/// SELL-TIL-045–054, -062): an end-side panel (full screen on a phone), held
/// in the URL as `?report=<till id>`.
///
/// Section order: info, Sales, Payment summary, By person (only when someone
/// on the till was picked at checkout), Payment check, Cash reconciliation,
/// Spot reports viewed, Stock used, Cash movements.
///
/// A pay-out in Cash movements says what it was for (its type, and for a
/// stock purchase the item it names); one with no type says "Unspecified".
/// Pay-ins, safe drops and corrections read as before.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        CashMovementSummaryRow,
        DeductionLogRow,
        MethodPayoutRow,
        PaidLeg,
        ShiftSummary,
        TillDrawerOpen,
        TillPersonLine,
        TillReconciliationLine,
        TillReportResponse,
        TillSpotView;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payout_fix_dialog.dart';
import 'till_badges.dart';
import 'tills_data.dart';
import '../shared/error_text.dart';

/// The web's `sm:max-w-md`.
const double tillReportWidth = 448;

/// Opens the report panel; it shows the till [tillId] holds and closes
/// itself when [tillId] becomes null. [onOpenTill] switches it to another
/// till ("See the other till").
Future<void> showTillReport(
  BuildContext context, {
  required ValueListenable<String?> tillId,
  required ValueChanged<String> onOpenTill,
}) => showDashSidePanel<void>(
  context,
  width: tillReportWidth,
  builder: (_) => TillReportPanel(tillId: tillId, onOpenTill: onOpenTill),
);

/// The report as another area opens it (Reports › Tills): "See the other
/// till" switches it in place.
const TillReportOpener tillReportOpener = TillReportOpener(
  open: _openReport,
  warm: warmTillReport,
);

Future<void> _openReport(BuildContext context, String tillId) async {
  final id = ValueNotifier<String?>(tillId);
  await showTillReport(
    context,
    tillId: id,
    onOpenTill: (next) => id.value = next,
  );
}

class TillReportPanel extends StatefulWidget {
  const TillReportPanel({
    required this.tillId,
    required this.onOpenTill,
    super.key,
  });

  final ValueListenable<String?> tillId;
  final ValueChanged<String> onOpenTill;

  @override
  State<TillReportPanel> createState() => _TillReportPanelState();
}

class _TillReportPanelState extends State<TillReportPanel> {
  /// The panel's own route, kept so a URL change after the panel started
  /// closing never looks it up from a deactivated element.
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    widget.tillId.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    widget.tillId.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final route = _route;
    if (route == null || !route.isActive) return;
    if (widget.tillId.value == null) {
      final nav = route.navigator;
      if (nav == null) return;
      if (route.isCurrent) {
        nav.pop();
      } else {
        nav.removeRoute(route);
      }
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.tillId.value;
    if (id == null) return const SizedBox.shrink();
    return TillReportView(
      key: ValueKey(id),
      tillId: id,
      onOpenTill: widget.onOpenTill,
    );
  }
}

/// The shop hides a closed till's expected cash from this person
/// (`till_close_report`): said, with no Retry, since asking again is answered
/// the same.
bool _figuresHidden(Object? error) =>
    error is ApiException && error.code == 'TILL_FIGURES_HIDDEN';

/// The report of one till inside a [DashSurface].
class TillReportView extends ConsumerWidget {
  const TillReportView({
    required this.tillId,
    required this.onOpenTill,
    super.key,
  });

  final String tillId;
  final ValueChanged<String> onOpenTill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final report = ref.watch(tillReportProvider(tillId));
    final summary = ref.watch(tillSummaryProvider(tillId));
    final data = report.value;
    Widget body;
    if (report.failedFirst && _figuresHidden(report.error)) {
      body = DashErrorState(title: sellErrorText(report.error, t));
    } else if (report.failedFirst) {
      body = DashErrorState(
        title: t('tills.report.loadError'),
        onRetry: () => ref.invalidate(tillReportProvider(tillId)),
        retrying: report.isLoading,
      );
    } else if (data == null) {
      body = Column(
        key: const ValueKey('till-report-loading'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          for (var i = 0; i < 4; i++)
            const DashSkeleton(height: Space.xxl * 3, radius: Radii.card),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          _InfoCard(report: data, onOpenTill: onOpenTill),
          if (summary.value case final s?)
            _SalesCard(summary: s)
          else if (summary.failedFirst)
            DashErrorState(
              key: const ValueKey('till-summary-error'),
              title: t('tills.salesSummary'),
              message: sellErrorText(summary.error, t),
              onRetry: () => ref.invalidate(tillSummaryProvider(tillId)),
              retrying: summary.isLoading,
            ),
          _PaymentsCard(report: data),
          if (data.byPerson case final people? when people.isNotEmpty)
            TillByPerson(lines: people),
          if (data.reconciliation.isNotEmpty)
            ReconciliationTable(lines: data.reconciliation),
          _CashCard(report: data),
          TillSpotViews(tillId: tillId, tz: data.till.timezone),
          if (data.drawerOpens case final opens? when opens.isNotEmpty)
            TillDrawerOpens(opens: opens, tz: data.till.timezone),
          TillDeductions(tillId: tillId),
          if (data.payoutsByMethod case final ways?
              when ways.any((w) => !w.isCash))
            _WaysPaidOut(ways: ways),
          if (data.methodPayouts case final paid? when paid.isNotEmpty)
            _NotCashSection(report: data, paid: paid),
          if (data.cashMovements.isNotEmpty) _MovementsSection(report: data),
        ],
      );
    }
    return DashSurface(
      title: t('tills.report.title'),
      description: data?.till.tellerName ?? t('common.loading'),
      bodyPadding: const EdgeInsetsDirectional.all(Space.lg),
      body: body,
    );
  }
}

/// A label / figure line of a report card (`Row`).
class ReportLine extends StatelessWidget {
  const ReportLine({
    required this.label,
    required this.value,
    this.color,
    this.labelColor,
    this.small = false,
    this.indent = false,
    super.key,
  });

  final String label;
  final String value;

  /// Both words in this colour (a destructive "Voided").
  final Color? color;
  final Color? labelColor;
  final bool small;
  final bool indent;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final base = small ? DashType.small : DashType.body;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: indent ? Space.md : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.sm,
        children: [
          Expanded(
            child: Text(
              label,
              style: base.copyWith(
                color: labelColor ?? color ?? c.textSecondary,
              ),
            ),
          ),
          Text(
            dashFigure(value),
            textAlign: TextAlign.end,
            style: DashType.monoMedium.copyWith(
              fontSize: small ? 12 : 14,
              color: color ?? c.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.children,
    this.title,
    this.description,
    super.key,
  });

  final String? title;

  /// A line under [title] saying what the card counts.
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashCard(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          if (title != null)
            Semantics(
              header: true,
              child: Text(
                title!,
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
            ),
          if (description != null)
            Text(
              description!,
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          ...children,
        ],
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.xs),
    child: Divider(
      height: 1,
      thickness: 1,
      color: context.madarColors.hairline,
    ),
  );
}

class _InfoCard extends ConsumerWidget {
  const _InfoCard({required this.report, required this.onOpenTill});

  final TillReportResponse report;
  final ValueChanged<String> onOpenTill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final till = report.till;
    final device = [
      till.deviceCode,
      till.deviceLabel,
    ].where((s) => s != null && s.isNotEmpty).join(' · ');
    final range = report.orderNumberRange;
    String num(int? n) =>
        range.deviceCode != null && range.deviceCode!.isNotEmpty
        ? '${range.deviceCode}-${Strings.jsString(n)}'
        : Strings.jsString(n);
    final held = report.heldOrdersLeftOpen;
    final heldTotal = report.heldOrdersLeftOpenTotal;
    final badges = [
      if (VerificationBadge.shows(till.verification))
        VerificationBadge(verification: till.verification),
      if (till.openedWhileAnotherOpen)
        FlagBadge(till: till, onOpenOther: onOpenTill),
    ];
    return _ReportCard(
      key: const ValueKey('till-report-info'),
      children: [
        ReportLine(
          label: t('tills.opened'),
          value: fmt.fmtDateTime(till.openedAt, till.timezone),
        ),
        if (till.closedAt != null)
          ReportLine(
            label: t('tills.closed'),
            value: fmt.fmtDateTime(till.closedAt, till.timezone),
          ),
        if (device.isNotEmpty)
          ReportLine(label: t('tills.device'), value: device),
        if (range.first != null)
          ReportLine(
            label: t('tills.orderRange'),
            value: '${num(range.first)} – ${num(range.last)}',
          ),
        if (report.openBillsAtClose != null)
          ReportLine(
            label: t('tills.openBillsAtClose'),
            value: '${report.openBillsAtClose}',
          ),
        if (held != null && held != 0)
          ReportLine(
            label: t('tills.heldOrdersLeftOpen'),
            value: heldTotal != null
                ? '$held · ${fmt.fmtMoney(heldTotal)}'
                : '$held',
          ),
        if (report.oldBillsAtClose != null)
          ReportLine(
            label: t('tills.oldBillsAtClose'),
            value: '${report.oldBillsAtClose}',
          ),
        if (badges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: badges,
            ),
          ),
      ],
    );
  }
}

class _SalesCard extends ConsumerWidget {
  const _SalesCard({required this.summary});

  final ShiftSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final danger = DashTone.danger.foreground(context.madarColors);
    return _ReportCard(
      key: const ValueKey('till-summary'),
      title: t('tills.salesSummary'),
      children: [
        ReportLine(
          label: t('dashboard.orders'),
          value: '${summary.totalOrders}',
        ),
        ReportLine(
          label: t('dashboard.revenue'),
          value: fmt.fmtMoney(summary.totalRevenue),
        ),
        if (summary.totalDiscount != 0)
          ReportLine(
            label: t('nav.discounts'),
            value: fmt.fmtMoney(summary.totalDiscount),
          ),
        if (summary.totalTax != 0)
          ReportLine(
            label: t('tills.tax'),
            value: fmt.fmtMoney(summary.totalTax),
          ),
        if (summary.voidedOrders != 0)
          ReportLine(
            label: t('orders.voided'),
            value: '${summary.voidedOrders}',
            color: danger,
          ),
      ],
    );
  }
}

class _PaymentsCard extends ConsumerWidget {
  const _PaymentsCard({required this.report});

  final TillReportResponse report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    return _ReportCard(
      key: const ValueKey('till-payments'),
      title: t('tills.paymentSummary'),
      children: [
        if (report.paymentSummary.isEmpty)
          Text(
            t('common.noResults'),
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        else
          for (final p in report.paymentSummary)
            Row(
              spacing: Space.sm,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: paymentMethodLabel(t, p.paymentMethod),
                      children: [
                        TextSpan(
                          text: ' (${p.orderCount})',
                          style: DashType.small.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                ),
                Text(
                  dashFigure(fmt.fmtMoney(p.total)),
                  style: DashType.monoMedium.copyWith(
                    fontSize: 14,
                    color: c.textPrimary,
                  ),
                ),
              ],
            ),
        const _Rule(),
        Row(
          spacing: Space.sm,
          children: [
            Expanded(
              child: Text(
                t('tills.netPayments'),
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
            ),
            Text(
              dashFigure(fmt.fmtMoney(report.netPayments)),
              style: DashType.monoStrong.copyWith(
                fontSize: 14,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
        // Tips sit outside the method buckets and outside net payments.
        if (report.totalTips != 0) ...[
          const _Rule(),
          ReportLine(
            label: t('tills.tips'),
            value: fmt.fmtMoney(report.totalTips),
          ),
          if (report.cashTips != 0)
            ReportLine(
              label: t('tills.tipsCash'),
              value: fmt.fmtMoney(report.cashTips),
              small: true,
              indent: true,
            ),
        ],
        if (report.voidedAmount != 0)
          ReportLine(
            label: t('dashboard.voided'),
            value: fmt.fmtMoney(report.voidedAmount),
            color: DashTone.danger.foreground(c),
          ),
      ],
    );
  }
}

/// Below this the four By person columns are stacked per person.
const double _byPersonMinWidth = 340;

/// "By person" (teller pick): the till's sold sales by who served them, in
/// the server's order (largest first), each with its orders, total and tips.
/// The server sends the lines only once someone on the till was picked at
/// checkout, and the report shows the section only then. A person the server
/// cannot name reads "—".
class TillByPerson extends ConsumerWidget {
  const TillByPerson({required this.lines, super.key});

  final List<TillPersonLine> lines;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final figure = DashType.mono.copyWith(fontSize: 13, color: c.textPrimary);
    String name(TillPersonLine l) => l.name ?? '—';
    // A name reads in its own direction ("Mona Adel" in Arabic) but starts
    // on the line's start side, as the kit's table cells do.
    final start = Directionality.of(context) == TextDirection.rtl
        ? TextAlign.right
        : TextAlign.left;
    Widget keyed(int i, String column, Widget child) =>
        KeyedSubtree(key: ValueKey('by-person-$i-$column'), child: child);
    Widget table() => DashSheetTable(
      bare: true,
      compact: true,
      semanticLabel: t('tills.byPerson.title'),
      columns: [
        DashSheetColumn(t('tills.teller')),
        DashSheetColumn(t('dashboard.orders'), figures: true, minWidth: 0),
        DashSheetColumn(t('common.total'), figures: true, minWidth: 0),
        DashSheetColumn(t('tills.tips'), figures: true, minWidth: 0),
      ],
      rows: [
        for (final (i, l) in lines.indexed)
          DashSheetRow([
            keyed(
              i,
              'name',
              Text(
                name(l),
                textDirection: dashTextDirectionOf(name(l)),
                textAlign: start,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
            keyed(i, 'orders', Text('${l.orderCount}', style: figure)),
            keyed(
              i,
              'total',
              Text(dashFigure(fmt.fmtMoney(l.total)), style: figure),
            ),
            keyed(
              i,
              'tips',
              Text(dashFigure(fmt.fmtMoney(l.tips)), style: figure),
            ),
          ]),
      ],
    );
    // Too narrow for four columns (a phone): one block per person.
    Widget stacked() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, l) in lines.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            decoration: i == 0
                ? null
                : BoxDecoration(
                    border: Border(top: BorderSide(color: c.hairline)),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: DashMetrics.hair,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: keyed(
                        i,
                        'name',
                        Text(
                          name(l),
                          textDirection: dashTextDirectionOf(name(l)),
                          textAlign: start,
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    keyed(
                      i,
                      'total',
                      Text(
                        dashFigure(fmt.fmtMoney(l.total)),
                        style: DashType.monoMedium.copyWith(
                          fontSize: 14,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                keyed(
                  i,
                  'orders',
                  ReportLine(
                    label: t('dashboard.orders'),
                    value: '${l.orderCount}',
                    small: true,
                  ),
                ),
                keyed(
                  i,
                  'tips',
                  ReportLine(
                    label: t('tills.tips'),
                    value: fmt.fmtMoney(l.tips),
                    small: true,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    return _ReportCard(
      key: const ValueKey('till-by-person'),
      title: t('tills.byPerson.title'),
      description: t('tills.byPerson.hint'),
      children: [
        LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < _byPersonMinWidth ? stacked() : table(),
        ),
      ],
    );
  }
}

/// The per-method close check (SELL-TIL-050). Empty for tills closed before
/// the rework, and then not shown.
class ReconciliationTable extends ConsumerWidget {
  const ReconciliationTable({required this.lines, super.key});

  final List<TillReconciliationLine> lines;

  static DashTone _tone(String status) => switch (status) {
    'checked' => DashTone.success,
    'disagreed' => DashTone.danger,
    _ => DashTone.neutral,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    String pill(String status) => t.exists('tills.reconciliation.$status')
        ? t('tills.reconciliation.$status')
        : status;
    // The panel is too narrow for four columns: a block per method.
    final blocks = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, l) in lines.indexed)
          Container(
            key: ValueKey('reconciliation-line-${l.method}'),
            padding: const EdgeInsets.symmetric(vertical: Space.sm),
            decoration: i == 0
                ? null
                : BoxDecoration(
                    border: Border(top: BorderSide(color: c.hairline)),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: DashMetrics.hair,
              children: [
                Row(
                  spacing: Space.sm,
                  children: [
                    Expanded(
                      child: Text(
                        paymentMethodLabel(t, l.method),
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    DashStatusPill(
                      label: pill(l.status),
                      tone: _tone(l.status),
                      small: true,
                    ),
                  ],
                ),
                if (l.note != null && l.note!.isNotEmpty)
                  Text(
                    l.note!,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                if (l.changedAfterClose)
                  Text(
                    t(
                      'tills.reconciliation.changedAfterClose',
                      args: {'amount': fmt.fmtMoney(l.currentSystemTotal)},
                    ),
                    style: DashType.small.copyWith(
                      color: DashTone.warning.foreground(c),
                    ),
                  ),
                ReportLine(
                  label: t('tills.reconciliation.system'),
                  value: fmt.fmtMoney(l.systemTotal),
                  small: true,
                ),
                ReportLine(
                  label: t('tills.reconciliation.declared'),
                  value: l.declaredAmount != null
                      ? fmt.fmtMoney(l.declaredAmount)
                      : '—',
                  small: true,
                ),
              ],
            ),
          ),
      ],
    );
    return _ReportCard(
      key: const ValueKey('reconciliation-table'),
      title: t('tills.reconciliation.title'),
      children: [blocks],
    );
  }
}

class _CashCard extends ConsumerWidget {
  const _CashCard({required this.report});

  final TillReportResponse report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final till = report.till;
    final original = till.openingCashOriginal;
    final warn = DashTone.warning.foreground(c);
    final discrepancy = till.cashDiscrepancy;
    return _ReportCard(
      key: const ValueKey('till-cash'),
      title: t('tills.cashReconciliation'),
      children: [
        ReportLine(
          label: t('tills.openingCash'),
          value: fmt.fmtMoney(till.openingCash),
        ),
        if (till.openingCashWasEdited) ...[
          if (original != null)
            ReportLine(
              label: t('tills.expectedOpening'),
              value: fmt.fmtMoney(original),
              color: c.textSecondary,
            ),
          Container(
            key: const ValueKey('opening-edited'),
            padding: const EdgeInsets.all(Space.sm),
            decoration: BoxDecoration(
              color: DashTone.warning.wash(c),
              borderRadius: BorderRadius.circular(Radii.sm),
              border: Border.all(color: warn.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                Row(
                  spacing: Space.xs + 2,
                  children: [
                    DashIcon('alert-triangle', size: IconSize.xs, color: warn),
                    Expanded(
                      child: Text(
                        t('tills.openingEdited'),
                        style: DashType.bodyStrong.copyWith(color: warn),
                      ),
                    ),
                    if (original != null)
                      Text(
                        dashFigure(
                          '${till.openingCash - original > 0 ? '+' : ''}'
                          '${fmt.fmtMoney(till.openingCash - original)}',
                        ),
                        style: DashType.monoStrong.copyWith(
                          fontSize: 14,
                          color: warn,
                        ),
                      ),
                  ],
                ),
                if (till.openingCashEditReason case final reason?
                    when reason.isNotEmpty)
                  Text(
                    reason,
                    style: DashType.small.copyWith(color: c.textPrimary),
                  ),
              ],
            ),
          ),
        ],
        ReportLine(
          label: t('tills.cashIn'),
          value: fmt.fmtMoney(report.cashMovementsIn),
        ),
        ReportLine(
          label: t('tills.cashOut'),
          value: fmt.fmtMoney(report.cashMovementsOut),
        ),
        // Expected cash is already short of what was given back in cash.
        if ((report.refundsIssuedCount ?? 0) > 0) ...[
          ReportLine(
            label: t('tills.refunds'),
            value:
                '${report.refundsIssuedCount} · '
                '${fmt.fmtMoney(report.refundsIssuedAmount ?? 0)}',
          ),
          if (report.refundsIssuedCash != report.refundsIssuedAmount)
            ReportLine(
              label: t('tills.tipsCash'),
              value: fmt.fmtMoney(report.refundsIssuedCash ?? 0),
              small: true,
              indent: true,
            ),
        ],
        if ((report.cashInRefundedSales ?? 0) != 0)
          ReportLine(
            label: t('tills.cashInRefunded'),
            value: fmt.fmtMoney(report.cashInRefundedSales),
          ),
        if (till.closingCashSystem != null)
          ReportLine(
            label: t('tills.expectedCash'),
            value: fmt.fmtMoney(till.closingCashSystem),
          ),
        if (till.closingCashDeclared != null)
          ReportLine(
            label: t('tills.closingCash'),
            value: fmt.fmtMoney(till.closingCashDeclared),
          ),
        if (discrepancy != null) ...[
          const _Rule(),
          Builder(
            builder: (context) {
              final tone = discrepancy == 0
                  ? DashTone.success.foreground(c)
                  : DashTone.danger.foreground(c);
              return Row(
                key: const ValueKey('report-discrepancy'),
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: Text(
                      t('tills.discrepancy'),
                      style: DashType.bodyStrong.copyWith(color: tone),
                    ),
                  ),
                  Text(
                    dashFigure(fmt.fmtMoney(discrepancy)),
                    style: DashType.monoStrong.copyWith(
                      fontSize: 14,
                      color: tone,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Who looked at the till's spot report (SELL-TIL-052); shown only to
/// whoever holds `till.read`.
class TillSpotViews extends ConsumerWidget {
  const TillSpotViews({required this.tillId, this.tz, super.key});

  final String? tz;

  final String tillId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(authzStateProvider).can(Cap.tillRead)) {
      return const SizedBox.shrink();
    }
    final t = ref.watch(paymentTProvider);
    final c = context.madarColors;
    final q = ref.watch(tillSpotViewsProvider(tillId));
    final views = q.value;
    if (q.failedFirst) {
      return Semantics(
        liveRegion: true,
        child: Text(
          sellErrorText(q.error, t),
          key: const ValueKey('spot-views-error'),
          style: DashType.body.copyWith(color: c.textSecondary),
        ),
      );
    }
    if (views == null) {
      return const DashSkeleton(height: Space.xxl * 3, radius: Radii.card);
    }
    return Column(
      key: const ValueKey('till-spot-views'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t('tills.spotViews.title'),
          icon: 'eye',
          count: views.length,
        ),
        if (views.isEmpty)
          Text(
            t('tills.spotViews.empty'),
            key: const ValueKey('spot-views-empty'),
            style: DashType.body.copyWith(color: c.textSecondary),
          )
        else
          DashListCard(
            children: [for (final v in views) _SpotViewRow(view: v, tz: tz)],
          ),
      ],
    );
  }
}

class _SpotViewRow extends ConsumerWidget {
  const _SpotViewRow({required this.view, required this.tz});

  final String? tz;

  final TillSpotView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final meta = StringBuffer(dashFigure(fmt.fmtDateTime(view.viewedAt, tz)));
    if (view.approvedBy != null) {
      meta
        ..write(' · ')
        ..write(
          t(
            'tills.spotViews.unlockedBy',
            args: {'name': view.approvedByName ?? ''},
          ),
        );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.lg,
        vertical: Space.md,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  view.viewedByName,
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
                Text(
                  meta.toString(),
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          if (view.printed)
            DashBadge(
              t('tills.spotViews.printed'),
              key: const ValueKey('spot-view-printed'),
            ),
        ],
      ),
    );
  }
}

/// Every press of the till's own "Open drawer" button with no sale behind it
/// (sweep 2026-12-11): who, when, on which device. From the report itself.
class TillDrawerOpens extends ConsumerWidget {
  const TillDrawerOpens({required this.opens, this.tz, super.key});

  final String? tz;

  final List<TillDrawerOpen> opens;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      key: const ValueKey('till-drawer-opens'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t('tills.drawerOpens.title'),
          icon: 'wallet',
          count: opens.length,
        ),
        DashListCard(
          children: [
            for (final o in opens)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.lg,
                  vertical: Space.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      o.openedByName ?? t('tills.drawerOpens.unknown'),
                      style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                    ),
                    Text(
                      [
                        dashFigure(fmt.fmtDateTime(o.openedAt, tz)),
                        ?o.deviceCode,
                      ].join(' · '),
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// One line of "Stock used" (`DeductionTotal`).
class DeductionTotal {
  DeductionTotal(this.key, this.name, this.unit);

  final String key;
  final String name;
  final String unit;

  /// Net stock used: sales minus what voids/refunds put back.
  double used = 0;

  /// Put back by voids/refunds (positive).
  double returned = 0;
}

/// `summarizeDeductions`: one line per stock item and unit, most used first.
List<DeductionTotal> summarizeDeductions(List<DeductionLogRow> rows) {
  final byItem = <String, DeductionTotal>{};
  for (final r in rows) {
    final key = '${r.inventoryItemId}:${r.unit}';
    final cur = byItem[key] ??= DeductionTotal(key, r.itemName, r.unit);
    cur.used += r.quantityDeducted;
    if (r.quantityDeducted < 0) cur.returned -= r.quantityDeducted;
  }
  final out = byItem.values.toList()
    ..sort((a, b) {
      final d = b.used.compareTo(a.used);
      return d != 0 ? d : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  return out;
}

/// `qty`: rounded to 3 decimals with its unit.
String deductionQty(DashFormat fmt, double n, String unit) =>
    '${fmt.fmtNumber((n * 1000).round() / 1000)} ${fmt.fmtUnit(unit)}'.trim();

/// The stock the till's orders took (SELL-TIL-053); nothing when none.
class TillDeductions extends ConsumerWidget {
  const TillDeductions({required this.tillId, super.key});

  final String tillId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Stock is its own right: without it the report has no such section.
    if (!ref.watch(authzStateProvider).can(Cap.inventoryRead)) {
      return const SizedBox.shrink();
    }
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(tillDeductionsProvider(tillId));
    final rows = q.value;
    if (q.failedFirst) {
      return Semantics(
        liveRegion: true,
        child: Text(
          t('tills.deductions.loadError'),
          key: const ValueKey('deductions-error'),
          style: DashType.body.copyWith(color: c.textSecondary),
        ),
      );
    }
    if (rows == null) {
      return const DashSkeleton(height: Space.xxl * 3, radius: Radii.card);
    }
    final totals = summarizeDeductions(rows);
    if (totals.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('till-deductions'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(
          title: t('tills.deductions.title'),
          icon: 'package-minus',
          count: totals.length,
        ),
        DashListCard(
          children: [
            for (final d in totals)
              DashListRow(
                title: d.name,
                meta: d.returned > 0
                    ? t(
                        'tills.deductions.returned',
                        args: {'amount': deductionQty(fmt, d.returned, d.unit)},
                      )
                    : null,
                value: deductionQty(fmt, d.used, d.unit),
                numericValue: true,
              ),
          ],
        ),
      ],
    );
  }
}

/// Reversed by a fix or a cancellation: it stays listed, struck through.
bool payoutGone(CashMovementSummaryRow m) =>
    (m.cancelled ?? false) || (m.replaced ?? false);

/// A movement's facts: who and when, and for a pay-out first what it was for
/// (and the item a stock purchase names), "Unspecified" when it was recorded
/// without one; then whether a fix or a cancellation stands for it. Pay-ins,
/// safe drops and corrections read as before.
String movementMeta(
  Translator t,
  DashFormat fmt,
  CashMovementSummaryRow m, [
  String? tz,
]) {
  final out = m.kind == 'pay_out';
  final item = m.payoutItemName;
  return [
    if (out) payoutTypeLabel(t, m.payoutType),
    if (out && item != null && item.isNotEmpty) item,
    m.movedByName,
    MadarFormat.isolate(fmt.fmtDateTime(m.createdAt, tz)),
    if (out && (m.cancelled ?? false))
      t('tills.fix.wasCancelled', args: {'reason': m.cancelReason ?? ''})
    else if (out && (m.replaced ?? false))
      t('tills.fix.wasReplaced'),
  ].join(' · ');
}

class _MovementsSection extends ConsumerWidget {
  const _MovementsSection({required this.report});

  final TillReportResponse report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final moves = report.cashMovements;
    return Column(
      key: const ValueKey('till-movements'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(title: t('tills.cashMovements'), count: moves.length),
        DashListCard(
          children: [
            for (final m in moves)
              _MovementRow(
                key: ValueKey('till-movement:${m.id}'),
                row: m,
                payout: payoutOf(m, report),
                meta: movementMeta(t, fmt, m, report.till.timezone),
                amount: fmt.fmtMoneySigned(m.amount),
                gone: DashType.mono.copyWith(
                  fontSize: 14,
                  color: c.textSecondary,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// What was paid out, by the way it was paid. Only the cash left the drawer.
class _WaysPaidOut extends ConsumerWidget {
  const _WaysPaidOut({required this.ways});

  final List<PaidLeg> ways;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    return _ReportCard(
      key: const ValueKey('payouts-by-method'),
      title: t('tills.payoutsByWay'),
      children: [
        for (final w in ways)
          ReportLine(
            label: paymentMethodLabel(t, w.isCash ? 'cash' : w.method),
            value: fmt.fmtMoney(w.amount),
          ),
      ],
    );
  }
}

/// The pay-outs no drawer paid, or the part of one that it did not.
class _NotCashSection extends ConsumerWidget {
  const _NotCashSection({required this.report, required this.paid});

  final TillReportResponse report;
  final List<MethodPayoutRow> paid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    return Column(
      key: const ValueKey('till-payouts-not-cash'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        DashSectionHeader(title: t('tills.payoutsNotCash'), count: paid.length),
        DashListCard(
          children: [
            for (final p in paid)
              _MovementRow(
                key: ValueKey('till-payout:${p.id}'),
                row: _asMovement(p),
                // With a cash part, Fix is on that row: it is one pay-out.
                payout:
                    report.cashMovements.any(
                      (m) =>
                          m.actId == p.actId &&
                          canFixPayout(payoutOf(m, report)),
                    )
                    ? null
                    : payoutOfPart(p, report),
                meta:
                    '${paymentMethodLabel(t, p.method)} · '
                    '${movementMeta(t, fmt, _asMovement(p), report.till.timezone)}',
                amount: fmt.fmtMoneySigned(p.amount),
                gone: DashType.mono.copyWith(
                  fontSize: 14,
                  color: c.textSecondary,
                  decoration: TextDecoration.lineThrough,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

CashMovementSummaryRow _asMovement(MethodPayoutRow p) => CashMovementSummaryRow(
  id: p.id,
  amount: p.amount,
  kind: p.kind,
  note: p.note,
  movedByName: p.movedByName,
  createdAt: p.createdAt,
  payoutType: p.payoutType,
  payoutItemName: p.payoutItemName,
  cancelled: p.cancelled,
  cancelReason: p.cancelReason,
  replaced: p.replaced,
  actId: p.actId,
);

class _MovementRow extends ConsumerWidget {
  const _MovementRow({
    required this.row,
    required this.payout,
    required this.meta,
    required this.amount,
    required this.gone,
    super.key,
  });

  final CashMovementSummaryRow row;

  /// Null where another row of it has Fix.
  final PayoutToFix? payout;
  final String meta;
  final String amount;
  final TextStyle gone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(paymentTProvider);
    final struck = payoutGone(row);
    final line = DashListRow(
      variant: DashListRowVariant.ledger,
      signIn: row.amount >= 0,
      title: row.note.isNotEmpty
          ? row.note
          : t(row.amount < 0 ? 'tills.cashOut' : 'tills.cashIn'),
      meta: meta,
      wrapMeta: row.kind == 'pay_out',
      value: struck ? null : amount,
      numericValue: true,
      trailing: struck ? Text(dashFigure(amount), style: gone) : null,
    );
    final payout = this.payout;
    if (payout == null || !canFixPayout(payout)) return line;
    // Under the row: beside the figure it would leave the words no room.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line,
        Padding(
          padding: const EdgeInsetsDirectional.only(
            end: Space.lg,
            bottom: Space.md,
          ),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DashButton(
              key: ValueKey('payout-fix:${row.id}'),
              label: t('tills.fix.open'),
              semanticLabel: '${t('tills.fix.title')}: ${row.note}',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              onPressed: () => showPayoutFixDialog(context, payout),
            ),
          ),
        ),
      ],
    );
  }
}
