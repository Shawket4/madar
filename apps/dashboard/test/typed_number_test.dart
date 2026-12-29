// The class of "1,250 saved as 1.25" and "8500,50 saved as 850,050": every
// screen that turned typed text into a number had a reader of its own, and each
// took a comma or an Arabic digit another way. One reader is left
// (dashParseNumber, behind DashNumberInput and DashMoneyInput too) and one box
// filter (dashAmountInput). This walks the features and fails on another one;
// text no person typed is listed here with the reason.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _parses = RegExp(
  r"\b(?:double|num|int)\.(?:tryParse|parse)\(|replaceAll\((?:','|RegExp\('\[?,)",
);

/// A piece cut out of a date, a time, a colour or a key: never a typed amount.
final _piece = RegExp(
  r'arse\((?:m|sep)(?:\.group\(|\[)|\.substring\(|radix: 16',
);

/// "file: what the line holds" → why no person typed that text.
const _notTyped = {
  'accounting/lib/src/journal/journal_page.dart: pageParam':
      'the page in the address',
  'accounting/lib/src/shared/accounting_format.dart: int.parse(p[0])':
      'a date of the server',
  'admin/lib/src/devices/devices_data.dart: days':
      'a choice kept in the address',
  'admin/lib/src/kitchen/kitchen_data.dart: parts[1]':
      'the port of a stored address',
  'catalog_menu/lib/src/choices/choice_draft.dart: double.tryParse(v)':
      'a stored amount',
  'factory/lib/src/products/move_dialog.dart: r.usableQuantity':
      'a recipe amount of the server',
  'inventory/lib/src/purchasing/purchasing_d2_data.dart: piastres / 100':
      'a stored price on its way to the box',
  'overview/lib/src/home/margin_watch.dart: num.tryParse':
      'a figure of the server',
  'reports/lib/src/basira/basira_models.dart: num.tryParse':
      'a figure of the server',
  'reports/lib/src/frame/charts.dart: toStringAsPrecision':
      'the step of an axis',
  'reports/lib/src/frame/wire_rates.dart: double.tryParse':
      'a rate of the server',
  'reports/lib/src/profit/profit_reads.dart: double.tryParse':
      'a figure of the server',
  'sell/lib/src/bookings/bookings_util.dart: .trim())':
      'a clock time of the server',
  'sell/lib/src/tills/tills_data.dart: page': 'the page in the address',
  'team/lib/src/schedule/schedule_data.dart: k.split':
      "the hour in a cell's key",
  'team/lib/src/shared/attendance_errors.dart: int.tryParse':
      'a weekday in a refusal of the server',
};

void main() {
  test(
    'a typed number is read by dashParseNumber, in a dashAmountInput box',
    () {
      final features = Directory(
        '${_workspaceRoot().path}/packages/dashboard_features',
      );
      final bad = <String>[];
      final seen = <String>{};
      for (final f in features.listSync(recursive: true).whereType<File>()) {
        final p = f.path.substring(features.path.length + 1);
        if (!p.endsWith('.dart') ||
            !p.contains('/lib/') ||
            p.contains('/mock/') ||
            p.endsWith('/area_seed.dart')) {
          continue;
        }
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (line.trimLeft().startsWith('//')) continue;
          if (line.contains('FilteringTextInputFormatter')) {
            bad.add('$p:${i + 1}: a box filter of its own');
          }
          if (!_parses.hasMatch(line) || _piece.hasMatch(line)) continue;
          final why = _notTyped.keys
              .where(
                (k) =>
                    k.startsWith('$p: ') &&
                    line.contains(k.substring(p.length + 2)),
              )
              .firstOrNull;
          why == null ? bad.add('$p:${i + 1}: ${line.trim()}') : seen.add(why);
        }
      }
      expect(bad, isEmpty);
      expect(_notTyped.keys.toSet().difference(seen), isEmpty);
    },
  );
}

Directory _workspaceRoot() {
  for (var d = Directory.current.absolute; ; d = d.parent) {
    if (Directory('${d.path}/packages/dashboard_api').existsSync()) return d;
    if (d.parent.path == d.path) throw StateError('no workspace root');
  }
}
