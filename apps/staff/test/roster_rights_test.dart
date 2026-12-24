// Schedule on the phone follows the server's rights: publishing a week and
// changing the roster each need their own, seeing it needs neither.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:staff_core/staff_core.dart';

import 'support.dart';

void main() {
  useCoreWords();
  setUpAll(initializeDateFormatting);

  Future<void> draftWeek(WidgetTester t, List<String> caps) async {
    await pumpApp(
      t,
      lang: 'en',
      who: 'e2',
      core: (c) => c.edit = (v) => v['caps'] = caps,
      manage: true,
      tab: 2,
      size: const Size(820, 1180),
    );
    await frames(t, 30);
    for (var i = 0; i < 2; i++) {
      await t.tap(
        find
            .byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == tr('staff.next'),
            )
            .first,
      );
      await frames(t);
    }
  }

  testWidgets('who may change and publish the roster is offered both', (
    t,
  ) async {
    await draftWeek(t, [
      'hr.schedule.read',
      'hr.schedule.edit',
      'hr.schedule.publish',
    ]);
    expect(find.text(tr('staff.publish_week')), findsOneWidget);
    expect(find.text(tr('staff.coverage_needs')), findsOneWidget);
    expect(find.bySemanticsLabel(tr('staff.add_shift')), findsWidgets);
    await finish(t);
  });

  testWidgets('who only sees the roster is offered neither', (t) async {
    await draftWeek(t, ['hr.schedule.read']);
    expect(find.text(tr('staff.draft')), findsOneWidget);
    expect(find.text(tr('staff.publish_week')), findsNothing);
    expect(find.text(tr('staff.coverage_needs')), findsNothing);
    expect(find.bySemanticsLabel(tr('staff.add_shift')), findsNothing);
    await finish(t);
  });
}
