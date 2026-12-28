// Which tables can be pushed together for a big party (B5): picked on the
// floor plan, one tap a pair, on both tables.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_sell/src/area_seed.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'floor_support.dart';

String _id(String label) => SellIds.table('heliopolis', label);

DashMultiSelect<String> _pick(WidgetTester tester) =>
    tester.widget(find.byWidgetPredicate((w) => w is DashMultiSelect<String>));
bool _on(WidgetTester tester, String label) =>
    _pick(tester).values.contains(_id(label));

/// Opens the list, ticks [label], and closes it again.
Future<void> _tick(DashHarness h, String label) async {
  await h.tap(find.byWidgetPredicate((w) => w is DashMultiSelect<String>));
  await h.tap(
    find.descendant(
      of: find.byWidgetPredicate((w) => w is DashOptionList<String>),
      matching: find.text(label),
    ),
  );
  await h.tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await h.settle();
}

List<Object?> _sent(DashHarness h) => [
  for (final c in h.server.callsTo('/floor/tables/{id}', method: 'PATCH'))
    c.body,
];

void main() {
  testWidgets('no list yet: said; a tap pairs two tables, on both', (
    tester,
  ) async {
    final h = await pumpFloor(tester);
    await h.tap(find.byKey(const ValueKey('floor-lock')));
    await h.tap(tableBox('T4'));
    expect(floorText(h.t('floor.joinsNone')), findsOneWidget);
    // Not itself (T4), nor the retired one (T9); its own area's first.
    final offered = [for (final o in _pick(tester).options) o.label];
    expect(offered, isNot(contains('T4')));
    expect(offered, isNot(contains('T9')));
    expect(offered.take(5), ['T1', 'T2', 'T3', 'T5', 'T6']);
    await _tick(h, 'T3');
    expect(_sent(h), [
      {
        'joins_with': [_id('T3')],
      },
    ]);
    expect(_on(tester, 'T3'), isTrue);
    expect(floorText(h.t('floor.joinsNone')), findsNothing);
    await h.tap(tableBox('T3'));
    expect(_on(tester, 'T4'), isTrue);
    await _tick(h, 'T4');
    expect(_sent(h).last, {'joins_with': <String>[]});
    expect(floorText(h.t('floor.joinsNone')), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('a refused save goes back to what the branch has', (
    tester,
  ) async {
    final s = floorServer();
    final h = await pumpFloor(tester, s: s);
    await h.tap(find.byKey(const ValueKey('floor-lock')));
    await h.tap(tableBox('T4'));
    s.server.fail(
      'PATCH',
      '/floor/tables/{id}',
      MockResponse.denied('floor.layout.edit'),
    );
    await _tick(h, 'T3');
    await h.settle();
    expect(_on(tester, 'T3'), isFalse);
    await h.flushTimers();
  });

  testWidgets('a locked floor changes nothing', (tester) async {
    final h = await pumpFloor(tester);
    await h.tap(tableBox('T4'));
    expect(
      find.byWidgetPredicate((w) => w is DashMultiSelect<String> && w.enabled),
      findsNothing,
    );
    await h.flushTimers();
  });
}
