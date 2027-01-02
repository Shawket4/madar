/// Tills ▸ Pay-outs (owner, 2026-12-12): what the drawers' cash was paid out
/// FOR. Totals per type with the previous period beside them, the trend, the
/// split by branch and by who recorded it, stock purchases by item, where the
/// cash taken at the counter went, and every pay-out in a filterable list.
///
/// The type is a label: it changes no figure anywhere else (drawer, P&L, cost
/// of goods, stock). The figures follow the Tills report's rules (tills opened
/// in the period, a correction netted into what it corrects), so the pay-outs
/// here add up to that report's Pay-outs column.
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow, PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../shared/report_shared.dart';
import '../tills/tills_lib.dart' show isRangeRefused;
import 'payouts_lib.dart';
import 'payouts_list.dart';
import 'payouts_providers.dart';
import 'payouts_sections.dart';

/// Rows asked for per page by the export (the endpoint's largest page).
const int payoutExportPage = 2000;

class PayoutsTab extends ConsumerStatefulWidget {
  const PayoutsTab({required this.query, super.key});

  /// `gran` (day, week, month; none = the range decides) and the list's
  /// filters.
  final ReportQuery query;

  @override
  ConsumerState<PayoutsTab> createState() => _PayoutsTabState();
}

class _PayoutsTabState extends ConsumerState<PayoutsTab> {
  /// The last report answered and its key: shown by every section but the
  /// trend while another period size of the same range loads.
  (PayoutsKey, PayoutsReport)? _last;

  static bool _sameRange(PayoutsKey a, PayoutsKey b) =>
      a.branchId == b.branchId && a.from == b.from && a.to == b.to;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final allBranches = scope.isAllBranches;
    final key = payoutsKey(
      scope,
      widget.query.oneOf('gran', payoutGranularities),
    );
    final q = ref.watch(payoutsReportProvider(key));
    if (q.hasValue) _last = (key, q.requireValue);
    final last = _last;
    final carried = last != null && _sameRange(last.$1, key) ? last.$2 : null;
    final report = q.value ?? carried;
    final reportError = q.failed ? q.error : null;
    // Past 5,000 tills the report is refused, as the Tills report is: the
    // person's to fix by shortening the period, so no Retry.
    final reportRefused = isRangeRefused(reportError);

    final rowsKey = payoutRowsKey(scope);
    final rq = ref.watch(payoutRowsProvider(rowsKey));
    final rowsRefused = isRangeRefused(rq.failed ? rq.error : null);
    final list = ReportRows<PayoutRow>(
      rows: rq.value ?? const [],
      loading: rq.awaitingFirst,
      error: !rq.failed
          ? null
          : rowsRefused
          ? t('reports.payouts.rangeRefused')
          : rq.error,
      retrying: rq.failed && rq.isLoading,
      onRetry: rowsRefused
          ? null
          : () => ref.invalidate(payoutRowsProvider(rowsKey)),
    );
    // A teller or item the scope's list does not name is dropped once the
    // list has answered.
    final asked = PayoutFilters.of(widget.query);
    final filters = rq.hasValue ? asked.withoutStale(list.rows) : asked;

    final byBranch = report == null ? null : payoutByBranch(report);
    final typeTitle = t('reports.payouts.byType');
    final listTitle = t('reports.payouts.list');

    return ReportStack(
      children: [
        ReportExport(
          title: t.reportTab('payouts'),
          sheetNames: [typeTitle, listTitle],
          // The file's own size: every pay-out of the scope, whatever the
          // list on screen holds.
          rowCount: report?.payoutRows,
          // A list refused for its length leaves it on: the file reads the
          // pay-outs a page at a time.
          enabled:
              report != null &&
              reportError == null &&
              !q.awaitingFirst &&
              (rq.hasValue || rq.hasError),
          sheets: (pick) async {
            final r = report!;
            // Not read when only "By type" is asked for.
            final typeOnly =
                pick.sheet == 0 &&
                ref.read(exportFormatProvider) != DashExportFormat.xlsx;
            final every = typeOnly
                ? const <PayoutRow>[]
                : filters.apply(await walkPayouts(ref, scope, r));
            return [
              sheetOf(
                typeTitle,
                payoutTypeColumns(t, withPrevious: hasPreviousPeriod(r)),
                payoutExportTypeRows(r),
              ),
              sheetOf(
                listTitle,
                payoutColumns(
                  ref.read(paymentTProvider),
                  f,
                  showBranch: true,
                  showPaidBy: showsPaidBy(every),
                ),
                every,
              ),
            ];
          },
        ),
        if (reportError != null)
          DashErrorState(
            key: const ValueKey('payouts-error'),
            message: reportRefused
                ? t('reports.tills.rangeRefused')
                : errorMessage(reportError, t),
            onRetry: reportRefused
                ? null
                : () => ref.invalidate(payoutsReportProvider(key)),
            retrying: q.isLoading,
          )
        else ...[
          PayoutTiles(report: report),
          PayoutTrendCard(
            report: report,
            loading: q.awaitingFirst,
            granularity: key.granularity,
            onGranularity: (g) => widget.query.set(context, {'gran': g}),
            onGranularityIntent: (g) =>
                ref.warm(payoutsReportProvider(payoutsKey(scope, g))),
          ),
          ChartGrid(
            children: [
              PayoutCashFlowCard(report: report),
              PayoutItemsCard(report: report),
            ],
          ),
          // One branch in scope (or only one with pay-outs): its split by
          // branch is the tiles again.
          if (allBranches && byBranch != null && byBranch.length > 1)
            PayoutSplitCard(report: report, split: PayoutSplit.branch),
          PayoutSplitCard(report: report, split: PayoutSplit.teller),
        ],
        TableCard(
          key: const ValueKey('payouts-list'),
          title: listTitle,
          description: t('reports.payouts.listHint'),
          child: PayoutList(
            read: list,
            filters: filters,
            onFilters: (v) => widget.query.set(context, v.asQuery),
            showBranch: allBranches,
          ),
        ),
      ],
    );
  }
}

/// Every pay-out of the scope, page by page (newest first, a stable
/// order), until a short page: never the on-screen list, which is refused
/// past 5000. A row seen twice (one recorded mid-walk shifts the pages) is
/// kept once. Any page failing throws: no file.
Future<List<PayoutRow>> walkPayouts(
  WidgetRef ref,
  Scope scope,
  PayoutsReport report,
) async {
  final api = apiWithHeaders(ref.read(transportProvider), exportRequestHeaders);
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
List<ReportColumn<PayoutTypeLine>> payoutTypeColumns(
  Translator t, {
  required bool withPrevious,
}) => [
  ReportColumn(
    'type',
    t('reports.payouts.col.type'),
    (l) => l.type == payoutExportTotalKey
        ? t('reports.payouts.total')
        : payoutTypeLabel(t, l.type),
  ),
  ReportColumn(
    'count',
    t('reports.payouts.countCol'),
    (l) => l.count,
    type: ExcelColumnType.integer,
  ),
  ReportColumn(
    'amount',
    t('reports.payouts.col.amount'),
    (l) => l.amount,
    type: ExcelColumnType.money,
  ),
  if (withPrevious) ...[
    ReportColumn(
      'previous',
      t('reports.payouts.previousPeriod'),
      (l) => l.previous ?? 0,
      type: ExcelColumnType.money,
    ),
    ReportColumn(
      'change',
      t('reports.payouts.col.change'),
      (l) => payoutChange(l.amount, l.previous ?? 0),
      type: ExcelColumnType.percent,
    ),
  ],
];
