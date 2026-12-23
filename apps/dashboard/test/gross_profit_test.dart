// Every "Gross profit" the dashboard shows is the server's measure: profit
// on the net revenue (total − tax − delivery fee), never on the total
// (FDASH-W2-7; the web's WEB-13). The order sheet once counted the tax and
// the delivery fee as profit; so did the staff-drink sale's own sheet, gone
// since (Reports opens the order sheet).
//
// This walks the dashboard's own code: a file that shows
// `orders.grossProfit` computes it from `orderNetRevenue` (dashboard_core
// order_profit.dart), directly or through a helper in the same package that
// does (listed below).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files that show the figure a helper elsewhere in their package computed,
/// and that helper's file.
const Map<String, String> _computedIn = {
  'packages/dashboard_features/sell/lib/src/orders/order_sheet.dart':
      'packages/dashboard_features/sell/lib/src/orders/order_lines.dart',
};

void main() {
  test('every gross profit is measured on the net revenue', () {
    final root = _workspaceRoot();
    final bad = <String>[];
    var shown = 0;
    for (final (rel, code) in _productSources(root)) {
      if (!code.contains("'orders.grossProfit'")) continue;
      shown++;
      final helper = _computedIn[rel];
      final source = helper == null
          ? code
          : File('${root.path}/$helper').readAsStringSync();
      if (!source.contains('orderNetRevenue(')) {
        bad.add('$rel: gross profit not taken from orderNetRevenue');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    // The order sheet: every page that opens a sale opens this one.
    expect(shown, greaterThan(0));
  });
}

Directory _workspaceRoot() {
  for (var d = Directory.current.absolute; ; d = d.parent) {
    if (Directory('${d.path}/packages/dashboard_api').existsSync()) return d;
    if (d.parent.path == d.path) throw StateError('no workspace root');
  }
}

Iterable<(String, String)> _productSources(Directory root) sync* {
  final dirs = [
    'apps/dashboard/lib',
    'packages/dashboard_core/lib',
    'packages/dashboard_kit/lib',
    for (final d in Directory(
      '${root.path}/packages/dashboard_features',
    ).listSync().whereType<Directory>())
      '${d.path.substring(root.path.length + 1)}/lib',
  ];
  for (final dir in dirs) {
    final d = Directory('${root.path}/$dir');
    if (!d.existsSync()) continue;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      final rel = f.path.substring(root.path.length + 1);
      if (!rel.endsWith('.dart')) continue;
      if (rel.contains('/mock/') || rel.endsWith('_mock.dart')) continue;
      yield (rel, f.readAsStringSync());
    }
  }
}
