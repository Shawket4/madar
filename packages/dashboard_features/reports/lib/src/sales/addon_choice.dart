/// The add-on report by CHOICE (Release C.1, C9; web `addon-choice.ts`): the
/// server tags an add-on row with the choice (modifier group) it was sold
/// under and, for a dose, the total amount dialled. The pure half: grouping
/// key and label, the amount text, the choice-grouped order.
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart' show AddonSalesRow;
import 'package:dashboard_core/dashboard_core.dart';

import '../shared/report_shared.dart';
import '../frame/support.dart';

/// A row's grouping key: its choice, else its type (a name-only row).
String opsChoiceKey(AddonSalesRow r) =>
    r.groupId != null ? 'g:${r.groupId}' : 't:${r.addonType}';

/// "milk_type" as words ("Milk") when the app has no translation for it.
String _humanizeType(String type) {
  final base = type.endsWith('_type')
      ? type.substring(0, type.length - '_type'.length)
      : type;
  return base
      .replaceAll('_', ' ')
      .replaceAllMapped(RegExp(r'\b\w'), (m) => m[0]!.toUpperCase());
}

/// The choice's name (its Arabic name on Arabic), else the type's label.
String opsChoiceLabel(Translator t, AddonSalesRow r, String lang) {
  final g = r.groupName;
  if (r.groupId != null && g != null && g.isNotEmpty) {
    return translatedName(g, r.groupNameTranslations, lang);
  }
  final key = 'menu.addonTypes.${r.addonType}';
  return t.exists(key) ? t(key) : _humanizeType(r.addonType);
}

/// The amount a dose row used (ticks ÷ 10^decimals); null for any other row.
double? opsDoseAmount(AddonSalesRow r) {
  final ticks = r.doseTicks;
  if (ticks == null) return null;
  return ticks / math.pow(10, math.max(0, r.doseDecimals ?? 0));
}

String _unitOf(AddonSalesRow r, String lang) {
  final ar = r.doseUnitAr;
  if (lang.startsWith('ar') && ar != null && ar.isNotEmpty) return ar;
  return r.doseUnit ?? '';
}

/// "1,240.5 g" in the app's number format (the Arabic unit on Arabic); ''
/// for a row that is not a dose.
String opsDoseText(DashFormat f, AddonSalesRow r, String lang) {
  final amount = opsDoseAmount(r);
  if (amount == null) return '';
  final dp = math.max(0, r.doseDecimals ?? 0);
  final num_ = fmtNum(f, amount, maxDp: dp);
  final unit = _unitOf(r, lang);
  return unit.isEmpty ? num_ : '$num_ $unit';
}

/// The export's amount: plain digits, no grouping ("1240.5 g"); '' for a
/// non-dose row.
String opsDoseExportText(AddonSalesRow r, String lang) {
  final amount = opsDoseAmount(r);
  if (amount == null) return '';
  final dp = math.max(0, r.doseDecimals ?? 0);
  var s = amount.toStringAsFixed(dp);
  if (dp > 0) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  final unit = _unitOf(r, lang);
  return unit.isEmpty ? s : '$s $unit';
}

/// The rows with each choice together (choices A to Z by their label, the
/// server's order kept inside a choice).
List<AddonSalesRow> opsGroupByChoice(
  Translator t,
  List<AddonSalesRow> rows,
  String lang,
) {
  final labels = {
    for (final r in rows) opsChoiceKey(r): opsChoiceLabel(t, r, lang),
  };
  final keys = labels.keys.toList()
    ..sort(
      (a, b) => labels[a]!.toLowerCase().compareTo(labels[b]!.toLowerCase()),
    );
  return [
    for (final k in keys)
      for (final r in rows)
        if (opsChoiceKey(r) == k) r,
  ];
}

/// Whether any row is a dose (the Amount column shows only then).
bool opsHasDose(List<AddonSalesRow> rows) =>
    rows.any((r) => r.doseTicks != null);

/// One add-on row's id: its option, choice and recorded name.
String opsAddonRowKey(AddonSalesRow r) =>
    '${r.addonItemId}|${r.groupId ?? ''}|${r.addonName}';
