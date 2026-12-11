// An ingredient's cost per unit keeps the six decimals of a piastre the
// server keeps (FDASH-W2-2; the web's src/lib/cost-piastres.test.ts).
//
// "Set cost" and the recipe builder's "New ingredient" rounded the typed EGP
// to whole piastres: 0.004 EGP per gram of salt was saved as 0 (free), milk
// at 0.0456 EGP per ml as 5 piastres (+9.6 %). This walks the dashboard's own
// code: every file that sends `costPerUnit` in a catalog request converts
// the typed text with `egpTextToCostPiastres` (directly or through its
// area's helper, which must call it), and never with `egpToPiastres`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The areas' helpers that turn the cost box's text into piastres, and the
/// file that defines each: each must convert with `egpTextToCostPiastres`.
const Map<String, String> _helpers = {
  'ingredientCostPiastres':
      'packages/dashboard_features/catalog_menu/lib/src/recipes/create_ingredient_dialog.dart',
  'costInputToPiastres':
      'packages/dashboard_features/inventory/lib/src/ingredients/ingredients_data.dart',
};

void main() {
  final root = _workspaceRoot();

  test('every cost-per-unit writer keeps the fraction of a piastre', () {
    final bad = <String>[];
    var writers = 0;
    for (final (rel, code) in _productSources(root)) {
      final sends = RegExp(
        r'(Create|Update)CatalogItemRequest\([^;]*?costPerUnit:',
        dotAll: true,
      ).hasMatch(code);
      if (!sends) continue;
      writers++;
      final converts =
          code.contains('egpTextToCostPiastres(') ||
          _helpers.keys.any((h) => code.contains('$h('));
      if (!converts) {
        bad.add('$rel: sends costPerUnit without egpTextToCostPiastres');
      }
      if (code.contains('egpToPiastres(')) {
        bad.add('$rel: rounds a cost per unit to whole piastres');
      }
    }
    for (final MapEntry(key: helper, value: rel) in _helpers.entries) {
      final code = _stripComments(File('${root.path}/$rel').readAsStringSync());
      final def = RegExp('$helper\\([^)]*\\)[^{;]*(=>|\\{)').firstMatch(code);
      if (def == null) {
        bad.add('$rel: $helper is gone; update this list');
        continue;
      }
      final body = code.substring(def.start, _bodyEnd(code, def));
      if (!body.contains('egpTextToCostPiastres(')) {
        bad.add('$rel: $helper does not use egpTextToCostPiastres');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(writers, greaterThanOrEqualTo(3));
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
      if (rel.contains('/generated/')) continue;
      yield (rel, _stripComments(f.readAsStringSync()));
    }
  }
}

String _stripComments(String src) => src
    .split('\n')
    .map((l) {
      final i = l.indexOf('//');
      return i < 0 ? l : l.substring(0, i);
    })
    .join('\n');

/// Where the function whose signature [def] matched ends: its block's
/// closing brace, or the `;` of an arrow body.
int _bodyEnd(String code, RegExpMatch def) {
  if (def.group(1) == '=>') return code.indexOf(';', def.end) + 1;
  var depth = 1;
  var i = def.end;
  for (; i < code.length && depth > 0; i++) {
    if (code[i] == '{') depth++;
    if (code[i] == '}') depth--;
  }
  return i;
}
