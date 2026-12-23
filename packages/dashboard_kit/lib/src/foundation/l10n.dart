import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:rust_bridge_dashboard/rules.dart' as rules;

part 'l10n_tables.dart';

/// Looks a web i18n key up in the active language, i18next style:
/// `{{name}}` interpolation from [args], plurals through `count`.
typedef DashTranslate =
    String Function(String key, [Map<String, Object?>? args]);

/// Every phrase the kit draws, one field per phrase, each named after the web
/// i18n key it carries (`common.noResults` → [noResults]). The kit never
/// hard-codes a word: it reads these through [DashKitLocalizations].
///
/// dashboard_core builds one from the live i18n with [DashKitStrings.fromLookup];
/// [DashKitStrings.forLanguage] holds the web's own en/ar words for tests and
/// for a kit used before the i18n is up.
@immutable
class DashKitStrings {
  const DashKitStrings._(this._t);

  /// The phrases from a translate function over the web's keys.
  const factory DashKitStrings.fromLookup(DashTranslate t) = DashKitStrings._;

  /// The web's own words (en.json / ar.json) for [languageCode].
  factory DashKitStrings.forLanguage(String languageCode) {
    final table = languageCode == 'ar' ? _arTable : _enTable;
    return DashKitStrings._((key, [args]) {
      final raw = table[key] ?? _enTable[key] ?? key;
      return interpolate(raw, args ?? const {});
    });
  }

  final DashTranslate _t;

  /// i18next `{{name}}` interpolation (no escaping, Latin digits).
  static String interpolate(String raw, Map<String, Object?> args) =>
      raw.replaceAllMapped(RegExp(r'\{\{\s*(\w+)\s*\}\}'), (m) {
        final v = args[m.group(1)];
        return v == null ? m.group(0)! : '$v';
      });

  String _(String key, [Map<String, Object?>? args]) =>
      args == null ? _t(key) : _t(key, args);

  // ── common.* ─────────────────────────────────────────────────────────
  String get noResults => _('common.noResults');
  String get loadFailed => _('common.loadFailed');
  String get retry => _('common.retry');
  String get refresh => _('common.refresh');
  String get columns => _('common.columns');
  String get actions => _('common.actions');
  String get details => _('common.details');
  String get loadMore => _('common.loadMore');
  String get previous => _('common.previous');
  String get next => _('common.next');
  String page(Object current, Object total) =>
      _('common.page', {'current': current, 'total': total});

  // The shared pager (`common.pager.*`).
  String get pagerLabel => _('common.pager.label');
  String get pagerRowsPerPage => _('common.pager.rowsPerPage');
  String pagerRange(String range, String total) =>
      _('common.pager.range', {'range': range, 'total': total});
  String pagerPageOnly(String page) =>
      _('common.pager.pageOnly', {'page': page});
  String get pagerGoTo => _('common.pager.goTo');
  String get pagerGoToInvalid => _('common.pager.goToInvalid');

  // A large export is confirmed first (`export.large.*`).
  String exportLargeTitle(String rows) =>
      _('export.large.title', {'rows': rows});
  String exportLargeBody(String rows) => _('export.large.body', {'rows': rows});
  String get exportLargeNarrow => _('export.large.narrow');
  String get exportLargeConfirm => _('export.large.confirm');
  String get exportLargeCancel => _('export.large.cancel');

  /// The × beside a running export (`export.progress.cancel`).
  String get exportCancel => _('export.progress.cancel');
  String get clearAll => _('common.clearAll');
  String get clear => _('common.clear');
  String get back => _('common.back');
  String get close => _('common.close');
  String get cancel => _('common.cancel');
  String get confirm => _('common.confirm');
  String get save => _('common.save');
  String get delete => _('common.delete');
  String get edit => _('common.edit');
  String get add => _('common.add');
  String get search => _('common.search');
  String get searchPlaceholder => _('common.searchPlaceholder');
  String get select => _('common.select');
  String get filters => _('common.filters');
  String get export => _('common.export');

  /// The Export button's own words (`common.exportMenu`): the format is
  /// chosen in its panel. Also the page's file, when it offers several.
  String get exportMenu => _('common.exportMenu');
  String get exportFormatLabel => _('common.exportFormat.label');
  String get exportFormatExcel => _('common.exportFormat.excel');
  String get exportFormatPdf => _('common.exportFormat.pdf');
  String get exportFormatCsv => _('common.exportFormat.csv');

