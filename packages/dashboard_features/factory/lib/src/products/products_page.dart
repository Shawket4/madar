/// Products and recipes (`/factory/products`; web `products-page.tsx`): the
/// items the factory makes with what one batch makes, the extra cost, the
/// shelf life and the active recipe version; a row opens its recipe.
library;

import 'package:dashboard_api/dashboard_api.dart' show ProductionProduct;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/page_parts.dart';
import 'move_dialog.dart';
import 'new_product_dialog.dart';
import 'product_editor.dart';

/// The active recipes (to tell a prep item from a finished product).
final activeBomsProvider = Provider.autoDispose
    .family<AsyncValue<Set<String>>, ReadyPlace>(
      (ref, p) => ref
          .watch(
            productionBomsProvider((
              orgId: p.orgId,
              branchId: p.branchId,
              outputItemId: null,
              includeInactive: false,
            )),
          )
          .whenData(prepItemIds),
    );

ProductSeed seedOf(ProductionProduct p) => (
  id: p.orgIngredientId,
  name: p.name,
  unit: p.unit,
  shelfLifeDays: p.shelfLifeDays,
);

/// What is typed in the search.
final productsSearchProvider =
    NotifierProvider.autoDispose<FormCell<String>, String>(
      () => FormCell(() => ''),
    );

