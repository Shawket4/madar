/// The Pay-outs page's analytics, each over the one report read, laid out as
/// the web's page (`src/features/reports/payouts/sections.tsx`), word for
/// word:
///
/// 1. [PayoutTiles]: "All pay-outs" then each type's (Unspecified its own,
///    a newer server's word after it), each with its count and the change
///    from the previous period. The change is a neutral line, not the kit's
///    trend pill: the pill tints a rise green, and more cash paid out is not
///    good news.
/// 2. [PayoutTrendCard]: stacked by type, Daily, Weekly (from Saturday) or
///    Monthly, with a legend of every type and its period total.
/// 3. [PayoutCashFlowCard] and [PayoutItemsCard] side by side: where the
///    drawers' cash went, a line per cost type down to what was left in
///    them; stock purchases by the inventory item they name.
/// 4. [PayoutSplitCard] twice: by branch (All branches, more than one
///    branch) and by who recorded them, a column per type.
///
/// Each type has one colour on every chart ([payoutTypeColorOf]), the web's
/// table, never the series index.
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_shared.dart';
import 'payouts_lib.dart';

/// A type's glyph on its tile.
String payoutTypeIcon(String? type) => switch (type) {
  'expense' => 'receipt',
  'stock_purchase' => 'package',
  'owner_withdrawal' => 'user-round',
  'staff_payment' => 'users',
  'bank_deposit' => 'landmark',
  null => 'circle-help',
  _ => 'banknote',
};

/// A type's colour, the same on both dashboards (the web's
/// `PAYOUT_TYPE_COLORS`, chosen so stacked neighbours stay apart for
/// colour-blind readers): Expense the brand, Stock purchase violet, Owner
/// withdrawal warning, Staff payment info, Bank deposit success;
/// Unspecified and a word this build does not know a neutral grey.
Color payoutTypeColorOf(MadarColors c, String? type) => switch (type) {
  'expense' => c.brand,
  'stock_purchase' => c.chartViolet,
  'owner_withdrawal' => c.warning,
  'staff_payment' => c.info,
  'bank_deposit' => c.success,
  // `color-mix(in oklab, var(--muted-foreground) 70%, var(--card))`.
  _ => Color.lerp(c.textSecondary, c.card, 0.3)!,
};

/// [payoutTypeColorOf] in [context]'s theme.
Color payoutTypeColor(BuildContext context, String? type) =>
    payoutTypeColorOf(context.madarColors, type);

/// A tile's change line: "12.5% more than the previous period", "None in
/// the previous period", "Same as the previous period", or null (no
/// previous period, or nothing in either).
String? payoutChangeText(
  Translator t,
  DashFormat f,
  int current,
  int? previous,
) {
  final change = payoutChangeOf(current, previous);
  String pct() => dashFigure(f.fmtPercent(change.ratio));
  return switch (change.kind) {
    PayoutChangeKind.none => null,
    PayoutChangeKind.fresh => t('reports.payouts.changeNew'),
    PayoutChangeKind.same => t('reports.payouts.changeSame'),
    PayoutChangeKind.up => t('reports.payouts.changeUp', args: {'pct': pct()}),
    PayoutChangeKind.down => t(
      'reports.payouts.changeDown',
      args: {'pct': pct()},
    ),
  };
}

/// "All pay-outs" and one tile per type, each with its count and change.
class PayoutTiles extends ConsumerWidget {
  const PayoutTiles({required this.report, super.key});

  /// Null while it loads.
  final PayoutsReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    final lines = r == null
        ? [
            for (final ty in [...payoutTypes, null])
              PayoutTypeLine(type: ty, amount: 0, count: 0),
          ]
        : payoutTypeLines(r);
    String count(int n) => t(
      'reports.payouts.countShort',
      count: n,
      args: {'count': f.fmtNumber(n)},
    );
    final total = r == null ? 0 : payoutTotal(r);
    return DashFigures(
      key: const ValueKey('payouts-tiles'),
      items: [
        DashLedgerItem(
          key: 'payouts-tile:total',
          label: t('reports.payouts.allPayouts'),
          value: total,
          format: DashStatFormat.money,
          icon: 'banknote',
          loading: r == null,
          hint: r == null ? null : count(payoutCount(r)),
          note: r == null
              ? null
              : payoutChangeText(t, f, total, payoutPreviousTotal(r)),
        ),
        for (final l in lines)
          DashLedgerItem(
            key: 'payouts-tile:${payoutTypeKey(l.type)}',
            label: payoutTypeLabel(t, l.type),
            value: l.amount,
            format: DashStatFormat.money,
            icon: payoutTypeIcon(l.type),
            loading: r == null,
            hint: r == null ? null : count(l.count),
            note: r == null
                ? null
                : payoutChangeText(t, f, l.amount, l.previous),
          ),
      ],
    );
  }
}

