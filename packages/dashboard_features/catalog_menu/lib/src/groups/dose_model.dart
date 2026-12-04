/// The dose, as the dashboard edits it (the web's
/// `features/menu/groups/dose.ts`): a choice group whose one option is sold
/// in an amount the teller dials (a coffee dose in grams).
///
/// The RULE is madar-shared's (`madar_catalog::dose`); the server stores what
/// it reads (MadarRust `src/menu/dose.rs`). This is the editor's half and
/// nothing else: the form's shape, the checks the server makes
/// (`GroupAmount::validated`) said before the request, the exact bodies and
/// how an amount reads. Nothing here talks to the API.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show GroupAmount, ItemDoseInput;

import 'package:dashboard_core/dashboard_core.dart'
    show DashFormat, NumberOptions;

import '../shared/menu_text.dart';

/// The server's ceiling: a number a wheel can still be scrolled to.
const int maxDose = 100000;
const int maxUnitChars = 12;

/// How many decimal places a rule's amounts have: 0, or 1.
int amountPlaces(GroupAmount rule) => rule.decimals == 1 ? 1 : 0;

/// The rule as the group editor's form holds it: every number as typed.
class DoseDraft {
  DoseDraft({
    this.on = false,
    this.decimals = 0,
    this.min = '0',
    this.max = '',
    this.step = '1',
    this.start = '',
    this.unit = '',
  });

  /// "Sold as an amount".
  bool on;

  /// 0 (whole numbers) or 1 (one decimal).
  int decimals;
  String min;
  String max;
  String step;

  /// Where the dial starts (`default` on the wire).
  String start;
  String unit;
}

/// A number of a rule as its field shows it: "20" at whole numbers, "20.0"
/// and "17.5" at one decimal.
String _typed(double n, int places) =>
    places == 0 ? jsNumberText(n) : n.toStringAsFixed(places);

/// The form a stored rule opens with (`doseDraftOf`); off for a group that
/// is not a dose.
DoseDraft doseDraftOf(GroupAmount? rule) {
  if (rule == null) return DoseDraft();
  final places = amountPlaces(rule);
  return DoseDraft(
    on: true,
    decimals: places,
    min: _typed(rule.min ?? 0, places),
    max: _typed(rule.max, places),
    step: _typed(rule.step ?? 1, places),
    start: _typed(rule.default_, places),
    unit: rule.unit ?? '',
  );
}

/// What was typed, as a number; null when blank or not a number.
double? _number(String text) {
  final s = text.trim();
  if (s.isEmpty) return null;
  final n = double.tryParse(s);
  return n != null && n.isFinite ? n : null;
}

/// [n] has no more than [places] decimal places (float noise forgiven).
bool _fits(double n, int places) {
  final scaled = n * (places == 1 ? 10 : 1);
  return (scaled - scaled.roundToDouble()).abs() < 1e-6;
}

/// The rule's validation words (`DoseMessages`).
class DoseMessages {
  const DoseMessages({
    required this.required,
    required this.whole,
    required this.oneDecimal,
    required this.minAtLeastZero,
    required this.maxAtLeastMin,
    required this.maxTooLarge,
    required this.stepAboveZero,
    required this.defaultInRange,
    required this.unitTooLong,
    required this.swaps,
  });

  final String required;
  final String whole;
  final String oneDecimal;
  final String minAtLeastZero;
  final String maxAtLeastMin;
  final String maxTooLarge;
  final String stepAboveZero;
  final String defaultInRange;
  final String unitTooLong;

  /// A swap group cannot be a dose (the server's 409 `DOSE_GROUP_SWAPS`).
  final String swaps;
}

/// What the checks say when a caller gives them no words.
const DoseMessages doseMessagesPlain = DoseMessages(
  required: 'Enter a number',
  whole: 'Whole numbers only',
  oneDecimal: 'One decimal place at most',
  minAtLeastZero: '0 or more',
  maxAtLeastMin: 'Must be at least the least',
  maxTooLarge: 'Too large',
  stepAboveZero: 'Must be above 0',
  defaultInRange: 'Must be inside the range',
  unitTooLong: '12 characters at most',
  swaps: 'A group that swaps an ingredient cannot be sold as an amount',
);

