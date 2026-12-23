/// People ▸ Tellers and Waiters: who sold what.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show TellerStats, WaiterStats, WaiterStatsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../sales/sales_reads.dart';
import '../shared/export_api.dart';

/// Who rang up what.
class TellersTab extends ConsumerWidget {
  const TellersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = ref.watch(currentScopeProvider).opsRange;
    final read = ReportRows.of(
      ref.watch(opsTellersProvider(key)),
      (List<TellerStats> rows) => rows,
      onRetry: () => ref.invalidate(opsTellersProvider(key)),
    );
    final cols = <ReportColumn<TellerStats>>[
      ReportColumn('name', t.nTeller, (r) => r.tellerName, title: true),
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
      // Sales over orders, both as shown beside it: the server's own average
      // is before refunds, the sales after them.
      ReportColumn(
        'average',
        t.nAverageBill,
        (r) => averageTicket(r.revenue, r.orders),
        type: ExcelColumnType.money,
      ),
      ReportColumn(
        'voided',
        t.nVoided,
        (r) => r.voided,
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'tills',
        t('reports.people.tillsOpened'),
        (r) => r.shifts,
        type: ExcelColumnType.integer,
        total: true,
      ),
    ];
    final title = t.reportTab('tellers');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          enabled: read.rows.isNotEmpty,
          // The file is the period, not the top 50 on screen.
          sheets: (_) async => [
            sheetOf(
              title,
              cols,
              await ref
                  .read(exportApiProvider)
                  .reports
                  .branchTellerStats(
                    branchId: key.id,
                    from: DateTime.parse(key.from),
                    to: DateTime.parse(key.to),
                    limit: reportExportLimit,
                  ),
            ),
          ],
        ),
        BarByNameCard(
          title: t('reports.people.byTeller'),
          rows: [for (final r in read.rows) (r.tellerName, r.revenue)],
          read: read,
        ),
        ReportTableCard<TellerStats>(
          title: title,
          read: read,
          cols: cols,
          rowKey: (r) => r.tellerId,
          emptyTitle: t('analytics.noData'),
        ),
      ],
    );
  }
}

/// Whose tables and rounds sold what.
class WaitersTab extends ConsumerWidget {
  const WaitersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final key = ref.watch(currentScopeProvider).opsRange;
    final q = ref.watch(opsWaitersProvider(key));
    final read = ReportRows.of(
      q,
      (WaiterStatsReport d) => d.waiters,
      onRetry: () => ref.invalidate(opsWaitersProvider(key)),
    );
    final cols = <ReportColumn<WaiterStats>>[
      ReportColumn('name', t.nWaiter, (r) => r.waiterName, title: true),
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
        (r) => averageTicket(r.revenue, r.orders),
        type: ExcelColumnType.money,
      ),
      ReportColumn(
        'items',
        t.nItemsSold,
        (r) => r.lineItems,
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'perOrder',
        t('reports.people.itemsPerOrder'),
        (r) => r.avgItemsPerOrder,
        type: ExcelColumnType.number,
        text: (r) => fmtNum(f, r.avgItemsPerOrder, maxDp: 1),
      ),
      ReportColumn(
        'voided',
        t.nVoided,
        (r) => r.voided,
        type: ExcelColumnType.integer,
        total: true,
      ),
    ];
    // Orders a waiter took are a subset (a teller's own, and deliveries, carry
    // none): said under the table and in the file.
    String? coverage(WaiterStatsReport? d) => d == null || d.totalOrders <= 0
        ? null
        : t(
            'analytics.waiterCoverage',
            args: {
              'attributed': f.fmtNumber(d.attributedOrders),
              'total': f.fmtNumber(d.totalOrders),
            },
          );
    final title = t.reportTab('waiters');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          enabled: read.rows.isNotEmpty,
          sheets: (_) async {
            final all = await ref
                .read(exportApiProvider)
                .reports
                .branchWaiterStats(
                  branchId: key.id,
                  from: DateTime.parse(key.from),
                  to: DateTime.parse(key.to),
                  limit: reportExportLimit,
                );
            return [sheetOf(title, cols, all.waiters, subtitle: coverage(all))];
          },
        ),
        BarByNameCard(
          title: t('reports.people.byWaiter'),
          rows: [for (final r in read.rows) (r.waiterName, r.revenue)],
          read: read,
        ),
        ReportTableCard<WaiterStats>(
          title: title,
          read: read,
          cols: cols,
          rowKey: (r) => r.waiterId,
          emptyTitle: t('analytics.noData'),
          footnote: read.failed ? null : coverage(q.value),
        ),
      ],
    );
  }
}
