/// Spreadsheet export and import: the web's `src/lib/excel.ts` (the branded
/// workbook, and a PDF or CSV of one of its sheets), `src/lib/csv.ts` (the
/// CSV writer, `csv.dart`), `src/lib/export-format.ts` (which of the three
/// every export makes) and
/// `src/lib/export-all.ts` (walking a paged list to the end: every row, no
/// row cap).
///
/// Everything excel.ts decides (cell values, number formats, the banner,
/// subtitle, stat pills, zebra rows, the SUM totals row; for a sheet of
/// tables, which row is a band, a title, a header, a body or a footer row,
/// and every row's height) is decided HERE, into a [WorkbookSpec];
/// [ExportGateway.buildXlsx] only writes it to bytes (the core's xlsx writer
/// in real mode, a recorder in tests). A PDF is the same sheets as a
/// [PrintDoc], every value already in words ([DashExporter.printDoc]); the
/// backend draws the pages for both dashboards ([PdfGateway]).
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        ApiRequest,
        ApiResponse,
        ApiTransport,
        DashboardApi,
        PrintAlign,
        PrintBlock,
        PrintBlockGroup,
        PrintBlockTable,
        PrintColumn,
        PrintDoc,
        PrintSheet,
        PrintStat,
        PublicBrand;
import 'package:dashboard_core/src/format/format.dart';
import 'package:dashboard_core/src/format/tz.dart';
import 'package:dashboard_core/src/gateways/files.dart';
import 'package:dashboard_core/src/gateways/preferences.dart';
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashExportFormat, DashExportPick;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'package:dashboard_kit/dashboard_kit.dart'
    show DashExportFormat, DashExportPick;

part 'csv.dart';

/// `ColumnType`.
enum ExcelColumnType {
  text,
  money,
  moneyRaw,
  number,
  integer,
  percent,
  date,
  dateTime,
  bool,

  /// An amount as it is (18, 0.5, 12.25): no fixed decimals.
  quantity,
}

/// One column (`ExcelColumn<T>`).
class ExcelColumn<T> {
  const ExcelColumn({
    required this.header,
    required this.accessor,
    this.key,
    this.type,
    this.width,
    this.total = false,
  });

  final String? key;
  final String header;

  /// The raw value: String, num, DateTime, bool or null.
  final Object? Function(T row) accessor;

  /// [accessor] for a row of a sheet typed more loosely than this column:
  /// calling it from outside fails on the function's type, not the row's.
  Object? valueOf(Object? row) => accessor(row as T);
  final ExcelColumnType? type;
  final double? width;

  /// Include in the SUM totals row.
  final bool total;
}

/// A stat pill above the table (`ExcelStat`).
class ExcelStat {
  const ExcelStat({required this.label, required this.value, this.type});

  final String label;

  /// num or String.
  final Object value;

  /// `money`, `number` or `text` (null = text).
  final String? type;
}

/// A sheet of either kind (`AnySheet`): one table ([ExcelSheet]) or a sheet
/// of tables ([ExcelBlockSheet]). Both wear the same banner, subtitle and
/// stat pills.
sealed class AnyExcelSheet {
  const AnyExcelSheet();

  String get name;
  String get title;
  String? get subtitle;
  List<ExcelStat> get stats;

  /// What the sheet holds, for "nothing to export" and the done toast: its
  /// rows, or a sheet of tables' tables (`sheetSize`).
  int get size;
}

/// One sheet (`ExcelSheet<T>`).
class ExcelSheet<T> extends AnyExcelSheet {
  const ExcelSheet({
    required this.name,
    required this.title,
    required this.columns,
    required this.rows,
    this.subtitle,
    this.stats = const [],
    this.totals = false,
    this.notInTotals,
  });

  @override
  final String name;
  @override
  final String title;
  @override
  final String? subtitle;
  final List<ExcelColumn<T>> columns;
  final List<T> rows;
  @override
  final List<ExcelStat> stats;
  final bool totals;

  /// Rows whose [ExcelColumn.key] column reads one of these are listed but not
  /// added to the totals row (a voided sale).
  final ({String key, List<String> values})? notInTotals;

  int get rowCount => rows.length;

  @override
  int get size => rows.length;

  /// Data rows one sheet can carry (`sheetCapacity`): Excel's rows less the
  /// seven above the data, and the totals row when there is one.
  int get capacity =>
      excelMaxRows - (SheetSpec.firstDataRow - 1) - (totals ? 1 : 0);

  /// This sheet as sheets of at most [max] rows each, in order (itself when
  /// it fits): the rows past one Excel sheet continue on `name (2)`, …
  /// (`sheetParts`).
  List<ExcelSheet<T>> parts([int? max]) {
    max ??= capacity;
    if (rows.length <= max) return [this];
    final clean = cleanSheetName(name);
    return [
      for (var i = 0, n = 1; i < rows.length; i += max, n++)
        ExcelSheet<T>(
          // Excel names are 31 characters at most and must differ.
          name: n == 1
              ? name
              : '${clean.substring(0, math.min(clean.length, 31 - ' ($n)'.length))} ($n)',
          title: title,
          columns: columns,
          rows: rows.sublist(i, math.min(i + max, rows.length)),
          subtitle: subtitle,
          stats: stats,
          totals: totals,
          notInTotals: notInTotals,
        ),
    ];
  }

  /// Each row's raw values, column by column (typed here, where `T` is known).
  List<List<Object?>> rawRows() => [
    for (final r in rows) [for (final c in columns) c.valueOf(r)],
  ];

  List<ExcelColumnType?> get columnTypes => [for (final c in columns) c.type];
}

/// One typed cell of a table in a sheet of tables (`ExcelCell`'s
/// `{ value, type }` form). A row's other cells are plain: a String, or null
/// for a blank.
@immutable
class ExcelCell {
  const ExcelCell(this.value, [this.type]);

  /// The raw value: String, num, DateTime, bool or null.
  final Object? value;
  final ExcelColumnType? type;

  @override
  bool operator ==(Object other) =>
      other is ExcelCell && other.value == value && other.type == type;

  @override
  int get hashCode => Object.hash(value, type);

  @override
  String toString() => 'ExcelCell($value, ${type?.name})';
}

/// One titled table inside a sheet of several (`ExcelBlock`: a drink's
/// recipe). Its first column is the row's label; the rest are values. A
/// cell is a String, an [ExcelCell] or null.
class ExcelBlock {
  const ExcelBlock({
    required this.title,
    required this.header,
    required this.rows,
    this.note,
    this.footer,
    this.caption,
  });

  final String title;

  /// Muted words after the title (what it follows, that it is off the menu).
  final String? note;

  /// Column headers.
  final List<String> header;

  /// Body rows, zebra-striped like every sheet's.
  final List<List<Object?>> rows;

  /// Summary rows under the body (cost, price, food cost): bold, ruled above.
  final List<List<Object?>>? footer;

  /// A wrapped line under the table (how it's made).
  final String? caption;
}

/// A band naming what the tables under it belong to (`ExcelGroup`: a
/// category).
class ExcelGroup {
  const ExcelGroup({required this.group, required this.blocks});

  final String group;
  final List<ExcelBlock> blocks;
}

/// A sheet of tables rather than one (`ExcelBlockSheet`, `kind: "blocks"`):
/// the same banner, subtitle and stat pills as every sheet, then groups of
/// titled tables, one after another.
class ExcelBlockSheet extends AnyExcelSheet {
  const ExcelBlockSheet({
    required this.name,
    required this.title,
    required this.widths,
    required this.groups,
    this.subtitle,
    this.stats = const [],
  });

