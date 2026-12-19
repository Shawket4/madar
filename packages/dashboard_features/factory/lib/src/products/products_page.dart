/// Products and BOMs (`/factory/products`; `factory-recipe.html`): the items
/// the factory makes with what one batch makes, the extra cost, the shelf life
/// and the active recipe version; a row opens the recipe editor.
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

class ProductsPage extends ConsumerWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return FactoryPage(
      title: t.f('factory.products.title', 'Products and BOMs'),
      view: (context, ref, place) {
        final canEdit = ref.watch(
          authzProvider.select((a) => a.can(Cap.productionBomsEdit)),
        );
        return (
          tabs: null,
          actions: [
            if (canEdit)
              DashButton(
                key: const ValueKey('products-move'),
                label: t.f(
                  'factory.products.moveRecipe',
                  'Move a recipe to the factory',
                ),
                variant: DashButtonVariant.outline,
                onIntent: () =>
                    ref.warm(factoryMenuItemsProvider(place.orgId)),
                onPressed: () => showMoveDialog(context, place: place),
              ),
            if (canEdit)
              DashButton(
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
              ),
          ],
          body: ProductsTable(place: place),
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
    return DashDataTable<ProductionProduct>(
      key: const ValueKey('products-table'),
      rows: q.value ?? const [],
      rowKey: (p) => p.orgIngredientId,
      loading: q.awaitingFirst,
      errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
      onRetry: () => ref.invalidate(productionProductsProvider(key)),
      retrying: q.isLoading,
      hideViewOptions: true,
      searchPlaceholder: t('common.search'),
      empty: DashEmptyState(
        icon: 'layers',
        title: t.f('factory.products.noRecipe', 'No recipe yet'),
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
          cell: (context, p) => FigureText(
            f.fmtMoney(p.activeBom?.extraCostPerBatch),
          ),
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
          cell: (context, p) => Text(
            p.activeBom == null
                ? t.f('factory.products.noRecipe', 'No recipe yet')
                : t.f(
                    'factory.products.versionActive',
                    'Version {{version}} · active',
                    args: {'version': p.activeBom!.version},
                  ),
          ),
          minWidth: Space.xxl * 4,
        ),
      ],
    );
  }
}
