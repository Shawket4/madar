/// Profit ▸ Stock value: what is on the shelf now, at cost, by category: the
/// top bar's branch, or the whole business.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../shared/report_rules.dart';
import 'profit_reads.dart';

class ValuationTab extends ConsumerWidget {
  const ValuationTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final scope = ref.watch(currentScopeProvider);
    final org = scope.orgId!;
    final branch = scope.branchId;
    final provider = branch == null
        ? finOrgValuationProvider(org)
        : finBranchValuationProvider(branch);
    final q = ref.watch(provider);
    final catalog = ref.watch(finCatalogProvider(org));
    if (q.failed) {
      return DashErrorState(
        title: t('inventory.reports.valuationFailed'),
        retrying: q.isLoading,
        retryLabel: t('common.retry'),
        onRetry: () => ref.invalidate(provider),
      );
    }
    final rows = finByCategory(
      q.value,
      catalog.value,
      t('inventory.catalog.uncategorized'),
    );
    final most = rows.isEmpty ? 0 : rows.first.$2;
    final loading = q.awaitingFirst || catalog.awaitingFirst;
    final unknown = q.value?.unknownCostCount ?? 0;
    final title = t.reportTab('valuation', 'Stock value');
    final cols = <ReportColumn<(String, int)>>[
      ReportColumn(
        'category',
        t.nCategory,
        (r) => r.$1,
        title: true,
        flex: 3,
        cell: (context, r) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.xs,
          children: [
            ReportStrong(r.$1),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 448),
              child: DashProgressBar(
                value: r.$2.toDouble(),
                max: most.toDouble(),
                semanticLabel: r.$1,
              ),
            ),
          ],
        ),
      ),
      ReportColumn(
        'value',
        t('inventory.reports.value', defaultValue: 'Value'),
        (r) => r.$2,
        type: ExcelColumnType.money,
        total: true,
        strong: true,
      ),
    ];
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [sheetOf(title, cols, rows)],
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
        ),
        DashLedgerStrip(
          items: figuresOf(
            [
              moneyFigure(
                'value',
                t('inventory.reports.totalValue'),
                q.value?.totalValue ?? 0,
              ),
              DashLedgerItem(
                key: 'unknown',
                label: t('inventory.reports.unknownCostLabel'),
                value: unknown,
                format: DashStatFormat.number,
                icon: 'circle-help',
                tone: unknown > 0 ? DashTone.warning : DashTone.neutral,
              ),
            ],
            loading: q.awaitingFirst,
            failed: false,
          ),
        ),
        ReportTableCard<(String, int)>(
          title: t('inventory.reports.byCategory'),
          read: ReportRows(
            rows: rows,
            loading: loading,
            error: catalog.failed ? catalog.error : null,
            retrying: catalog.isLoading,
            onRetry: () => ref.invalidate(finCatalogProvider(org)),
          ),
          cols: cols,
          rowKey: (r) => r.$1,
          emptyTitle: t('inventory.reports.noValuation'),
        ),
      ],
    );
  }
}
