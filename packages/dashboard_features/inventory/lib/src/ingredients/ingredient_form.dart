/// The ONE ingredient form (web `ingredient-form.tsx`). The New ingredient
/// dialog and the ingredient's own page put the same fields around the same
/// save. On hand is never typed here: it comes from a count or a delivery.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        CreateCatalogItemRequest,
        CreateIngredientCategoryRequest,
        IngredientCategory,
        OrgIngredient,
        SetParRequest,
        Supplier,
        UpdateCatalogItemRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

import '../purchasing/purchasing_data.dart' show poPayablesProvider;
import '../purchasing/supplier_form.dart' show FieldPair;
import '../shared/archive.dart';
import '../shared/inventory_data.dart';
import '../shared/inventory_labels.dart';
import '../shared/inventory_lib.dart';
import 'ingredients_data.dart';

/// The "New category…" choice of the category select.
const String newCategoryValue = '__new__';

/// One place's reorder point and "order up to", as typed.
typedef LevelText = ({String min, String max});

const LevelText noLevel = (min: '', max: '');

/// What is typed. '' = empty.
@immutable
class IngredientValues {
  const IngredientValues({
    this.name = '',
    this.categoryId = '',
    this.newCategory = '',
    this.unit = 'g',
    this.cost = '',
    this.supplierId = '',
    this.packUnit = '',
    this.packSize = '',
    this.yieldPct = '',
    this.density = '',
    this.levels = const {},
  });

  factory IngredientValues.of(OrgIngredient it) => IngredientValues(
    name: it.name,
    categoryId: it.categoryId,
    unit: it.unit,
    cost: costFieldText(it.costPerUnit),
    supplierId: it.supplierId ?? '',
    packUnit: it.packUnit ?? '',
    packSize: numberFieldText(it.packSize),
    yieldPct: numberFieldText(it.yieldPct),
    density: numberFieldText(it.densityGPerMl),
  );

  final String name;
  final String categoryId;

  /// Named here when [categoryId] is [newCategoryValue].
  final String newCategory;
  final String unit;
  final String cost;
  final String supplierId;
  final String packUnit;
  final String packSize;
  final String yieldPct;
  final String density;

  /// By branch id. A place left out was not touched.
  final Map<String, LevelText> levels;

  IngredientValues copyWith({
    String? name,
    String? categoryId,
    String? newCategory,
    String? unit,
    String? cost,
    String? supplierId,
    String? packUnit,
    String? packSize,
    String? yieldPct,
    String? density,
    Map<String, LevelText>? levels,
  }) => IngredientValues(
    name: name ?? this.name,
    categoryId: categoryId ?? this.categoryId,
    newCategory: newCategory ?? this.newCategory,
    unit: unit ?? this.unit,
    cost: cost ?? this.cost,
    supplierId: supplierId ?? this.supplierId,
    packUnit: packUnit ?? this.packUnit,
    packSize: packSize ?? this.packSize,
    yieldPct: yieldPct ?? this.yieldPct,
    density: density ?? this.density,
    levels: levels ?? this.levels,
  );

  bool get ready =>
      name.trim().isNotEmpty &&
      (categoryId != newCategoryValue || newCategory.trim().isNotEmpty);

  /// The fields but for the levels, which are compared with what is stored.
  bool sameFields(IngredientValues o) =>
      name == o.name &&
      categoryId == o.categoryId &&
      newCategory == o.newCategory &&
      unit == o.unit &&
      cost == o.cost &&
      supplierId == o.supplierId &&
      packUnit == o.packUnit &&
      packSize == o.packSize &&
      yieldPct == o.yieldPct &&
      density == o.density;

  /// The places whose levels differ from [stored].
  Map<String, LevelText> changedLevels(Map<String, LevelText> stored) => {
    for (final MapEntry(key: id, value: l) in levels.entries)
      if (!_sameLevel(l, stored[id] ?? noLevel)) id: l,
  };
}