  @override
  final String name;
  @override
  final String title;
  @override
  final String? subtitle;
  @override
  final List<ExcelStat> stats;

  /// One width per column, shared by every table (a sheet has one set of
  /// columns).
  final List<double> widths;
  final List<ExcelGroup> groups;

  /// Its tables.
  @override
  int get size => groups.fold(0, (n, g) => n + g.blocks.length);
}

/// `ExcelConfig` / `CsvConfig`.
class ExcelConfig {
  const ExcelConfig({
    required this.filename,
    required this.sheets,
    this.meta,
    this.logoUrl,
    this.doneMessage,
  });

  final String filename;
  final String? meta;

  /// The banner logo; null = Madar's.
  final String? logoUrl;

  /// Sheets of either kind, in order. A PDF or a CSV is one of them
  /// ([pickSheet]).
  final List<AnyExcelSheet> sheets;

  /// The success toast's words, when "Exported N rows" would miscount (a
  /// sheet of tables).
  final String? doneMessage;
}

/// The logo an export wears (`useExportLogo` over `use-brand.ts`): the shop's
/// own only on the branding tier, trimmed, and a blank one none; null means
/// Madar's. Pass `ref.read(publicBrandProvider).value`.
String? exportLogoUrl(PublicBrand? brand) {
  final logo = brand?.logoUrl?.trim() ?? '';
  return brand?.customBranding == true && logo.isNotEmpty ? logo : null;
}

/// The workbook palette (`PALETTE`, ARGB): ink on paper (owner, 2026-11-25:
/// "use ink for all export tokens"). Every band, title and figure is ink; the
/// page is white with a cool tint for the zebra rows; secondary words slate.
abstract final class ExcelPalette {
  /// The ink every export draws in.
  static const String ink = 'FF14181E';

  /// The one typeface (the web's `EXPORT_FONT`): the dashboard's own. The
  /// core's writer sets every cell in it (`xlsx.rs` `FONT`). A spreadsheet
  /// cannot embed a font, so a viewer without it sees their app's default.
  static const String font = 'IBM Plex Sans Arabic';

  /// The banner title, the header and totals bands.
  static const String brand = ink;

  /// Group bands and stat figures.
  static const String accent = ink;
  static const String white = 'FFFFFFFF';
  static const String zebra = 'FFEDF2F3';
  static const String border = 'FFD7E0E1';
  static const String text = ink;
  static const String muted = 'FF76828B';
}

/// Excel prints ##### for money wider than its column: the column width that
/// shows [pounds] in bold at [size] points, as its format writes it
/// (`moneyWidth`).
double excelMoneyWidth(num pounds, int size) {
  final figure = pounds.abs().toStringAsFixed(2);
  final commas = (figure.length - 4) ~/ 3;
  final length = figure.length + commas + (pounds < 0 ? 1 : 0) + ' EGP'.length;
  return (length * size * 1.05 / 10 + 1).ceilToDouble();
}

/// `numFmt(type)`.
String? excelNumFmt(ExcelColumnType? type) => switch (type) {
  ExcelColumnType.money || ExcelColumnType.moneyRaw => '#,##0.00 "EGP"',
  ExcelColumnType.number => '#,##0.00',
  ExcelColumnType.integer => '#,##0',
  ExcelColumnType.percent => '0.0%',
  ExcelColumnType.date => 'dd mmm yyyy',
  ExcelColumnType.dateTime => 'dd mmm yyyy hh:mm AM/PM',
  // Excel's own General format: 18, 0.5, 12.25, never "18.00".
  ExcelColumnType.quantity => null,
  _ => null,
};

