/// Sales ▸ Channels: dine in, takeaway, delivery.
library;

import 'package:dashboard_api/dashboard_api.dart' show ChannelBreakdownRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/charts.dart';
import '../frame/columns.dart';
import '../frame/names.dart';
import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../frame/report_table.dart';
import '../frame/support.dart';
import '../shared/report_shared.dart';
import 'sales_reads.dart';

class SalesChannelsTab extends ConsumerWidget {
  const SalesChannelsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final key = ref.watch(currentScopeProvider).opsRange;
    final read = ReportRows.of(
      ref.watch(channelsProvider(key)),
      (rows) => rows,
      onRetry: () => ref.invalidate(channelsProvider(key)),
    );
    final cols = <ReportColumn<ChannelBreakdownRow>>[
      ReportColumn(
        'channel',
        t('orders.channel'),
        (r) => channelLabel(t, r.channel),
        title: true,
      ),
      ReportColumn(
        'orders',
        t.nOrders,
        (r) => r.orders,
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'sales',
        t.nSales,
        (r) => r.revenue,
        type: ExcelColumnType.money,
        total: true,
        strong: true,
      ),
      ReportColumn(
        'average',
        t.nAverageBill,
        (r) => r.avgOrderValue,
        type: ExcelColumnType.money,
      ),
    ];
    final title = t.reportTab('channels', 'Channels');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, read.rows)],
          rowCount: read.rows.length,
          enabled: read.rows.isNotEmpty,
        ),
        DashChartCard(
          title: t('reports.sales.byChannel', defaultValue: 'Sales by channel'),
          child: ChartBody(
            loading: read.loading,
            failed: read.failed,
            retrying: read.retrying,
            empty: read.rows.isEmpty,
            emptyTitle: t('analytics.noData'),
            onRetry: read.onRetry,
            chart: (context) => OpsBarChart(
              labels: [for (final r in read.rows) channelLabel(t, r.channel)],
              values: [for (final r in read.rows) r.revenue.toDouble()],
              color: opsChartColor(context.madarColors, 0),
              formatAxis: f.fmtMoneyCompact,
              tooltip: (i) => f.fmtMoney(read.rows[i].revenue),
            ),
          ),
        ),
        ReportTableCard<ChannelBreakdownRow>(
          title: title,
          read: read,
          cols: cols,
          rowKey: (r) => r.channel,
          emptyTitle: t('analytics.noData'),
        ),
      ],
    );
  }
}
