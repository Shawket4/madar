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
        OrgIngredient,
        PutRecipeRequest,
        RecipeLineInput,
        RecipeLineOut,
        SizeOut,
        StudioAggregate;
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

/// `GET /menu-items/{id}/studio` (getStudio): every size (a one-price item's
/// too) and where each recipe line came from.
final factoryMenuItemProvider = FutureProvider.autoDispose
    .family<StudioAggregate, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/menu-items/$id'));
      return ref.watch(apiProvider).menu.getStudio(id: id);
    });

/// The size's own lines (an old line without a source counts as own). What a
/// base or a packaging rule adds stays on the menu item, so copied too it
/// would leave the stock twice.
List<RecipeLineOut> sizeRecipe(SizeOut size) => [
  for (final r in size.recipe)
    if (r.source == null || r.source == 'own') r,
];

/// A line's amount for a batch.
double _perBatch(RecipeLineOut r, double batch) =>
    scaleQty(double.parse(r.usableQuantity), batch, 1);

/// A menu recipe as a factory recipe: each line's amount before yield loss
/// (the server adds the loss) times the batch, leaf-rounded like every scaled
/// quantity.
List<BomLineInput> bomFromRecipe(List<RecipeLineOut> lines, double batch) => [
  for (final r in lines)
    BomLineInput(
      orgIngredientId: r.ingredientId,
      quantity: _perBatch(r, batch),
      unit: r.unit,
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
}) => DashDialog.show<bool>(context, builder: (_) => MoveDialog(place: place));

class MoveDialog extends ConsumerWidget {
  const MoveDialog({required this.place, super.key});

  final ReadyPlace place;

  Future<void> _move(
    BuildContext context,
    WidgetRef ref,
    FormCell<MoveForm> cell,
    MoveForm s,
    String itemId,
    SizeOut size,
    double batch,
    OrgIngredient product,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final keys = cell.keys;
    final bus = ref.read(realtimeBusProvider);
    final act = {
      'move': itemId,
      'size': size.id,
      'product': product.id,
      'batch': batch,
    };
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
      // One save with both steps: tried again it is the same factory recipe,
      // though the menu recipe it was read from may be replaced by now.
      await keys.save(
        act,
        () => CreateBomRequest(
          outputItemId: product.id,
          outputQty: batch,
          lines: bomFromRecipe(sizeRecipe(size), batch),
          clientRef: keys.keyFor(act),
        ),
        (body) async {
          await api.production.createProductionBom(
            orgId: place.orgId,
            body: body,
          );
          if (!s.replace) return;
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
        },
      );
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
    final canReplace = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuItemsEdit)),
    );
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
    final sizes = [
      for (final z in item?.sizes ?? const <SizeOut>[])
        if (z.isActive) z,
    ];
    final size =
        sizes.firstWhereOrNull((z) => z.label == s.sizeLabel) ??
        (sizes.length == 1 ? sizes.single : null);
    final lines = size == null ? const <RecipeLineOut>[] : sizeRecipe(size);
    final valid =
        item != null &&
        size != null &&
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
    return DashDialog(
      title: t.f('factory.move.title', 'Move this recipe to the factory'),
      description: t.f(
        'factory.move.body',
        "Copies a menu item's recipe into a factory recipe. The menu item then takes 1 {{unit}} of the product, so branches sell what the factory makes.",
        args: {'unit': f.fmtUnit(product?.unit ?? 'pcs')},
      ),
      actions: DashDialogActions(
        label: t.f('factory.move.confirm', 'Move to the factory'),
        busy: s.busy,
        onSave: valid
            ? () => _move(context, ref, cell, s, item.id, size, batch, product)
            : null,
      ),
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
            value: size?.label,
            options: [
              for (final z in sizes)
                DashOption(
                  value: z.label,
                  label: z.label == 'one_size'
                      ? t.f('recipes.oneSize', 'One size')
                      : z.label,
                ),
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
              DashOption(value: p.id, label: p.name, hint: f.fmtUnit(p.unit)),
          ],
          onChanged: (v) => cell.set(copy(product: v)),
        ),
        DashFormField<String>(
          label: t.f('factory.move.batch', 'One batch makes'),
          description: product == null ? null : f.fmtUnit(product.unit),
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
              MiniColumn(t.f('factory.products.ingredient', 'Ingredient')),
              MiniColumn(
                t.f('factory.products.perBatch', 'Per batch'),
                numeric: true,
              ),
            ],
            rows: [
              for (final r in lines)
                [
                  Text(r.ingredientName),
                  FigureText(qtyWithUnit(f, _perBatch(r, batch), r.unit)),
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
        if (canReplace)
          DashCheckboxField(
            key: const ValueKey('move-replace'),
            value: s.replace,
            onChanged: (v) => cell.set(copy(replace: v)),
            label: t.f(
              'factory.move.replace',
              'Also change the menu recipe to 1 {{unit}} of the product',
              args: {'unit': f.fmtUnit(product?.unit ?? 'pcs')},
            ),
            description: t.f(
              'factory.move.replaceHint',
              'Branches then need the product in stock to sell it. Leave this off until the factory is sending it.',
            ),
          ),
      ],
    );
  }
}