/// `colLetter(0)` = `A`, 26 = `AA`.
String excelColumnLetter(int index) {
  var n = index;
  var s = '';
  do {
    s = String.fromCharCode(65 + n % 26) + s;
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return s;
}

/// `cleanSheetName`: no `: \ / ? * [ ]`, at most 31 characters.
String cleanSheetName(String name) {
  final s = name.replaceAll(RegExp(r'[:\\/?*\[\]]'), '');
  return s.length > 31 ? s.substring(0, 31) : s;
}

/// `captionHeight`: how tall a merged, wrapped line of [text] must be across
/// columns of these [widths]. Excel never grows a merged row to fit, so the
/// height is set: about one character per width unit at 9 pt, 12 pt a line.
int captionHeight(String text, List<double> widths) {
  final total = widths.fold<double>(0, (a, w) => a + w);
  final perLine = math.max(20, (total * 1.1).floor());
  final lines = text
      .split('\n')
      .fold<int>(0, (n, l) => n + math.max(1, (l.length / perLine).ceil()));
  return math.max(18, lines * 12 + 6);
}

num _jsNumber(Object raw) {
  if (raw is num) return raw.isNaN ? 0 : raw;
  if (raw is bool) return raw ? 1 : 0;
  final s = raw.toString().trim();
  if (s.isEmpty) return 0;
  final v = num.tryParse(s);
  return (v == null || v.isNaN) ? 0 : v;
}

bool _truthy(Object raw) => switch (raw) {
  final bool b => b,
  final num n => n != 0 && !n.isNaN,
  final String s => s.isNotEmpty,
  _ => true,
};

/// `coerce(raw, type)`: the value a cell holds. Dates become Excel serials on
/// [zone]'s wall clock.
Object? excelCellValue(Object? raw, ExcelColumnType? type, String zone) {
  if (raw == null) return null;
  switch (type) {
    case ExcelColumnType.money:
      return raw is num ? raw / 100 : 0;
    case ExcelColumnType.moneyRaw:
    case ExcelColumnType.number:
    case ExcelColumnType.integer:
    case ExcelColumnType.percent:
    case ExcelColumnType.quantity:
      return raw is num ? raw : _jsNumber(raw);
    case ExcelColumnType.date:
    case ExcelColumnType.dateTime:
      final d = parseJsDate(raw is DateTime ? raw : raw.toString());
      if (d == null) return null;
      return toExcelDateSerial(d, zone);
    case ExcelColumnType.bool:
      return _truthy(raw) ? '✓' : '—';
    case ExcelColumnType.text:
    case null:
      return raw is String ? raw : _jsString(raw);
  }
}

/// JavaScript's `Number(raw)`: NaN for what is not a number.
num _jsNumberOf(Object? raw) => switch (raw) {
  null => 0,
  final num n => n,
  final bool b => b ? 1 : 0,
  final DateTime d => d.millisecondsSinceEpoch,
  final String s when s.trim().isEmpty => 0,
  final String s => num.tryParse(s.trim()) ?? double.nan,
  _ => double.nan,
};

/// A cell as the person reads it (`displayValue`): money in the dashboard's
/// shape, Western digits, dates on [format]'s zone, ✓ / — for a yes or no.
/// Blank for nothing.
String excelDisplayValue(
  Object? raw,
  ExcelColumnType? type,
  DashFormat format,
) {
  if (raw == null || raw == '') return '';
  return switch (type) {
    ExcelColumnType.money => raw is num ? format.fmtMoney(raw) : _jsString(raw),
    ExcelColumnType.moneyRaw =>
      // `Math.round(raw * 100)`: half up, as JavaScript rounds.
      raw is num ? format.fmtMoney((raw * 100 + 0.5).floor()) : _jsString(raw),
    ExcelColumnType.number => format.fmtNumber(
      _jsNumberOf(raw),
      const NumberOptions(minimumFractionDigits: 2, maximumFractionDigits: 2),
    ),
    ExcelColumnType.integer => format.fmtNumber(
      _jsNumberOf(raw),
      const NumberOptions(maximumFractionDigits: 0),
    ),
    ExcelColumnType.percent => format.fmtPercent(_jsNumberOf(raw)),
    ExcelColumnType.quantity => format.fmtNumber(
      _jsNumberOf(raw),
      const NumberOptions(maximumFractionDigits: 3),
    ),
    ExcelColumnType.date => format.fmtDate(
      raw is DateTime ? raw : _jsString(raw),
    ),
    ExcelColumnType.dateTime => format.fmtDateTimeFull(
      raw is DateTime ? raw : _jsString(raw),
    ),
    ExcelColumnType.bool => _truthy(raw) ? '✓' : '—',
    ExcelColumnType.text || null => raw is String ? raw : _jsString(raw),
  };
}

String _jsString(Object raw) {
  if (raw is double &&
      raw.isFinite &&
      raw == raw.truncateToDouble() &&
      raw.abs() < 1e21) {
    return raw.toInt().toString();
  }
  if (raw is DateTime) return raw.toString();
  return raw.toString();
}

/// A formula cell.
class ExcelFormula {
  const ExcelFormula(this.formula);

  final String formula;

  Map<String, Object?> toJson() => {'formula': formula};
}

/// A stat pill, laid out: merged over [fromCol]..[toCol] in rows 4-5.
class StatSpec {
  const StatSpec({
    required this.label,
    required this.value,
    required this.fromCol,
    required this.toCol,
    this.numFmt,
  });

  final String label;
  final Object value;
  final String fromCol;
  final String toCol;
  final String? numFmt;

  Map<String, Object?> toJson() => {
    'label': label,
    'value': value,
    'from_col': fromCol,
    'to_col': toCol,
    'num_fmt': numFmt,
  };
}

/// One column, laid out.
class ColumnSpec {
  const ColumnSpec({required this.header, required this.width, this.numFmt});

  final String header;
  final double width;
  final String? numFmt;

  Map<String, Object?> toJson() => {
    'header': header,
    'width': width,
    'num_fmt': numFmt,
  };
}

/// One sheet of a [WorkbookSpec], laid out: a table ([SheetSpec]) or a sheet
/// of tables ([BlockSheetSpec]).
sealed class AnySheetSpec {
  const AnySheetSpec();

  String get name;
  String get title;
  String get subtitle;
  List<StatSpec> get stats;

  Map<String, Object?> toJson();
}

/// One sheet exactly as `buildSheet` lays it out: banner (row 1, merged to
/// the padded width, title right-aligned, logo top-left), subtitle (row 2),
/// spacer, stat pills (rows 4-5), spacer, header (row 7, frozen), data from
/// row 8 with zebra fill, then the totals row.
class SheetSpec extends AnySheetSpec {
  const SheetSpec({
    required this.name,
    required this.title,
    required this.subtitle,
    required this.columns,
    required this.paddingWidths,
    required this.stats,
    required this.rows,
    this.totalsRow,
  });

  @override
  final String name;
  @override
  final String title;
  @override
  final String subtitle;
  final List<ColumnSpec> columns;

  /// Extra empty columns so the banner spans at least six (width 18 each).
  final List<double> paddingWidths;
  @override
  final List<StatSpec> stats;

  /// Cells: num, String, null.
  final List<List<Object?>> rows;

  /// Cells: [ExcelFormula], String.
  final List<Object?>? totalsRow;

  static const int headerRow = 7;
  static const int firstDataRow = 8;

  // No `kind`: the writer's default, and the JSON every table sheet has
  // always sent.
  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'title': title,
    'subtitle': subtitle,
    'columns': [for (final c in columns) c.toJson()],
    'padding_widths': paddingWidths,
    'stats': [for (final s in stats) s.toJson()],
    'rows': rows,
    'totals_row': totalsRow == null
        ? null
        : [for (final c in totalsRow!) c is ExcelFormula ? c.toJson() : c],
    'header_row': headerRow,
    'first_data_row': firstDataRow,
  };
}

/// What one row of a sheet of tables is (`buildBlockSheet`).
enum BlockRowKind {
  /// A category's band: accent fill, white bold 12, across the sheet.
  group,

  /// An empty row of its own height (6 pt under a band, 10 pt after a table).
  gap,

  /// A table's title, bold 12 in the brand ink, its note muted 9 after it.
  title,

  /// The header band: brand fill, white bold, wrapped.
  header,

  /// A zebra-striped row of values.
  body,

  /// A bold summary row under the body (the first ruled off above).
  footer,

  /// A wrapped, muted line across the sheet.
  caption,
}

/// One row of a sheet of tables, laid out: where it is, how tall, and what it
/// holds. Its first cell is the row's label (left, indented); the rest are
/// centred, as every sheet's values.
class BlockRowSpec {
  const BlockRowSpec({
    required this.kind,
    required this.row,
    required this.height,
    this.text,
    this.note,
    this.cells = const [],
    this.numFmts = const [],
    this.zebra = false,
    this.ruled = false,
  });

  final BlockRowKind kind;

  /// 1-based.
  final int row;

  /// Points.
  final int height;

  /// A band's, a title's or a caption's words (merged across the sheet).
  final String? text;

  /// The title's muted words, spaced as drawn after it.
  final String? note;

  /// A header's, body's or footer's values, one per column of the table:
  /// num, String or null (a styled blank).
  final List<Object?> cells;

  /// One per cell; null = General.
  final List<String?> numFmts;

  /// A body row on the zebra fill (else white).
  final bool zebra;

  /// A footer row with the thin brand rule above (the first).
  final bool ruled;

  bool get _hasCells => switch (kind) {
    BlockRowKind.header || BlockRowKind.body || BlockRowKind.footer => true,
    _ => false,
  };

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'row': row,
    'height': height,
    'text': ?text,
    'note': ?note,
    if (_hasCells) 'cells': cells,
    if (_hasCells) 'num_fmts': numFmts,
    if (kind == BlockRowKind.body) 'zebra': zebra,
    if (kind == BlockRowKind.footer) 'ruled': ruled,
  };
}

/// A sheet of tables exactly as `buildBlockSheet` lays it out: rows 1-6 as
/// every sheet's head (banner, subtitle, stat pills over the table's own
/// columns), then [rows] from row 7; portrait, one page wide, nothing frozen.
class BlockSheetSpec extends AnySheetSpec {
  const BlockSheetSpec({
    required this.name,
    required this.title,
    required this.subtitle,
    required this.widths,
    required this.stats,
    required this.rows,
  });

  @override
  final String name;
  @override
  final String title;
  @override
  final String subtitle;

  /// Every column's width, padded to at least six (18 each): the band, the
  /// titles and the captions span them all.
  final List<double> widths;
  @override
  final List<StatSpec> stats;
  final List<BlockRowSpec> rows;

  static const int firstRow = 7;

  @override
  Map<String, Object?> toJson() => {
    'kind': 'blocks',
    'name': name,
    'title': title,
    'subtitle': subtitle,
    'widths': widths,
    'stats': [for (final s in stats) s.toJson()],
    'rows': [for (final r in rows) r.toJson()],
  };
}

/// A whole workbook, ready to write.
class WorkbookSpec {
  /// A workbook of table sheets.
  const WorkbookSpec({
    required List<SheetSpec> sheets,
    this.creator = 'Madar',
    this.logoUrl,
  }) : allSheets = sheets;

