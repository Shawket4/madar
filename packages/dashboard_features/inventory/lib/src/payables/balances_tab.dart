/// The Balances tab: what is owed to each supplier as of a day, how much of
/// it is overdue, what sits on account, and the last payment. Worked out from
/// the documents; never typed in.
library;

import 'package:dashboard_api/dashboard_api.dart' show SupplierBalanceRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'payables_data.dart';
import 'payables_format.dart';
import 'payables_logic.dart';

class BalancesTab extends ConsumerStatefulWidget {
  const BalancesTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<BalancesTab> createState() => _BalancesTabState();
}

class _BalancesTabState extends ConsumerState<BalancesTab> {
  String? _asOf;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final key = (orgId: widget.orgId, asOf: _asOf, branchId: branchId);
    final async = ref.watch(supplierBalancesProvider(key));
    final data = async.value;
    final today = context.dashFormats.today();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(
            width: 220,
            child: DashDateFormField(
              key: const ValueKey('balances-as-of'),
              label: t('payables.field.asOf'),
              value: parseYmd(_asOf ?? ymd(today)),
              onChanged: (d) => setState(() => _asOf = ymd(d)),
            ),
          ),
        ),
        DashDataTable<SupplierBalanceRow>(
          key: const ValueKey('balances-table'),
          columns: [
            DashColumn(
              id: 'supplier',
              label: t('payables.col.supplier'),
              text: (r) => r.supplierName,
              cell: (context, r) =>
                  TwoLineCell(r.supplierName, '${r.openBills}'),
              phone: DashPhoneRole.title,
              minWidth: 200,
            ),
            DashColumn(
              id: 'balance',
              label: t('payables.col.weOwe'),
              text: (r) => '${r.balance}',
              cell: (context, r) => MoneyCell(r.balance, f, strong: true),
              numeric: true,
              sortValue: (r) => r.balance,
              minWidth: 140,
            ),
            DashColumn(
              id: 'overdue',
              label: t('payables.col.overdue'),
              text: (r) => '${r.overdue}',
              cell: (context, r) => MoneyCell(r.overdue, f),
              numeric: true,
              sortValue: (r) => r.overdue,
              minWidth: 140,
            ),
            DashColumn(
              id: 'on_account',
              label: t('payables.col.onAccount'),
              text: (r) => '${r.onAccount}',
              cell: (context, r) => MoneyCell(r.onAccount, f),
              numeric: true,
              minWidth: 140,
            ),
            DashColumn(
              id: 'last',
              label: t('payables.col.lastPayment'),
              text: (r) => r.lastPaymentOn ?? '',
              cell: (context, r) => Text(
                r.lastPaymentOn == null
                    ? '—'
                    : '${f.fmtDate(r.lastPaymentOn)} · '
                          '${f.fmtMoney(r.lastPaymentAmount)}',
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
              minWidth: 200,
            ),
          ],
          rows: data?.rows ?? const [],
          rowKey: (r) => r.supplierId,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(supplierBalancesProvider(key)),
          retrying: async.isLoading,
          searchPlaceholder: t('common.search'),
          empty: DashEmptyState(icon: 'users', title: t('payables.empty.rows')),
        ),
        if (data != null)
          DashCard(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.sm,
            ),
            child: Column(
              children: [
                DashSummaryLine(
                  label: t('payables.balances.total'),
                  value: f.fmtMoney(data.totalBalance),
                  emphasis: true,
                ),
                DashSummaryLine(
                  label: t('payables.col.overdue'),
                  value: f.fmtMoney(data.totalOverdue),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
