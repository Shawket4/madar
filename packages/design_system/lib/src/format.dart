/// Display formats — money, elapsed time, a row's timestamp, bidi isolation.
///
/// THE RULES LIVE IN THE CORE. `rust-core/crates/madar-core/src/display.rs` is
/// the source of truth and is exposed on the bridge (`bridge.formatMoney`,
/// `bridge.formatElapsed`, `bridge.formatStamp`,
/// `bridge.currencyLabel`). This file is the kit's SYNCHRONOUS MIRROR of those
/// rules, for the places that cannot cross the bridge: a `Text` inside the
/// kit, a 200-row table's cells. It is not a second opinion — both suites read
/// `docs/design/format_fixtures.json`, and a rule that drifts on either side
/// fails a test on that side.
///
/// Figures are Western digits in both languages (see `MadarType`'s note); only
/// the words and their order change in Arabic. See docs/design/SPEC.md §9.
library;

import 'package:flutter/widgets.dart';

abstract final class MadarFormat {
  /// U+2212 MINUS SIGN — the width of `+`, never a hyphen.
  static const String minus = '\u2212';

  /// U+2066 LEFT-TO-RIGHT ISOLATE.
  static const String lri = '\u2066';

  /// U+2069 POP DIRECTIONAL ISOLATE.
  static const String pdi = '\u2069';

  /// Whether [s] holds any Arabic. The PDF engine joins and orders Arabic
  /// letters only in a text whose own direction is right to left, whatever
  /// the page's language: a typed name or note takes its direction from this.
  static bool hasArabic(String s) => _arabic.hasMatch(s);
  static final RegExp _arabic = RegExp('[\u0600-\u06FF]');

  /// [s] wrapped in an LTR isolate — a figure, a ref, a phone number dropped
  /// into a sentence that may be Arabic. The isolate keeps the figure's own
  /// order AND stops it from reordering the words around it (the
  /// "المبيعات 42 ·" bug).
  static String ltr(String s) => '$lri$s$pdi';

  /// "2×" before the thing counted. Only the number is an island: the sign
  /// stays between it and the name, whichever way the line runs.
  static String times(int count) => '${ltr('$count')}×';

  /// U+2068 FIRST STRONG ISOLATE.
  static const String fsi = '\u2068';

  /// [s] isolated in its OWN direction — for a stamp (`12 سبتمبر · 18:02`
  /// / `Sep 12 · 18:02`) dropped into a sentence. Never [ltr] a stamp: an
  /// LTR isolate flips an Arabic stamp into "سبتمبر 12".
  static String isolate(String s) => '$fsi$s$pdi';

  /// Whether [locale] (`ar`, `ar-EG`, `ar_EG`) is Arabic.
  static bool isArabic(String locale) =>
      locale.split(RegExp('[-_]')).first.toLowerCase() == 'ar';

  /// The language the kit formats in for [context]: the app's [Locale] when
  /// one is installed, else English.
  static String localeOf(BuildContext context) =>
      Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';