  /// The panel's file list and sheet choice.
  String get exportFormatFile => _('common.exportFormat.file');
  String get exportFormatSheet => _('common.exportFormat.sheet');

  /// The panel's button: "Download Excel".
  String exportFormatDownload(String format) =>
      _('common.exportFormat.download', {'format': format});
  String get moreActions => _('common.moreActions');
  String get optional => _('common.optional');
  String get requiredField => _('common.requiredField');
  String get from => _('common.from');
  String get to => _('common.to');
  String get loading => _('common.loading');
  String get none => _('common.none');
  String get all => _('common.all');
  String get on => _('common.on');
  String get off => _('common.off');
  String get selectAllRows => _('common.selectAll');
  String get deselectAll => _('common.deselectAll');
  String get selectTimezone => _('common.selectTimezone');
  String get searchTimezone => _('common.searchTimezone');
  String get listSeparator => _('common.listSeparator');

  // ── datePicker.* ─────────────────────────────────────────────────────
  String get pickDate => _('datePicker.pickDate');
  String get today => _('datePicker.today');
  String get clickDay => _('datePicker.clickDay');
  String get clickStart => _('datePicker.clickStart');
  String get clickEnd => _('datePicker.clickEnd');
  String get rangeSelected => _('datePicker.rangeSelected');
  String get apply => _('datePicker.apply');
  String get custom => _('datePicker.custom');
  String get pastWarning => _('datePicker.pastWarning');

  // ── inputs.* ─────────────────────────────────────────────────────────
  String get needsValue => _('inputs.required');
  String notANumber(String text) => _('inputs.notANumber', {'text': text});
  String between(String min, String max, String unit) =>
      _('inputs.between', {'min': min, 'max': max, 'unit': unit});
  String atLeast(String min, String unit) =>
      _('inputs.atLeast', {'min': min, 'unit': unit});
  String get less => _('inputs.less');
  String get more => _('inputs.more');
  String timeUnreadable(String text) =>
      _('inputs.timeUnreadable', {'text': text});
  String get timePlaceholder => _('inputs.timePlaceholder');
  String get clearTime => _('inputs.clearTime');
  String get times => _('inputs.times');
  String get endsBeforeStart => _('inputs.endsBeforeStart');
  String get quickRanges => _('inputs.quickRanges');
  String get thisPeriod => _('inputs.thisPeriod');
  String get lastPeriod => _('inputs.lastPeriod');
  String get thisMonth => _('inputs.thisMonth');
  String get lastMonth => _('inputs.lastMonth');
  String get thisWeek => _('inputs.thisWeek');
  String get lastWeek => _('inputs.lastWeek');
  String get rangeFrom => _('inputs.from');
  String get rangeTo => _('inputs.to');
  String get phoneShort => _('inputs.phoneShort');
  String get phoneLong => _('inputs.phoneLong');
  String get phonePrefix => _('inputs.phonePrefix');
  String get phoneBad => _('inputs.phoneBad');
  String get sameTime => _('inputs.sameTime');
  String get endsNextDay => _('inputs.endsNextDay');
  String get nextDayShort => _('inputs.nextDayShort');
  String longOvernight(String length) =>
      _('inputs.longOvernight', {'length': length});
  String didYouMean(String time) => _('inputs.didYouMean', {'time': time});

  // ── uploader.* ───────────────────────────────────────────────────────
  String get uploadChoose => _('uploader.choose');
  String get uploading => _('uploader.uploading');
  String get uploadReplace => _('uploader.replace');
  String get uploadRemove => _('uploader.remove');
  String get notAnImage => _('uploader.notAnImage');
  String get imageTooLarge => _('uploader.tooLarge');
  String get processing => _('uploader.processing');
  String get processingFailed => _('uploader.processingFailed');

  // ── bilingualField.* ─────────────────────────────────────────────────
  String arabicLabel(String label) =>
      _('bilingualField.arabicLabel', {'label': label});

  // ── grid.* (editable cards, row selection) ───────────────────────────
  String get pasteTitle => _('grid.pasteTitle');
  String get pasteHint => _('grid.pasteHint');
  String pasteColumn(int n) => _('grid.column', {'n': n});
  String get pasteIgnore => _('grid.ignore');
  String pasteSummary(int valid, int total) =>
      _('grid.pasteSummary', {'valid': valid, 'total': total});
  String createN(int count) => _('grid.createN', {'count': count});
  String get pasteRows => _('grid.pasteRows');
  String get selectAll => _('grid.selectAll');
  String get selectRow => _('grid.selectRow');
  String selectedCount(int count) => _('grid.selectedCount', {'count': count});

