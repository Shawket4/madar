import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/words.dart';

void main() {
  test('every word is there in both languages, with the same blanks', () {
    final blanks = RegExp(r'\{\w+\}');
    Set<String> found(String s) =>
        blanks.allMatches(s).map((m) => m[0]!).toSet();
    for (final MapEntry(:key, :value) in words.entries) {
      final (en, ar) = value;
      expect(en.trim(), isNotEmpty, reason: key);
      expect(ar, matches(RegExp('[\u0600-\u06FF]')), reason: key);
      expect(found(ar), found(en), reason: key);
    }
  });

  test('every key built from a value has words', () {
    for (final e in RiderError.values) {
      expect(words, contains('error.${e.name}'));
    }
    for (final r in FailReason.values) {
      expect(words, contains('fail.${r.name}'));
    }
    for (final p in Payment.values) {
      expect(words, contains('pay.${p.name}'));
      expect(words, contains('act.${p.name}_title'));
    }
    for (final s in OrderSource.values) {
      expect(words, contains('order.from_${s.name}'));
    }
  });
}
