// The class of the web's WEB-U8 / FDASH-U5: a box that keeps "digits only"
// (`FilteringTextInputFormatter.digitsOnly`, `allow(RegExp('[0-9.]'))`, a
// `\d`, which is ASCII in Dart) drops every Arabic-Indic digit an Arabic
// keyboard types, so the field stays empty: a PIN that never fills, a price,
// a port, a booking limit that cannot be typed.
//
// Every such filter in the dashboard's own code (not generated code, mocks or
// tests) either sits behind `dashLatinDigits` in the same formatter list
// (which turns ٠-٩ / ۰-۹ into 0-9 first) or lets Arabic-Indic digits through
// itself (`٠-٩` in its pattern, read later by dashParseNumber).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every digit filter reads Arabic-Indic digits', () {
    final root = _workspaceRoot();
    final bad = <String>[];
    for (final dir in [
      'packages/dashboard_features',
      'packages/dashboard_kit/lib',
      'packages/dashboard_core/lib',
      'apps/dashboard/lib',
    ]) {
      final d = Directory('${root.path}/$dir');
      if (!d.existsSync()) continue;
      for (final f in d.listSync(recursive: true).whereType<File>()) {
        final p = f.path;
        if (!p.endsWith('.dart') ||
            p.contains('/test/') ||
            p.contains('/mock/') ||
            p.contains('/generated/')) {
          continue;
        }
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (!lines[i].contains('FilteringTextInputFormatter')) continue;
          // The formatter list it sits in: this line and the two before
          // (a list opened on the line above), and its pattern (the next two).
          final around = lines
              .sublist(
                i < 2 ? 0 : i - 2,
                i + 3 > lines.length ? lines.length : i + 3,
              )
              .join('\n');
          if (around.contains('dashLatinDigits') || around.contains('٠-٩')) {
            continue;
          }
          bad.add('${p.substring(root.path.length + 1)}:${i + 1}');
        }
      }
    }
    expect(bad, isEmpty);
  });
}

Directory _workspaceRoot() {
  for (var d = Directory.current.absolute; ; d = d.parent) {
    if (Directory('${d.path}/packages/dashboard_api').existsSync()) return d;
    if (d.parent.path == d.path) throw StateError('no workspace root');
  }
}
