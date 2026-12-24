// Bills & payments on its page: three tabs of two lists each, kept in the
// address; a bill's own sheet; a supplier's statement on their page.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Cap, ExcelFormula;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/payables/bill_sheet.dart';
import 'package:dashboard_inventory/src/purchasing/supplier_page.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import 'payables_mock.dart';

const String _path = '/inventory/payables';

Finder _key(String k) => find.byKey(ValueKey(k));

({MockServer server, MockDb db}) _backend() {
  final db = MockDb.seeded();
  final server = MockServer(persona: Persona.owner, clock: db.clock);
  registerCoreMocks(server, db);
  payablesArea.registerMocks!(server, db);
  return (server: server, db: db);
}

Future<DashHarness> _open(
  WidgetTester tester, {
  String query = '',
  Set<String> without = const {},
}) {
  final s = _backend();
  if (without.isNotEmpty) grantWithout(s.server, Persona.owner, without);
  return DashHarness.pump(
    tester,
    areas: [payablesArea],
    path: '$_path$query',
    server: s.server,
    db: s.db,
  );
}

List<String> _refs(WidgetTester tester) => [
  for (final d
      in tester.widget<DashDataTable<SupplierDoc>>(_key('docs-table')).rows)
    d.ref,
];

List<String> _tabs(WidgetTester tester) => [
  for (final t
      in (tester.widget<DashListPage>(find.byType(DashListPage)).tabs!
              as DashTabs<String>)
          .items)
    if (!t.hidden) t.label,
];

