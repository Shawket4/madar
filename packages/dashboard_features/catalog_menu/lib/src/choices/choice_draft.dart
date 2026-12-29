/// The choice editor's model: an immutable, editable copy of the choice
/// document (`madar_catalog::choice::ChoiceDoc`) with `fromJson` / `toJson`
/// that mirror the contract JSON exactly (snake_case keys, an absent key for
/// an absent value), plus the pure helpers the six steps share.
///
/// The editor works on this model only. The generated `ChoiceDoc` is touched
/// at the API boundary (`ChoiceDoc.fromJson(draft.toJson())` and
/// `ChoiceDraft.fromJson(doc.toJson())`), so a generator naming detail never
/// reaches a widget.
library;

import 'dart:convert';
import 'dart:math';

/// The two kinds of choice.
enum DraftKind {
  list,
  amount;

  String get wire => name;

  static DraftKind parse(Object? v) => v == 'amount' ? amount : list;
}

/// What a choice does to stock (`stock.effect`).
enum DraftEffect {
  none,
  recipe,
  replace;

  String get wire => name;

  static DraftEffect parse(Object? v) => switch (v) {
    'recipe' => recipe,
    'replace' => replace,
    _ => none,
  };
}

/// What the till sells when nobody touches the dial (`if_untouched`).
enum DraftUntouched {
  sellStart,
  sellNone;

  String get wire => this == sellStart ? 'sell_start' : 'sell_none';

  static DraftUntouched parse(Object? v) =>
      v == 'sell_none' ? sellNone : sellStart;
}

/// The steps of the editor. [wire] is the problem `step` word of the
/// contract; [review] has no problems of its own.
enum DraftStep {
  kind('kind'),
  options('options'),
  amount('amount'),
  prices('prices'),
  stock('stock'),
  usedOn('used_on'),
  review('review');

  const DraftStep(this.wire);

  final String wire;

  /// The i18n word of the step's name (`choices.steps.<this>`).
  String get wordKey => switch (this) {
    DraftStep.usedOn => 'choices.steps.usedOn',
    _ => 'choices.steps.$name',
  };

  static DraftStep? parse(Object? v) {
    for (final s in values) {
      if (s.wire == v) return s;
    }
    return null;
  }
}

/// How many the customer may pick, as the radio words it.
enum PickPreset { exactlyOne, oneAtMost, any, between }

/// The most levels an amount may name (`levels_too_many`).
const int maxLevels = 12;

/// The channels a price may name, in the order the grid shows them.
const List<String> priceChannels = ['in_mall', 'outside', 'umbrella', 'pickup'];

const Object _keep = _Keep();

class _Keep {
  const _Keep();
}

T? _opt<T>(Object? v, T? old) => identical(v, _keep) ? old : v as T?;

void _put(Map<String, Object?> m, String key, Object? v) {
  if (v != null) m[key] = v;
}

double _num(Object? v, [double fallback = 0]) => v is num
    ? v.toDouble()
    : (v is String ? double.tryParse(v) : null) ?? fallback;

double? _numN(Object? v) => v == null ? null : _num(v);

int _int(Object? v, [int fallback = 0]) => v is num ? v.round() : fallback;

String? _str(Object? v) => v is String ? v : null;

List<Map<String, Object?>> _maps(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, Object?>(),
];

/// A new random (version 4) UUID, for an option made in the editor (the
/// server keeps a client-made id).
String newOptionId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int from, int to) => [
    for (var i = from; i < to; i++) b[i].toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
}

// ── The pick rule ───────────────────────────────────────────────────────────

/// How many may be picked: `min` and an optional cap (`max` null = no cap).
class DraftPick {
  const DraftPick({required this.min, this.max, this.typed = false});

  factory DraftPick.fromJson(Map<String, Object?> j) => DraftPick(
    min: _int(j['min']),
    max: j['max'] == null ? null : _int(j['max']),
  );

  /// "Exactly one" is 1/1, "One at most" 0/1, "Any number" 0/no cap,
  /// "Between" n/m.
  factory DraftPick.of(PickPreset p, {int min = 1, int? max = 3}) =>
      switch (p) {
        PickPreset.exactlyOne => const DraftPick(min: 1, max: 1),
        PickPreset.oneAtMost => const DraftPick(min: 0, max: 1),
        PickPreset.any => const DraftPick(min: 0),
        PickPreset.between => DraftPick(min: min, max: max),
      };

  /// NaN when its box could not read it ([ChoiceDraft.readable]).
  final num min;
  final num? max;