class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    List<ProductionProduct> rows,
    Set<String> prep,
  ) {
    final t = ref.read(tProvider);
    ExcelColumn<ProductionProduct> col(
      String key,
      String en,
      Object? Function(ProductionProduct p) get, {
      ExcelColumnType type = ExcelColumnType.number,
      double width = 14,
    }) => ExcelColumn(
      header: t.f('factory.products.cols.$key', en),
      accessor: get,
      type: type,
      width: width,
    );
    return exportFactoryRows<ProductionProduct>(
      context,
      ref,
      filename: 'Madar-Factory-Products',
      title: t.f('factory.products.title', 'Products and recipes'),
      rows: rows,
      columns: [
        col(
          'product',
          'Product',
          (p) => p.name,
          type: ExcelColumnType.text,
          width: 26,
        ),
        col(
          'kind',
          'Kind',
          (p) => kindLabel(t, prep.contains(p.orgIngredientId)),
          type: ExcelColumnType.text,
          width: 18,
        ),
        col('batchMakes', 'One batch makes', (p) => p.activeBom?.outputQty),
        col(
          'extraCost',
          'Extra cost per batch',
          (p) => p.activeBom?.extraCostPerBatch,
          type: ExcelColumnType.money,
        ),
        col('shelfLife', 'Shelf life', (p) => p.shelfLifeDays),
        col('recipe', 'Recipe', (p) => p.activeBom?.version),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return FactoryPage(
      title: t.f('factory.products.title', 'Products and recipes'),
      view: (context, ref, place) {
        final canEdit = ref.watch(
          authzProvider.select((a) => a.can(Cap.productionBomsEdit)),
        );
        final rows =
            ref
                .watch(
                  productionProductsProvider((
                    orgId: place.orgId,
                    branchId: place.branchId,
                  )),
                )
                .value ??
            const <ProductionProduct>[];
        final prep =
            ref.watch(activeBomsProvider(place)).value ?? const <String>{};
        return FactoryView(
          description: t.f(
            'factory.products.hintMenu',
            'What the factory makes and stocks. A recipe base in the menu is only shared lines; it is never stocked.',
          ),
          exportButton: DashExportButton(
            key: const ValueKey('products-export'),
            enabled: rows.isNotEmpty,
            rowCount: rows.length,
            onExport: (_) => _export(context, ref, rows, prep),
          ),
          primary: canEdit
              ? DashButton(
                  key: const ValueKey('products-new'),
                  label: t.f('factory.products.new', 'New product'),
                  icon: 'plus',
                  onPressed: () async {
                    final seed = await showNewProductDialog(
                      context,
                      orgId: place.orgId,
                    );
                    if (seed != null && context.mounted) {
                      await showProductEditor(
                        context,
                        product: seed,
                        place: place,
                      );
                    }
                  },
                )
              : null,
          more: [
            if (canEdit)
              DashAct(
                label: t.f(
                  'factory.products.moveRecipe',
                  'Move a recipe to the factory',
                ),
                icon: 'arrow-left-right',
                onIntent: () => ref.warm(factoryMenuItemsProvider(place.orgId)),
                run: () => showMoveDialog(context, place: place),
              ),
          ],
          search: DashSearch(
            value: ref.watch(productsSearchProvider),
            debounce: null,
            onChange: (v) => ref.read(productsSearchProvider.notifier).set(v),
            placeholder: t.f('factory.products.search', 'Search products'),
          ),
          child: ProductsTable(place: place),
        );
      },
    );
  }
}

class ProductsTable extends ConsumerWidget {
  const ProductsTable({required this.place, super.key});

  final ReadyPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final key = (orgId: place.orgId, branchId: place.branchId);
    final q = ref.watch(productionProductsProvider(key));
    final prep = ref.watch(activeBomsProvider(place)).value ?? const <String>{};
    final all = q.value ?? const <ProductionProduct>[];
    final wanted = ref.watch(productsSearchProvider).trim().toLowerCase();
    return DashDataTable<ProductionProduct>(
      key: const ValueKey('products-table'),
      rows: [
        for (final p in all)
          if (wanted.isEmpty || p.name.toLowerCase().contains(wanted)) p,
      ],
      rowKey: (p) => p.orgIngredientId,
      loading: q.awaitingFirst,
      errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(productionProductsProvider(key)),
      retrying: q.isLoading,
      empty: all.isNotEmpty
          ? null
          : DashEmptyState(
              icon: 'layers',
              title: t.f('factory.products.none', 'No products yet'),
              description: t.f(
                'factory.products.newHint',
                'A product is an item in the catalog that the factory makes. Pick an existing item or create one.',
              ),
            ),
      onRowTap: (p) =>
          showProductEditor(context, product: seedOf(p), place: place),
      columns: [
        DashColumn<ProductionProduct>(
          id: 'product',
          label: t.f('factory.products.cols.product', 'Product'),
          text: (p) => p.name,
          cell: (context, p) => Text(p.name, style: DashType.bodyMedium),
          phone: DashPhoneRole.title,
          minWidth: Space.xxl * 4,
        ),
        DashColumn<ProductionProduct>(
          id: 'kind',
          label: t.f('factory.products.cols.kind', 'Kind'),
          searchable: false,
          cell: (context, p) =>
              Text(kindLabel(t, prep.contains(p.orgIngredientId))),
          minWidth: Space.xxl * 4,
        ),
        DashColumn<ProductionProduct>(
          id: 'batch',
          label: t.f('factory.products.cols.batchMakes', 'One batch makes'),
          searchable: false,
          cell: (context, p) => p.activeBom == null
              ? const Text('—')
              : FigureText(qtyWithUnit(f, p.activeBom!.outputQty, p.unit)),
          numeric: true,
          minWidth: Space.xxl * 3,
        ),
        DashColumn<ProductionProduct>(
          id: 'extra',
          label: t.f('factory.products.cols.extraCost', 'Extra cost per batch'),
          searchable: false,
          cell: (context, p) =>
              FigureText(f.fmtMoney(p.activeBom?.extraCostPerBatch)),
          numeric: true,
          minWidth: Space.xxl * 3,
        ),
        DashColumn<ProductionProduct>(
          id: 'shelf',
          label: t.f('factory.products.cols.shelfLife', 'Shelf life'),
          searchable: false,
          cell: (context, p) => Text(
            p.shelfLifeDays == null
                ? t.f('factory.products.noShelfLife', 'None')
                : t.f(
                    'factory.products.shelfLifeDays',
                    '{{count}} day',
                    count: p.shelfLifeDays,
                    args: {'count': p.shelfLifeDays},
                  ),
          ),
          minWidth: Space.xxl * 2 + Space.lg,
        ),
        DashColumn<ProductionProduct>(
          id: 'recipe',
          label: t.f('factory.products.cols.recipe', 'Recipe'),
          searchable: false,
          cell: (context, p) => p.activeBom == null
              ? Text(
                  t.f('factory.products.noRecipe', 'No recipe yet'),
                  style: DashType.body.copyWith(
                    color: context.madarColors.textSecondary,
                  ),
                )
              : DashStatusPill(
                  label: t.f(
                    'factory.products.versionActive',
                    'Version {{version}} · active',
                    args: {'version': p.activeBom!.version},
                  ),
                  tone: DashTone.success,
                ),
          minWidth: Space.xxl * 4,
        ),
      ],
    );
  }
}