  /// Sheets of either kind, in order.
  const WorkbookSpec.of(this.allSheets, {this.creator = 'Madar', this.logoUrl});

  final String creator;

  /// Null = Madar's own logo.
  final String? logoUrl;

  /// Every sheet, in order.
  final List<AnySheetSpec> allSheets;

  /// The table sheets, in order (every sheet but a sheet of tables).
  List<SheetSpec> get sheets => [
    for (final s in allSheets)
      if (s is SheetSpec) s,
  ];

  Map<String, Object?> toJson() => {
    'creator': creator,
    'logo_url': logoUrl,
    'palette': {
      'brand': ExcelPalette.brand,
      'accent': ExcelPalette.accent,
      'white': ExcelPalette.white,
      'zebra': ExcelPalette.zebra,
      'border': ExcelPalette.border,
      'text': ExcelPalette.text,
      'muted': ExcelPalette.muted,
    },
    'sheets': [for (final s in allSheets) s.toJson()],
  };
}

/// One sheet read from an imported workbook: rows of cell values (String,
/// num, bool, DateTime or null), the first row usually the header.
class SheetData {
  const SheetData({required this.name, required this.rows});

  final String name;
  final List<List<Object?>> rows;
}

/// Writes and reads `.xlsx` (real mode: the core).
abstract interface class ExportGateway {
  /// The workbook's bytes.
  Future<List<int>> buildXlsx(WorkbookSpec spec);

  /// Every sheet of an `.xlsx` file the person picked.
  Future<List<SheetData>> readXlsx(List<int> bytes);
}

final exportGatewayProvider = Provider<ExportGateway>(
  (ref) => throw StateError('exportGatewayProvider must be overridden at boot'),
);

// ── export-format.ts ──────────────────────────────────────────────────────

/// Where the choice is kept on this device (`KEY`).
const String exportFormatPrefKey = 'madar.export.format';

/// Which file every export makes (`getExportFormat` / `setExportFormat`):
/// the workbook, or a PDF or CSV of one of its sheets. One choice for the
/// whole dashboard, picked at the top of any Export panel and remembered on
/// this device: someone who files PDFs wants every export as a PDF, not to be
/// asked each time. [DashExporter.exportFile] follows it, so every export
/// honours it without its page knowing.
class ExportFormatNotifier extends Notifier<DashExportFormat> {
  @override
  DashExportFormat build() =>
      DashExportFormat.values.asNameMap()[ref
          .watch(preferencesProvider)
          .getString(exportFormatPrefKey)] ??
      DashExportFormat.xlsx;

  Future<void> set(DashExportFormat format) async {
    state = format;
    await ref
        .read(preferencesProvider)
        .setString(exportFormatPrefKey, format.name);
  }
}

final exportFormatProvider =
    NotifierProvider<ExportFormatNotifier, DashExportFormat>(
      ExportFormatNotifier.new,
    );

/// Prints a [PrintDoc] as a PDF: the backend's `POST /exports/pdf` in real
/// and mock mode ([ApiPdfGateway]), a recorder in tests.
abstract interface class PdfGateway {
  /// The PDF's bytes.
  Future<List<int>> renderPdf(PrintDoc doc);
}

/// The generated client's `renderPdf` (MadarRust `src/exports/pdf.rs`): the
/// pages in IBM Plex Sans Arabic, embedded.
class ApiPdfGateway implements PdfGateway {
  const ApiPdfGateway(this.api);

  final DashboardApi api;

  @override
  Future<List<int>> renderPdf(PrintDoc doc) => api.exports.renderPdf(body: doc);
}

/// What an export came to. [message] is the toast the web shows.
sealed class ExportOutcome {
  const ExportOutcome();

  String message(Translator t);
}

/// Every sheet was empty (`excel.nothingToExport`, an error toast).
class ExportNothing extends ExportOutcome {
  const ExportNothing();

  @override
  String message(Translator t) =>
      t('excel.nothingToExport', defaultValue: 'Nothing to export');
}

/// Written (`excel.done`, a success toast).
class ExportDone extends ExportOutcome {
  const ExportDone({
    required this.rows,
    required this.filename,
    this.savedTo,
    this.doneMessage,
  });

  /// The rows written, a sheet of tables counting its tables.
  final int rows;
  final String filename;

  /// Where the file went; null when the person cancelled the save.
  final String? savedTo;

  /// The toast's words when the config gave its own
  /// ([ExcelConfig.doneMessage]).
  final String? doneMessage;

  @override
  String message(Translator t) =>
      doneMessage ??
      t('excel.done', count: rows, defaultValue: 'Exported $rows rows');
}

/// It failed (`excel.failed`, an error toast), or the server refused it in
/// [words] of its own (a PDF too large to print).
class ExportFailed extends ExportOutcome {
  const ExportFailed(this.error, [this.words]);

  final Object error;

  /// The server's refusal, already in the active language.
  final String? words;

  @override
  String message(Translator t) =>
      words ?? t('excel.failed', defaultValue: 'Export failed');
}

/// A PDF or a CSV is one sheet (the web's `pickSheet`): [config] cut down to
/// the sheet the panel picked ([pick]), its file name the sheet's past the
/// first (`Madar-Recipes-Ingredient-lines`). A PDF unpicked is the whole
/// workbook. A CSV is never a sheet of tables, and never a guess among
/// several: both throw (the export fails).
ExcelConfig pickSheet(
  ExcelConfig config,
  DashExportPick pick,
  DashExportFormat format,
) {
  if (config.sheets.isEmpty) return config;
  final flat = [
    for (final (i, s) in config.sheets.indexed)
      if (s is! ExcelBlockSheet) i,
  ];
  final int at;
  if (pick.sheet case final asked?) {
    at = asked.clamp(0, config.sheets.length - 1);
  } else if (format == DashExportFormat.pdf) {
    return config;
  } else if (flat.length == 1) {
    at = flat.single;
  } else {
    throw StateError(
      'A CSV is one flat sheet: "${config.filename}" has ${flat.length} '
      'and no pick',
    );
  }
  final sheet = config.sheets[at];
  if (format == DashExportFormat.csv && sheet is ExcelBlockSheet) {
    throw StateError('"${sheet.name}" is a sheet of tables: it has no CSV');
  }
  if (config.sheets.length < 2) return config;
  final suffix = sheet.name
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '')
      .replaceAll(RegExp(r'\s+'), '-');
  return ExcelConfig(
    filename: at == 0 || suffix.isEmpty
        ? config.filename
        : '${config.filename}-$suffix',
    sheets: [sheet],
    meta: config.meta,
    logoUrl: config.logoUrl,
    doneMessage: config.doneMessage,
  );
}

/// Every export's file, over the gateways ([exportFile]).
class DashExporter {
  const DashExporter({
    required this.exports,
    required this.files,
    required this.format,
    required this.t,
    this.pdf,
    this.exportFormat = DashExportFormat.xlsx,
    DateTime Function()? clock,
  }) : _clock = clock;

  final ExportGateway exports;
  final FileGateway files;

  /// Where a PDF is printed; null: none can be (a PDF export fails).
  final PdfGateway? pdf;

  /// The format chosen at the top of the Export panel
  /// ([exportFormatProvider]): [exportFile] makes this file.
  final DashExportFormat exportFormat;

  /// The active language and zone (dates in the sheet are on its clock).
  final DashFormat format;
  final Translator t;
  final DateTime Function()? _clock;

