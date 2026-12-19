/// Accounting's words and small pure helpers: dates as `YYYY-MM-DD`, the
/// period before a period, the labels codes read as and their tones.
///
/// Nothing here reads a provider: every function takes what it works on, so
/// the tests drive them directly.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AccountType, EntryKind, EntryStatus, SourceType, Subtype;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashTone;

/// One English default, with the words' key: `t.a('accounting.x.y', 'Words')`.
/// The tables carry every key; the default keeps a table that lacks one
/// readable.
extension AccountingWords on Translator {
  String a(
    String key,
    String english, {
    Map<String, Object?>? args,
    num? count,
  }) => call(key, defaultValue: english, args: args, count: count);
}

// ── Dates ──────────────────────────────────────────────────────────────────

/// `2026-12-05`.
String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The day of a `YYYY-MM-DD` (the first ten characters), at local midnight.
DateTime parseYmd(String s) {
  final p = s.substring(0, 10).split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// [n] days after (or before, when negative) the day [s].
String addDays(String s, int n) {
  final d = parseYmd(s);
  return ymd(DateTime(d.year, d.month, d.day + n));
}

/// Days from [a] to [b], both ends counted (the same day is 1).
int daysInclusive(String a, String b) {
  final x = parseYmd(a);
  final y = parseYmd(b);
  return DateTime.utc(
        y.year,
        y.month,
        y.day,
      ).difference(DateTime.utc(x.year, x.month, x.day)).inDays +
      1;
}

/// The period of the same length that ends the day before [from]: what a
/// P&L is compared with.
({String from, String to}) previousPeriod(String from, String to) {
  final days = daysInclusive(from, to);
  final end = addDays(from, -1);
  return (from: addDays(end, -(days - 1)), to: end);
}

/// The first day of the month of [today] (`YYYY-MM-DD`).
String monthStart(DateTime today) => ymd(DateTime(today.year, today.month, 1));

// ── Labels ─────────────────────────────────────────────────────────────────

String kindLabel(Translator t, EntryKind k) =>
    t.a('accounting.entryKinds.${k.value}', k.value);

String statusLabel(Translator t, EntryStatus s) =>
    t.a('accounting.entryStatuses.${s.value}', s.value);

String sourceLabel(Translator t, SourceType s) =>
    t.a('accounting.sourceTypes.${s.value}', s.value);

String accountTypeLabel(Translator t, AccountType a) =>
    t.a('accounting.accountTypes.${a.value}', a.value);

String subtypeLabel(Translator t, Subtype s) =>
    t.a('accounting.subtypes.${s.value}', s.value);

// ── Tones ──────────────────────────────────────────────────────────────────

DashTone statusTone(EntryStatus s) => switch (s) {
  EntryStatus.posted => DashTone.success,
  EntryStatus.reversed => DashTone.warning,
  _ => DashTone.neutral,
};

DashTone kindTone(EntryKind k) => switch (k) {
  EntryKind.adjustment => DashTone.accent,
  EntryKind.reversal => DashTone.warning,
  _ => DashTone.neutral,
};

// ── Rules the pages share ──────────────────────────────────────────────────

/// An entry the poster wrote from a document: it has no actions here.
bool isFromDocument(SourceType? source) =>
    source != null && source != SourceType.manual;

/// An entry a person wrote: manual or the opening balance.
bool isHandWritten(EntryKind kind) =>
    kind == EntryKind.manual || kind == EntryKind.opening;
