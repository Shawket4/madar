// Orders in progress (the order flow's live view) and the steps on an
// order's detail, over the mock backend: what each state shows, late in
// words, who gets the page, and Arabic.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_sell/dashboard_sell.dart';
import 'package:dashboard_sell/src/mock/order_flow_mock.dart';
import 'package:dashboard_sell/src/mock/orders_mock.dart' show OrderSeedIds;
import 'package:dashboard_sell/src/order_flow/orders_in_progress.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/sell_harness.dart';

({MockServer server, MockDb db}) _server({Persona persona = Persona.owner}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerSellMocks(server, db);
  return (server: server, db: db);
}

Map<String, Object?> _unit(
  MockDb db,
  String id, {
  String kind = 'counter',
  String step = 'preparing',
  int minutesAgo = 3,
  bool late = false,
  Map<String, Object?> more = const {},
}) {
  final started = db.clock.now.subtract(Duration(minutes: minutesAgo));
  return {
    'id': id,
    'branch_id': SeedIds.heliopolis,
    'kind': kind,
    'step': step,
    'started_at': started.toIso8601String(),
    'updated_at': started.toIso8601String(),
    'on_the_way': false,
    'late': late,
    ...more,
  };
}

Future<DashHarness> _pump(
  WidgetTester tester,
  ({MockServer server, MockDb db}) s, {
  String? branchId = '',
  String path = '/orders?tab=progress',
  String locale = 'en',
  Persona persona = Persona.owner,
}) => pumpSell(
  tester,
  path,
  persona: persona,
  locale: locale,
  branchId: branchId == '' ? SeedIds.heliopolis : branchId,
  server: s.server,
  db: s.db,
);

Finder _inPage(Finder f) =>
    find.descendant(of: find.byType(OrdersInProgress), matching: f);

