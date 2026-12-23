// A row of a DashSheetTable, found by the key one of its cells carries: the
// table draws cells side by side, with no widget of the row around them.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every cell of the row whose cell is keyed [key].
Finder sheetRow(String key) => find.byElementPredicate((e) {
  final table = e.findAncestorWidgetOfExactType<DashSheetTable>();
  if (table == null) return false;
  return table.rows.any(
    (r) =>
        r.cells.any((c) => c is Widget && c.key == ValueKey(key)) &&
        r.cells.any((c) => identical(c, e.widget)),
  );
}, description: 'the cells of the row "$key"');

/// [matching] in that row, a cell itself included.
Finder inSheetRow(String key, Finder matching) =>
    find.descendant(of: sheetRow(key), matching: matching, matchRoot: true);