/// [levels] typed in [from], in [to]: the server converts the stored ones when
/// the unit is saved, so the page does the same with what it shows.
Map<String, LevelText> levelsIn(
  Map<String, LevelText> levels,
  String from,
  String to,
) {
  if (from == to) return levels;
  String inTo(String v) {
    final n = parseNumberInput(v);
    final out = n == null
        ? null
        : rules.unitConvert(qty: n, fromUnit: from, toUnit: to);
    return out == null ? v : numberFieldText(out);
  }

  return {
    for (final MapEntry(key: id, value: l) in levels.entries)
      id: (min: inTo(l.min), max: inTo(l.max)),
  };
}

bool _sameLevel(LevelText a, LevelText b) =>
    a.min.trim() == b.min.trim() && a.max.trim() == b.max.trim();

/// Reorder levels as stored, in each of [branches].
({Map<String, LevelText> levels, bool loading, Object? error}) watchLevels(
  WidgetRef ref,
  String ingredientId,
  List<Branch> branches,
) {
  final levels = <String, LevelText>{};
  var loading = false;
  Object? error;
  for (final b in branches) {
    final a = ref.watch(branchStockProvider(b.id));
    loading = loading || a.awaitingFirst;
    if (a.failedFirst) error ??= a.error;
    final row = a.value
        ?.where((s) => s.orgIngredientId == ingredientId)
        .firstOrNull;
    levels[b.id] = (
      min: numberFieldText(row?.parMin),
      max: numberFieldText(row?.parMax),
    );
  }
  return (levels: levels, loading: loading, error: error);
}

/// The fields the server can empty, by their wire names, and their words.
const Map<String, String> _clearable = {
  'cost_per_unit': 'inventory.catalog.standardCost',
  'supplier_id': 'inventory.catalog.supplier',
  'pack_unit': 'inventory.catalog.packUnit',
  'pack_size': 'inventory.catalog.packSize',
  'yield_pct': 'inventory.catalog.yieldPct',
  'density_g_per_ml': 'inventory.catalog.density',
};

Object? _stored(OrgIngredient it, String field) => switch (field) {
  'cost_per_unit' => it.costPerUnit,
  'supplier_id' => it.supplierId,
  'pack_unit' => it.packUnit,
  'pack_size' => it.packSize,
  'yield_pct' => it.yieldPct,
  _ => it.densityGPerMl,
};

/// Saves an ingredient: creates or updates it, then each reorder level that
/// changed. One per form, kept across tries: a create whose answer never came
/// is that ingredient, never a second one, and what an earlier try already
/// made is not made again.
class IngredientSaver {
  IngredientSaver(this.orgId);

  final String orgId;
  final _keys = AttemptKeys();
  ({String id, String name})? _category;
  OrgIngredient? _created;