/// The trend's x labels: a day ("5 Dec"), a week by its Saturday, a month
/// ("Dec 2026").
String payoutPeriodLabel(DashFormat f, String ymd, String granularity) =>
    f.fmtPeriod(
      '${ymd}T00:00:00',
      granularity == 'month'
          ? PeriodGranularity.monthly
          : PeriodGranularity.daily,
    );

/// Pay-outs over the period, stacked by type, with the period-size switch
/// and a legend of every type in it and its period total (shown with one
/// type too: colour is never the only cue).
class PayoutTrendCard extends ConsumerWidget {
  const PayoutTrendCard({
    required this.report,
    required this.loading,
    required this.granularity,
    required this.onGranularity,
    this.onGranularityIntent,
    super.key,
  });

  final PayoutsReport? report;

  /// The read for [granularity] is on its way (the other sections may still
  /// show the last answer).
  final bool loading;
  final String granularity;
  final ValueChanged<String> onGranularity;

  /// A period size is about to be picked: warm its read.
  final ValueChanged<String>? onGranularityIntent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final r = report;
    final Widget child;
    Widget? legend;
    if (loading || r == null) {
      child = const DashSkeleton(height: 240, radius: Radii.xs);
    } else {
      final trend = payoutTrend(
        r,
        fromDate: localDateParam(f, scope.from),
        toDate: localDateParam(f, scope.to),
      );
      if (trend.isEmpty) {
        child = DashEmptyState(
          framed: false,
          title: t('reports.payouts.empty'),
        );
      } else {
        final totals = <String?, int>{};
        for (final x in r.totals) {
          totals[x.payoutType] = (totals[x.payoutType] ?? 0) + x.amount;
        }
        legend = Semantics(
          key: const ValueKey('payouts-legend'),
          container: true,
          label: t('reports.payouts.legend'),
          child: DashChartLegend(
            items: [
              for (final ty in trend.types)
                DashLegendItem(
                  label: payoutTypeLabel(t, ty),
                  color: payoutTypeColor(context, ty),
                  value: f.fmtMoney(totals[ty] ?? 0),
                ),
            ],
          ),
        );
        child = Semantics(
          container: true,
          image: true,
          label: t(
            'reports.payouts.trendSummary',
            args: {'total': f.fmtMoney(payoutTotal(r))},
          ),
          excludeSemantics: true,
          child: DashBarChart(
            key: const ValueKey('payouts-trend-chart'),
            labels: [
              for (final p in trend.periods)
                payoutPeriodLabel(f, p, r.granularity),
            ],
            series: [
              for (final ty in trend.types)
                DashSeries(
                  label: payoutTypeLabel(t, ty),
                  values: [for (final v in trend.amounts[ty]!) v / 1],
                  color: payoutTypeColor(context, ty),
                ),
            ],
            stacked: true,
            ltr: true,
            // The card's legend names every type, one included.
            legend: false,
            formatY: f.fmtMoneyCompact,
            formatValue: f.fmtMoney,
          ),
        );
      }
    }
    return DashChartCard(
      key: const ValueKey('payouts-trend'),
      title: t('reports.payouts.trend'),
      description: granularity == 'week' ? t('reports.payouts.weekHint') : null,
      legend: legend,
      actions: [
        DashSegmentedControl<String>(
          key: const ValueKey('payouts-granularity'),
          semanticLabel: t('reports.payouts.groupBy'),
          value: granularity,
          onChanged: onGranularity,
          onIntent: onGranularityIntent,
          options: [
            DashOption(value: 'day', label: t('reports.payouts.byDay')),
            DashOption(value: 'week', label: t('reports.payouts.byWeek')),
            DashOption(value: 'month', label: t('reports.payouts.byMonth')),
          ],
        ),
      ],
      child: child,
    );
  }
}

/// Which split a [PayoutSplitCard] shows.
enum PayoutSplit { branch, teller }

/// By branch or by who recorded them: the name, a column per type paid out
/// (the page's order), the total and the count, largest first.
class PayoutSplitCard extends ConsumerWidget {
  const PayoutSplitCard({required this.report, required this.split, super.key});

