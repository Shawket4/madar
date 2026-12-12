// `/reports/payouts` Pay-outs, driven through the real app shell: the gate,
// the two reads, the totals by type (Unspecified its own) with the change
// from the previous period, the period-size switch, the splits, the stock
// items, the cash flow, the list's filters and corrected rows, the export.
import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashSidebar, PrefetchOnIntent;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/payouts/payouts_list.dart';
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
    testWidgets('a tile per type, Unspecified its own, each with the change '
        'from the previous period; corrected pay-outs in no total', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      expect(tile(tester, 'total'), contains(egp(40500)));
      // (405 − 110) / 110.
      expect(
        tile(tester, 'total'),
        contains('${dashFigure('+268.2%')} vs previous period'),
      );
      // 100 against 50; the corrected 20 is out.
      expect(tile(tester, 'expense'), contains('Expense'));
      expect(tile(tester, 'expense'), contains(egp(10000)));
      expect(
        tile(tester, 'expense'),
        contains('${dashFigure('+100%')} vs previous period'),
      );
      // 30 against 60.
      expect(tile(tester, 'unspecified'), contains('Unspecified'));
      expect(tile(tester, 'unspecified'), contains(egp(3000)));
      expect(
        tile(tester, 'unspecified'),
        contains('${dashFigure('−50%')} vs previous period'),
      );
      expect(tile(tester, 'stock_purchase'), contains(egp(7500)));
      expect(
        tile(tester, 'stock_purchase'),
        contains('None in the previous period'),
      );
      expect(tile(tester, 'owner_withdrawal'), contains(egp(20000)));
      // A type nobody used is a zero, not a missing tile.
      expect(tile(tester, 'staff_payment'), contains('Staff payment'));
      expect(tile(tester, 'staff_payment'), contains(egp(0)));
      expect(tile(tester, 'bank_deposit'), contains('Bank deposit'));
      await h.shot('totals');
    });

    testWidgets('where the cash went adds up to what was left', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      await pumpPayouts(tester, server: s.server, db: s.db);
      String line(String id) => textsIn(tester, 'payouts-flow:$id');
      expect(line('pay_ins'), contains('+${egp(4000)}'));
      // Expense 100 + stock purchase 75 + unspecified 30.
      expect(line('costs'), contains('−${egp(20500)}'));
      expect(
        line('costs'),
        contains('Expense, stock purchase, staff payment and unspecified'),
      );
      expect(line('owner_withdrawal'), contains('−${egp(20000)}'));
      expect(line('bank_deposit'), contains(egp(0)));
      expect(line('safe_drops'), contains('−${egp(30000)}'));
      expect(line('left_in_drawers'), contains('Left in the drawers'));
    });

    testWidgets('stock purchases by item: the milk, then "Not named"', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      await pumpPayouts(tester, server: s.server, db: s.db);
      final milk = textsIn(tester, 'payouts-item:$milkId');
      expect(milk, contains('Full cream milk'));
      expect(milk, contains(egp(5000)));
      expect(milk, contains('1 pay-out'));
      final unnamed = textsIn(tester, 'payouts-item:');
      expect(unnamed, contains('Not named'));
      expect(unnamed, contains(egp(2500)));
    });

    testWidgets('by branch, then by teller (who recorded it)', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      final byBranch = textsIn(tester, 'payouts-split-table:branch');
      expect(byBranch, contains('Zamalek'));
      expect(byBranch, contains('Maadi'));
      await h.tap(inKey('payouts-split-switch', find.text('By teller')));
      final byTeller = textsIn(tester, 'payouts-split-table:teller');
      expect(byTeller, contains('Karim Adel'));
      expect(byTeller, contains('Mariam Fathy'));
      expect(byTeller, contains('Omar Fathy'));
      expect(pageText('Who recorded each pay-out.'), findsOneWidget);
    });

    testWidgets('no pay-outs: zeros and the empty sentences', (tester) async {
      await pumpPayouts(tester);
      expect(tile(tester, 'total'), contains(egp(0)));
      expect(
        pageText('No pay-outs from tills opened in this period'),
        findsWidgets,
      );
      expect(pageText('No stock purchases in this period'), findsOneWidget);
      expect(tester.widget<DashExportButton>(exportButton).enabled, isFalse);
    });
  });

  group('the trend', () {
    testWidgets('stacked by type; Week asks by week while the totals stay '
        'on screen, and the week starts on Saturday', (tester) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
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
      final gate = s.server.hold('GET', payoutsTpl);
      await h.tap(inKey('payouts-granularity', find.text('Week')));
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
      expect(
        pageText(
          'Stacked by what each pay-out was for. Weeks start on Saturday.',
        ),
        findsOneWidget,
      );
      final sum = [
        for (final x in weeks.series) x.values.fold<double>(0, (a, b) => a + b),
      ].fold<double>(0, (a, b) => a + b);
      expect(sum, 40500);
    });

    testWidgets('a failed report: the server\'s words and Retry; the list '
        'still shows', (tester) async {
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
      s.server.clearFailures();
      await h.tap(inKey('payouts-error', find.text('Retry')));
      expect(tile(tester, 'expense'), contains(egp(10000)));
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

    testWidgets('a refused range: the shorter-range sentence, no Retry', (
      tester,
    ) async {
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
    });
  });

  group('the export', () {
    testWidgets('Excel: the list as filtered and the totals by type', (
      tester,
    ) async {
      final s = payoutsServer();
      seedPayouts(s.db);
      final h = await pumpPayouts(tester, server: s.server, db: s.db);
      await pickFilter(h, 'payouts-filter-type', 'Stock purchase');
      await h.exportVia('Excel', exportButton);
      final spec = h.exports.built.single;
      expect([for (final x in spec.sheets) x.name], ['Pay-outs', 'By type']);
      final list = spec.sheets.first;
      expect(
        [for (final c in list.columns) c.header],
        [
          'Business date',
          'Time',
          'Branch',
          'Branch ref.',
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
      expect({for (final r in list.rows) r[5]}, {'Stock purchase'});
      final byType = spec.sheets.last;
      expect(
        [for (final c in byType.columns) c.header],
        ['Type', 'Amount', 'Count', 'Previous period', 'Change'],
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
        ],
      );
      // Money in pounds; the change as a ratio.
      expect(byType.rows.first[1], 100);
      expect(byType.rows.first[3], 50);
      expect(byType.rows.first[4], 1);
      final stamp = isoString(
        h.container.read(clockProvider)(),
      ).substring(0, 10);
      expect(h.files.saved.single.filename, 'Madar-Pay-outs-$stamp.xlsx');
      await h.flushTimers();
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
        expect(find.text(h.t('reports.payouts.title')), findsWidgets);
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
