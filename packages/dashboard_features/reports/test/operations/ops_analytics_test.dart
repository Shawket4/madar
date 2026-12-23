// Operations › Items, Tellers, Waiters, Branches (REP-OPS-047…055, 063,
// 064, 065, 066) and the table kit's states there (REP-ALL-018, 019).
import 'package:dashboard_api/dashboard_api.dart'
    show AddonSalesRow, BranchComparison, TellerStats, WaiterStats;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/area_seed.dart';
import 'package:dashboard_reports/src/mock/operations_mock.dart';
import 'package:dashboard_reports/src/sales/items_tab.dart';
import 'package:dashboard_reports/src/frame/charts.dart';
import 'package:dashboard_reports/src/sales/rank_table.dart';
import 'package:dashboard_reports/src/frame/report_kit.dart';
import 'package:dashboard_reports/src/frame/support.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

List<MockRow> _orders(DashHarness h, List<String> branchIds) {
  final s = h.container.read(currentScopeProvider);
  return reportOrders(
    h.db!,
    branchIds: branchIds,
    from: DateTime.parse(s.from),
    to: DateTime.parse(s.to),
  );
}

Finder get _rankFinder => inPage(find.byKey(const ValueKey('ops-items-table')));

OpsRankTable<OpsItemRow> _rankTable(WidgetTester tester) =>
    tester.widget<OpsRankTable<OpsItemRow>>(_rankFinder);

DashDataTable<T> _table<T>(WidgetTester tester, String key) =>
    tester.widget<DashDataTable<T>>(inPage(find.byKey(ValueKey(key))));

List<String> _headers<T>(WidgetTester tester, String key) => [
  for (final c in _table<T>(tester, key).columns) c.label,
];

void _expectRange(DashHarness h, MockCall call) {
  final s = h.container.read(currentScopeProvider);
  expect(DateTime.parse(call.query['from']!.single), DateTime.parse(s.from));
  expect(DateTime.parse(call.query['to']!.single), DateTime.parse(s.to));
}

/// The titled table card [title] (the report kit's `TableCard`).
Finder _tableCard(String title) => inPage(
  find.ancestor(of: find.text(title), matching: find.byType(TableCard)),
);

