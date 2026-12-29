/// "Sell this product": a menu item whose one size takes `quantity` of the
/// product from the branch's stock per sale (1 for a whole piece, 0.125 for a
/// slice of eight). Over the existing menu and recipe APIs: the item, its one
/// size, then the size's recipe.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Category,
        CreateMenuItemRequest,
        PutRecipeRequest,
        PutSizesRequest,
        RecipeLineInput,
        SizeInput,
        UpdateMenuItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import 'product_editor.dart' show ProductSeed;

/// `GET /categories?org_id` (listCategories): the menu's categories.
final factoryMenuCategoriesProvider = FutureProvider.autoDispose
    .family<List<Category>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/categories'));
      return ref.watch(apiProvider).menu.listCategories(orgId: orgId);
    });

/// The menu item an earlier press made, as the server has it.
typedef SellMade = ({String id, String name, String? categoryId, int price});

/// The dialog's inputs.
typedef SellForm = ({
  String name,
  String? categoryId,
  String price,
  String perSale,
  bool busy,

  /// Made, and not finished: the next press goes on with it.
  SellMade? made,
});

final sellFormProvider = NotifierProvider.autoDispose
    .family<FormCell<SellForm>, SellForm, ProductSeed>(
      (p) => FormCell(
        () => (
          name: p.name,
          categoryId: null,
          price: '',
          perSale: '1',
          busy: false,
          made: null,
        ),
      ),
    );

/// The sale's price in piastres from what was typed, null when not a price.
int? sellPrice(String text) => egpTextToPiastres(text);

Future<bool?> showSellDialog(
  BuildContext context, {
  required String orgId,
  required ProductSeed product,
}) => DashDialog.show<bool>(
  context,
  builder: (_) => SellDialog(orgId: orgId, product: product),
);

class SellDialog extends ConsumerWidget {
  const SellDialog({required this.orgId, required this.product, super.key});

  final String orgId;
  final ProductSeed product;

  Future<void> _create(
    BuildContext context,
    WidgetRef ref,
    FormCell<SellForm> cell,
    SellForm s,
    int price,
    double perSale,
  ) async {
    final t = ref.read(tProvider);
    final menu = ref.read(apiProvider).menu;
    final keys = cell.keys;
    // One item for the opening, whatever is changed between two presses.
    final act = {'sell': product.id};
    final name = s.name.trim();
    cell.update(
      (x) => (
        name: x.name,
        categoryId: x.categoryId,
        price: x.price,
        perSale: x.perSale,
        busy: true,
        made: x.made,
      ),
    );
    void keep(SellMade made) {
      if (!context.mounted) return;
      cell.update(
        (x) => (
          name: x.name,
          categoryId: x.categoryId,
          price: x.price,
          perSale: x.perSale,
          busy: x.busy,
          made: made,
        ),
      );
    }

    try {
      var made = s.made;
      if (made == null) {
        final item = await keys.save(
          act,
          () => CreateMenuItemRequest(
            orgId: orgId,
            name: name,
            categoryId: s.categoryId!,
            basePrice: price,
            clientRef: keys.keyFor(act),
          ),
          (body) => menu.createMenuItem(body: body),
        );
        made = (
          id: item.id,
          name: item.name,
          categoryId: item.categoryId,
          price: item.basePrice,
        );
        keep(made);
      }
      final wanted = (
        id: made.id,
        name: name,
        categoryId: s.categoryId,
        price: price,
      );
      if (made != wanted) {
        await menu.updateMenuItem(
          id: made.id,
          body: UpdateMenuItemRequest(
            name: name,
            categoryId: s.categoryId,
            basePrice: price,
          ),
        );
        keep(wanted);
      }
      final studio = await menu.putSizes(
        id: made.id,
        body: PutSizesRequest(
          sizes: [
            // One price: the label nobody is shown.
            SizeInput(label: 'one_size', price: price, sort: 0, isActive: true),
          ],
        ),
      );
      for (final size in studio.sizes) {
        await menu.putSizeRecipe(
          sizeId: size.id,
          body: PutRecipeRequest(
            lines: [
              RecipeLineInput(
                ingredientId: product.id,
                quantity: perSale,
                unit: product.unit,
              ),
            ],
          ),
        );
      }
      if (!context.mounted) return;
      DashToast.success(
        context,
        t.f(
          'factory.sell.done',
          '{{name}} is on the menu.',
          args: {'name': name},
        ),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      cell.update(
        (x) => (
          name: x.name,
          categoryId: x.categoryId,
          price: x.price,
          perSale: x.perSale,
          busy: false,
          made: x.made,
        ),
      );
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final s = ref.watch(sellFormProvider(product));
    final cell = ref.read(sellFormProvider(product).notifier);
    final cats =
        ref.watch(factoryMenuCategoriesProvider(orgId)).value ?? const [];
    final price = sellPrice(s.price);
    final perSale = parseQty(s.perSale);
    final valid =
        s.name.trim().isNotEmpty &&
        s.categoryId != null &&
        price != null &&
        perSale != null &&
        perSale > 0;
    SellForm with_({String? name, String? cat, String? price, String? per}) => (
      name: name ?? s.name,
      categoryId: cat ?? s.categoryId,
      price: price ?? s.price,
      perSale: per ?? s.perSale,
      busy: s.busy,
      made: s.made,
    );
    return DashDialog(
      title: t.f('factory.sell.title', 'Sell this product'),
      description: t.f(
        'factory.sell.body',
        "Creates a menu item whose sale takes the product from the branch's stock. The till sells it like any other item.",
      ),
      actions: DashDialogActions(
        label: t.f('factory.sell.create', 'Create menu item'),
        busy: s.busy,
        onSave: valid
            ? () => _create(context, ref, cell, s, price, perSale)
            : null,
      ),
      children: [
        DashFormField<String>(
          label: t.f('factory.sell.name', 'Menu item name'),
          builder: (context, _) => DashTextInput(
            key: const ValueKey('sell-name'),
            value: s.name,
            semanticLabel: t.f('factory.sell.name', 'Menu item name'),
            onChanged: (v) => cell.set(with_(name: v)),
          ),
        ),
        DashSelectField<String>(
          key: const ValueKey('sell-category'),
          label: t.f('factory.sell.category', 'Menu category'),
          value: s.categoryId,
          options: [
            for (final c in cats)
              if (c.isActive) DashOption(value: c.id, label: c.name),
          ],
          onChanged: (v) => cell.set(with_(cat: v)),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.md,
          children: [
            Expanded(
              child: DashFormField<String>(
                label: t.f('factory.sell.price', 'Price'),
                builder: (context, _) => FactoryNumberInput(
                  key: const ValueKey('sell-price'),
                  value: s.price,
                  semanticLabel: t.f('factory.sell.price', 'Price'),
                  onChanged: (v) => cell.set(with_(price: v)),
                ),
              ),
            ),
            Expanded(
              child: DashFormField<String>(
                label: t.f('factory.sell.perSale', 'Takes per sale'),
                description: t.f(
                  'factory.sell.perSaleHint',
                  '1 for a whole {{unit}}, 0.125 for a slice of eight.',
                  args: {'unit': f.fmtUnit(product.unit)},
                ),
                builder: (context, _) => FactoryNumberInput(
                  key: const ValueKey('sell-per-sale'),
                  value: s.perSale,
                  semanticLabel: t.f('factory.sell.perSale', 'Takes per sale'),
                  onChanged: (v) => cell.set(with_(per: v)),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
