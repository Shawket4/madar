// The spreadsheet import's rules as pure functions, against the web's own
// cases (`dawam/people.test.ts`).
import 'package:dashboard_team/src/team_setup/import_people.dart';
import 'package:flutter_test/flutter_test.dart';

const _branches = [(id: 'b1', name: 'Zamalek'), (id: 'b2', name: 'Maadi')];

void main() {
  test('English or Arabic headers, canonical phones, salaries in piastres', () {
    final r = parsePeople([
      ['الاسم', 'رقم الواتساب', 'الفرع', 'الراتب'],
      ['Sara Ahmed', '0100 123 4567', 'zamalek', '9,000'],
      ['Omar', '+20 101 234 5678', 'Maadi', ''],
    ], _branches);
    expect(r.errors, isEmpty);
    expect(
      [
        for (final p in r.people)
          (p.row, p.name, p.phone, p.branchId, p.salaryPiastres),
      ],
      [
        (2, 'Sara Ahmed', '201001234567', 'b1', 900000),
        (3, 'Omar', '201012345678', 'b2', null),
      ],
    );
  });

  test('names every row it cannot read and skips blank ones', () {
    final r = parsePeople([
      ['Name', 'WhatsApp', 'Branch', 'Salary'],
      ['', '01001234567', 'Zamalek', '1'],
      ['A', '12345', 'Zamalek', '1'],
      ['B', '01001234567', 'Nowhere', '1'],
      ['C', '01001234567', 'Zamalek', '-5'],
      ['', '', '', ''],
      ['D', '01001234567', 'Zamalek', '100'],
      ['E', '0100 123 4567', 'Zamalek', '100'],
    ], _branches);
    expect(
      [for (final e in r.errors) (e.row, e.key)],
      [
        (2, 'importNoName'),
        (3, 'importBadPhone'),
        (4, 'importNoBranch'),
        (5, 'importBadSalary'),
        (8, 'importDuplicatePhone'),
      ],
    );
    expect([for (final p in r.people) p.name], ['D']);
  });

  test('a salary of 0 is refused; the only branch when none is named', () {
    final r = parsePeople(
      [
        ['Name', 'Phone', 'Salary'],
        ['A', '01001234567', '0'],
        ['B', '01001234568', ''],
      ],
      [_branches.first],
    );
    expect([for (final e in r.errors) e.key], ['importBadSalary']);
    expect(r.people.single.branchId, 'b1');
  });

  test('cells read as shown: numbers, dates', () {
    expect(cellText(9000), '9000');
    expect(cellText(9000.0), '9000');
    expect(cellText(8500.5), '8500.5');
    expect(cellText(DateTime.utc(2026, 9)), '2026-09-01');
    expect(cellText(null), '');
    final r = parsePeople(
      [
        ['Name', 'Phone', 'Salary'],
        ['Sara', 1001234567, 9000.0],
      ],
      [_branches.first],
    );
    expect(r.people.single.phone, '201001234567');
    expect(r.people.single.salaryPiastres, 900000);
  });

  test('CSV: quoted commas, doubled quotes, CRLF', () {
    expect(readCsv('Name,Salary\r\n"Ahmed, Jr",9000\n'), [
      ['Name', 'Salary'],
      ['Ahmed, Jr', '9000'],
    ]);
    expect(readCsv('a,"say ""hi"""\rb,c'), [
      ['a', 'say "hi"'],
      ['b', 'c'],
    ]);
  });

  test('an .xlsx is a zip', () {
    expect(looksLikeXlsx(const [0x50, 0x4b, 0x03, 0x04]), isTrue);
    expect(looksLikeXlsx('Name,Phone'.codeUnits), isFalse);
  });
}
