/// The server's answers around a choice, read from their JSON (the generated
/// models are turned into maps at the API boundary, so a generator naming
/// detail stays out of the editor): the list rows, the template offers, the
/// preview and the refusals.
library;

import 'package:dashboard_api/dashboard_api.dart' show ApiException;

import 'choice_draft.dart';

Map<String, Object?> _map(Object? v) =>
    v is Map ? v.cast<String, Object?>() : const {};

List<Map<String, Object?>> _maps(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, Object?>(),
];

/// One row of `GET /choices`.
class ChoiceSummaryRow {
  const ChoiceSummaryRow({
    required this.id,
    required this.name,
    this.nameAr,
    required this.kind,
    this.template,
    this.ownerItemId,
    required this.isActive,
    required this.effect,
    required this.optionCount,
    required this.usedOnCount,
    required this.sold,
    required this.legacyPrivate,
    this.tillType,
  });

  factory ChoiceSummaryRow.fromJson(Map<String, Object?> j) => ChoiceSummaryRow(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    nameAr: j['name_ar'] as String?,
    kind: DraftKind.parse(j['kind']),
    template: j['template'] as String?,
    ownerItemId: j['owner_item_id'] as String?,
    isActive: j['is_active'] as bool? ?? true,
    effect: DraftEffect.parse(j['effect']),
    optionCount: (j['option_count'] as num?)?.toInt() ?? 0,
    usedOnCount: (j['used_on_count'] as num?)?.toInt() ?? 0,
    sold: j['sold'] as bool? ?? false,
    legacyPrivate: j['legacy_private'] as bool? ?? false,
    tillType: j['till_type'] as String?,
  );

  final String id;
  final String name;
  final String? nameAr;
  final DraftKind kind;
  final String? template;
  final String? ownerItemId;
  final bool isActive;
  final DraftEffect effect;
  final int optionCount;
  final int usedOnCount;
  final bool sold;
  final bool legacyPrivate;
  final String? tillType;
}

/// One entry of `GET /choice-templates`: a start, and whether it fits.
class TemplateOfferRow {
  const TemplateOfferRow({
    required this.key,
    required this.kind,
    required this.fits,
    this.reason,
    this.doc,
  });

  factory TemplateOfferRow.fromJson(Map<String, Object?> j) => TemplateOfferRow(
    key: j['key'] as String? ?? '',
    kind: DraftKind.parse(j['kind']),
    fits: j['fits'] as bool? ?? false,
    reason: j['reason'] as String?,
    doc: j['doc'] is Map ? ChoiceDraft.fromJson(_map(j['doc'])) : null,
  );

  /// `milk` | `beans` | `extras` | `sugar` | `espresso`.
  final String key;
  final DraftKind kind;
  final bool fits;

  /// Why it does not fit (`no_milk_category`, `drink_has_no_milk`…).
  final String? reason;

  /// The document it starts from, when it fits.
  final ChoiceDraft? doc;
}

class PreviewRowData {
  const PreviewRowData({
    this.optionId,
    required this.label,
    this.price,
    this.amount,
  });

  factory PreviewRowData.fromJson(Map<String, Object?> j) => PreviewRowData(
    optionId: j['option_id'] as String?,
    label: j['label'] as String? ?? '',
    price: (j['price'] as num?)?.toInt(),
    amount: (j['amount'] as num?)?.toDouble(),
  );

  final String? optionId;
  final String label;

  /// Piastres.
  final int? price;
  final double? amount;
}

class PreviewDialData {
  const PreviewDialData({
    required this.min,
    required this.max,
    required this.step,
    required this.start,
    this.unit,
    this.stops = const [],
  });

  factory PreviewDialData.fromJson(Map<String, Object?> j) => PreviewDialData(
    min: (j['min'] as num?)?.toDouble() ?? 0,
    max: (j['max'] as num?)?.toDouble() ?? 0,
    step: (j['step'] as num?)?.toDouble() ?? 1,
    start: (j['start'] as num?)?.toDouble() ?? 0,
    unit: j['unit'] as String?,
    stops: [for (final m in _maps(j['stops'])) DraftLevel.fromJson(m)],
  );

