// Half a day off is half a day worked: Home still offers Clock in, and a
// manager can still punch the person in (RQ-8).
import 'package:flutter_test/flutter_test.dart';
import 'package:staff_core/staff_core.dart';

import 'support.dart';

void main() {
  useCoreWords();
  setUpAll(loadFonts);

  /// Sara's shift today, 08:00-16:00, with leave on it.
  void Function(FakeCore) leave({required bool half, String? which}) =>
      (core) => core.edit = (v) {
        final today = (v['now'] as String).substring(0, 10);
        for (final s in (v['shifts'] as List).cast<Map<String, dynamic>>()) {
          if (s['id'] != 'e1|$today|zM') continue;
          s['leave'] = 'paid';
          s['half_leave'] = half;
          s['leave_half'] = which;
        }
      };

  for (final (which, suffix) in [
    ('first', 'staff.half_day_first_suffix'),
    ('second', 'staff.half_day_second_suffix'),
  ]) {
    testWidgets('the $which half off: Clock in is offered', (t) async {
      await pumpApp(
        t,
        lang: 'en',
        who: 'e1',
        core: leave(half: true, which: which),
      );
      await frames(t);
      expect(
        find.textContaining(
          RegExp('${tr('staff.on_leave')}${tr(suffix)}', caseSensitive: false),
        ),
        findsOneWidget,
      );
      await t.tap(find.text(tr('staff.clock_in')));
      await frames(t);
      expect(lastAct()['action'], 'clock_in');
      await finish(t);
    });
  }

  testWidgets('a whole day off offers none', (t) async {
    await pumpApp(t, lang: 'en', who: 'e1', core: leave(half: false));
    await frames(t);
    expect(find.text(tr('staff.clock_in')), findsNothing);
    await finish(t);
  });

  for (final half in [true, false]) {
    testWidgets('a manager can punch them in: $half, half a day off', (
      t,
    ) async {
      await pumpApp(
        t,
        lang: 'en',
        who: 'e3',
        manage: true,
        core: leave(half: half, which: half ? 'second' : null),
      );
      await frames(t);
      final sara = find.text('Sara Ahmed').first;
      await t.ensureVisible(sara);
      await t.tap(sara);
      await frames(t, 30);
      expect(
        find.text(tr('staff.punch_in')),
        half ? findsOneWidget : findsNothing,
      );
      await finish(t);
    });
  }
}
