/// The Pay-outs page's analytics, each over the one report read:
///
/// 1. [PayoutTiles]: the period's total and each type's (Unspecified its own
///    tile), each with the change from the previous period of equal length.
///    The change is a neutral line, not the kit's trend pill: the pill tints
///    a rise green, and more cash paid out is not good news.
/// 2. [PayoutTrendCard]: stacked by type, by day, week (from Saturday) or
///    month.
/// 3. [PayoutSplitCard]: by branch or by who recorded it, a column per type.
/// 4. [PayoutItemsCard]: stock purchases by the inventory item they name.
/// 5. [PayoutCashFlowCard]: where the drawers' cash went, line by line down
///    to what was left in them.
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

/// A type's hue, the same on every chart: the five types take the series
/// hues in order, a newer word the next ones, Unspecified ink-grey.
Color payoutTypeColor(BuildContext context, String? type) {
  if (type == null) return context.madarColors.textSecondary;
  final i = payoutTypes.indexOf(type);
  return dashSeriesColor(context, i >= 0 ? i : payoutTypes.length);
}

/// "+12.5% vs previous period", "None in the previous period", or null
/// without a previous period.
String? payoutChangeHint(
  Translator t,
  DashFormat f,
  int current,
  int? previous,
) {
  if (previous == null) return null;
  final change = payoutChange(current, previous);
  if (change == null) return t('reports.payouts.noneBefore');
  final sign = change > 0 ? '+' : (change < 0 ? '−' : '');
  return t(
    'reports.payouts.vsPrevious',
    args: {'change': dashFigure('$sign${f.fmtPercent(change.abs())}')},
  );
}

/// The period's total and one tile per type.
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
    final total = r == null ? 0 : payoutTotal(r);
    return DashLedgerStrip(
      key: const ValueKey('payouts-tiles'),
      items: [
        DashLedgerItem(
          key: 'payouts-tile:total',
          label: t('reports.payouts.total'),
          value: total,
          format: DashStatFormat.money,
          icon: 'banknote',
          loading: r == null,
          hint: r == null
              ? null
              : payoutChangeHint(t, f, total, payoutPreviousTotal(r)),
        ),
        for (final l in lines)
          DashLedgerItem(
            key: 'payouts-tile:${payoutTypeKey(l.type)}',
            label: payoutTypeLabel(t, l.type),
            value: l.amount,
            format: DashStatFormat.money,
            icon: payoutTypeIcon(l.type),
            loading: r == null,
            hint: r == null
                ? null
                : payoutChangeHint(t, f, l.amount, l.previous),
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

/// Pay-outs over the period, stacked by type, with the period-size switch.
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
    if (loading || r == null) {
      child = const DashSkeleton(height: 240, radius: Radii.xs);
    } else {
      final trend = payoutTrend(
        r,
        fromDate: localDateParam(f, scope.from),
        toDate: localDateParam(f, scope.to),
      );
      child = trend.isEmpty
          ? DashEmptyState(framed: false, title: t('reports.payouts.empty'))
          : Semantics(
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
                formatY: f.fmtMoneyCompact,
                formatValue: f.fmtMoney,
              ),
            );
    }
    return DashChartCard(
      key: const ValueKey('payouts-trend'),
      title: t('reports.payouts.trendTitle'),
      description: granularity == 'week'
          ? t('reports.payouts.trendWeekHint')
          : t('reports.payouts.trendHint'),
      actions: [
        DashSegmentedControl<String>(
          key: const ValueKey('payouts-granularity'),
          semanticLabel: t('reports.payouts.periodSize'),
          value: granularity,
          onChanged: onGranularity,
          onIntent: onGranularityIntent,
          options: [
            for (final g in payoutGranularities)
              DashOption(value: g, label: t('reports.payouts.by_$g')),
          ],
        ),
      ],
      child: child,
    );
  }
}

/// Which split [PayoutSplitCard] shows.
enum PayoutSplit { branch, teller }

/// By branch or by who recorded it: the total, the count and a column per
/// type paid out, largest first.
class PayoutSplitCard extends ConsumerWidget {
  const PayoutSplitCard({
    required this.report,
    required this.split,
    required this.onSplit,
    super.key,
  });

  final PayoutsReport? report;
  final PayoutSplit split;
  final ValueChanged<PayoutSplit> onSplit;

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
        ? t('reports.tills.branch')
        : t('reports.payouts.recordedBy');
    return DashChartCard(
      key: const ValueKey('payouts-split'),
      title: t('reports.payouts.splitTitle'),
      description: split == PayoutSplit.teller
          ? t('reports.payouts.byTellerHint')
          : null,
      actions: [
        DashSegmentedControl<PayoutSplit>(
          key: const ValueKey('payouts-split-switch'),
          semanticLabel: t('reports.payouts.splitTitle'),
          value: split,
          onChanged: onSplit,
          options: [
            DashOption(
              value: PayoutSplit.branch,
              label: t('reports.payouts.byBranch'),
            ),
            DashOption(
              value: PayoutSplit.teller,
              label: t('reports.payouts.byTeller'),
            ),
          ],
        ),
      ],
      child: DashDataTable<PayoutSplitRow>(
        key: ValueKey('payouts-split-table:${split.name}'),
        framed: false,
        hideViewOptions: true,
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
          DashColumn<PayoutSplitRow>(
            id: 'total',
            label: t('reports.payouts.totalColumn'),
            numeric: true,
            minWidth: 120,
            text: (row) => f.fmtMoney(row.total),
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
            label: t('reports.payouts.countColumn'),
            numeric: true,
            minWidth: 72,
            text: (row) => f.fmtNumber(row.count),
            sortValue: (row) => row.count,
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
        ],
      ),
    );
  }
}

