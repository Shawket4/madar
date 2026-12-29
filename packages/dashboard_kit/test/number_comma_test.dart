// Review N1: a comma typed as the decimal point ("0,5", "0,004") was read
// as thousands (5, 4). The rule, the same in both dashboards: a comma is a
// decimal point when it can only be one; well-formed thousands are
// thousands; a lone comma before exactly three digits ("1,250") is
// thousands for amounts and refused where a decimal is likelier (a cost
// per unit, `refuseAmbiguousComma`); anything else is not a number.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a comma that can only be a decimal point is one', () {
    expect(dashParseNumber('0,5'), 0.5);
    expect(dashParseNumber('0,004'), 0.004);
    expect(dashParseNumber('12,5'), 12.5);
    expect(dashParseNumber('1,25'), 1.25);
    expect(dashParseNumber('1,2345'), 1.2345);
    expect(dashParseNumber(',5'), 0.5);
  });

  test('thousands stay thousands', () {
    expect(dashParseNumber('1,250'), 1250);
    expect(dashParseNumber('9,000'), 9000);
    expect(dashParseNumber('1,250.00'), 1250);
    expect(dashParseNumber('1,250,000'), 1250000);
    expect(dashParseNumber('١٬٢٥٠٫٥٠'), 1250.5);
    expect(dashParseNumber('−1,250'), -1250);
  });

  test("the Arabic keyboard's comma is read as a comma", () {
    expect(dashParseNumber('١٢،٥'), 12.5);
    expect(dashParseNumber('١،٢٥٠'), 1250);
    expect(dashParseNumber('١،٢٥٠،٠٠٠'), 1250000);
    expect(dashNumberText('1،250', refuseAmbiguousComma: true), isNull);
    var typed = const TextEditingValue(text: '١٢،٥');
    for (final f in dashAmountInput) {
      typed = f.formatEditUpdate(TextEditingValue.empty, typed);
    }
    expect(typed.text, '12,5', reason: 'kept in the box, never dropped');
  });

  test('a comma that is neither is not a number', () {
    for (final bad in ['1,25,0', '0,250.5', '1,2.5', '12,50,0', '1,,5']) {
      expect(dashParseNumber(bad), isNull, reason: bad);
    }
  });

  test('where a decimal is likelier, a lone "1,250" is refused', () {
    expect(dashNumberText('1,250', refuseAmbiguousComma: true), isNull);
    expect(dashNumberText('0,004', refuseAmbiguousComma: true), '0.004');
    expect(dashNumberText('1,250.5', refuseAmbiguousComma: true), '1250.5');
    expect(dashNumberText('1,250'), '1250');
  });

  // WEB-U8 / FDASH-U5 class: a digits-only filter dropped an Arabic
  // keyboard's digits. dashLatinDigits turns them into Latin ones first,
  // one character for one, so the cursor stays where it was.
  test('dashLatinDigits types Arabic-Indic digits as Latin ones', () {
    TextEditingValue typed(String s) => TextEditingValue(
      text: s,
      selection: TextSelection.collapsed(offset: s.length),
    );
    final out = dashLatinDigits.formatEditUpdate(
      TextEditingValue.empty,
      typed('١٢٫٥'),
    );
    expect(out.text, '12.5');
    expect(out.selection, const TextSelection.collapsed(offset: 4));
    final kept = FilteringTextInputFormatter.digitsOnly.formatEditUpdate(
      TextEditingValue.empty,
      dashLatinDigits.formatEditUpdate(TextEditingValue.empty, typed('۴۲')),
    );
    expect(kept.text, '42');
    expect(
      dashLatinDigits.formatEditUpdate(typed('7'), typed('75')).text,
      '75',
    );
  });
}