  // ── kit.* (the page kit) ─────────────────────────────────────────────
  String actionsFor(String name) => _('common.actionsFor', {'name': name});
  String get leaveTitle => _('kit.leaveTitle');
  String get leaveBody => _('kit.leaveBody');
  String get leave => _('kit.leave');
  String get stay => _('kit.stay');
  String get unsavedChanges => _('kit.saveBar');
  String get discard => _('kit.discard');
  String get branchesThatDiffer => _('kit.branchesThatDiffer');
  String get noneDiffer => _('kit.noneDiffer');
  String get addBranch => _('kit.addBranch');
  String followBusiness(String branch) =>
      _('kit.followBusiness', {'branch': branch});
  String backTo(String page) => _('kit.backTo', {'page': page});
  String get pickBranchSets => _('kit.pickBranch.sets');
  String get pickBranchNone => _('kit.pickBranch.none');
  String get pickBranchLoadError => _('kit.pickBranch.loadError');

  // ── menu.* ───────────────────────────────────────────────────────────
  String get costMissingFix => _('menu.costMissingFix');
}

/// madar-time's `DEFAULT_ZONE_NAME`: the zone a business is in when nothing
/// says otherwise (`organizations.timezone`'s column default).
/// dashboard_core's `appTimezone` is this constant.
const String dashDefaultTimezone = 'Africa/Cairo';

/// How the kit writes figures, money and dates — the web's `lib/format.ts`
/// shapes. dashboard_core may pass its own (the org currency, the branch
/// timezone); [DashKitFormats.new] is the web's default for a language.
@immutable
class DashKitFormats {
  const DashKitFormats({
    this.languageCode = 'en',
    this.currency = 'EGP',
    this.timezone = dashDefaultTimezone,
    this.clock,
  });

  final String languageCode;

  /// ISO code of the org currency.
  final String currency;

  /// The scope's IANA zone: a calendar's "today" is ITS date, never the
  /// device's.
  final String timezone;

  /// The app's clock (dashboard_core's `clockProvider`); null is the
  /// system clock.
  final DateTime Function()? clock;

