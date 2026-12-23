/// The Returns tab (web `returns-tab.tsx`): what went back to suppliers,
/// newest first. Ref, Supplier (with the place and the reason under it),
/// Items, Value (Σ |line cost|) and the Outcome: credit, replacement, or
/// "—" for a return filed before outcomes existed. New return opens
/// [showReturnDialog]; Export writes what the table shows.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, GoodsReceipt, OrgIngredient, Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_labels.dart';
import '../shared/page_parts.dart';
import '../shared/two_line_cell.dart';
import 'purchasing_d2_data.dart';
import 'purchasing_data.dart';
import 'return_dialog.dart';

/// The outcome's words: credit, replacement, or "—" when unknown.
String returnOutcomeLabel(Translator t, bool? forCredit) => switch (forCredit) {
  true => t('inventory.purchasing.outcomeCredit'),
  false => t('inventory.purchasing.outcomeReplacement'),
  null => '—',
};

class ReturnsTab extends ConsumerStatefulWidget {
  const ReturnsTab({
    required this.orgId,
    required this.frame,
    required this.pills,
    super.key,
  });

  final String orgId;
  final TabFrame frame;

  /// Orders | Returns.
  final List<Widget> pills;

  @override
  ConsumerState<ReturnsTab> createState() => _ReturnsTabState();
}

class _ReturnsTabState extends ConsumerState<ReturnsTab> {
  static const String _all = 'all';
  String _supplier = _all;

  Future<void> _export(
    List<GoodsReceipt> rows,
    String Function(GoodsReceipt r) items,
  ) {
    final t = ref.read(tProvider);
    return exportRows<GoodsReceipt>(
      context,
      ref,
      filename: 'Madar-Returns',
      title: t('inventory.purchasing.returns'),
      rows: rows,
      columns: [
        xcol(t('inventory.purchasing.reference'), _refOf, width: 18),
        xcol(
          t('common.date'),
          (r) => isoString(r.receivedAt),
          type: ExcelColumnType.date,
          width: 14,
        ),
        xcol(
          t('inventory.purchasing.supplier'),
          (r) => r.supplierName ?? '—',
          width: 24,
        ),
        xcol(t('inventory.purchasing.item'), items, width: 36),
        xcol(
          t('inventory.purchasing.value'),
          returnTotal,
          type: ExcelColumnType.money,
        ),
        xcol(
          t('inventory.purchasing.outcome'),
          (r) => returnOutcomeLabel(t, r.forCredit),
        ),
        xcol(
          t('inventory.purchasing.reason'),
          (r) => r.reason ?? '',
          width: 24,
        ),
      ],
    );
  }

  static String _refOf(GoodsReceipt r) =>
      poReference(id: r.id, reference: r.reference);

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final key = branchId ?? allBranchesId;
    final async = ref.watch(purchaseReturnsProvider(key));
    final rows = [
      for (final r in async.value ?? const <GoodsReceipt>[])
        if (_supplier == _all || r.supplierId == _supplier) r,
    ];
    final places = {
      for (final b in ref.watch(branchesProvider).value ?? const <Branch>[])
        b.id: b.name,
    };
    final units = {
      for (final i
          in ref.watch(inventoryCatalogProvider(widget.orgId)).value ??
              const <OrgIngredient>[])
        i.id: i.unit,
    };
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ??
        const <Supplier>[];
    final canReturn = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingOrdersEdit)),
    );

    String items(GoodsReceipt r) => [
      for (final l in r.lines)
        '${l.ingredientName}, '
            '${qtyWithUnit(f, l.quantity.abs(), units[l.orgIngredientId])}',
    ].join(' · ');
    // "From the delivery of {when} · place · reason"; an old return without
    // that date shows its own.
    String under(GoodsReceipt r) => [
      r.returnedFromReceivedAt == null
          ? f.fmtDate(r.receivedAt)
          : t(
              'inventory.purchasing.fromDelivery',
              args: {'when': f.fmtDate(r.returnedFromReceivedAt)},
            ),
      if (branchId == null) ?places[r.branchId],
      if (r.reason != null && r.reason!.isNotEmpty) r.reason!,
    ].join(' · ');

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('returns-export'),
          enabled: rows.isNotEmpty,
          rowCount: rows.length,
          onExport: (_) => _export(rows, items),
        ),
        primary: canReturn
            ? DashButton(
                key: const ValueKey('returns-new'),
                label: t('inventory.purchasing.newReturn'),
                icon: 'plus',
                onPressed: () => showReturnDialog(context, branchId: branchId),
              )
            : null,
        filters: [
          ...widget.pills,
          DashSelect<String>(
            key: const ValueKey('returns-filter-supplier'),
            options: [
              DashOption(
                value: _all,
                label: t('inventory.purchasing.allSuppliers'),
              ),
              for (final s in suppliers) DashOption(value: s.id, label: s.name),
            ],
            value: _supplier,
            onChanged: (v) => setState(() => _supplier = v),
            semanticLabel: t('inventory.purchasing.supplier'),
            expand: false,
            width: Space.xxl * 5,
          ),
        ],
        child: DashDataTable<GoodsReceipt>(
          key: const ValueKey('returns-table'),
          columns: [
            DashColumn(
              id: 'reference',
              label: t('inventory.purchasing.reference'),
              text: _refOf,
              cell: (context, r) => MadarClippedText(
                _refOf(r),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              phone: DashPhoneRole.title,
              minWidth: Space.xxl * 3,
            ),
            DashColumn(
              id: 'supplier_name',
              label: t('inventory.purchasing.supplier'),
              text: (r) => r.supplierName ?? '—',
              cell: (context, r) => TwoLineCell(
                [
                  r.supplierName ?? '—',
                  if (r.poReference != null && r.poReference!.isNotEmpty)
                    r.poReference!,
                ].join(' · '),
                under(r),
              ),
              minWidth: Space.xxl * 7,
            ),
            DashColumn(
              id: 'items',
              label: t('inventory.purchasing.item'),
              text: items,
              minWidth: Space.xxl * 5,
            ),
            DashColumn(
              id: 'value',
              label: t('inventory.purchasing.value'),
              text: (r) => f.fmtMoney(returnTotal(r)),
              sortValue: returnTotal,
              numeric: true,
              minWidth: Space.xxl * 3 + Space.lg,
            ),
            DashColumn(
              id: 'outcome',
              label: t('inventory.purchasing.outcome'),
              text: (r) => returnOutcomeLabel(t, r.forCredit),
              minWidth: Space.xxl * 3 + Space.lg,
            ),
          ],
          rows: rows,
          rowKey: (r) => r.id,
          loading: async.awaitingFirst,
          errorMessage: async.errorText(t),
          onRetry: () => ref.invalidate(purchaseReturnsProvider(key)),
          retrying: async.isLoading,
          empty: DashEmptyState(
            icon: 'undo-2',
            title: t('inventory.purchasing.noReturns'),
          ),
        ),
      ),
    );
  }
}