  /// `123450` → `1,234.50`. Grouped with `,`, two decimals, no sign.
  static String groupAmount(int minor) {
    final abs = minor.abs();
    final whole = (abs ~/ 100).toString();
    final out = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) out.write(',');
      out.write(whole[i]);
    }
    out
      ..write('.')
      ..write((abs % 100).toString().padLeft(2, '0'));
    return out.toString();
  }

  /// `EGP` in English, `ج.م` in Arabic; an unknown code stays the code.
  static String currencyLabel(String code, {String locale = 'en'}) {
    final upper = code.trim().toUpperCase();
    if (!isArabic(locale)) return upper;
    return _arCurrency[upper] ?? upper;
  }

  static const Map<String, String> _arCurrency = {
    'EGP': 'ج.م',
    'SAR': 'ر.س',
    'AED': 'د.إ',
    'KWD': 'د.ك',
    'QAR': 'ر.ق',
    'BHD': 'د.ب',
    'OMR': 'ر.ع',
    'JOD': 'د.أ',
  };

  /// THE money string.
  ///
  /// * English: `EGP 1,234.50` · `−EGP 50.00` · `+EGP 20.00`.
  /// * Arabic: `<LRI>1,234.50<PDI> ج.م` — the signed figure isolated LTR, the label
  ///   after it. Lay an Arabic money string out in the ambient (RTL)
  ///   direction; the isolate already protects the figure.
  ///
  /// [signed] prefixes `+` on a positive amount (a ledger line). Zero is
  /// never signed. An empty [currency] drops the label.
  static String money(
    int minor, {
    String currency = '',
    String locale = 'en',
    bool signed = false,
  }) {
    final sign = minor < 0 ? minus : (signed && minor > 0 ? '+' : '');
    final amount = groupAmount(minor);
    final label = currencyLabel(currency, locale: locale);
    if (isArabic(locale)) {
      final figure = ltr('$sign$amount');
      return label.isEmpty ? figure : '$figure $label';
    }
    return label.isEmpty ? '$sign$amount' : '$sign$label $amount';
  }

  /// How long something has been going: `42m` · `1h 05m` · `2d 03h`; Arabic
  /// `42 د` · `1 س 05 د` · `2 ي 03 س`. Seconds are dropped, a negative
  /// duration reads `0m`. Arabic output must be laid out RTL — never force a
  /// `Text` around it to LTR.
  static String elapsed(Duration d, {String locale = 'en'}) {
    final secs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final mins = secs ~/ 60;
    final hours = mins ~/ 60;
    final days = hours ~/ 24;
    final ar = isArabic(locale);
    String two(int n) => n.toString().padLeft(2, '0');
    if (hours == 0) return ar ? '$mins د' : '${mins}m';
    if (days == 0) {
      final m = two(mins % 60);
      return ar ? '$hours س $m د' : '${hours}h ${m}m';
    }
    final h = two(hours % 24);
    return ar ? '$days ي $h س' : '${days}d ${h}h';
  }

  static const List<String> _enMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static const List<String> _arMonths = [
    'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', //
    'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
  ];

  /// A clock time, 12-hour, in [locale]: `06:02 PM`, Arabic `06:02 م`. The
  /// hour is zero-padded — the mirror of the core's `display::hhmm12`. Every
  /// time of day the app shows reads this shape; figures stay Western and
  /// only the meridiem word changes. `docs/design/SPEC.md` §Formats.
  static String clock(int hour, int minute, {String locale = 'en'}) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    final meridiem = hour < 12
        ? (isArabic(locale) ? 'ص' : 'AM')
        : (isArabic(locale) ? 'م' : 'PM');
    return '${two(h12)}:${two(minute)} $meridiem';
  }

  /// A row's timestamp, 12-hour: `06:02 PM` on the same day as [now];
  /// `Sep 12 · 06:02 PM` (`12 سبتمبر · 06:02 م`) this year;
  /// `Sep 12, 2025 · 06:02 PM` before. Both are wall-clock in the SAME zone —
  /// the branch's. A screen holding an RFC3339 string asks the bridge instead
  /// (`formatStamp`), which converts the zone.
  static String stamp(DateTime at, DateTime now, {String locale = 'en'}) {
    final time = clock(at.hour, at.minute, locale: locale);
    if (at.year == now.year && at.month == now.month && at.day == now.day) {
      return time;
    }
    final sameYear = at.year == now.year;
    if (isArabic(locale)) {
      final month = _arMonths[at.month - 1];
      return sameYear
          ? '${at.day} $month · $time'
          : '${at.day} $month ${at.year} · $time';
    }
    final month = _enMonths[at.month - 1];
    return sameYear
        ? '$month ${at.day} · $time'
        : '$month ${at.day}, ${at.year} · $time';
  }
}

// Written as code points: vowel marks do not read in a source file.
// U+0610..U+061A, U+064B..U+065F, U+0670 and U+06D6..U+06ED are the marks
// (U+0300..U+036F the Latin ones), U+0640 the tatweel; U+0623,
// U+0625, U+0622 and U+0671 are the alef forms, folded to U+0627; U+0629
// (taa marbuta) to U+0647 (haa); U+0649 (alef maqsura) to U+064A (yaa);
// U+0624 and U+0626 to U+0648 (waw) and U+064A, the seat without its hamza.
final RegExp _marks = RegExp(
  '[\u0300-\u036F\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640]',
);
final RegExp _alefs = RegExp('[\u0623\u0625\u0622\u0671]');
final RegExp _digits = RegExp('[\u0660-\u0669\u06F0-\u06F9]');
final RegExp _accented = RegExp('[\u00E0-\u00FF]');
final RegExp _spaces = RegExp(r'\s+');

// The Latin letters a menu uses; Dart has no Unicode normaliser of its own.
const Map<String, String> _plainLatin = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ñ': 'n', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', //
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

/// [s] as every search compares it, never as it is shown: lower case, no
/// accents, and Arabic as people type it: no vowel marks or tatweel, one alef
/// for every alef, haa for taa marbuta, yaa for alef maqsura, a hamza left off
/// its seat, digits as 0-9. The web's `normalize`, the till core and the
/// server's `search::folded` hold the same rule.
String foldForSearch(String s) => s
    .toLowerCase()
    .replaceAll(_marks, '')
    .replaceAll(_alefs, '\u0627')
    .replaceAll('\u0629', '\u0647')
    .replaceAll(RegExp('[\u0649\u0626]'), '\u064A')
    .replaceAll('\u0624', '\u0648')
    .replaceAllMapped(
      _digits,
      (m) => '${(m[0]!.codeUnitAt(0) - 0x0660) % 0x90}',
    )
    .replaceAllMapped(_accented, (m) => _plainLatin[m[0]] ?? m[0]!)
    .replaceAll(_spaces, ' ')
    .trim();

/// [text] as a label standing on its own: its first letter raised.
///
/// The core writes some words for the middle of a line ("2 queued", "needs
/// you"); a tag, a heading or a figure's name starts with them. A name that
/// means its small letter ("iPad") and any script without cases are left alone.
String labelCase(String text) {
  if (text.isEmpty) return text;
  final first = text[0];
  final raised = first.toUpperCase();
  if (raised == first || raised.length != 1) return text;
  if (text.length > 1 && text[1] != text[1].toLowerCase()) return text;
  return raised + text.substring(1);
}

/// Is what was typed in any of [texts]? Nothing typed matches everything.
bool searchFinds(String typed, Iterable<String?> texts) {
  final wanted = foldForSearch(typed);
  return wanted.isEmpty ||
      texts.any((t) => t != null && foldForSearch(t).contains(wanted));
}
