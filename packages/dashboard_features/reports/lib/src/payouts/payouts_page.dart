/// `/reports/payouts` Pay-outs (owner, 2026-12-12): what the drawers' cash
/// paid for, by the type each pay-out was given (Expense, Stock purchase,
/// Owner withdrawal, Staff payment, Bank deposit; none = Unspecified). The
/// same page as the web's (`src/features/reports/payouts/payouts-page.tsx`):
/// the same words, colours, sections, columns, defaults and export file.
///
/// - Offered to holders of `till.read.branch` only, like the Tills report
///   (plain `till.read` would answer the caller's own drawers under a title
///   that reads as the branch's). Without it: `Restricted` with the reports'
///   words, and nothing is asked for. Nothing shows while the rights load.
/// - Branch- and period-scoped like the Tills report: movements belong to
///   the tills OPENED in the scope's range, so the period's pay-outs equal
///   the Tills report's Pay-outs column. The type is a label: no figure here
///   changes a drawer, P&L or stock figure anywhere.
/// - Two reads: the report (tiles, trend, cash flow, items, splits; changing
///   the period size asks for it again, the other sections keep the last
///   answer meanwhile; refused past 5000 tills) and the list (refused past
///   5000 pay-outs: shorten the period, no Retry).
/// - The list's filters are remembered like every list's; a teller or item
///   is restored only in the branch it was picked in, and one the new
///   period does not have is dropped once the list answers.
/// - Export ([_export]): "By type" and "Every pay-out". The second is never
///   the on-screen list: the export walks `payouts/rows` page by page and
///   writes every pay-out matching the list's filters, so it works when the
///   list was refused. Off while either read is on its way, and when the
///   report failed; a page that fails writes no file.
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

/// The page's name in the list memory.
const String payoutsMemoryKey = 'reports.payouts';

/// The route's prefetch: both reads, keyed as the page keys them on open
/// (the period size the person last picked, else the range's default).
void prefetchPayouts(DashPrefetcher warm, Scope s) {
  final g = warm
      .read(dashListMemoryProvider)
      .recall(payoutsMemoryKey)
      .string('granularity');
  warm(
    payoutsReportProvider(
      payoutsKey(s, payoutGranularities.contains(g) ? g : null),
    ),
  );
  warm(payoutRowsProvider(payoutRowsKey(s)));
}

/// Rows asked for per page by the export (the endpoint's largest page).
const int payoutExportPage = 2000;

class PayoutsPage extends ConsumerStatefulWidget {
  const PayoutsPage({super.key});

  @override
  ConsumerState<PayoutsPage> createState() => _PayoutsPageState();
}

