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
    show DoseStop, GroupAmount, ItemDoseInput;

import 'package:dashboard_core/dashboard_core.dart'
    show DashFormat, NumberOptions, ltr;
import 'package:flutter/foundation.dart' show Key, UniqueKey, immutable;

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
    this.unitAr = '',
    this.optional = false,
    List<StopDraft>? stops,
  }) : stops = stops ?? [];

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

  /// The unit's Arabic word ("معلقة"): Arabic lines read it in place of
  /// [unit]. Empty = [unit] in every language.
  String unitAr;

  /// An OPTIONAL dose (sugar in a Turkish coffee): untouched sells none,
  /// not the starting amount.
  bool optional;

  /// The organisation's named stops on the dial.
  List<StopDraft> stops;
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
    unitAr: rule.unitAr ?? '',
    optional: rule.optional ?? false,
    stops: stopDraftsOf(rule.stops ?? const [], places),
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
  static const String unitAr = 'amount.unit_ar';
}

/// The rule's messages (`makeDoseSchema`): off, it asks nothing; on, it
/// holds what the server holds: every number present and with no more places
/// than `decimals`, least ≥ 0, most ≥ least, step above 0, the start inside
/// the range, a short unit word (its Arabic word too). [swaps] = the group
/// swaps an ingredient.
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
  if (d.unitAr.trim().runes.length > maxUnitChars) {
    errors[DoseField.unitAr] = m.unitTooLong;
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

/// The `PUT /modifier-groups/{gid}/amount` body of a VALID draft. With
/// [namedStops] false (a server from before named stops, see
/// [serverNamesStops]) the Arabic unit word, `optional` and `stops` are left
/// out: that server would drop them and answer "saved".
GroupAmount doseBody(DoseDraft d, {bool namedStops = true}) {
  final unit = d.unit.trim();
  return GroupAmount(
    min: _number(d.min) ?? 0,
    max: _number(d.max) ?? 0,
    step: _number(d.step) ?? 1,
    default_: _number(d.start) ?? 0,
    decimals: d.decimals,
    unit: unit.isEmpty ? null : unit,
    // Always sent, like the two below: this editor shows it, so what it
    // shows is what is stored (`""` clears the Arabic word).
    unitAr: namedStops ? d.unitAr.trim() : null,
    // Always sent: this editor shows both, so what it shows is what is
    // stored (`[]` clears the organisation's stops).
    optional: namedStops ? d.optional : null,
    stops: namedStops ? stopsBody(d.stops) : null,
  );
}

/// Whether the server knows named stops, the optional dose and the unit's
/// Arabic word (review S1: this dashboard may ship before its backend). A
/// stored rule says so itself: such a server always answers its `stops`.
/// For a group that is not a dose yet, [presetsRead] says whether
/// `GET /dose-presets` answered (an older server has no such route: 404).
/// Until it has, the controls wait and nothing new is sent.
bool serverNamesStops(GroupAmount? stored, {required bool presetsRead}) =>
    stored != null ? stored.stops != null : presetsRead;

/// Two rules that say the same thing (a stored one may leave out what
/// defaults; stops in any order).
bool sameRule(GroupAmount a, GroupAmount b) =>
    (a.min ?? 0) == (b.min ?? 0) &&
    a.max == b.max &&
    (a.step ?? 1) == (b.step ?? 1) &&
    a.default_ == b.default_ &&
    amountPlaces(a) == amountPlaces(b) &&
    (a.unit ?? '') == (b.unit ?? '') &&
    (a.unitAr ?? '') == (b.unitAr ?? '') &&
    (a.optional ?? false) == (b.optional ?? false) &&
    sameStops(a.stops ?? const [], b.stops ?? const []);

/// The form a preset (`GET /dose-presets`, the standard sugar levels) fills
/// [d] with: its whole rule, optional and stops. Nothing is saved until the
/// group is; every field stays editable.
void applyPreset(DoseDraft d, GroupAmount preset) {
  final p = doseDraftOf(preset);
  d
    ..decimals = p.decimals
    ..min = p.min
    ..max = p.max
    ..step = p.step
    ..start = p.start
    ..unit = p.unit
    ..unitAr = p.unitAr
    ..optional = p.optional
    ..stops = p.stops;
}

/// The unit words the sugar preset fits (teaspoons).
const _teaspoonWords = {'tsp', 'teaspoon', 'معلقة', 'ملعقة'};

/// Whether the standard-sugar preset is offered: on a NEW dose (none stored
/// yet), or one whose unit ([unit] or its Arabic word [unitAr]) is a
/// teaspoon. On an Espresso dose in grams it only gets in the way.
bool sugarPresetOffered({
  required bool isNew,
  required String unit,
  String unitAr = '',
}) =>
    isNew ||
    _teaspoonWords.contains(unit.trim().toLowerCase()) ||
    _teaspoonWords.contains(unitAr.trim().toLowerCase());

/// An optional dose opening above zero: an older till rings the starting
/// amount on a line whose dial was not touched (it knows no "optional").
/// Said, never refused.
bool optionalOpensAboveZero(DoseDraft d) =>
    d.on && d.optional && (_number(d.start) ?? 0) != 0;

/// An amount for reading at [places] decimals, in the app's language (the
/// page passes `Format.fmtNumber` with both fraction limits at [places]).
typedef AmountText = String Function(num n, int places);

/// The unit word read in [lang] (`dose::unit_in`): the Arabic word in Arabic
/// when there is one, else the unit word (every language); '' for none.
String unitIn(String unit, String unitAr, String lang) {
  final own = unit.trim();
  final arabic = unitAr.trim();
  return lang.toLowerCase().startsWith('ar') && arabic.isNotEmpty
      ? arabic
      : own;
}

/// A stored rule's unit word in [lang] ([unitIn]).
String ruleUnitIn(GroupAmount rule, String lang) =>
    unitIn(rule.unit ?? '', rule.unitAr ?? '', lang);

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

// ── Named stops on the dial: Sada at 0, Mazboot at 1 tsp ──────────────────
//
// madar-shared's `madar_catalog::dose::{fits, stops_problem}` is the rule;
// the server checks it on every save (400 `DOSE_STOP_INVALID`). These are
// the same checks said before the request, in the person's words. Three
// levels hold a list (the organisation's on the group, a branch's, a
// drink's); the most specific wins and replaces the whole list.

/// The most stops one dial may name (`MOST_STOPS`).
const int mostStops = 12;

/// The longest a stop's name may be, in characters (`LONGEST_STOP_LABEL`).
const int longestStopLabel = 40;

/// One named stop as an editor holds it: every field as typed. [key] keeps
/// a row's fields with it when a row above is removed.
@immutable
class StopDraft {
  StopDraft({Key? key, this.label = '', this.labelAr = '', this.amount = ''})
    : key = key ?? UniqueKey();

  final Key key;
  final String label;
  final String labelAr;

  /// The amount as typed, in the dial's units ("0.5").
  final String amount;

  StopDraft copyWith({String? label, String? labelAr, String? amount}) =>
      StopDraft(
        key: key,
        label: label ?? this.label,
        labelAr: labelAr ?? this.labelAr,
        amount: amount ?? this.amount,
      );
}

/// A stored list as an editor opens it, least first, each amount as its
/// field shows it at [places] decimals.
List<StopDraft> stopDraftsOf(Iterable<DoseStop> stops, int places) => [
  for (final s in [...stops]..sort((a, b) => a.amount.compareTo(b.amount)))
    StopDraft(
      label: s.label,
      labelAr: s.labelAr ?? '',
      amount: _typed(s.amount, places),
    ),
];

/// The list as the API takes it (a level's `stops`, or the rule's): names
/// trimmed, an empty Arabic name left out, least first. Only for a list
/// [validateStops] passed.
List<DoseStop> stopsBody(List<StopDraft> stops) {
  final out = [
    for (final s in stops)
      DoseStop(
        label: s.label.trim(),
        labelAr: s.labelAr.trim().isEmpty ? null : s.labelAr.trim(),
        amount: _number(s.amount) ?? 0,
      ),
  ]..sort((a, b) => a.amount.compareTo(b.amount));
  return out;
}

/// Two lists naming the same stops, in any order.
bool sameStops(List<DoseStop> a, List<DoseStop> b) {
  if (a.length != b.length) return false;
  int byAmount(DoseStop x, DoseStop y) => x.amount.compareTo(y.amount);
  final x = [...a]..sort(byAmount);
  final y = [...b]..sort(byAmount);
  for (var i = 0; i < x.length; i++) {
    if (x[i].label != y[i].label ||
        (x[i].labelAr ?? '') != (y[i].labelAr ?? '') ||
        x[i].amount != y[i].amount) {
      return false;
    }
  }
  return true;
}

/// A dial in ticks (`amount × 10^decimals`), as madar-shared counts it.
@immutable
class Dial {
  const Dial({
    required this.decimals,
    required this.min,
    required this.max,
    required this.step,
  });

  final int decimals;
  final int min;
  final int max;
  final int step;

  /// [ticks] as a number a person reads.
  double amountOf(int ticks) => ticks / _scale(decimals);
}

int _scale(int decimals) => decimals == 1 ? 10 : 1;

/// `exact_ticks`: [n] in ticks when it has no more decimal places than
/// [decimals] (float noise forgiven), else null.
int? exactTicks(int decimals, double n) {
  if (!n.isFinite) return null;
  final scaled = n * _scale(decimals);
  final ticks = scaled.round();
  return (scaled - ticks).abs() < 1e-6 ? ticks : null;
}

/// A stored rule's dial.
Dial dialOf(GroupAmount rule) {
  final places = amountPlaces(rule);
  int t(double n) => exactTicks(places, n) ?? (n * _scale(places)).round();
  return Dial(
    decimals: places,
    min: t(rule.min ?? 0),
    max: t(rule.max),
    step: t(rule.step ?? 1),
  );
}

/// The dial the group editor's form describes; null while its numbers do
/// not hold together (their own messages show, and stops wait for them).
Dial? dialOfDraft(DoseDraft d) {
  if (!d.on) return null;
  final rule = validateDose(d, doseMessagesPlain, swaps: false);
  if (rule.keys.any((k) => k != DoseField.unit && k != DoseField.unitAr)) {
    return null;
  }
  return dialOf(doseBody(d));
}

/// `dose::fits`: [ticks] is an amount the dial can rest on, inside the range
/// and on the step counted from the least.
bool dialFits(Dial dial, int ticks) {
  final step = dial.step < 1 ? 1 : dial.step;
  return ticks >= dial.min &&
      ticks <= dial.max &&
      (ticks - dial.min) % step == 0;
}

/// The stops editor's words. [range] and [step] name the dial's numbers
/// (the caller formats them).
class StopMessages {
  const StopMessages({
    required this.required,
    required this.name,
    required this.tooLong,
    required this.range,
    required this.step,
    required this.duplicate,
    required this.tooMany,
  });

  final String required;
  final String name;
  final String tooLong;
  final String range;
  final String step;
  final String duplicate;
  final String tooMany;
}

/// What the stop checks say when a caller gives them no words.
StopMessages stopMessagesPlain(Dial? dial) => const StopMessages(
  required: 'Enter a number',
  name: 'Each stop needs a name',
  tooLong: '40 characters at most',
  range: 'Outside the range',
  step: 'Off the step',
  duplicate: 'Another stop is on this amount',
  tooMany: 'At most 12 named stops',
);

/// The message paths [validateStops] reports.
abstract final class StopField {
  /// The list as a whole (too many).
  static const String list = 'stops';
  static String label(int i) => 'stops.$i.label';
  static String labelAr(int i) => 'stops.$i.label_ar';
  static String amount(int i) => 'stops.$i.amount';
}

/// The list's messages (`stops_problem`, field by field): at most
/// [mostStops]; each named, in at most [longestStopLabel] characters (the
/// Arabic name too); each amount a number inside the dial's range and on its
/// step (a finer amount than the dial's decimals is off its step); no two on
/// one amount. With no [dial] (the rule itself is still wrong) only the names
/// and the numbers are checked.
Map<String, String> validateStops(
  Dial? dial,
  List<StopDraft> stops,
  StopMessages m,
) {
  final errors = <String, String>{};
  if (stops.length > mostStops) errors[StopField.list] = m.tooMany;
  final seen = <int>{};
  for (final (i, s) in stops.indexed) {
    final label = s.label.trim();
    if (label.isEmpty) {
      errors[StopField.label(i)] = m.name;
    } else if (label.runes.length > longestStopLabel) {
      errors[StopField.label(i)] = m.tooLong;
    }
    if (s.labelAr.trim().runes.length > longestStopLabel) {
      errors[StopField.labelAr(i)] = m.tooLong;
    }
    final n = _number(s.amount);
    if (n == null) {
      errors[StopField.amount(i)] = m.required;
      continue;
    }
    if (dial == null) continue;
    final ticks = exactTicks(dial.decimals, n);
    if (n < dial.amountOf(dial.min) || n > dial.amountOf(dial.max)) {
      errors[StopField.amount(i)] = m.range;
    } else if (ticks == null || !dialFits(dial, ticks)) {
      errors[StopField.amount(i)] = m.step;
    } else if (!seen.add(ticks)) {
      errors[StopField.amount(i)] = m.duplicate;
    }
  }
  return errors;
}

/// Where a level's list comes from (`stops_source`), as an i18n key:
/// "This drink", "This branch", "From the organisation", "No named stops".
String stopsSourceKey(String source) => switch (source) {
  'drink' => 'menu.dose.stops.fromDrink',
  'branch' => 'menu.dose.stops.fromBranch',
  'organisation' => 'menu.dose.stops.fromOrg',
  _ => 'menu.dose.stops.none',
};

/// "Mazboot · 1 tsp" (the Arabic name, and the unit's Arabic word, in Arabic
/// when there is one), for a stop read rather than edited. An amount with a
/// Latin unit word stays left to right ("1.0 tsp"); with the Arabic word it
/// reads right to left ("1.0 معلقة"), only the number kept whole.
String stopText(DoseStop s, GroupAmount rule, AmountText text, String lang) {
  final ar = (s.labelAr ?? '').trim();
  final name = lang == 'ar' && ar.isNotEmpty ? ar : s.label;
  final unit = ruleUnitIn(rule, lang);
  final amount = text(s.amount, amountPlaces(rule));
  final arabicWord =
      unit.isNotEmpty && unit == unitIn('', rule.unitAr ?? '', lang);
  if (arabicWord) return '$name · ${ltr(amount)} $unit';
  return '$name · ${ltr(unit.isEmpty ? amount : '$amount $unit')}';
}
