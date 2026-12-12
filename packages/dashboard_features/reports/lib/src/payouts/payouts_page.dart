/// `/reports/payouts` Pay-outs (owner, 2026-12-12): what the drawers' cash
/// paid for, by the type each pay-out was given (Expense, Stock purchase,
/// Owner withdrawal, Staff payment, Bank deposit; none = Unspecified).
///
/// - Offered to holders of `till.read.branch` only, like the Tills report
///   (plain `till.read` would answer the caller's own drawers under a title
///   that reads as the branch's). Without it: `Restricted` with the reports'
///   words, and nothing is asked for. Nothing shows while the rights load.
/// - Branch- and period-scoped like the Tills report: movements belong to
///   the tills OPENED in the scope's range, so the period's pay-outs equal
///   the Tills report's Pay-outs column. The type is a label: no figure here
///   changes a drawer, P&L or stock figure anywhere.
/// - Two reads: the report (totals, trend, splits, cash flow; changing the
///   period size asks for it again, the other sections keep the last
///   answer meanwhile) and the list (refused past 5000 rows: shorten the
///   period, no Retry).
/// - The header's Export writes the list as filtered and the totals by type.
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow, PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/report_shared.dart';
import '../tills_report/tills_lib.dart' show isRangeRefused;
import 'payouts_lib.dart';
import 'payouts_list.dart';
import 'payouts_providers.dart';
import 'payouts_sections.dart';

/// The route's page (`DashRoute.builder`).
Widget payoutsPageBuilder(BuildContext context, GoRouterState state) =>
    const PayoutsPage();

/// The route's prefetch: both reads, keyed as the page keys them on open
/// (the range's default period size).
void prefetchPayouts(DashPrefetcher warm, Scope s) {
  warm(payoutsReportProvider(payoutsKey(s)));
  warm(payoutRowsProvider(payoutRowsKey(s)));
}

class PayoutsPage extends ConsumerStatefulWidget {
  const PayoutsPage({super.key});

  @override
  ConsumerState<PayoutsPage> createState() => _PayoutsPageState();
}

