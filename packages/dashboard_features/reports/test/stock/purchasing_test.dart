// Stock & purchasing ▸ Purchases, Supplier performance, Open orders and the
// bill tabs: with Suppliers and payables, and without (the older figures; the
// web's `without-payables.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/frame/columns.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

const _bySupplier = '/purchasing/orgs/{org_id}/reports/by-supplier';
const _performance = '/purchasing/orgs/{org_id}/reports/performance';
const _spend = '/reports/orgs/{org_id}/supplier-spend';
const _branchSpend = '/reports/branches/{branch_id}/supplier-spend';
const _leadTime = '/reports/orgs/{org_id}/po-lead-time';

DashStatCard _card(WidgetTester tester, String key) => tester.widget(
  find.byWidgetPredicate((w) => w is DashStatCard && w.label == key).first,
);

Finder _cell(Object row, String column, String text) => find.descendant(
  of: find.byKey(reportCellKey(row, column)),
  matching: find.textContaining(text, findRichText: true),
);

void main() {
  testWidgets('Purchases adds up each supplier, highest first, then every '
      'month and item', (tester) async {
    final h = await pumpReport(tester, '/reports/stock?tab=purchases');
    // Delta: 320 l at 42.00 and 36 l net at 110.00.
    expect(_cell('sup-delta', 'net', '17,400.00'), findsOneWidget);
    expect(_cell('sup-nile', 'returned', '1,240.00'), findsOneWidget);
    expect(
      _card(tester, h.t('reports.stock.netPurchases')).value,
      1740000 + 1364000,
    );
    expect(find.text(h.t('reports.stock.everyPurchase')), findsOneWidget);
    expect(h.server.callsTo(_spend), isEmpty);
  });

  testWidgets('without Payables: the older spend, by supplier alone, and the '
      'full report is never asked for', (tester) async {
    final h = await pumpReport(
      tester,
      '/reports/stock?tab=purchases',
      on: reportsServer(modules: const ['pos']),
    );
    expect(h.server.callsTo(_spend), hasLength(1));
    expect(h.server.callsTo(_bySupplier), isEmpty);
    expect(find.text(h.t('payables.reports.returned')), findsNothing);
    expect(find.text(h.t('reports.stock.everyPurchase')), findsNothing);
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    expect(h.exports.built.single.sheets, hasLength(1));
    await h.flushTimers();
  });

  testWidgets('without Payables, one branch reads that branch', (tester) async {
    final h = await pumpReport(
      tester,
      '/reports/stock?tab=purchases',
      on: reportsServer(modules: const ['pos']),
      branchId: SeedIds.zamalek,
    );
    expect(h.server.callsTo(_branchSpend), hasLength(1));
    expect(h.server.callsTo(_spend), isEmpty);
  });

  testWidgets('without Payables, performance is the older lead time', (
    tester,
  ) async {
    final h = await pumpReport(
      tester,
      '/reports/stock?tab=suppliers',
      on: reportsServer(modules: const ['pos']),
    );
    expect(h.server.callsTo(_leadTime), hasLength(1));
    expect(h.server.callsTo(_performance), isEmpty);
    expect(find.text(h.t('payables.reports.fillRate')), findsNothing);
  });

  testWidgets('with Payables, a rate not known reads "—", never 0%', (
    tester,
  ) async {
    await pumpReport(tester, '/reports/stock?tab=suppliers');
    expect(_cell('sup-nile', 'ontime', '83.3%'), findsOneWidget);
    expect(_cell('sup-delta', 'ontime', '—'), findsOneWidget);
    expect(_cell('sup-delta', 'lead', '—'), findsOneWidget);
  });

  testWidgets('without Payables, open orders point at Purchasing', (
    tester,
  ) async {
    final h = await pumpReport(
      tester,
      '/reports/stock?tab=openOrders',
      on: reportsServer(modules: const ['pos']),
    );
    expect(find.text(h.t('reports.stock.ordersOnPurchasing')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-export')), findsNothing);
  });

  testWidgets('open orders: late ones said, counted by order', (tester) async {
    final h = await pumpReport(tester, '/reports/stock?tab=openOrders');
    expect(_card(tester, h.t('payables.reports.late')).value, 1);
    expect(_cell('line-0', 'expected', 'Late'), findsOneWidget);
    expect(_cell('line-1', 'po', 'po-1-000'), findsOneWidget);
  });

  testWidgets('match exceptions: three lists as one, the warning in words', (
    tester,
  ) async {
    final h = await pumpReport(tester, '/reports/stock?tab=exceptions');
    expect(find.byKey(reportCellKey('w-doc-1', 'kind')), findsOneWidget);
    expect(find.byKey(reportCellKey('r-line-7', 'kind')), findsOneWidget);
    expect(find.byKey(reportCellKey('b-doc-4-line-8', 'kind')), findsOneWidget);
    expect(_cell('w-doc-1', 'detail', '2.7%'), findsOneWidget);
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    expect(h.exports.built, hasLength(1));
    await h.flushTimers();
  });

  testWidgets('order and bill prices keep a unit price\'s fraction', (
    tester,
  ) async {
    await pumpReport(tester, '/reports/stock?tab=differences');
    expect(find.textContaining('635.005'), findsOneWidget);
    expect(find.textContaining('+'), findsWidgets);
  });

  testWidgets('what was used with no cost is a dash, and is said, not zero', (
    tester,
  ) async {
    final s = reportsServer();
    s.server.on(
      'GET',
      '/reports/orgs/{org_id}/consumption',
      (_) => MockResponse.ok(const [
        {
          'org_ingredient_id': 'milk',
          'ingredient_name': 'Milk',
          'unit': 'l',
          'consumed_qty': 4,
          'consumed_value': null,
        },
      ]),
    );
    final h = await pumpReport(tester, '/reports/stock?tab=consumption', on: s);
    final card = _card(tester, h.t('inventory.reports.consumedValue'));
    expect(card.valueText, '—');
    expect(find.text('1 ingredient has no cost, not counted'), findsOneWidget);
  });
}
