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
        CreateBomRequest,
        CreateBomVersionRequest,
        ProductionBom,
        UpdateBomRequest,
        UpdateProductionItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  final String qty;

  /// Piastres per base unit at the factory, null = unknown.
  final double? unitCost;

  EditLine withQty(String q) => EditLine(
    id: id,
    name: name,
    unit: unit,
    qty: q,
    unitCost: unitCost,
  );

  /// The line's cost for one batch, null when the cost or quantity is not
  /// known.
  int? get cost {
    final q = parseQty(qty);
    final c = unitCost;
    return q == null || c == null ? null : (q * c).round();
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
  int? get ingredients {
    var sum = 0;
    for (final l in lines) {
      final c = l.cost;
      if (c == null) return null;
      sum += c;
    }
    return sum;
  }

  int get extraPiastres => egpTextToPiastres(extra) ?? 0;

  int? get batchCost =>
      ingredients == null ? null : ingredients! + extraPiastres;

  /// Whether Save may be pressed: a batch size, valid lines, a valid extra
  /// and shelf life.
  bool get valid {
    final q = parseQty(outQty);
    if (q == null || q <= 0 || lines.isEmpty) return false;
    if (extra.trim().isNotEmpty && egpTextToPiastres(extra) == null) return false;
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
  String shelf,
});

/// The editor's state, started from the version shown.
class ProductEditor extends Notifier<ProductEdit> {
  ProductEditor(this.key);

  final EditorKey key;

  @override
  ProductEdit build() {
    final bomId = key.bomId;
    final bom = bomId == null
        ? null
        : ref
              .read(productionBomProvider((id: bomId, branchId: key.branchId)))
              .value;
    if (bom == null) {
      return ProductEdit(outQty: '1', extra: '', shelf: key.shelf, lines: const []);
    }
    return ProductEdit(
      outQty: '${bom.outputQty}',
      extra: bom.extraCostPerBatch == 0
          ? ''
          : piastresToEgpText(bom.extraCostPerBatch),
      shelf: key.shelf,
      lines: [
        for (final l in bom.lines)
          EditLine(
            id: l.orgIngredientId,
            name: l.name,
            unit: l.unit,
            qty: '${l.quantity}',
            unitCost: l.unitCost,
          ),
      ],
    );
  }

  void set(ProductEdit Function(ProductEdit s) change) =>
      state = change(state);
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
    final keys = ref.read(factoryAttemptKeysProvider);
    final bus = ref.read(realtimeBusProvider);
    final edit = ref.read(productEditorProvider(key).notifier);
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
      final shelfChanged = s.shelfDays != product.shelfLifeDays;
      if (shown == null) {
        await api.createProductionBom(
          orgId: place.orgId,
          body: CreateProductionBomBody.of(
            product.id,
            parseQty(s.outQty)!,
            s.extraPiastres,
            s.shelfDays,
            lines,
            keys.keyFor(act),
          ),
        );
      } else {
        if (shelfChanged) {
          await api.updateProductionItem(
            orgIngredientId: product.id,
            body: UpdateProductionItemRequest(
              shelfLifeDays: s.shelfDays,
              explicitNulls: s.shelfDays == null
                  ? const {'shelf_life_days'}
                  : const {},
            ),
          );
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
          .updateProductionBom(id: v.id, body: UpdateBomRequest(isActive: true));
      bus.invalidate(factoryPathFamilies);
    } on Object catch (e) {
      if (context.mounted) DashToast.error(context, errorMessage(e, t));
    }
  }

  Future<void> _stop(BuildContext context, WidgetRef ref) async {
    final t = ref.read(tProvider);
    final bus = ref.read(realtimeBusProvider);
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
    final key = (
      orgId: place.orgId,
      branchId: place.branchId,
      productId: product.id,
      bomId: shown?.id,
      shelf: product.shelfLifeDays?.toString() ?? '',
    );
    final s = ref.watch(productEditorProvider(key));
    final edit = ref.read(productEditorProvider(key).notifier);
    final catalog =
        ref.watch(factoryCatalogProvider(place.orgId)).value ?? const [];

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
          'unit': fmtUnit(product.unit),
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
                  description: fmtUnit(product.unit),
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
              MiniColumn(
                t.f('factory.products.ingredient', 'Ingredient'),
                flex: 2.4,
              ),
              MiniColumn(
                t.f('factory.products.perBatch', 'Per batch'),
                flex: 1.4,
                numeric: true,
              ),
              MiniColumn(
                t.f('factory.products.batchCost', 'Batch cost'),
                numeric: true,
              ),
              const MiniColumn('', flex: 0.4),
            ],
            rows: [
              for (final l in s.lines)
                [
                  twoLines(
                    context,
                    l.name,
                    l.unitCost == null
                        ? null
                        : '${f.fmtMoney(l.unitCost)} / ${fmtUnit(l.unit)} ${t.f('factory.products.atFactory', 'at the factory', args: {'unit': fmtUnit(l.unit)})}',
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
                  FigureText(f.fmtMoney(l.cost)),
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
                      hint: fmtUnit(i.unit),
                      keywords: i.categoryName,
                    ),
              ],
              onChanged: (id) {
                final i = catalog.firstWhere((x) => x.id == id);
                edit.set(
                  (x) => x.copyWith(
                    lines: [
                      ...x.lines,
                      EditLine(
                        id: i.id,
                        name: i.name,
                        unit: i.unit,
                        qty: '',
                        unitCost: i.costPerUnit,
                      ),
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
                value: f.fmtMoney(s.ingredients),
              ),
              DashSummaryLine(
                label: t.f('factory.products.extraCost', 'Extra cost'),
                value: f.fmtMoney(s.extraPiastres),
              ),
              DashSummaryLine(
                emphasis: true,
                label: t.f('factory.products.costOfBatch', 'Cost of one batch'),
                value: f.fmtMoney(s.batchCost),
              ),
            ],
          ),
          if (s.ingredients == null && s.lines.isNotEmpty)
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
                        label: t.f('factory.products.makeActive', 'Make active'),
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
            label: t.f('factory.products.stopProducing', 'Stop making this product'),
            variant: DashButtonVariant.outline,
            onPressed: () => _stop(context, ref),
          ),
        if (shown != null)
          DashButton(
            key: const ValueKey('recipe-sell'),
            label: t.f('factory.products.sell', 'Sell this product'),
            variant: DashButtonVariant.outline,
            onPressed: () => showSellDialog(
              context,
              orgId: place.orgId,
              product: product,
            ),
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

/// The first recipe's request (kept apart so a test can build it).
abstract final class CreateProductionBomBody {
  static CreateBomRequest of(
    String productId,
    double outputQty,
    int extra,
    int? shelfDays,
    List<BomLineInput> lines,
    String clientRef,
  ) => CreateBomRequest(
    outputItemId: productId,
    outputQty: outputQty,
    extraCostPerBatch: extra,
    shelfLifeDays: shelfDays,
    lines: lines,
    clientRef: clientRef,
    explicitNulls: shelfDays == null ? const {} : const {},
  );
}