/// The message paths [validateDose] reports.
abstract final class DoseField {
  static const String on = 'amount.on';
  static const String min = 'amount.min';
  static const String max = 'amount.max';
  static const String step = 'amount.step';
  static const String start = 'amount.default';
  static const String unit = 'amount.unit';
}

/// The rule's messages (`makeDoseSchema`): off, it asks nothing; on, it
/// holds what the server holds: every number present and with no more places
/// than `decimals`, least ≥ 0, most ≥ least, step above 0, the start inside
/// the range, a short unit word. [swaps] = the group swaps an ingredient.
Map<String, String> validateDose(
  DoseDraft d,
  DoseMessages m, {
  required bool swaps,
}) {
  final errors = <String, String>{};
  if (!d.on) return errors;
  if (swaps) errors[DoseField.on] = m.swaps;
  final typed = {
    DoseField.min: d.min,
    DoseField.max: d.max,
    DoseField.step: d.step,
    DoseField.start: d.start,
  };
  final numbers = <String, double>{};
  for (final MapEntry(key: field, value: text) in typed.entries) {
    final n = _number(text);
    if (n == null) {
      errors[field] = m.required;
    } else if (!_fits(n, d.decimals)) {
      errors[field] = d.decimals == 0 ? m.whole : m.oneDecimal;
    } else {
      numbers[field] = n;
    }
  }
  if (d.unit.trim().runes.length > maxUnitChars) {
    errors[DoseField.unit] = m.unitTooLong;
  }
  if (numbers.length < typed.length) return errors;
  final min = numbers[DoseField.min]!;
  final max = numbers[DoseField.max]!;
  final step = numbers[DoseField.step]!;
  final start = numbers[DoseField.start]!;
  if (min < 0) {
    errors[DoseField.min] = m.minAtLeastZero;
  } else if (max < min) {
    errors[DoseField.max] = m.maxAtLeastMin;
  } else if (max > maxDose) {
    errors[DoseField.max] = m.maxTooLarge;
  } else if (step <= 0) {
    errors[DoseField.step] = m.stepAboveZero;
  } else if (start < min || start > max) {
    errors[DoseField.start] = m.defaultInRange;
  }
  return errors;
}

/// The `PUT /modifier-groups/{gid}/amount` body of a VALID draft.
GroupAmount doseBody(DoseDraft d) {
  final unit = d.unit.trim();
  return GroupAmount(
    min: _number(d.min) ?? 0,
    max: _number(d.max) ?? 0,
    step: _number(d.step) ?? 1,
    default_: _number(d.start) ?? 0,
    decimals: d.decimals,
    unit: unit.isEmpty ? null : unit,
  );
}

/// Two rules that say the same thing (a stored one may leave out what
/// defaults).
bool sameRule(GroupAmount a, GroupAmount b) =>
    (a.min ?? 0) == (b.min ?? 0) &&
    a.max == b.max &&
    (a.step ?? 1) == (b.step ?? 1) &&
    a.default_ == b.default_ &&
    amountPlaces(a) == amountPlaces(b) &&
    (a.unit ?? '') == (b.unit ?? '');

/// An amount for reading at [places] decimals, in the app's language (the
/// page passes `Format.fmtNumber` with both fraction limits at [places]).
typedef AmountText = String Function(num n, int places);

/// "0–20 g": the rule's range and its unit word, for the quiet label on a
/// dose group.
String doseRange(GroupAmount rule, AmountText text) {
  final places = amountPlaces(rule);
  final range = '${text(rule.min ?? 0, places)}–${text(rule.max, places)}';
  final unit = (rule.unit ?? '').trim();
  return unit.isEmpty ? range : '$range $unit';
}

/// How many live options a dose group has.
enum DoseOptions { none, one, many }

/// A dose sells ONE option (the rule's `option_of`: the first live one).
/// With none there is nothing to sell or deduct; with more, only the first
/// is sold.
DoseOptions doseOptionState(Iterable<bool> active) {
  final live = active.where((a) => a).length;
  return live == 0
      ? DoseOptions.none
      : live == 1
      ? DoseOptions.one
      : DoseOptions.many;
}

// ── Where the dial starts, and how far it goes, for each size of an item ──

