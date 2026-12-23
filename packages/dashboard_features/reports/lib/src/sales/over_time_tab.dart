/// Sales ▸ Over time: sales, orders and discounts by day or month, or by the
/// hour of the day and the day of the week (averages of a day).
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column, Transform;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_shared.dart';
import '../frame/tip_charts.dart';
import '../frame/columns.dart';
import '../frame/names.dart';
import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../frame/support.dart';
import 'sales_reads.dart';

/// The Revenue tab's granularities, in the control's order.
const List<String> salesGranularities = [
  'peak_hours',
  'peak_days',
  'daily',
  'monthly',
];

/// What a bare address opens on.
const String defaultSalesGranularity = 'daily';

/// One peak bucket (an hour or a weekday), as both tooltips read it.
typedef FinPeak = ({
  String label,
  int avgRevenue,
  double avgOrders,
  double revenuePct,
  double ordersPct,
  int revenue,
  int orders,
  int lineItems,
  int addons,
  int discount,
});

/// Intent: warms the tab's read for [gran] (what the tab watches).
void warmSalesOverTime(WidgetRef ref, String gran) {
  final s = ref.read(currentScopeProvider);
  switch (gran) {
    case 'peak_hours':
      ref.warm(peakHoursProvider(s.opsRange));
    case 'peak_days':
      ref.warm(peakDaysProvider(s.opsRange));
    default:
      ref.warm(salesSeriesProvider(s.opsSeries(gran)));
  }
}

class SalesOverTimeTab extends ConsumerWidget {
  const SalesOverTimeTab({required this.gran, required this.onGran, super.key});

  /// The address's `gran`.
  final String gran;
  final ValueChanged<String> onGran;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final isPeak = gran.startsWith('peak');
    final ts = isPeak
        ? null
        : ref.watch(salesSeriesProvider(scope.opsSeries(gran)));
    final ph = gran == 'peak_hours'
        ? ref.watch(peakHoursProvider(scope.opsRange))
        : null;
    final pd = gran == 'peak_days'
        ? ref.watch(peakDaysProvider(scope.opsRange))
        : null;
    final AsyncValue<Object> q = ts ?? ph ?? pd!;
    void retry() {
      if (ts != null) ref.invalidate(salesSeriesProvider(scope.opsSeries(gran)));
      if (ph != null) ref.invalidate(peakHoursProvider(scope.opsRange));
      if (pd != null) ref.invalidate(peakDaysProvider(scope.opsRange));
    }

    final points = ts?.value ?? const <TimeseriesPoint>[];
    final peaks = <FinPeak>[
      for (final p in ph?.value ?? const <PeakHourPoint>[])
        (
          label: f.fmtHour(p.hour),
          avgRevenue: p.avgRevenuePerDay,
          avgOrders: p.avgOrdersPerDay,
          revenuePct: p.revenuePct,
          ordersPct: p.ordersPct,
          revenue: p.revenue,
          orders: p.orders,
          lineItems: p.lineItems,
          addons: p.addons,
          discount: p.discount,
        ),
      for (final p in pd?.value ?? const <PeakDayPoint>[])
        (
          label: t(_weekdays[p.dayOfWeek % 7]),
          avgRevenue: p.avgRevenuePerDay,
          avgOrders: p.avgOrdersPerDay,
          revenuePct: p.revenuePct,
          ordersPct: p.ordersPct,
          revenue: p.revenue,
          orders: p.orders,
          lineItems: p.lineItems,
          addons: p.addons,
          discount: p.discount,
        ),
    ];
    final labels = isPeak
        ? [for (final p in peaks) p.label]
        : [for (final p in points) f.fmtPeriodNamed(p.period, gran)];
    final every = gran == 'peak_hours' ? 3 : (gran == 'peak_days' ? 1 : null);
    String money(double v) => f.fmtMoneyCompact(v);

    List<FinTipLine> peakTip(int i, {required bool revenue}) {
      final p = peaks[i];
      return [
        finTip(
          t('analytics.avgPerDay'),
          revenue
              ? f.fmtMoney(p.avgRevenue)
              : f.fmtNumber(
                  p.avgOrders,
                  const NumberOptions(maximumFractionDigits: 1),
                ),
          strong: true,
        ),
        finTip(
          t('analytics.shareOfTotal'),
          f.fmtPercent((revenue ? p.revenuePct : p.ordersPct) / 100),
        ),
        finTip(
          t('analytics.periodTotal'),
          revenue ? f.fmtMoney(p.revenue) : f.fmtNumber(p.orders),
          gap: true,
        ),
        finTip(t.nOrders, f.fmtNumber(p.orders), gap: true),
        finTip(t.nItemsSold, f.fmtNumber(p.lineItems)),
        finTip(t('analytics.addonsSold'), f.fmtNumber(p.addons)),
      ];
    }

