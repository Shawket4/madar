// Stock & purchasing ▸ Staff drinks (the web's `staff-drinks-tab.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

const _path = '/reports/stock?tab=staffDrinks';

Map<String, Object?> _drink(String id, Map<String, Object?> over) => {
  'id': id,
  'branch_id': SeedIds.zamalek,
  'business_date': '2026-10-08',
  'recorded_at': '2026-10-08T07:00:00Z',
  'item_name': 'Latte',
  'size_label': 'Large',
  'quantity': 1,
  'note': 'Badr, opening shift',
  'order_id': null,
  'cost_minor': 1850,
  'comp_minor': 6000,
  'extras_minor': 0,
  'comp_minor_reported': null,
  'allowance_at_record': 5,
  'used_before': 0,
  'overspent': false,
  'overspent_on_replay': false,
  ...over,
};

({MockServer server, MockDb db}) _with(
  List<Map<String, Object?>> drinks, {
  Map<String, Object?> summary = const {},
}) {
  final s = reportsServer();
  s.server
    ..on('GET', '/staff-pool/drinks', (_) => MockResponse.ok(drinks))
    ..on('GET', '/staff-pool/drinks/summary', (_) {
      return MockResponse.ok({
        'drinks': drinks.length,
        'quantity': drinks.length,
        'comp_minor': 6000,
        'extras_minor': 1500,
        'cost_minor': 3700,
        'overspent': 1,
        'comp_mismatches': 0,
        'unpriced': 0,
        ...summary,
      });
    });
  return s;
}

Future<DashHarness> _pump(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? on,
  bool pick = true,
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => pumpReport(
  tester,
  _path,
  on: on,
  branchId: pick ? SeedIds.zamalek : null,
  size: size,
  locale: locale,
);

DashStatCard _card(WidgetTester tester, String label) => tester.widget(
  find.byWidgetPredicate((w) => w is DashStatCard && w.label == label).first,
);

void main() {
  testWidgets('asks nothing until a branch is chosen: the pool is one shop\'s '
      'day', (tester) async {
    final h = await _pump(tester, pick: false);
    expect(find.text(h.t('staffPool.pickBranch')), findsOneWidget);
    expect(h.server.callsTo('/staff-pool/drinks'), isEmpty);
  });

  testWidgets('the figures as the endpoint returns them, and what is left on '
      'the last day', (tester) async {
    final h = await _pump(tester, on: _with([_drink('a', {})]));
    expect(_card(tester, h.t('staffPool.sumDrinks')).value, 1);
    expect(_card(tester, h.t('staffPool.sumComp')).value, 6000);
    expect(_card(tester, h.t('staffPool.sumExtras')).value, 1500);
    expect(_card(tester, h.t('staffPool.sumCost')).value, 3700);
    final over = _card(tester, h.t('staffPool.sumOver'));
    expect(over.value, 1);
    expect(over.tone, DashTone.danger);
    expect(find.textContaining('Left on '), findsOneWidget);
    // The whole period, not only its last day.
    final q = h.server.callsTo('/staff-pool/drinks').last.query;
    expect(q['from'], isNot(q['to']));
  });

  testWidgets('each drink with its note, the point of the page', (
    tester,
  ) async {
    await _pump(
      tester,
      on: _with([
        _drink('a', {'quantity': 2}),
      ]),
    );
    expect(inReport(find.text('Latte · Large × 2')), findsOneWidget);
    expect(inReport(find.text('Badr, opening shift')), findsOneWidget);
  });

  testWidgets('badges only the drinks that went over, and says quietly when '
      'the server made it so', (tester) async {
    final h = await _pump(
      tester,
      on: _with([
        _drink('a', {}),
        _drink('b', {'overspent': true, 'overspent_on_replay': true}),
      ]),
    );
    expect(find.byKey(const Key('over-badge')), findsOneWidget);
    expect(find.text(h.t('staffPool.overOnReplay')), findsOneWidget);
  });

  testWidgets('a free drink with nothing extra is 0.00, a real figure; an old '
      'till\'s has none and says why', (tester) async {
    final h = await _pump(
      tester,
      on: _with(
        [
          _drink('a', {}),
          _drink('old', {'comp_minor': null, 'extras_minor': null}),
        ],
        summary: {'unpriced': 1},
      ),
    );
    expect(inReport(find.textContaining('0.00')), findsWidgets);
    expect(find.byKey(const Key('comp-unpriced')), findsWidgets);
    expect(find.text(h.t('staffPool.unpricedNote')), findsOneWidget);
  });

  testWidgets('a till that claimed another comp is marked, with both figures', (
    tester,
  ) async {
    final h = await _pump(
      tester,
      on: _with(
        [
          _drink('a', {'comp_minor_reported': 5000}),
        ],
        summary: {'comp_mismatches': 1},
      ),
    );
    expect(find.byKey(const Key('comp-mismatch')), findsOneWidget);
    // The figure at the top, and the mark on the drink.
    expect(find.text(h.t('staffPool.sumMismatches')), findsNWidgets(2));
  });

  testWidgets('no order link where nothing can open one', (tester) async {
    final h = await _pump(
      tester,
      on: _with([
        _drink('a', {'order_id': 'o1'}),
      ]),
    );
    // No order sheet is mounted in this package: a link would do nothing.
    expect(find.text(h.t('staffPool.viewOrder')), findsNothing);
  });

  testWidgets('the totals failed: "—", said, and the rows stay', (
    tester,
  ) async {
    final s = _with([_drink('a', {})]);
    s.server.on('GET', '/staff-pool/drinks/summary', (_) {
      return MockResponse.json(500, {'error': 'x'});
    });
    final h = await _pump(tester, on: s);
    expect(find.byKey(const ValueKey('staff-summary-failed')), findsOneWidget);
    expect(_card(tester, h.t('staffPool.sumComp')).valueText, '—');
    expect(inReport(find.text('Badr, opening shift')), findsOneWidget);
  });

  testWidgets('switched off at the branch: said, with the way to set it up', (
    tester,
  ) async {
    final s = reportsServer();
    s.server.on('GET', '/staff-pool/today', (_) {
      return MockResponse.ok({
        'enabled': false,
        'allowance': 0,
        'used': 0,
        'remaining': 0,
        'over': 0,
        'branch_id': SeedIds.zamalek,
        'business_date': '2026-10-08',
        'require_note': false,
        'items': <Object?>[],
      });
    });
    final h = await _pump(tester, on: s);
    expect(find.text(h.t('staffPool.reportOff')), findsOneWidget);
    expect(find.text(h.t('staffPool.setUp')), findsOneWidget);
  });
}