  /// The saved ingredient; throws [IngredientRefusal] in words.
  Future<OrgIngredient> save(
    WidgetRef ref,
    BuildContext context,
    IngredientValues v, {
    OrgIngredient? item,
    Map<String, LevelText> stored = const {},
  }) async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).inventory;
    // Captured now: the lists refresh even if the form closes mid-save.
    final bus = ref.read(realtimeBusProvider);
    if (!isCostText(v.cost)) {
      throw IngredientRefusal(t('inventory.catalog.invalidCost'));
    }
    // To the fraction of a piastre the server keeps, never whole piastres.
    final cost = costInputToPiastres(v.cost);
    String? orNull(String s) => s.trim().isEmpty ? null : s.trim();
    final supplier = orNull(v.supplierId);
    final packUnit = orNull(v.packUnit);
    if ([
      v.packSize,
      v.yieldPct,
      v.density,
      for (final l in v.changedLevels(stored).values) ...[l.min, l.max],
    ].any(dashAmountRefused)) {
      throw IngredientRefusal(t('inputs.unreadable'));
    }
    final packSize = parseNumberInput(v.packSize);
    final yieldPct = parseNumberInput(v.yieldPct);
    final density = parseNumberInput(v.density);
    try {
      var category = orNull(v.categoryId);
      if (v.categoryId == newCategoryValue) {
        final name = v.newCategory.trim();
        if (_category?.name != name) {
          final made = await api.createIngredientCategory(
            orgId: orgId,
            body: CreateIngredientCategoryRequest(name: name),
          );
          _category = (id: made.id, name: name);
        }
        category = _category!.id;
      }

      Future<OrgIngredient> update(OrgIngredient was) async {
        // Sent only when it was changed: the seeded figure is never rewritten.
        final costChanged = v.cost.trim() != costFieldText(was.costPerUnit);
        final now = <String, Object?>{
          'cost_per_unit': costChanged ? cost : was.costPerUnit,
          'supplier_id': supplier,
          'pack_unit': packUnit,
          'pack_size': packSize,
          'yield_pct': yieldPct,
          'density_g_per_ml': density,
        };
        // Null means "leave it" to the server unless this flag says it means
        // "empty it" (older dashboards send nulls for blanks).
        final cleared = [
          for (final k in _clearable.keys)
            if (_stored(was, k) != null && now[k] == null) k,
        ];
        final clears = cleared.isEmpty ? null : true;
        // A new unit converts the stored cost, so the cost goes in a second
        // request.
        final twoSteps = v.unit != was.unit && costChanged;
        var out = await api.updateCatalogItem(
          orgId: orgId,
          id: was.id,
          body: UpdateCatalogItemRequest(
            name: v.name.trim(),
            categoryId: category,
            unit: v.unit,
            costPerUnit: costChanged && !twoSteps ? cost : null,
            supplierId: supplier,
            packUnit: packUnit,
            packSize: packSize,
            yieldPct: yieldPct,
            densityGPerMl: density,
            nullClears: clears,
            explicitNulls: {
              if (category == null) 'category_id',
              for (final k in _clearable.keys)
                if (now[k] == null &&
                    (k != 'cost_per_unit' || (costChanged && !twoSteps)))
                  k,
            },
          ),
        );
        if (twoSteps) {
          out = await api.updateCatalogItem(
            orgId: orgId,
            id: was.id,
            body: UpdateCatalogItemRequest(
              costPerUnit: cost,
              nullClears: clears,
              explicitNulls: {if (cost == null) 'cost_per_unit'},
            ),
          );
        }
        final kept = [
          for (final k in cleared)
            if (_stored(out, k) != null) t(_clearable[k]!),
        ];
        if (kept.isNotEmpty && context.mounted) {
          DashToast.warning(
            context,
            t(
              'inventory.catalog.notCleared',
              args: {'fields': kept.join(t('common.listSeparator'))},
            ),
          );
        }
        return out;
      }

      final OrgIngredient saved;
      if (item != null) {
        saved = await update(item);
      } else if (_created != null) {
        saved = await update(_created!);
      } else {
        // [act] null only while the act itself is worked out.
        CreateCatalogItemRequest body([Object? act]) =>
            CreateCatalogItemRequest(
              name: v.name.trim(),
              categoryId: category,
              unit: v.unit,
              costPerUnit: cost,
              supplierId: supplier,
              packUnit: packUnit,
              packSize: packSize,
              yieldPct: yieldPct,
              densityGPerMl: density,
              clientRef: act == null ? null : _keys.keyFor(act),
              explicitNulls: {if (cost == null) 'cost_per_unit'},
            );
        final act = {'org': orgId, ...body().toJson()};
        saved = await api.createCatalogItem(orgId: orgId, body: body(act));
        _keys.settle(act);
        _created = saved;
      }
      for (final MapEntry(key: branchId, value: l)
          in v.changedLevels(stored).entries) {
        final lo = parseNumberInput(l.min);
        final hi = parseNumberInput(l.max);
        await api.setParLevels(
          branchId: branchId,
          orgIngredientId: saved.id,
          body: SetParRequest(
            parMin: lo,
            parMax: hi,
            explicitNulls: {
              if (lo == null) 'par_min',
              if (hi == null) 'par_max',
            },
          ),
        );
      }
      return saved;
    } on Object catch (e) {
      throw IngredientRefusal(
        errorMessage(e, t),
        archivedId: archivedNameHolder(e),
      );
    } finally {
      // Something this save made may be real even when it did not finish.
      bus.invalidate(inventoryPathFamilies);
    }
  }
}

