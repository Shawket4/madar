// Every PIN entry in the till types through the ONE PIN keyboard handler,
// `MadarPinKeys` (design_system/key_hints.dart), so the next PIN screen
// cannot be deaf in a way the others are not.
//
// The bug this pins (owner, 2026-12-05 and again 2026-12-12: "Typing in the
// pin on a computer still doesn't work sometimes"): the first fix taught the
// sign-in pad its own keyboard handler, and the PIN fields (Ask a manager,
// the review batch, a clock-in at the till) kept typing through the focus,
// which a click or a wrong PIN takes away on a computer. Each PIN entry had
// its own way of hearing keys, and each was fixed, or not, on its own.
//
// This reads the SOURCE of every package the POS is built from, the way a
// lint would:
//   1. the two PIN widgets, the sign-in pad (`PinPad`) and the kit's PIN
//      field (`MadarField`, kind pin), are built on `MadarPinKeys`;
//   2. a PIN typed into a `MadarField` says so (`kind: MadarFieldKind.pin`),
//      so it gets the handler: a field whose words are a PIN's, or that is
//      masked, and is not a password;
//   3. nothing else hears PIN keys its own way: a file with a PIN entry in
//      it registers no keyboard handler of its own, and no masked text
//      field is built outside the kit.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The workspace root, from this package's test working directory.
const _root = '../..';

/// This app, the spine, the kit, and every feature package the app depends on
/// (read from its pubspec, so a new feature is covered the day it is added).
List<String> _posSources() {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final features = RegExp(r'^\s+feature_(\w+):', multiLine: true)
      .allMatches(pubspec)
      .map((m) => 'packages/features/${m.group(1)}/lib')
      .toList();
  expect(features, isNotEmpty, reason: 'read the feature list from pubspec');
  return [
    'apps/madar/lib',
    'packages/app_core/lib',
    'packages/design_system/lib',
    ...features,
  ];
}

/// Every Dart source the POS is built from, by its workspace path.
Map<String, String> _sources() {
  final out = <String, String>{};
  for (final dir in _posSources()) {
    final d = Directory('$_root/$dir');
    expect(d.existsSync(), isTrue, reason: '$dir exists');
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.contains('/generated/')) {
        continue;
      }
      out[f.path.substring(_root.length + 1)] = f.readAsStringSync();
    }
  }
  return out;
}

/// The text of each call `name(…)` in [source], parentheses balanced.
List<String> _calls(String source, String name) {
  final out = <String>[];
  final start = RegExp('(?<![A-Za-z0-9_])${RegExp.escape(name)}\\(');
  for (final m in start.allMatches(source)) {
    var depth = 0;
    for (var i = m.end - 1; i < source.length; i++) {
      final c = source[i];
      if (c == '(') depth++;
      if (c == ')' && --depth == 0) {
        out.add(source.substring(m.start, i + 1));
        break;
      }
    }
  }
  return out;
}

/// The body of `class name …{…}` in [source], braces balanced; null if the
/// class is not declared there.
String? _classBody(String source, String name) {
  final m = RegExp('class $name\\b[^{]*\\{').firstMatch(source);
  if (m == null) return null;
  var depth = 0;
  for (var i = m.end - 1; i < source.length; i++) {
    final c = source[i];
    if (c == '{') depth++;
    if (c == '}' && --depth == 0) return source.substring(m.end, i);
  }
  return null;
}

String? _declaring(Map<String, String> sources, String name) {
  for (final e in sources.entries) {
    if (_classBody(e.value, name) != null) return e.key;
  }
  return null;
}

void main() {
  late Map<String, String> sources;

  setUpAll(() => sources = _sources());

  test('every PIN entry in the till types through MadarPinKeys', () {
    final pad = _declaring(sources, 'PinPad');
    expect(pad, isNotNull, reason: 'PinPad is declared in the POS sources');
    final padBody = _classBody(sources[pad]!, 'PinPad')!;
    expect(
      padBody,
      contains('MadarPinKeys('),
      reason: '$pad: PinPad types through MadarPinKeys',
    );

    final field = _declaring(sources, '_MadarFieldState');
    expect(field, isNotNull, reason: 'MadarField is declared in the kit');
    final fieldBody = _classBody(sources[field]!, '_MadarFieldState')!;
    expect(
      fieldBody,
      allOf(contains('MadarFieldKind.pin'), contains('MadarPinKeys(')),
      reason: '$field: a PIN MadarField types through MadarPinKeys',
    );

    // And every PIN typed into a MadarField is one, so it gets the handler.
    final pinWords = RegExp('''['"][a-z_.]*pin[a-z_.]*['"]''');
    final offenders = <String>[];
    for (final MapEntry(key: path, value: source) in sources.entries) {
      for (final call in _calls(source, 'MadarField')) {
        final looksLikeAPin =
            pinWords.hasMatch(call) ||
            RegExp(r'obscure:\s*true').hasMatch(call);
        final isOne =
            call.contains('MadarFieldKind.pin') ||
            call.contains('MadarFieldKind.password');
        if (looksLikeAPin && !isOne) {
          offenders.add('$path: ${call.split('\n').first.trim()}…');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('nothing hears PIN keys its own way', () {
    final pinEntry = RegExp(r'(?<![A-Za-z0-9_])PinPad\(|MadarFieldKind\.pin');
    final ownKeys = RegExp(
      r'HardwareKeyboard\.instance\s*\.\s*addHandler|onKeyEvent:|'
      r'KeyboardListener\(|RawKeyboard',
    );
    final masked = RegExp(
      '(?<![A-Za-z0-9_])(TextField|TextFormField|CupertinoTextField|'
      r'EditableText)\(',
    );
    final offenders = <String>[];
    for (final MapEntry(key: path, value: source) in sources.entries) {
      // The handler itself, and the enum that names the kind.
      if (path.endsWith('design_system/lib/src/key_hints.dart') ||
          path.endsWith('design_system/lib/src/input.dart')) {
        continue;
      }
      if (pinEntry.hasMatch(source) && ownKeys.hasMatch(source)) {
        offenders.add('$path: a PIN entry with a keyboard handler of its own');
      }
      if (path.contains('design_system/lib/')) continue;
      for (final m in masked.allMatches(source)) {
        final call = _calls(source.substring(m.start), m.group(1)!).first;
        if (call.contains('obscureText')) {
          offenders.add('$path: a masked ${m.group(1)} outside the kit');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
