/// Bills & payments ▸ Balances: what is owed to each supplier, how much of it
/// is overdue, what sits on account, and the last payment. Worked out from
/// the documents; never typed in. A row opens that supplier's statement.
library;

import 'package:dashboard_api/dashboard_api.dart' show SupplierBalanceRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'ledger_export.dart';
import 'payables_data.dart';

class BalancesTab extends ConsumerWidget {
  const BalancesTab({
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
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final days = ref.watch(scopeDaysProvider);
    final key = (orgId: orgId, asOf: null, branchId: branchId);
    final async = ref.watch(supplierBalancesProvider(key));
    final data = async.value;
    final rows = data?.rows ?? const <SupplierBalanceRow>[];
    String orDash(int v) => v == 0 ? '—' : f.fmtMoney(v);
    String last(SupplierBalanceRow r) => r.lastPaymentOn == null
        ? '—'
        : '${f.fmtDate(r.lastPaymentOn)} · ${f.fmtMoney(r.lastPaymentAmount)}';

    return frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('payables-export'),
          fileLabel: t('payables.tabs.balances'),
          rowCount: rows.length,
          more: [
            ledgerExportFile(
              context,
              ref,
              orgId: orgId,
              from: days.from,
              to: days.to,
              branchId: branchId,
            ),
          ],
          onExport: (_) => exportRows<SupplierBalanceRow>(
            context,
            ref,
            filename: 'Madar-Supplier-Balances',
            title: t('payables.tabs.balances'),
            rows: rows,
            totals: true,
            columns: [
              xcol(
                t('payables.col.supplier'),
                (r) => r.supplierName,
                width: 26,
              ),
              xcol(
                t('payables.col.weOwe'),
                (r) => r.balance,
                type: ExcelColumnType.money,
                total: true,
              ),
              xcol(
                t('payables.col.overdue'),
                (r) => r.overdue,
                type: ExcelColumnType.money,
                total: true,
              ),
              xcol(
                t('payables.col.onAccount'),
                (r) => r.onAccount,
                type: ExcelColumnType.money,
                total: true,
              ),
              xcol(t('payables.col.lastPayment'), (r) => r.lastPaymentOn ?? ''),
            ],
          ),
        ),
        filters: pills,
        figures: async.failedFirst
            ? null
            : DashFigures(
                items: [
                  DashLedgerItem(
                    key: 'owe',
                    label: t('payables.col.weOwe'),
                    value: data?.totalBalance ?? 0,
                    format: DashStatFormat.money,
                    loading: async.awaitingFirst,
                  ),
                  DashLedgerItem(
                    key: 'overdue',
                    label: t('payables.col.overdue'),
                    value: data?.totalOverdue ?? 0,
                    format: DashStatFormat.money,
                    tone: DashTone.warning,
                    loading: async.awaitingFirst,
                  ),
                ],
              ),
        child: DashDataTable<SupplierBalanceRow>(
          key: const ValueKey('balances-table'),
          columns: [
            DashColumn(
              id: 'supplier',
              label: t('payables.col.supplier'),
              text: (r) => r.supplierName,
              phone: DashPhoneRole.title,
              minWidth: 200,
            ),
            DashColumn(
              id: 'balance',
              label: t('payables.col.weOwe'),
              text: (r) => f.fmtMoney(r.balance),
              sortValue: (r) => r.balance,
              numeric: true,
              minWidth: 140,
            ),
            DashColumn(
              id: 'overdue',
              label: t('payables.col.overdue'),
              text: (r) => orDash(r.overdue),
              sortValue: (r) => r.overdue,
              numeric: true,
              minWidth: 140,
            ),
            DashColumn(
              id: 'on_account',
              label: t('payables.col.onAccount'),
              text: (r) => orDash(r.onAccount),
              sortValue: (r) => r.onAccount,
              numeric: true,
              minWidth: 140,
            ),
            DashColumn(
              id: 'last',
              label: t('payables.col.lastPayment'),
              text: last,
              minWidth: 200,
            ),
          ],
          rows: rows,
          rowKey: (r) => r.supplierId,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(supplierBalancesProvider(key)),
          retrying: async.isLoading,
          onRowTap: (r) => ref.openRecord(context, supplierPath(r.supplierId), {
            'tab': 'statement',
          }),
          empty: DashEmptyState(
            icon: 'scale',
            title: t('payables.empty.balances'),
          ),
        ),
      ),
    );
  }
}
