// Tills (SELL-TIL-045–055, -062): the till report panel (`?report=`).
import 'package:dashboard_api/dashboard_api.dart' show DeductionLogRow;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_sell/src/tills/till_report_sheet.dart';
import 'package:dashboard_sell/src/tills/tills_data.dart'
    show tillReportProvider;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'tills_support.dart';

Finder get _panel => find.byType(TillReportView);

Finder _section(String key) =>
    find.descendant(of: _panel, matching: find.byKey(ValueKey(key)));

String _texts(WidgetTester tester, Finder finder) => [
  for (final e
      in find
          .descendant(of: finder, matching: find.byType(RichText))
          .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join(' | ');

/// Opens [tillId]'s report at [branchId] and scrolls it whole into the tree.
Future<DashHarness> _report(
  WidgetTester tester,
  String tillId, {
  String? branchId,
  Persona persona = Persona.owner,
  MockServer? server,
  MockDb? db,
  DashSize size = DashSize.desktop,
}) => pumpTills(
  tester,
  query: 'report=$tillId',
  branchId: branchId,
  persona: persona,
  server: server,
  db: db,
  size: size,
);

void main() {
  testWidgets('SELL-TIL-045 the panel: "Till Report", the teller, Close; '
      '448 wide from the end side', (tester) async {
    final h = await _report(tester, TillIds.helioMorning);
    expect(
      find.descendant(of: _panel, matching: find.text('Till Report')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _panel, matching: find.text('Ali Hassan')),
      findsWidgets,
    );
    // The panel (its start border inside) is 448 wide.
    final size = tester.getSize(find.byType(DashSurface).last);
    expect(size.width, closeTo(tillReportWidth, 1));
    // The end side: flush with the window's right edge in English.
    expect(tester.getTopRight(find.byType(DashSurface).last).dx, 1440);
    expect(
      h.server.callsTo(tillReport).single.path,
      '/tills/${TillIds.helioMorning}/report',
    );
    expect(
      h.server.callsTo(tillSummary).single.path,
      '/reports/tills/${TillIds.helioMorning}/summary',
    );
  });

  testWidgets('SELL-TIL-045 phone: the report slides in from the end side', (
    tester,
  ) async {
    await _report(tester, TillIds.helioMorning, size: DashSize.phone);
    expectPhonePanel(tester);
  });

  testWidgets('SELL-TIL-046 report loading: four skeletons, "Loading…"', (
    tester,
  ) async {
    final s = tillsServer();
    final gate = s.server.hold('GET', tillReport);
    final h = await _report(
      tester,
      TillIds.helioMorning,
      server: s.server,
      db: s.db,
    );
    final loading = find.byKey(const ValueKey('till-report-loading'));
    expect(
      find.descendant(of: loading, matching: find.byType(DashSkeleton)),
      findsNWidgets(4),
    );
    expect(
      find.descendant(of: _panel, matching: find.text('Loading…')),
      findsOneWidget,
    );
    gate.release();
    await h.settle();
    expect(loading, findsNothing);
  });

  testWidgets('SELL-TIL-046 report error: its words and Retry', (tester) async {
    final s = tillsServer();
    s.server.fail(
      'GET',
      tillReport,
      MockResponse.error(500, 'boom'),
      times: null,
    );
    final h = await _report(
      tester,
      TillIds.helioMorning,
      server: s.server,
      db: s.db,
    );
    expect(
      find.descendant(
        of: _panel,
        matching: find.text(
          'Could not load the till report. Please try again.',
        ),
      ),
      findsOneWidget,
    );
    s.server.clearFailures();
    await h.tap(find.descendant(of: _panel, matching: find.text('Retry')));
    expect(_section('till-report-info'), findsOneWidget);
  });

  testWidgets('SELL-TIL-047 info: opened, closed, device, order numbers, '
      'bills at close, held orders left open, badges', (tester) async {
    await _report(
      tester,
      TillIds.zamalekLastEvening,
      branchId: SeedIds.zamalek,
    );
    final text = _texts(tester, _section('till-report-info'));
    for (final w in [
      'Opened',
      'Closed',
      'Device',
      'Order numbers',
      'Open bills at close',
      'Held orders left open',
      'Old open bills at close',
    ]) {
      expect(text, contains(w));
    }
    expect(text, contains('1 · EGP 85.00'));
    expect(text, matches(RegExp(r'T\d-\d+ – T\d-\d+')));
  });

  testWidgets('SELL-TIL-047/019 the flag in the report switches it to the '
      'other till', (tester) async {
    final h = await _report(tester, TillIds.helioSecond);
    final info = _section('till-report-info');
    expect(_texts(tester, info), contains('Verified on LAN'));
    await h.tap(
      find.descendant(of: info, matching: find.text('See the other till')),
    );
    expect(h.location.queryParameters['report'], TillIds.helioMorning);
    expect(
      h.server.callsTo(tillReport).last.path,
      '/tills/${TillIds.helioMorning}/report',
    );
    expect(find.byType(TillReportView), findsOneWidget);
  });

  testWidgets('SELL-TIL-048/049 Sales (orders, revenue, discounts, tax, '
      'voided count) and Payment summary (methods, net, tips, of which cash, '
      'voided amount) against the orders', (tester) async {
    final s = tillsServer();
    final id = TillIds.zamalekLastEvening;
    final orders = s.db['orders'].where((o) => o['till_id'] == id).toList();
    bool sold(MockRow o) =>
        o['status'] != 'voided' && o['status'] != 'refunded';
    // One cash tip on a paid order.
    orders.firstWhere(sold)
      ..['tip_amount'] = 2500
      ..['tip_payment_method'] = 'cash';
    int sum(Iterable<MockRow> rows, String f) =>
        rows.fold(0, (a, o) => a + ((o[f] as int?) ?? 0));
    final paid = orders.where(sold).toList();
    final voided = orders.where((o) => o['status'] == 'voided').toList();
    expect(voided, isNotEmpty);
    final h = await _report(
      tester,
      id,
      branchId: SeedIds.zamalek,
      server: s.server,
      db: s.db,
    );
    final fmt = h.container.read(formatProvider);
    String line(String key, String label) {
      final lines = tester
          .widgetList<ReportLine>(
            find.descendant(
              of: _section(key),
              matching: find.byType(ReportLine),
            ),
          )
          .where((l) => l.label == label);
      return lines.single.value;
    }

    expect(line('till-summary', h.t('dashboard.orders')), '${paid.length}');
    expect(
      line('till-summary', h.t('dashboard.revenue')),
      fmt.fmtMoney(sum(paid, 'total_amount')),
    );
    expect(
      line('till-summary', 'Discounts'),
      fmt.fmtMoney(sum(paid, 'discount_amount')),
    );
    expect(line('till-summary', 'Tax'), fmt.fmtMoney(sum(paid, 'tax_amount')));
    expect(line('till-summary', h.t('orders.voided')), '${voided.length}');
    expect(line('till-payments', 'Tips'), fmt.fmtMoney(2500));
    expect(line('till-payments', 'of which cash'), fmt.fmtMoney(2500));
    expect(
      line('till-payments', 'Voided'),
      fmt.fmtMoney(sum(voided, 'total_amount')),
    );
    final payments = _texts(tester, _section('till-payments'));
    expect(payments, contains('Payment summary'));
    expect(payments, contains('Net payments'));
    expect(payments, matches(RegExp(r'Card \(\d+\)')));
    expect(h.server.callsTo(tillSummary), hasLength(1));
  });

  testWidgets('SELL-TIL-048 the sales figures failed: said, with Retry', (
    tester,
  ) async {
    final s = tillsServer();
    s.server.fail(
      'GET',
      tillSummary,
      MockResponse.error(500, 'Database error: gone'),
      times: null,
    );
    await _report(tester, TillIds.helioMorning, server: s.server, db: s.db);
    expect(_section('till-summary-error'), findsOneWidget);
    expect(_section('till-payments'), findsOneWidget);
  });

  testWidgets('a report hidden from this person says so, with no Retry', (
    tester,
  ) async {
    final s = tillsServer();
    s.server.fail(
      'GET',
      tillReport,
      MockResponse.error(403, 'hidden', code: 'TILL_FIGURES_HIDDEN'),
      times: null,
    );
    final h = await _report(
      tester,
      TillIds.helioMorning,
      server: s.server,
      db: s.db,
    );
    final state = find.byType(DashErrorState);
    expect(state, findsOneWidget);
    final shown = tester.widget<DashErrorState>(state);
    expect(shown.title, h.t('errors.codes.TILL_FIGURES_HIDDEN'));
    expect(shown.onRetry, isNull);
  });

  testWidgets('SELL-TIL-049 no payments: "No results found"', (tester) async {
    await _report(tester, TillIds.emptyTill, branchId: SeedIds.newCairo);
    expect(
      _texts(tester, _section('till-payments')),
      contains('No results found'),
    );
    // An empty till used no stock: the section is hidden.
    expect(_section('till-deductions'), findsNothing);
  });

  testWidgets('SELL-TIL-050 Payment check (stacked in the 448 panel): '
      'method, status, note, system total, declared', (tester) async {
    await _report(
      tester,
      TillIds.zamalekLastEvening,
      branchId: SeedIds.zamalek,
    );
    final table = _section('reconciliation-table');
    expect(_texts(tester, table), contains('Payment check'));
    final card = find.descendant(
      of: table,
      matching: find.byKey(const ValueKey('reconciliation-line-card')),
    );
    final text = _texts(tester, card);
    for (final w in [
      'Card',
      "Doesn't match",
      'One card slip is missing from the batch.',
      'System total',
      'Declared',
    ]) {
      expect(text, contains(w), reason: w);
    }
    final cash = find.descendant(
      of: table,
      matching: find.byKey(const ValueKey('reconciliation-line-cash')),
    );
    expect(_texts(tester, cash), contains('Checked'));
    // No word is broken across lines: the Method column is gone.
    expect(
      find.descendant(of: table, matching: find.byType(Table)),
      findsNothing,
    );
  });

  testWidgets('SELL-TIL-051/062 Cash reconciliation: the edited float (+), '
      'carryover, in/out, expected, counted, unsigned discrepancy', (
    tester,
  ) async {
    final h = await _report(
      tester,
      TillIds.zamalekLastEvening,
      branchId: SeedIds.zamalek,
    );
    final cash = _section('till-cash');
    final text = _texts(tester, cash);
    for (final w in [
      'Cash reconciliation',
      'Opening Cash',
      'Expected (carryover)',
      'Opening cash edited',
      'Found EGP 50 left in the drawer from the morning till.',
      'Cash in',
      'Cash out',
      'Expected cash',
      'Cash counted in drawer',
      'Discrepancy',
    ]) {
      expect(text, contains(w), reason: w);
    }
    expect(_texts(tester, _section('opening-edited')), contains('+EGP 50.00'));
    final till = h.db!['tills'].get(TillIds.zamalekLastEvening);
    final d = till['cash_discrepancy']! as int;
    final fmt = h.container.read(formatProvider);
    final disc = _texts(tester, _section('report-discrepancy'));
    expect(disc, contains(fmt.fmtMoney(d)));
    expect(disc, isNot(contains('+')));
  });

  testWidgets('SELL-TIL-052 Spot reports viewed: viewer, time, unlocked by, '
      'Printed', (tester) async {
    await _report(tester, TillIds.helioMorning);
    final views = _section('till-spot-views');
    final text = _texts(tester, views);
    expect(text, contains('Spot reports viewed'));
    expect(text, contains('Rana'));
    expect(text, contains('unlocked by'));
    expect(
      find.descendant(
        of: views,
        matching: find.byKey(const ValueKey('spot-view-printed')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('SELL-TIL-052 nobody viewed it; a failed read shows the server '
      'words', (tester) async {
    final s = tillsServer();
    s.server.fail(
      'GET',
      tillSpotViews,
      MockResponse.error(500, 'Database error: spot views offline'),
      times: null,
    );
    await _report(
      tester,
      TillIds.seeded('heliopolis', 2, 'evening'),
      server: s.server,
      db: s.db,
    );
    expect(_texts(tester, _section('spot-views-error')), 'spot views offline');
  });

  testWidgets('SELL-TIL-052 empty spot views', (tester) async {
    await _report(tester, TillIds.seeded('heliopolis', 2, 'evening'));
    expect(
      _texts(tester, _section('spot-views-empty')),
      'Nobody has viewed the spot report for this till.',
    );
  });

  testWidgets('SELL-TIL-053 Stock used: net quantities with units, most '
      'used first, and what voids put back', (tester) async {
    final id = TillIds.zamalekLastEvening;
    final h = await _report(tester, id, branchId: SeedIds.zamalek);
    final stock = _section('till-deductions');
    final text = _texts(tester, stock);
    expect(text, contains('Stock used'));
    expect(text, matches(RegExp(r'\d ml')));
    // The voided order's stock came back.
    expect(text, matches(RegExp(r'\d+(\.\d+)? \w+ put back by voids')));
    expect(
      h.server.callsTo(tillDeductions).single.path,
      '/reports/tills/$id/deductions',
    );
  });

  test('SELL-TIL-053 summarizeDeductions: net of restocks per item and '
      'unit, returned kept apart, most used then by name', () {
    DeductionLogRow row(
      String item,
      String name,
      String unit,
      double q,
      String source,
    ) => DeductionLogRow(
      id: '$item$q$source',
      orderId: 'o',
      inventoryItemId: item,
      itemName: name,
      unit: unit,
      quantityDeducted: q,
      source: source,
      createdAt: DateTime.utc(2026, 10, 8),
    );
    final totals = summarizeDeductions([
      row('beans', 'Espresso beans', 'g', 18, 'sale'),
      row('beans', 'Espresso beans', 'g', 18, 'sale'),
      row('beans', 'Espresso beans', 'g', -18, 'void_restock'),
      row('milk', 'Full-cream milk', 'ml', 200, 'sale'),
      row('cup', 'Paper cup', 'pcs', 1, 'sale'),
      row('lid', 'Lid', 'pcs', 1, 'sale'),
    ]);
    expect(
      [for (final d in totals) d.name],
      ['Full-cream milk', 'Espresso beans', 'Lid', 'Paper cup'],
    );
    final beans = totals[1];
    expect(beans.used, 18);
    expect(beans.returned, 18);
    expect(totals.first.returned, 0);
  });

  testWidgets(
    'SELL-TIL-053 without the stock right the report has no such section '
    'and asks nothing',
    (tester) async {
      // Hana (limited) may read tills but not stock.
      final h = await _report(
        tester,
        TillIds.maadiMorning,
        branchId: SeedIds.maadi,
        persona: Persona.limited,
      );
      expect(_section('deductions-error'), findsNothing);
      expect(_section('till-deductions'), findsNothing);
      expect(h.server.callsTo('/reports/tills/{tillId}/deductions'), isEmpty);
    },
  );

  testWidgets('SELL-TIL-054/062 Cash movements: note (or the direction), who '
      '· when, signed money', (tester) async {
    await _report(tester, TillIds.helioMorning);
    final moves = _section('till-movements');
    final text = _texts(tester, moves);
    expect(text, contains('Cash movements'));
    expect(text, contains('Change float from the safe'));
    expect(text, contains('+EGP 200.00'));
    expect(text, contains('−EGP 85.00'));
    expect(text, contains('Ali Hassan · '));
  });

  group('P2 what a pay-out was for', () {
    /// Ali's Heliopolis morning till's one movement of [kind] in [db].
    MockRow movement(MockDb db, String kind) =>
        db[TillTables.movements].rows.singleWhere(
          (m) => m['till_id'] == TillIds.helioMorning && m['kind'] == kind,
        );

    String row(WidgetTester tester, MockRow m) =>
        _texts(tester, _section('till-movement:${m['id']}'));

    testWidgets('a pay-out shows its type and the item it names; a pay-in '
        'reads as before', (tester) async {
      final s = tillsServer();
      final milk = movement(s.db, 'pay_out');
      final float = movement(s.db, 'pay_in');
      await _report(tester, TillIds.helioMorning, server: s.server, db: s.db);
      expect(
        row(tester, milk),
        contains('Stock purchase · Full cream milk · Ali Hassan · '),
      );
      final floatText = row(tester, float);
      expect(floatText, contains('Change float from the safe'));
      expect(floatText, contains('${float['moved_by_name']} · '));
      for (final w in [
        'Unspecified',
        'Expense',
        'Stock purchase',
        'Owner withdrawal',
        'Staff payment',
        'Bank deposit',
      ]) {
        expect(floatText, isNot(contains(w)), reason: w);
      }
    });

    testWidgets('an untyped pay-out (every one before the types) reads '
        '"Unspecified"', (tester) async {
      final s = tillsServer();
      final milk = movement(s.db, 'pay_out')
        ..['payout_type'] = null
        ..['payout_item_id'] = null
        ..['payout_item_name'] = null;
      await _report(tester, TillIds.helioMorning, server: s.server, db: s.db);
      final text = row(tester, milk);
      expect(text, contains('Unspecified · Ali Hassan · '));
      expect(text, isNot(contains('Full cream milk')));
    });

    testWidgets('an owner withdrawal names no item', (tester) async {
      final s = tillsServer();
      final milk = movement(s.db, 'pay_out')
        ..['payout_type'] = 'owner_withdrawal'
        ..['payout_item_id'] = null
        ..['payout_item_name'] = null;
      await _report(tester, TillIds.helioMorning, server: s.server, db: s.db);
      expect(row(tester, milk), contains('Owner withdrawal · Ali Hassan · '));
    });

    testWidgets('Arabic: an untyped pay-out in formal words', (tester) async {
      final s = tillsServer();
      final milk = movement(s.db, 'pay_out')
        ..['payout_type'] = null
        ..['payout_item_id'] = null
        ..['payout_item_name'] = null;
      await pumpTills(
        tester,
        query: 'report=${TillIds.helioMorning}',
        server: s.server,
        db: s.db,
        locale: 'ar',
      );
      expect(row(tester, milk), contains('غير محدد · '));
    });
  });

  testWidgets('SELL-TIL-062 a movement without a note is titled by its '
      'direction', (tester) async {
    final s = tillsServer();
    for (final m in s.db['till_cash_movements'].rows) {
      if (m['till_id'] == TillIds.helioMorning) m['note'] = '';
    }
    await _report(tester, TillIds.helioMorning, server: s.server, db: s.db);
    final text = _texts(tester, _section('till-movements'));
    expect(text, allOf(contains('Cash in'), contains('Cash out')));
  });

  testWidgets('SELL-TIL-062 section order: info, Sales, Payment summary, '
      'Payment check, Cash, Spot views, Stock used, Cash movements', (
    tester,
  ) async {
    await _report(
      tester,
      TillIds.zamalekLastEvening,
      branchId: SeedIds.zamalek,
    );
    final order = [
      'till-report-info',
      'till-summary',
      'till-payments',
      'reconciliation-table',
      'till-cash',
      'till-spot-views',
      'till-deductions',
      'till-movements',
    ];
    final ys = [for (final k in order) tester.getTopLeft(_section(k)).dy];
    final sorted = [...ys]..sort();
    expect(ys, sorted);
  });

  testWidgets('teller pick: "By person" after the payment summary: name, '
      'orders, total and tips per person in the server\'s order; nobody known '
      'reads "—"', (tester) async {
    final s = tillsServer();
    final id = TillIds.zamalekLastEvening;
    final paid = s.db['orders']
        .where(
          (o) =>
              o['till_id'] == id &&
              o['status'] != 'voided' &&
              o['status'] != 'refunded',
        )
        .toList();
    paid[0]
      ..['sold_by'] = SeedIds.user('mona')
      ..['sold_by_name'] = 'Mona Adel'
      ..['tip_amount'] = 1500;
    paid[1]['sold_by'] = SeedIds.user('gone');
    final h = await _report(
      tester,
      id,
      branchId: SeedIds.zamalek,
      server: s.server,
      db: s.db,
    );
    final fmt = h.container.read(formatProvider);
    final lines = h.container.read(tillReportProvider(id)).value!.byPerson!;
    expect(lines, hasLength(3));
    expect(
      find.descendant(
        of: _section('till-by-person'),
        matching: find.text('By person'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _section('till-by-person'),
        matching: find.text(
          'Who served each sale: the person picked at checkout, or whoever '
          'was signed in when nobody was picked.',
        ),
      ),
      findsOneWidget,
    );
    for (final header in ['TELLER', 'ORDERS', 'TOTAL', 'TIPS']) {
      expect(
        find.descendant(
          of: _section('till-by-person'),
          matching: find.text(header),
        ),
        findsOneWidget,
        reason: header,
      );
    }
    Finder cell(int i, String column) => _section('by-person-$i-$column');
    for (final (i, l) in lines.indexed) {
      expect(
        find.descendant(
          of: cell(i, 'name'),
          matching: find.text(l.name ?? '—'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cell(i, 'orders'),
          matching: find.text('${l.orderCount}'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cell(i, 'total'),
          matching: find.text(dashFigure(fmt.fmtMoney(l.total))),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cell(i, 'tips'),
          matching: find.text(dashFigure(fmt.fmtMoney(l.tips))),
        ),
        findsOneWidget,
      );
    }
    final ys = [
      for (var i = 0; i < lines.length; i++)
        tester.getTopLeft(cell(i, 'name')).dy,
    ];
    expect(ys, [...ys]..sort());
    expect(lines.map((l) => l.name), contains('Mona Adel'));
    expect(lines.map((l) => l.name), contains(isNull));
    final mona = lines.indexWhere((l) => l.name == 'Mona Adel');
    expect(lines[mona].tips, 1500);
    expect(
      find.descendant(
        of: cell(mona, 'tips'),
        matching: find.text(dashFigure(fmt.fmtMoney(1500))),
      ),
      findsOneWidget,
    );
    // Between the payment summary and the payment check.
    final at = tester.getTopLeft(_section('till-by-person')).dy;
    expect(at, greaterThan(tester.getTopLeft(_section('till-payments')).dy));
    expect(
      at,
      lessThan(tester.getTopLeft(_section('reconciliation-table')).dy),
    );
  });

  testWidgets('teller pick: nobody picked on the till: no "By person" section '
      'and no empty header', (tester) async {
    final h = await _report(
      tester,
      TillIds.zamalekLastEvening,
      branchId: SeedIds.zamalek,
    );
    final report = h.container
        .read(tillReportProvider(TillIds.zamalekLastEvening))
        .value!;
    expect(report.byPerson, isNull);
    expect(_section('till-by-person'), findsNothing);
    expect(
      find.descendant(of: _panel, matching: find.text('By person')),
      findsNothing,
    );
    expect(find.byType(TillByPerson), findsNothing);
  });

  testWidgets('teller pick: phone: "By person" stacks each person', (
    tester,
  ) async {
    final s = tillsServer();
    final id = TillIds.zamalekLastEvening;
    s.db['orders']
        .where((o) => o['till_id'] == id && o['status'] == 'completed')
        .first
      ..['sold_by'] = SeedIds.user('mona')
      ..['sold_by_name'] = 'Mona Adel';
    final h = await _report(
      tester,
      id,
      branchId: SeedIds.zamalek,
      server: s.server,
      db: s.db,
      size: DashSize.phone,
    );
    final lines = h.container.read(tillReportProvider(id)).value!.byPerson!;
    expect(lines, hasLength(2));
    expect(_section('by-person-0-name'), findsOneWidget);
    expect(
      find.descendant(
        of: _section('by-person-1-name'),
        matching: find.text(lines[1].name ?? '—'),
      ),
      findsOneWidget,
    );
    // Stacked: each person's figures sit under the name, not beside it.
    expect(
      tester.getTopLeft(_section('by-person-0-tips')).dy,
      greaterThan(tester.getTopLeft(_section('by-person-0-name')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [DashSize.desktop, DashSize.phone]) {
    testWidgets('teller pick: Arabic, ${size.name}: a Latin name starts on '
        'the start (right) side', (tester) async {
      final s = tillsServer();
      final id = TillIds.zamalekLastEvening;
      s.db['orders']
          .where((o) => o['till_id'] == id && o['status'] == 'completed')
          .first
        ..['sold_by'] = SeedIds.user('mona')
        ..['sold_by_name'] = 'Mona Adel';
      await pumpTills(
        tester,
        query: 'report=$id',
        branchId: SeedIds.zamalek,
        server: s.server,
        db: s.db,
        size: size,
        locale: 'ar',
      );
      expect(
        find.descendant(
          of: _section('till-by-person'),
          matching: find.text('حسب الشخص'),
        ),
        findsOneWidget,
      );
      for (var i = 0; i < 2; i++) {
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: _section('by-person-$i-name'),
            matching: find.byType(RichText),
          ),
        );
        final boxes = text.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: text.text.toPlainText().length,
          ),
        );
        final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
        expect(right, closeTo(text.size.width, 1), reason: 'line $i');
      }
    });
  }
}
