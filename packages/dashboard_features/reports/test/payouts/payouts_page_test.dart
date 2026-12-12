// `/reports/payouts` Pay-outs, driven through the real app shell: the gate,
// the two reads, the totals by type (Unspecified its own) with the change
// from the previous period, the period-size switch and its legend, the
// colours by type, the splits, the stock items, the cash flow, the list's
// filters (kept and dropped across scopes) and corrected rows, and the
// export, which walks every pay-out page by page even when the list was
// refused. The words are the web's (the synced core table).
import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashSidebar, PrefetchOnIntent;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/payouts/payouts_lib.dart';
import 'package:dashboard_reports/src/payouts/payouts_list.dart';
import 'package:dashboard_reports/src/payouts/payouts_page.dart';
import 'package:dashboard_reports/src/payouts/payouts_sections.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// The tile of [type] (`total`, a type, `unspecified`).
String tile(WidgetTester tester, String type) =>
    textsIn(tester, 'payouts-tile:$type');

/// The rows the list shows, by id.
List<String> listed(WidgetTester tester) {
  final table = tester.widget<DashDataTable<PayoutRow>>(
    find.byKey(const ValueKey('payouts-table')),
  );
  return [for (final r in table.rows) r.id];
}

/// The sidebar's Reports › Pay-outs leaf.
Finder get payoutsLeaf => find.descendant(
  of: find.byType(DashSidebar),
  matching: find.byWidgetPredicate(
    (w) => w is PrefetchOnIntent && w.to == payoutsPath,
  ),
);