  final PayoutsReport? report;
  final PayoutSplit split;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = report;
    final rows = r == null
        ? const <PayoutSplitRow>[]
        : (split == PayoutSplit.branch ? payoutByBranch(r) : payoutByTeller(r));
    final types = payoutSplitTypes(rows);
    final nameLabel = split == PayoutSplit.branch
        ? t('reports.payouts.col.branch')
        : t('reports.payouts.col.recordedBy');
    return DashChartCard(
      key: ValueKey('payouts-split:${split.name}'),
      title: split == PayoutSplit.branch
          ? t('reports.payouts.byBranch')
          : t('reports.payouts.byTeller'),
      child: DashDataTable<PayoutSplitRow>(
        key: ValueKey('payouts-split-table:${split.name}'),
        framed: false,
        rows: rows,
        rowKey: (row) => row.key,
        loading: r == null,
        empty: DashEmptyState(framed: false, title: t('reports.payouts.empty')),
        columns: [
          DashColumn<PayoutSplitRow>(
            id: 'name',
            label: nameLabel,
            phone: DashPhoneRole.title,
            minWidth: 128,
            text: (row) => row.name,
            cell: (context, row) => MadarClippedText(
              row.name,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
          ),
          for (final ty in types)
            DashColumn<PayoutSplitRow>(
              id: 'type:${payoutTypeKey(ty)}',
              label: payoutTypeLabel(t, ty),
              numeric: true,
              minWidth: 120,
              text: (row) => f.fmtMoney(row.byType[ty] ?? 0),
              sortValue: (row) => row.byType[ty] ?? 0,
            ),
          DashColumn<PayoutSplitRow>(
            id: 'total',
            label: t('reports.payouts.total'),
            numeric: true,
            minWidth: 120,
            text: (row) => f.fmtMoney(row.total),
            figure: (row) => f.fmtMoney(row.total),
            sortValue: (row) => row.total,
            cell: (context, row) => Text(
              dashFigure(f.fmtMoney(row.total)),
              maxLines: 1,
              softWrap: false,
              style: DashType.monoStrong.copyWith(color: c.textPrimary),
            ),
          ),
          DashColumn<PayoutSplitRow>(
            id: 'count',
            label: t('reports.payouts.countCol'),
            numeric: true,
            minWidth: 72,
            text: (row) => f.fmtNumber(row.count),
            sortValue: (row) => row.count,
          ),
        ],
      ),
    );
  }
}

/// Stock purchases by the item they name, largest first, each with a bar
/// against the largest and its share of every stock purchase; an item whose
/// purchases were all corrected is left out.
class PayoutItemsCard extends ConsumerWidget {
  const PayoutItemsCard({required this.report, super.key});

