// Settings > Purchasing: the tolerance is typed in percent and stored as bp.
import 'package:dashboard_setup/src/purchasing_settings/purchasing_settings_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('percent -> bp', () {
    expect(percentTextToBp('2'), 200);
    expect(percentTextToBp('2.5'), 250);
    expect(percentTextToBp(' 0.25 '), 25);
    expect(percentTextToBp('101'), isNull);
    expect(percentTextToBp(''), isNull);
  });

  test('bp -> percent text, exact', () {
    expect(bpToPercentText(200), '2');
    expect(bpToPercentText(250), '2.5');
    expect(bpToPercentText(25), '0.25');
    expect(bpToPercentText(10000), '100');
  });

  test('round trip', () {
    for (final bp in [0, 1, 7, 100, 199, 250, 9999, 10000]) {
      expect(percentTextToBp(bpToPercentText(bp)), bp);
    }
  });
}