/// The per-size block's words (`BySizeMessages`).
class BySizeMessages {
  const BySizeMessages({
    required this.required,
    required this.whole,
    required this.oneDecimal,
    required this.range,
    this.startAboveMost = 'Starts above the most this size may be',
  });

  final String required;
  final String whole;
  final String oneDecimal;
  final String range;

  /// A size starts (at its own amount, else the group's default) above its
  /// own most.
  final String startAboveMost;
}

/// What one typed number of a size says against the rule; null when it
/// holds (or is blank).
String? _sizeNumberError(GroupAmount rule, String text, BySizeMessages m) {
  if (text.trim().isEmpty) return null;
  final places = amountPlaces(rule);
  final n = _number(text);
  if (n == null) return m.required;
  if (n < (rule.min ?? 0) || n > rule.max) return m.range;
  if (!_fits(n, places)) return places == 0 ? m.whole : m.oneDecimal;
  return null;
}

/// The size of row [i] starts above its own most: both numbers hold on
/// their own, and the start (its own, else the group's default) is the
/// higher. [most] is each row's "up to" as typed, in the rows' order.
bool _startsAboveMost(
  GroupAmount rule,
  List<(String, String)> rows,
  List<String> most,
  BySizeMessages m,
  int i,
) {
  if (i >= most.length) return false;
  final ceiling = _number(most[i]);
  if (ceiling == null) return false;
  if (_sizeNumberError(rule, most[i], m) != null ||
      _sizeNumberError(rule, rows[i].$2, m) != null) {
    return false;
  }
  return (_number(rows[i].$2) ?? rule.default_) > ceiling;
}

/// The messages of the per-size rows' STARTING amounts, by row index
/// (`makeBySizeSchema`). A row is `(size label, amount as typed)`; a blank
/// amount = the size starts at the group's default and is never an error.
/// With [most] (each row's "up to" as typed), a size that has a start of its
/// own above its most says so here.
Map<int, String> validateBySize(
  GroupAmount rule,
  List<(String, String)> rows,
  BySizeMessages m, {
  List<String> most = const [],
}) {
  final errors = <int, String>{};
  for (final (i, (_, text)) in rows.indexed) {
    final error = _sizeNumberError(rule, text, m);
    if (error != null) {
      errors[i] = error;
    } else if (text.trim().isNotEmpty &&
        _startsAboveMost(rule, rows, most, m, i)) {
      errors[i] = m.startAboveMost;
    }
  }
  return errors;
}

/// The messages of the per-size rows' MOST ("up to"), by row index: what the
/// server checks, said first. A blank most = the size goes up to the group's
/// max and is never an error; a most is inside the rule's range and
/// precision; and a size with no start of its own (it starts at the group's
/// default) whose most is under that default says so here.
Map<int, String> validateMostBySize(
  GroupAmount rule,
  List<(String, String)> rows,
  List<String> most,
  BySizeMessages m,
) {
  final errors = <int, String>{};
  for (final (i, text) in most.indexed) {
    final error = _sizeNumberError(rule, text, m);
    if (error != null) {
      errors[i] = error;
    } else if (rows[i].$2.trim().isEmpty &&
        _startsAboveMost(rule, rows, most, m, i)) {
      errors[i] = m.startAboveMost;
    }
  }
  return errors;
}

/// The `PUT /menu-items/{id}/doses/{gid}` body: only the sizes that have a
/// value. With [most] (each row's "up to" as typed, in the rows' order) the
/// body also carries `max_by_size`, which REPLACES the stored ceilings (an
/// empty map clears them); without it the server keeps what it holds.
ItemDoseInput bySizeBody(List<(String, String)> rows, {List<String>? most}) =>
    ItemDoseInput(
      bySize: {for (final (label, text) in rows) label: ?_number(text)},
      maxBySize: most == null
          ? null
          : {
              for (final (i, (label, _)) in rows.indexed)
                if (i < most.length) label: ?_number(most[i]),
            },
    );

/// `fmtAmount`: an amount for reading, as the rule's precision says: "18" at
/// whole numbers; "17.5" and "18.0" at one decimal.
AmountText amountText(DashFormat fmt) =>
    (n, places) => fmt.fmtNumber(
      n,
      NumberOptions(
        minimumFractionDigits: places,
        maximumFractionDigits: places,
      ),
    );