void main() {
  group('the gate', () {
    testWidgets('till.read alone: Restricted with the reports\' words, '
        'nothing asked for, no sidebar leaf', (tester) async {
      final h = await pumpPayouts(tester, persona: Persona.limited);
      expect(pageText('Pay-outs'), findsOneWidget);
      expect(pageText('Not available on this account'), findsOneWidget);
      expect(exportButton, findsNothing);
      expect(h.server.callsTo(payoutsTpl), isEmpty);
      expect(h.server.callsTo(payoutRowsTpl), isEmpty);
      expect(payoutsLeaf, findsNothing);
    });

    testWidgets('till.read.branch opens it; the sidebar offers it', (
      tester,
    ) async {
      final h = await pumpPayouts(tester, persona: Persona.manager);
      expect(pageText('Not available on this account'), findsNothing);
      expect(h.server.callsTo(payoutsTpl), hasLength(1));
      expect(h.server.callsTo(payoutRowsTpl), hasLength(1));
      expect(payoutsLeaf, findsOneWidget);
    });
  });

  group('the reads', () {
    testWidgets('every branch: the sentinel, the scope\'s range, by day for '
        '30 days; the list over the same range', (tester) async {
      final h = await pumpPayouts(tester);
      final s = h.container.read(currentScopeProvider);
      final report = h.server.callsTo(payoutsTpl).single;
      expect(report.path, '/reports/branches/$allBranchesId/payouts');
      expect(report.query.keys.toSet(), {'from', 'to', 'granularity'});
      expect(report.query['granularity'], ['day']);
      expect(
        DateTime.parse(report.query['from']!.single),
        DateTime.parse(s.from),
      );
      expect(DateTime.parse(report.query['to']!.single), DateTime.parse(s.to));
      final rows = h.server.callsTo(payoutRowsTpl).single;
      expect(rows.path, '/reports/branches/$allBranchesId/payouts/rows');
      expect(rows.query.keys.toSet(), {'from', 'to'});
    });

    testWidgets('a picked branch is asked for by id; a till event refetches', (
      tester,
    ) async {
      final h = await pumpPayouts(
        tester,
        path: '$payoutsPath?branchId=${SeedIds.zamalek}',
      );
      expect(
        h.server.callsTo(payoutsTpl).last.path,
        '/reports/branches/${SeedIds.zamalek}/payouts',
      );
      final before = h.server.callsTo(payoutsTpl).length;
      final rowsBefore = h.server.callsTo(payoutRowsTpl).length;
      h.realtime.current!.emit('till.cash_movement', data: '{}');
      await h.settle();
      expect(h.server.callsTo(payoutsTpl), hasLength(before + 1));
      expect(h.server.callsTo(payoutRowsTpl), hasLength(rowsBefore + 1));
    });

    testWidgets('a quarter opens by week, a year by month', (tester) async {
      const to = '2026-10-08T20:59:59.999Z';
      final h = await pumpPayouts(
        tester,
        path: '$payoutsPath?preset=custom&from=2026-07-10T21:00:00.000Z&to=$to',
      );
      expect(h.server.callsTo(payoutsTpl).last.query['granularity'], ['week']);
      await h.go(
        '$payoutsPath?preset=custom&from=2025-10-08T21:00:00.000Z&to=$to',
      );
      expect(h.server.callsTo(payoutsTpl).last.query['granularity'], ['month']);
    });
  });

  group('the totals', () {
    testWidgets('"All pay-outs", then a tile per type, Unspecified its own, '
        'each with its count and the change worded as the web words it; '
        'corrected pay-outs in no total', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tile(tester, 'total'), contains('All pay-outs'));
      expect(tile(tester, 'total'), contains(egp(40500)));
      expect(tile(tester, 'total'), contains('5 pay-outs'));
      // (405 − 110) / 110.
      expect(
        tile(tester, 'total'),
        contains('${dashFigure('268.2%')} more than the previous period'),
      );
      // 100 against 50; the corrected 20 is out.
      expect(tile(tester, 'expense'), contains('Expense'));
      expect(tile(tester, 'expense'), contains(egp(10000)));
      expect(tile(tester, 'expense'), contains('1 pay-out'));
      expect(
        tile(tester, 'expense'),
        contains('${dashFigure('100%')} more than the previous period'),
      );
      // 30 against 60.
      expect(tile(tester, 'unspecified'), contains('Unspecified'));
      expect(tile(tester, 'unspecified'), contains(egp(3000)));
      expect(
        tile(tester, 'unspecified'),
        contains('${dashFigure('50%')} less than the previous period'),
      );
      expect(tile(tester, 'stock_purchase'), contains(egp(7500)));
      expect(tile(tester, 'stock_purchase'), contains('2 pay-outs'));
      expect(
        tile(tester, 'stock_purchase'),
        contains('None in the previous period'),
      );
      expect(tile(tester, 'owner_withdrawal'), contains(egp(20000)));
      // A type nobody used is a zero, not a missing tile; nothing in either
      // period: no change line at all.
      expect(tile(tester, 'staff_payment'), contains('Staff payment'));
      expect(tile(tester, 'staff_payment'), contains(egp(0)));
      expect(tile(tester, 'staff_payment'), contains('0 pay-outs'));
      expect(tile(tester, 'staff_payment'), isNot(contains('previous')));
      expect(tile(tester, 'bank_deposit'), contains('Bank deposit'));
      // The header says what was paid out.
      expect(
        textsIn(tester, 'payouts-subtitle'),
        contains('${egp(40500)} paid out in 5 pay-outs'),
      );
      await h.shot('totals');
    });

    testWidgets('the same as the previous period says so', (tester) async {
      final s = payoutsServer();
      addMove(s.db, seedTill(1), id: 'po-now', amount: -5000, type: 'expense');
      addMove(
        s.db,
        addOldTill(s.db, 40),
        id: 'po-then',
        amount: -5000,
        type: 'expense',
      );
      await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tile(tester, 'expense'), contains('Same as the previous period'));
    });

    testWidgets('where the cash went: a line per cost type, owner '
        'withdrawals, bank deposits, safe drops, down to what was left; '
        'cash taken unsigned; adjustments only when there are any', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      await pumpPayouts(tester, server: s.server, db: s.db);
      String line(String id) => textsIn(tester, 'payouts-flow:$id');
      expect(line('cash_taken'), isNot(contains('+')));
      expect(line('pay_ins'), contains('+${egp(4000)}'));
      expect(line('cost:expense'), contains('Expense'));
      expect(line('cost:expense'), contains('−${egp(10000)}'));
      expect(line('cost:stock_purchase'), contains('−${egp(7500)}'));
      expect(line('cost:staff_payment'), contains(egp(0)));
      expect(line('cost:unspecified'), contains('−${egp(3000)}'));
      expect(find.byKey(const ValueKey('payouts-flow:costs')), findsNothing);
      expect(line('owner_withdrawals'), contains('Owner withdrawals'));
      expect(line('owner_withdrawals'), contains('−${egp(20000)}'));
      expect(line('bank_deposits'), contains('Bank deposits'));
      expect(line('bank_deposits'), contains(egp(0)));
      expect(line('safe_drops'), contains('Safe drops'));
      expect(line('safe_drops'), contains('−${egp(30000)}'));
      expect(
        find.byKey(const ValueKey('payouts-flow:adjustments')),
        findsNothing,
      );
      expect(line('left_in_drawers'), contains('Left in the drawers'));
      expect(textsIn(tester, 'payouts-flow-note'), contains('Opening floats'));
      expect(
        pageText(
          'From the cash taken at the counter to what was left in the '
          'drawers.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('stock purchases by item: the milk, then "Not named"; an '
        'item whose purchases were all corrected is left out', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      addMove(
        s.db,
        seedTill(1),
        id: 'po-oat',
        amount: -1500,
        type: 'stock_purchase',
        itemId: 'oat',
        itemName: 'Oat milk',
      );
      addMove(
        s.db,
        seedTill(1),
        id: 'po-oat-fix',
        amount: 1500,
        kind: 'correction',
        correctsId: 'po-oat',
      );
      await pumpPayouts(tester, server: s.server, db: s.db);
      final milk = textsIn(tester, 'payouts-item:$milkId');
      expect(milk, contains('Full cream milk'));
      expect(milk, contains(egp(5000)));
      expect(milk, contains('1 pay-out'));
      final unnamed = textsIn(tester, 'payouts-item:');
      expect(unnamed, contains('Not named'));
      expect(unnamed, contains(egp(2500)));
      expect(find.byKey(const ValueKey('payouts-item:oat')), findsNothing);
      expect(pageText('Stock purchases by item'), findsOneWidget);
    });

    testWidgets('two tables, by branch (All branches, two branches) and by '
        'who recorded them: name, a column per type, Total, Pay-outs', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      final byBranch = textsIn(tester, 'payouts-split-table:branch');
      expect(byBranch, contains('Zamalek'));
      expect(byBranch, contains('Maadi'));
      final byTeller = textsIn(tester, 'payouts-split-table:teller');
      expect(byTeller, contains('Karim Adel'));
      expect(byTeller, contains('Mariam Fathy'));
      expect(byTeller, contains('Omar Fathy'));
      expect(pageText('By who recorded them'), findsOneWidget);
      expect(find.byKey(const ValueKey('payouts-split-switch')), findsNothing);
      final table = tester.widget<DashDataTable<PayoutSplitRow>>(
        find.byKey(const ValueKey('payouts-split-table:teller')),
      );
      expect(
        [for (final c in table.columns) c.label],
        [
          'Recorded by',
          'Expense',
          'Stock purchase',
          'Owner withdrawal',
          'Unspecified',
          'Total',
          'Pay-outs',
        ],
      );
      // One branch picked: by branch would repeat the tiles.
      await h.go('$payoutsPath?branchId=${SeedIds.zamalek}');
      expect(
        find.byKey(const ValueKey('payouts-split-table:branch')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('payouts-split-table:teller')),
        findsOneWidget,
      );
    });

    testWidgets('no pay-outs: zeros, the empty sentences; Export still '
        'writes the totals by type', (tester) async {
      await pumpPayouts(tester);
      expect(tile(tester, 'total'), contains(egp(0)));
      expect(
        pageText('No pay-outs from tills opened in this period'),
        findsWidgets,
      );
      expect(pageText('No stock purchases in this period'), findsOneWidget);
      expect(
        textsIn(tester, 'payouts-subtitle'),
        contains("What the drawers' cash was paid out for"),
      );
      expect(tester.widget<DashExportButton>(exportButton).enabled, isTrue);
    });
  });

  group('the trend', () {
    testWidgets('stacked by type; Weekly asks by week while the totals stay '
        'on screen, and the week starts on Saturday', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(pageText('Pay-outs over time'), findsOneWidget);
      final chart = tester.widget<DashBarChart>(
        find.byKey(const ValueKey('payouts-trend-chart')),
      );
      expect(chart.stacked, isTrue);
      expect(
        [for (final x in chart.series) x.label],
        ['Expense', 'Stock purchase', 'Owner withdrawal', 'Unspecified'],
      );
      // Every day of the range is a bar, empty days too.
      expect(chart.labels.length, greaterThanOrEqualTo(30));
      expect(pageText('Weeks start on Saturday.'), findsNothing);
      final gate = s.server.hold('GET', payoutsTpl);
      await h.tap(inKey('payouts-granularity', find.text('Weekly')));
      expect(h.server.callsTo(payoutsTpl).last.query['granularity'], ['week']);
      // The other sections keep the last answer while the trend loads.
      expect(tile(tester, 'expense'), contains(egp(10000)));
      expect(find.byKey(const ValueKey('payouts-trend-chart')), findsNothing);
      gate.release();
      await h.settle();
      final weeks = tester.widget<DashBarChart>(
        find.byKey(const ValueKey('payouts-trend-chart')),
      );
      expect(weeks.labels.length, inInclusiveRange(5, 6));
      expect(pageText('Weeks start on Saturday.'), findsOneWidget);
      final sum = [
        for (final x in weeks.series) x.values.fold<double>(0, (a, b) => a + b),
      ].fold<double>(0, (a, b) => a + b);
      expect(sum, 40500);
    });

    testWidgets('one colour per type, the web\'s table: Expense brand, '
        'Stock purchase violet, Owner withdrawal warning, Staff payment '
        'info, Bank deposit success, Unspecified grey', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      addMove(
        s.db,
        seedTill(1),
        id: 'po-staff',
        amount: -1000,
        type: 'staff_payment',
      );
      addMove(
        s.db,
        seedTill(1),
        id: 'po-bank',
        amount: -1000,
        type: 'bank_deposit',
      );
      await pumpPayouts(tester, server: s.server, db: s.db);
      final c = tester.element(payoutsPage).madarColors;
      final chart = tester.widget<DashBarChart>(
        find.byKey(const ValueKey('payouts-trend-chart')),
      );
      expect(
        {for (final x in chart.series) x.label: x.color},
        {
          'Expense': c.brand,
          'Stock purchase': c.chartViolet,
          'Owner withdrawal': c.warning,
          'Staff payment': c.info,
          'Bank deposit': c.success,
          'Unspecified': payoutTypeColorOf(c, null),
        },
      );
      // The table holds in both themes; a newer word is the same grey.
      for (final m in [MadarColors.light, MadarColors.dark]) {
        expect(payoutTypeColorOf(m, 'stock_purchase'), m.chartViolet);
        expect(payoutTypeColorOf(m, 'tips'), payoutTypeColorOf(m, null));
      }
      expect(MadarColors.light.chartViolet, const Color(0xFF795DBA));
      expect(MadarColors.dark.chartViolet, const Color(0xFFA48FE1));
    });

    testWidgets('the legend names every type with its period total, one '
        'type too', (tester) async {
      final s = payoutsServer();
      addMove(s.db, seedTill(1), id: 'po-only', amount: -4200, type: 'expense');
      await pumpPayouts(tester, server: s.server, db: s.db);
      final legend = tester.widget<DashChartLegend>(
        inKey('payouts-legend', find.byType(DashChartLegend)),
      );
      expect(
        [for (final i in legend.items) (i.label, i.value)],
        [('Expense', egp(4200))],
      );
      expect(
        tester
            .widget<DashBarChart>(
              find.byKey(const ValueKey('payouts-trend-chart')),
            )
            .legend,
        isFalse,
      );
    });

    testWidgets('a failed report: the server\'s words and Retry; the list '
        'still shows; Export is off', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      s.server.fail(
        'GET',
        payoutsTpl,
        MockResponse.error(500, 'The ledger is busy'),
        times: null,
      );
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(pageText('The ledger is busy'), findsOneWidget);
      expect(listed(tester), hasLength(6));
      expect(tester.widget<DashExportButton>(exportButton).enabled, isFalse);
      s.server.clearFailures();
      await h.tap(inKey('payouts-error', find.text('Retry')));
      expect(tile(tester, 'expense'), contains(egp(10000)));
      expect(tester.widget<DashExportButton>(exportButton).enabled, isTrue);
    });
  });

  group('the list', () {
    testWidgets('newest first; a corrected pay-out struck through with '
        '"Corrected"; an untyped one "Unspecified"', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(listed(tester), hasLength(6));
      final wrong = find.byKey(payoutCellKey('po-wrong', 'amount'));
      expect(
        find.descendant(of: wrong, matching: find.text('Corrected')),
        findsOneWidget,
      );
      final struck = tester
          .widgetList<Text>(
            find.descendant(of: wrong, matching: find.byType(Text)),
          )
          .firstWhere((t) => (t.data ?? '').contains(egp(2000)));
      expect(struck.style?.decoration, TextDecoration.lineThrough);
      expect(
        find.descendant(
          of: find.byKey(payoutCellKey('po-old', 'type')),
          matching: find.text('Unspecified'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(payoutCellKey('po-milk', 'item')),
          matching: find.text('Full cream milk'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(payoutCellKey('po-bread', 'item')),
          matching: find.text('Not named'),
        ),
        findsOneWidget,
      );
      await h.shot('list');
    });

    testWidgets('filter by type, teller, item and the note; Clear all', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await pickFilter(h, 'payouts-filter-type', 'Unspecified');
      expect(listed(tester), ['po-old']);
      await pickFilter(h, 'payouts-filter-type', 'Stock purchase');
      expect(listed(tester).toSet(), {'po-milk', 'po-bread'});
      await pickFilter(h, 'payouts-filter-item', 'Full cream milk');
      expect(listed(tester), ['po-milk']);
      await h.tap(find.byKey(const ValueKey('payouts-filter-clear')));
      expect(listed(tester), hasLength(6));
      await pickFilter(h, 'payouts-filter-teller', 'Karim Adel');
      expect(listed(tester).toSet(), {'po-milk', 'po-old'});
      await h.tap(find.byKey(const ValueKey('payouts-filter-clear')));
      await h.enterText(find.byKey(const ValueKey('payouts-search')), 'milk');
      await tester.pump(const Duration(milliseconds: 350));
      await h.settle();
      expect(listed(tester), ['po-milk']);
      await h.enterText(find.byKey(const ValueKey('payouts-search')), 'zzz');
      await tester.pump(const Duration(milliseconds: 350));
      await h.settle();
      expect(listed(tester), isEmpty);
      expect(pageText('No pay-outs match these filters'), findsOneWidget);
    });

    testWidgets('a refused range: the shorter-range sentence, no Retry; '
        'Export stays on', (tester) async {
      final s = payoutsServer();
      s.server.fail(
        'GET',
        payoutRowsTpl,
        MockResponse.error(400, 'More than 5000 pay-outs in this range'),
        times: null,
      );
      await pumpPayouts(tester, server: s.server, db: s.db);
      expect(
        pageText(
          'Too many pay-outs to list for this period. Choose a shorter date '
          'range.',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('payouts-list')),
          matching: find.text('Retry'),
        ),
        findsNothing,
      );
      expect(tester.widget<DashExportButton>(exportButton).enabled, isTrue);
    });

    testWidgets('the web\'s columns: When, Branch (All branches only), '
        'Recorded by, Type, Item, Note, Amount', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      List<String> columns() => [
        for (final c
            in tester
                .widget<DashDataTable<PayoutRow>>(
                  find.byKey(const ValueKey('payouts-table')),
                )
                .columns)
          c.label,
      ];
      expect(columns(), [
        'When',
        'Branch',
        'Recorded by',
        'Type',
        'Item',
        'Note',
        'Amount',
      ]);
      // An expense names no item: a dash, not "Not named".
      expect(
        find.descendant(
          of: find.byKey(payoutCellKey('po-clean', 'item')),
          matching: find.text('—'),
        ),
        findsOneWidget,
      );
      await h.go('$payoutsPath?branchId=${SeedIds.zamalek}');
      expect(columns(), isNot(contains('Branch')));
    });

    testWidgets('filters across scopes: a branch change drops the teller '
        'and item, keeps the type and the note; a period without the '
        'picked item drops it once the list answers', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await pickFilter(h, 'payouts-filter-type', 'Stock purchase');
      await pickFilter(h, 'payouts-filter-teller', 'Karim Adel');
      expect(listed(tester), ['po-milk']);
      await h.go('$payoutsPath?branchId=${SeedIds.zamalek}');
      final list = tester.widget<PayoutList>(find.byType(PayoutList));
      expect(list.filters.teller, isNull);
      expect(list.filters.type, 'stock_purchase');
      expect(listed(tester).toSet(), {'po-milk', 'po-bread'});
      await pickFilter(h, 'payouts-filter-item', 'Full cream milk');
      expect(listed(tester), ['po-milk']);
      // Yesterday only: the milk was bought two days ago.
      final y = MockClock.startOfCairoDay(
        MockSeed.now.subtract(const Duration(days: 1)),
      );
      final from = y.toUtc().toIso8601String();
      final to = y
          .add(const Duration(days: 1))
          .subtract(const Duration(milliseconds: 1))
          .toUtc()
          .toIso8601String();
      await h.go(
        '$payoutsPath?branchId=${SeedIds.zamalek}&preset=custom'
        '&from=$from&to=$to',
      );
      final after = tester.widget<PayoutList>(find.byType(PayoutList));
      expect(after.filters.item, isNull);
      expect(after.filters.type, 'stock_purchase');
    });
  });

  group('the export', () {
    testWidgets('Excel: "By type" then "Every pay-out", the web\'s columns, '
        'the period\'s dates; every pay-out matching the list\'s filters', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await pickFilter(h, 'payouts-filter-type', 'Stock purchase');
      await h.exportVia('Excel', exportButton);
      final spec = h.exports.built.single;
      expect(
        [for (final x in spec.sheets) x.name],
        ['By type', 'Every pay-out'],
      );
      final scope = h.container.read(currentScopeProvider);
      const f = DashFormat();
      final period = '${f.fmtDate(scope.from)} to ${f.fmtDate(scope.to)}';
      for (final sheet in spec.sheets) {
        expect(sheet.title, 'Pay-outs');
        expect(sheet.subtitle, startsWith(period));
      }
      final byType = spec.sheets.first;
      expect(
        [for (final c in byType.columns) c.header],
        ['Type', 'Pay-outs', 'Amount', 'Previous period', 'Change'],
      );
      expect(
        [for (final r in byType.rows) r[0]],
        [
          'Expense',
          'Stock purchase',
          'Owner withdrawal',
          'Staff payment',
          'Bank deposit',
          'Unspecified',
          'Total',
        ],
      );
      // Count, money in pounds, the previous period, the change as a ratio.
      expect(byType.rows.first.sublist(1), [1, 100, 50, 1]);
      expect(byType.rows.last.sublist(1, 4), [5, 405, 110]);
      final list = spec.sheets.last;
      expect(
        [for (final c in list.columns) c.header],
        [
          'Business day',
          'When',
          'Branch',
          'Recorded by',
          'Type',
          'Item',
          'Note',
          'Amount',
          'Corrected',
          'Expense advance',
        ],
      );
      expect(list.rows, hasLength(2));
      expect({for (final r in list.rows) r[4]}, {'Stock purchase'});
      expect(
        {for (final r in list.rows) r[5]},
        {'Full cream milk', 'Not named'},
      );
      expect({for (final r in list.rows) r[8]}, {'No'});
      // The business day as the API gives it: text, never a shifted date.
      expect(list.rows.first[0], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      // The export read the rows by pages, never the on-screen list's.
      final pages = h.server
          .callsTo(payoutRowsTpl)
          .where((c) => c.query.containsKey('limit'))
          .toList();
      expect(pages.single.query['limit'], ['2000']);
      expect(pages.single.query['offset'], ['0']);
      final stamp = isoString(
        h.container.read(clockProvider)(),
      ).substring(0, 10);
      expect(h.files.saved.single.filename, 'Madar-Pay-outs-$stamp.xlsx');
      await h.flushTimers();
    });

    testWidgets('with the list refused (more than 5000 pay-outs) the file '
        'still holds every pay-out, read across pages, after the large '
        'export is confirmed', (tester) async {
      final s = payoutsServer();
      final till = seedTill(1);
      for (var i = 0; i < 5003; i++) {
        addMove(
          s.db,
          till,
          id: 'bulk-${i.toString().padLeft(5, '0')}',
          amount: -100,
          type: i.isEven ? 'expense' : 'staff_payment',
          minutes: i % 600,
        );
      }
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(
        pageText(
          'Too many pay-outs to list for this period. Choose a shorter date '
          'range.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<DashExportButton>(exportButton).rowCount, 5003);
      await h.exportVia('Excel', exportButton);
      expect(find.text('Export anyway'), findsOneWidget);
      await h.tap(find.text('Export anyway'));
      await h.settle();
      final list = h.exports.built.single.sheets.last;
      expect(list.name, 'Every pay-out');
      expect(list.rows, hasLength(5003));
      // Expenses and staff payments name no item: an empty cell.
      expect({for (final r in list.rows) r[5]}, {anyOf('', isNull)});
      final pages = [
        for (final c in h.server.callsTo(payoutRowsTpl))
          if (c.query.containsKey('limit')) c.query['offset']!.single,
      ];
      expect(pages, ['0', '2000', '4000']);
      await h.flushTimers();
    });

    testWidgets('a CSV of "By type" alone reads no rows', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await h.exportVia('CSV', exportButton, null, 'By type');
      final file = h.files.saved.single;
      expect(file.filename, endsWith('.csv'));
      expect(
        h.server
            .callsTo(payoutRowsTpl)
            .where((c) => c.query.containsKey('limit')),
        isEmpty,
      );
      await h.flushTimers();
    });

    testWidgets('a page that fails: an error, no file', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      s.server.fail(
        'GET',
        payoutRowsTpl,
        MockResponse.error(500, 'The ledger is busy'),
      );
      await h.exportVia('Excel', exportButton);
      await h.expectToast('The ledger is busy');
      expect(h.exports.built, isEmpty);
      expect(h.files.saved, isEmpty);
      expect(tester.widget<DashExportButton>(exportButton).loading, isFalse);
      await h.flushTimers();
    });

    testWidgets('Export is off while the report is on its way', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final report = s.server.hold('GET', payoutsTpl);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tester.widget<DashExportButton>(exportButton).enabled, isFalse);
      report.release();
      await h.settle();
      expect(tester.widget<DashExportButton>(exportButton).enabled, isTrue);
    });

    testWidgets('Export is off while the list is on its way', (tester) async {
      final s = payoutsServer();
      final rows = s.server.hold('GET', payoutRowsTpl);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tester.widget<DashExportButton>(exportButton).enabled, isFalse);
      rows.release();
      await h.settle();
      expect(tester.widget<DashExportButton>(exportButton).enabled, isTrue);
    });

    testWidgets('Export is off when the report is refused (past 5000 tills), '
        'with no Retry', (tester) async {
      final s = payoutsServer();
      s.server.fail(
        'GET',
        payoutsTpl,
        MockResponse.error(
          400,
          'More than 5000 till sessions in this range; narrow `from`/`to`',
        ),
        times: null,
      );
      await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tester.widget<DashExportButton>(exportButton).enabled, isFalse);
      // The Tills report's words, once, no Retry.
      expect(
        pageText(
          'Too many till sessions to list for this period. Choose a shorter '
          'date range.',
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('payouts-error')),
          matching: find.text('Retry'),
        ),
        findsNothing,
      );
    });

    testWidgets('Excel spins while it runs', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      final hold = Completer<void>();
      h.exports.hold = hold.future;
      await h.exportVia('Excel', exportButton);
      expect(tester.widget<DashExportButton>(exportButton).loading, isTrue);
      hold.complete();
      await h.settle();
      expect(tester.widget<DashExportButton>(exportButton).loading, isFalse);
      await h.flushTimers();
    });

    testWidgets('the prefetch warms the period size the person last picked', (
      tester,
    ) async {
      final s = payoutsServer();
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await h.tap(inKey('payouts-granularity', find.text('Weekly')));
      final scope = h.container.read(currentScopeProvider);
      final other = Scope(
        orgId: scope.orgId,
        branchId: SeedIds.maadi,
        preset: scope.preset,
        range: scope.range,
        timezone: scope.timezone,
      );
      prefetchPayouts(DashPrefetcher(h.container), other);
      await h.settle();
      final warmed = h.server
          .callsTo(payoutsTpl)
          .where((c) => c.path.contains(SeedIds.maadi))
          .single;
      expect(warmed.query['granularity'], ['week']);
    });
  });

  group('the looks', () {
    for (final (size, locale, dark) in [
      (DashSize.desktop, 'en', false),
      (DashSize.phone, 'ar', true),
    ]) {
      testWidgets('opens titled (${size.name}, $locale)', (tester) async {
        final s = payoutsServer();
        seedPayouts(s.db);
        final h = await pumpPayouts(
          tester,
          server: s.server,
          db: s.db,
          size: size,
          locale: locale,
          dark: dark,
        );
        expect(h.location.path, payoutsPath);
        expect(find.text(h.t('nav.reportsPayouts')), findsWidgets);
        if (locale == 'ar') {
          expect(pageText('المدفوعات النقدية'), findsWidgets);
          expect(tile(tester, 'unspecified'), contains('غير محدد'));
          expect(tile(tester, 'stock_purchase'), contains('شراء بضاعة'));
        }
        await h.shot('smoke');
      });
    }
  });
}