class _PayoutsPageState extends ConsumerState<PayoutsPage>
    with DashRememberedState {
  /// The period size the person picked; null = the range's default.
  String? _granularity;
  PayoutSplit _split = PayoutSplit.branch;
  PayoutFilters _filters = const PayoutFilters();
  bool _exporting = false;

  /// The last report answered and its key: shown by every section but the
  /// trend while another period size of the same range loads.
  (PayoutsKey, PayoutsReport)? _last;

  @override
  String get memoryKey => 'reports.payouts';

  @override
  Map<String, Object?> get rememberedValues => {
    'granularity': _granularity,
    'split': _split.name,
  };

  @override
  void restoreRemembered(DashMemo m) {
    final g = m.string('granularity');
    _granularity = payoutGranularities.contains(g) ? g : null;
    _split = m.string('split') == PayoutSplit.teller.name
        ? PayoutSplit.teller
        : PayoutSplit.branch;
  }

  static bool _sameRange(PayoutsKey a, PayoutsKey b) =>
      a.branchId == b.branchId && a.from == b.from && a.to == b.to;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('reports.payouts.title');
    if (!authz.ready) {
      // As the shell's gate: nothing while the person's rights load, an
      // error with Retry if they could not be read.
      final error = authz.error;
      if (error == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: DashErrorState(
          title: t('shell.accessLoadError'),
          message: errorMessage(error, t),
          retryLabel: t('common.retry'),
          onRetry: () => ref.read(authzProvider.notifier).refresh(),
        ),
      );
    }
    if (!authz.can(Cap.tillReadBranch)) {
      return Restricted(title: title, who: t('reports.noAccess'));
    }

    final scope = ref.watch(currentScopeProvider);
    final key = payoutsKey(scope, _granularity);
    final q = ref.watch(payoutsReportProvider(key));
    if (q.hasValue) _last = (key, q.requireValue);
    final last = _last;
    final carried = last != null && _sameRange(last.$1, key) ? last.$2 : null;
    final report = q.value ?? carried;
    final reportError = q.failed ? q.error : null;

    final rowsKey = payoutRowsKey(scope);
    final rq = ref.watch(payoutRowsProvider(rowsKey));
    final rowsError = rq.failed ? rq.error : null;
    final rowsRefused = isRangeRefused(rowsError);
    final rows = rq.value ?? const <PayoutRow>[];
    final shown = _filters.apply(rows);

    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final split = PayoutSplitCard(
      report: report,
      split: _split,
      onSplit: (v) => setState(() => _split = v),
    );
    final items = PayoutItemsCard(report: report);

    final Widget analytics;
    if (reportError != null && report == null) {
      analytics = DashErrorState(
        key: const ValueKey('payouts-error'),
        message: errorMessage(reportError, t),
        // A 400 (a range the server will not read) is not helped by Retry.
        onRetry: isRangeRefused(reportError)
            ? null
            : () => ref.invalidate(payoutsReportProvider(key)),
        retrying: q.isLoading,
      );
    } else {
      analytics = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          PayoutTiles(report: report),
          if (reportError != null)
            DashErrorState(
              key: const ValueKey('payouts-error'),
              message: errorMessage(reportError, t),
              onRetry: isRangeRefused(reportError)
                  ? null
                  : () => ref.invalidate(payoutsReportProvider(key)),
              retrying: q.isLoading,
            )
          else
            PayoutTrendCard(
              report: report,
              loading: q.awaitingFirst,
              granularity: key.granularity,
              onGranularity: (g) => setState(() => _granularity = g),
              onGranularityIntent: (g) =>
                  ref.warm(payoutsReportProvider(payoutsKey(scope, g))),
            ),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.lg,
              children: [
                Expanded(flex: 2, child: split),
                Expanded(child: items),
              ],
            )
          else ...[
            split,
            items,
          ],
          PayoutCashFlowCard(report: report),
        ],
      );
    }

    return DashPageScaffold(
      title: title,
      subtitleWidget: const ReportPeriodSubtitle(),
      actions: [
        DashExportButton(
          key: const ValueKey('payouts-export'),
          compact: true,
          loading: _exporting,
          enabled: shown.isNotEmpty,
          rowCount: shown.length,
          sheets: [
            DashExportSheet(title),
            DashExportSheet(t('reports.payouts.byType')),
          ],
          onExport: (pick) => _export(pick, shown, report),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          analytics,
          DashChartCard(
            key: const ValueKey('payouts-list'),
            title: t('reports.payouts.listTitle'),
            description: t('reports.payouts.listHint'),
            child: PayoutList(
              rows: rows,
              filters: _filters,
              onFilters: (v) => setState(() => _filters = v),
              loading: rq.awaitingFirst,
              error: rowsError == null
                  ? null
                  : rowsRefused
                  ? t('reports.payouts.rowsRefused')
                  : errorMessage(rowsError, t),
              onRetry: rowsError == null || rowsRefused
                  ? null
                  : () => ref.invalidate(payoutRowsProvider(rowsKey)),
              retrying: rowsError != null && rq.isLoading,
            ),
          ),
        ],
      ),
    );
  }

  /// The list as filtered ("Pay-outs") and the totals by type with the
  /// previous period ("By type"), the period on the workbook.
  Future<void> _export(
    DashExportPick pick,
    List<PayoutRow> rows,
    PayoutsReport? report,
  ) async {
    final t = ref.read(tProvider);
    final scope = ref.read(currentScopeProvider);
    final exporter = ref.read(exporterProvider);
    final title = t('reports.payouts.title');
    final byType = t('reports.payouts.byType');
    final config = ExcelConfig(
      filename: 'Madar-$title',
      logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
      meta: t(scope.preset.labelKey, defaultValue: scope.preset.fallback),
      sheets: [
        ExcelSheet<PayoutRow>(
          name: title,
          title: title,
          rows: rows,
          columns: payoutExportColumns(t),
        ),
        ExcelSheet<PayoutTypeLine>(
          name: byType,
          title: byType,
          rows: report == null ? const [] : payoutTypeLines(report),
          columns: payoutTypeExportColumns(t),
        ),
      ],
    );
    setState(() => _exporting = true);
    try {
      if (config.sheets.every((s) => s.size == 0)) {
        DashToast.error(context, const ExportNothing().message(t));
        return;
      }
      final toast = DashToast.loading(context, t('excel.generating'));
      final out = await exporter.exportFile(config, pick);
      switch (out) {
        case ExportDone(savedTo: null):
          // The save was cancelled: nothing was written.
          toast.dismiss();
        case ExportDone():
          toast.update(DashToastKind.success, out.message(t));
        case ExportFailed():
        case ExportNothing():
          toast.update(DashToastKind.error, out.message(t));
      }
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

/// The list's export columns: the table's, plus the item's id-free name,
/// "Corrected" and "Expense advance" as yes/no.
List<ExcelColumn<PayoutRow>> payoutExportColumns(Translator t) => [
  ExcelColumn(
    header: t('reports.tills.businessDate'),
    accessor: (r) => r.businessDate,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.timeColumn'),
    accessor: (r) => r.createdAt,
    type: ExcelColumnType.dateTime,
  ),
  ExcelColumn(
    header: t('reports.tills.branch'),
    accessor: (r) => r.branchName,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.tills.branchRef'),
    accessor: (r) => r.branchCode,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.recordedBy'),
    accessor: (r) => r.tellerName,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.typeColumn'),
    accessor: (r) => payoutTypeLabel(t, r.payoutType),
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.itemColumn'),
    accessor: (r) => r.payoutItemName,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.noteColumn'),
    accessor: (r) => r.note,
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.amountColumn'),
    accessor: (r) => r.amount,
    type: ExcelColumnType.money,
  ),
  ExcelColumn(
    header: t('reports.payouts.corrected'),
    accessor: (r) => r.corrected,
    type: ExcelColumnType.bool,
  ),
  ExcelColumn(
    header: t('reports.payouts.expenseAdvance'),
    accessor: (r) => r.expenseAdvance,
    type: ExcelColumnType.bool,
  ),
];

/// The totals sheet: each type, its amount and count, the previous period
/// and the change (blank without one).
List<ExcelColumn<PayoutTypeLine>> payoutTypeExportColumns(Translator t) => [
  ExcelColumn(
    header: t('reports.payouts.typeColumn'),
    accessor: (l) => payoutTypeLabel(t, l.type),
    type: ExcelColumnType.text,
  ),
  ExcelColumn(
    header: t('reports.payouts.amountColumn'),
    accessor: (l) => l.amount,
    type: ExcelColumnType.money,
  ),
  ExcelColumn(
    header: t('reports.payouts.countColumn'),
    accessor: (l) => l.count,
    type: ExcelColumnType.integer,
  ),
  ExcelColumn(
    header: t('reports.payouts.previousColumn'),
    accessor: (l) => l.previous,
    type: ExcelColumnType.money,
  ),
  ExcelColumn(
    header: t('reports.payouts.changeColumn'),
    accessor: (l) => payoutChange(l.amount, l.previous),
    type: ExcelColumnType.percent,
  ),
];
