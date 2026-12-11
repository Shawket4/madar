// Cost per unit keeps six decimals of a piastre (FDASH-W2-2; the web's
// cost-piastres.test.ts).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('typed EGP to piastres, exact, never whole piastres', () {
    expect(egpTextToCostPiastres('0.004'), 0.4);
    expect(egpTextToCostPiastres('0.0456'), 4.56);
    expect(egpTextToCostPiastres('0.0475'), 4.75);
    expect(egpTextToCostPiastres('12'), 1200);
    expect(egpTextToCostPiastres('19.99'), 1999);
    expect(egpTextToCostPiastres('.5'), 50);
    expect(egpTextToCostPiastres('0.00000001'), 0.000001);
    expect(egpTextToCostPiastres('٠٫٠٠٤'), 0.4);
    expect(egpTextToCostPiastres(' 0 '), 0);
  });

  // Review N1: a decimal comma is never read as thousands.
  test('a comma typed as the decimal point', () {
    expect(egpTextToCostPiastres('0,004'), 0.4);
    expect(egpTextToCostPiastres('0,5'), 50);
    expect(egpTextToCostPiastres('1,250.5'), 125050);
    // "1,250" could be 1.25 or 1250 EGP per unit: refused, never guessed.
    expect(egpTextToCostPiastres('1,250'), isNull);
  });

  test('anything but a non-negative number is refused', () {
    for (final bad in ['', ' ', '-5', 'abc', '1e-3', '1.2.3', '50..0']) {
      expect(egpTextToCostPiastres(bad), isNull, reason: bad);
    }
  });

  test('a stored cost as the EGP text to edit', () {
    expect(costPiastresToEgpText(0.4), '0.004');
    expect(costPiastresToEgpText(4.56), '0.0456');
    expect(costPiastresToEgpText(1200), '12');
    expect(costPiastresToEgpText(1200.0), '12');
    expect(costPiastresToEgpText(0.000001), '0.00000001');
    expect(costPiastresToEgpText(1999), '19.99');
    // Review N5: a stored negative cost keeps its sign on screen.
    expect(costPiastresToEgpText(-40), '-0.4');
    for (final s in ['0.004', '0.0456', '12', '19.99', '0.00000001']) {
      expect(costPiastresToEgpText(egpTextToCostPiastres(s)!), s);
    }
  });
}