  /// Its "Between" boxes were typed in: they stay, whatever the numbers read as
  /// half way (1 to 1, on the way to 1 to 10).
  final bool typed;

  /// The radio to show while the rule is edited.
  PickPreset get shown => typed ? PickPreset.between : preset;

  /// The radio this rule reads as.
  PickPreset get preset {
    if (min == 1 && max == 1) return PickPreset.exactlyOne;
    if (min == 0 && max == 1) return PickPreset.oneAtMost;
    if (min == 0 && max == null) return PickPreset.any;
    return PickPreset.between;
  }

  Map<String, Object?> toJson() => {'min': min, 'max': ?max};

  @override
  bool operator ==(Object other) =>
      other is DraftPick && other.min == min && other.max == max;

  @override
  int get hashCode => Object.hash(min, max);
}

// ── Money ───────────────────────────────────────────────────────────────────

/// Piastres as the EGP text a box shows (`1500` -> `15.00`).
String egpText(int piastres) {
  final neg = piastres < 0;
  final abs = piastres.abs();
  final s = '${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
  return neg ? '-$s' : s;
}

/// A number the way a person writes it: `18`, `0.5`, never `18.0`; a dash for
/// one its box could not read.
String amountText(double v) {
  if (!v.isFinite) return '—';
  final r = v.roundToDouble();
  if ((v - r).abs() < 1e-9) return r.toInt().toString();
  var s = v.toStringAsFixed(3);
  while (s.endsWith('0')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Decimals the numbers need: 1 when any has a tenth, else 0 (the server
/// derives the same); a hundredth is a problem of its own
/// (`amount_too_precise`).
int amountDecimals(Iterable<double> numbers) {
  for (final n in numbers) {
    if (((n * 10).round() - n * 10).abs() > 1e-6) return 2;
    if (((n.roundToDouble()) - n).abs() > 1e-9) return 1;
  }
  return 0;
}

// ── The parts of a document ─────────────────────────────────────────────────

/// One named level of a dial ("Mazboot" at 1).
class DraftLevel {
  const DraftLevel({required this.label, this.labelAr, required this.amount});

  factory DraftLevel.fromJson(Map<String, Object?> j) => DraftLevel(
    label: _str(j['label']) ?? '',
    labelAr: _str(j['label_ar']),
    amount: _num(j['amount']),
  );

  final String label;
  final String? labelAr;
  final double amount;

  DraftLevel copyWith({
    String? label,
    Object? labelAr = _keep,
    double? amount,
  }) => DraftLevel(
    label: label ?? this.label,
    labelAr: _opt<String>(labelAr, this.labelAr),
    amount: amount ?? this.amount,
  );

  Map<String, Object?> toJson() => {
    'label': label,
    'label_ar': ?labelAr,
    'amount': amount,
  };
}

/// One ingredient line (an option's recipe, or an amount's per-unit recipe).
class DraftLine {
  const DraftLine({
    required this.ingredientId,
    required this.quantity,
    this.sizeLabel,
  });

  factory DraftLine.fromJson(Map<String, Object?> j) => DraftLine(
    ingredientId: _str(j['ingredient_id']) ?? '',
    quantity: _num(j['quantity']),
    sizeLabel: _str(j['size_label']),
  );

  final String ingredientId;
  final double quantity;

  /// Null = every size.
  final String? sizeLabel;

  DraftLine copyWith({
    String? ingredientId,
    double? quantity,
    Object? sizeLabel = _keep,
  }) => DraftLine(
    ingredientId: ingredientId ?? this.ingredientId,
    quantity: quantity ?? this.quantity,
    sizeLabel: _opt<String>(sizeLabel, this.sizeLabel),
  );

  Map<String, Object?> toJson() => {
    'ingredient_id': ingredientId,
    'quantity': quantity,
    'size_label': ?sizeLabel,
  };
}

/// The amount rule of an amount choice.
class DraftAmount {
  const DraftAmount({
    this.min = 0,
    this.max = 10,
    this.step = 1,
    this.start = 0,
    this.unit,
    this.unitAr,
    this.ifUntouched = DraftUntouched.sellStart,
    this.stops = const [],
    this.pricePerUnit = 0,
    this.unitRecipe = const [],
    this.unitOptionId,
  });

  factory DraftAmount.fromJson(Map<String, Object?> j) => DraftAmount(
    min: _num(j['min']),
    max: _num(j['max']),
    step: _num(j['step'], 1),
    start: _num(j['start']),
    unit: _str(j['unit']),
    unitAr: _str(j['unit_ar']),
    ifUntouched: DraftUntouched.parse(j['if_untouched']),
    stops: [for (final m in _maps(j['stops'])) DraftLevel.fromJson(m)],
    pricePerUnit: _int(j['price_per_unit']),
    unitRecipe: [
      for (final m in _maps(j['unit_recipe'])) DraftLine.fromJson(m),
    ],
    unitOptionId: _str(j['unit_option_id']),
  );

  final double min;
  final double max;
  final double step;
  final double start;
  final String? unit;
  final String? unitAr;
  final DraftUntouched ifUntouched;
  final List<DraftLevel> stops;

  /// Piastres per unit.
  final int pricePerUnit;
  final List<DraftLine> unitRecipe;

  /// Read only: the one option the server keeps for the unit.
  final String? unitOptionId;

  DraftAmount copyWith({
    double? min,
    double? max,
    double? step,
    double? start,
    Object? unit = _keep,
    Object? unitAr = _keep,
    DraftUntouched? ifUntouched,
    List<DraftLevel>? stops,
    int? pricePerUnit,
    List<DraftLine>? unitRecipe,
  }) => DraftAmount(
    min: min ?? this.min,
    max: max ?? this.max,
    step: step ?? this.step,
    start: start ?? this.start,
    unit: _opt<String>(unit, this.unit),
    unitAr: _opt<String>(unitAr, this.unitAr),
    ifUntouched: ifUntouched ?? this.ifUntouched,
    stops: stops ?? this.stops,
    pricePerUnit: pricePerUnit ?? this.pricePerUnit,
    unitRecipe: unitRecipe ?? this.unitRecipe,
    unitOptionId: unitOptionId,
  );

  Map<String, Object?> toJson() => {
    'min': min,
    'max': max,
    'step': step,
    'start': start,
    'unit': ?unit,
    'unit_ar': ?unitAr,
    'if_untouched': ifUntouched.wire,
    'stops': [for (final s in stops) s.toJson()],
    'price_per_unit': pricePerUnit,
    'unit_recipe': [for (final l in unitRecipe) l.toJson()],
    'unit_option_id': ?unitOptionId,
  };
}

/// One option of a list choice.
class DraftOption {
  const DraftOption({
    required this.id,
    this.name = '',
    this.nameAr,
    this.price = 0,
    this.isActive = true,
    this.staffDefault = false,
    this.poursIngredientId,
    this.takesOutIngredientId,
    this.recipe = const [],
    this.saleRecord,
  });

  /// A blank row with a new client-made id.
  factory DraftOption.blank([Random? random]) =>
      DraftOption(id: newOptionId(random));

  factory DraftOption.fromJson(Map<String, Object?> j) => DraftOption(
    id: _str(j['id']) ?? '',
    name: _str(j['name']) ?? '',
    nameAr: _str(j['name_ar']),
    price: _int(j['price']),
    isActive: j['is_active'] as bool? ?? true,
    staffDefault: j['staff_default'] as bool? ?? false,
    poursIngredientId: _str(j['pours_ingredient_id']),
    takesOutIngredientId: _str(j['takes_out_ingredient_id']),
    recipe: [for (final m in _maps(j['recipe'])) DraftLine.fromJson(m)],
    saleRecord: _str(j['sale_record']),
  );

  final String id;
  final String name;
  final String? nameAr;

  /// Piastres.
  final int price;
  final bool isActive;
  final bool staffDefault;
  final String? poursIngredientId;
  final String? takesOutIngredientId;
  final List<DraftLine> recipe;

  /// Read only (`addon` | `optional`).
  final String? saleRecord;

  DraftOption copyWith({
    String? name,
    Object? nameAr = _keep,
    int? price,
    bool? isActive,
    bool? staffDefault,
    Object? poursIngredientId = _keep,
    Object? takesOutIngredientId = _keep,
    List<DraftLine>? recipe,
  }) => DraftOption(
    id: id,
    name: name ?? this.name,
    nameAr: _opt<String>(nameAr, this.nameAr),
    price: price ?? this.price,
    isActive: isActive ?? this.isActive,
    staffDefault: staffDefault ?? this.staffDefault,
    poursIngredientId: _opt<String>(poursIngredientId, this.poursIngredientId),
    takesOutIngredientId: _opt<String>(
      takesOutIngredientId,
      this.takesOutIngredientId,
    ),
    recipe: recipe ?? this.recipe,
    saleRecord: saleRecord,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'name_ar': ?nameAr,
    'price': price,
    'is_active': isActive,
    'staff_default': staffDefault,
    'pours_ingredient_id': ?poursIngredientId,
    'takes_out_ingredient_id': ?takesOutIngredientId,
    'recipe': [for (final l in recipe) l.toJson()],
    'sale_record': ?saleRecord,
  };
}

/// A drink's own start and ceiling for one size.
class DraftSize {
  const DraftSize({required this.label, this.start, this.max});

  factory DraftSize.fromJson(Map<String, Object?> j) => DraftSize(
    label: _str(j['label']) ?? '',
    start: _numN(j['start']),
    max: _numN(j['max']),
  );

  final String label;
  final double? start;
  final double? max;

  DraftSize copyWith({Object? start = _keep, Object? max = _keep}) => DraftSize(
    label: label,
    start: _opt<double>(start, this.start),
    max: _opt<double>(max, this.max),
  );

  Map<String, Object?> toJson() => {
    'label': label,
    'start': ?start,
    'max': ?max,
  };
}

/// One drink the choice is used on, with that drink's own settings.
class DraftUsedOn {
  const DraftUsedOn({
    required this.itemId,
    this.sort = 0,
    this.offersAll = true,
    this.offeredOptionIds = const [],
    this.pick,
    this.sizes = const [],
    this.stops,
    this.itemName,
    this.itemNameAr,
    this.categoryId,
    this.sizeLabels = const [],
  });

  factory DraftUsedOn.fromJson(Map<String, Object?> j) => DraftUsedOn(
    itemId: _str(j['item_id']) ?? '',
    sort: _int(j['sort']),
    offersAll: j['offers_all'] as bool? ?? true,
    offeredOptionIds: [
      if (j['offered_option_ids'] is List)
        for (final e in j['offered_option_ids']! as List) e.toString(),
    ],
    pick: j['pick'] is Map
        ? DraftPick.fromJson((j['pick']! as Map).cast<String, Object?>())
        : null,
    sizes: [for (final m in _maps(j['sizes'])) DraftSize.fromJson(m)],
    stops: j['stops'] is List
        ? [for (final m in _maps(j['stops'])) DraftLevel.fromJson(m)]
        : null,
    itemName: _str(j['item_name']),
    itemNameAr: _str(j['item_name_ar']),
    categoryId: _str(j['category_id']),
    sizeLabels: [
      if (j['size_labels'] is List)
        for (final e in j['size_labels']! as List) e.toString(),
    ],
  );

  final String itemId;
  final int sort;
  final bool offersAll;
  final List<String> offeredOptionIds;

  /// Null = the choice's own rule.
  final DraftPick? pick;
  final List<DraftSize> sizes;

  /// Null = the next level's (branch, then choice).
  final List<DraftLevel>? stops;

  // Read only, filled by the server.
  final String? itemName;
  final String? itemNameAr;
  final String? categoryId;
  final List<String> sizeLabels;

  DraftUsedOn copyWith({
    int? sort,
    bool? offersAll,
    List<String>? offeredOptionIds,
    Object? pick = _keep,
    List<DraftSize>? sizes,
    Object? stops = _keep,
    String? itemName,
    String? itemNameAr,
    String? categoryId,
    List<String>? sizeLabels,
  }) => DraftUsedOn(
    itemId: itemId,
    sort: sort ?? this.sort,
    offersAll: offersAll ?? this.offersAll,
    offeredOptionIds: offeredOptionIds ?? this.offeredOptionIds,
    pick: _opt<DraftPick>(pick, this.pick),
    sizes: sizes ?? this.sizes,
    stops: _opt<List<DraftLevel>>(stops, this.stops),
    itemName: itemName ?? this.itemName,
    itemNameAr: itemNameAr ?? this.itemNameAr,
    categoryId: categoryId ?? this.categoryId,
    sizeLabels: sizeLabels ?? this.sizeLabels,
  );

  Map<String, Object?> toJson() => {
    'item_id': itemId,
    'sort': sort,
    'offers_all': offersAll,
    'offered_option_ids': offeredOptionIds,
    'pick': ?pick?.toJson(),
    'sizes': [for (final s in sizes) s.toJson()],
    if (stops != null) 'stops': [for (final s in stops!) s.toJson()],
    'item_name': ?itemName,
    'item_name_ar': ?itemNameAr,
    'category_id': ?categoryId,
    'size_labels': sizeLabels,
  };
}

/// A branch's own named levels.
class DraftBranch {
  const DraftBranch({required this.branchId, this.stops = const []});

  factory DraftBranch.fromJson(Map<String, Object?> j) => DraftBranch(
    branchId: _str(j['branch_id']) ?? '',
    stops: [for (final m in _maps(j['stops'])) DraftLevel.fromJson(m)],
  );

  final String branchId;
  final List<DraftLevel> stops;

  DraftBranch copyWith({List<DraftLevel>? stops}) =>
      DraftBranch(branchId: branchId, stops: stops ?? this.stops);

  Map<String, Object?> toJson() => {
    'branch_id': branchId,
    'stops': [for (final s in stops) s.toJson()],
  };
}

/// A price for one option at a branch and/or on a channel.
class DraftPrice {
  const DraftPrice({
    required this.optionId,
    this.branchId,
    this.channel,
    this.price,
    this.isAvailable,
  });

  factory DraftPrice.fromJson(Map<String, Object?> j) => DraftPrice(
    optionId: _str(j['option_id']) ?? '',
    branchId: _str(j['branch_id']),
    channel: _str(j['channel']),
    price: j['price'] == null ? null : _int(j['price']),
    isAvailable: j['is_available'] as bool?,
  );

  final String optionId;
  final String? branchId;
  final String? channel;

  /// Piastres; null = the option's own price.
  final int? price;

  /// Null = as the option is.
  final bool? isAvailable;

  /// The cell this price sits in.
  String get cell => '$optionId|${branchId ?? ''}|${channel ?? ''}';

  DraftPrice copyWith({Object? price = _keep, Object? isAvailable = _keep}) =>
      DraftPrice(
        optionId: optionId,
        branchId: branchId,
        channel: channel,
        price: _opt<int>(price, this.price),
        isAvailable: _opt<bool>(isAvailable, this.isAvailable),
      );

  Map<String, Object?> toJson() => {
    'option_id': optionId,
    'branch_id': ?branchId,
    'channel': ?channel,
    'price': ?price,
    'is_available': ?isAvailable,
  };
}

/// What leaves stock.
class DraftStock {
  const DraftStock({this.effect = DraftEffect.none, this.categoryId});

  factory DraftStock.fromJson(Map<String, Object?> j) => DraftStock(
    effect: DraftEffect.parse(j['effect']),
    categoryId: _str(j['category_id']),
  );

  final DraftEffect effect;

  /// The ingredient category a "replace" choice replaces.
  final String? categoryId;

  Map<String, Object?> toJson() => {
    'effect': effect.wire,
    'category_id': ?categoryId,
  };
}

/// Facts the server fills in; ignored on save.
class DraftFacts {
  const DraftFacts({
    this.sold = false,
    this.tillType,
    this.legacyPrivate = false,
  });

  factory DraftFacts.fromJson(Map<String, Object?> j) => DraftFacts(
    sold: j['sold'] as bool? ?? false,
    tillType: _str(j['till_type']),
    legacyPrivate: j['legacy_private'] as bool? ?? false,
  );

  final bool sold;
  final String? tillType;
  final bool legacyPrivate;

  Map<String, Object?> toJson() => {
    'sold': sold,
    'till_type': ?tillType,
    'legacy_private': legacyPrivate,
  };
}

// ── The document ────────────────────────────────────────────────────────────

/// One problem the server found (`choice::check`).
class DraftProblem {
  const DraftProblem({
    required this.step,
    required this.field,
    required this.code,
    required this.blocking,
  });

  factory DraftProblem.fromJson(Map<String, Object?> j) => DraftProblem(
    step: DraftStep.parse(j['step']) ?? DraftStep.kind,
    field: _str(j['field']) ?? '',
    code: _str(j['code']) ?? 'unknown',
    blocking: j['blocking'] as bool? ?? true,
  );

  final DraftStep step;
  final String field;
  final String code;
  final bool blocking;

  /// The index inside `used_on[i]` when [field] points there.
  int? get usedOnIndex {
    final m = RegExp(r'^used_on\[(\d+)\]').firstMatch(field);
    return m == null ? null : int.parse(m.group(1)!);
  }

  Map<String, Object?> toJson() => {
    'step': step.wire,
    'field': field,
    'code': code,
    'blocking': blocking,
  };
}

/// The whole choice.
class ChoiceDraft {
  const ChoiceDraft({
    this.id,
    this.revision,
    this.name = '',
    this.nameAr,
    this.kind = DraftKind.list,
    this.template,
    this.ownerItemId,
    this.isActive = true,
    this.sort = 0,
    this.pick,
    this.amount,
    this.stock = const DraftStock(),
    this.options = const [],
    this.usedOn = const [],
    this.branches = const [],
    this.prices = const [],
    this.facts,
  });

  /// The empty document of a [kind]: a list starts as "Exactly one" with one
  /// blank row, an amount with a 0 to 10 dial. [ownerItemId] makes it private
  /// to that drink.
  factory ChoiceDraft.empty(
    DraftKind kind, {
    String? ownerItemId,
    Random? random,
  }) => kind == DraftKind.list
      ? ChoiceDraft(
          ownerItemId: ownerItemId,
          pick: const DraftPick(min: 1, max: 1),
          options: [DraftOption.blank(random)],
        )
      : ChoiceDraft(
          kind: DraftKind.amount,
          ownerItemId: ownerItemId,
          amount: const DraftAmount(),
        );

  factory ChoiceDraft.fromJson(Map<String, Object?> j) => ChoiceDraft(
    id: _str(j['id']),
    revision: _str(j['revision']),
    name: _str(j['name']) ?? '',
    nameAr: _str(j['name_ar']),
    kind: DraftKind.parse(j['kind']),
    template: _str(j['template']),
    ownerItemId: _str(j['owner_item_id']),
    isActive: j['is_active'] as bool? ?? true,
    sort: _int(j['sort']),
    pick: j['pick'] is Map
        ? DraftPick.fromJson((j['pick']! as Map).cast<String, Object?>())
        : null,
    amount: j['amount'] is Map
        ? DraftAmount.fromJson((j['amount']! as Map).cast<String, Object?>())
        : null,
    stock: j['stock'] is Map
        ? DraftStock.fromJson((j['stock']! as Map).cast<String, Object?>())
        : const DraftStock(),
    options: [for (final m in _maps(j['options'])) DraftOption.fromJson(m)],
    usedOn: [for (final m in _maps(j['used_on'])) DraftUsedOn.fromJson(m)],
    branches: [for (final m in _maps(j['branches'])) DraftBranch.fromJson(m)],
    prices: [for (final m in _maps(j['prices'])) DraftPrice.fromJson(m)],
    facts: j['facts'] is Map
        ? DraftFacts.fromJson((j['facts']! as Map).cast<String, Object?>())
        : null,
  );

  final String? id;

  /// Opaque; sent back on a save so a newer save is refused (409).
  final String? revision;
  final String name;
  final String? nameAr;
  final DraftKind kind;

  /// `milk` | `beans` | `extras` | `sugar` | `espresso`.
  final String? template;
  final String? ownerItemId;
  final bool isActive;
  final int sort;

  /// List only.
  final DraftPick? pick;

  /// Amount only.
  final DraftAmount? amount;
  final DraftStock stock;
  final List<DraftOption> options;
  final List<DraftUsedOn> usedOn;

  /// Amount only.
  final List<DraftBranch> branches;
  final List<DraftPrice> prices;
  final DraftFacts? facts;

  bool get isNew => id == null;
  bool get isAmount => kind == DraftKind.amount;
  bool get sold => facts?.sold ?? false;

  ChoiceDraft copyWith({
    String? name,
    Object? nameAr = _keep,
    DraftKind? kind,
    Object? template = _keep,
    Object? ownerItemId = _keep,
    bool? isActive,
    int? sort,
    Object? pick = _keep,
    Object? amount = _keep,
    DraftStock? stock,
    List<DraftOption>? options,
    List<DraftUsedOn>? usedOn,
    List<DraftBranch>? branches,
    List<DraftPrice>? prices,
  }) => ChoiceDraft(
    id: id,
    revision: revision,
    name: name ?? this.name,
    nameAr: _opt<String>(nameAr, this.nameAr),
    kind: kind ?? this.kind,
    template: _opt<String>(template, this.template),
    ownerItemId: _opt<String>(ownerItemId, this.ownerItemId),
    isActive: isActive ?? this.isActive,
    sort: sort ?? this.sort,
    pick: _opt<DraftPick>(pick, this.pick),
    amount: _opt<DraftAmount>(amount, this.amount),
    stock: stock ?? this.stock,
    options: options ?? this.options,
    usedOn: usedOn ?? this.usedOn,
    branches: branches ?? this.branches,
    prices: prices ?? this.prices,
    facts: facts,
  );

  /// The contract JSON, key for key.
  Map<String, Object?> toJson() {
    final m = <String, Object?>{};
    _put(m, 'id', id);
    _put(m, 'revision', revision);
    m['name'] = name;
    _put(m, 'name_ar', nameAr);
    m['kind'] = kind.wire;
    _put(m, 'template', template);
    _put(m, 'owner_item_id', ownerItemId);
    m['is_active'] = isActive;
    m['sort'] = sort;
    _put(m, 'pick', pick?.toJson());
    _put(m, 'amount', amount?.toJson());
    m['stock'] = stock.toJson();
    m['options'] = [for (final o in options) o.toJson()];
    m['used_on'] = [for (final u in usedOn) u.toJson()];
    m['branches'] = [for (final b in branches) b.toJson()];
    m['prices'] = [for (final p in prices) p.toJson()];
    _put(m, 'facts', facts?.toJson());
    return m;
  }

  // ── Kind ──

  /// The same choice as [to]: the other kind's fields are cleared (a list
  /// loses its options, pick rule and replace-stock; an amount loses its
  /// dial, levels and per-unit recipe), what both share is kept: the name,
  /// the drinks (their per-choice settings go), the owner.
  ChoiceDraft switchedTo(DraftKind to) {
    if (to == kind) return this;
    final fresh = ChoiceDraft.empty(to, ownerItemId: ownerItemId);
    return ChoiceDraft(
      id: id,
      revision: revision,
      name: name,
      nameAr: nameAr,
      kind: to,
      ownerItemId: ownerItemId,
      isActive: isActive,
      sort: sort,
      pick: fresh.pick,
      amount: fresh.amount,
      stock: const DraftStock(),
      options: fresh.options,
      usedOn: [
        for (final u in usedOn)
          DraftUsedOn(
            itemId: u.itemId,
            sort: u.sort,
            itemName: u.itemName,
            itemNameAr: u.itemNameAr,
            categoryId: u.categoryId,
            sizeLabels: u.sizeLabels,
          ),
      ],
      facts: facts,
    );
  }

  /// A template's document applied to this one (a new choice): the template
  /// fills everything, the person's name and the owner are kept.
  ChoiceDraft withTemplate(ChoiceDraft t) => ChoiceDraft(
    id: id,
    revision: revision,
    name: name.trim().isEmpty ? t.name : name,
    nameAr: (nameAr ?? '').trim().isEmpty ? t.nameAr : nameAr,
    kind: t.kind,
    template: t.template,
    ownerItemId: ownerItemId ?? t.ownerItemId,
    isActive: t.isActive,
    sort: sort,
    pick: t.pick,
    amount: t.amount,
    stock: t.stock,
    options: t.options,
    usedOn: t.usedOn.isEmpty ? usedOn : t.usedOn,
    branches: t.branches,
    prices: t.prices,
    facts: facts,
  );

  /// A copy of this choice as a NEW one (the "copy another choice" start):
  /// no id, no revision, new option ids (prices and drinks are not copied).
  ChoiceDraft copiedAsNew({String? ownerItemId, Random? random}) {
    final ids = {for (final o in options) o.id: newOptionId(random)};
    return ChoiceDraft(
      name: name,
      nameAr: nameAr,
      kind: kind,
      ownerItemId: ownerItemId,
      pick: pick,
      amount: amount == null
          ? null
          : DraftAmount(
              min: amount!.min,
              max: amount!.max,
              step: amount!.step,
              start: amount!.start,
              unit: amount!.unit,
              unitAr: amount!.unitAr,
              ifUntouched: amount!.ifUntouched,
              stops: amount!.stops,
              pricePerUnit: amount!.pricePerUnit,
              unitRecipe: amount!.unitRecipe,
            ),
      stock: stock,
      options: [
        for (final o in options)
          DraftOption(
            id: ids[o.id]!,
            name: o.name,
            nameAr: o.nameAr,
            price: o.price,
            isActive: o.isActive,
            staffDefault: o.staffDefault,
            poursIngredientId: o.poursIngredientId,
            takesOutIngredientId: o.takesOutIngredientId,
            recipe: o.recipe,
          ),
      ],
    );
  }

  /// Without option [optionId]: its row, its different prices and its place in
  /// every drink's allow-list go too (a left-over id would be refused as
  /// `used_on_offers_unknown` / `prices_option_unknown`). An allow-list left
  /// empty stays empty (`used_on_offers_empty` then asks a person).
  ChoiceDraft withoutOption(String optionId) => copyWith(
    options: [
      for (final o in options)
        if (o.id != optionId) o,
    ],
    prices: [
      for (final p in prices)
        if (p.optionId != optionId) p,
    ],
    usedOn: [
      for (final u in usedOn)
        if (!u.offeredOptionIds.contains(optionId))
          u
        else
          u.copyWith(
            offeredOptionIds: [
              for (final id in u.offeredOptionIds)
                if (id != optionId) id,
            ],
          ),
    ],
  );

  /// The stock effect [e]: what the other effects held goes (a replace
  /// choice keeps its category and pours, a recipe choice its lines), and a
  /// replace choice that is not "Exactly one" / "One at most" falls back to
  /// the nearest of the two, as the server's swap trigger does (One at most
  /// when the least was 0, Exactly one otherwise). A stored staff-drink
  /// allowance (`staff_default`) is never touched here.
  ChoiceDraft withEffect(DraftEffect e) {
    var next = copyWith(
      stock: DraftStock(
        effect: e,
        categoryId: e == DraftEffect.replace ? stock.categoryId : null,
      ),
      options: [
        for (final o in options)
          o.copyWith(
            poursIngredientId: e == DraftEffect.replace
                ? o.poursIngredientId
                : null,
            recipe: e == DraftEffect.recipe ? o.recipe : const [],
          ),
      ],
    );
    final p = pick;
    if (e == DraftEffect.replace && !isAmount && p != null) {
      next = next.copyWith(
        pick: p.min >= 1
            ? const DraftPick(min: 1, max: 1)
            : const DraftPick(min: 0, max: 1),
      );
    }
    return next;
  }

  // ── Steps ──

  /// The steps this document walks, in order. A list has "the choices", an
  /// amount "the amount"; Stock is left out when the plan has no inventory.
  List<DraftStep> steps({bool inventory = true}) => [
    DraftStep.kind,
    if (isAmount) DraftStep.amount else DraftStep.options,
    DraftStep.prices,
    if (inventory) DraftStep.stock,
    DraftStep.usedOn,
    DraftStep.review,
  ];

  /// The parts of this document each step owns, as JSON, to tell which steps
  /// changed against another copy.
  Object? _part(DraftStep s) => switch (s) {
    DraftStep.kind => [name, nameAr, kind.wire, ownerItemId],
    DraftStep.options => [
      pick?.toJson(),
      [
        for (final o in options)
          [o.id, o.name, o.nameAr, o.isActive, o.staffDefault],
      ],
    ],
    DraftStep.amount => () {
      final a = amount?.toJson();
      a?.remove('price_per_unit');
      a?.remove('unit_recipe');
      return a;
    }(),
    DraftStep.prices => [
      [
        for (final o in options) [o.id, o.price],
      ],
      amount?.pricePerUnit,
      [for (final p in prices) p.toJson()],
    ],
    DraftStep.stock => [
      stock.toJson(),
      [
        for (final o in options)
          [
            o.id,
            o.poursIngredientId,
            o.takesOutIngredientId,
            [for (final l in o.recipe) l.toJson()],
          ],
      ],
      [for (final l in amount?.unitRecipe ?? const <DraftLine>[]) l.toJson()],
    ],
    DraftStep.usedOn => [
      [for (final u in usedOn) u.toJson()..remove('item_name')],
      [for (final b in branches) b.toJson()],
    ],
    DraftStep.review => null,
  };

  /// The steps whose content differs from [base] (everything for a new
  /// choice that has typed anything is left to the caller).
  Set<DraftStep> changedSteps(ChoiceDraft base) => {
    for (final s in DraftStep.values)
      if (s != DraftStep.review && _sig(_part(s)) != _sig(base._part(s))) s,
  };

  // JSON has no word for a number a box could not read (NaN).
  static String _sig(Object? part) =>
      jsonEncode(part, toEncodable: (o) => '$o');

  /// No box holds a number it could not read (NaN): only then can the draft
  /// be sent.
  bool get readable => _finite(toJson());

  static bool _finite(Object? v) => switch (v) {
    num() => v.isFinite,
    List() => v.every(_finite),
    Map() => v.values.every(_finite),
    _ => true,
  };

  /// Whether anything differs from [base].
  bool differsFrom(ChoiceDraft base) => changedSteps(base).isNotEmpty;
}

/// Problems grouped by their step.
Map<DraftStep, List<DraftProblem>> problemsByStep(
  Iterable<DraftProblem> problems,
) {
  final out = <DraftStep, List<DraftProblem>>{};
  for (final p in problems) {
    (out[p.step] ??= []).add(p);
  }
  return out;
}

/// Whether any problem of [step] (or of any step when null) blocks.
bool anyBlocking(Iterable<DraftProblem> problems, [DraftStep? step]) =>
    problems.any((p) => p.blocking && (step == null || p.step == step));
