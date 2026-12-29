/// One product's recipe (`factory-recipe.html`): what one batch makes, the
/// extra cost, the shelf life and the ingredient lines at the factory's
/// costs, with the totals. A recipe version is immutable, so Save always
/// writes a new version (the first save writes version 1). The versions list
/// makes an older one active.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart'
    show
        BomLineInput,
        BranchStockRow,
        CreateBomRequest,
        CreateBomVersionRequest,
        OrgIngredient,
        ProductionBom,
        UpdateBomRequest,
        UpdateProductionItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../shared/factory_data.dart';
import '../shared/factory_lib.dart';
import '../shared/factory_widgets.dart';
import '../shared/mini_table.dart';
import 'sell_dialog.dart';

/// The product an editor is about (a listed product or a new one).
typedef ProductSeed = ({
  String id,
  String name,
  String unit,
  int? shelfLifeDays,
});

/// `GET /production/boms/{id}` (getProductionBom), costs at the factory.
final productionBomProvider = FutureProvider.autoDispose
    .family<ProductionBom, ({String id, String branchId})>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/boms/${k.id}'));
      return ref
          .watch(apiProvider)
          .production
          .getProductionBom(id: k.id, branchId: k.branchId);
    });

/// The version on screen (null = the active one).
final selectedBomProvider = NotifierProvider.autoDispose
    .family<FormCell<String?>, String?, String>(
      (id) => FormCell<String?>(() => null),
    );

/// One typed recipe line.
class EditLine {
  const EditLine({
    required this.id,
    required this.name,
    required this.unit,
    required this.qty,
    this.unitCost,
  });

  final String id;
  final String name;
  final String unit;

  /// The amount as typed, before yield loss: the server keeps a line sent back
  /// unchanged.
  final String qty;

  /// Piastres per base unit at the factory, null = unknown.
  final double? unitCost;

  EditLine withQty(String q) =>
      EditLine(id: id, name: name, unit: unit, qty: q, unitCost: unitCost);

  EditLine withCost(double? c) =>
      EditLine(id: id, name: name, unit: unit, qty: qty, unitCost: c);

  /// The line's cost for one batch, null when the cost or quantity is not
  /// known. Costed as stored: what [item]'s yield loss makes a batch take.
  int? costOf(OrgIngredient? item) {
    final q = parseQty(qty);
    final c = unitCost;
    if (q == null || c == null) return null;
    final stored = item == null
        ? null
        : rules.recipeBaseQty(
            qty: q,
            unit: unit,
            baseUnit: item.unit,
            density: item.densityGPerMl,
            yieldPct: item.yieldPct,
          );
    return ((stored ?? q) * c).round();
  }
}

/// The editor's inputs.
class ProductEdit {
  const ProductEdit({
    required this.outQty,
    required this.extra,
    required this.shelf,
    required this.lines,
    this.busy = false,
  });

  final String outQty;

  /// EGP, as typed.
  final String extra;
  final String shelf;
  final List<EditLine> lines;
  final bool busy;

  ProductEdit copyWith({
    String? outQty,
    String? extra,
    String? shelf,
    List<EditLine>? lines,
    bool? busy,
  }) => ProductEdit(
    outQty: outQty ?? this.outQty,
    extra: extra ?? this.extra,
    shelf: shelf ?? this.shelf,
    lines: lines ?? this.lines,
    busy: busy ?? this.busy,
  );

  /// Σ the lines' cost, null when any is unknown.
  int? ingredients(Map<String, OrgIngredient> catalog) {
    var sum = 0;
    for (final l in lines) {
      final c = l.costOf(catalog[l.id]);
      if (c == null) return null;
      sum += c;
    }
    return sum;
  }

  int get extraPiastres => egpTextToPiastres(extra) ?? 0;

  int? batchCost(Map<String, OrgIngredient> catalog) {
    final i = ingredients(catalog);
    return i == null ? null : i + extraPiastres;
  }

  /// Whether Save may be pressed: a batch size, valid lines, a valid extra
  /// and shelf life.
  bool get valid {
    final q = parseQty(outQty);
    if (q == null || q <= 0 || lines.isEmpty) return false;
    if (extra.trim().isNotEmpty && egpTextToPiastres(extra) == null) {
      return false;
    }
    if (shelf.trim().isNotEmpty) {
      final s = parseQty(shelf);
      if (s == null || s < 1 || s > 3650) return false;
    }
    return lines.every((l) => (parseQty(l.qty) ?? 0) > 0);
  }