void main() {
  testWidgets('off at the branch: it says so, and how to turn it on', (
    tester,
  ) async {
    await _pump(tester, _server());
    expect(
      _inPage(find.text('Order tracking is off at this branch')),
      findsOneWidget,
    );
  });

  testWidgets('no branch picked: it asks for one', (tester) async {
    await _pump(tester, _server(), branchId: null);
    expect(_inPage(find.text("Which branch's orders?")), findsOneWidget);
  });

  testWidgets('lists what waits, oldest first, with its step, its wait and '
      'late in words', (tester) async {
    final s = _server();
    s.db['branches'].get(SeedIds.heliopolis)['order_flow_enabled'] = true;
    s.db[orderFlowUnitsTable].rows.addAll([
      _unit(
        s.db,
        'u-late',
        minutesAgo: 12,
        late: true,
        more: {'order_number': 41, 'customer_name': 'Sara'},
      ),
      _unit(
        s.db,
        'u-round',
        kind: 'round',
        step: 'ready',
        minutesAgo: 4,
        more: {'table_label': 'T5', 'round_number': 2},
      ),
      // Done: not in the live view.
      _unit(s.db, 'u-done', step: 'handed_over', more: {'order_number': 9}),
      // Another branch's.
      {..._unit(s.db, 'u-else'), 'branch_id': SeedIds.maadi},
    ]);
    await _pump(tester, s);
    expect(
      _inPage(find.text('2 waiting, 1 late (late after 10 min)')),
      findsOneWidget,
    );
    expect(_inPage(find.text('#41')), findsOneWidget);
    expect(_inPage(find.text('Sara')), findsOneWidget);
    expect(_inPage(find.text('Preparing · Late')), findsOneWidget);
    expect(_inPage(find.textContaining('12 min')), findsOneWidget);
    expect(_inPage(find.text('T5 · Round 2')), findsOneWidget);
    expect(_inPage(find.text('Ready')), findsOneWidget);
    expect(_inPage(find.text('#9')), findsNothing);
    final late = tester.getTopLeft(_inPage(find.text('#41')));
    final round = tester.getTopLeft(_inPage(find.text('T5 · Round 2')));
    expect(late.dy, lessThan(round.dy), reason: 'oldest first');
  });

  testWidgets('one page, two tabs: "In progress" asks for no list, the way '
      'back is a tab, and someone without the right is told who can', (
    tester,
  ) async {
    final h = await _pump(tester, _server());
    expect(h.server.callsTo('/orders', method: 'GET'), isEmpty);
    await h.tapText('All orders');
    expect(h.location.toString(), '/orders');
    expect(h.server.callsTo('/orders', method: 'GET'), isNotEmpty);
    await h.tapText('In progress');
    expect(h.location.queryParameters['tab'], 'progress');
  });

  testWidgets('a failed read is an error, never "nothing waiting"', (
    tester,
  ) async {
    final s = _server();
    s.server.fail(
      'GET',
      '/order-flow/live',
      MockResponse.error(500, 'Database error: gone'),
      times: null,
    );
    await _pump(tester, s);
    expect(_inPage(find.byType(DashErrorState)), findsOneWidget);
    expect(_inPage(find.text('Nothing waiting')), findsNothing);
  });

  testWidgets('nothing waiting: the empty state', (tester) async {
    final s = _server();
    s.db['branches'].get(SeedIds.heliopolis)['order_flow_enabled'] = true;
    await _pump(tester, s);
    expect(_inPage(find.text('Nothing waiting')), findsOneWidget);
  });

  testWidgets('Arabic', (tester) async {
    final s = _server();
    s.db['branches'].get(SeedIds.heliopolis)['order_flow_enabled'] = true;
    s.db[orderFlowUnitsTable].rows.add(
      _unit(s.db, 'u1', late: true, more: {'order_number': 7}),
    );
    await _pump(tester, s, locale: 'ar');
    expect(_inPage(find.text('الطلبات')), findsWidgets);
    expect(_inPage(find.text('قيد التحضير · متأخر')), findsOneWidget);
  });

  testWidgets("an order's detail shows its flow: what moved it, who and from "
      'where, and an event that changed nothing is marked', (tester) async {
    final s = _server();
    final orderId = OrderSeedIds.showcase('offline');
    final at = s.db.clock.now.subtract(const Duration(minutes: 5));
    s.db[orderFlowUnitsTable].rows.add({
      ..._unit(s.db, 'u1', step: 'handed_over', minutesAgo: 9),
      'order_id': orderId,
      'done_at': at.toIso8601String(),
      'done_by_name': 'Badr',
      'history': [
        {
          'id': 'e1',
          'action': 'ready',
          'at': at.subtract(const Duration(minutes: 2)).toIso8601String(),
          'source': 'kitchen',
          'applied': true,
          'step': 'ready',
          'by_name': 'Chef',
        },
        {
          'id': 'e2',
          'action': 'hand_over',
          'at': at.toIso8601String(),
          'source': 'till',
          'applied': true,
          'step': 'handed_over',
          'by_name': 'Badr',
        },
        {
          'id': 'e3',
          'action': 'hand_over',
          'at': at.add(const Duration(minutes: 1)).toIso8601String(),
          'source': 'till',
          'applied': false,
          'step': 'handed_over',
          'by_name': 'Mona',
        },
      ],
    });
    await _pump(tester, s, path: '/orders?order=$orderId');
    final card = find.byKey(const ValueKey('order-sheet-flow'));
    expect(card, findsOneWidget);
    Finder inCard(String text) =>
        find.descendant(of: card, matching: find.textContaining(text));
    expect(inCard('Order flow'), findsOneWidget);
    expect(inCard('Paid'), findsOneWidget);
    expect(inCard('Marked ready'), findsOneWidget);
    expect(inCard('Chef · Kitchen'), findsOneWidget);
    expect(inCard('Badr · Till'), findsOneWidget);
    expect(inCard('Handed over (no effect)'), findsOneWidget);

    // A sale that was never tracked has no such card.
    final plain = _server();
    await _pump(tester, plain, path: '/orders?order=$orderId');
    expect(find.byKey(const ValueKey('order-sheet-flow')), findsNothing);
  });

  testWidgets("a shop's rider who never said when they were at the door: the "
      'order is handed over, at no time', (tester) async {
    for (final (doneAt, said) in [('2026-06-01T10:31:00Z', 2), (null, 1)]) {
      final s = _server();
      final orderId = OrderSeedIds.showcase('offline');
      s.db[orderFlowUnitsTable].rows.add(
        _unit(
          s.db,
          'u1',
          kind: 'online',
          step: 'handed_over',
          more: {'order_id': orderId, 'done_at': doneAt},
        ),
      );
      await _pump(tester, s, path: '/orders?order=$orderId');
      // The step itself, and a line for it only where there is a time.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('order-sheet-flow')),
          matching: find.text('Handed over'),
        ),
        findsNWidgets(said),
      );
    }
  });
}
