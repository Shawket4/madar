// The small text and number rules the menu pages share.
import 'package:dashboard_catalog_menu/src/shared/menu_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('humanizes add-on types like the web', () {
    expect(humanizeAddonType('milk_type'), 'Milk');
    expect(humanizeAddonType('extra_shot'), 'Extra Shot');
    expect(humanizeAddonType('extra'), 'Extra');
  });

  test('picks the Arabic name only in Arabic', () {
    const tr = {'en': 'Latte', 'ar': 'لاتيه'};
    expect(translatedName('Latte', tr, 'ar'), 'لاتيه');
    expect(translatedName('Latte', tr, 'en'), 'Latte');
    expect(translatedName('Latte', const {'en': 'Latte'}, 'ar'), 'Latte');
  });

  test('formats quantities and pounds as the web prints numbers', () {
    expect(fmtQty(180), '180');
    expect(fmtQty(0.33333), '0.333');
    expect(fmtQty(2.0005), '2.001');
    expect(egpText(4550), '45.5');
    expect(egpText(11500), '115');
  });

  test('reads a typed number by the one rule, and guesses nothing', () {
    expect(typedNumber('12,5'), 12.5);
    expect(typedNumber('1,250'), 1250);
    for (final no in ['', '45 EGP', '4x', '1.2.3']) {
      expect(typedNumber(no).isNaN, isTrue, reason: no);
    }
  });
}
