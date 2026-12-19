/// The Bills tab (and, through [DocsListTab], the Debit notes tab): the
/// documents of one kind, newest first, by status and supplier, paged on the
/// server. A row opens its sheet ([showBillSheet]).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DocKind, DocStatus, SupplierDoc;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import 'bill_sheet.dart';
import 'payables_data.dart';
import 'payables_format.dart';

/// A documents table: [kinds] is what the tab may show (a kind filter when
/// more than one), [emptyKey] its empty state's words.
class DocsListTab extends ConsumerStatefulWidget {
  const DocsListTab({
    required this.orgId,
    required this.kinds,
    required this.emptyKey,
    required this.keyPrefix,
    super.key,
  });

  final String orgId;
  final List<DocKind> kinds;
  final String emptyKey;
  final String keyPrefix;

  @override
  ConsumerState<DocsListTab> createState() => _DocsListTabState();
}

class _DocsListTabState extends ConsumerState<DocsListTab> {
  late DocKind _kind = widget.kinds.first;
  DocStatus? _status;
  String? _supplierId;
  bool _onHold = false;
  int _page = 0;

  void _reset(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  DocsKey _key(String? branchId, int size, [int? page]) => (
    orgId: widget.orgId,
    kind: _kind,
    status: _status,
    supplierId: _supplierId,
    branchId: branchId,
    payState: null,
    onHold: _onHold ? true : null,
    from: null,
    to: null,
    q: null,
    limit: size,
    offset: (page ?? _page) * size,
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final size = DashPageSizeScope.sizeOf(context);
    final key = _key(branchId, size);
    final docs = ref.watch(supplierDocsProvider(key));
    final suppliers = ref.watch(inventorySuppliersProvider(widget.orgId));
    final rows = docs.value?.items ?? const <SupplierDoc>[];

    final toolbar = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.kinds.length > 1)
          DashSegmentedControl<DocKind>(
            key: ValueKey('${widget.keyPrefix}-kind'),
            semanticLabel: t('payables.col.document'),
            options: [
              for (final k in widget.kinds)
                DashOption(value: k, label: docKindLabel(t, k)),
            ],
            value: _kind,
            onChanged: (k) => _reset(() => _kind = k),
          ),
        DashFilterSelect<DocStatus>(
          key: ValueKey('${widget.keyPrefix}-status'),
          label: t('payables.col.status'),
          allLabel: t('payables.filter.allStatuses'),
          options: [
            for (final s in [
              DocStatus.draft,
              DocStatus.posted,
              DocStatus.reversed,
              DocStatus.cancelled,
            ])
              DashOption(value: s, label: docStatusLabel(t, s)),
          ],
          value: _status,
          onChanged: (s) => _reset(() => _status = s),
        ),
        DashFilterSelect<String>(
          key: ValueKey('${widget.keyPrefix}-supplier'),
          label: t('payables.col.supplier'),
          allLabel: t('payables.filter.allSuppliers'),
          searchable: true,
          options: [
            for (final s in suppliers.value ?? const [])
              DashOption(value: s.id, label: s.name),
          ],
          value: _supplierId,
          onChanged: (s) => _reset(() => _supplierId = s),
        ),
        DashCheckChip(
          key: ValueKey('${widget.keyPrefix}-hold'),
          label: t('payables.onHold'),
          value: _onHold,
          onChanged: (v) => _reset(() => _onHold = v),
        ),
      ],
    );

    Widget due(SupplierDoc d) => Text(
      d.dueDate == null ? '—' : f.fmtDate(d.dueDate),
      style: DashType.body.copyWith(color: context.madarColors.textPrimary),
    );

    return DashDataTable<SupplierDoc>(
      key: ValueKey('${widget.keyPrefix}-table'),
      toolbar: toolbar,
      columns: [
        DashColumn(
          id: 'ref',
          label: t('payables.col.ref'),
          text: (d) => d.ref,
          cell: (context, d) => RefCell(d.ref),
          minWidth: 96,
        ),
        DashColumn(
          id: 'supplier',
          label: t('payables.col.supplier'),
          text: (d) => d.supplierName,
          cell: (context, d) => TwoLineCell(d.supplierName, docRowSub(t, d)),
          phone: DashPhoneRole.title,
          minWidth: 200,
        ),
        DashColumn(
          id: 'invoice',
          label: t('payables.col.invoice'),
          text: (d) => d.supplierNumber ?? '',
          cell: (context, d) => Text(
            d.supplierNumber ?? '—',
            style: DashType.mono.copyWith(
              color: context.madarColors.textPrimary,
            ),
            textDirection: TextDirection.ltr,
          ),
          minWidth: 96,
        ),
        DashColumn(
          id: 'due',
          label: t('payables.col.due'),
          text: (d) => d.dueDate ?? '',
          cell: (context, d) => due(d),
          minWidth: 120,
        ),
        DashColumn(
          id: 'total',
          label: t('payables.col.total'),
          text: (d) => '${d.total}',
          cell: (context, d) => MoneyCell(d.total, f),
          numeric: true,
          minWidth: 130,
        ),
        DashColumn(
          id: 'open',
          label: t('payables.col.open'),
          text: (d) => '${d.residual}',
          cell: (context, d) => MoneyCell(d.residual, f),
          numeric: true,
          minWidth: 130,
        ),
        DashColumn(
          id: 'status',
          label: t('payables.col.status'),
          text: (d) => docStatusLabel(t, d.status),
          cell: (context, d) => Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              DocStatePill(status: d.status, payState: d.payState, t: t),
              if (d.onHold) OnHoldPill(t: t),
            ],
          ),
          searchable: false,
          minWidth: 150,
        ),
      ],
      rows: rows,
      rowKey: (d) => d.id,
      loading: docs.awaitingFirst,
      errorMessage: docs.errorText(t),
      onRetry: () => ref.invalidate(supplierDocsProvider(key)),
      retrying: docs.isLoading,
      onRowTap: (d) => showBillSheet(context, docId: d.id),
      onRowIntent: (d) => ref.warm(supplierDocProvider(d.id)),
      pageIndex: _page,
      total: docs.value?.total,
      onPageChanged: (i) => setState(() => _page = i),
      onPageIntent: (i) =>
          ref.warm(supplierDocsProvider(_key(branchId, size, i))),
      empty: DashEmptyState(icon: 'file-text', title: t(widget.emptyKey)),
    );
  }
}

class BillsTab extends StatelessWidget {
  const BillsTab({required this.orgId, super.key});

  final String orgId;

  @override
  Widget build(BuildContext context) => DocsListTab(
    orgId: orgId,
    kinds: const [DocKind.bill, DocKind.opening],
    emptyKey: 'payables.empty.bills',
    keyPrefix: 'bills',
  );
}
