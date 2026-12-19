/// "Move a recipe to the factory": copies a menu item's size recipe into a
/// factory recipe (every line times the batch), and, only when asked, replaces
/// the size's menu recipe with 1 unit of the product. Never automatic: the
/// replace box is off by default. Over the existing menu and recipe APIs plus
/// `createProductionBom`.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        BomLineInput,
        CreateBomRequest,
        MenuItem,
        MenuItemFull,
        MenuItemRecipe,
        OrgIngredient,
        PutRecipeRequest,
        RecipeLineInput;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/mini_table.dart';

/// `GET /menu-items?org_id` (listMenuItems).
final factoryMenuItemsProvider = FutureProvider.autoDispose
    .family<List<MenuItem>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/menu-items'));
      return ref.watch(apiProvider).menu.listMenuItems(orgId: orgId);
    });

/// `GET /menu-items/{id}` (getMenuItem): sizes and recipes.
final factoryMenuItemProvider = FutureProvider.autoDispose
    .family<MenuItemFull, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/menu-items/$id'));
      return ref.watch(apiProvider).menu.getMenuItem(id: id);
    });

/// The recipe lines of one size, as the menu keeps them.
List<MenuItemRecipe> sizeRecipe(MenuItemFull item, String sizeLabel) => [
  for (final r in item.recipes)
    if (r.sizeLabel == sizeLabel && r.orgIngredientId != null) r,
];

/// A menu recipe as a factory recipe: each line times the batch, leaf-rounded
/// like every scaled quantity.
List<BomLineInput> bomFromRecipe(List<MenuItemRecipe> lines, double batch) => [
  for (final r in lines)
    BomLineInput(
      orgIngredientId: r.orgIngredientId!,
      quantity: scaleQty(r.quantityUsed, batch, 1),
      unit: r.ingredientUnit,
    ),
];

typedef MoveForm = ({
  String? itemId,
  String? sizeLabel,
  String? productId,
  String batch,
  bool replace,
  bool busy,
});

final moveFormProvider = NotifierProvider.autoDispose
    .family<FormCell<MoveForm>, MoveForm, String>(
      (org) => FormCell(
        () => (
          itemId: null,
          sizeLabel: null,
          productId: null,
          batch: '1',
          replace: false,
          busy: false,
        ),
      ),
    );

Future<bool?> showMoveDialog(
  BuildContext context, {
  required ReadyPlace place,
}) => showDashDialog<bool>(context, builder: (_) => MoveDialog(place: place));

class MoveDialog extends ConsumerWidget {
  const MoveDialog({required this.place, super.key});

  final ReadyPlace place;

