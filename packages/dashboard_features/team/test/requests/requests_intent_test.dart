// Intent warming on Requests (owner rule): a status segment, a kind option,
// New request and a mission's Approve warm exactly the read their press
// makes, so the press asks nothing more.
import 'package:dashboard_core/testing.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'requests_support.dart';

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  return mouse;
}

int _lists(DashHarness h, String param, String value) => [
  for (final c in h.server.callsTo(listT, method: 'GET'))
    if (c.query[param]?.single == value) c,
].length;

void main() {
  testWidgets('intent: a status and a kind option warm their list; '
      'pressing asks nothing more', (tester) async {
    final h = await pumpRequests(tester);
    final mouse = await _mouse(tester);
    expect(_lists(h, 'status', 'approved'), 0);
    await h.tap(pageText('All statuses'));
    final approved = find.text('Approved').hitTestable().last;
    await mouse.moveTo(tester.getCenter(approved));
    await h.settle();
    expect(_lists(h, 'status', 'approved'), 1);
    await h.tap(approved);
    expect(_lists(h, 'status', 'approved'), 1);

    await h.tap(pageText('All kinds'));
    final leave = find
        .descendant(
          of: find.byWidgetPredicate(
            (w) => w.runtimeType.toString().startsWith('DashOptionList'),
          ),
          matching: find.text('Leave'),
        )
        .last;
    await mouse.moveTo(tester.getCenter(leave));
    await h.settle();
    expect(_lists(h, 'kind', 'leave'), 1);
    await h.tap(leave);
    expect(_lists(h, 'kind', 'leave'), 1);
  });

  testWidgets('intent: New request warms the active people; the dialog asks '
      'nothing more', (tester) async {
    final h = await pumpRequests(tester);
    final mouse = await _mouse(tester);
    int active() => h.server
        .callsTo(employeesT, method: 'GET')
        .where((c) => c.query['employment_status']?.single == 'active')
        .length;
    await mouse.moveTo(tester.getCenter(pageText('New request')));
    await h.settle();
    final warmed = active();
    expect(warmed, 1);
    await h.tap(pageText('New request'));
    expect(active(), warmed);
  });
}