  /// Today on [timezone]'s wall clock (madar-time's `business_date_of`
  /// through the core) as a calendar day, local midnight like `dashDay`. An
  /// unknown zone reads as [dashDefaultTimezone].
  DateTime today() {
    final at = (clock ?? DateTime.now)().millisecondsSinceEpoch;
    final ymd =
        rules.businessDate(tzName: timezone, atMs: at) ??
        rules.businessDate(tzName: dashDefaultTimezone, atMs: at)!;
    final p = ymd.split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  bool get arabic => languageCode == 'ar';

  static const Map<String, String> _currencyAr = {
    'EGP': 'ج.م',
    'SAR': 'ر.س',
    'AED': 'د.إ',
    'KWD': 'د.ك',
    'QAR': 'ر.ق',
    'BHD': 'د.ب',
    'OMR': 'ر.ع',
    'JOD': 'د.أ',
  };

  /// `EGP` / `ج.م`.
  String get currencyLabel =>
      arabic ? (_currencyAr[currency] ?? currency) : currency;

  static bool _dateData = false;

  /// Date symbols for both languages (bundled with intl; synchronous).
  static void _ensureDates() {
    if (_dateData) return;
    _dateData = true;
    initializeDateFormatting('en_GB');
    initializeDateFormatting('ar');
  }

  /// Western digits and separators, no bidi marks — `numberingSystem: latn`.
  static String _latin(String s) => s
      .replaceAllMapped(
        _arabicDigits,
        (m) => '${m.group(0)!.codeUnitAt(0) - 0x0660}',
      )
      .replaceAll('٫', '.')
      .replaceAll('٬', ',')
      .replaceAll('٪', '%')
      .replaceAll(_bidiMarks, '');

  static final RegExp _arabicDigits = RegExp('[٠-٩]');
  static final RegExp _bidiMarks = RegExp('[\u200e\u200f\u061c]');

  // Formatters are built once per shape and kept: a KPI counting up formats
  // every frame, and a table formats every cell, and building an intl
  // formatter parses its pattern each time.
  static final Map<String, NumberFormat> _numberFormats = {};
  static final Map<String, DateFormat> _dateFormats = {};

  static NumberFormat _nf(String key, NumberFormat Function() make) =>
      _numberFormats[key] ??= make();

  static DateFormat _df(String pattern, String locale) =>
      _dateFormats['$pattern|$locale'] ??= DateFormat(pattern, locale);

  /// A grouped figure with Western digits: `12,500.5`.
  String figure(num n, {int minDecimals = 0, int maxDecimals = 2}) {
    final f = _nf(
      'fig|$minDecimals|$maxDecimals',
      () => NumberFormat.decimalPattern('en_US')
        ..minimumFractionDigits = minDecimals
        ..maximumFractionDigits = maxDecimals,
    );
    return f.format(n);
  }

  String _moneyShape(String figure, String sign) {
    final s = sign == '-' ? MadarFormat.minus : sign;
    return arabic
        ? '${MadarFormat.ltr('$s$figure')} $currencyLabel'
        : '$s$currencyLabel $figure';
  }

  /// Minor units as money: `EGP 1,234.50` / `1,234.50 ج.م` (the figure
  /// LTR-isolated); null is `—`.
  String money(
    int? minor, {
    int? maxFractionDigits,
    bool signed = false,
    bool withCurrency = true,
  }) {
    if (minor == null) return '—';
    final value = minor / 100;
    final max = maxFractionDigits ?? 2;
    final min = max < 2 ? max : 2;
    final fig = figure(value.abs(), minDecimals: min, maxDecimals: max);
    final zero = double.tryParse(fig.replaceAll(',', '')) == 0;
    final sign = zero
        ? ''
        : value < 0
        ? '-'
        : signed
        ? '+'
        : '';
    if (!withCurrency) {
      final s = '${sign == '-' ? MadarFormat.minus : sign}$fig';
      return arabic ? MadarFormat.ltr(s) : s;
    }
    return _moneyShape(fig, sign);
  }

  /// `EGP 1.2K`.
  String moneyCompact(int? minor) {
    if (minor == null) return '—';
    final value = minor / 100;
    final fig = _nf(
      'moneyCompact',
      () => NumberFormat.compact(locale: 'en_US')..maximumFractionDigits = 1,
    ).format(value.abs());
    return _moneyShape(fig, value < 0 && fig != '0' ? '-' : '');
  }

  /// A plain number in the language, Western digits, a true minus.
  String number(num n, {int maxDecimals = 3}) {
    final locale = arabic ? 'ar' : 'en_GB';
    final f = _nf(
      'number|$locale|$maxDecimals',
      () =>
          NumberFormat.decimalPattern(locale)
            ..maximumFractionDigits = maxDecimals,
    );
    return _latin(f.format(n)).replaceAll('-', MadarFormat.minus);
  }

  /// `2.2K` / `2.2 ألف`.
  String numberCompact(num n) {
    final locale = arabic ? 'ar' : 'en_GB';
    final f = _nf(
      'compact|$locale',
      () => NumberFormat.compact(locale: locale)..maximumFractionDigits = 1,
    );
    return _latin(f.format(n)).replaceAll('-', MadarFormat.minus);
  }

  /// A ratio as a percent, one decimal: `12.3%`.
  String percent(num ratio) {
    final locale = arabic ? 'ar' : 'en_GB';
    final f = _nf(
      'percent|$locale',
      () => NumberFormat.percentPattern(locale)..maximumFractionDigits = 1,
    );
    return _latin(f.format(ratio)).replaceAll('-', MadarFormat.minus);
  }

  /// `07 Oct 2026` / `07 أكتوبر 2026`.
  String date(DateTime? d) {
    if (d == null) return '—';
    _ensureDates();
    return _latin(_df('dd MMM yyyy', arabic ? 'ar' : 'en_GB').format(d));
  }

  /// `October 2026`.
  String monthYear(DateTime d) {
    _ensureDates();
    return _latin(_df('MMMM yyyy', arabic ? 'ar' : 'en_GB').format(d));
  }

  /// Short weekday names, Saturday first (the app's week).
  List<String> weekdaysShort() {
    _ensureDates();
    final f = _df('EEE', arabic ? 'ar' : 'en_GB');
    // 2024-01-06 is a Saturday.
    return [for (var i = 0; i < 7; i++) f.format(DateTime(2024, 1, 6 + i))];
  }

  /// `HH:MM` (24-hour) for reading on the app's 12-hour clock:
  /// `09:30 PM` / `09:30 م`.
  String time(String hhmm, {bool h12 = true}) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(hhmm);
    if (m == null) return '';
    final h = int.parse(m.group(1)!);
    final min = m.group(2)!;
    if (!h12) return '${h.toString().padLeft(2, '0')}:$min';
    final h12v = h % 12 == 0 ? 12 : h % 12;
    final mer = arabic ? (h < 12 ? 'ص' : 'م') : (h < 12 ? 'AM' : 'PM');
    return '${h12v.toString().padLeft(2, '0')}:$min $mer';
  }
}