  int? get shelfDays {
    final s = parseQty(shelf);
    return s?.round();
  }
}

/// What an editor opening is about.
typedef EditorKey = ({
  String orgId,
  String branchId,
  String productId,
  String? bomId,

  /// As the panel was opened, for a product without a recipe.
  int? shelf,
});

/// The editor's state, started from the version shown.
class ProductEditor extends Notifier<ProductEdit> {
  ProductEditor(this.key);

  final EditorKey key;

  /// The saves of this opening (see [FormCell.keys]).
  final AttemptKeys keys = AttemptKeys();

  /// The shelf life last read or saved.
  int? savedShelf;

  @override
  ProductEdit build() {
    final bomId = key.bomId;
    final bom = bomId == null
        ? null
        : ref
              .read(productionBomProvider((id: bomId, branchId: key.branchId)))
              .value;
    // The product's own, the same on every version: from the list, which is
    // read again after a save (a version opened before may not be yet).
    final versions = ref
        .read(
          productionBomsProvider((
            orgId: key.orgId,
            branchId: key.branchId,
            outputItemId: key.productId,
            includeInactive: true,
          )),
        )
        .value;
    savedShelf = versions == null || versions.isEmpty
        ? key.shelf
        : versions.first.shelfLifeDays;
    final shelf = '${savedShelf ?? ''}';
    if (bom == null) {
      return ProductEdit(outQty: '1', extra: '', shelf: shelf, lines: const []);
    }
    return ProductEdit(
      outQty: '${bom.outputQty}',
      extra: bom.extraCostPerBatch == 0
          ? ''
          : piastresToEgpText(bom.extraCostPerBatch),
      shelf: shelf,
      lines: [
        for (final l in bom.lines)
          EditLine(
            id: l.orgIngredientId,
            name: l.name,
            unit: l.unit,
            qty: '${l.usableQuantity}',
            unitCost: l.unitCost,
          ),
      ],
    );
  }

  void set(ProductEdit Function(ProductEdit s) change) => state = change(state);
}

final productEditorProvider = NotifierProvider.autoDispose
    .family<ProductEditor, ProductEdit, EditorKey>(ProductEditor.new);

Future<void> showProductEditor(
  BuildContext context, {
  required ProductSeed product,
  required ReadyPlace place,
}) => showDashSidePanel<void>(
  context,
  builder: (_) => ProductEditorDrawer(product: product, place: place),
);

class ProductEditorDrawer extends ConsumerWidget {
  const ProductEditorDrawer({
    required this.product,
    required this.place,
    super.key,
  });

  final ProductSeed product;
  final ReadyPlace place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final boms = ref.watch(
      productionBomsProvider((
        orgId: place.orgId,
        branchId: place.branchId,
        outputItemId: product.id,
        includeInactive: true,
      )),
    );
    final picked = ref.watch(selectedBomProvider(product.id));
    final versions = [...?boms.value]
      ..sort((a, b) => b.version.compareTo(a.version));
    final active = versions.firstWhereOrNull((b) => b.isActive);
    final shownId = picked ?? active?.id ?? versions.firstOrNull?.id;
    final shown = shownId == null
        ? null
        : ref.watch(
            productionBomProvider((id: shownId, branchId: place.branchId)),
          );
    if (boms.value == null || (shownId != null && shown?.value == null)) {
      return DashSurface(
        title: product.name,
        body: boms.failedFirst || (shown?.failedFirst ?? false)
            ? DashErrorState(
                message: errorMessage(boms.error ?? shown?.error, t),
                onRetry: () {
                  ref.invalidate(productionBomsProvider);
                  if (shownId != null) {
                    ref.invalidate(productionBomProvider);
                  }
                },
              )
            : const DashSkeleton(width: Space.xxl * 6),
      );
    }
    return _EditorBody(
      key: ValueKey('editor-$shownId'),
      product: product,
      place: place,
      shown: shown?.value,
      versions: versions,
    );
  }
}

class _EditorBody extends ConsumerWidget {
  const _EditorBody({
    required this.product,
    required this.place,
    required this.shown,
    required this.versions,
    super.key,
  });

