/// The Price lists tab (web `price-lists-tab.tsx`): every supplier's prices
/// for the org. Supplier, Item (with the supplier's own code), Unit, From
/// (the smallest order the price holds for), Price (EGP per purchase unit,
/// up to 8 decimals), Lead, Priority and the dates it is valid; a switched
/// off line wears an Inactive pill. Filters by supplier and item; New, Edit
/// and Delete for editors; Export writes what the table shows.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Supplier, SupplierPriceLine;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/page_parts.dart';
import '../shared/two_line_cell.dart';
import 'price_line_dialog.dart';
import 'purchasing_d2_data.dart';
import 'purchasing_data.dart' show poDays, poUnitWord;

/// The filters' "no filter" value.
const String allPriceFilter = 'all';

/// [supplierId]: one supplier's prices, on its own page (no supplier column,
/// no filters); null: everyone's.
class PriceListsTab extends ConsumerStatefulWidget {
  const PriceListsTab({
    required this.orgId,
    required this.frame,
    this.pills = const [],
    this.supplierId,
    super.key,
  });

  final String orgId;
  final TabFrame frame;
  final List<Widget> pills;
  final String? supplierId;

  @override
  ConsumerState<PriceListsTab> createState() => _PriceListsTabState();
}

class _PriceListsTabState extends ConsumerState<PriceListsTab> {
  String _supplier = allPriceFilter;
  String _item = allPriceFilter;

  String _from(SupplierPriceLine l) {
    final t = ref.read(tProvider);
    final qty = ref.read(formatProvider).fmtNumber(l.minQty);
    return t(
      'inventory.purchasing.fromQtyValue',
      args: {'qty': '$qty ${poUnitWord(t, l.purchaseUnit)}'},
    );
  }

  String _price(SupplierPriceLine l) =>
      ref.read(formatProvider).fmtMoney(l.priceExact, maxFractionDigits: 6);

  String _valid(SupplierPriceLine l) {
    final f = ref.read(formatProvider);
    if (l.validFrom == null && l.validTo == null) return '—';
    return '${l.validFrom == null ? '…' : f.fmtDate(l.validFrom)} – '
        '${l.validTo == null ? '…' : f.fmtDate(l.validTo)}';
  }