  DateTime get _now => (_clock ?? DateTime.now)();

  /// `-YYYY-MM-DD` (UTC, as `new Date().toISOString().slice(0, 10)`).
  String _stamp() => isoString(_now).substring(0, 10);

  /// The spec [exportFile] builds for [config]'s workbook. A table longer
  /// than one Excel sheet ([maxRows]) continues on further sheets, each with
  /// its own totals row: no row is dropped.
  WorkbookSpec workbookSpec(ExcelConfig config, {int? maxRows}) =>
      WorkbookSpec.of(
        logoUrl: config.logoUrl,
        [
          for (final s in config.sheets)
            switch (s) {
              ExcelSheet() => [
                for (final p in s.parts(maxRows)) _sheetSpec(p, config.meta),
              ],
              ExcelBlockSheet() => [_blockSheetSpec(s, config.meta)],
            },
        ].expand((l) => l).toList(),
      );

  /// Row 2 of every sheet (`drawHead`): its subtitle, the meta, and when.
  String _subtitle(String? subtitle, String? meta) {
    final generated =
        '${t('excel.generated', defaultValue: 'Generated')}: '
        '${format.fmtDateTimeFull(_now)}';
    return [
      subtitle,
      meta,
      generated,
    ].where((s) => s != null && s.isNotEmpty).join('  ·  ');
  }

  /// The stat pills of rows 4-5 (`drawHead`), sharing out the first
  /// [columns] columns, and never fewer columns than there are pills: a recipe
  /// book whose widest drink has one size is three columns and four pills,
  /// and sharing three among four put two pills on one cell, which the writer
  /// refused ("Export failed"). The [widths] under a money pill grow to its
  /// figure.
  static List<StatSpec> _stats(
    List<ExcelStat> stats,
    int columns,
    List<double> widths,
  ) {
    final out = <StatSpec>[];
    if (stats.isEmpty) return out;
    final across = columns > stats.length ? columns : stats.length;
    final span = across ~/ stats.length;
    final s = span < 1 ? 1 : span;
    for (var i = 0; i < stats.length; i++) {
      final stat = stats[i];
      final last = i * s + s - 1;
      if ((stat.value, stat.type) case (final num pounds, 'money')) {
        final under = [
          for (var c = i * s; c <= last && c < widths.length; c++) c,
        ];
        final has = under.fold<double>(0, (a, c) => a + widths[c]);
        final short = excelMoneyWidth(pounds, 12) - has;
        for (final c in short > 0 ? under : const <int>[]) {
          widths[c] += short / under.length;
        }
      }
      out.add(
        StatSpec(
          label: stat.label,
          value: stat.value,
          fromCol: excelColumnLetter(i * s),
          toCol: excelColumnLetter(last < across - 1 ? last : across - 1),
          numFmt: switch (stat.type) {
            'money' => '#,##0.00 "EGP"',
            'number' => '#,##0',
            _ => null,
          },
        ),
      );
    }
    return out;
  }

  SheetSpec _sheetSpec(ExcelSheet<Object?> sheet, String? meta) {
    final cols = sheet.columns;
    final types = sheet.columnTypes;
    final subtitle = _subtitle(sheet.subtitle, meta);
    final rows = [
      for (final raw in sheet.rawRows())
        [
          for (var c = 0; c < raw.length; c++)
            excelCellValue(raw[c], types[c], format.timezone),
        ],
    ];
    List<Object?>? totals;
    if (sheet.totals && sheet.rows.isNotEmpty) {
      const start = SheetSpec.firstDataRow;
      final end = start + sheet.rows.length - 1;
      String range(int i) {
        final column = excelColumnLetter(i);
        return '$column$start:$column$end';
      }

      final skip = sheet.notInTotals;
      final skipColumn = cols.indexWhere((c) => c.key == skip?.key);
      final criteria = [
        for (final v in skip?.values ?? const <String>[])
          ',${range(skipColumn)},"<>${v.replaceAll('"', '""')}"',
      ].join();
      totals = [
        for (var i = 0; i < cols.length; i++)
          cols[i].total
              ? ExcelFormula(
                  skip == null
                      ? 'SUM(${range(i)})'
                      : 'SUMIFS(${range(i)}$criteria)',
                )
              : i == 0
              ? t('excel.totals', defaultValue: 'TOTALS')
              : '',
      ];
    }
    final widths = <double>[
      for (final c in cols) c.width ?? 20,
      for (var i = cols.length; i < 6; i++) 18,
    ];
    for (final (i, type) in types.indexed) {
      if (type != ExcelColumnType.money && type != ExcelColumnType.moneyRaw) {
        continue;
      }
      // The widest figures it prints: its totals, or its largest and smallest.
      final sum = totals != null && cols[i].total;
      var low = 0.0;
      var high = 0.0;
      for (final row in rows) {
        final v = row[i];
        if (v is! num) continue;
        if (v > 0) {
          high = sum ? high + v : math.max(high, v.toDouble());
        } else {
          low = sum ? low + v : math.min(low, v.toDouble());
        }
      }
      widths[i] = math.max(
        widths[i],
        math.max(excelMoneyWidth(high, 10), excelMoneyWidth(low, 10)),
      );
    }
    final stats = _stats(sheet.stats, cols.length, widths);
    return SheetSpec(
      name: cleanSheetName(sheet.name),
      title: sheet.title,
      subtitle: subtitle,
      columns: [
        for (final (i, c) in cols.indexed)
          ColumnSpec(
            header: c.header,
            width: widths[i],
            numFmt: excelNumFmt(c.type),
          ),
      ],
      paddingWidths: widths.sublist(cols.length),
      stats: stats,
      rows: rows,
      totalsRow: totals,
    );
  }

  /// `buildBlockSheet`'s layout: from row 7, per group a band and a 6 pt
  /// spacer; per table its title (the note after it), the header band,
  /// zebra body rows from the first, bold footer rows (the first ruled
  /// above), the caption at [captionHeight], then a 10 pt gap. A body or
  /// footer row is padded with blanks to the table's columns.
  BlockSheetSpec _blockSheetSpec(ExcelBlockSheet sheet, String? meta) {
    final widths = [
      ...sheet.widths,
      for (var i = sheet.widths.length; i < 6; i++) 18.0,
    ];
    final rows = <BlockRowSpec>[];
    var r = BlockSheetSpec.firstRow;
    BlockRowSpec values(
      BlockRowKind kind,
      List<Object?> raw,
      int ncols, {
      bool zebra = false,
      bool ruled = false,
    }) {
      final cells = [...raw, for (var i = raw.length; i < ncols; i++) null];
      return BlockRowSpec(
        kind: kind,
        row: r,
        height: 20,
        cells: [for (final c in cells) _blockValue(c)],
        numFmts: [
          for (final c in cells) c is ExcelCell ? excelNumFmt(c.type) : null,
        ],
        zebra: zebra,
        ruled: ruled,
      );
    }

    for (final group in sheet.groups) {
      rows
        ..add(
          BlockRowSpec(
            kind: BlockRowKind.group,
            row: r,
            height: 24,
            text: group.group,
          ),
        )
        ..add(BlockRowSpec(kind: BlockRowKind.gap, row: r + 1, height: 6));
      r += 2;
      for (final block in group.blocks) {
        final ncols = math.max(1, block.header.length);
        final note = block.note;
        rows.add(
          BlockRowSpec(
            kind: BlockRowKind.title,
            row: r++,
            height: 22,
            text: block.title,
            note: note == null || note.isEmpty ? null : '   $note',
          ),
        );
        if (block.header.isNotEmpty) {
          rows.add(
            BlockRowSpec(
              kind: BlockRowKind.header,
              row: r++,
              height: 22,
              cells: block.header,
              numFmts: [for (final _ in block.header) null],
            ),
          );
        }
        for (final (i, cells) in block.rows.indexed) {
          rows.add(values(BlockRowKind.body, cells, ncols, zebra: i.isEven));
          r++;
        }
        for (final (i, cells) in (block.footer ?? const []).indexed) {
          rows.add(values(BlockRowKind.footer, cells, ncols, ruled: i == 0));
          r++;
        }
        final caption = block.caption;
        if (caption != null && caption.isNotEmpty) {
          rows.add(
            BlockRowSpec(
              kind: BlockRowKind.caption,
              row: r++,
              height: captionHeight(caption, widths),
              text: caption,
            ),
          );
        }
        rows.add(BlockRowSpec(kind: BlockRowKind.gap, row: r++, height: 10));
      }
    }
    return BlockSheetSpec(
      name: cleanSheetName(sheet.name),
      title: sheet.title,
      subtitle: _subtitle(sheet.subtitle, meta),
      widths: widths,
      stats: _stats(sheet.stats, sheet.widths.length, widths),
      rows: rows,
    );
  }