/// Stock purchases by the item they name, largest first, each with a bar
/// against the largest and its share of every stock purchase.
class PayoutItemsCard extends ConsumerWidget {
  const PayoutItemsCard({required this.report, super.key});

  final PayoutsReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final r = report;
    final Widget child;
    if (r == null) {
      child = const DashSkeleton(height: 160, radius: Radii.xs);
    } else if (r.stockItems.isEmpty) {
      child = DashEmptyState(
        framed: false,
        icon: 'package',
        title: t('reports.payouts.itemsEmpty'),
      );
    } else {
      final items = [...r.stockItems]
        ..sort((a, b) => b.amount.compareTo(a.amount));
      final top = items.first.amount;
      final all = items.fold<int>(0, (s, i) => s + i.amount);
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, item) in items.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.hairline),
            Padding(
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
                          item.itemName ?? t('payouts.noItem'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: item.itemName == null
                              ? DashType.body.copyWith(color: c.textSecondary)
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
                          fontFeatures: const [FontFeature.tabularFigures()],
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
                          semanticLabel: t(
                            'reports.payouts.itemShare',
                            args: {'share': f.fmtShare(item.amount, all)},
                          ),
                        ),
                      ),
                      Text(
                        t(
                          'reports.payouts.itemLine',
                          count: item.count,
                          args: {
                            'count': f.fmtNumber(item.count),
                            'share': f.fmtShare(item.amount, all),
                          },
                        ),
                        maxLines: 1,
                        softWrap: false,
                        style: DashType.small.copyWith(
                          color: c.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      );
    }
    return DashChartCard(
      key: const ValueKey('payouts-items'),
      title: t('reports.payouts.itemsTitle'),
      description: t('reports.payouts.itemsHint'),
      child: child,
    );
  }
}

/// Where the drawers' cash went: cash taken at the counter and pay-ins in;
/// costs, owner withdrawals, bank deposits and safe drops out; adjustments
/// either way; what was left in the drawers at the foot. The lines add up
/// (`left_in_drawers`), opening floats left out (a float carried from one
/// drawer to the next would count once per till).
class PayoutCashFlowCard extends ConsumerWidget {
  const PayoutCashFlowCard({required this.report, super.key});

  final PayoutsReport? report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final r = report;
    final Widget child;
    if (r == null) {
      child = const DashSkeleton(height: 240, radius: Radii.xs);
    } else {
      final flow = r.cashFlow;
      final out = payoutCashOut(r);
      child = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _FlowLine(
            id: 'cash_taken',
            label: t('reports.payouts.cashTaken'),
            text: f.fmtMoneySigned(flow.netCashPayment),
          ),
          _FlowLine(
            id: 'pay_ins',
            label: t('reports.tills.payIns'),
            text: f.fmtMoneySigned(flow.payIns),
          ),
          _FlowLine(
            id: 'costs',
            label: t('reports.payouts.costs'),
            caption: t('reports.payouts.costsHint'),
            text: f.fmtMoneySigned(-out.costs),
          ),
          _FlowLine(
            id: 'owner_withdrawal',
            label: payoutTypeLabel(t, 'owner_withdrawal'),
            text: f.fmtMoneySigned(-out.owner),
          ),
          _FlowLine(
            id: 'bank_deposit',
            label: payoutTypeLabel(t, 'bank_deposit'),
            text: f.fmtMoneySigned(-out.bank),
          ),
          _FlowLine(
            id: 'safe_drops',
            label: t('reports.tills.cashDrops'),
            text: f.fmtMoneySigned(-flow.safeDrops),
          ),
          _FlowLine(
            id: 'adjustments',
            label: t('reports.tills.adjustments'),
            text: f.fmtMoneySigned(flow.cashAdjustments),
          ),
          _FlowLine(
            id: 'left_in_drawers',
            label: t('reports.payouts.leftInDrawers'),
            text: f.fmtMoney(flow.leftInDrawers),
            total: true,
          ),
        ],
      );
    }
    return DashChartCard(
      key: const ValueKey('payouts-cash-flow'),
      title: t('reports.payouts.cashTitle'),
      description: r == null
          ? null
          : t(
              'reports.payouts.cashHint',
              count: r.cashFlow.tills,
              args: {'count': f.fmtNumber(r.cashFlow.tills)},
            ),
      child: child,
    );
  }
}

/// One line of the cash flow: its words (and a caption), the signed figure;
/// the foot line bold over a rule.
class _FlowLine extends StatelessWidget {
  const _FlowLine({
    required this.id,
    required this.label,
    required this.text,
    this.caption,
    this.total = false,
  });

  final String id;
  final String label;
  final String? caption;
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: DashMetrics.hair,
                children: [
                  Text(
                    label,
                    style: (total ? DashType.bodyMedium : DashType.body)
                        .copyWith(color: c.textPrimary),
                  ),
                  if (caption != null)
                    Text(
                      caption!,
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                ],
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