class _PayoutsPageState extends ConsumerState<PayoutsPage>
    with DashRememberedState {
  /// The period size the person picked; null = the range's default.
  String? _granularity;
  PayoutFilters _filters = const PayoutFilters();
  bool _exporting = false;

  /// The last report answered and its key: shown by every section but the
  /// trend while another period size of the same range loads.
  (PayoutsKey, PayoutsReport)? _last;

  @override
  String get memoryKey => payoutsMemoryKey;

  @override
  Map<String, Object?> get rememberedValues => {
    'granularity': _granularity,
    'type': _filters.type,
    'teller': _filters.teller,
    'item': _filters.item,
    'query': _filters.query,
  };

  @override
  void restoreRemembered(DashMemo m) {
    final g = m.string('granularity');
    _granularity = payoutGranularities.contains(g) ? g : null;
    // A teller or an item belongs to the branch it was picked in (the web's
    // `branchScoped`); the type and the note do not.
    _filters = PayoutFilters(
      type: m.string('type'),
      teller: m.sameBranch ? m.string('teller') : null,
      item: m.sameBranch ? m.string('item') : null,
      query: m.string('query') ?? '',
    );
  }

  static bool _sameRange(PayoutsKey a, PayoutsKey b) =>
      a.branchId == b.branchId && a.from == b.from && a.to == b.to;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final authz = ref.watch(authzProvider);
    final title = t('nav.reportsPayouts');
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
    final allBranches = scope.scopeBranchId == allBranchesId;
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
    // A teller or item the scope's list does not name is dropped once the
    // list has answered (the web's `useDropUnknown`).
    if (rq.hasValue) {
      final kept = _filters.withoutStale(rows);
      if (kept != _filters) {
        _filters = kept;
        rememberNow();
      }
    }

    // The export never reads the on-screen list, but waits for both reads
    // to settle; it needs the report (its "By type", its row count).
    final canExport =
        report != null &&
        reportError == null &&
        !q.awaitingFirst &&
        (rq.hasValue || rq.hasError);

    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    final cashFlow = PayoutCashFlowCard(report: report);
    final items = PayoutItemsCard(report: report);
    final byBranch = report == null ? null : payoutByBranch(report);

    final Widget analytics;
    if (reportError != null && report == null) {
      analytics = DashErrorState(
        key: const ValueKey('payouts-error'),
        // Past 5000 tills the report is refused as the Tills report is, in
        // its words, once for the page.
        message: isRangeRefused(reportError)
            ? t('reports.tills.rangeRefused')
            : errorMessage(reportError, t),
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
              message: isRangeRefused(reportError)
                  ? t('reports.tills.rangeRefused')
                  : errorMessage(reportError, t),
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
                Expanded(child: cashFlow),
                Expanded(child: items),
              ],
            )
          else ...[
            cashFlow,
            items,
          ],
          // One branch in scope: its split by branch is the tiles again.
          if (allBranches && byBranch != null && byBranch.length > 1)
            PayoutSplitCard(report: report, split: PayoutSplit.branch),
          PayoutSplitCard(report: report, split: PayoutSplit.teller),
        ],
      );
    }

    final count = report == null ? 0 : payoutCount(report);
    final c = context.madarColors;
    return DashPageScaffold(
      title: title,
      subtitleWidget: Row(
        key: const ValueKey('payouts-subtitle'),
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          DashIcon('calendar-range', size: IconSize.xs, color: c.textSecondary),
          Flexible(
            child: Text(
              // No figure until there is one: "EGP 0.00 paid out" while
              // loading is a false report.
              report != null && reportError == null && count > 0
                  ? t(
                      'reports.payouts.subtitle',
                      count: count,
                      args: {
                        'count': f.fmtNumber(count),
                        'amount': f.fmtMoney(payoutTotal(report)),
                      },
                    )
                  : t('reports.payouts.subtitleIdle'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          ),
        ],
      ),
      actions: [
        DashExportButton(
          key: const ValueKey('payouts-export'),
          compact: true,
          loading: _exporting,
          enabled: canExport && !_exporting,
          // Every pay-out of the scope: the walk's size, before filters.
          rowCount: report?.payoutRows,
          sheets: [
            DashExportSheet(t('reports.payouts.byType')),
            DashExportSheet(t('reports.payouts.list')),
          ],
          onExport: (pick) {
            if (report != null) _export(pick, report, _filters);
          },
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          analytics,
          DashChartCard(
            key: const ValueKey('payouts-list'),
            title: t('reports.payouts.list'),
            description: t('reports.payouts.listHint'),
            child: PayoutList(
              rows: rows,
              filters: _filters,
              onFilters: (v) => setState(() => _filters = v),
              showBranch: allBranches,
              loading: rq.awaitingFirst,
              error: rowsError == null
                  ? null
                  : rowsRefused
                  ? t('reports.payouts.rangeRefused')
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

  /// Every pay-out of the scope, page by page (newest first, a stable
  /// order), until a short page: never the on-screen list, which is refused
  /// past 5000. A row seen twice (one recorded mid-walk shifts the pages) is
  /// kept once. Any page failing throws: no file.
  Future<List<PayoutRow>> _walkRows(Scope scope, PayoutsReport report) async {
    final api = apiWithHeaders(
      ref.read(transportProvider),
      exportRequestHeaders,
    );
    final expected = report.payoutRows;
    final seen = <String>{};
    final all = await fetchAllPages<PayoutRow>(
      idOf: (r) => r.id,
      run: ref.read(exportRunProvider.notifier),
      (offset, _) async {
        final page = await api.reports.branchPayoutRows(
          branchId: scope.scopeBranchId,
          from: DateTime.parse(scope.from),
          to: DateTime.parse(scope.to),
          limit: payoutExportPage,
          offset: offset,
        );
        final got = offset + page.length;
        // A short page is the last; a full one is followed, whatever the
        // count said (the progress shows it while it is still ahead).
        return ExportPage(
          page,
          total: page.length < payoutExportPage
              ? got
              : (expected != null && expected > got ? expected : null),
        );
      },
    );
    return [
      for (final r in all)
        if (seen.add(r.id)) r,
    ];
  }

  /// "By type" (each type in the tiles' order, with the previous period and
  /// the change when the report has one, and a Total row) and "Every
  /// pay-out" (every row the list's [filters] keep), both under the period's
  /// dates. A PDF or CSV of "By type" alone needs no walk.
  Future<void> _export(
    DashExportPick pick,
    PayoutsReport report,
    PayoutFilters filters,
  ) async {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    final scope = ref.read(currentScopeProvider);
    final exporter = ref.read(exporterProvider);
    final byTypeOnly =
        ref.read(exportFormatProvider) != DashExportFormat.xlsx &&
        pick.sheet == 0;
    setState(() => _exporting = true);
    try {
      final rows = byTypeOnly
          ? const <PayoutRow>[]
          : filters.apply(await _walkRows(scope, report));
      if (!mounted) return;
      final title = t('nav.reportsPayouts');
      final period = t(
        'reports.payouts.period',
        args: {'from': f.fmtDate(scope.from), 'to': f.fmtDate(scope.to)},
      );
      final config = ExcelConfig(
        filename: 'Madar-$title',
        logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
        sheets: [
          ExcelSheet<PayoutTypeLine>(
            name: t('reports.payouts.byType'),
            title: title,
            subtitle: period,
            rows: payoutExportTypeRows(report),
            columns: payoutTypeExportColumns(
              t,
              withPrevious: hasPreviousPeriod(report),
            ),
          ),
          ExcelSheet<PayoutRow>(
            name: t('reports.payouts.list'),
            title: title,
            subtitle: period,
            rows: rows,
            columns: payoutExportColumns(t),
          ),
        ],
      );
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
    } on ExportCancelled catch (e) {
      if (mounted) DashToast.info(context, e.message(t));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}

/// The "Total" row's type: not a type, a label.
const String payoutExportTotalKey = '\u0000total';

/// "By type"'s rows: each type in the tiles' order (Unspecified and any
/// newer word included), then the Total.
List<PayoutTypeLine> payoutExportTypeRows(PayoutsReport r) => [
  ...payoutTypeLines(r),
  PayoutTypeLine(
    type: payoutExportTotalKey,
    amount: payoutTotal(r),
    count: payoutCount(r),
    previous: payoutPreviousTotal(r),
  ),
];

/// "By type"'s columns: Type, Pay-outs, Amount, and with a previous period
/// Previous period and Change (a percentage).
List<ExcelColumn<PayoutTypeLine>> payoutTypeExportColumns(
  Translator t, {
  required bool withPrevious,
}) => [
  ExcelColumn(
    header: t('reports.payouts.col.type'),
    accessor: (l) => l.type == payoutExportTotalKey
        ? t('reports.payouts.total')
        : payoutTypeLabel(t, l.type),
    type: ExcelColumnType.text,
    width: 22,
  ),
  ExcelColumn(
    header: t('reports.payouts.countCol'),
    accessor: (l) => l.count,
    type: ExcelColumnType.integer,
  ),
  ExcelColumn(
    header: t('reports.payouts.col.amount'),
    accessor: (l) => l.amount,
    type: ExcelColumnType.money,
  ),
  if (withPrevious) ...[
    ExcelColumn(
      header: t('reports.payouts.previousPeriod'),
      accessor: (l) => l.previous ?? 0,
      type: ExcelColumnType.money,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.change'),
      accessor: (l) => payoutChange(l.amount, l.previous ?? 0),
      type: ExcelColumnType.percent,
    ),
  ],
];

/// "Every pay-out"'s columns: Business day, When, Branch (always, in the
/// file), Recorded by, Type, Item, Note, Amount, Corrected and Expense
/// advance (Yes / No).
List<ExcelColumn<PayoutRow>> payoutExportColumns(Translator t) {
  String yesNo(bool v) => v ? t('common.yes') : t('common.no');
  return [
    ExcelColumn(
      header: t('reports.payouts.col.businessDate'),
      accessor: (r) => r.businessDate,
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.when'),
      accessor: (r) => r.createdAt,
      type: ExcelColumnType.dateTime,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.branch'),
      accessor: (r) => r.branchName,
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.recordedBy'),
      accessor: (r) => r.tellerName,
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.type'),
      accessor: (r) => payoutTypeLabel(t, r.payoutType),
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.item'),
      // The name; "Not named" for a stock purchase naming none; blank for
      // a type that has no item.
      accessor: (r) =>
          r.payoutItemName ??
          (r.payoutType == payoutStockPurchase
              ? t('tills.payoutItemNone')
              : ''),
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.note'),
      accessor: (r) => r.note,
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.col.amount'),
      accessor: (r) => r.amount,
      type: ExcelColumnType.money,
    ),
    ExcelColumn(
      header: t('reports.payouts.corrected'),
      accessor: (r) => yesNo(r.corrected),
      type: ExcelColumnType.text,
    ),
    ExcelColumn(
      header: t('reports.payouts.expenseAdvance'),
      accessor: (r) => yesNo(r.expenseAdvance),
      type: ExcelColumnType.text,
    ),
  ];
}