  /// A block cell's value (`cellOf` + `coerce`): an [ExcelCell] by its type,
  /// a plain one as text.
  Object? _blockValue(Object? cell) => cell is ExcelCell
      ? excelCellValue(cell.value, cell.type, format.timezone)
      : excelCellValue(cell, null, format.timezone);

  // ── The PDF of the same sheets ─────────────────────────────────────────
  //
  // A spreadsheet cannot carry its typeface; a PDF can. The backend draws the
  // pages (`POST /exports/pdf`) for both dashboards, in IBM Plex Sans Arabic,
  // embedded. This side turns the very sheets a workbook is built from into
  // that document, every value written out the way the dashboard shows it,
  // so a PDF and a workbook of one export always agree.

  /// The whole export, as the document the backend prints (`toPrintDoc`):
  /// named for the shop's today, right to left in Arabic.
  PrintDoc printDoc(ExcelConfig config) => PrintDoc(
    filename: '${config.filename}-${format.businessDate(_now)}',
    rtl: format.isArabic,
    sheets: [
      for (final s in config.sheets)
        switch (s) {
          ExcelSheet() => _printTable(s, config.meta),
          ExcelBlockSheet() => _printBlocks(s, config.meta),
        },
    ],
  );

  /// A stat pill's figure (`statValue`): money in pounds, a whole count.
  String _statValue(ExcelStat s) => switch ((s.value, s.type)) {
    (final num v, 'money') => format.fmtMoney(v * 100),
    (final num v, 'number') => format.fmtNumber(
      v,
      const NumberOptions(maximumFractionDigits: 0),
    ),
    (final v, _) => _jsString(v),
  };

  List<PrintStat> _printStats(AnyExcelSheet sheet) => [
    for (final s in sheet.stats)
      PrintStat(label: s.label, value: _statValue(s)),
  ];

  /// A sheet of tables: a band per group, then each table, its first column
  /// the row's label (from the start), the rest centred; portrait.
  PrintSheet _printBlocks(ExcelBlockSheet sheet, String? meta) {
    String cell(Object? c) => c is ExcelCell
        ? excelDisplayValue(c.value, c.type, format)
        : excelDisplayValue(c, null, format);
    List<String> cells(List<Object?> row, int n) => [
      for (var i = 0; i < n; i++) cell(i < row.length ? row[i] : null),
    ];
    final blocks = <PrintBlock>[];
    for (final group in sheet.groups) {
      blocks.add(PrintBlockGroup(text: group.group));
      for (final b in group.blocks) {
        final n = b.header.length;
        blocks.add(
          PrintBlockTable(
            title: b.title,
            note: b.note,
            columns: [
              for (final (i, header) in b.header.indexed)
                PrintColumn(
                  header: header,
                  width: i < sheet.widths.length ? sheet.widths[i] : 15,
                  align: i == 0 ? PrintAlign.start : PrintAlign.center,
                ),
            ],
            rows: [for (final r in b.rows) cells(r, n)],
            footer: [for (final r in b.footer ?? const []) cells(r, n)],
            caption: b.caption,
          ),
        );
      }
    }
    return PrintSheet(
      title: sheet.title,
      subtitle: _subtitle(sheet.subtitle, meta),
      stats: _printStats(sheet),
      landscape: false,
      blocks: blocks,
    );
  }

  /// A table sheet: one table across a landscape page, its values centred,
  /// and the totals band (the SUM of the `total` columns, TOTALS first).
  PrintSheet _printTable(ExcelSheet<Object?> sheet, String? meta) {
    final cols = sheet.columns;
    final types = sheet.columnTypes;
    final raw = sheet.rawRows();
    List<String>? totals;
    if (sheet.totals && raw.isNotEmpty) {
      final skip = sheet.notInTotals;
      final skipColumn = cols.indexWhere((c) => c.key == skip?.key);
      final counted = skip == null
          ? raw
          : raw.where((r) => !skip.values.contains(r[skipColumn]));
      totals = [
        for (var i = 0; i < cols.length; i++)
          if (cols[i].total)
            excelDisplayValue(
              counted.fold<num>(0, (sum, r) {
                final v = _jsNumberOf(r[i]);
                return sum + (v.isNaN ? 0 : v);
              }),
              types[i],
              format,
            )
          else
            i == 0 ? t('excel.totals', defaultValue: 'TOTALS') : '',
      ];
    }
    return PrintSheet(
      title: sheet.title,
      subtitle: _subtitle(sheet.subtitle, meta),
      stats: _printStats(sheet),
      landscape: true,
      blocks: [
        PrintBlockTable(
          columns: [
            for (final c in cols)
              PrintColumn(
                header: c.header,
                width: c.width ?? 20,
                align: PrintAlign.center,
              ),
          ],
          rows: [
            for (final r in raw)
              [
                for (var i = 0; i < r.length; i++)
                  excelDisplayValue(r[i], types[i], format),
              ],
          ],
          totals: totals,
        ),
      ],
    );
  }

  /// Every export in the app (the web's `exportFile`): the file, in the
  /// format chosen in the Export panel ([exportFormat]). Excel is the whole
  /// workbook; a PDF or a CSV is the sheet the panel picked ([pick]), a PDF
  /// unpicked the whole workbook.
  Future<ExportOutcome> exportFile(
    ExcelConfig config, [
    DashExportPick pick = const DashExportPick(),
  ]) async {
    switch (exportFormat) {
      case DashExportFormat.pdf:
        final ExcelConfig one;
        try {
          one = pickSheet(config, pick, DashExportFormat.pdf);
        } on Object catch (e, st) {
          return _failed(e, st);
        }
        return _savePdf(one);
      case DashExportFormat.csv:
        return _saveCsv(config, pick);
      case DashExportFormat.xlsx:
        return _saveWorkbook(config);
    }
  }

