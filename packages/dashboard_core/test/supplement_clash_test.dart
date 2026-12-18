// The web's table is the source of the dashboard's words (P2 fix round,
// coordinator decision 2): `assets/i18n/{en,ar}.json` is synced from it
// whole (`tool/sync_dashboard_i18n.py`), and an area supplement holds only
// the words the web lacks. A supplement merges OVER the synced table, so a
// key in both with different text would show the Flutter dashboard's own
// words under the web's key, silently, on every sync. This fails on any
// such clash: in the shell supplement and in every area's supplement files.
import 'dart:convert';
import 'dart:io';

import 'package:dashboard_core/dashboard_core.dart' show parseStringTable;
import 'package:dashboard_core/src/shell/shell_strings.dart'
    show shellSupplement;
import 'package:flutter_test/flutter_test.dart';

/// Overrides on purpose, each with why. Keep this short: a word the web
/// says differently belongs in the web's table.
const Map<String, String> _deliberate = {
  // The web names the Mac's keys (⌥, ⌘C/⌘V); the app runs on Windows and
  // Android, where those glyphs mean nothing.
  'floor.hint': 'keyboard words for the app’s platforms',
};

/// Every `(file, language, key, text)` of [supplement] whose key is in
/// [core] (by language) with different text, [_deliberate] keys aside.
List<String> clashes(
  String file,
  Map<String, Map<String, String>> supplement,
  Map<String, Map<String, String>> core,
) => [
  for (final lang in supplement.keys)
    for (final e in supplement[lang]!.entries)
      if (!_deliberate.containsKey(e.key) &&
          core[lang]!.containsKey(e.key) &&
          core[lang]![e.key] != e.value)
        '$file [$lang] ${e.key}: "${e.value}" over the web\'s '
            '"${core[lang]![e.key]}"',
];

/// Every supplement file of every area: `assets/i18n/**.json` under each
/// `dashboard_features` package (unit folders included).
Iterable<File> _supplementFiles() sync* {
  for (final pkg in Directory('../dashboard_features').listSync()) {
    final dir = Directory('${pkg.path}/assets/i18n');
    if (pkg is! Directory || !dir.existsSync()) continue;
    for (final f in dir.listSync(recursive: true)) {
      if (f is File && f.path.endsWith('.json')) yield f;
    }
  }
}

void main() {
  final core = {
    for (final lang in ['en', 'ar'])
      lang: parseStringTable(File('assets/i18n/$lang.json').readAsStringSync()),
  };

  test('the guard catches a supplement key that says something else', () {
    expect(
      clashes('x.en.json', {
        'en': {'common.save': 'Keep', 'only.flutter': 'Mine'},
      }, core),
      hasLength(1),
    );
    expect(
      clashes('x.en.json', {
        'en': {'common.save': core['en']!['common.save']!},
      }, core),
      isEmpty,
      reason: 'the same text is no clash',
    );
  });

  test('no area supplement says a synced key differently', () {
    final files = _supplementFiles().toList();
    expect(files.length, greaterThan(20));
    final found = [
      for (final f in files)
        ...clashes(f.path, {
          f.path.endsWith('ar.json') ? 'ar' : 'en': parseStringTable(
            f.readAsStringSync(),
          ),
        }, core),
    ];
    expect(found, isEmpty, reason: found.join('\n'));
  });

  test('the shell supplement says no synced key differently', () {
    expect(clashes('shellSupplement', shellSupplement, core), isEmpty);
  });

  test('a deliberate override is still a key the web has (else drop it '
      'from the list)', () {
    for (final key in _deliberate.keys) {
      expect(core['en']!.containsKey(key), isTrue, reason: key);
    }
    // Decode once more as the loader does: nested supplements flatten.
    expect(
      parseStringTable(
        jsonEncode({
          'a': {'b': 'c'},
        }),
      ),
      {'a.b': 'c'},
    );
  });
}
