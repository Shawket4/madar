// How many people an hour needs, typed in Latin or Arabic digits.
import 'package:dashboard_api/mock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../menu_support.dart';
import 'schedule_support.dart';

/// Saturday 08:00 needs 2; [typed] over it, saved: what it needs then.
Future<Object?> _need(WidgetTester tester, String typed) async {
  final s = scheduleServer(
    edit: (db) => db['coverage_needs'].insert({
      'org_id': SeedIds.sabahOrg,
      'branch_id': SeedIds.zamalek,
      'day_of_week': 6,
      'band_start': '08:00:00',
      'band_end': '09:00:00',
      'staff': 2,
      'department_id': null,
    }, timestamps: false),
  );
  final h = await pumpSchedule(tester, s: s);
  await pageAct(h, 'Coverage needs');
  await h.enterText(find.byKey(const ValueKey('coverage-6-8')), typed);
  await h.tapText('Save');
  await h.settle();
  final needs =
      ((h.server.callsTo(coverageT, method: 'PUT').single.body!
                  as Map)['needs']!
              as List)
          .cast<Map<String, Object?>>();
  await h.flushTimers();
  return needs.isEmpty ? 'no need' : needs.single['staff'];
}

void main() {
  for (final typed in ['5', '٥']) {
    testWidgets('"$typed" is 5 people', (tester) async {
      expect(await _need(tester, typed), 5);
    });
  }
}
