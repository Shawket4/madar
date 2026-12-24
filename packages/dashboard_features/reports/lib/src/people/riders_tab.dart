/// People ▸ Riders: what each of the shop's own riders delivered, and the
/// delivery fees they brought in (what many shops pay them by). The web's
/// `riders-tab.tsx`.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../frame/frame.dart';
import '../sales/sales_reads.dart';
import 'people_reads.dart';

typedef _Row = Map<String, Object?>;

/// The server's word for orders charged without a rider: the same in every
/// language, so it is said in the reader's here.
const String _noRider = 'No rider';

class RidersTab extends ConsumerWidget {
  const RidersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final key = ref.watch(currentScopeProvider).opsRange;
    final q = ref.watch(ridersProvider(key));
    final rows = metricsRows(q.value?.results['riders']);
    final total = metricsRows(q.value?.results['total']).firstOrNull;
    final failed = metricsFailed(q);
    final cols = <ReportColumn<_Row>>[
      ReportColumn(
        'rider',
        t.nRider,
        (r) =>
            r['rider'] == _noRider ? t('reports.people.noRider') : r['rider'],
        title: true,
      ),
      ReportColumn(
        'orders',
        t.nOrders,
        (r) => r['order_count'],
        type: ExcelColumnType.integer,
        total: true,
      ),
      ReportColumn(
        'value',
        t.nOrderValue,
        (r) => r['gross_sales'],
        type: ExcelColumnType.money,
        total: true,
      ),
      ReportColumn(
        'fees',
        t.nDeliveryFees,
        (r) => r['delivery_fees'],
        type: ExcelColumnType.money,
        total: true,
      ),
    ];
    final [name, orders, value, fees] = cols;
    // Four columns don't fit a phone: the orders stand under the name, so the
    // fees riders are paid by stay in sight.
    final phone = DashBreakpoints.isPhone(context);
    final figures = [if (!phone) orders, value, fees];
    final small = DashType.small.copyWith(color: c.textSecondary);
    Widget named(String words, TextStyle style, _Row r) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DashDataText(words, style: style),
        // Over all branches: two of them may have a rider of the same name.
        if (r['branch'] case final String at) DashDataText(at, style: small),
        if (phone) Text('${orders.header} ${orders.read(f, r)}', style: small),
      ],
    );
    final title = t.reportTab('riders');
    return ReportStack(
      children: [
        ReportExport(
          title: title,
          sheets: (_) => [
            sheetOf(title, [
              if (key.id == allBranchesId)
                ReportColumn<_Row>('branch', t.nBranch, (r) => r['branch']),
              ...cols,
            ], rows),
          ],
          rowCount: rows.length,
          enabled: rows.isNotEmpty && !failed,
        ),
        if (q.awaitingFirst)
          const DashSkeleton(height: 256, radius: Radii.card)
        else if (failed)
          DashErrorState(
            retrying: q.isLoading,
            onRetry: () => ref.invalidate(ridersProvider(key)),
          )
        else if (rows.isEmpty)
          DashEmptyState(
            icon: 'bar-chart-3',
            title: t('reports.people.ridersEmpty'),
          )
        else
          DashSheetTable(
            compact: phone,
            semanticLabel: title,
            columns: [
              DashSheetColumn(name.header),
              for (final col in figures)
                DashSheetColumn(col.header, figures: true),
            ],
            rows: [
              for (final r in rows)
                DashSheetRow([
                  named(
                    name.read(f, r),
                    r['rider'] == _noRider
                        ? DashType.body.copyWith(color: c.textSecondary)
                        : DashType.bodyMedium,
                    r,
                  ),
                  for (final col in figures) col.read(f, r),
                ]),
              if (total != null)
                DashSheetRow.total([
                  named(t('common.total'), DashType.bodyStrong, total),
                  for (final col in figures) col.read(f, total),
                ]),
            ],
          ),
      ],
    );
  }
}