void main() {
  group('Items', () {
    testWidgets('REP-OPS-047 / item 7 the ranked Items table: combined item '
        'sales, top 50, joined with the period\'s sales (revenue, category) '
        'and the menu (pictures)', (tester) async {
      final h = await pumpOps(tester);
      await openTab(h, 'Items');
      final call = h.server.callsTo(itemsRoute).single;
      expect(call.path, '/reports/branches/$allBranchesId/items-combined');
      expect(call.query['limit'], ['50']);
      _expectRange(h, call);
      // The Overview's read, the same key: one cache for both tabs.
      expect(h.server.callsTo(salesRoute), hasLength(1));
      final t = _rankTable(tester);
      expect(
        [t.lead.label, for (final c in t.columns) c.label],
        ['Item', 'Sold', 'Item sales', 'Share', 'Price', 'Avg. extra'],
      );
      expect(t.initialSort, (columnId: 'quantity', descending: true));
      final want = opsCombinedItems(_orders(h, SeedIds.sabahBranches));
      expect([for (final r in t.rows) r.id], [for (final r in want) r.itemId]);
      expect(
        [for (final r in t.rows) r.rank],
        [for (var i = 1; i <= want.length; i++) i],
      );
      expect(t.rows.first.quantity, want.first.totalQty);
      // Revenue, share and the average extra are the sales report's
      // figures; the price is the menu's.
      final sales = opsBranchSales(
        branchId: allBranchesId,
        branchName: 'x',
        orders: _orders(h, SeedIds.sabahBranches),
      );
      final sold = {
        for (final c in sales.byCategory)
          for (final i in c.items) i.menuItemId: (i, c.categoryName),
      };
      final total = t.rows.fold<int>(0, (a, r) => a + r.revenue);
      expect(total, greaterThan(0));
      for (final r in t.rows) {
        final s = sold[r.id];
        expect(r.revenue, s?.$1.revenue ?? 0);
        expect(r.category, s?.$2);
        expect(r.share, closeTo(r.revenue / total, 1e-9));
        if (s != null && s.$1.quantitySold > 0) {
          expect(r.avgExtra, s.$1.avgExtra);
          expect(r.avgExtra, isNotNull);
        } else {
          expect(r.avgExtra, isNull);
        }
        final sizes = [
          for (final m in seedMenu)
            if (MockSeed.menuItemId(m.key) == r.id)
              for (final (_, egp) in m.sizes) egp * 100,
        ]..sort();
        if (sizes.isNotEmpty) {
          expect((r.priceMin, r.priceMax), (sizes.first, sizes.last));
        }
      }
      // Some item was sold with add-ons: an extra above zero shows.
      expect(t.rows.any((r) => (r.avgExtra ?? 0) > 0), isTrue);
      // A several-size item reads as a range, the currency once.
      final ranged = t.rows.firstWhere((r) => r.priceMin != r.priceMax);
      expect(
        opsPriceRangeText(
          h.container.read(formatProvider),
          ranged.priceMin,
          ranged.priceMax,
        ),
        matches(RegExp(r'^EGP \d[\d,]*\.\d\d–\d[\d,]*\.\d\d$')),
      );
      expect(t.rows.fold<double>(0, (a, r) => a + r.share), closeTo(1, 1e-9));
      expect(inPage(find.text(t.rows.first.name)), findsOneWidget);
      // The figures read end-aligned, in the app's money format.
      final f = h.container.read(formatProvider);
      expect(
        inPage(find.text(dashFigure(f.fmtMoney(t.rows.first.revenue)))),
        findsWidgets,
      );
      expect(pageText(h.t('analytics.tabs.items')), findsWidgets);
      await h.shot('operations/items');
    });

    testWidgets('REP-OPS-048 add-on sales, top 20: Name, sold, Revenue; 10 '
        'a page so rows 11–20 are on page 2', (tester) async {
      DashHarness.pageSizeForTest = 10;
      final h = await pumpOps(tester);
      await openTab(h, 'Items');
      final call = h.server.callsTo(addonsRoute).single;
      expect(call.query['limit'], ['20']);
      _expectRange(h, call);
      final want = opsAddonSales(h.db!, _orders(h, SeedIds.sabahBranches));
      // The Amount column shows only when a dose row is in the answer (C9).
      expect(_headers<AddonSalesRow>(tester, 'ops-addons-table'), [
        'Name',
        'Choice',
        if (want.any((r) => r.doseTicks != null)) 'Amount used',
        'Sold',
        'Item sales',
      ]);
      final t = _table<AddonSalesRow>(tester, 'ops-addons-table');
      expect(t.rows.length, want.length.clamp(0, 20));
      final f = h.container.read(formatProvider);
      final table = inPage(find.byKey(const ValueKey('ops-addons-table')));
      expect(
        find.descendant(
          of: table,
          matching: find.text(dashFigure(f.fmtMoney(want.first.revenue))),
        ),
        findsOneWidget,
      );
      if (t.rows.length > 10) {
        expect(dashPagerPage(tester, of: table), 'Page 1 of 2');
      }
    });

    testWidgets('REP-OPS-047 / 048 errors: each table card its own card '
        'error and Retry (the charts\' look, web b448fd9), asking only its '
        'read again', (tester) async {
      final s = opsServer();
      final refusal = MockResponse.error(500, 'The items read failed');
      s.server.fail('GET', itemsRoute, refusal, times: null);
      final h = await pumpOps(tester, server: s.server, db: s.db);
      await openTab(h, 'Items');
      final items = _tableCard('Items');
      expect(
        find.descendant(of: items, matching: find.text("Couldn't load this")),
        findsOneWidget,
      );
      expect(
        find.descendant(of: items, matching: find.byType(DashDataTable)),
        findsNothing,
      );
      // The add-ons card is untouched.
      expect(
        find.descendant(
          of: _tableCard('Addon Sales'),
          matching: find.text("Couldn't load this"),
        ),
        findsNothing,
      );
      await h.shot('operations/items-failed');
      s.server.clearFailures();
      // The tab press's warm-up failed too (dropped, read again): count from
      // here.
      final asked = h.server.callsTo(itemsRoute).length;
      final addons = h.server.callsTo(addonsRoute).length;
      // While the retry runs: still the error, never the empty words.
      final gate = s.server.hold('GET', itemsRoute);
      await h.tap(find.descendant(of: items, matching: find.text('Retry')));
      expect(
        find.descendant(of: items, matching: find.text("Couldn't load this")),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: items,
          matching: find.text('No data for this period'),
        ),
        findsNothing,
      );
      gate.release();
      await h.settle();
      expect(h.server.callsTo(itemsRoute), hasLength(asked + 1));
      expect(h.server.callsTo(addonsRoute), hasLength(addons));
      expect(
        find.descendant(of: items, matching: find.text("Couldn't load this")),
        findsNothing,
      );
    });

    testWidgets('REP-OPS-047 / 048 empty: "No data for this period"; '
        'loading: skeleton rows', (tester) async {
      final s = opsServer();
      final h = await pumpOps(tester, server: s.server, db: s.db);
      final gate = s.server.hold('GET', itemsRoute);
      await openTab(h, 'Items');
      expect(_rankTable(tester).loading, isTrue);
      expect(
        find.descendant(of: _rankFinder, matching: find.byType(DashSkeleton)),
        findsWidgets,
      );
      gate.release();
      await h.settle();
      await h.container
          .read(scopeProvider.notifier)
          .setCustomRange(
            '2026-01-01T00:00:00.000Z',
            '2026-01-02T00:00:00.000Z',
          );
      await h.settle();
      expect(pageText('No data for this period'), findsNWidgets(2));
    });

    testWidgets('REP-OPS-064 Arabic names on the Items tab', (tester) async {
      final h = await pumpOps(tester, locale: 'ar', size: DashSize.phone);
      await openTab(h, h.t('reports.tabs.items'));
      final want = opsCombinedItems(_orders(h, SeedIds.sabahBranches));
      final first = seedMenu.firstWhere(
        (m) => MockSeed.menuItemId(m.key) == want.first.itemId,
      );
      expect(pageText(first.ar), findsWidgets);
      await h.shot('operations/items');
    });
  });

  testWidgets('REP-OPS-065 / REP-ALL-009 a till event refetches the open '
      'analytics tab while a branch is picked; a floor event does not', (
    tester,
  ) async {
    final h = await pumpOps(tester, branchId: SeedIds.zamalek);
    await openTab(h, 'Items');
    expect(h.server.callsTo(itemsRoute), hasLength(1));
    h.realtime.current!.emit('till.opened', data: '{}');
    await h.settle();
    expect(h.server.callsTo(itemsRoute), hasLength(2));
    expect(h.server.callsTo(addonsRoute), hasLength(2));
    h.realtime.current!.emit('table.updated', data: '{}');
    await h.settle();
    expect(h.server.callsTo(itemsRoute), hasLength(2));
    await openTab(h, 'Branches');
    expect(h.server.callsTo(comparisonRoute), hasLength(1));
    h.realtime.current!.emit('till.closed', data: '{}');
    await h.settle();
    expect(h.server.callsTo(comparisonRoute), hasLength(2));
  });
}