/// Puts the kit's words and formats above a subtree. The shell installs one
/// under its i18n; tests use [DashKitLocalizations.forLanguage].
class DashKitLocalizations extends InheritedWidget {
  const DashKitLocalizations({
    required this.strings,
    required this.formats,
    required super.child,
    this.describeError,
    super.key,
  });

  /// The web's own words for [languageCode] (tests, previews).
  DashKitLocalizations.forLanguage(
    String languageCode, {
    required super.child,
    String currency = 'EGP',
    super.key,
  }) : strings = DashKitStrings.forLanguage(languageCode),
       formats = DashKitFormats(languageCode: languageCode, currency: currency),
       describeError = null;

  final DashKitStrings strings;
  final DashKitFormats formats;

  /// The words for a failure a kit control caught (the web's
  /// `getErrorMessage`): the host's, so a refusal reads as a sentence.
  final String Function(Object error)? describeError;

  /// [error] in words; without a host, its `toString()`.
  static String errorTextOf(BuildContext context, Object error) =>
      maybeOf(context)?.describeError?.call(error) ?? '$error';

  static DashKitLocalizations? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DashKitLocalizations>();

  /// The nearest strings; without an ancestor, the web's words for the
  /// ambient locale.
  static DashKitStrings stringsOf(BuildContext context) =>
      maybeOf(context)?.strings ??
      DashKitStrings.forLanguage(MadarFormat.localeOf(context));

  static DashKitFormats formatsOf(BuildContext context) =>
      maybeOf(context)?.formats ??
      DashKitFormats(languageCode: MadarFormat.localeOf(context));

  @override
  bool updateShouldNotify(DashKitLocalizations oldWidget) =>
      strings != oldWidget.strings ||
      formats != oldWidget.formats ||
      describeError != oldWidget.describeError;
}

extension DashKitContext on BuildContext {
  /// The kit's words: `context.dashStrings.noResults`.
  DashKitStrings get dashStrings => DashKitLocalizations.stringsOf(this);

  /// The kit's formats: `context.dashFormats.money(1250)`.
  DashKitFormats get dashFormats => DashKitLocalizations.formatsOf(this);

  /// True when the ambient direction is right-to-left.
  bool get isRtl => Directionality.of(this) == TextDirection.rtl;
}

final RegExp _isolates = RegExp('[\u2066-\u2069]');
final RegExp _arabicScript = RegExp('[؀-ۿ]');

/// A figure ready to drop into either direction of text: a pure figure
/// (`#1042`, `1,284`, `−50.00`) in a left-to-right isolate; a figure that
/// already carries its own isolate or an Arabic word (the Arabic money
/// shape, `1,234.50 ج.م` with the figure isolated) as it is — nesting isolates mis-measures the line, which
/// either wraps the currency or drops it.
///
/// A Text that is ONLY a figure takes [dashFigureDirection] instead: in a
/// right-to-left line the isolate marks are runs of their own, which the
/// paragraph's intrinsic width counts a negative letter-spacing on
/// (statFigure's tracking) but its line breaking does not. Laid out at its
/// intrinsic width (a FittedBox, an unbounded Row, any end-aligned Text
/// given infinite room) the line is that spacing short, the last digit
/// wraps and maxLines drops it: Arabic "32" shows "3".
String dashFigure(String s) =>
    _isolates.hasMatch(s) || _arabicScript.hasMatch(s) ? s : MadarFormat.ltr(s);

/// The direction for a Text that is only the figure [s] (passed as is, no
/// [dashFigure] marks): left to right, so it reads like an isolated figure
/// and measures its own width exactly. Null when [s] carries Arabic (the
/// Arabic money shape), which keeps the line's direction.
TextDirection? dashFigureDirection(String s) =>
    _arabicScript.hasMatch(s) ? null : TextDirection.ltr;

/// The direction free text reads in, from its first strong letter (the
/// web's `dir="auto"`): ".Delta Dairy Co" is left to right in an Arabic
/// table. Null when it has no letter (figures, dashes): the line's own.
TextDirection? dashTextDirectionOf(String s) => Bidi.startsWithRtl(s)
    ? TextDirection.rtl
    : Bidi.startsWithLtr(s)
    ? TextDirection.ltr
    : null;