  final PayoutsReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = report;
    final items = r == null ? null : payoutStockItems(r);
    final Widget child;
    if (items == null) {
      child = const DashSkeleton(height: 160, radius: Radii.xs);
    } else if (items.isEmpty) {
      child = DashEmptyState(
        framed: false,
        icon: 'package',
        title: t('reports.payouts.noStockPurchases'),
      );
    } else {
      final top = items.first.amount;
      final all = items.fold<int>(0, (s, i) => s + i.amount);
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.hairline),
            Builder(
              builder: (context) {
                final line = t(
                  'reports.payouts.itemLine',
                  count: item.count,
                  args: {
                    'count': f.fmtNumber(item.count),
                    'share': f.fmtShare(item.amount, all),
                  },
                );
                final unnamed = item.itemId == null;
                return Padding(
                  key: ValueKey('payouts-item:${item.itemId ?? payoutNoItem}'),
                  padding: const EdgeInsets.symmetric(vertical: Space.sm + 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.xs + 2,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        spacing: Space.md,
                        children: [
                          Expanded(
                            child: MadarClippedText(
                              unnamed
                                  ? t('tills.payoutItemNone')
                                  : (item.itemName ?? '—'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: unnamed
                                  ? DashType.body.copyWith(
                                      color: c.textSecondary,
                                    )
                                  : DashType.bodyMedium.copyWith(
                                      color: c.textPrimary,
                                    ),
                            ),
                          ),
                          Text(
                            dashFigure(f.fmtMoney(item.amount)),
                            maxLines: 1,
                            softWrap: false,
                            style: DashType.body.copyWith(
                              color: c.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Row(
                        spacing: Space.sm,
                        children: [
                          Expanded(
                            child: DashProgressBar(
                              value: item.amount.toDouble(),
                              max: top.toDouble(),
                              semanticLabel: line,
                            ),
                          ),
                          Text(
                            line,
                            maxLines: 1,
                            softWrap: false,
                            style: DashType.small.copyWith(
                              color: c.textSecondary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      );
    }
    return DashChartCard(
      key: const ValueKey('payouts-items'),
      title: t('reports.payouts.stockItems'),
      description: t('reports.payouts.stockItemsHint'),
      child: child,
    );
  }
}

/// Where the drawers' cash went: cash taken at the counter and pay-ins in;
/// a line per cost type, owner withdrawals, bank deposits and safe drops
/// out; adjustments either way (when there are any); what was left in the
/// drawers at the foot. The lines add up (`left_in_drawers`), opening floats
/// left out (the footnote says why).
class PayoutCashFlowCard extends ConsumerWidget {
  const PayoutCashFlowCard({required this.report, super.key});

  final PayoutsReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = report;
    String minus(int piastres) => f.fmtMoneySigned(-piastres);
    final Widget child;
    if (r == null) {
      child = const DashSkeleton(height: 240, radius: Radii.xs);
    } else if (r.cashFlow.tills == 0) {
      child = DashEmptyState(
        framed: false,
        title: t('reports.payouts.noTills'),
      );
    } else {
      final flow = r.cashFlow;
      final lines = payoutCashFlowLines(r);
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _FlowLine(
            id: 'cash_taken',
            label: t('reports.payouts.cashTaken'),
            text: f.fmtMoney(flow.netCashPayment),
          ),
          _FlowLine(
            id: 'pay_ins',
            label: t('reports.payouts.payIns'),
            text: f.fmtMoneySigned(flow.payIns),
          ),
          for (final cost in lines.costs)
            _FlowLine(
              id: 'cost:${payoutTypeKey(cost.type)}',
              label: payoutTypeLabel(t, cost.type),
              text: minus(cost.amount),
            ),
          _FlowLine(
            id: 'owner_withdrawals',
            label: t('reports.payouts.ownerWithdrawals'),
            text: minus(lines.owner),
          ),
          _FlowLine(
            id: 'bank_deposits',
            label: t('reports.payouts.bankDeposits'),
            text: minus(lines.bank),
          ),
          _FlowLine(
            id: 'safe_drops',
            label: t('reports.payouts.safeDrops'),
            text: minus(flow.safeDrops),
          ),
          if (flow.cashAdjustments != 0)
            _FlowLine(
              id: 'adjustments',
              label: t('reports.payouts.adjustments'),
              text: f.fmtMoneySigned(flow.cashAdjustments),
            ),
          _FlowLine(
            id: 'left_in_drawers',
            label: t('reports.payouts.leftInDrawers'),
            text: f.fmtMoney(flow.leftInDrawers),
            total: true,
          ),
          Padding(
            key: const ValueKey('payouts-flow-note'),
            padding: const EdgeInsets.only(top: Space.md),
            child: Text(
              t(
                'reports.payouts.cashFlowNote',
                count: flow.tills,
                args: {'count': f.fmtNumber(flow.tills)},
              ),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          ),
        ],
      );
    }
    return DashChartCard(
      key: const ValueKey('payouts-cash-flow'),
      title: t('reports.payouts.cashFlow'),
      description: t('reports.payouts.cashFlowHint'),
      child: child,
    );
  }
}

/// One line of the cash flow: its words, the figure; the foot line bold
/// over a rule.
class _FlowLine extends StatelessWidget {
  const _FlowLine({
    required this.id,
    required this.label,
    required this.text,
    this.total = false,
  });

  final String id;
  final String label;
  final String text;
  final bool total;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      key: ValueKey('payouts-flow:$id'),
      margin: total ? const EdgeInsets.only(top: Space.xs) : EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: total ? c.textPrimary : c.hairline,
            width: total ? 1.5 : 1,
          ),
        ),
      ),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Expanded(
              child: Text(
                label,
                style: (total ? DashType.bodyMedium : DashType.body).copyWith(
                  color: c.textPrimary,
                ),
              ),
            ),
            Text(
              dashFigure(text),
              maxLines: 1,
              softWrap: false,
              style: (total ? DashType.monoStrong : DashType.mono).copyWith(
                color: c.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
