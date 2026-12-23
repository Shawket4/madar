/// Set-up's spreadsheet import as pure functions (the web's `dawam/people.ts`):
/// rows as read from a sheet become people and problems. Money is integer
/// piastres.
library;

import 'package:dashboard_kit/dashboard_kit.dart' show dashCanonicalPhone;

import 'geo.dart' show jsNumber;

/// The preview's WhatsApp cell: `+digits` (without a doubled plus).
String phoneCell(String phone) => '+${phone.replaceFirst(RegExp(r'^\+'), '')}';

/// One person a sheet row describes (`NewPerson`).
class NewPerson {
  const NewPerson({
    required this.row,
    required this.name,
    required this.phone,
    required this.branchId,
    this.salaryPiastres,
  });

  /// The row as numbered in the spreadsheet (the header is 1).
  final int row;
  final String name;

  /// Canonical (`201…`).
  final String phone;
  final String branchId;
  final int? salaryPiastres;
}

/// A row that can't be read, and why (`RowError`): [key] under `dawam.`.
class RowError {
  const RowError(this.row, this.key, [this.value]);
  final int row;
  final String key;
  final String? value;
}

typedef ParsedPeople = ({List<NewPerson> people, List<RowError> errors});

/// Column headers understood, in English and Arabic.
const Map<String, List<String>> importColumns = {
  'name': ['name', 'full name', 'employee', 'الاسم', 'اسم الموظف'],
  'phone': [
    'whatsapp',
    'phone',
    'mobile',
    'whatsapp number',
    'رقم الواتساب',
    'الموبايل',
    'الهاتف',
    'رقم الهاتف',
  ],
  'branch': ['branch', 'الفرع'],
  'salary': ['salary', 'monthly salary', 'الراتب', 'المرتب'],
};

/// A sheet cell as the text it shows (`String(cell ?? "")`, ExcelJS's
/// `cellValue`): a date as `yyyy-mm-dd`, a whole number without ".0".
String cellText(Object? v) => switch (v) {
  null => '',
  final DateTime d => _iso(d.toUtc()),
  final num n => jsNumber(n),
  _ => '$v',
};

String _norm(Object? s) => cellText(s).trim().toLowerCase();

/// Rows as read from a sheet (first row = headers) → people and problems
/// (`parsePeople`).
ParsedPeople parsePeople(
  List<List<Object?>> rows,
  List<({String id, String name})> branches,
) {
  final header = (rows.isEmpty ? const <Object?>[] : rows.first)
      .map(_norm)
      .toList();
  int col(String k) => header.indexWhere(importColumns[k]!.contains);
  final at = {for (final k in importColumns.keys) k: col(k)};
  final byName = {for (final b in branches) _norm(b.name): b.id};
  final only = branches.length == 1 ? branches.first.id : null;
  final people = <NewPerson>[];
  final errors = <RowError>[];
  final seen = <String>{};
  for (var i = 1; i < rows.length; i++) {
    final cells = rows[i];
    final row = i + 1;
    String get(String k) {
      final c = at[k]!;
      return c >= 0 && c < cells.length ? cellText(cells[c]).trim() : '';
    }

    if (cells.every((c) => _norm(c).isEmpty)) continue;
    final name = get('name');
    if (name.isEmpty) {
      errors.add(RowError(row, 'importNoName'));
      continue;
    }
    final phone = dashCanonicalPhone(get('phone'));
    if (phone == null) {
      errors.add(RowError(row, 'importBadPhone', get('phone')));
      continue;
    }
    if (seen.contains(phone)) {
      errors.add(RowError(row, 'importDuplicatePhone', get('phone')));
      continue;
    }
    final branchName = get('branch');
    final branchId = branchName.isNotEmpty ? byName[_norm(branchName)] : only;
    if (branchId == null) {
      errors.add(RowError(row, 'importNoBranch', branchName));
      continue;
    }
    final rawSalary = get('salary').replaceAll(',', '');
    final salary = rawSalary.isEmpty ? null : _jsNumberOf(rawSalary);
    // A salary is more than zero, or left out (the Add dialog's rule).
    if (rawSalary.isNotEmpty &&
        (salary == null || !salary.isFinite || salary <= 0)) {
      errors.add(RowError(row, 'importBadSalary', get('salary')));
      continue;
    }
    seen.add(phone);
    people.add(
      NewPerson(
        row: row,
        name: name,
        phone: phone,
        branchId: branchId,
        salaryPiastres: salary == null ? null : (salary * 100).round(),
      ),
    );
  }
  return (people: people, errors: errors);
}

/// `Number(text)`: blanks around it are fine, anything else not a number is
/// NaN (null here).
double? _jsNumberOf(String text) {
  final s = text.trim();
  if (s.isEmpty) return 0;
  return double.tryParse(s);
}

/// A `.csv` file's text → rows (`readCsv`): quoted fields keep their commas
/// and doubled quotes; CRLF, LF and CR end a row.
List<List<String>> readCsv(String text) {
  final out = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (quoted) {
      if (ch == '"' && i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else if (ch == '"') {
        quoted = false;
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      quoted = true;
    } else if (ch == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\n' || ch == '\r') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      out.add(row);
      row = <String>[];
      cell.clear();
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    out.add(row);
  }
  return out;
}

/// Whether [bytes] can be an `.xlsx` (a zip: `PK\x03\x04`). Anything else is
/// refused before it reaches the reader, as ExcelJS refuses it.
bool looksLikeXlsx(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
