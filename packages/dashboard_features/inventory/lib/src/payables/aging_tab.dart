/// Bills & payments ▸ Balances ▸ By age: how late what we owe is, on the last
/// day of the top bar's period. Worked out from the documents.
library;

import 'package:dashboard_api/dashboard_api.dart' show AgingRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'payables_data.dart';

class AgingTab extends ConsumerWidget {
  const AgingTab({
    required this.orgId,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;
  final TabFrame frame;
  final List<Widget> pills;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final days = ref.watch(scopeDaysProvider);
    final key = (
      orgId: orgId,
      asOf: days.asOf,
      supplierId: null,
      branchId: branchId,
    );
    final async = ref.watch(payablesAgingProvider(key));
    final data = async.value;
    final rows = data?.rows ?? const <AgingRow>[];
    final buckets = <(String, int Function(AgingRow r))>[
      (t('payables.aging.notDue'), (r) => r.notDue),
      (t('payables.aging.d1_30'), (r) => r.d130),
      (t('payables.aging.d31_60'), (r) => r.d3160),
      (t('payables.aging.d61_90'), (r) => r.d6190),
      (t('payables.aging.d90_plus'), (r) => r.d90Plus),
    ];
    String orDash(int v) => v == 0 ? '—' : f.fmtMoney(v);
    final asOf = '${t('payables.field.asOf')} ${f.fmtDate(days.asOf)}';

    return frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('payables-export'),
          rowCount: rows.length,
          enabled: rows.isNotEmpty,
          onExport: (_) => exportRows<AgingRow>(
            context,
            ref,
            filename: 'Madar-Payables-Aging',
            title: t('payables.tabs.aging'),
            subtitle: '${t('payables.field.asOf')} ${days.asOf}',
            rows: rows,
            totals: true,
            columns: [
              xcol(
                t('payables.col.supplier'),
                (r) => r.supplierName,
                width: 26,
              ),
              for (final (label, v) in [
                ...buckets,
                (t('payables.col.onAccount'), (AgingRow r) => -r.onAccount),
                (t('payables.col.weOwe'), (AgingRow r) => r.total),
              ])
                xcol(label, v, type: ExcelColumnType.money, total: true),
            ],
          ),
        ),
        filters: pills,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.md,
          children: [
            Text(
              days.asOf == days.today
                  ? asOf
                  : '$asOf\n${t('payables.aging.pastDateHint')}',
              key: const ValueKey('aging-as-of'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
            if (async.failedFirst)
              DashErrorState(
                message: errorMessage(async.error, t),
                onRetry: () => ref.invalidate(payablesAgingProvider(key)),
                retrying: async.isLoading,
              )
            else if (data == null)
              const DashSkeleton(height: Space.xxl * 8, radius: Radii.card)
            else if (rows.isEmpty)
              DashEmptyState(icon: 'scale', title: t('payables.empty.rows'))
            else
              DashSheetTable(
                key: const ValueKey('aging-table'),
                columns: [
                  DashSheetColumn(t('payables.col.supplier'), minWidth: 160),
                  for (final (label, _) in buckets)
                    DashSheetColumn(label, figures: true, minWidth: 110),
                  DashSheetColumn(t('payables.col.onAccount'), figures: true),
                  DashSheetColumn(t('payables.col.weOwe'), figures: true),
                ],
                rows: [
                  for (final r in rows)
                    DashSheetRow([
                      r.supplierName,
                      for (final (_, v) in buckets) orDash(v(r)),
                      orDash(-r.onAccount),
                      f.fmtMoney(r.total),
                    ]),
                  DashSheetRow.total([
                    t('payables.balances.total'),
                    f.fmtMoney(data.totals.notDue),
                    f.fmtMoney(data.totals.d130),
                    f.fmtMoney(data.totals.d3160),
                    f.fmtMoney(data.totals.d6190),
                    f.fmtMoney(data.totals.d90Plus),
                    f.fmtMoney(-data.totals.onAccount),
                    f.fmtMoney(data.totals.total),
                  ]),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
