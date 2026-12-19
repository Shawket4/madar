/// New product: an item of the catalog that the factory makes. Pick an
/// existing item, or create one through the catalog's own create (so it
/// reaches tills the catalog way). The recipe is written in the editor, whose
/// first save makes the item a product.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show CreateCatalogItemRequest, IngredientCategory, OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import 'product_editor.dart' show ProductSeed;

/// The base units a new item may have.
const List<String> factoryUnits = ['g', 'kg', 'ml', 'l', 'pcs'];

/// `GET /inventory/orgs/{org_id}/categories` (listIngredientCategories).
final factoryIngredientCategoriesProvider = FutureProvider.autoDispose
    .family<List<IngredientCategory>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/categories'));
      return ref
          .watch(apiProvider)
          .inventory
          .listIngredientCategories(orgId: orgId);
    });

typedef NewProductForm = ({
  bool create,
  String? itemId,
  String name,
  String unit,
  String? categoryId,
  bool busy,
});

final newProductFormProvider = NotifierProvider.autoDispose
    .family<FormCell<NewProductForm>, NewProductForm, String>(
      (org) => FormCell(
        () => (
          create: false,
          itemId: null,
          name: '',
          unit: 'pcs',
          categoryId: null,
          busy: false,
        ),
      ),
    );

/// Whether the dialog has what it needs.
bool newProductValid(NewProductForm s) =>
    s.create ? s.name.trim().isNotEmpty : s.itemId != null;

Future<ProductSeed?> showNewProductDialog(
  BuildContext context, {
  required String orgId,
}) => showDashDialog<ProductSeed>(
  context,
  builder: (_) => NewProductDialog(orgId: orgId),
);

class NewProductDialog extends ConsumerWidget {
  const NewProductDialog({required this.orgId, super.key});

  final String orgId;

  Future<void> _go(
    BuildContext context,
    WidgetRef ref,
    FormCell<NewProductForm> cell,
    NewProductForm s,
    List<OrgIngredient> catalog,
  ) async {
    final t = ref.read(tProvider);
    if (!s.create) {
      final i = catalog.firstWhere((x) => x.id == s.itemId);
      Navigator.of(
        context,
      ).pop((id: i.id, name: i.name, unit: i.unit, shelfLifeDays: null));
      return;
    }
    final keys = ref.read(factoryAttemptKeysProvider);
    final bus = ref.read(realtimeBusProvider);
    final act = {'new-product': s.name.trim(), 'unit': s.unit};
    cell.update(
      (x) => (
        create: x.create,
        itemId: x.itemId,
        name: x.name,
        unit: x.unit,
        categoryId: x.categoryId,
        busy: true,
      ),
    );
    try {
      final made = await ref
          .read(apiProvider)
          .inventory
          .createCatalogItem(
            orgId: orgId,
            body: CreateCatalogItemRequest(
              name: s.name.trim(),
              unit: s.unit,
              categoryId: s.categoryId,
              clientRef: keys.keyFor(act),
            ),
          );
      keys.settle(act);
      bus.invalidate(factoryPathFamilies);
      if (context.mounted) {
        Navigator.of(context).pop((
          id: made.id,
          name: made.name,
          unit: made.unit,
          shelfLifeDays: null,
        ));
      }
    } on Object catch (e) {
      cell.update(
        (x) => (
          create: x.create,
          itemId: x.itemId,
          name: x.name,
          unit: x.unit,
          categoryId: x.categoryId,
          busy: false,
        ),
      );
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final s = ref.watch(newProductFormProvider(orgId));
    final cell = ref.read(newProductFormProvider(orgId).notifier);
    final catalog = [
      for (final i
          in ref.watch(factoryCatalogProvider(orgId)).value ??
              const <OrgIngredient>[])
        if (i.isActive && i.archivedAt == null) i,
    ];
    final cats =
        ref.watch(factoryIngredientCategoriesProvider(orgId)).value ?? const [];
    NewProductForm copy({
      bool? create,
      String? item,
      String? name,
      String? unit,
      String? cat,
    }) => (
      create: create ?? s.create,
      itemId: item ?? s.itemId,
      name: name ?? s.name,
      unit: unit ?? s.unit,
      categoryId: cat ?? s.categoryId,
      busy: s.busy,
    );
    return DashSurface(
      title: t.f('factory.products.new', 'New product'),
      description: t.f(
        'factory.products.newHint',
        'A product is an item in the catalog that the factory makes. Pick an existing item or create one.',
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSwitchField(
            key: const ValueKey('new-product-create'),
            value: s.create,
            label: t.f('factory.products.createItem', 'Create a new item'),
            onChanged: (v) => cell.set(copy(create: v)),
          ),
          if (!s.create)
            DashSelectField<String>(
              key: const ValueKey('new-product-item'),
              label: t.f('factory.products.pickItem', 'Item'),
              searchable: true,
              searchPlaceholder: t('common.search'),
              value: s.itemId,
              options: [
                for (final i in catalog)
                  DashOption(
                    value: i.id,
                    label: i.name,
                    hint: fmtUnit(i.unit),
                    keywords: i.categoryName,
                  ),
              ],
              onChanged: (v) => cell.set(copy(item: v)),
            )
          else ...[
            DashFormField<String>(
              label: t.f('factory.products.itemName', 'Name'),
              builder: (context, _) => DashTextInput(
                key: const ValueKey('new-product-name'),
                value: s.name,
                semanticLabel: t.f('factory.products.itemName', 'Name'),
                onChanged: (v) => cell.set(copy(name: v)),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.md,
              children: [
                Expanded(
                  child: DashSelectField<String>(
                    key: const ValueKey('new-product-unit'),
                    label: t.f('factory.products.itemUnit', 'Unit'),
                    value: s.unit,
                    options: [
                      for (final u in factoryUnits)
                        DashOption(value: u, label: fmtUnit(u)),
                    ],
                    onChanged: (v) => cell.set(copy(unit: v)),
                  ),
                ),
                Expanded(
                  child: DashSelectField<String>(
                    key: const ValueKey('new-product-category'),
                    label: t.f('factory.products.itemCategory', 'Category'),
                    value: s.categoryId,
                    options: [
                      for (final c in cats)
                        DashOption(value: c.id, label: c.name),
                    ],
                    onChanged: (v) => cell.set(copy(cat: v)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        DashButton(
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
        ),
        DashButton(
          key: const ValueKey('new-product-go'),
          label: t.f('factory.products.new', 'New product'),
          loading: s.busy,
          onPressed: newProductValid(s)
              ? () => _go(context, ref, cell, s, catalog)
              : null,
        ),
      ],
    );
  }
}