    List<FinTipLine> revenueTip(int i) {
      final p = points[i];
      final raw = p.revenueByMethod;
      final methods = <(String, int)>[
        if (raw is Map)
          for (final e in raw.entries)
            if (e.value is num && (e.value as num) > 0)
              ('${e.key}', (e.value as num).toInt()),
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      return [
        finTip(t.nSales, f.fmtMoney(p.revenue), strong: true),
        for (final (k, (m, v)) in methods.indexed)
          finTip(
            paymentMethodLabel(t, m),
            f.fmtMoney(v),
            dot: opsPaymentColor(context.madarColors, m, k),
            gap: k == 0,
          ),
        finTip(t.nOrders, f.fmtNumber(p.orders), gap: true),
        finTip(t.nItemsSold, f.fmtNumber(p.lineItems)),
        finTip(t('analytics.addonsSold'), f.fmtNumber(p.addons)),
      ];
    }

    final discounts = t('reports.sales.discounts', defaultValue: 'Discounts');
    String title(
      (String, String) hour,
      (String, String) day,
      (String, String) time,
    ) {
      final (key, words) = switch (gran) {
        'peak_hours' => hour,
        'peak_days' => day,
        _ => time,
      };
      return t('reports.sales.$key', defaultValue: words);
    }

    final salesTitle = title(
      ('byHour', 'Sales by hour'),
      ('byWeekday', 'Sales by day of the week'),
      ('overTime', 'Sales over time'),
    );

    Widget card(String titleText, WidgetBuilder chart, Key key) =>
        DashChartCard(
          key: key,
          title: titleText,
          child: FinChartBody(
            loading: q.awaitingFirst,
            error: q.failed,
            retrying: q.isLoading,
            empty: labels.isEmpty,
            emptyTitle: t('analytics.noData'),
            retryLabel: t('common.retry'),
            onRetry: retry,
            chart: chart,
          ),
        );

    final revenueCard = card(
      salesTitle,
      (context) => FinChart(
        key: const ValueKey('fin-revenue-chart'),
        labels: labels,
        values: isPeak
            ? [for (final p in peaks) p.avgRevenue.toDouble()]
            : [for (final p in points) p.revenue.toDouble()],
        area: gran == 'daily',
        every: every,
        formatY: money,
        tooltip: isPeak ? (i) => peakTip(i, revenue: true) : revenueTip,
      ),
      const ValueKey('fin-revenue-card'),
    );
    final ordersCard = card(
      title(
        ('ordersByHour', 'Orders by hour'),
        ('ordersByWeekday', 'Orders by day of the week'),
        ('ordersOverTime', 'Orders over time'),
      ),
      (context) => FinChart(
        key: const ValueKey('fin-orders-chart'),
        labels: labels,
        values: isPeak
            ? [for (final p in peaks) p.avgOrders]
            : [for (final p in points) p.orders.toDouble()],
        color: dashSeriesColor(context, 1),
        every: every,
        yWidth: 36,
        formatY: (v) => f.fmtNumber(
          v,
          NumberOptions(maximumFractionDigits: isPeak ? 1 : 0),
        ),
        tooltip: isPeak
            ? (i) => peakTip(i, revenue: false)
            : (i) => [
                finTip(t.nOrders, f.fmtNumber(points[i].orders)),
              ],
      ),
      const ValueKey('fin-orders-card'),
    );
    final discountsCard = card(
      title(
        ('discountsByHour', 'Discounts by hour'),
        ('discountsByWeekday', 'Discounts by day of the week'),
        ('discountsOverTime', 'Discounts over time'),
      ),
      (context) => FinChart(
        key: const ValueKey('fin-discounts-chart'),
        labels: labels,
        values: isPeak
            ? [for (final p in peaks) p.discount.toDouble()]
            : [for (final p in points) p.discount.toDouble()],
        color: dashSeriesColor(context, 3),
        area: !isPeak,
        every: every,
        formatY: money,
        tooltip: (i) => [
          finTip(
            discounts,
            f.fmtMoney(isPeak ? peaks[i].discount : points[i].discount),
          ),
        ],
      ),
      const ValueKey('fin-discounts-card'),
    );

    // One line a bucket, whichever read answered.
    final lines = <OverTimeLine>[
      for (final (i, p) in peaks.indexed)
        (
          label: labels[i],
          sales: p.revenue,
          orders: p.orders,
          discounts: p.discount,
          items: p.lineItems,
        ),
      for (final (i, p) in points.indexed)
        (
          label: labels[i],
          sales: p.revenue,
          orders: p.orders,
          discounts: p.discount,
          items: p.lineItems,
        ),
    ];
    final cols = <ReportColumn<OverTimeLine>>[
      ReportColumn(
        'period',
        t('analytics.granularity.$gran'),
        (r) => r.label,
      ),
      ReportColumn(
        'sales',
        t.nSales,
        (r) => r.sales,
        type: ExcelColumnType.money,
        total: true,
      ),
      ReportColumn(
        'orders',
        t.nOrders,
        (r) => r.orders,
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'discounts',
        discounts,
        (r) => r.discounts,
        type: ExcelColumnType.money,
        total: true,
      ),
      ReportColumn(
        'items',
        t.nItemsSold,
        (r) => r.items,
        type: ExcelColumnType.integer,
        total: true,
      ),
    ];

    return ReportStack(
      children: [
        ReportExport(
          title: salesTitle,
          sheets: (_) => [sheetOf(salesTitle, cols, lines)],
          rowCount: lines.length,
          enabled: lines.isNotEmpty && !q.failed,
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DashSegmentedControl<String>(
              key: const ValueKey('sales-granularity'),
              semanticLabel: t.reportTab('revenue', 'Over time'),
              value: gran,
              onChanged: onGran,
              onIntent: (g) => warmSalesOverTime(ref, g),
              options: [
                for (final g in salesGranularities)
                  DashOption(value: g, label: t('analytics.granularity.$g')),
              ],
            ),
          ),
        ),
        revenueCard,
        ChartGrid(children: [ordersCard, discountsCard]),
      ],
    );
  }
}

/// One bucket's line in the file.
typedef OverTimeLine = ({
  String label,
  int sales,
  int orders,
  int discounts,
  int items,
});

/// `WEEKDAYS[day_of_week]` (0 = Sunday).
const List<String> _weekdays = [
  'staff.sun',
  'staff.mon',
  'staff.tue',
  'staff.wed',
  'staff.thu',
  'staff.fri',
  'staff.sat',
];
