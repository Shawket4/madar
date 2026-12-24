// Every word on screen is the core's, in both languages; and the house rules a
// reader would otherwise have to check by eye.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'fake/words.dart';

void main() {
  final sources = {
    for (final dir in ['lib/screens', 'lib/widgets'])
      for (final f in Directory(dir).listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) f.path: f.readAsStringSync(),
    for (final path in ['lib/app.dart', 'lib/providers.dart'])
      path: File(path).readAsStringSync(),
  };

  test('each key has its words in English and in Arabic', () {
    final keys = <String>{
      for (final code in sources.values)
        for (final m in RegExp(r"'(tayar(?:\.[a-z0-9_]+)+)'").allMatches(code))
          m.group(1)!,
      // Put together while running.
      for (final r in ['no_answer', 'refused', 'wrong_address', 'other'])
        'tayar.door.$r',
      'tayar.order.ask_location_short',
    };
    expect(keys.length, greaterThan(60));
    for (final key in keys) {
      final blanks = <Set<String>>[];
      for (final arabic in [false, true]) {
        final words = asked[key] == null
            ? coreTable(arabic: arabic)[key]
            : (arabic ? asked[key]!.$2 : asked[key]!.$1);
        expect(words, isNotNull, reason: '$key, arabic: $arabic');
        blanks.add({
          for (final m in RegExp(r'\{(\w+)\}').allMatches(words!)) m.group(1)!,
        });
      }
      expect(blanks[0], blanks[1], reason: 'the blanks of $key');
    }
  });

  test('what was asked for is taken out once the core has it', () {
    for (final MapEntry(:key, value: (en, ar)) in asked.entries) {
      expect(
        (coreTable(arabic: false)[key], coreTable(arabic: true)[key]),
        isNot((en, ar)),
        reason: 'the core has $key now: remove it from `asked`',
      );
    }
  });

  test('no words, no setState and no sum of money in the screens', () {
    final arabic = RegExp('[؀-ۿ]');
    for (final MapEntry(key: path, value: code) in sources.entries) {
      expect(arabic.hasMatch(code), isFalse, reason: 'words in $path');
      expect(code.contains('setState('), isFalse, reason: path);
      expect(
        RegExp(r'Minor\s*[-+*/]|[-+*/]\s*\w+\.\w*Minor').hasMatch(code),
        isFalse,
        reason: 'money worked out in $path',
      );
      // A quoted sentence handed to a widget.
      expect(
        RegExp(r"(Text|label:|title:|text:)\(?\s*'[A-Z][a-z]+").hasMatch(code),
        isFalse,
        reason: 'words in $path',
      );
    }
  });
}
