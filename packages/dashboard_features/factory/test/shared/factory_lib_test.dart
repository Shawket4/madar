// The factory's pure rules, against the figures the visuals show and the
// server's vectors (scale rule, extra cost, differences).
import 'package:dashboard_factory/src/orders/void_dialog.dart';
import 'package:dashboard_factory/src/shared/factory_lib.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scale rule (half away from zero at the leaf)', () {
    test('a whole batch is the recipe', () {
      expect(scaleQty(5, 20, 20), 5);
      expect(scaleQty(0.5, 20, 20), 0.5);
    });

    test('a part batch scales and rounds to thousandths', () {
      // 5 kg x 12 / 20 = 3 kg; 1 x 1 / 3 = 0.333.
      expect(scaleQty(5, 12, 20), 3);
      expect(scaleQty(1, 1, 3), 0.333);
      // 2 x 1 / 3 = 0.6666.. -> 0.667 (half away from zero).
      expect(scaleQty(2, 1, 3), 0.667);
    });

    test('a zero batch size scales to nothing', () {
      expect(scaleQty(5, 12, 0), 0);
    });

    test('the extra cost scales in whole piastres', () {
      expect(scaleExtra(5000, 20, 20), 5000);
      expect(scaleExtra(5000, 10, 20), 2500);
      // 1 piastre x 1 / 2 = 0.5 -> 1 (half away).
      expect(scaleExtra(1, 1, 2), 1);
    });

    test('differences are exact in thousandths', () {
      expect(differenceOf(0.3, 0.1 + 0.2), 0);
      expect(differenceOf(2, 2.5), 0.5);
    });
  });

  group('money helpers', () {
    test('EGP text becomes piastres, nonsense becomes null', () {
      expect(egpTextToPiastres('50'), 5000);
      expect(egpTextToPiastres('1150.5'), 115050);
      expect(egpTextToPiastres('abc'), isNull);
    });

    test('piastres read back as EGP text', () {
      expect(piastresToEgpText(5000), '50');
    });
  });

  group('void', () {
    test('a blank note is not a reason', () {
      expect(voidNoteOk(''), isFalse);
      expect(voidNoteOk('   '), isFalse);
      expect(voidNoteOk('wrong batch'), isTrue);
    });
  });
}
