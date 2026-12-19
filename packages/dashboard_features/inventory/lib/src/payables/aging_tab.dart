/// The Aging tab: what is owed to each supplier as of a day, by how late it
/// is (not due, 1-30, 31-60, 61-90, 90+ days past due), with what sits on
/// account and the total. Worked out from the documents.
library;

import 'package:dashboard_api/dashboard_api.dart' show AgingRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

class AgingTab extends ConsumerStatefulWidget {
  const AgingTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<AgingTab> createState() => _AgingTabState();
}

class _AgingTabState extends ConsumerState<AgingTab> {
  String? _asOf;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final key = (
      orgId: widget.orgId,
      asOf: _asOf,
      supplierId: null,
      branchId: branchId,
    );
    final async = ref.watch(payablesAgingProvider(key));
    final data = async.value;
    final today = context.dashFormats.today();

    DashColumn<AgingRow> money(
      String id,
      String label,
      int Function(AgingRow r) v, {
      bool strong = false,
    }) => DashColumn(
      id: id,
      label: label,
      text: (r) => '${v(r)}',
      cell: (context, r) => v(r) == 0 && !strong
          ? Text('—', style: DashType.body.copyWith(color: c.textSecondary))
          : MoneyCell(v(r), f, strong: strong),
      numeric: true,
      sortValue: v,
      minWidth: 120,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: 220,
            child: DashDateFormField(
              key: const ValueKey('aging-as-of'),
              label: t('payables.field.asOf'),
              value: parseYmd(_asOf ?? ymd(today)),
              onChanged: (d) => setState(() => _asOf = ymd(d)),
            ),
          ),
        ),
        DashDataTable<AgingRow>(
          key: const ValueKey('aging-table'),
          columns: [
            DashColumn(
              id: 'supplier',
              label: t('payables.col.supplier'),
              text: (r) => r.supplierName,
              phone: DashPhoneRole.title,
              minWidth: 180,
            ),
            money('not_due', t('payables.aging.notDue'), (r) => r.notDue),
            money('d1_30', t('payables.aging.d1_30'), (r) => r.d130),
            money('d31_60', t('payables.aging.d31_60'), (r) => r.d3160),
            money('d61_90', t('payables.aging.d61_90'), (r) => r.d6190),
            money('d90_plus', t('payables.aging.d90_plus'), (r) => r.d90Plus),
            money(
              'on_account',
              t('payables.col.onAccount'),
              (r) => r.onAccount,
            ),
            money(
              'total',
              t('payables.col.total'),
              (r) => r.total,
              strong: true,
            ),
          ],
          rows: data?.rows ?? const [],
          rowKey: (r) => r.supplierId,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(payablesAgingProvider(key)),
          retrying: async.isLoading,
          empty: DashEmptyState(icon: 'users', title: t('payables.empty.rows')),
        ),
        if (data != null)
          DashCard(
            key: const ValueKey('aging-totals'),
            child: Wrap(
              spacing: Space.xl,
              runSpacing: Space.sm,
              children: [
                for (final (label, v) in [
                  (t('payables.aging.notDue'), data.totals.notDue),
                  (t('payables.aging.d1_30'), data.totals.d130),
                  (t('payables.aging.d31_60'), data.totals.d3160),
                  (t('payables.aging.d61_90'), data.totals.d6190),
                  (t('payables.aging.d90_plus'), data.totals.d90Plus),
                  (t('payables.col.onAccount'), data.totals.onAccount),
                  (t('payables.col.total'), data.totals.total),
                ])
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                      MoneyCell(v, f, strong: true),
                    ],
                  ),
              ],
            ),
          ),
        Text(
          t('payables.aging.pastDateHint'),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}
