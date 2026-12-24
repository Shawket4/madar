/// Small text and number rules the menu pages share, ported from the web:
/// `features/menu/util.ts` (`ONE_SIZE`, `arOf`), `lib/translation.ts`
/// (`getTranslatedName`), the add-on type humaniser of the item dialog and the
/// studio modifiers, the unit words (`units.*`) and the quantity rules of the
/// recipe grids (`grid-model.ts`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show dashParseNumber;
import 'package:rust_bridge_dashboard/rules.dart' as rules;

/// The label of the single size that carries a simple item's price (the web's
/// `ONE_SIZE`). An item with exactly this one size reads as "one price": the
/// label is never shown to anyone.
const String oneSize = 'one_size';

/// The ingredient units the recipe editors offer, in the web's order.
const List<String> ingredientUnits = ['g', 'kg', 'ml', 'l', 'pcs'];

/// `arOf`: the Arabic text of a `*_translations` object, else `''`.
String arOf(Object? translations) {
  if (translations is Map) {
    final v = translations['ar'];
    if (v is String) return v;
  }
  return '';
}

/// `getTranslatedName`: the Arabic name when the UI is Arabic and the
/// translations carry an Arabic string, else [name] (the web returns the
/// Arabic value as soon as it is a string).
String translatedName(String name, Object? translations, String lang) {
  if (lang.startsWith('ar') && translations is Map) {
    final v = translations['ar'];
    if (v is String) return v;
  }
  return name;
}

/// The add-on type as words: a trailing `_type` dropped, `_` to spaces, each
/// word capitalised (`milk_type` -> `Milk`, `extra_shot` -> `Extra Shot`).
String humanizeAddonType(String type) {
  final base = type.endsWith('_type')
      ? type.substring(0, type.length - '_type'.length)
      : type;
  return base
      .replaceAll('_', ' ')
      .replaceAllMapped(RegExp(r'\b\w'), (m) => m[0]!.toUpperCase());
}

/// The unit word (`t('units.<unit>', unit)`): g / kg / ml / L / pcs, and
/// جم / كجم / مل / لتر / قطعة in Arabic.
String unitWord(Translator t, String unit) =>
    t('units.$unit', defaultValue: unit);

/// A size's column or pill label: the `one_size` sentinel reads [oneSizeText]
/// (the caller's word: "One size" in the recipe builder, "Price" in the grid).
String sizeLabelText(String label, String oneSizeText) =>
    label == oneSize ? oneSizeText : label;

/// The number in [text], read as the rest of the dashboard reads a typed one
/// ([dashParseNumber]); NaN when blank or not a number.
double typedNumber(String text) => dashParseNumber(text) ?? double.nan;

/// JavaScript's `Math.round` (halves round up, towards +infinity).
int jsRound(num v) => (v + 0.5).floor();

/// JavaScript's `String(n)` for the numbers these editors produce: integral
/// values without a fraction (`180`, not `180.0`).
String jsNumberText(num n) {
  if (n is int) return n.toString();
  if (n.isFinite && n == n.truncateToDouble() && n.abs() < 1e21) {
    return n.toInt().toString();
  }
  return n.toString();
}

/// `fmtQty`: rounded to the 3 decimals the quantity inputs accept
/// (madar-units' `scale_qty` × 1 through the core: half away from zero).
String fmtQty(num q) =>
    jsNumberText(rules.scaleQty(qty: q.toDouble(), factor: 1));

/// A price typed in pounds as the editors show it: an integer, or up to two
/// decimals with trailing zeros trimmed (`45`, `12.5`). Used for placeholders
/// and seeded price boxes (`piastres / 100`).
String egpText(num piastres) => jsNumberText(piastres / 100);
