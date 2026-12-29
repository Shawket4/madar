/// Ingredients (`/inventory/ingredients`; web `items-page.tsx`): the org's
/// catalog, with the picked branch's book stock beside it, and on its second
/// tab the categories (`?tab=categories`). An ingredient opens as a page.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, BranchStockRow, OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_export.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import '../shared/no_org.dart';
import '../shared/on_hand.dart';
import 'archive_dialog.dart';
import 'ingredient_dialog.dart';
import '../shared/page_parts.dart';
import 'categories_tab.dart';
import 'ingredient_form.dart' show warmIngredientForm;
import 'ingredients_data.dart';

class IngredientsPage extends ConsumerStatefulWidget {
  const IngredientsPage({super.key});

  @override
  ConsumerState<IngredientsPage> createState() => _IngredientsPageState();
}

class _IngredientsPageState extends ConsumerState<IngredientsPage> {
  /// One frame whichever tab is open: the tab row keeps its place.
  final _frame = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final title = t('inventory.catalog.title');
    final orgId = ref.watch(orgIdProvider);
    if (orgId == null) return InventoryNoOrgPage(title: title);
    final categories = context.pageParam('tab') == 'categories';

    Widget frame(TabParts p) => DashListPage(
      key: _frame,
      title: title,
      description: t('inventory.catalog.subtitle'),
      exportButton: p.exportButton,
      primary: p.primary,
      more: p.more,
      tabs: DashTabs<String>(
        value: categories ? 'categories' : 'items',
        onChange: (v) =>
            context.setPageParams({'tab': v == 'items' ? null : v}),
        items: [
          DashTab(value: 'items', label: title),
          DashTab(value: 'categories', label: t('inventory.categories.title')),
        ],
      ),
      search: p.search,
      filters: p.filters,
      child: p.child,
    );

    return DashPageScope(
      branch: !categories,
      dates: false,
      child: categories
          ? CategoriesTab(orgId: orgId, frame: frame)
          : _ItemsTab(orgId: orgId, frame: frame),
    );
  }
}

class _ItemsTab extends ConsumerStatefulWidget {
  const _ItemsTab({required this.orgId, required this.frame});

  final String orgId;
  final TabFrame frame;