/// Why it did not save. [archivedId]: the name belongs to that archived
/// ingredient, which can be brought back instead.
class IngredientRefusal implements Exception {
  const IngredientRefusal(this.message, {this.archivedId});

  final String message;
  final String? archivedId;

  /// Says it in a toast, with Unarchive when that is the way out.
  void toast(
    BuildContext context,
    WidgetRef ref, {
    required String orgId,
    required String name,
  }) {
    final id = archivedId;
    if (id == null) {
      DashToast.error(context, message);
      return;
    }
    DashToast.show(
      context,
      message,
      kind: DashToastKind.error,
      actionLabel: ref.read(tProvider)('inventory.archive.unarchive'),
      onAction: () {
        if (!context.mounted) return;
        unarchiveIngredient(context, ref, orgId: orgId, id: id, name: name);
      },
    );
  }
}

/// A number typed as text: mono, left to right, on the line's start side.
class IngredientNumberInput extends StatelessWidget {
  const IngredientNumberInput({
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.placeholder = '—',
    this.enabled = true,
    this.perUnit = false,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final String semanticLabel;
  final String placeholder;
  final bool enabled;

  /// The cost per unit, where `1,250` may be 1.25 ([dashNumberText]).
  final bool perUnit;

  @override
  Widget build(BuildContext context) => DashFormField<String>(
    errorText: dashNumberProblem(context, value, perUnit: perUnit),
    builder: (context, invalid) => DashTextInput(
      value: value,
      invalid: invalid,
      onChanged: onChanged,
      placeholder: placeholder,
      semanticLabel: semanticLabel,
      enabled: enabled,
      mono: true,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: TextDirection.ltr,
      textAlign: Directionality.of(context) == TextDirection.rtl
          ? TextAlign.right
          : TextAlign.left,
      inputFormatters: dashAmountInput,
    ),
  );
}

Widget _number(
  String key,
  String label,
  String value,
  ValueChanged<String> onChanged, {
  required bool enabled,
  String placeholder = '—',
  bool perUnit = false,
}) => DashFormField<String>(
  label: label,
  value: value,
  builder: (context, _) => IngredientNumberInput(
    key: ValueKey(key),
    value: value,
    onChanged: onChanged,
    semanticLabel: label,
    placeholder: placeholder,
    enabled: enabled,
    perUnit: perUnit,
  ),
);

/// Warms the form's own reads (categories, suppliers) on a press's intent.
void warmIngredientForm(WidgetRef ref, String orgId) {
  ref
    ..warm(ingredientCategoriesProvider(orgId))
    ..warm(inventorySuppliersProvider(orgId));
}

/// The category a new ingredient starts in: `general`, else the first.
String startCategory(List<IngredientCategory> all) =>
    (all.where((c) => c.slug == 'general').firstOrNull ?? all.firstOrNull)
        ?.id ??
    '';

/// Name, category, unit and cost.
class IngredientBasics extends ConsumerWidget {
  const IngredientBasics({
    required this.orgId,
    required this.values,
    required this.onChange,
    this.item,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final String orgId;
  final IngredientValues values;
  final ValueChanged<IngredientValues> onChange;

  /// The ingredient being edited; null = a new one.
  final OrgIngredient? item;
  final bool enabled;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final v = values;
    final cats =
        ref.watch(ingredientCategoriesProvider(orgId)).value ??
        const <IngredientCategory>[];
    final category = v.categoryId.isEmpty && item == null
        ? startCategory(cats)
        : v.categoryId;
    final units = item == null
        ? inventoryUnits
        : rules.unitsOf(base: item!.unit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        DashTextField(
          key: const ValueKey('ingredient-name'),
          label: t('inventory.catalog.name'),
          value: v.name,
          enabled: enabled,
          autofocus: autofocus,
          onChanged: (x) => onChange(v.copyWith(name: x)),
        ),
        FieldPair(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs + DashMetrics.hair,
            children: [
              DashSelectField<String>(
                key: const ValueKey('ingredient-category'),
                label: t('inventory.catalog.category'),
                placeholder: t('inventory.catalog.category'),
                enabled: enabled,
                value: category.isEmpty ? null : category,
                options: [
                  for (final x in cats) DashOption(value: x.id, label: x.name),
                  DashOption(
                    value: newCategoryValue,
                    label: t('inventory.catalog.newCategory'),
                    icon: 'plus',
                  ),
                ],
                onChanged: (x) => onChange(v.copyWith(categoryId: x)),
              ),
              if (v.categoryId == newCategoryValue)
                DashTextInput(
                  key: const ValueKey('ingredient-new-category'),
                  value: v.newCategory,
                  placeholder: t('inventory.catalog.newCategoryName'),
                  semanticLabel: t('inventory.catalog.newCategoryName'),
                  autofocus: true,
                  onChanged: (x) => onChange(v.copyWith(newCategory: x)),
                ),
            ],
          ),
          DashSelectField<String>(
            key: const ValueKey('ingredient-unit'),
            label: t('inventory.catalog.unit'),
            value: v.unit,
            enabled: enabled && units.length > 1,
            options: [
              for (final u in units)
                DashOption(value: u, label: unitOptionLabel(t, u)),
            ],
            onChanged: (x) => onChange(
              v.copyWith(
                unit: x,
                // A new ingredient's levels are typed for the unit it will have.
                levels: item == null ? null : levelsIn(v.levels, v.unit, x),
              ),
            ),
          ),
        ),
        if (item != null && v.unit != item!.unit)
          Container(
            key: const ValueKey('ingredient-unit-notice'),
            padding: const EdgeInsets.all(Space.sm + DashMetrics.hair),
            decoration: BoxDecoration(
              color: DashTone.warning.wash(c),
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: Text(
              t('inventory.catalog.unitChangeNotice'),
              style: DashType.small.copyWith(
                color: DashTone.warning.foreground(c),
              ),
            ),
          ),
        _number(
          'ingredient-cost',
          t('inventory.catalog.standardCost'),
          v.cost,
          (x) => onChange(v.copyWith(cost: x)),
          enabled: enabled,
          perUnit: true,
        ),
        Text(
          t(
            'inventory.catalog.standardCostHint',
            args: {'unit': f.fmtUnit(v.unit)},
          ),
          style: DashType.small.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }
}

/// Supplier, and how it is bought.
class IngredientBuying extends ConsumerWidget {
  const IngredientBuying({
    required this.orgId,
    required this.values,
    required this.onChange,
    this.enabled = true,
    super.key,
  });

  final String orgId;
  final IngredientValues values;
  final ValueChanged<IngredientValues> onChange;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final small = DashType.small.copyWith(
      color: context.madarColors.textSecondary,
    );
    final v = values;
    final suppliers =
        ref.watch(inventorySuppliersProvider(orgId)).value ??
        const <Supplier>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        DashSelectField<String>(
          key: const ValueKey('ingredient-supplier'),
          label: t('inventory.catalog.supplier'),
          searchable: true,
          searchPlaceholder: t('common.search'),
          emptyText: t('common.noResults'),
          enabled: enabled,
          value: v.supplierId,
          options: [
            DashOption(value: '', label: t('inventory.catalog.noSupplier')),
            for (final s in suppliers)
              if (s.isActive || s.id == v.supplierId)
                DashOption(value: s.id, label: s.name),
          ],
          onChanged: (x) => onChange(v.copyWith(supplierId: x)),
        ),
        Text(
          t(
            ref.watch(poPayablesProvider)
                ? 'inventory.catalog.supplierFallbackHint'
                : 'inventory.catalog.supplierHint',
          ),
          style: small,
        ),
        FieldPair(
          DashTextField(
            key: const ValueKey('ingredient-pack-unit'),
            label: t('inventory.catalog.packUnit'),
            placeholder: t('inventory.catalog.packUnitPlaceholder'),
            value: v.packUnit,
            enabled: enabled,
            onChanged: (x) => onChange(v.copyWith(packUnit: x)),
          ),
          _number(
            'ingredient-pack-size',
            t(
              'inventory.catalog.packSizeIn',
              args: {'unit': f.fmtUnit(v.unit)},
            ),
            v.packSize,
            (x) => onChange(v.copyWith(packSize: x)),
            enabled: enabled,
          ),
        ),
        if (v.packUnit.trim().isEmpty != v.packSize.trim().isEmpty)
          Text(t('inventory.catalog.packBoth'), style: small),
      ],
    );
  }
}

/// Yield and density: what recipes convert with.
class IngredientRecipeUse extends ConsumerWidget {
  const IngredientRecipeUse({
    required this.values,
    required this.onChange,
    this.enabled = true,
    super.key,
  });

  final IngredientValues values;
  final ValueChanged<IngredientValues> onChange;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final v = values;
    return FieldPair(
      _number(
        'ingredient-yield',
        t('inventory.catalog.yieldPct'),
        v.yieldPct,
        (x) => onChange(v.copyWith(yieldPct: x)),
        enabled: enabled,
        placeholder: '100',
      ),
      _number(
        'ingredient-density',
        t('inventory.catalog.density'),
        v.density,
        (x) => onChange(v.copyWith(density: x)),
        enabled: enabled,
      ),
    );
  }
}

/// Reorder point and "order up to", a row per place: the same table for a new
/// ingredient and an old one.
class IngredientLevels extends ConsumerWidget {
  const IngredientLevels({
    required this.branches,
    required this.values,
    required this.onChange,
    this.stored = const {},
    this.enabled = true,
    super.key,
  });

