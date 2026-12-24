// A deduction is the number typed: "12,5" is 12.50, never 125.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'now_support.dart';

Future<Object?> _deducted(WidgetTester tester, String typed) async {
  final h = await pumpTeam(tester);
  await h.tap(rowOf('Karim Adel · ${h.t('dawam.flag_left_mid_shift')}'));
  Future<void> type(String label, String text) => h.enterText(
    find.descendant(
      of: inSurface(
        find.byWidgetPredicate(
          (w) => w is DashTextField && w.label == h.t(label),
        ),
      ),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await type('dawam.deductAmount', typed);
  await type('dawam.deductReason', 'Left for two hours');
  await h.tap(surfaceButton(h.t('dawam.deduct')));
  final sent = h.server.callsTo(resolveT).last.body! as Map;
  await h.flushTimers();
  return sent['amount_piastres'];
}

void main() {
  for (final typed in ['12.5', '12,5']) {
    testWidgets('"$typed" pounds is taken as 12.50', (tester) async {
      expect(await _deducted(tester, typed), 1250);
    });
  }
}