  /// The PDF of [config]'s sheets, saved as `<filename>-<YYYY-MM-DD>.pdf`:
  /// the outcomes exactly as the workbook's, except that a refusal reads in
  /// the server's own words (a document too large to print).
  Future<ExportOutcome> _savePdf(ExcelConfig config) async {
    if (config.sheets.every((s) => s.size == 0)) {
      return const ExportNothing();
    }
    try {
      final printer = pdf;
      if (printer == null) throw StateError('no PDF gateway');
      // A document past what the printer lays out goes out as several
      // files, in order: no row is left out.
      final docs = pdfParts(printDoc(config));
      var name = '';
      String? saved;
      for (final doc in docs) {
        final bytes = await printer.renderPdf(doc);
        name = '${doc.filename}.pdf';
        saved = await files.saveBytes(
          bytes,
          filename: name,
          mimeType: MimeTypes.pdf,
        );
      }
      final total = config.sheets.fold<int>(0, (s, sh) => s + sh.size);
      return ExportDone(
        rows: total,
        filename: name,
        savedTo: saved,
        doneMessage: docs.length > 1
            ? t(
                'excel.donePdfParts',
                args: {
                  'rows': format.fmtNumber(total),
                  'files': format.fmtNumber(docs.length),
                  'max': format.fmtNumber(pdfMaxRows),
                },
                defaultValue:
                    'Exported {{rows}} rows as {{files}} PDF files: one PDF '
                    'holds {{max}} rows.',
              )
            : config.doneMessage,
      );
    } on Object catch (e, st) {
      final refused = e is ApiException && e.message.isNotEmpty
          ? e.message
          : null;
      debugPrint('PDF export failed: $e\n$st');
      return ExportFailed(e, refused);
    }
  }

  /// The CSV of the sheet [pick] names (`csv.dart`), saved as
  /// `<filename>-<YYYY-MM-DD>.csv` on the shop's day.
  Future<ExportOutcome> _saveCsv(
    ExcelConfig config,
    DashExportPick pick,
  ) async {
    final ExcelConfig one;
    try {
      one = pickSheet(config, pick, DashExportFormat.csv);
    } on Object catch (e, st) {
      return _failed(e, st);
    }
    final sheet = one.sheets.firstOrNull;
    if (sheet is! ExcelSheet<Object?> || sheet.rows.isEmpty) {
      return const ExportNothing();
    }
    try {
      final name = '${one.filename}-${format.businessDate(_now)}.csv';
      final saved = await saveText(files, toCsv(sheet, format.timezone), name);
      return ExportDone(
        rows: sheet.rows.length,
        filename: name,
        savedTo: saved,
        doneMessage: config.doneMessage,
      );
    } on Object catch (e, st) {
      return _failed(e, st);
    }
  }

  /// The branded `.xlsx` of every sheet, saved as
  /// `<filename>-<YYYY-MM-DD>.xlsx`.
  Future<ExportOutcome> _saveWorkbook(ExcelConfig config) async {
    if (config.sheets.every((s) => s.size == 0)) {
      return const ExportNothing();
    }
    try {
      final spec = workbookSpec(config);
      final bytes = await exports.buildXlsx(spec);
      final name = '${config.filename}-${_stamp()}.xlsx';
      final saved = await files.saveBytes(
        bytes,
        filename: name,
        mimeType: MimeTypes.xlsx,
      );
      final total = config.sheets.fold<int>(0, (s, sh) => s + sh.size);
      final sheetCount = spec.allSheets.length;
      return ExportDone(
        rows: total,
        filename: name,
        savedTo: saved,
        // A table continued past one Excel sheet: say so.
        doneMessage: sheetCount > config.sheets.length
            ? t(
                'excel.doneSheets',
                args: {
                  'rows': format.fmtNumber(total),
                  'sheets': format.fmtNumber(sheetCount),
                  'max': format.fmtNumber(excelMaxRows),
                },
                defaultValue:
                    'Exported {{rows}} rows on {{sheets}} sheets: one Excel '
                    'sheet holds {{max}} rows.',
              )
            : config.doneMessage,
      );
    } on Object catch (e, st) {
      return _failed(e, st);
    }
  }

  /// The toast says only "Export failed": the cause goes to the log.
  static ExportFailed _failed(Object e, StackTrace st) {
    debugPrint('Export failed: $e\n$st');
    return ExportFailed(e);
  }
}

// ── export-all.ts ─────────────────────────────────────────────────────────

/// Excel's own limit, the rows of one sheet (`EXCEL_MAX_ROWS`). Not a cap:
/// [ExcelSheet.parts] continues a longer table on further sheets.
const int excelMaxRows = 1048576;

/// The rows one PDF document may carry, as the printer counts them
/// (`PDF_MAX_ROWS`; MadarRust `exports/pdf.rs` `MAX_ROWS`). Not a cap:
/// [pdfParts] saves a longer document as several files.
const int pdfMaxRows = 10000;

/// What a block costs of a document's rows, by the printer's count: a band
/// is 1, a table its rows, footer rows and header.
int _blockRows(PrintBlock b) => switch (b) {
  PrintBlockTable() => (b.rows?.length ?? 0) + (b.footer?.length ?? 0) + 1,
  _ => 1,
};

/// A document as the files the printer can lay out (the web's `pdfParts`):
/// itself when it fits, else its sheets and tables in order across several
/// documents of at most [max] rows each, named `…-part-N-of-M`. A table that
/// does not fit continues in the next file under the same header; its footer
/// and totals stay with its last rows; a table that fits a file of its own
/// is never cut. No row is dropped.
List<PrintDoc> pdfParts(PrintDoc doc, [int max = pdfMaxRows]) {
  final all = doc.sheets.fold<int>(
    0,
    (n, s) => n + s.blocks.fold<int>(0, (m, b) => m + _blockRows(b)),
  );
  if (all <= max) return [doc];
  // Per file: the sheets it holds, each the source sheet and its blocks here.
  final files = <List<(PrintSheet, List<PrintBlock>)>>[[]];
  var room = max;
  for (final sheet in doc.sheets) {
    // The sheet's head opens it in every file it reaches.
    List<PrintBlock>? open;
    void next() {
      files.add([]);
      room = max;
      open = null;
    }

    void put(PrintBlock block) {
      final into = open ??= () {
        final blocks = <PrintBlock>[];
        files.last.add((sheet, blocks));
        return blocks;
      }();
      into.add(block);
      room -= _blockRows(block);
    }

    for (final block in sheet.blocks) {
      final cost = _blockRows(block);
      if (cost <= room) {
        put(block);
        continue;
      }
      if (block is! PrintBlockTable || cost <= max) {
        next();
        put(block);
        continue;
      }
      // A table longer than a file: its rows run on, file after file.
      final rows = block.rows ?? const <List<String>>[];
      final tail = (block.footer?.length ?? 0) + 1;
      var at = 0;
      while (at < rows.length) {
        // Too little room for the header and a row: the next file.
        if (room < 2) next();
        final left = rows.length - at;
        final last = left + tail <= room;
        final take = last ? left : math.min(left, room - 1);
        put(
          PrintBlockTable(
            title: block.title,
            note: block.note,
            caption: block.caption,
            columns: block.columns,
            rows: rows.sublist(at, at + take),
            footer: last ? block.footer : const [],
            totals: last ? block.totals : null,
          ),
        );
        at += take;
        if (!last && at < rows.length) next();
      }
    }
  }
  final kept = [
    for (final f in files)
      if (f.isNotEmpty) f,
  ];
  return [
    for (final (i, f) in kept.indexed)
      PrintDoc(
        filename: '${doc.filename}-part-${i + 1}-of-${kept.length}',
        rtl: doc.rtl,
        sheets: [
          for (final (sheet, blocks) in f)
            PrintSheet(
              title: sheet.title,
              subtitle: sheet.subtitle,
              stats: sheet.stats,
              landscape: sheet.landscape,
              blocks: blocks,
            ),
        ],
      ),
  ];
}

