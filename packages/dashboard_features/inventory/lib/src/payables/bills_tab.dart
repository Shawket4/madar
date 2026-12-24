/// Bills & payments ▸ Bills: bills, or debit notes, told apart by [kind]; by
/// status, paid or not, and supplier, searched and paged on the server. A row
/// opens its sheet.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DocKind, DocStatus, PayState, Supplier, SupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import 'docs_table.dart';
import 'opening_balance_dialog.dart';
import 'payables_data.dart';
import 'payables_format.dart';

/// Draft / Posted / Reversed / Cancelled: bills and payments go through the
/// same four.
const List<DocStatus> docStatuses = [
  DocStatus.draft,
  DocStatus.posted,
  DocStatus.reversed,
  DocStatus.cancelled,
];

/// "All suppliers", or one.
class SupplierFilter extends ConsumerWidget {
  const SupplierFilter({
    required this.orgId,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String orgId;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashFilterSelect<String>(
      key: const ValueKey('payables-supplier'),
      label: t('payables.col.supplier'),
      allLabel: t('inventory.purchasing.allSuppliers'),
      searchable: true,
      options: [
        for (final s
            in ref.watch(inventorySuppliersProvider(orgId)).value ??
                const <Supplier>[])
          if (s.isActive || s.id == value)
            DashOption(value: s.id, label: s.name),
      ],
      value: value,
      onChanged: onChanged,
    );
  }
}

class BillsTab extends ConsumerStatefulWidget {
  const BillsTab({
    required this.orgId,
    required this.kind,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;

  /// [DocKind.bill] or [DocKind.debitNote].
  final DocKind kind;
  final TabFrame frame;
  final List<Widget> pills;

  @override
  ConsumerState<BillsTab> createState() => _BillsTabState();
}

/// The one of [values] whose wire word is [word], else null.
T? _one<T>(List<T> values, String? word, String Function(T) of) =>
    values.where((v) => of(v) == word).firstOrNull;

class _BillsTabState extends ConsumerState<BillsTab> with DashRememberedState {
  DocStatus? _status;
  PayState? _pay;
  String _q = '';
  int _page = 0;

  /// In the address: other pages link to one supplier's bills.
  String? get _supplier => context.pageParam('supplier');

  @override
  String get memoryKey => 'payables.${widget.kind.value}';

  @override
  Map<String, Object?> get rememberedValues => {
    'status': _status?.value,
    'pay': _pay?.value,
    'q': _q,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _status = _one(DocStatus.values, m.string('status'), (s) => s.value);
    _pay = _one(PayState.values, m.string('pay'), (s) => s.value);
    _q = m.string('q') ?? '';
    _page = 0;
  }

  void _filter(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  DocsKey _key(String? branchId, int size, int page) => (
    orgId: widget.orgId,
    kind: widget.kind,
    status: _status,
    supplierId: _supplier,
    branchId: branchId,
    payState: _pay,
    onHold: null,
    from: null,
    to: null,
    q: _q.trim().isEmpty ? null : _q.trim(),
    limit: size,
    offset: page * size,
  );

  Future<void> _export(String? branchId) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bills = widget.kind == DocKind.bill;
    final seesDue = ref.read(authzProvider).can(Cap.purchasingPaymentsRead);
    final title = bills
        ? t('payables.tabs.bills')
        : t('payables.tabs.debitNotes');
    final k = _key(branchId, 1, 0);
    try {
      final rows = await fetchAllPages<SupplierDoc>(
        (offset, limit) async {
          final page = await api.listSupplierDocs(
            orgId: k.orgId,
            kind: k.kind,
            status: k.status,
            supplierId: k.supplierId,
            branchId: k.branchId,
            payState: k.payState,
            q: k.q,
            limit: limit,
            offset: offset,
          );
          return ExportPage(page.items, total: page.total);
        },
        idOf: (d) => d.id,
        run: ref.read(exportRunProvider.notifier),
      );
      final next = bills && seesDue
          ? nextDueOf(
              await ref.read(
                payablesDueProvider(allDueKey(widget.orgId)).future,
              ),
            )
          : const <String, String>{};
      if (!mounted) return;
      await exportRows<SupplierDoc>(
        context,
        ref,
        filename: 'Madar-Payables',
        title: title,
        rows: rows,
        totals: true,
        notInTotals: notPosted(t),
        columns: [
          xcol(t('payables.col.ref'), (d) => d.ref, width: 12),
          xcol(t('payables.col.supplier'), (d) => d.supplierName, width: 24),
          xcol(
            t('payables.col.invoice'),
            (d) => d.supplierNumber ?? '',
            width: 14,
          ),
          xcol(
            t('payables.col.due'),
            (d) => next[d.id] ?? d.dueDate ?? '',
            width: 14,
          ),
          xcol(
            t('payables.col.total'),
            (d) => d.total,
            type: ExcelColumnType.money,
            total: true,
          ),
          xcol(
            t('payables.col.open'),
            (d) => d.status == DocStatus.posted ? d.residual : null,
            type: ExcelColumnType.money,
            total: true,
          ),
          xcol(
            t('payables.col.status'),
            (d) => docStatusLabel(t, d.status),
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
    final orgId = widget.orgId;
    final bills = widget.kind == DocKind.bill;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final size = DashPageSizeScope.sizeOf(context);
    final key = _key(branchId, size, _page);
    final total = ref.watch(
      supplierDocsProvider(key).select((a) => a.value?.total),
    );
    final canCreate = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingBillsCreate)),
    );
    final filtered =
        _status != null || _pay != null || _supplier != null || _q.isNotEmpty;

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('payables-export'),
          rowCount: total,
          enabled: (total ?? 0) > 0,
          onExport: (_) => _export(branchId),
        ),
        primary: !canCreate
            ? null
            : bills
            ? DashButton(
                key: const ValueKey('payables-new-bill'),
                label: t('payables.action.newBill'),
                icon: 'plus',
                onPressed: () => startNewBill(context, ref, orgId: orgId),
              )
            : DashButton(
                key: const ValueKey('payables-new-debit-note'),
                label: t('payables.action.newDebitNote'),
                icon: 'plus',
                onPressed: () => startNewDebitNote(context, orgId: orgId),
              ),
        more: [
          if (canCreate && bills)
            DashAct(
              label: t('payables.action.openingBalance'),
              run: () => showOpeningBalanceDialog(context, orgId: orgId),
            ),
        ],
        search: DashSearch(
          value: _q,
          onChange: (v) => _filter(() => _q = v),
          placeholder: t('payables.searchDocs'),
        ),
        filters: [
          ...widget.pills,
          DashFilterSelect<DocStatus>(
            key: const ValueKey('payables-status'),
            label: t('payables.col.status'),
            allLabel: t('inventory.purchasing.allStatuses'),
            options: [
              for (final s in docStatuses)
                DashOption(value: s, label: docStatusLabel(t, s)),
            ],
            value: _status,
            onChanged: (s) => _filter(() => _status = s),
          ),
          if (bills)
            DashFilterSelect<PayState>(
              key: const ValueKey('payables-paid'),
              label: t('payables.paidFilter'),
              allLabel: t('payables.paidAll'),
              options: [
                for (final s in const [
                  PayState.notPaid,
                  PayState.partial,
                  PayState.paid,
                ])
                  DashOption(value: s, label: payStateLabel(t, s)),
              ],
              value: _pay,
              onChanged: (s) => _filter(() => _pay = s),
            ),
          SupplierFilter(
            orgId: orgId,
            value: _supplier,
            onChanged: (s) {
              _filter(() {});
              context.setPageParams({'supplier': s});
            },
          ),
        ],
        child: DocsTable(
          orgId: orgId,
          docsKey: key,
          paging: (
            page: _page,
            total: total,
            onPage: (i) => setState(() => _page = i),
            onIntent: (i) =>
                ref.warm(supplierDocsProvider(_key(branchId, size, i))),
          ),
          empty: filtered
              ? null
              : DashEmptyState(
                  icon: 'file-text',
                  title: bills
                      ? t('payables.empty.bills')
                      : t('payables.empty.debitNotes'),
                ),
        ),
      ),
    );
  }
}
