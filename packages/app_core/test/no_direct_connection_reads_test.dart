// The guard for the till's ONE connection state: no till surface reads a
// connection fact from anywhere but `tillConnectionProvider`.
//
// Screens used to ask the core (`syncStatus().online`, `lanStatus()`, ...) or
// the OS (`connectivity_plus`) themselves, each at its own moment, and the
// till contradicted itself. This test reads the till's Dart sources and fails
// on any such read outside the connection state and the app's OS adapter.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What only the connection state (and the OS adapter) may call.
final _forbidden = <String, RegExp>{
  'connectivity_plus': RegExp('connectivity_plus'),
  'syncStatus()': RegExp(r'\.syncStatus\('),
  'probeConnectivity': RegExp(r'\.probeConnectivity\b'),
  'refreshConnectivity': RegExp(r'\.refreshConnectivity\b'),
  'lanStatus()': RegExp(r'\.lanStatus\('),
  'lanPeerCount()': RegExp(r'\.lanPeerCount\('),
  'lanActive': RegExp(r'\.lanActive\b'),
  'isRealtimeSubscribed()': RegExp(r'\.isRealtimeSubscribed\('),
  'currentSession()?.online': RegExp(r'currentSession\(\)\??\.online\b'),
  'pendingOutboxCount': RegExp(r'\.pendingOutboxCount\b'),
};

/// The till's sources: the POS app, the features it ships, app_core and the
/// design system. (The dashboard and staff apps are other products.)
const _roots = [
  'apps/madar/lib',
  'packages/app_core/lib',
  'packages/design_system/lib',
  'packages/features/auth/lib',
  'packages/features/checkout/lib',
  'packages/features/customers/lib',
  'packages/features/history/lib',
  'packages/features/incoming/lib',
  'packages/features/kds/lib',
  'packages/features/order/lib',
  'packages/features/settings/lib',
  'packages/features/till/lib',
];

/// Where a read is the point, with why.
const _allowed = <String, Set<String>?>{
  // The connection state itself: the one reader. `null` = every pattern.
  'packages/app_core/lib/src/connection/': null,
  // Test support (fakes answer these reads); not app code.
  'packages/app_core/lib/testing.dart': null,
  // The OS adapter: connectivity_plus, the probe and the full check, and the
  // queue size that decides its drain timer. It feeds the state.
  'apps/madar/lib/app/connectivity.dart': null,
  // The LAN relay's retry loop asks whether the relay runs before starting
  // it again: sequencing of the relay, not a fact any screen shows.
  'apps/madar/lib/app/boot.dart': {'lanActive'},
};

Directory _repoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (Directory('${dir.path}/rust-core').existsSync() &&
        Directory('${dir.path}/packages').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError('repo root not found above ${Directory.current.path}');
    }
    dir = parent;
  }
}

bool _isAllowed(String path, String pattern) {
  for (final entry in _allowed.entries) {
    if (!path.startsWith(entry.key)) continue;
    final only = entry.value;
    if (only == null || only.contains(pattern)) return true;
  }
  return false;
}

/// The line without its `//` comment (doc comments name these calls on
/// purpose, to say why they are not made).
String _code(String line) {
  final at = line.indexOf('//');
  return at < 0 ? line : line.substring(0, at);
}

/// Every forbidden read under [roots] of [root], as `path:line: pattern`.
List<String> _violations(Directory root, List<String> roots) {
  final found = <String>[];
  for (final rel in roots) {
    final dir = Directory('${root.path}/$rel');
    if (!dir.existsSync()) continue;
    final files = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.contains('/generated/'));
    for (final file in files) {
      final path = file.path.substring(root.path.length + 1);
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = _code(lines[i]);
        for (final MapEntry(key: name, value: re) in _forbidden.entries) {
          if (re.hasMatch(code) && !_isAllowed(path, name)) {
            found.add('$path:${i + 1}: $name');
          }
        }
      }
    }
  }
  return found;
}

void main() {
  test('no till surface reads a connection fact around the one state', () {
    final found = _violations(_repoRoot(), _roots);
    expect(
      found,
      isEmpty,
      reason:
          'Read tillConnectionProvider instead '
          '(packages/app_core/lib/src/connection/). '
          'Found:\n${found.join('\n')}',
    );
  });

  test('the guard itself catches a direct read', () {
    final tmp = Directory.systemTemp.createTempSync('guard');
    addTearDown(() => tmp.deleteSync(recursive: true));
    File('${tmp.path}/x/lib/screen.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
// bridge.syncStatus() in a comment is fine
final a = bridge.syncStatus().online;
final b = bridge.currentSession()?.online ?? false;
''');
    expect(_violations(tmp, ['x/lib']), [
      'x/lib/screen.dart:2: syncStatus()',
      'x/lib/screen.dart:3: currentSession()?.online',
    ]);
  });
}