  Future<void> _move(
    BuildContext context,
    WidgetRef ref,
    FormCell<MoveForm> cell,
    MoveForm s,
    MenuItemFull item,
    double batch,
    OrgIngredient product,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final keys = ref.read(factoryAttemptKeysProvider);
    final bus = ref.read(realtimeBusProvider);
    final size = item.sizes.firstWhere((z) => z.label == s.sizeLabel);
    final act = {'move': item.id, 'size': size.id, 'product': product.id};
    MoveForm busy(bool b) => (
      itemId: s.itemId,
      sizeLabel: s.sizeLabel,
      productId: s.productId,
      batch: s.batch,
      replace: s.replace,
      busy: b,
    );
    cell.set(busy(true));
    try {
      await api.production.createProductionBom(
        orgId: place.orgId,
        body: CreateBomRequest(
          outputItemId: product.id,
          outputQty: batch,
          lines: bomFromRecipe(sizeRecipe(item, size.label), batch),
          clientRef: keys.keyFor(act),
        ),
      );
      keys.settle(act);
      if (s.replace) {
        await api.menu.putSizeRecipe(
          sizeId: size.id,
          body: PutRecipeRequest(
            lines: [
              RecipeLineInput(
                ingredientId: product.id,
                quantity: 1,
                unit: product.unit,
              ),
            ],
          ),
        );
      }
      bus.invalidate(factoryPathFamilies);
      if (!context.mounted) return;
      DashToast.success(
        context,
        t.f('factory.move.done', 'The recipe is now a factory recipe.'),
      );
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      cell.set(busy(false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final s = ref.watch(moveFormProvider(place.orgId));
    final cell = ref.read(moveFormProvider(place.orgId).notifier);
    final items =
        ref.watch(factoryMenuItemsProvider(place.orgId)).value ?? const [];
    final item = s.itemId == null
        ? null
        : ref.watch(factoryMenuItemProvider(s.itemId!)).value;
    final products = [
      for (final i
          in ref.watch(factoryCatalogProvider(place.orgId)).value ??
              const <OrgIngredient>[])
        if (i.isActive && i.archivedAt == null) i,
    ];
    final product = products.firstWhereOrNull((p) => p.id == s.productId);
    final batch = parseQty(s.batch);
    final lines = item == null || s.sizeLabel == null
        ? const <MenuItemRecipe>[]
        : sizeRecipe(item, s.sizeLabel!);
    final valid =
        item != null &&
        product != null &&
        batch != null &&
        batch > 0 &&
        lines.isNotEmpty;
    MoveForm copy({
      String? item,
      String? size,
      String? product,
      String? batch,
      bool? replace,
      bool resetSize = false,
    }) => (
      itemId: item ?? s.itemId,
      sizeLabel: resetSize ? null : (size ?? s.sizeLabel),
      productId: product ?? s.productId,
      batch: batch ?? s.batch,
      replace: replace ?? s.replace,
      busy: s.busy,
    );
    return DashSurface(
      title: t.f('factory.move.title', 'Move this recipe to the factory'),
      description: t.f(
        'factory.move.body',
        "Copies a menu item's recipe into a factory recipe. The menu item then takes 1 {{unit}} of the product, so branches sell what the factory makes.",
        args: {'unit': fmtUnit(product?.unit ?? 'pcs')},
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashSelectField<String>(
            key: const ValueKey('move-item'),
            label: t.f('factory.move.menuItem', 'Menu item'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: s.itemId,
            options: [
              for (final i in items) DashOption(value: i.id, label: i.name),
            ],
            onChanged: (v) => cell.set(copy(item: v, resetSize: true)),
          ),
          if (item != null)
            DashSelectField<String>(
              key: const ValueKey('move-size'),
              label: t.f('factory.move.size', 'Size'),
              value: s.sizeLabel,
              options: [
                for (final z in item.sizes)
                  DashOption(value: z.label, label: z.label),
              ],
              onChanged: (v) => cell.set(copy(size: v)),
            ),
          DashSelectField<String>(
            key: const ValueKey('move-product'),
            label: t.f('factory.move.product', 'Factory product'),
            searchable: true,
            searchPlaceholder: t('common.search'),
            value: s.productId,
            options: [
              for (final p in products)
                DashOption(value: p.id, label: p.name, hint: fmtUnit(p.unit)),
            ],
            onChanged: (v) => cell.set(copy(product: v)),
          ),
          DashFormField<String>(
            label: t.f('factory.move.batch', 'One batch makes'),
            description: product == null ? null : fmtUnit(product.unit),
            builder: (context, _) => FactoryNumberInput(
              key: const ValueKey('move-batch'),
              value: s.batch,
              semanticLabel: t.f('factory.move.batch', 'One batch makes'),
              onChanged: (v) => cell.set(copy(batch: v)),
            ),
          ),
          if (lines.isNotEmpty && batch != null && batch > 0) ...[
            MiniTable(
              key: const ValueKey('move-preview'),
              columns: [
                MiniColumn(
                  t.f('factory.products.ingredient', 'Ingredient'),
                  flex: 2,
                ),
                MiniColumn(
                  t.f('factory.products.perBatch', 'Per batch'),
                  numeric: true,
                ),
              ],
              rows: [
                for (final r in lines)
                  [
                    Text(r.ingredientName),
                    FigureText(
                      qtyWithUnit(
                        f,
                        scaleQty(r.quantityUsed, batch, 1),
                        r.ingredientUnit,
                      ),
                    ),
                  ],
              ],
            ),
            Text(
              t.f(
                'factory.move.preview',
                'Each ingredient is multiplied by the batch.',
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
          ],
          DashCheckboxField(
            key: const ValueKey('move-replace'),
            value: s.replace,
            onChanged: (v) => cell.set(copy(replace: v)),
            label: t.f(
              'factory.move.replace',
              'Also change the menu recipe to 1 {{unit}} of the product',
              args: {'unit': fmtUnit(product?.unit ?? 'pcs')},
            ),
            description: t.f(
              'factory.move.replaceHint',
              'Branches then need the product in stock to sell it. Leave this off until the factory is sending it.',
            ),
          ),
        ],
      ),
      actions: [
        DashButton(
          label: t.f('factory.create.cancel', 'Cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('move-confirm'),
          label: t.f('factory.move.confirm', 'Move to the factory'),
          loading: s.busy,
          onPressed: valid
              ? () => _move(context, ref, cell, s, item, batch, product)
              : null,
        ),
      ],
    );
  }
}
