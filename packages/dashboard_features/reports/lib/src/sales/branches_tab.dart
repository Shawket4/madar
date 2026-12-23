/// Sales ▸ Branches: every branch side by side, whatever branch the top bar
/// names.
library;

import 'package:dashboard_api/dashboard_api.dart' show BranchComparison;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/columns.dart';
import '../frame/names.dart';
import '../frame/report_kit.dart';
import '../frame/report_page.dart';
import '../frame/report_table.dart';
import 'sales_reads.dart';

class SalesBranchesTab extends ConsumerWidget {
  const SalesBranchesTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final scope = ref.watch(currentScopeProvider);
    if (scope.orgId == null) return const DashSkeleton(height: 256);
    final key = scope.opsOrgRange;
    final read = ReportRows.of(
      ref.watch(opsBranchesProvider(key)),
      (r) => r.branches,
      onRetry: () => ref.invalidate(opsBranchesProvider(key)),
    );
    final cols = <ReportColumn<BranchComparison>>[
      ReportColumn('name', t.nBranch, (r) => r.branchName, title: true),
      ReportColumn(
        'orders',
        t.nOrders,
        (r) => r.totalOrders,
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'sales',
        t.nSales,
        (r) => r.totalRevenue,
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
      // `void_rate_pct` is a percentage number (12.3 = 12.3%).
      ReportColumn(
        'void',
        t('reports.sales.voidRate', defaultValue: 'Voided orders'),
        (r) => r.voidRatePct / 100,
        type: ExcelColumnType.percent,
      ),
    ];
    final title = t.reportTab('branches', 'Branches');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, read.rows)],
          rowCount: read.rows.length,
          enabled: read.rows.isNotEmpty,
        ),
        BarByNameCard(
          title: t('reports.sales.byBranch', defaultValue: 'Sales by branch'),
          rows: [for (final b in read.rows) (b.branchName, b.totalRevenue)],
          read: read,
        ),
        ReportTableCard<BranchComparison>(
          title: title,
          read: read,
          cols: cols,
          rowKey: (r) => r.branchId,
          emptyTitle: t('analytics.noData'),
        ),
      ],
    );
  }
}