void main() {
  group('bills', () {
    testWidgets('the bills, never the debit notes; what is left to pay and '
        'the next date', (tester) async {
      await _open(tester);
      expect(_tabs(tester), ['Bills', 'Payments', 'Balances']);
      expect(_refs(tester), ['BL-1', 'BL-2', 'BL-3']);
      // BL-1's own date is its last instalment's; the next one was the 5th.
      expect(find.textContaining('5 Oct'), findsWidgets);
      expect(find.textContaining('On hold'), findsWidgets);
    });

    testWidgets('Debit notes is the tab\'s second list, in the address', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tapText('Debit notes');
      expect(h.location.queryParameters['view'], 'debitNotes');
      expect(_refs(tester), ['DN-1']);
      expect(_key('payables-new-bill'), findsNothing);
      expect(_key('payables-new-debit-note'), findsOneWidget);
      expect(_key('payables-paid'), findsNothing);
    });

    testWidgets('its file adds up what is posted; a draft owes nothing', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.exportVia('Excel', _key('payables-export'));
      final sheet = h.exports.built.single.sheets.single;
      final draft = sheet.rows.firstWhere((r) => r.first == 'BL-3');
      expect(draft[4], isNotNull);
      expect(draft[5], isNull);
      expect(
        (sheet.totalsRow![5]! as ExcelFormula).formula,
        contains('"<>Draft"'),
      );
      await h.flushTimers();
    });

    testWidgets("days that could not be read are a dash, never the bill's "
        'last date, with another try', (tester) async {
      final s = _backend();
      s.server.fail(
        'GET',
        PayT.due,
        MockResponse.error(500, 'Database is resting'),
        times: null,
      );
      final h = await DashHarness.pump(
        tester,
        areas: [payablesArea],
        path: _path,
        server: s.server,
        db: s.db,
      );
      expect(_refs(tester), ['BL-1', 'BL-2', 'BL-3']);
      expect(find.textContaining('20 Oct'), findsNothing);
      expect(_key('docs-due-failed'), findsOneWidget);
      s.server.clearFailures();
      await h.tapText('Retry');
      expect(find.textContaining('5 Oct'), findsWidgets);
      expect(_key('docs-due-failed'), findsNothing);
    });

    testWidgets('a supplier in the address filters the list', (tester) async {
      final h = await _open(tester, query: '?supplier=$delta');
      expect(_refs(tester), ['BL-2']);
      // And stays when the person comes back.
      await h.go('/inventory/today');
      await h.go(_path);
      expect(_refs(tester), ['BL-2']);
    });

    testWidgets('a draft opens in its sheet and is posted there', (
      tester,
    ) async {
      final h = await _open(tester);
      await h.tapText('BL-3');
      expect(find.byType(BillSheet), findsOneWidget);
      expect(_key('bill-reverse'), findsNothing);
      await h.tap(_key('bill-post'));
      expect(h.server.callsTo(PayT.postDoc, method: 'POST'), hasLength(1));
      expect(_key('bill-post'), findsNothing);
      expect(_key('bill-reverse'), findsOneWidget);
      await h.flushTimers();
    });

    testWidgets('without the rights: no New bill, and a draft is only read', (
      tester,
    ) async {
      final h = await _open(
        tester,
        without: {Cap.purchasingBillsCreate, Cap.purchasingBillsPost},
      );
      expect(_key('payables-new-bill'), findsNothing);
      await h.tapText('BL-3');
      expect(_key('bill-post'), findsNothing);
      expect(_key('bill-edit'), findsNothing);
      expect(_key('bill-cancel-draft'), findsNothing);
    });
  });

  group('payments', () {
    testWidgets('a draft is posted from its row; a posted one is not', (
      tester,
    ) async {
      final h = await _open(tester, query: '?tab=payments');
      expect(_key('payment-post-${paymentId(1)}'), findsNothing);
      await h.tap(_key('payment-post-${paymentId(2)}'));
      expect(
        h.server.callsTo(PayT.postPayment, method: 'POST').single.path,
        contains(paymentId(2)),
      );
      expect(_key('payment-post-${paymentId(2)}'), findsNothing);
      await h.flushTimers();
    });

    testWidgets('what falls due, by week; the ticked ones add up', (
      tester,
    ) async {
      final h = await _open(tester, query: '?tab=payments&view=schedule');
      expect(_key('schedule-group-overdue'), findsOneWidget);
      expect(_key('schedule-group-next_week'), findsOneWidget);
      for (final id in [installmentId(1, 1), installmentId(2, 1)]) {
        await h.tap(
          find.descendant(
            of: _key('schedule-line-$id'),
            matching: find.byType(DashCheckbox),
          ),
        );
      }
      expect(
        find.descendant(
          of: _key('schedule-selected-cash'),
          matching: find.textContaining('5,920', findRichText: true),
          matchRoot: true,
        ),
        findsOneWidget,
      );
    });
  });

  group('balances', () {
    testWidgets('what is owed and overdue; a row opens the supplier\'s '
        'statement', (tester) async {
      final h = await _open(tester, query: '?tab=balances');
      final figures = tester
          .widget<DashFigures>(find.byType(DashFigures))
          .items;
      expect([for (final i in figures) i.value], [832000, 270000]);
      await h.tapText('Nile Roasters');
      expect(h.location.path, '/inventory/suppliers/$nile');
      expect(h.location.queryParameters['tab'], 'statement');
      expect(find.byType(SupplierPage), findsOneWidget);
      expect(_key('statement-table'), findsOneWidget);
      expect(_key('statement-formula'), findsOneWidget);
    });

    testWidgets('by age is its second list', (tester) async {
      final h = await _open(tester, query: '?tab=balances');
      await h.tapText('By age');
      expect(h.location.queryParameters['view'], 'aging');
      expect(_key('aging-table'), findsOneWidget);
      expect(find.text('Delta Dairy'), findsOneWidget);
    });
  });

  testWidgets('a tab shows only to someone who can read what it holds', (
    tester,
  ) async {
    await _open(
      tester,
      query: '?tab=payments',
      without: {Cap.purchasingPaymentsRead},
    );
    expect(_tabs(tester), ['Bills', 'Balances']);
    expect(_key('docs-table'), findsOneWidget);
  });

  testWidgets('a failed load says so with Retry, never an empty list', (
    tester,
  ) async {
    final (:server, :db) = _backend();
    final boom = MockResponse.error(500, 'The ledger is resting');
    server.fail('GET', PayT.balances, boom, times: null);
    final h = await DashHarness.pump(
      tester,
      areas: [payablesArea],
      path: '$_path?tab=balances',
      server: server,
      db: db,
    );
    expect(find.text(h.refusalWords(boom)), findsOneWidget);
    expect(find.byType(DashFigures), findsNothing);
    server.clearFailures();
    await h.tapText('Retry');
    expect(find.text('Nile Roasters'), findsOneWidget);
  });
}