  Future<void> _delete(SupplierPriceLine l) async {
    final t = ref.read(tProvider);
    final ok = await showDashConfirm(
      context,
      title: t(
        'inventory.purchasing.deletePriceLine',
        args: {'name': l.ingredientName ?? '—'},
      ),
      description: '${l.supplierName ?? '—'} · ${_price(l)}',
      confirmLabel: t('common.delete'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref.read(apiProvider).purchasing.deletePriceLine(id: l.id);
      bus.invalidate(inventoryPathFamilies);
      if (mounted) DashToast.success(context, t('common.done'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, codedErrorText(e, t));
    }
  }

  Future<void> _export(List<SupplierPriceLine> rows) {
    final t = ref.read(tProvider);
    return exportRows<SupplierPriceLine>(
      context,
      ref,
      filename: 'Madar-PriceLists',
      title: t('inventory.purchasing.priceLists'),
      rows: rows,
      columns: [
        xcol(
          t('inventory.purchasing.supplier'),
          (l) => l.supplierName ?? '—',
          width: 24,
        ),
        xcol(
          t('inventory.purchasing.item'),
          (l) => l.ingredientName ?? '—',
          width: 26,
        ),
        xcol(
          t('inventory.purchasing.supplierItemCode'),
          (l) => l.supplierCode ?? '',
          width: 18,
        ),
        xcol(
          t('inventory.catalog.unit'),
          (l) => poUnitWord(t, l.purchaseUnit),
          width: 12,
        ),
        xcol(
          t('inventory.purchasing.fromQty'),
          (l) => l.minQty,
          type: ExcelColumnType.number,
          width: 12,
        ),
        xcol(
          t('inventory.purchasing.price'),
          (l) => l.priceExact,
          type: ExcelColumnType.money,
          width: 14,
        ),
        xcol(
          t('inventory.purchasing.leadDays'),
          (l) => l.leadDays ?? '',
          type: ExcelColumnType.number,
          width: 12,
        ),
        xcol(
          t('inventory.purchasing.priority'),
          (l) => l.priority,
          type: ExcelColumnType.number,
          width: 10,
        ),
        xcol(t('inventory.purchasing.validFrom'), (l) => l.validFrom ?? ''),
        xcol(t('inventory.purchasing.validTo'), (l) => l.validTo ?? ''),
        xcol(
          t('common.status'),
          (l) => l.isActive
              ? t('common.active')
              : t('inventory.purchasing.inactive'),
          width: 12,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    ref.watch(formatProvider);
    final c = context.madarColors;
    final only = widget.supplierId;
    final async = ref.watch(priceLinesProvider(widget.orgId));
    final all = async.value ?? const <SupplierPriceLine>[];
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ??
        const <Supplier>[];
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPricesEdit)),
    );
    final supplier = only ?? _supplier;
    final rows = [
      for (final l in all)
        if ((supplier == allPriceFilter || l.supplierId == supplier) &&
            (only != null ||
                _item == allPriceFilter ||
                l.orgIngredientId == _item))
          l,
    ];
    final items = <String, String>{
      for (final l in all) l.orgIngredientId: l.ingredientName ?? '—',
    };
    Future<void> edit([SupplierPriceLine? l]) => showPriceLineDialog(
      context,
      orgId: widget.orgId,
      line: l,
      supplierId: only,
    );

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('price-export'),
          enabled: rows.isNotEmpty,
          rowCount: rows.length,
          onExport: (_) => _export(rows),
        ),
        primary: canEdit
            ? DashButton(
                key: const ValueKey('price-new'),
                label: t('inventory.purchasing.newPriceLine'),
                icon: 'plus',
                onPressed: edit,
              )
            : null,
        filters: only != null
            ? const []
            : [
                ...widget.pills,
                DashSelect<String>(
                  key: const ValueKey('price-filter-supplier'),
                  options: [
                    DashOption(
                      value: allPriceFilter,
                      label: t('inventory.purchasing.allSuppliers'),
                    ),
                    for (final s in suppliers)
                      DashOption(value: s.id, label: s.name),
                  ],
                  value: _supplier,
                  onChanged: (v) => setState(() => _supplier = v),
                  semanticLabel: t('inventory.purchasing.supplier'),
                  expand: false,
                  width: Space.xxl * 5,
                ),
                DashSelect<String>(
                  key: const ValueKey('price-filter-item'),
                  options: [
                    DashOption(
                      value: allPriceFilter,
                      label: t('inventory.purchasing.allItems'),
                    ),
                    for (final e in items.entries)
                      DashOption(value: e.key, label: e.value),
                  ],
                  value: _item,
                  onChanged: (v) => setState(() => _item = v),
                  semanticLabel: t('inventory.purchasing.item'),
                  searchable: true,
                  searchPlaceholder: t('common.search'),
                  emptyText: t('common.noResults'),
                  expand: false,
                  width: Space.xxl * 5,
                ),
              ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: Space.md,
          children: [
            Text(
              t('inventory.purchasing.priorityHint'),
              key: const ValueKey('price-priority-hint'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
            DashDataTable<SupplierPriceLine>(
              key: const ValueKey('price-table'),
              columns: _columns(t, c, withSupplier: only == null),
              rows: rows,
              rowKey: (l) => l.id,
              loading: async.awaitingFirst,
              errorMessage: async.errorText(t),
              onRetry: () => ref.invalidate(priceLinesProvider(widget.orgId)),
              retrying: async.isLoading,
              empty: DashEmptyState(
                icon: 'tag',
                title: t('inventory.purchasing.noPriceLines'),
              ),
              onRowTap: canEdit ? edit : null,
              rowActions: !canEdit
                  ? null
                  : (context, l) => DashRowMenu(
                      key: ValueKey('price-menu-${l.id}'),
                      name: l.ingredientName ?? '—',
                      acts: [
                        DashAct(
                          label: t('common.edit'),
                          icon: 'pencil',
                          run: () => edit(l),
                        ),
                        DashAct(
                          label: t('common.delete'),
                          icon: 'trash-2',
                          danger: true,
                          run: () => _delete(l),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<DashColumn<SupplierPriceLine>> _columns(
    Translator t,
    MadarColors c, {
    required bool withSupplier,
  }) => [
    if (withSupplier)
      DashColumn(
        id: 'supplier_name',
        label: t('inventory.purchasing.supplier'),
        text: (l) => l.supplierName ?? '—',
        cell: (context, l) => MadarClippedText(
          l.supplierName ?? '—',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: l.supplierName == null
              ? null
              : dashTextDirectionOf(l.supplierName!),
          style: DashType.bodyMedium.copyWith(color: c.textPrimary),
        ),
        phone: DashPhoneRole.title,
        minWidth: Space.xxl * 4,
      ),
    DashColumn(
      id: 'ingredient_name',
      label: t('inventory.purchasing.item'),
      text: (l) => l.ingredientName ?? '—',
      cell: (context, l) =>
          TwoLineCell(l.ingredientName ?? '—', l.supplierCode),
      phone: withSupplier ? DashPhoneRole.auto : DashPhoneRole.title,
      minWidth: Space.xxl * 4,
    ),
    DashColumn(
      id: 'purchase_unit',
      label: t('inventory.catalog.unit'),
      text: (l) => poUnitWord(t, l.purchaseUnit),
      minWidth: Space.xxl * 2,
    ),
    DashColumn(
      id: 'min_qty',
      label: t('inventory.purchasing.fromQty'),
      text: _from,
      minWidth: Space.xxl * 4,
    ),
    DashColumn(
      id: 'price_exact',
      label: t('inventory.purchasing.price'),
      text: (l) => '${_price(l)} / ${poUnitWord(t, l.purchaseUnit)}',
      sortValue: (l) => l.priceExact,
      numeric: true,
      minWidth: Space.xxl * 4 + Space.lg,
    ),
    DashColumn(
      id: 'lead_days',
      label: t('inventory.purchasing.lead'),
      text: (l) => l.leadDays == null ? '—' : poDays(t, l.leadDays!),
      minWidth: Space.xxl * 2,
    ),
    DashColumn(
      id: 'priority',
      label: t('inventory.purchasing.priority'),
      text: (l) => '${l.priority}',
      sortValue: (l) => l.priority,
      numeric: true,
      minWidth: Space.xxl * 2,
    ),
    DashColumn(
      id: 'valid',
      label: t('inventory.purchasing.validPeriod'),
      text: _valid,
      minWidth: Space.xxl * 6,
    ),
    DashColumn(
      id: 'is_active',
      label: t('common.status'),
      text: (l) => l.isActive ? '' : t('inventory.purchasing.inactive'),
      cell: (context, l) => l.isActive
          ? const SizedBox.shrink()
          : DashStatusPill(
              label: t('inventory.purchasing.inactive'),
              icon: 'minus-circle',
            ),
      minWidth: Space.xxl * 3,
    ),
  ];
}
