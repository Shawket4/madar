// A report's columns, said once for the table and the file (the web's
// `columns.test.tsx`).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_reports/src/frame/columns.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Row = ({String name, String day, int? minutes});

final List<ReportColumn<_Row>> _cols = [
  ReportColumn('name', 'Name', (r) => r.name, title: true),
  ReportColumn('day', 'Day', (r) => r.day, type: ExcelColumnType.date),
  ReportColumn(
    'time',
    'Time',
    (r) => r.minutes,
    type: ExcelColumnType.number,
    total: true,
    text: (r) => '${r.minutes}m',
    file: ReportFileCell(
      header: 'Time (hours)',
      value: (r) => r.minutes == null ? null : r.minutes! / 60,
      type: ExcelColumnType.quantity,
    ),
  ),
  ReportColumn('unit', 'Unit', (_) => 'g', fileOnly: true),
];

const _Row _sara = (name: 'Sara', day: '2026-09-18', minutes: 90);
const _f = DashFormat();

void main() {
  test('the table leaves out what only the file carries', () {
    expect(tableColumns(_f, _cols).map((c) => c.id), ['name', 'day', 'time']);
  });

  test('the file keeps a calendar day as it is, and figures a sheet can add '
      'up', () {
    final s = sheetOf('Report', _cols, [_sara]);
    expect(
      [for (final c in s.columns) (c.header, c.type)],
      [
        ('Name', ExcelColumnType.text),
        ('Day', ExcelColumnType.text),
        ('Time (hours)', ExcelColumnType.quantity),
        ('Unit', ExcelColumnType.text),
      ],
    );
    expect(s.rawRows().single, ['Sara', '2026-09-18', 1.5, 'g']);
    expect(s.totals, isTrue);
  });

  test('rows typed more loosely than the columns still make a sheet (the '
      'Sales overview file failed on every press)', () {
    final cols = <ReportColumn<(String, int)>>[
      ReportColumn('name', 'Payment', (r) => r.$1),
      ReportColumn('amount', 'Amount', (r) => r.$2, total: true),
    ];
    final rows = <(String, dynamic)>[('Card', 1200)];
    // The type the page's own call was given: a list of any kind of sheet.
    final sheets = <AnyExcelSheet>[
      sheetOf<(String, dynamic)>('Paid', cols, rows),
      ExcelSheet<(String, dynamic)>(
        name: 'Paid',
        title: 'Paid',
        columns: <ExcelColumn<(String, int)>>[
          ExcelColumn(header: 'Amount', accessor: (r) => r.$2),
        ],
        rows: rows,
      ),
    ];
    expect((sheets[0] as ExcelSheet).rawRows().single, ['Card', 1200]);
    expect((sheets[1] as ExcelSheet).rawRows().single, [1200]);
  });

  test('not known stays blank in the file, "—" on screen, and sorts last', () {
    const none = (name: 'Omar', day: '', minutes: null);
    expect(sheetOf('Report', _cols, [none]).rawRows().single[2], isNull);
    expect(_cols[1].read(_f, none), '—');
    expect(tableColumns(_f, _cols)[1].sortValue!(none), isNull);
  });

  test('a search matches the value, never its formatted words', () {
    final day = tableColumns(_f, _cols)[1];
    expect(day.text!(_sara), '2026-09-18');
    expect(day.text!((name: 'Omar', day: '', minutes: null)), isEmpty);
  });

  test('writes plain text: no invisible direction marks (AT-2)', () {
    const isolated = (
      name: '\u206622 س 15 د\u2069',
      day: '2026-09-18',
      minutes: 1,
    );
    expect(
      sheetOf('Report', _cols, [isolated]).rawRows().single.first,
      '22 س 15 د',
    );
  });

  test('a calendar day never slips to the one before', () {
    for (final tz in ['Africa/Cairo', 'America/New_York', 'Asia/Tokyo']) {
      final f = DashFormat(timezone: tz);
      expect(fmtBusinessDay(f, '2026-09-18'), contains('18'), reason: tz);
    }
  });
}