  final ProductSeed product;
  final ReadyPlace place;
  final ProductionBom? shown;
  final List<ProductionBom> versions;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    EditorKey key,
    ProductEdit s,
  ) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).production;
    final bus = ref.read(realtimeBusProvider);
    final edit = ref.read(productEditorProvider(key).notifier);
    final keys = edit.keys;
    final lines = [
      for (final l in s.lines)
        BomLineInput(
          orgIngredientId: l.id,
          quantity: parseQty(l.qty)!,
          unit: l.unit,
        ),
    ];
    final act = {
      'product': product.id,
      'out': s.outQty,
      'extra': s.extra,
      'lines': [for (final l in s.lines) '${l.id}:${l.qty}'],
      'from': shown?.id,
    };
    edit.set((x) => x.copyWith(busy: true));
    try {
      if (shown == null) {
        await api.createProductionBom(
          orgId: place.orgId,
          body: CreateBomRequest(
            outputItemId: product.id,
            outputQty: parseQty(s.outQty)!,
            extraCostPerBatch: s.extraPiastres,
            shelfLifeDays: s.shelfDays,
            lines: lines,
            clientRef: keys.keyFor(act),
          ),
        );
      } else {
        if (s.shelfDays != edit.savedShelf) {
          await api.updateProductionItem(
            orgIngredientId: product.id,
            body: UpdateProductionItemRequest(
              shelfLifeDays: s.shelfDays,
              explicitNulls: s.shelfDays == null
                  ? const {'shelf_life_days'}
                  : const {},
            ),
          );
          edit.savedShelf = s.shelfDays;
        }
        await api.createProductionBomVersion(
          id: shown!.id,
          body: CreateBomVersionRequest(
            outputQty: parseQty(s.outQty)!,
            extraCostPerBatch: s.extraPiastres,
            lines: lines,
            clientRef: keys.keyFor(act),
          ),
        );
      }
      keys.settle(act);
      bus.invalidate(factoryPathFamilies);
      ref.read(selectedBomProvider(product.id).notifier).set(null);
      if (context.mounted) {
        DashToast.success(
          context,
          t.f('factory.products.saved', 'Recipe saved'),
        );
      }
    } on Object catch (e) {
      edit.set((x) => x.copyWith(busy: false));
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _makeActive(
    BuildContext context,
    WidgetRef ref,
    ProductionBom v,
  ) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    try {
      await ref
          .read(apiProvider)
          .production
          .updateProductionBom(
            id: v.id,
            body: UpdateBomRequest(isActive: true),
          );
      bus.invalidate(factoryPathFamilies);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _stop(BuildContext context, WidgetRef ref) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
    final ok = await dashConfirm(
      context,
      title: t.f(
        'factory.products.stopTitle',
        'Stop making {{name}}?',
        args: {'name': product.name},
      ),
      text: t.f(
        'factory.products.stopBody',
        'It leaves the plan and new orders. Its recipe, past orders and stock stay.',
      ),
      verb: t.f('factory.products.stopProducing', 'Stop making this product'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await ref
          .read(apiProvider)
          .production
          .updateProductionItem(
            orgIngredientId: product.id,
            body: UpdateProductionItemRequest(isProducible: false),
          );
      bus.invalidate(factoryPathFamilies);
      if (context.mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.productionBomsEdit)),
    );
    // Selling it makes a menu item, then writes its size and recipe.
    final canSell = ref.watch(
      authzProvider.select(
        (a) =>
            a.canEverywhere(Cap.menuItemsCreate) &&
            a.canEverywhere(Cap.menuItemsEdit),
      ),
    );
    final key = (
      orgId: place.orgId,
      branchId: place.branchId,
      productId: product.id,
      bomId: shown?.id,
      shelf: product.shelfLifeDays,
    );
    final typed = ref.watch(productEditorProvider(key));
    final edit = ref.read(productEditorProvider(key).notifier);
    final catalog =
        ref.watch(factoryCatalogProvider(place.orgId)).value ?? const [];
    final byId = {for (final i in catalog) i.id: i};
    // What the factory pays, as the server costs a recipe; the standard cost
    // only where the factory has none.
    final atFactory = {
      for (final r
          in ref.watch(factoryStockProvider(place.branchId)).value ??
              const <BranchStockRow>[])
        r.orgIngredientId: r.costPerUnit,
    };
    final s = typed.copyWith(
      lines: [
        for (final l in typed.lines)
          l.withCost(atFactory[l.id] ?? l.unitCost ?? byId[l.id]?.costPerUnit),
      ],
    );

    return DashSurface(
      title: product.name,
      titleTrailing: shown == null
          ? null
          : DashBadge(
              shown!.isActive
                  ? t.f(
                      'factory.products.versionActive',
                      'Version {{version}} · active',
                      args: {'version': shown!.version},
                    )
                  : t.f(
                      'factory.products.versionInactive',
                      'Version {{version}}',
                      args: {'version': shown!.version},
                    ),
              tone: shown!.isActive ? DashTone.success : DashTone.neutral,
            ),
      description: t.f(
        'factory.products.perBatchHint',
        '{{kind}} · {{unit}} · recipe per batch',
        args: {
          'kind': t.f('factory.kind.finished', 'Finished product'),
          'unit': f.fmtUnit(product.unit),
        },
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(
                child: DashFormField<String>(
                  label: t.f('factory.products.batchMakes', 'One batch makes'),
                  description: f.fmtUnit(product.unit),
                  builder: (context, invalid) => FactoryNumberInput(
                    key: const ValueKey('recipe-out'),
                    value: s.outQty,
                    enabled: canEdit,
                    semanticLabel: t.f(
                      'factory.products.batchMakes',
                      'One batch makes',
                    ),
                    onChanged: (v) => edit.set((x) => x.copyWith(outQty: v)),
                  ),
                ),
              ),
              Expanded(
                child: DashFormField<String>(
                  label: t.f(
                    'factory.products.extraCostLong',
                    'Extra cost per batch (gas and labour)',
                  ),
                  builder: (context, _) => FactoryNumberInput(
                    key: const ValueKey('recipe-extra'),
                    value: s.extra,
                    enabled: canEdit,
                    semanticLabel: t.f(
                      'factory.products.extraCost',
                      'Extra cost',
                    ),
                    onChanged: (v) => edit.set((x) => x.copyWith(extra: v)),
                  ),
                ),
              ),
              Expanded(
                child: DashFormField<String>(
                  label: t.f('factory.products.shelfLife', 'Shelf life'),
                  description: t.f('units.days', 'days'),
                  builder: (context, _) => FactoryNumberInput(
                    key: const ValueKey('recipe-shelf'),
                    value: s.shelf,
                    enabled: canEdit,
                    placeholder: t.f('factory.products.noShelfLife', 'None'),
                    semanticLabel: t.f(
                      'factory.products.shelfLife',
                      'Shelf life',
                    ),
                    onChanged: (v) => edit.set((x) => x.copyWith(shelf: v)),
                  ),
                ),
              ),
            ],
          ),
          MiniTable(
            key: const ValueKey('recipe-lines'),
            columns: [
              MiniColumn(t.f('factory.products.ingredient', 'Ingredient')),
              MiniColumn(
                t.f('factory.products.perBatch', 'Per batch'),
                numeric: true,
              ),
              MiniColumn(
                t.f('factory.products.batchCost', 'Batch cost'),
                numeric: true,
              ),
              const MiniColumn(''),
            ],
            rows: [
              for (final l in s.lines)
                [
                  twoLines(
                    context,
                    l.name,
                    l.unitCost == null
                        ? null
                        : '${f.fmtMoney(l.unitCost)} / ${t.f('factory.products.atFactory', '{{unit}} at the factory', args: {'unit': f.fmtUnit(l.unit)})}',
                  ),
                  SizedBox(
                    width: Space.xxl * 2 + Space.lg,
                    child: FactoryNumberInput(
                      key: ValueKey('recipe-qty-${l.id}'),
                      value: l.qty,
                      enabled: canEdit,
                      semanticLabel: l.name,
                      onChanged: (v) => edit.set(
                        (x) => x.copyWith(
                          lines: [
                            for (final y in x.lines)
                              y.id == l.id ? y.withQty(v) : y,
                          ],
                        ),
                      ),
                    ),
                  ),
                  FigureText(f.fmtMoney(l.costOf(byId[l.id]))),
                  if (canEdit)
                    DashIconButton(
                      key: ValueKey('recipe-remove-${l.id}'),
                      icon: 'x',
                      semanticLabel: t('common.remove', defaultValue: 'Remove'),
                      onPressed: () => edit.set(
                        (x) => x.copyWith(
                          lines: [
                            for (final y in x.lines)
                              if (y.id != l.id) y,
                          ],
                        ),
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                ],
            ],
          ),
          if (canEdit)
            DashSelectField<String>(
              key: const ValueKey('recipe-add'),
              placeholder: t.f('factory.products.addLine', 'Add an ingredient'),
              searchable: true,
              searchPlaceholder: t('common.search'),
              value: null,
              options: [
                for (final i in catalog)
                  if (i.isActive &&
                      i.archivedAt == null &&
                      i.id != product.id &&
                      !s.lines.any((l) => l.id == i.id))
                    DashOption(
                      value: i.id,
                      label: i.name,
                      hint: f.fmtUnit(i.unit),
                      keywords: i.categoryName,
                    ),
              ],
              onChanged: (id) {
                final i = catalog.firstWhere((x) => x.id == id);
                edit.set(
                  (x) => x.copyWith(
                    lines: [
                      ...x.lines,
                      EditLine(id: i.id, name: i.name, unit: i.unit, qty: ''),
                    ],
                  ),
                );
              },
            ),
          Column(
            key: const ValueKey('recipe-totals'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DashSummaryLine(
                label: t.f('factory.products.ingredients', 'Ingredients'),
                value: f.fmtMoney(s.ingredients(byId)),
              ),
              DashSummaryLine(
                label: t.f('factory.products.extraCost', 'Extra cost'),
                value: f.fmtMoney(s.extraPiastres),
              ),
              DashSummaryLine(
                emphasis: true,
                label: t.f('factory.products.costOfBatch', 'Cost of one batch'),
                value: f.fmtMoney(s.batchCost(byId)),
              ),
            ],
          ),
          if (s.ingredients(byId) == null && s.lines.isNotEmpty)
            Text(
              t.f(
                'factory.products.costUnknown',
                'Some ingredients have no cost yet.',
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
          if (versions.isNotEmpty) ...[
            DashSectionHeader(
              title: t.f('factory.products.versions', 'Versions'),
            ),
            for (final v in versions)
              DashListRow(
                key: ValueKey('version-${v.version}'),
                title: v.isActive
                    ? t.f(
                        'factory.products.versionActive',
                        'Version {{version}} · active',
                        args: {'version': v.version},
                      )
                    : t.f(
                        'factory.products.versionInactive',
                        'Version {{version}}',
                        args: {'version': v.version},
                      ),
                meta: f.fmtDate(v.created.at),
                selected: v.id == shown?.id,
                onTap: () => ref
                    .read(selectedBomProvider(product.id).notifier)
                    .set(v.id),
                trailing: !v.isActive && canEdit
                    ? DashButton(
                        key: ValueKey('make-active-${v.version}'),
                        label: t.f(
                          'factory.products.makeActive',
                          'Make active',
                        ),
                        variant: DashButtonVariant.link,
                        size: DashButtonSize.compact,
                        onPressed: () => _makeActive(context, ref, v),
                      )
                    : null,
              ),
            Text(
              t.f(
                'factory.products.versionNote',
                'Open orders keep the version they were made with.',
              ),
              style: DashType.small.copyWith(color: c.textMuted),
            ),
          ],
        ],
      ),
      actions: [
        if (canEdit && shown != null)
          DashButton(
            key: const ValueKey('recipe-stop'),
            label: t.f(
              'factory.products.stopProducing',
              'Stop making this product',
            ),
            variant: DashButtonVariant.outline,
            onPressed: () => _stop(context, ref),
          ),
        if (canSell && shown != null)
          DashButton(
            key: const ValueKey('recipe-sell'),
            label: t.f('factory.products.sell', 'Sell this product'),
            variant: DashButtonVariant.outline,
            onPressed: () =>
                showSellDialog(context, orgId: place.orgId, product: product),
          ),
        if (canEdit)
          DashButton(
            key: const ValueKey('recipe-save'),
            label: shown == null
                ? t.f('factory.products.saveFirst', 'Save recipe')
                : t.f('factory.products.saveVersion', 'Save as new version'),
            loading: s.busy,
            onPressed: s.valid ? () => _save(context, ref, key, s) : null,
          ),
      ],
    );
  }
}
