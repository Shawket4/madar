import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where [part] of [text] is drawn in a line that runs [direction].
double _x(String text, String part, TextDirection direction) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: const TextStyle(fontSize: 20)),
    textDirection: direction,
  )..layout();
  final at = text.indexOf(part);
  final box = painter
      .getBoxesForSelection(
        TextSelection(baseOffset: at, extentOffset: at + part.length),
      )
      .single;
  painter.dispose();
  return (box.left + box.right) / 2;
}

void main() {
  // The count, the sign, the name: as the line is read, whatever the name's
  // own script. An island around both read "×2 Latte" in an Arabic list.
  for (final name in ['Latte', 'لاتيه']) {
    test('"2×" is read before $name in both directions', () {
      final text = '${MadarFormat.times(2)} $name';
      double x(String part, TextDirection d) => _x(text, part, d);
      const ltr = TextDirection.ltr;
      const rtl = TextDirection.rtl;
      expect(x('2', ltr), lessThan(x('×', ltr)));
      expect(x('×', ltr), lessThan(x(name, ltr)));
      expect(x('2', rtl), greaterThan(x('×', rtl)));
      expect(x('×', rtl), greaterThan(x(name, rtl)));
    });
  }
}
