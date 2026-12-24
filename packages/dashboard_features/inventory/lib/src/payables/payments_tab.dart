/// Bills & payments ▸ Payments: every payment, by status and supplier, paged
/// on the server.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PaymentStatus, SupplierPayment;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'bills_tab.dart' show SupplierFilter;
import 'payables_data.dart';
import 'payables_format.dart';
import 'payment_dialog.dart';
import 'payments_table.dart';

class PaymentsTab extends ConsumerStatefulWidget {
  const PaymentsTab({
    required this.orgId,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;
  final TabFrame frame;
  final List<Widget> pills;

  @override
  ConsumerState<PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends ConsumerState<PaymentsTab>
    with DashRememberedState {
  PaymentStatus? _status;
  int _page = 0;

  /// In the address, as on the other tabs.
  String? get _supplier => context.pageParam('supplier');

  @override
  String get memoryKey => 'payables.payments';

  @override
  Map<String, Object?> get rememberedValues => {'status': _status?.value};

  @override
  void restoreRemembered(DashMemo m) {
    final word = m.string('status');
    _status = PaymentStatus.values.where((s) => s.value == word).firstOrNull;
    _page = 0;
  }

  void _filter(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  PaymentsKey _key(String? branchId, int size, int page) => (
    orgId: widget.orgId,
    status: _status,
    supplierId: _supplier,
    branchId: branchId,
    method: null,
    from: null,
    to: null,
    limit: size,
    offset: page * size,
  );

  Future<void> _export(String? branchId) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final f = ref.read(formatProvider);
    try {
      final rows = await fetchAllPages<SupplierPayment>(
        (offset, limit) async {
          final page = await api.listSupplierPayments(
            orgId: widget.orgId,
            status: _status,
            supplierId: _supplier,
            branchId: branchId,
            limit: limit,
            offset: offset,
          );
          return ExportPage(page.items, total: page.total);
        },
        idOf: (p) => p.id,
        run: ref.read(exportRunProvider.notifier),
      );
      if (!mounted) return;
      await exportRows<SupplierPayment>(
        context,
        ref,
        filename: 'Madar-Supplier-Payments',
        title: t('payables.tabs.payments'),
        rows: rows,
        totals: true,
        notInTotals: notPosted(t),
        columns: [
          xcol(t('payables.col.ref'), (p) => p.ref, width: 12),
          xcol(t('payables.col.supplier'), (p) => p.supplierName, width: 24),
          xcol(
            t('payables.col.setAgainst'),
            (p) => paymentAgainst(t, p),
            width: 28,
          ),
          xcol(
            t('payables.col.method'),
            (p) => methodLabel(t, p.method),
            width: 18,
          ),
          xcol(
            t('payables.col.date'),
            (p) => p.paidOn ?? p.scheduledFor ?? f.businessDate(p.createdAt),
            width: 14,
          ),
          xcol(
            t('payables.col.amount'),
            (p) => p.amount,
            type: ExcelColumnType.money,
            total: true,
          ),
          xcol(
            t('payables.col.status'),
            (p) => paymentStatusLabel(t, p.status),
            key: 'status',
            width: 14,
          ),
        ],
      );
    } on Object catch (e) {
      if (mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final size = DashPageSizeScope.sizeOf(context);
    final key = _key(branchId, size, _page);
    final total = ref.watch(
      supplierPaymentsProvider(key).select((a) => a.value?.total),
    );
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPaymentsCreate)),
    );
    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('payables-export'),
          rowCount: total,
          enabled: (total ?? 0) > 0,
          onExport: (_) => _export(branchId),
        ),
        primary: canCreate
            ? DashButton(
                key: const ValueKey('payables-new-payment'),
                label: t('payables.action.newPayment'),
                icon: 'plus',
                onPressed: () => showPaymentDialog(
                  context,
                  orgId: widget.orgId,
                  supplierId: _supplier,
                ),
              )
            : null,
        filters: [
          ...widget.pills,
          DashFilterSelect<PaymentStatus>(
            key: const ValueKey('payables-status'),
            label: t('payables.col.status'),
            allLabel: t('inventory.purchasing.allStatuses'),
            options: [
              for (final s in const [
                PaymentStatus.draft,
                PaymentStatus.posted,
                PaymentStatus.reversed,
                PaymentStatus.cancelled,
              ])
                DashOption(value: s, label: paymentStatusLabel(t, s)),
            ],
            value: _status,
            onChanged: (s) => _filter(() => _status = s),
          ),
          SupplierFilter(
            orgId: widget.orgId,
            value: _supplier,
            onChanged: (s) {
              _filter(() {});
              context.setPageParams({'supplier': s});
            },
          ),
        ],
        child: PaymentsTable(
          orgId: widget.orgId,
          paymentsKey: key,
          paging: (
            page: _page,
            total: total,
            onPage: (i) => setState(() => _page = i),
            onIntent: (i) =>
                ref.warm(supplierPaymentsProvider(_key(branchId, size, i))),
          ),
          empty: _status != null || _supplier != null
              ? null
              : DashEmptyState(
                  icon: 'banknote',
                  title: t('payables.empty.payments'),
                ),
        ),
      ),
    );
  }
}
