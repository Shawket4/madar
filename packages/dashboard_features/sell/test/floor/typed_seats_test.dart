// A new table's seats, typed in Latin or Arabic digits.
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'floor_support.dart';

Future<Object?> _seats(WidgetTester tester, String typed) async {
  final h = await pumpFloor(tester);
  await h.tap(find.byKey(const ValueKey('floor-lock')));
  await h.tap(floorText('Main hall'));
  await h.tap(inFloor(find.text('Add table')).first);
  await h.enterText(find.byKey(const ValueKey('floor-add-label')), 'T10');
  await h.enterText(find.byKey(const ValueKey('floor-add-seats')), typed);
  await h.tap(
    find.descendant(
      of: find.byType(DashSurface),
      matching: find.text('Add table'),
    ),
  );
  await h.settle();
  final posts = h.server.callsTo(tablesPath, method: 'POST');
  await h.flushTimers();
  return posts.isEmpty ? 'refused' : (posts.single.body! as Map)['seats'];
}

void main() {
  for (final typed in ['6', '٦']) {
    testWidgets('"$typed" is 6 seats', (tester) async {
      expect(await _seats(tester, typed), 6);
    });
  }
}