/// Rows asked for per request while walking (`PAGE`).
const int exportPageSize = 500;

/// Marks a read as part of an export (`EXPORT_REQUEST`): pass as headers.
const Map<String, String> exportRequestHeaders = {'X-Madar-Export': '1'};

/// The API with [headers] on every request over [inner] (the generated
/// client has no per-call headers): an export's re-reads pass
/// [exportRequestHeaders], so the backend counts them against the export
/// budget. The added headers win on a clash.
DashboardApi apiWithHeaders(ApiTransport inner, Map<String, String> headers) =>
    DashboardApi(_HeaderTransport(inner, headers));

class _HeaderTransport implements ApiTransport {
  _HeaderTransport(this.inner, this.headers);

  final ApiTransport inner;
  final Map<String, String> headers;

  ApiRequest _with(ApiRequest r) => ApiRequest(
    method: r.method,
    path: r.path,
    query: r.query,
    body: r.body,
    files: r.files,
    headers: {...r.headers, ...headers},
  );

  @override
  Future<ApiResponse> send(ApiRequest request) => inner.send(_with(request));

  @override
  Stream<String> stream(ApiRequest request) => inner.stream(_with(request));
}

/// One slice of a paged list.
class ExportPage<T> {
  const ExportPage(this.rows, {this.total});

  final List<T> rows;

  /// The endpoint's total, when it reports one.
  final int? total;
}

/// A walking export's rows so far, out of [total] when the endpoint
/// reports one.
typedef ExportProgress = ({int rows, int? total});

/// The walking export that is running (null: none): [fetchAllPages] reports
/// each page here, and the Export button that started it shows the count and
/// a cancel (`DashExportRunScope`, filled by `DashKitScope`). A running
/// export is never interrupted by a question: only by [cancel].
class ExportRun extends Notifier<ExportProgress?> {
  bool _cancelled = false;

  @override
  ExportProgress? build() => null;

  /// Stops the walk at its next page: nothing is saved ([ExportCancelled]).
  void cancel() => _cancelled = state != null;

  void _start() {
    _cancelled = false;
    state = (rows: 0, total: null);
  }

  void _check() {
    if (_cancelled) throw const ExportCancelled();
  }

  void _report(int rows, int? total) {
    _check();
    state = (rows: rows, total: total);
  }

  void _done() {
    _cancelled = false;
    state = null;
  }
}

final exportRunProvider = NotifierProvider<ExportRun, ExportProgress?>(
  ExportRun.new,
);

/// The person cancelled a running export: not a failure. Nothing was saved.
class ExportCancelled implements Exception {
  const ExportCancelled();

  /// `export.progress.cancelled`: an info toast, never an error one.
  String message(Translator t) => t(
    'export.progress.cancelled',
    defaultValue: 'Export cancelled. Nothing was saved.',
  );
}

/// Waits in a row on one page before a paced walk gives up.
const int exportPaceWaits = 20;

/// One page of a walk, waited for: past an export's first pages the backend
/// serves them as ordinary requests, and answers `429 RATE_LIMITED` with
/// `retry_after_seconds` when the person's allowance is spent. The walk
/// waits that long (2 s unsaid; 250 ms to 30 s) and asks for the SAME page
/// again, [exportPaceWaits] times at most; a cancel stops a wait at once.
/// `EXPORT_RATE_LIMITED` (too many exports) is a refusal, never retried.
Future<T> _paced<T>(Future<T> Function() read, ExportRun? run) async {
  for (var waits = 0; ; waits++) {
    try {
      return await read();
    } on ApiException catch (e) {
      if (e.status != 429 ||
          e.code != 'RATE_LIMITED' ||
          waits >= exportPaceWaits) {
        rethrow;
      }
      final d = e.details;
      final said = d is Map ? d['retry_after_seconds'] : null;
      var left = (said is num ? said * 1000 : 2000).clamp(250, 30000).toInt();
      while (left > 0) {
        run?._check();
        final nap = math.min(left, 250);
        await Future<void>.delayed(Duration(milliseconds: nap));
        left -= nap;
      }
      run?._check();
    }
  }
}

/// Walks a list by a KEYSET cursor to the end (`fetchAllByCursor`): each page
/// asks for the rows after the last one received ([cursorOf] of it), so a row
/// that leaves the list mid-walk (merged, erased, a member joining during a
/// non-members export) cannot push another out of the file, as it could with
/// offsets (customer sweep review F6). The offset of the rows received so far
/// goes too: a server that has the cursor ignores it, an older one that does
/// not still pages by it, so a new dashboard on an old server exports every
/// row rather than the first page. Stops on an empty page, or when a page
/// brings nothing new or the cursor would not move (a server that ignores
/// both would otherwise send the same page forever); [idOf] drops a row the
/// walk already holds. With [run], pages are reported and the walk can be
/// cancelled.
Future<List<T>> fetchAllByCursor<T>(
  Future<ExportPage<T>> Function(String? after, int offset, int limit) page, {
  required String Function(T row) cursorOf,
  ExportRun? run,
  Object? Function(T row)? idOf,
}) async {
  final out = <T>[];
  final seen = <Object?>{};
  String? after;
  var offset = 0;
  try {
    run?._start();
    for (;;) {
      final p = await _paced(() => page(after, offset, exportPageSize), run);
      // A page that ends where the last one did is a repeat, not new rows.
      final next = p.rows.isEmpty ? null : cursorOf(p.rows.last);
      final repeat = next == null || next == after;
      final before = out.length;
      if (!repeat) {
        for (final row in p.rows) {
          if (idOf == null || seen.add(idOf(row))) out.add(row);
        }
      }
      run?._report(out.length, p.total);
      if (repeat || out.length == before) break;
      after = next;
      offset += p.rows.length;
    }
  } finally {
    run?._done();
  }
  return out;
}

/// Walks a paged endpoint to the end (`fetchAllPages`): stops on an EMPTY
/// page (never a short one: endpoints clamp the limit), advances by what
/// arrived, and never refuses or stops on a row count (owner, 2026-12-04: a
/// large export is confirmed first, never capped). With [run] (`ref.read(exportRunProvider.notifier)`) each
/// page is reported and the walk can be cancelled ([ExportCancelled]).
///
/// [idOf] is a row's identity: lists are walked by offset, newest first, and
/// a row added at the top while the walk runs pushes every page down by one,
/// so the last row of one page comes again at the top of the next. Each row
/// is kept once (sweep FDASH-U3); required, so no walk forgets it.
/// A row whose identity is null is kept as it comes (FDASH-U4).
Future<List<T>> fetchAllPages<T>(
  Future<ExportPage<T>> Function(int offset, int limit) page, {
  required Object? Function(T row) idOf,
  ExportRun? run,
}) async {
  final out = <T>[];
  final seen = <Object?>{};
  var offset = 0;
  try {
    run?._start();
    for (;;) {
      final p = await _paced(() => page(offset, exportPageSize), run);
      final total = p.total;
      for (final row in p.rows) {
        final id = idOf(row);
        if (id == null || seen.add(id)) out.add(row);
      }
      run?._report(out.length, total);
      if (p.rows.isEmpty) break;
      if (total != null && out.length >= total) break;
      offset += p.rows.length;
    }
  } finally {
    run?._done();
  }
  return out;
}
