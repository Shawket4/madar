// excel.ts / export-all.ts / download.ts, over the recording gateways.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        PrintBlock,
        PrintBlockGroup,
        PrintBlockTable,
        PrintColumn,
        PrintDoc,
        PrintSheet,
        PublicBrand;
import 'package:dashboard_api/mock.dart' show MockResponse, MockServer;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/mock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/rig.dart';

class Row {
  const Row(this.name, this.total, this.at, {this.paid = true, this.qty = 1});

  final String name;
  final int total;
  final String at;
  final bool paid;
  final int qty;
}

Strings _strings() => Strings({
  'en': parseStringTable(File('assets/i18n/en.json').readAsStringSync()),
  'ar': parseStringTable(File('assets/i18n/ar.json').readAsStringSync()),
});

void main() {
  final now = DateTime.utc(2026, 10, 8, 7, 30);
  final strings = _strings();
  late RecordingExportGateway exports;
  late RecordingFileGateway files;
  late RecordingPdfGateway pdfs;
  DashExporter exporter([
    String lang = 'en',
    DashExportFormat exportFormat = DashExportFormat.xlsx,
    DateTime? at,
  ]) => DashExporter(
    exports: exports,
    files: files,
    pdf: pdfs,
    exportFormat: exportFormat,
    format: DashFormat(lang: lang, clock: () => at ?? now),
    t: Translator(strings, lang),
    clock: () => at ?? now,
  );

  setUp(() {
    exports = RecordingExportGateway();
    files = RecordingFileGateway();
    pdfs = RecordingPdfGateway();
  });

  final rows = [
    const Row('Latte, oat', 6500, '2026-10-07T21:30:00Z', qty: 2),
    const Row('Espresso "double"', 4000, '2026-10-08T06:15:00Z', paid: false),
  ];
  final sheet = ExcelSheet<Row>(
    name: 'Orders: Oct/2026 [Maadi]*?',
    title: 'Orders',
    subtitle: 'Maadi',
    rows: rows,
    totals: true,
    stats: const [
      ExcelStat(label: 'Revenue', value: 105, type: 'money'),
      ExcelStat(label: 'Orders', value: 2, type: 'number'),
    ],
    columns: [
      ExcelColumn(header: 'Item', accessor: (r) => r.name),
      ExcelColumn(
        header: 'Total',
        accessor: (r) => r.total,
        type: ExcelColumnType.money,
        total: true,
      ),
      ExcelColumn(
        header: 'At',
        accessor: (r) => r.at,
        type: ExcelColumnType.dateTime,
        width: 24,
      ),
      ExcelColumn(
        header: 'Paid',
        accessor: (r) => r.paid,
        type: ExcelColumnType.bool,
      ),
      ExcelColumn(
        header: 'Qty',
        accessor: (r) => r.qty,
        type: ExcelColumnType.integer,
        total: true,
      ),
    ],
  );

  group('money in a workbook', () {
    List<double> widths(int piastres) {
      final spec = exporter().workbookSpec(
        ExcelConfig(
          filename: 'audit',
          sheets: [
            ExcelSheet<int>(
              name: 'Audit',
              title: 'Audit',
              rows: [piastres - 100, 100],
              totals: true,
              stats: [
                const ExcelStat(label: 'Events', value: 2, type: 'number'),
                ExcelStat(
                  label: 'Total amount',
                  value: piastres / 100,
                  type: 'money',
                ),
              ],
              columns: [
                ExcelColumn(header: 'Reason', accessor: (_) => 'a', width: 24),
                ExcelColumn(
                  header: 'Events',
                  accessor: (_) => 1,
                  type: ExcelColumnType.integer,
                  width: 14,
                ),
                ExcelColumn(
                  header: 'Amount',
                  accessor: (r) => r,
                  type: ExcelColumnType.money,
                  total: true,
                  width: 15,
                ),
              ],
            ),
          ],
        ),
      );
      return [for (final c in spec.sheets.single.columns) c.width];
    }

    test('keeps the columns\' own widths while every figure fits', () {
      expect(widths(45000), [24, 14, 15]);
    });

    test('widens a column its total or the figure over it would fill with '
        '#####', () {
      // 1,234,567.00 EGP: 16 characters, at 12 points over Events and 10 in
      // the totals row.
      final [reason, events, amount] = widths(123456700);
      expect(reason, 24);
      expect(events, greaterThanOrEqualTo(20));
      expect(amount, greaterThanOrEqualTo(17));
    });
  });

  group('ADM-APP-126: exportFile', () {
    test('builds the sheet exactly as buildSheet lays it out', () async {
      final out = await exporter().exportFile(
        ExcelConfig(filename: 'orders', meta: 'Sabah Coffee', sheets: [sheet]),
      );
      expect(out, isA<ExportDone>());
      final done = out as ExportDone;
      expect(done.rows, 2);
      expect(done.filename, 'orders-2026-10-08.xlsx');
      expect(files.saved.single.filename, 'orders-2026-10-08.xlsx');
      expect(files.saved.single.mimeType, MimeTypes.xlsx);
      expect(done.message(Translator(strings, 'en')), 'Exported 2 rows');

      final s = exports.built.single.sheets.single;
      expect(s.name, 'Orders Oct2026 Maadi');
      expect(s.title, 'Orders');
      expect(
        s.subtitle,
        'Maadi  ·  Sabah Coffee  ·  Generated: 08 Oct 2026, 10:30 AM',
      );
      expect(s.columns.map((c) => c.header), [
        'Item',
        'Total',
        'At',
        'Paid',
        'Qty',
      ]);
      expect(s.columns.map((c) => c.numFmt), [
        null, '#,##0.00 "EGP"', 'dd mmm yyyy hh:mm AM/PM', null, '#,##0', //
      ]);
      expect(s.columns.map((c) => c.width), [20, 20, 24, 20, 20]);
      expect(s.paddingWidths, [18]);
      // Money in pounds, dates as Excel serials on the branch's clock.
      expect(s.rows[0][0], 'Latte, oat');
      expect(s.rows[0][1], 65.0);
      expect(
        s.rows[0][2],
        toExcelDateSerial(
          DateTime.parse('2026-10-07T21:30:00Z'),
          'Africa/Cairo',
        ),
      );
      expect(s.rows[0][3], '✓');
      expect(s.rows[1][3], '—');
      expect(s.rows[0][4], 2);
      // Stat pills spread over the columns.
      expect(s.stats.map((x) => '${x.fromCol}:${x.toCol}'), ['A:B', 'C:D']);
      expect(s.stats.first.numFmt, '#,##0.00 "EGP"');
      // SUM over the data rows (8..9).
      final totals = s.totalsRow!;
      expect(totals[0], 'TOTALS');
      expect((totals[1]! as ExcelFormula).formula, 'SUM(B8:B9)');
      expect(totals[2], '');
      expect((totals[4]! as ExcelFormula).formula, 'SUM(E8:E9)');
      // The spec is plain JSON for the core's writer.
      final j = json.decode(json.encode(exports.built.single.toJson())) as Map;
      expect((j['sheets'] as List).single['totals_row'][1], {
        'formula': 'SUM(B8:B9)',
      });
      // Ink on paper (owner, 2026-11-25): every export token is ink.
      expect(j['palette']['brand'], 'FF14181E');
      expect(j['palette']['accent'], 'FF14181E');
      expect(j['palette']['text'], 'FF14181E');
    });

    test('Arabic words in the generated sheet', () async {
      await exporter(
        'ar',
      ).exportFile(ExcelConfig(filename: 'o', sheets: [sheet]));
      final s = exports.built.single.sheets.single;
      expect(s.totalsRow![0], strings.translate('ar', 'excel.totals'));
      expect(s.subtitle, contains(strings.translate('ar', 'excel.generated')));
    });

    test('nothing to export, and a failure, say so', () async {
      final empty = ExcelSheet<Row>(
        name: 'x',
        title: 'x',
        rows: const [],
        columns: sheet.columns,
      );
      final nothing = await exporter().exportFile(
        ExcelConfig(filename: 'x', sheets: [empty]),
      );
      expect(nothing, isA<ExportNothing>());
      expect(nothing.message(Translator(strings, 'en')), 'Nothing to export');
      expect(exports.built, isEmpty);
      exports.failNext = StateError('disk full');
      final failed = await exporter().exportFile(
        ExcelConfig(filename: 'x', sheets: [sheet]),
      );
      expect(failed, isA<ExportFailed>());
      expect(
        failed.message(Translator(strings, 'ar')),
        strings.translate('ar', 'excel.failed'),
      );
    });

    test('helpers: column letters, sheet names, cell values', () {
      expect(excelColumnLetter(0), 'A');
      expect(excelColumnLetter(25), 'Z');
      expect(excelColumnLetter(26), 'AA');
      expect(excelColumnLetter(701), 'ZZ');
      expect(cleanSheetName('a' * 40), 'a' * 31);
      expect(excelCellValue('12.5', ExcelColumnType.number, 'UTC'), 12.5);
      expect(excelCellValue('', ExcelColumnType.number, 'UTC'), 0);
      expect(excelCellValue('x', ExcelColumnType.integer, 'UTC'), 0);
      expect(excelCellValue('nope', ExcelColumnType.date, 'UTC'), isNull);
      expect(excelCellValue('abc', ExcelColumnType.money, 'UTC'), 0);
      expect(excelCellValue(0, ExcelColumnType.bool, 'UTC'), '—');
      expect(excelCellValue(3.0, null, 'UTC'), '3');
      expect(excelCellValue(null, ExcelColumnType.text, 'UTC'), isNull);
    });
  });

  // excel.test.ts "stat pills": a recipe book with costs on a menu whose
  // widest drink has one size is three columns and four pills. Shared out
  // over the columns, two pills landed on one cell and the writer refused
  // the merge ("Export failed"). They spread over at least as many columns
  // as there are pills.
  group('stat pills', () {
    test('fit however few columns a sheet has', () {
      final book = exporter().workbookSpec(
        const ExcelConfig(
          filename: 'x',
          sheets: [
            ExcelBlockSheet(
              name: 'Recipes',
              title: 'Recipes',
              stats: [
                ExcelStat(label: 'Items', value: 1, type: 'number'),
                ExcelStat(label: 'With a recipe', value: 1, type: 'number'),
                ExcelStat(label: 'No recipe yet', value: 0, type: 'number'),
                ExcelStat(
                  label: 'Sizes missing costs',
                  value: 1,
                  type: 'number',
                ),
              ],
              widths: [34, 9, 15],
              groups: [],
            ),
          ],
        ),
      );
      final pills = (book.toJson()['sheets'] as List).single['stats'] as List;
      expect(
        [for (final p in pills) '${p['from_col']}:${p['to_col']}'],
        ['A:A', 'B:B', 'C:C', 'D:D'],
      );
    });
  });

  // excel.test.ts "a sheet of tables": the same sheet, laid out into the
  // spec the core's writer draws (rust-core xlsx.rs reads this layout back).
  group('a sheet of tables (buildBlockSheet)', () {
    const recipes = ExcelBlockSheet(
      name: 'Recipes',
      title: 'Recipes',
      stats: [ExcelStat(label: 'Items', value: 1, type: 'number')],
      widths: [30, 8, 14, 14],
      groups: [
        ExcelGroup(
          group: 'Coffee',
          blocks: [
            ExcelBlock(
              title: 'Latte',
              note: 'Follows Flat white',
              header: ['Ingredient', 'Unit', 'Small', 'Large'],
              rows: [
                [
                  'Espresso beans',
                  'g',
                  ExcelCell(18, ExcelColumnType.quantity),
                  ExcelCell(18.5, ExcelColumnType.quantity),
                ],
                [
                  'Vanilla syrup',
                  'ml',
                  null,
                  ExcelCell(20, ExcelColumnType.quantity),
                ],
              ],
              footer: [
                [
                  'Cost',
                  null,
                  ExcelCell(205, ExcelColumnType.money),
                  ExcelCell(285, ExcelColumnType.money),
                ],
              ],
              caption: "How it's made: 1. Pull a double shot",
            ),
          ],
        ),
      ],
    );
    const egp = '#,##0.00 "EGP"';

    test('every sheet\'s head, then the group band and each table in order, '
        'from row 7', () async {
      final out = await exporter().exportFile(
        const ExcelConfig(
          filename: 'recipes',
          meta: 'Coffee',
          sheets: [recipes],
          doneMessage: 'Exported 1 recipe',
        ),
      );
      expect(out, isA<ExportDone>());
      expect(files.saved.single.filename, 'recipes-2026-10-08.xlsx');
      final built = exports.built.single;
      expect(built.sheets, isEmpty, reason: 'no table sheet in this book');
      final s = built.allSheets.single as BlockSheetSpec;
      expect(s.name, 'Recipes');
      expect(s.title, 'Recipes');
      expect(s.subtitle, 'Coffee  ·  Generated: 08 Oct 2026, 10:30 AM');
      // Padded to six, like every sheet.
      expect(s.widths, [30, 8, 14, 14, 18, 18]);
      // The pills share out the table's own columns, not the padding.
      expect(s.stats.single.label, 'Items');
      expect('${s.stats.single.fromCol}:${s.stats.single.toCol}', 'A:D');
      expect(s.stats.single.numFmt, '#,##0');

      String line(BlockRowSpec r) =>
          '${r.row} ${r.kind.name} ${r.height}'
          '${r.text == null ? '' : ' "${r.text}"'}'
          '${r.note == null ? '' : ' note "${r.note}"'}'
          '${r.cells.isEmpty ? '' : ' ${r.cells}'}'
          '${r.zebra ? ' zebra' : ''}${r.ruled ? ' ruled' : ''}';
      expect(s.rows.map(line), [
        '7 group 24 "Coffee"',
        '8 gap 6',
        '9 title 22 "Latte" note "   Follows Flat white"',
        '10 header 22 [Ingredient, Unit, Small, Large]',
        '11 body 20 [Espresso beans, g, 18, 18.5] zebra',
        // A size without the line is a blank, still striped (white).
        '12 body 20 [Vanilla syrup, ml, null, 20]',
        // Money is piastres ÷ 100, bold, ruled above.
        '13 footer 20 [Cost, null, 2.05, 2.85] ruled',
        '14 caption 18 "How it\'s made: 1. Pull a double shot"',
        '15 gap 10',
      ]);
      // No fixed decimals on a quantity (Excel's General); EGP on money.
      expect(s.rows[4].numFmts, [null, null, null, null]);
      expect(s.rows[6].numFmts, [null, null, egp, egp]);

      final j = json.decode(json.encode(built.toJson())) as Map;
      final sheet = (j['sheets'] as List).single as Map;
      expect(sheet['kind'], 'blocks');
      expect(sheet['widths'], [30, 8, 14, 14, 18, 18]);
      expect((sheet['rows'] as List)[6], {
        'kind': 'footer',
        'row': 13,
        'height': 20,
        'cells': ['Cost', null, 2.05, 2.85],
        'num_fmts': [null, null, egp, egp],
        'ruled': true,
      });
      expect((sheet['rows'] as List)[2], {
        'kind': 'title',
        'row': 9,
        'height': 22,
        'text': 'Latte',
        'note': '   Follows Flat white',
      });
    });

    test('counts tables, not rows, and says what it was told to', () async {
      final out = await exporter().exportFile(
        const ExcelConfig(
          filename: 'recipes',
          sheets: [recipes],
          doneMessage: 'Exported 1 recipe',
        ),
      );
      expect((out as ExportDone).rows, 1);
      expect(out.message(Translator(strings, 'en')), 'Exported 1 recipe');
      final nothing = await exporter().exportFile(
        const ExcelConfig(
          filename: 'recipes',
          sheets: [
            ExcelBlockSheet(
              name: 'Recipes',
              title: 'Recipes',
              widths: [30],
              groups: [],
            ),
          ],
        ),
      );
      expect(nothing, isA<ExportNothing>());
    });

    test('a table with no header, a note-less title, no caption', () {
      final spec = exporter().workbookSpec(
        const ExcelConfig(
          filename: 'r',
          sheets: [
            ExcelBlockSheet(
              name: 'R',
              title: 'R',
              widths: [34],
              groups: [
                ExcelGroup(
                  group: 'No recipe yet',
                  blocks: [
                    ExcelBlock(
                      title: '2 items',
                      note: '',
                      header: ['Item'],
                      rows: [
                        ['Water'],
                        ['Tea  ·  Hot'],
                      ],
                    ),
                    ExcelBlock(title: 'Bare', header: [], rows: []),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      final s = spec.allSheets.single as BlockSheetSpec;
      expect(s.rows.map((r) => '${r.row} ${r.kind.name}'), [
        '7 group',
        '8 gap',
        '9 title',
        '10 header',
        '11 body',
        '12 body',
        '13 gap',
        '14 title',
        '15 gap',
      ]);
      expect(s.rows[2].note, isNull, reason: 'an empty note is no note');
      expect(s.stats, isEmpty);
    });

    test('a book and a table sheet in one workbook, in order; the table '
        'sheet\'s JSON is unchanged', () async {
      final spec = exporter().workbookSpec(
        ExcelConfig(filename: 'r', sheets: [recipes, sheet]),
      );
      expect(spec.allSheets.map((s) => s.runtimeType), [
        BlockSheetSpec,
        SheetSpec,
      ]);
      expect(spec.sheets.single.title, 'Orders');
      final j = json.decode(json.encode(spec.toJson())) as Map;
      final sheets = j['sheets'] as List;
      expect(sheets.first['kind'], 'blocks');
      expect((sheets.last as Map).keys, [
        'name',
        'title',
        'subtitle',
        'columns',
        'padding_widths',
        'stats',
        'rows',
        'totals_row',
        'header_row',
        'first_data_row',
      ]);
    });

    test('a CSV is never a sheet of tables: the recipe book\'s CSV is its '
        'flat sheet, without asking', () async {
      final csv = exporter('en', DashExportFormat.csv);
      final out = await csv.exportFile(
        ExcelConfig(filename: 'lines', sheets: [recipes, sheet]),
      );
      expect(out, isA<ExportDone>());
      expect(files.saved.single.bytes.take(3), [0xEF, 0xBB, 0xBF]);
      expect(files.saved.single.asString, startsWith('Item,Total,At'));
      final none = await csv.exportFile(
        const ExcelConfig(filename: 'lines', sheets: [recipes]),
      );
      expect(none, isA<ExportFailed>(), reason: 'it has no CSV');
      expect(files.saved, hasLength(1));
    });

    test('captionHeight: one 12 pt line per width-unit-and-a-tenth, at '
        'least 18', () {
      const widths = <double>[34, 9, 15, 15, 18, 18]; // 109 → 119 a line
      expect(captionHeight('short', widths), 18);
      expect(captionHeight('a\nb\nc', widths), 42);
      expect(captionHeight('x' * 120, widths), 30);
      expect(
        captionHeight('x' * 10, const <double>[2]),
        18,
        reason: '20 a line',
      );
      expect(captionHeight('x' * 41, const <double>[2]), 42);
    });

    test('quantity: an amount as it is, in General', () {
      expect(excelNumFmt(ExcelColumnType.quantity), isNull);
      expect(excelCellValue(18.0, ExcelColumnType.quantity, 'UTC'), 18);
      expect(excelCellValue('12.25', ExcelColumnType.quantity, 'UTC'), 12.25);
      expect(excelCellValue('x', ExcelColumnType.quantity, 'UTC'), 0);
      expect(
        const ExcelCell(18, ExcelColumnType.quantity),
        const ExcelCell(18.0, ExcelColumnType.quantity),
      );
      expect(
        const ExcelCell(18, ExcelColumnType.quantity),
        isNot(const ExcelCell(18, ExcelColumnType.money)),
      );
    });
  });

  group('the PDF of an export (toPrintDoc, exportFile as PDF)', () {
    // The web's "the PDF of an export" (excel.test.ts), over the same sheets.
    const book = ExcelBlockSheet(
      name: 'Recipes',
      title: 'Recipes',
      stats: [ExcelStat(label: 'Items', value: 8, type: 'number')],
      widths: [34, 9, 15],
      groups: [
        ExcelGroup(
          group: 'Hot drinks',
          blocks: [
            ExcelBlock(
              title: 'Latte',
              note: 'Follows Flat white',
              header: ['Ingredient', 'Unit', 'One size'],
              rows: [
                [
                  'Espresso beans',
                  'g',
                  ExcelCell(18.5, ExcelColumnType.quantity),
                ],
              ],
              footer: [
                ['Cost', null, ExcelCell(2470, ExcelColumnType.money)],
                ['Food cost', null, ExcelCell(0.412, ExcelColumnType.percent)],
              ],
              caption: "How it's made",
            ),
          ],
        ),
      ],
    );
    final lines = ExcelSheet<(String, int)>(
      name: 'Lines',
      title: 'Lines',
      totals: true,
      columns: [
        ExcelColumn(header: 'Item', accessor: (r) => r.$1),
        ExcelColumn(
          header: 'Line cost',
          accessor: (r) => r.$2,
          type: ExcelColumnType.money,
          total: true,
        ),
      ],
      rows: const [('Latte', 1620), ('Latte', 850)],
    );
    final config = ExcelConfig(
      filename: 'Madar-Recipes',
      meta: 'Coffee',
      sheets: [book, lines],
    );

    test('is the same sheets, every value written out the way the '
        'dashboard shows it', () {
      final doc = exporter().printDoc(config);
      expect(doc.filename, 'Madar-Recipes-2026-10-08');
      expect(doc.rtl, isFalse);
      final [b, l] = doc.sheets;
      expect(b.title, 'Recipes');
      expect(b.subtitle, 'Coffee  ·  Generated: 08 Oct 2026, 10:30 AM');
      expect(b.stats!.map((s) => s.toJson()), [
        {'label': 'Items', 'value': '8'},
      ]);
      expect(b.landscape, isFalse);
      expect(b.blocks[0], isA<PrintBlockGroup>());
      expect(b.blocks[0].toJson(), {'kind': 'group', 'text': 'Hot drinks'});
      final latte = b.blocks[1] as PrintBlockTable;
      expect(latte.toJson(), {
        'kind': 'table',
        'caption': "How it's made",
        'columns': [
          {'align': 'start', 'header': 'Ingredient', 'width': 34.0},
          {'align': 'center', 'header': 'Unit', 'width': 9.0},
          {'align': 'center', 'header': 'One size', 'width': 15.0},
        ],
        'footer': [
          ['Cost', '', 'EGP 24.70'],
          ['Food cost', '', '41.2%'],
        ],
        'note': 'Follows Flat white',
        'rows': [
          ['Espresso beans', 'g', '18.5'],
        ],
        'title': 'Latte',
      });
      expect(l.landscape, isTrue);
      final table = l.blocks.single as PrintBlockTable;
      expect(table.columns.map((c) => c.toJson()), [
        {'align': 'center', 'header': 'Item', 'width': 20.0},
        {'align': 'center', 'header': 'Line cost', 'width': 20.0},
      ]);
      expect(table.rows, [
        ['Latte', 'EGP 16.20'],
        ['Latte', 'EGP 8.50'],
      ]);
      // The totals band: a SUM of the `total` columns, TOTALS first.
      expect(table.totals, ['TOTALS', 'EGP 24.70']);
    });

    test('Arabic: right to left, the Arabic words and money shape, Western '
        'digits', () {
      final doc = exporter('ar').printDoc(config);
      expect(doc.rtl, isTrue);
      final ar = DashFormat(lang: 'ar', clock: () => now);
      final table = doc.sheets[1].blocks.single as PrintBlockTable;
      expect(table.totals, [
        strings.translate('ar', 'excel.totals'),
        ar.fmtMoney(2470),
      ]);
      expect(table.totals![1], contains('24.70'));
      expect(
        doc.sheets[0].subtitle,
        contains(strings.translate('ar', 'excel.generated')),
      );
    });

    test('named for the shop\'s today, not UTC\'s', () {
      // 22:30 UTC on the 7th is 01:30 on the 8th in Cairo.
      final late = DateTime.utc(2026, 10, 7, 22, 30);
      expect(
        exporter('en', DashExportFormat.xlsx, late).printDoc(config).filename,
        'Madar-Recipes-2026-10-08',
      );
    });

    test('a cell as the person reads it (displayValue)', () {
      const f = DashFormat(lang: 'en');
      String v(Object? raw, ExcelColumnType? type) =>
          excelDisplayValue(raw, type, f);
      expect(v(null, ExcelColumnType.money), '');
      expect(v('', ExcelColumnType.number), '');
      expect(v(2470, ExcelColumnType.money), 'EGP 24.70');
      expect(v('n/a', ExcelColumnType.money), 'n/a');
      expect(v(16.2, ExcelColumnType.moneyRaw), 'EGP 16.20');
      expect(v(1234.5, ExcelColumnType.number), '1,234.50');
      expect(v('12', ExcelColumnType.number), '12.00');
      expect(v(3.6, ExcelColumnType.integer), '4');
      expect(v(-2, ExcelColumnType.integer), '−2');
      expect(v(0.412, ExcelColumnType.percent), '41.2%');
      expect(v(0.12345, ExcelColumnType.quantity), '0.123');
      expect(v(18.0, ExcelColumnType.quantity), '18');
      // Dates on the branch's clock: 21:30 UTC is past midnight in Cairo.
      expect(v('2026-10-07T21:30:00Z', ExcelColumnType.date), '08 Oct 2026');
      expect(
        v(DateTime.utc(2026, 10, 7, 21, 30), ExcelColumnType.dateTime),
        '08 Oct 2026, 12:30 AM',
      );
      expect(v(true, ExcelColumnType.bool), '✓');
      expect(v(0, ExcelColumnType.bool), '—');
      expect(v(3.0, null), '3');
      expect(v('Latte', ExcelColumnType.text), 'Latte');
    });

    test('goes out as a PDF when PDF is the chosen format', () async {
      final out = await exporter(
        'en',
        DashExportFormat.pdf,
      ).exportFile(ExcelConfig(filename: 'orders', sheets: [sheet]));
      expect(exports.built, isEmpty, reason: 'no workbook');
      final doc = pdfs.printed.single;
      expect(doc.rtl, isFalse);
      expect(doc.sheets.single.title, 'Orders');
      final saved = files.saved.single;
      expect(saved.filename, 'orders-2026-10-08.pdf');
      expect(saved.mimeType, MimeTypes.pdf);
      expect(saved.asString, startsWith('%PDF-'));
      expect(out, isA<ExportDone>());
      expect((out as ExportDone).filename, 'orders-2026-10-08.pdf');
      expect(out.message(Translator(strings, 'en')), 'Exported 2 rows');
    });

    test('the same toasts as the workbook; a refusal in the server\'s own '
        'words', () async {
      final pdf = exporter('en', DashExportFormat.pdf);
      final empty = ExcelSheet<Row>(
        name: 'x',
        title: 'x',
        rows: const [],
        columns: sheet.columns,
      );
      expect(
        await pdf.exportFile(ExcelConfig(filename: 'x', sheets: [empty])),
        isA<ExportNothing>(),
      );
      expect(pdfs.printed, isEmpty);
      expect(
        (await pdf.exportFile(
          const ExcelConfig(filename: 'r', sheets: [book]),
        )).message(Translator(strings, 'en')),
        'Exported 1 row',
        reason: 'a sheet of tables counts its tables, as the workbook',
      );

      const words =
          'That is about 10001 rows, and a PDF holds at most 10000. Narrow '
          'the dates or the branch, or export Excel.';
      pdfs.failNext = const ApiException(status: 400, message: words);
      final refused = await pdf.exportFile(
        ExcelConfig(filename: 'x', sheets: [sheet]),
      );
      expect(refused, isA<ExportFailed>());
      expect(refused.message(Translator(strings, 'en')), words);

      pdfs.failNext = StateError('socket closed');
      final failed = await pdf.exportFile(
        ExcelConfig(filename: 'x', sheets: [sheet]),
      );
      expect(failed.message(Translator(strings, 'en')), 'Export failed');
    });

    test('the choice is one for the whole dashboard, remembered on this '
        'device (lib/export-format.ts), and the exporter follows it', () async {
      final rig = CoreRig();
      final container = ProviderContainer(
        overrides: [
          ...rig.overrides(),
          pdfGatewayProvider.overrideWithValue(pdfs),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(exportFormatProvider), DashExportFormat.xlsx);
      expect(
        container.read(exporterProvider).exportFormat,
        DashExportFormat.xlsx,
      );
      await container
          .read(exportFormatProvider.notifier)
          .set(DashExportFormat.pdf);
      expect(rig.prefs.getString(exportFormatPrefKey), 'pdf');
      expect(
        container.read(exporterProvider).exportFormat,
        DashExportFormat.pdf,
      );

      // The next start reads it back; anything else is the workbook.
      for (final (stored, format) in [
        ('pdf', DashExportFormat.pdf),
        ('csv', DashExportFormat.csv),
        ('xlsx', DashExportFormat.xlsx),
        ('docx', DashExportFormat.xlsx),
      ]) {
        final again = ProviderContainer(
          overrides: CoreRig(prefs: {exportFormatPrefKey: stored}).overrides(),
        );
        addTearDown(again.dispose);
        expect(again.read(exportFormatProvider), format, reason: stored);
      }
    });

    test('the pages are the backend\'s: the generated client, '
        'POST /exports/pdf', () async {
      final rig = CoreRig();
      final container = ProviderContainer(overrides: rig.overrides());
      addTearDown(container.dispose);
      final doc = exporter().printDoc(
        ExcelConfig(filename: 'orders', sheets: [sheet]),
      );
      final bytes = await container.read(pdfGatewayProvider).renderPdf(doc);
      expect(utf8.decode(bytes.take(5).toList()), '%PDF-');
      final call = rig.server.calls.single;
      expect('${call.method} ${call.path}', 'POST /exports/pdf');
      expect((call.body! as Map)['filename'], 'orders-2026-10-08');
    });
  });

  group('the CSV (csv.ts): one flat sheet, for another program', () {
    test('the mark, the header and the rows: RFC 4180, pounds, the shop\'s '
        'clock, CRLF', () async {
      final out = await exporter(
        'en',
        DashExportFormat.csv,
      ).exportFile(ExcelConfig(filename: 'orders', sheets: [sheet]));
      expect(out, isA<ExportDone>());
      expect(out.message(Translator(strings, 'en')), 'Exported 2 rows');
      final f = files.saved.single;
      expect(f.filename, 'orders-2026-10-08.csv');
      expect(f.mimeType, MimeTypes.csv);
      // The bytes open with UTF-8's mark: Excel reads Arabic as Arabic.
      expect(f.bytes.take(3), [0xEF, 0xBB, 0xBF]);
      // No banner, no totals; 21:30 UTC is 00:30 the next day in Cairo.
      // (Reading the bytes back as UTF-8 drops the mark.)
      expect(
        f.asString,
        'Item,Total,At,Paid,Qty\r\n'
        '"Latte, oat",65.00,2026-10-08 00:30,true,2\r\n'
        '"Espresso ""double""",40.00,2026-10-08 09:15,false,1\r\n',
      );
      expect(exports.built, isEmpty, reason: 'no workbook');
    });

    test(
      'named for the shop\'s today; nothing to export writes nothing',
      () async {
        // 22:30 UTC on the 7th is 01:30 on the 8th in Cairo.
        final late = DateTime.utc(2026, 10, 7, 22, 30);
        await exporter(
          'en',
          DashExportFormat.csv,
          late,
        ).exportFile(ExcelConfig(filename: 'orders', sheets: [sheet]));
        expect(files.saved.single.filename, 'orders-2026-10-08.csv');
        final empty = ExcelSheet<Row>(
          name: 'x',
          title: 'x',
          rows: const [],
          columns: sheet.columns,
        );
        expect(
          await exporter(
            'en',
            DashExportFormat.csv,
          ).exportFile(ExcelConfig(filename: 'x', sheets: [empty])),
          isA<ExportNothing>(),
        );
        expect(files.saved, hasLength(1));
      },
    );

    test('a workbook of several: the sheet picked, named past the first; '
        'never a guess', () async {
      final csv = exporter('en', DashExportFormat.csv);
      final two = ExcelConfig(filename: 'orders', sheets: [sheet, sheet]);
      expect(await csv.exportFile(two), isA<ExportFailed>());
      expect(files.saved, isEmpty);
      await csv.exportFile(two, const DashExportPick(sheet: 1));
      expect(
        files.saved.single.filename,
        'orders-Orders-Oct2026-[Maadi]-2026-10-08.csv',
      );
      await csv.exportFile(two, const DashExportPick(sheet: 0));
      expect(files.saved.last.filename, 'orders-2026-10-08.csv');
    });

    test('a field a spreadsheet would run is defused; a phone or a signed '
        'amount is kept', () {
      expect(csvField('=HYPERLINK("x")'), '"\'=HYPERLINK(""x"")"');
      expect(csvField('@SUM(A1)'), "'@SUM(A1)");
      expect(csvField('-x'), "'-x");
      expect(csvField('+cmd'), "'+cmd");
      expect(csvField('\tx'), "'\tx");
      expect(csvField('+20 100 123 4567'), '+20 100 123 4567');
      expect(csvField('-12.50'), '-12.50');
      expect(csvField('-(5)'), '-(5)');
      expect(csvField('a\nb'), '"a\nb"');
      expect(csvField('لاتيه، حليب'), 'لاتيه، حليب');
    });

    test('values a program reads back', () {
      String v(Object? raw, ExcelColumnType? type, [String zone = 'UTC']) =>
          csvValue(raw, type, zone);
      expect(v(null, ExcelColumnType.money), '');
      expect(v('', ExcelColumnType.number), '');
      expect(v(1620, ExcelColumnType.money), '16.20');
      expect(v(-50, ExcelColumnType.money), '-0.50');
      expect(v(0, ExcelColumnType.money), '0.00');
      expect(v('n/a', ExcelColumnType.money), 'n/a');
      expect(v(16.2, ExcelColumnType.moneyRaw), '16.20');
      expect(v(0.1 + 0.2, ExcelColumnType.number), '0.3');
      expect(v(1234.5, ExcelColumnType.number), '1234.5');
      expect(v('12', ExcelColumnType.number), '12');
      expect(v(3.6, ExcelColumnType.integer), '4');
      expect(v(-2.5, ExcelColumnType.integer), '-2', reason: 'half up');
      expect(v(0.12345, ExcelColumnType.quantity), '0.123');
      expect(v(18.0, ExcelColumnType.quantity), '18');
      expect(v(0.412, ExcelColumnType.percent), '41.2%');
      expect(v(true, ExcelColumnType.bool), 'true');
      expect(v(0, ExcelColumnType.bool), 'false');
      expect(v(3.0, null), '3');
      expect(v('Latte', ExcelColumnType.text), 'Latte');
      // On the shop's clock, never the device's.
      expect(
        v('2026-10-07T21:30:00Z', ExcelColumnType.date, 'Africa/Cairo'),
        '2026-10-08',
      );
      expect(
        v(
          DateTime.utc(2026, 10, 7, 21, 30),
          ExcelColumnType.dateTime,
          'Asia/Dubai',
        ),
        '2026-10-08 01:30',
      );
      // A calendar date is already the shop's: never moved through a zone.
      expect(
        v('2026-10-07', ExcelColumnType.date, 'America/New_York'),
        '2026-10-07',
      );
      expect(v('not a date', ExcelColumnType.dateTime), '');
    });
  });

  group('pickSheet: a PDF or CSV is one sheet', () {
    const recipes = ExcelBlockSheet(
      name: 'Recipes',
      title: 'Recipes',
      widths: [30],
      groups: [
        ExcelGroup(
          group: 'Coffee',
          blocks: [
            ExcelBlock(title: 'Latte', header: ['Ingredient'], rows: []),
          ],
        ),
      ],
    );
    const lines = ExcelConfig(filename: 'Madar-Recipes', sheets: [recipes]);
    test('a PDF unpicked is the whole workbook; picked, the one sheet', () {
      final two = ExcelConfig(filename: 'm', sheets: [recipes, sheet]);
      expect(
        identical(
          pickSheet(two, const DashExportPick(), DashExportFormat.pdf),
          two,
        ),
        isTrue,
      );
      final one = pickSheet(
        two,
        const DashExportPick(sheet: 1),
        DashExportFormat.pdf,
      );
      expect(one.sheets.single, same(sheet));
      expect(one.filename, 'm-Orders-Oct2026-[Maadi]');
      final first = pickSheet(
        two,
        const DashExportPick(sheet: 0),
        DashExportFormat.pdf,
      );
      expect(first.sheets.single, same(recipes));
      expect(first.filename, 'm', reason: 'the first keeps the name');
      expect(
        pickSheet(
          two,
          const DashExportPick(sheet: 9),
          DashExportFormat.pdf,
        ).sheets.single,
        same(sheet),
        reason: 'clamped',
      );
    });

    test('a CSV: the one flat sheet unasked; never tables, never a guess', () {
      final book = ExcelConfig(filename: 'm', sheets: [recipes, sheet]);
      expect(
        pickSheet(
          book,
          const DashExportPick(),
          DashExportFormat.csv,
        ).sheets.single,
        same(sheet),
      );
      expect(
        () => pickSheet(
          book,
          const DashExportPick(sheet: 0),
          DashExportFormat.csv,
        ),
        throwsStateError,
      );
      expect(
        () => pickSheet(lines, const DashExportPick(), DashExportFormat.csv),
        throwsStateError,
      );
      expect(
        () => pickSheet(
          ExcelConfig(filename: 'm', sheets: [sheet, sheet]),
          const DashExportPick(),
          DashExportFormat.csv,
        ),
        throwsStateError,
      );
    });
  });

  group('fetchAllPages (export-all.ts)', () {
    test(
      'walks to an EMPTY page, advancing by what arrived (clamped limits)',
      () async {
        final asked = <(int, int)>[];
        final all = await fetchAllPages<int>(idOf: (r) => r, (
          offset,
          limit,
        ) async {
          asked.add((offset, limit));
          // The endpoint clamps to 200.
          final rows = [
            for (var i = offset; i < offset + 200 && i < 450; i++) i,
          ];
          return ExportPage(rows);
        });
        expect(all, List.generate(450, (i) => i));
        expect(asked, [(0, 500), (200, 500), (400, 500), (450, 500)]);
      },
    );

    test(
      'with idOf, a row that moved up mid-walk is written once (FDASH-U4)',
      () async {
        // Page 2 repeats row 1 (it moved after page 1 was read).
        final pages = [
          ['a', 'b'],
          ['b', 'c'],
          <String>[],
        ];
        var n = 0;
        final asked = <int>[];
        final all = await fetchAllPages<String>(idOf: (r) => r, (o, l) async {
          asked.add(o);
          return ExportPage(pages[n++]);
        });
        expect(all, ['a', 'b', 'c']);
        expect(asked, [0, 2, 4], reason: 'it still advances by what arrived');
      },
    );

    test('fetchAllByCursor: a row that leaves mid-walk pushes nobody out '
        '(review F6)', () async {
      // Rows 1..5; row 2 is merged away after the first page is read.
      final rows = [1, 2, 3, 4, 5];
      final asked = <(String?, int)>[];
      var pages = 0;
      final all = await fetchAllByCursor<int>(cursorOf: (r) => '$r', (
        after,
        offset,
        limit,
      ) async {
        asked.add((after, offset));
        if (pages++ == 1) rows.remove(2);
        final from = after == null ? 0 : int.parse(after);
        return ExportPage(rows.where((r) => r > from).take(2).toList());
      });
      expect(all, [1, 2, 3, 4, 5]);
      expect(asked, [(null, 0), ('2', 2), ('4', 4), ('5', 5)]);
    });

    test('fetchAllByCursor: an older server that ignores `after` still '
        'exports every row by the offset', () async {
      final rows = List.generate(7, (i) => i);
      var calls = 0;
      final all = await fetchAllByCursor<int>(
        cursorOf: (r) => '$r',
        idOf: (r) => r,
        (after, offset, limit) async {
          calls++;
          return ExportPage(rows.skip(offset).take(3).toList());
        },
      );
      expect(all, rows);
      expect(calls, 4, reason: '3 + 3 + 1, then the empty page');
    });

    test('fetchAllByCursor: a server that ignores `after` and the offset '
        'cannot loop the walk forever', () async {
      var calls = 0;
      final all = await fetchAllByCursor<int>(
        cursorOf: (r) => '$r',
        idOf: (r) => r,
        (after, offset, limit) async {
          calls++;
          return ExportPage([1, 2, 3]);
        },
      );
      expect(all, [1, 2, 3]);
      expect(calls, 2);
      // Without idOf the cursor that does not move ends it the same way.
      calls = 0;
      final plain = await fetchAllByCursor<int>(cursorOf: (r) => '$r', (
        after,
        offset,
        limit,
      ) async {
        calls++;
        return ExportPage([1, 2, 3]);
      });
      expect(plain, [1, 2, 3]);
      expect(calls, 2);
    });

    // FDASH-U3: a newest-first list walked by offset; a row added at the
    // top while the walk runs pushes every page down by one, so the last row
    // of one page comes again at the top of the next (a till's opening cash
    // and discrepancy written twice). Each row is kept once, by its id.
    test('a row a shifted page repeats is kept once', () async {
      var inserted = 0;
      final all = await fetchAllPages<String>(idOf: (r) => r, (o, l) async {
        final rows = [for (var i = 600 + inserted; i > 0; i--) 't$i'];
        final page = rows.skip(o).take(500).toList();
        inserted = 1;
        return ExportPage(page, total: rows.length);
      });
      expect(all, hasLength(600));
      expect(all.toSet(), hasLength(600));
    });

    test('stops at the reported total', () async {
      var calls = 0;
      final all = await fetchAllPages<int>(idOf: (r) => r, (
        offset,
        limit,
      ) async {
        calls++;
        return ExportPage(List.generate(limit, (i) => offset + i), total: 500);
      });
      expect(all, hasLength(500));
      expect(calls, 1);
    });

    test('no row cap: a walk far past 50,000 rows returns every row', () async {
      const total = 120300;
      final all = await fetchAllPages<int>(
        idOf: (r) => r,
        (o, l) async => ExportPage([
          for (var i = o; i < o + l && i < total; i++) i,
        ], total: total),
      );
      expect(all, hasLength(total));
      expect(all.last, total - 1);
      // The same with no total reported: it ends on the empty page.
      final blind = await fetchAllPages<int>(
        idOf: (r) => r,
        (o, l) async =>
            ExportPage([for (var i = o; i < o + l && i < 60200; i++) i]),
      );
      expect(blind, hasLength(60200));
      expect(exportRequestHeaders, {'X-Madar-Export': '1'});
    });

    test('rows of notInTotals are listed but not added up, in the workbook '
        'and in the PDF', () {
      final config = ExcelConfig(
        filename: 'x',
        sheets: [
          ExcelSheet<(String, int)>(
            name: 'Orders',
            title: 'Orders',
            totals: true,
            notInTotals: (key: 'status', values: ['Voided', 'Refunded']),
            rows: const [('Completed', 1), ('Voided', 5), ('Completed', 2)],
            columns: [
              ExcelColumn(
                key: 'status',
                header: 'Status',
                accessor: (r) => r.$1,
              ),
              ExcelColumn(
                header: 'N',
                accessor: (r) => r.$2,
                type: ExcelColumnType.integer,
                total: true,
              ),
            ],
          ),
        ],
      );
      final sheet = exporter().workbookSpec(config).sheets.single;
      expect(sheet.rows, hasLength(3));
      expect(
        (sheet.totalsRow![1]! as ExcelFormula).formula,
        'SUMIFS(B8:B10,A8:A10,"<>Voided",A8:A10,"<>Refunded")',
      );
      final table =
          exporter().printDoc(config).sheets.single.blocks.single
              as PrintBlockTable;
      expect(table.rows, hasLength(3));
      expect(table.totals, ['TOTALS', '3']);
    });

    test('a table longer than one Excel sheet continues on further sheets, '
        'losing no row', () {
      final book = exporter().workbookSpec(
        ExcelConfig(
          filename: 'x',
          sheets: [
            ExcelSheet<int>(
              name: 'A very long sheet name of thirty-one+',
              title: 'T',
              totals: true,
              rows: const [1, 2, 3, 4, 5],
              columns: [
                ExcelColumn<int>(
                  header: 'N',
                  accessor: (r) => r,
                  type: ExcelColumnType.number,
                  total: true,
                ),
              ],
            ),
          ],
        ),
        maxRows: 2,
      );
      expect(book.sheets, hasLength(3));
      expect(
        [
          for (final s in book.sheets) ...[for (final r in s.rows) r.single],
        ],
        [1, 2, 3, 4, 5],
      );
      expect({for (final s in book.sheets) s.name}, hasLength(3));
      expect(book.sheets.every((s) => s.name.length <= 31), isTrue);
      expect(book.sheets.last.name, endsWith(' (3)'));
      // Each part sums its own rows.
      expect(
        (book.sheets.last.totalsRow!.first! as ExcelFormula).formula,
        'SUM(A8:A8)',
      );
      // One sheet's data rows: Excel's 1,048,576 less the seven above the
      // data, and the totals row when there is one (the web's sheetCapacity).
      expect(
        ExcelSheet<int>(
          name: 'a',
          title: 'a',
          totals: true,
          rows: const [],
          columns: const [],
        ).capacity,
        1048568,
      );
      expect(
        ExcelSheet<int>(
          name: 'a',
          title: 'a',
          rows: const [],
          columns: const [],
        ).capacity,
        1048569,
      );
    });

    ApiException paced([int? after, String code = 'RATE_LIMITED']) =>
        ApiException(
          status: 429,
          code: code,
          message: 'slow down',
          details: {'retry_after_seconds': ?after},
        );

    test('a paced page (429 RATE_LIMITED) is waited for and asked again, the '
        'same page; no row is lost', () async {
      final asked = <int>[];
      var refusals = 2;
      final all = await fetchAllPages<int>(idOf: (r) => r, (o, l) async {
        asked.add(o);
        if (o == 500 && refusals-- > 0) throw paced(0);
        return ExportPage([for (var i = o; i < o + l && i < 1200; i++) i]);
      });
      expect(all, hasLength(1200));
      expect(asked, [0, 500, 500, 500, 1000, 1200]);
    });

    test(
      'too many exports (EXPORT_RATE_LIMITED) is a refusal, not retried',
      () async {
        var calls = 0;
        await expectLater(
          fetchAllPages<int>(idOf: (r) => r, (o, l) async {
            calls++;
            throw paced(0, 'EXPORT_RATE_LIMITED');
          }),
          throwsA(isA<ApiException>()),
        );
        expect(calls, 1);
      },
    );

    test('a cancel during a paced wait stops at once', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final run = c.read(exportRunProvider.notifier);
      var calls = 0;
      final walk = fetchAllPages<int>(idOf: (r) => r, run: run, (o, l) async {
        calls++;
        throw paced(30);
      });
      final sw = Stopwatch()..start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      run.cancel();
      await expectLater(walk, throwsA(isA<ExportCancelled>()));
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      expect(calls, 1);
      expect(c.read(exportRunProvider), isNull);
    });
  });

  group('pdfParts: a PDF past the printer\'s rows is several files', () {
    PrintBlockTable table(int rows, {int footer = 0, bool totals = false}) =>
        PrintBlockTable(
          columns: const [PrintColumn(header: 'N', width: 10)],
          rows: [
            for (var i = 0; i < rows; i++) ['$i'],
          ],
          footer: [
            for (var i = 0; i < footer; i++) ['f$i'],
          ],
          totals: totals ? const ['T'] : null,
        );
    PrintDoc doc(List<PrintBlock> blocks) => PrintDoc(
      filename: 'orders-2026-10-08',
      rtl: false,
      sheets: [PrintSheet(title: 'Orders', blocks: blocks)],
    );
    List<String> rowsOf(PrintDoc d) => [
      for (final s in d.sheets)
        for (final b in s.blocks)
          if (b is PrintBlockTable) ...[for (final r in b.rows!) r.single],
    ];
    int cost(PrintDoc d) => d.sheets.fold(
      0,
      (n, s) =>
          n +
          s.blocks.fold(
            0,
            (m, b) =>
                m +
                (b is PrintBlockTable
                    ? b.rows!.length + (b.footer?.length ?? 0) + 1
                    : 1),
          ),
    );

    test('one that fits is itself', () {
      final d = doc([table(9)]);
      expect(pdfParts(d, 10), [same(d)]);
    });

    test('a long table runs on file after file under its header; the footer '
        'and totals stay with its last rows; every row once, in order', () {
      final parts = pdfParts(doc([table(25, footer: 1, totals: true)]), 10);
      expect(
        [for (final p in parts) p.filename],
        [
          'orders-2026-10-08-part-1-of-3',
          'orders-2026-10-08-part-2-of-3',
          'orders-2026-10-08-part-3-of-3',
        ],
      );
      expect(
        [for (final p in parts) ...rowsOf(p)],
        [for (var i = 0; i < 25; i++) '$i'],
      );
      expect(parts.every((p) => cost(p) <= 10), isTrue);
      final tables = [
        for (final p in parts) p.sheets.single.blocks.single as PrintBlockTable,
      ];
      expect(
        [for (final t in tables) t.totals],
        [
          null,
          null,
          ['T'],
        ],
      );
      expect([for (final t in tables) t.footer!.length], [0, 0, 1]);
      expect(tables.every((t) => t.columns.single.header == 'N'), isTrue);
      expect(parts.every((p) => p.sheets.single.title == 'Orders'), isTrue);
    });

    test('a table that fits a file of its own is never cut', () {
      final parts = pdfParts(
        doc([const PrintBlockGroup(text: 'G'), table(5), table(6)]),
        10,
      );
      expect(parts, hasLength(2));
      expect(rowsOf(parts[0]), hasLength(5));
      expect(rowsOf(parts[1]), hasLength(6));
    });

    test('the export saves every part and says so', () async {
      final out = await exporter('en', DashExportFormat.pdf).exportFile(
        ExcelConfig(
          filename: 'orders',
          sheets: [
            ExcelSheet<int>(
              name: 'Orders',
              title: 'Orders',
              rows: [for (var i = 0; i < 10001; i++) i],
              columns: [
                ExcelColumn<int>(
                  header: 'N',
                  accessor: (r) => r,
                  type: ExcelColumnType.number,
                ),
              ],
            ),
          ],
        ),
      );
      expect(
        [for (final f in files.saved) f.filename],
        [
          'orders-2026-10-08-part-1-of-2.pdf',
          'orders-2026-10-08-part-2-of-2.pdf',
        ],
      );
      expect([for (final d in pdfs.printed) ...rowsOf(d)], hasLength(10001));
      expect(
        out.message(Translator(strings, 'en')),
        'Exported 10,001 rows as 2 PDF files: one PDF holds 10,000 rows.',
      );
    });
  });

  group('download.ts', () {
    test('a data: URI is decoded and saved', () async {
      final png = base64.encode([137, 80, 78, 71]);
      final where = await saveDataUri(
        files,
        'data:image/png;base64,$png',
        'qr.png',
      );
      expect(where, '/mock/downloads/qr.png');
      expect(files.saved.single.bytes, [137, 80, 78, 71]);
      expect(files.saved.single.mimeType, 'image/png');
      expect(
        () => saveDataUri(files, 'https://x/y.png', 'y.png'),
        throwsFormatException,
      );
    });

    test('a cancelled save is not an error', () async {
      files.cancelNextSave = true;
      final out = await exporter().exportFile(
        ExcelConfig(filename: 'o', sheets: [sheet]),
      );
      expect((out as ExportDone).savedTo, isNull);
    });
  });

  test('export logo: the own brand only, trimmed, blank is none '
      '(use-brand.ts, use-export-logo.ts)', () {
    PublicBrand brand({required bool own, String? logo}) => PublicBrand(
      accentColor: '#000000',
      backgroundColor: '#ffffff',
      customBranding: own,
      foregroundColor: '#000000',
      logoIsMark: false,
      logoUrl: logo,
      name: 'Sabah',
      orgId: 'org',
    );
    expect(exportLogoUrl(null), isNull); // null = Madar's logo
    expect(
      exportLogoUrl(brand(own: true, logo: ' https://x/l.png ')),
      'https://x/l.png',
    );
    expect(exportLogoUrl(brand(own: true, logo: '   ')), isNull);
    expect(exportLogoUrl(brand(own: true)), isNull);
    expect(exportLogoUrl(brand(own: false, logo: 'https://x/l.png')), isNull);
  });

  test('apiWithHeaders: every request carries the export mark '
      '(EXPORT_REQUEST)', () async {
    final server = MockServer()
      ..on('GET', '/branches', (_) => MockResponse.ok(const <Object?>[]));
    await apiWithHeaders(
      server,
      exportRequestHeaders,
    ).branches.listBranches(orgId: 'o');
    expect(server.calls.single.headers['X-Madar-Export'], '1');
  });
}
