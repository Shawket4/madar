/// The app's words for the tests: the core's own table, read out of
/// `i18n_tayar.rs` so that a picture shows what ships, and beside it what the
/// screens still ask the core for (`state/screens.md`).
library;

import 'dart:io';

typedef Pair = (String en, String ar);

/// Asked for: words the core has not got yet, or has in a longer form that
/// does not fit. They win here, so the pictures show what is meant; a test
/// says when the core has caught up and the line can go.
const Map<String, Pair> asked = {};

/// The core's table for one language.
Map<String, String> coreTable({required bool arabic}) =>
    _tables[arabic] ??= _read(arabic: arabic);

final Map<bool, Map<String, String>> _tables = {};

Map<String, String> _read({required bool arabic}) {
  var dir = Directory.current.absolute;
  late String source;
  while (true) {
    final file = File(
      '${dir.path}/rust-core/crates/madar-core/src/i18n_tayar.rs',
    );
    if (file.existsSync()) {
      source = file.readAsStringSync();
      break;
    }
    if (dir.parent.path == dir.path) throw StateError('no i18n_tayar.rs above');
    dir = dir.parent;
  }
  final start = source.indexOf('fn ${arabic ? 'ar' : 'en'}(key: &str)');
  final next = source.indexOf('\nfn ', start + 1);
  final arm = RegExp(
    r'"(tayar\.[a-z0-9_.]+)"\s*=>\s*\{?\s*"((?:[^"\\]|\\.)*)"',
  );
  return {
    for (final m in arm.allMatches(
      source.substring(start, next < 0 ? null : next),
    ))
      m.group(1)!: m.group(2)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n'),
  };
}

String? _find(String key, {required bool arabic}) {
  final pair = asked[key];
  if (pair != null) return arabic ? pair.$2 : pair.$1;
  return coreTable(arabic: arabic)[key];
}

/// The form of a count, as the core picks it (`i18n::plural_of`).
String _form(int n, {required bool arabic}) => !arabic
    ? (n == 1 ? 'one' : 'other')
    : switch ((n, n % 100)) {
        (0, _) => 'zero',
        (1, _) => 'one',
        (2, _) => 'two',
        (_, >= 3 && <= 10) => 'few',
        (_, >= 11) => 'many',
        _ => 'other',
      };

/// `TayarCore.tr` as the core answers it. Throws for a key nobody has.
String word(String key, String lang, [Map<String, String> args = const {}]) {
  final arabic = lang == 'ar';
  final n = int.tryParse(args['count'] ?? args['n'] ?? '');
  final found =
      (n == null
          ? null
          : _find('${key}_${_form(n, arabic: arabic)}', arabic: arabic)) ??
      _find(key, arabic: arabic) ??
      _find(key, arabic: false);
  if (found == null) throw StateError('no words for $key');
  var text = found;
  for (final MapEntry(:key, :value) in args.entries) {
    text = text.replaceAll('{$key}', value);
  }
  return text;
}
