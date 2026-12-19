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
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import 'price_line_dialog.dart';
import 'purchasing_d2_data.dart';

/// The filters' "no filter" value.
const String allPriceFilter = 'all';

class PriceListsTab extends ConsumerStatefulWidget {
  const PriceListsTab({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<PriceListsTab> createState() => _PriceListsTabState();
}

class _PriceListsTabState extends ConsumerState<PriceListsTab> {
  String _supplier = allPriceFilter;
  String _item = allPriceFilter;
  bool _exporting = false;

  Future<void> _delete(SupplierPriceLine l) async {
    final t = ref.read(tProvider);
    final ok = await showDashConfirm(
      context,
      title: t('inventory.purchasing.deletePriceLine'),
      description: '${l.supplierName ?? ''} · ${l.ingredientName ?? ''}',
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

  void _afterMenu(VoidCallback action) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) action();
      });

  Future<void> _export(List<SupplierPriceLine> rows) async {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    final logo = exportLogoUrl(ref.read(publicBrandProvider).value);
    ExcelColumn<Object?> col(
      String header,
      String Function(SupplierPriceLine) get, {
      double width = 16,
    }) => ExcelColumn<Object?>(
      header: header,
      accessor: (r) => get(r! as SupplierPriceLine),
      type: ExcelColumnType.text,
      width: width,
    );
    final config = ExcelConfig(
      filename: 'Madar-PriceLists',
      logoUrl: logo,
      sheets: [
        ExcelSheet<Object?>(
          name: t('inventory.purchasing.priceLists'),
          title: t('inventory.purchasing.priceLists'),
          rows: rows,
          columns: [
            col(t('inventory.purchasing.supplier'), (l) => l.supplierName ?? '—', width: 24),
            col(t('inventory.purchasing.item'), (l) => l.ingredientName ?? '—', width: 24),
            col(t('inventory.purchasing.supplierItemCode'), (l) => l.supplierCode ?? ''),
            col(t('inventory.purchasing.purchaseUnit'), (l) => l.purchaseUnit),
            col(t('common.from'), (l) => f.fmtNumber(l.minQty)),
            col(t('inventory.purchasing.price'), (l) => f.fmtMoney(l.priceExact, maxFractionDigits: 8)),
            col(t('inventory.purchasing.lead'), (l) => l.leadDays?.toString() ?? ''),
            col(t('inventory.purchasing.priority'), (l) => '${l.priority}'),
            col(t('inventory.purchasing.validFrom'), (l) => l.validFrom ?? ''),
            col(t('inventory.purchasing.validTo'), (l) => l.validTo ?? ''),
            col(t('common.status'), (l) => l.isActive ? t('common.active') : t('common.inactive')),
          ],
        ),
      ],
    );
    setState(() => _exporting = true);
    try {
      await inventoryExportExcel(context, ref, config);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final async = ref.watch(priceLinesProvider(widget.orgId));
    final all = async.value ?? const <SupplierPriceLine>[];
    final suppliers =
        ref.watch(inventorySuppliersProvider(widget.orgId)).value ??
        const <Supplier>[];
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.purchasingPricesEdit)),
    );
    final rows = [
      for (final l in all)
        if ((_supplier == allPriceFilter || l.supplierId == _supplier) &&
            (_item == allPriceFilter || l.orgIngredientId == _item))
          l,
    ];
    // Items that have a price, by name.
    final items = <String, String>{
      for (final l in all) l.orgIngredientId: l.ingredientName ?? '—',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: Text(
            t('inventory.purchasing.priorityHint'),
            key: const ValueKey('price-priority-hint'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ),
        Expanded(
          child: DashDataTable<SupplierPriceLine>(
            key: const ValueKey('price-table'),
            columns: [
              DashColumn(
                id: 'supplier_name',
                label: t('inventory.purchasing.supplier'),
                text: (l) => l.supplierName ?? '',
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
                text: (l) => l.ingredientName ?? '',
                cell: (context, l) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MadarClippedText(
                      l.ingredientName ?? '—',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: l.ingredientName == null
                          ? null
                          : dashTextDirectionOf(l.ingredientName!),
                    ),
                    if (l.supplierCode != null && l.supplierCode!.isNotEmpty)
                      Text(
                        l.supplierCode!,
                        textDirection: TextDirection.ltr,
                        style: DashType.small.copyWith(color: c.textSecondary),
                      ),
                  ],
                ),
                minWidth: Space.xxl * 4,
              ),
              DashColumn(
                id: 'purchase_unit',
                label: t('inventory.purchasing.purchaseUnit'),
                text: (l) => t('units.${l.purchaseUnit}', defaultValue: l.purchaseUnit),
                minWidth: Space.xxl * 2,
                searchable: false,
              ),
              DashColumn(
                id: 'min_qty',
                label: t('common.from'),
                text: (l) => f.fmtNumber(l.minQty == 0 ? 1 : l.minQty),
                numeric: true,
                minWidth: Space.xxl * 2,
                searchable: false,
              ),
              DashColumn(
                id: 'price_exact',
                label: t('inventory.purchasing.price'),
                text: (l) => f.fmtMoney(l.priceExact, maxFractionDigits: 8),
                numeric: true,
                minWidth: Space.xxl * 3 + Space.lg,
                searchable: false,
              ),
              DashColumn(
                id: 'lead_days',
                label: t('inventory.purchasing.lead'),
                text: (l) => l.leadDays == null
                    ? '—'
                    : t(
                        'inventory.purchasing.leadDaysValue',
                        args: {'count': l.leadDays},
                      ),
                numeric: true,
                minWidth: Space.xxl * 2,
                searchable: false,
              ),
              DashColumn(
                id: 'priority',
                label: t('inventory.purchasing.priority'),
                text: (l) => '${l.priority}',
                numeric: true,
                minWidth: Space.xxl * 2,
                searchable: false,
              ),
              DashColumn(
                id: 'valid',
                label: '${t('inventory.purchasing.validFrom')} – ${t('inventory.purchasing.validTo')}',
                text: (l) => (l.validFrom == null && l.validTo == null)
                    ? '—'
                    : '${l.validFrom ?? '…'} – ${l.validTo ?? '…'}',
                numeric: true,
                minWidth: Space.xxl * 5,
                searchable: false,
              ),
              DashColumn(
                id: 'is_active',
                label: t('common.status'),
                text: (l) => l.isActive ? t('common.active') : t('common.inactive'),
                cell: (context, l) => l.isActive
                    ? Text('', style: DashType.body)
                    : DashStatusPill(
                        label: t('common.inactive'),
                        icon: 'minus-circle',
                      ),
                searchable: false,
                minWidth: Space.xxl * 3,
              ),
            ],
            rows: rows,
            rowKey: (l) => l.id,
            loading: async.awaitingFirst,
            errorMessage: async.errorText(t),
            onRetry: () => ref.invalidate(priceLinesProvider(widget.orgId)),
            retrying: async.isLoading,
            searchPlaceholder: t('common.search'),
            empty: DashEmptyState(
              icon: 'tag',
              title: t('inventory.purchasing.noPriceLines'),
            ),
            rowActions: !canEdit
                ? null
                : (context, l) => DashMenu(
                    key: ValueKey('price-menu-${l.id}'),
                    items: [
                      DashMenuItem(
                        label: t('common.edit'),
                        onSelected: () => _afterMenu(
                          () => showPriceLineDialog(
                            context,
                            orgId: widget.orgId,
                            line: l,
                          ),
                        ),
                      ),
                      DashMenuItem(
                        label: t('common.delete'),
                        destructive: true,
                        onSelected: () => _afterMenu(() => _delete(l)),
                      ),
                    ],
                    builder: (context, ctl) => DashIconButton(
                      icon: 'more-horizontal',
                      semanticLabel: t('common.moreActions'),
                      onPressed: ctl.toggle,
                    ),
                  ),
            toolbar: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.sm,
              children: [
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
                DashExportButton(
                  key: const ValueKey('price-export'),
                  loading: _exporting,
                  enabled: rows.isNotEmpty,
                  rowCount: rows.length,
                  onExport: (_) => _export(rows),
                ),
                if (canEdit)
                  DashButton(
                    key: const ValueKey('price-new'),
                    label: t('inventory.purchasing.newPriceLine'),
                    icon: 'plus-circle',
                    onPressed: () =>
                        showPriceLineDialog(context, orgId: widget.orgId),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