  @override
  ConsumerState<_ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends ConsumerState<_ItemsTab> with DashRememberedState {
  IngredientFilter _filter = IngredientFilter.all;
  IngredientView _view = IngredientView.active;
  String _q = '';

  @override
  String get memoryKey => 'inventory.ingredients';

  @override
  Map<String, Object?> get rememberedValues => {
    'filter': _filter.name,
    'view': _view.name,
    'q': _q,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _filter = m.enumOr('filter', IngredientFilter.values, IngredientFilter.all);
    _view = m.enumOr('view', IngredientView.values, IngredientView.active);
    _q = m.string('q') ?? '';
  }

  void _open(OrgIngredient it) =>
      ref.openRecord(context, ingredientPath(it.id));

  Future<void> _new() async {
    final made = await showIngredientDialog(
      context,
      orgId: widget.orgId,
      branches: [
        for (final b in ref.read(branchesProvider).value ?? const <Branch>[])
          if (b.isActive) b,
      ],
    );
    if (made != null && mounted) _open(made);
  }

  Future<void> _export(
    List<OrgIngredient> rows,
    Map<String, BranchStockRow> stock, {
    required bool hasBranch,
  }) {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    String status(OrgIngredient it) => switch (exportStatus(stock[it.id])) {
      StockStatus.neverCounted => t('inventory.stock.neverCounted'),
      StockStatus.low => t('inventory.stock.low'),
      StockStatus.ok => t('inventory.stock.ok'),
    };
    return exportRows<OrgIngredient>(
      context,
      ref,
      filename: 'Madar-Ingredients',
      title: t('inventory.catalog.title'),
      rows: rows,
      columns: [
        xcol(t('inventory.catalog.name'), (it) => it.name, width: 28),
        xcol(t('inventory.catalog.category'), (it) => it.categoryName),
        xcol(
          t('inventory.catalog.costPerUnit'),
          (it) => it.costPerUnit,
          type: ExcelColumnType.money,
          width: 14,
        ),
        xcol(
          t('inventory.catalog.unit'),
          (it) => f.fmtUnit(it.unit),
          width: 10,
        ),
        xcol(
          t('inventory.catalog.supplier'),
          (it) => it.supplierName ?? '—',
          width: 22,
        ),
        if (hasBranch) ...[
          xcol(
            t('inventory.catalog.onHand'),
            (it) => stock[it.id]?.onHand,
            type: ExcelColumnType.number,
            width: 12,
          ),
          xcol(
            t('inventory.catalog.reorderPoint'),
            (it) => stock[it.id]?.parMin,
            type: ExcelColumnType.number,
            width: 14,
          ),
          xcol(t('inventory.stock.status'), status, width: 14),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final orgId = widget.orgId;
    final branchId = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final hasBranch = branchId != null;
    final a = ref.watch(authzProvider);

    final catalog = ref.watch(inventoryCatalogProvider(orgId));
    // The org's branches: the active ones feed the dialog's reorder levels.
    ref.watch(branchesProvider);
    final stock = hasBranch ? ref.watch(branchStockProvider(branchId)) : null;
    final byId = stockByIngredient(stock?.value);
    final all = filterIngredients(
      catalog.value ?? const [],
      byId,
      _filter,
      hasBranch: hasBranch,
      view: _view,
    );
    final rows = [
      for (final it in all)
        if (matchesText(_q, [it.name, it.categoryName, it.supplierName])) it,
    ];
    final archivedView = _view == IngredientView.archived;

    return widget.frame(
      TabParts(
        exportButton: DashExportButton(
          key: const ValueKey('ingredients-export'),
          enabled: all.isNotEmpty,
          rowCount: all.length,
          onExport: (_) => _export(all, byId, hasBranch: hasBranch),
        ),
        primary: a.can(Cap.inventoryItemsCreate)
            ? DashButton(
                key: const ValueKey('ingredients-new'),
                label: t('inventory.catalog.newItem'),
                icon: 'plus',
                onPressed: _new,
                onIntent: () => warmIngredientForm(ref, orgId),
              )
            : null,
        search: DashSearch(
          value: _q,
          debounce: null,
          onChange: (v) => setState(() => _q = v),
          placeholder: t('inventory.catalog.search'),
        ),
        filters: [
          DashSegmentedControl<IngredientView>(
            key: const ValueKey('ingredients-view'),
            semanticLabel: t('common.status'),
            value: _view,
            onChanged: (v) => setState(() => _view = v),
            options: [
              DashOption(
                value: IngredientView.active,
                label: t('inventory.archive.active'),
              ),
              DashOption(
                value: IngredientView.archived,
                label: t('inventory.archive.archivedTab'),
              ),
            ],
          ),
          if (hasBranch && !archivedView)
            DashSegmentedControl<IngredientFilter>(
              key: const ValueKey('ingredients-filter'),
              semanticLabel: t('inventory.catalog.stockTab'),
              value: _filter,
              onChanged: (v) => setState(() => _filter = v),
              options: [
                DashOption(value: IngredientFilter.all, label: t('common.all')),
                DashOption(
                  value: IngredientFilter.low,
                  label: t('inventory.today.lowStock'),
                ),
                DashOption(
                  value: IngredientFilter.uncounted,
                  label: t('inventory.stock.neverCounted'),
                ),
              ],
            ),
        ],
        child: IngredientsTable(
          rows: rows,
          stock: byId,
          hasBranch: hasBranch,
          archivedView: archivedView,
          filtered: _q.isNotEmpty || (catalog.value?.isNotEmpty ?? false),
          loading: catalog.awaitingFirst,
          // Kept while Retry runs (no false "No ingredients yet" in between).
          errorText: catalog.errorText(t) ?? stock?.errorText(t),
          onRetry: () {
            ref.invalidate(inventoryCatalogProvider(orgId));
            if (hasBranch) ref.invalidate(branchStockProvider(branchId));
          },
          retrying: catalog.isLoading || (stock?.isLoading ?? false),
          onOpen: _open,
          // Its stock history, when a branch is picked.
          onIntent: branchId == null
              ? null
              : (it) => ref.warm(
                  ingredientMovementsProvider((
                    branchId: branchId,
                    ingredientId: it.id,
                  )),
                ),
          acts: !a.can(Cap.inventoryAdjust)
              ? null
              : (it) => [
                  DashAct(
                    label: t('common.open'),
                    icon: 'pencil',
                    run: () => _open(it),
                  ),
                  it.archivedAt != null
                      ? DashAct(
                          label: t('inventory.archive.unarchive'),
                          icon: unarchiveGlyph,
                          run: () => unarchiveIngredient(
                            context,
                            ref,
                            orgId: orgId,
                            id: it.id,
                            name: it.name,
                          ),
                        )
                      : DashAct(
                          label: t('inventory.archive.action'),
                          icon: archiveGlyph,
                          run: () => showArchiveIngredientDialog(
                            context,
                            orgId: orgId,
                            item: it,
                          ),
                        ),
                ],
        ),
      ),
    );
  }
}

/// The catalog table (INV-ING-007…013): Name, Category, Standard cost,
/// Supplier, and with a branch On hand, Reorder point and Status. Below 760
/// each row is a card.
class IngredientsTable extends ConsumerWidget {
  /// A money or quantity column: its figures, never the free space.
  static const double _figureWidth = Space.xxl * 4;

  const IngredientsTable({
    required this.rows,
    required this.stock,
    required this.hasBranch,
    this.archivedView = false,
    required this.loading,
    required this.errorText,
    required this.onRetry,
    this.retrying = false,
    required this.onOpen,
    this.onIntent,
    required this.filtered,
    this.acts,
    super.key,
  });

  final List<OrgIngredient> rows;
  final Map<String, BranchStockRow> stock;
  final bool hasBranch;

  /// The Archived view: its own empty state.
  final bool archivedView;
  final bool loading;
  final String? errorText;
  final VoidCallback onRetry;
  final bool retrying;
  final ValueChanged<OrgIngredient> onOpen;
  final ValueChanged<OrgIngredient>? onIntent;

  /// Rows were narrowed: an empty table says nothing matches.
  final bool filtered;
  final List<DashAct> Function(OrgIngredient it)? acts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    Widget dash() =>
        Text('—', style: DashType.body.copyWith(color: c.textMuted));
    return DashDataTable<OrgIngredient>(
      key: const ValueKey('ingredients-table'),
      rows: rows,
      rowKey: (it) => it.id,
      loading: loading,
      errorMessage: errorText,
      onRetry: onRetry,
      retrying: retrying,
      onRowTap: onOpen,
      onRowIntent: onIntent,
      rowActions: acts == null
          ? null
          : (context, it) => DashRowMenu(
              key: ValueKey('ingredient-menu-${it.id}'),
              name: it.name,
              acts: acts!(it),
            ),
      empty: archivedView
          ? DashEmptyState(
              key: const ValueKey('ingredients-archived-empty'),
              icon: archiveGlyph,
              title: t('inventory.archive.none'),
            )
          : filtered
          ? null
          : DashEmptyState(
              icon: 'boxes',
              title: t('inventory.catalog.noItems'),
            ),
      columns: [
        DashColumn(
          id: 'name',
          label: t('inventory.catalog.name'),
          text: (it) => it.name,
          cell: (context, it) {
            final name = MadarClippedText(
              it.name,
              textDirection: dashTextDirectionOf(it.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            );
            if (it.archivedAt == null) return name;
            return Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.sm,
              children: [
                Flexible(child: name),
                const ArchivedBadge(),
              ],
            );
          },
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 5,
        ),
        DashColumn(
          id: 'category_name',
          label: t('inventory.catalog.category'),
          text: (it) => it.categoryName,
          cell: (context, it) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashBadge(it.categoryName),
          ),
          minWidth: Space.xxl * 4 + Space.sm,
        ),
        DashColumn(
          id: 'cost_per_unit',
          label: t('inventory.catalog.standardCost'),
          // Searched by its raw figure, as the web's accessor (INV-ALL-021).
          text: (it) =>
              it.costPerUnit == null ? '' : jsNumberString(it.costPerUnit!),
          figure: (it) => f.fmtMoney(it.costPerUnit),
          cell: (context, it) => Text(dashFigure(f.fmtMoney(it.costPerUnit))),
          numeric: true,
          width: _figureWidth,
        ),
        DashColumn(
          id: 'supplier_name',
          label: t('inventory.catalog.supplier'),
          text: (it) => it.supplierName ?? '',
          cell: (context, it) => it.supplierName == null
              ? dash()
              : MadarClippedText(
                  it.supplierName!,
                  textDirection: dashTextDirectionOf(it.supplierName!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          minWidth: Space.xxl * 5,
        ),
        if (hasBranch) ...[
          DashColumn(
            id: 'on_hand',
            label: t('inventory.catalog.onHand'),
            searchable: false,
            cell: (context, it) {
              final s = stock[it.id];
              return s == null
                  ? dash()
                  : OnHand(qty: s.onHand, unit: s.unit, style: DashType.mono);
            },
            numeric: true,
            width: _figureWidth + Space.lg,
          ),
          DashColumn(
            id: 'par',
            label: t('inventory.catalog.reorderPoint'),
            searchable: false,
            cell: (context, it) {
              final s = stock[it.id];
              if (s?.parMin == null) return dash();
              return Text(
                dashFigure('${f.fmtNumber(s!.parMin)} ${f.fmtUnit(s.unit)}'),
              );
            },
            numeric: true,
            width: _figureWidth + Space.lg,
          ),
          DashColumn(
            id: 'status',
            label: t('inventory.stock.status'),
            searchable: false,
            cell: (context, it) => switch (stockStatus(stock[it.id])) {
              null => const SizedBox.shrink(),
              StockStatus.neverCounted => DashStatusPill(
                label: t('inventory.stock.neverCounted'),
                icon: 'circle-dashed',
              ),
              StockStatus.low => DashStatusPill(
                label: t('inventory.stock.low'),
                tone: DashTone.warning,
              ),
              StockStatus.ok => DashStatusPill(
                label: t('inventory.stock.ok'),
                tone: DashTone.success,
              ),
            },
            // "Never counted" with its glyph fits on one line.
            width: Space.xxl * 4 + Space.lg,
          ),
        ],
      ],
    );
  }
}