  final double min;
  final double max;
  final double step;
  final double start;
  final String? unit;
  final List<DraftLevel> stops;
}

class PreviewSheetData {
  const PreviewSheetData({
    required this.title,
    required this.caption,
    this.min,
    this.max,
    required this.required,
    this.rows = const [],
    this.dial,
  });

  factory PreviewSheetData.fromJson(Map<String, Object?> j) => PreviewSheetData(
    title: j['title'] as String? ?? '',
    caption: j['caption'] as String? ?? '',
    min: (j['min'] as num?)?.toInt(),
    max: (j['max'] as num?)?.toInt(),
    required: j['required'] as bool? ?? false,
    rows: [for (final m in _maps(j['rows'])) PreviewRowData.fromJson(m)],
    dial: j['dial'] is Map ? PreviewDialData.fromJson(_map(j['dial'])) : null,
  );

  final String title;

  /// A code (`pick_exactly_one`, `pick_between`, `amount_dial`…), worded as
  /// `choices.preview.caption.<code>`.
  final String caption;
  final int? min;
  final int? max;
  final bool required;
  final List<PreviewRowData> rows;
  final PreviewDialData? dial;
}

class StockSampleData {
  const StockSampleData({
    required this.itemName,
    this.sizeLabel,
    required this.ingredientName,
    required this.quantity,
    required this.unit,
  });

  factory StockSampleData.fromJson(Map<String, Object?> j) => StockSampleData(
    itemName: j['item_name'] as String? ?? '',
    sizeLabel: j['size_label'] as String?,
    ingredientName: j['ingredient_name'] as String? ?? '',
    quantity: (j['quantity'] as num?)?.toDouble() ?? 0,
    unit: j['unit'] as String? ?? '',
  );

  final String itemName;
  final String? sizeLabel;
  final String ingredientName;
  final double quantity;
  final String unit;
}

/// `POST /choices/preview`: the sheets, the problems, a stock sample.
class PreviewData {
  const PreviewData({
    required this.till,
    required this.storefront,
    this.receiptLines = const [],
    this.problems = const [],
    this.stockSample = const [],
  });

  factory PreviewData.fromJson(Map<String, Object?> j) {
    final sheets = _map(j['sheets']);
    return PreviewData(
      till: PreviewSheetData.fromJson(_map(sheets['till'])),
      storefront: PreviewSheetData.fromJson(_map(sheets['storefront'])),
      receiptLines: [
        if (sheets['receipt_lines'] is List)
          for (final e in sheets['receipt_lines']! as List) e.toString(),
      ],
      problems: problemsFrom(j['problems']),
      stockSample: [
        for (final m in _maps(j['stock_sample'])) StockSampleData.fromJson(m),
      ],
    );
  }

  final PreviewSheetData till;
  final PreviewSheetData storefront;
  final List<String> receiptLines;
  final List<DraftProblem> problems;
  final List<StockSampleData> stockSample;
}

/// A `problems` array as the server writes it.
List<DraftProblem> problemsFrom(Object? v) => [
  for (final m in _maps(v)) DraftProblem.fromJson(m),
];

/// The code of a 409 that says someone else saved first.
const String choiceChangedCode = 'CHOICE_CHANGED';

/// The code of a 422 carrying `vars.problems`.
const String choiceInvalidCode = 'CHOICE_INVALID';

/// The problems a refused save carries (`details.vars.problems`), or null
/// when [e] is not a `CHOICE_INVALID`.
List<DraftProblem>? invalidProblemsOf(Object? e) {
  if (e is! ApiException || e.code != choiceInvalidCode) return null;
  final details = e.details;
  if (details is! Map) return const [];
  return problemsFrom(_map(details['vars'])['problems']);
}

/// Whether [e] is the stale-revision refusal.
bool isChoiceChanged(Object? e) =>
    e is ApiException && e.code == choiceChangedCode;

/// Whether [e] says the server has no such route (an older backend).
bool isRouteMissing(Object? e) =>
    e is ApiException && (e.status == 404 || e.status == 405);