  final List<Branch> branches;
  final IngredientValues values;
  final ValueChanged<IngredientValues> onChange;

  /// What each place has now; empty for a new ingredient.
  final Map<String, LevelText> stored;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final unit = f.fmtUnit(values.unit);
    LevelText row(String id) => values.levels[id] ?? stored[id] ?? noLevel;
    Widget input(Branch b, {required bool min}) {
      final l = row(b.id);
      return IngredientNumberInput(
        key: ValueKey('ingredient-par-${min ? 'min' : 'max'}-${b.id}'),
        value: min ? l.min : l.max,
        enabled: enabled,
        semanticLabel:
            '${t(min ? 'inventory.catalog.parMin' : 'inventory.catalog.parMax')}'
            ' · ${b.name}',
        onChanged: (v) => onChange(
          values.copyWith(
            levels: {
              ...values.levels,
              b.id: min ? (min: v, max: l.max) : (min: l.min, max: v),
            },
          ),
        ),
      );
    }

    return DashSheetTable(
      key: const ValueKey('ingredient-pars'),
      compact: true,
      columns: [
        DashSheetColumn(t('inventory.purchasing.place'), minWidth: 96),
        DashSheetColumn('${t('inventory.catalog.parMin')} ($unit)', width: 150),
        DashSheetColumn('${t('inventory.catalog.parMax')} ($unit)', width: 144),
      ],
      rows: [
        for (final b in branches)
          DashSheetRow([b.name, input(b, min: true), input(b, min: false)]),
      ],
    );
  }
}
