// The Pay-outs mock handlers against figures worked out by hand: the Tills
// report's rules (tills opened in the range, a correction netting into what
// it corrects), so the page's total equals the Tills report's Pay-outs
// column; the previous period; weeks from Saturday; the rows' order, flags
// and refusals; the gate.
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show allBranchesId;
import 'package:dashboard_reports/src/mock/tills_report_mock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

// The default period at the seed's now (30 days to 8 Oct, Cairo).
final _from = DateTime.utc(2026, 9, 8, 21);
final _to = DateTime.utc(2026, 10, 8, 20, 59, 59);

Future<Object?> _get(
  MockServer s,
  String path, {
  String branch = '',
  String? granularity,
  bool range = true,
}) async {
  final r = await s.send(
    ApiRequest(
      method: 'GET',
      path: '/reports/branches/${branch.isEmpty ? allBranchesId : branch}$path',
      query: {
        if (range) 'from': [_from.toIso8601String()],
        if (range) 'to': [_to.toIso8601String()],
        'granularity': ?(granularity == null ? null : [granularity]),
      },
    ),
  );
  return jsonDecode(utf8.decode(r.bodyBytes));
}

Future<PayoutsReport> _report(
  MockServer s, {
  String branch = '',
  String granularity = 'day',
}) async => PayoutsReport.fromJson(
  (await _get(s, '/payouts', branch: branch, granularity: granularity) as Map)
      .cast<String, Object?>(),
);

Future<List<PayoutRow>> _rows(MockServer s, {String branch = ''}) async => [
  for (final r in await _get(s, '/payouts/rows', branch: branch) as List)
    PayoutRow.fromJson((r as Map).cast<String, Object?>()),
];

Future<ApiException> _refused(Future<Object?> f) async {
  try {
    await f;
    fail('expected a refusal');
  } on ApiException catch (e) {
    return e;
  }
}

int? _amount(List<PayoutTypeTotal> totals, String? type) =>
    totals.where((t) => t.payoutType == type).firstOrNull?.amount;

void main() {
  test('totals per type, net of corrections, corrected ones not counted; '
      'Unspecified its own; the previous period of equal length', () async {
    final s = payoutsServer();
    seedPayouts(s.db);
    final r = await _report(s.server);
    expect(_amount(r.totals, 'expense'), 10000);
    expect(r.totals.firstWhere((t) => t.payoutType == 'expense').count, 1);
    expect(_amount(r.totals, 'stock_purchase'), 7500);
    expect(_amount(r.totals, null), 3000);
    expect(_amount(r.totals, 'owner_withdrawal'), 20000);
    // Largest first.
    expect(r.totals.first.payoutType, 'owner_withdrawal');
    expect(_amount(r.previousTotals, 'expense'), 5000);
    expect(_amount(r.previousTotals, null), 6000);
    expect(r.previousTo, _from);
    expect(r.previousFrom, _from.subtract(_to.difference(_from)));
  });

  test('the total equals the Tills report\'s Pay-outs column over the same '
      'range, and the cash flow is its sessions\'', () async {
    final s = payoutsServer();
    registerTillsReportMocks(s.server, s.db);
    seedPayouts(s.db);
    final r = await _report(s.server);
    final sessions = await s.server.send(
      ApiRequest(
        method: 'GET',
        path: '/reports/branches/$allBranchesId/tills',
        query: {
          'from': [_from.toIso8601String()],
          'to': [_to.toIso8601String()],
        },
      ),
    );
    final rows = [
      for (final x in jsonDecode(utf8.decode(sessions.bodyBytes)) as List)
        TillSessionRow.fromJson((x as Map).cast<String, Object?>()),
    ];
    final payOuts = rows.fold<int>(0, (n, x) => n + x.payOuts);
    expect(payOuts, 40500);
    expect(r.totals.fold<int>(0, (n, t) => n + t.amount), payOuts);
    expect(r.cashFlow.payOuts, payOuts);
    expect(r.cashFlow.tills, rows.length);
    expect(
      r.cashFlow.netCashPayment,
      rows.fold<int>(0, (n, x) => n + x.netCashPayment),
    );
    expect(r.cashFlow.payIns, 4000);
    expect(r.cashFlow.safeDrops, 30000);
    expect(
      r.cashFlow.leftInDrawers,
      r.cashFlow.netCashPayment +
          r.cashFlow.payIns -
          r.cashFlow.payOuts -
          r.cashFlow.safeDrops +
          r.cashFlow.cashAdjustments,
    );
  });

  test('by branch, by who recorded it, stock purchases by item', () async {
    final s = payoutsServer();
    seedPayouts(s.db);
    final r = await _report(s.server);
    final maadi = r.byBranch.where((b) => b.branchId == SeedIds.maadi);
    expect(maadi.single.payoutType, 'owner_withdrawal');
    expect(maadi.single.amount, 20000);
    final karim = r.byTeller.where((b) => b.tellerName == 'Karim Adel');
    expect(
      {for (final b in karim) b.payoutType: b.amount},
      {'stock_purchase': 5000, null: 3000},
    );
    expect(
      [for (final i in r.stockItems) (i.itemName, i.amount)],
      [('Full cream milk', 5000), (null, 2500)],
    );
  });

  test('the trend by day, then by week from Saturday', () async {
    final s = payoutsServer();
    seedPayouts(s.db);
    final days = await _report(s.server);
    expect(days.granularity, 'day');
    expect(days.trend.fold<int>(0, (n, p) => n + p.amount), 40500);
    final weeks = await _report(s.server, granularity: 'week');
    for (final p in weeks.trend) {
      expect(DateTime.parse(p.periodStart).weekday, DateTime.saturday);
    }
    expect(weeks.trend.fold<int>(0, (n, p) => n + p.amount), 40500);
    final e = await _refused(_report(s.server, granularity: 'hour'));
    expect(e.status, 400);
  });

  test('rows: every pay-out newest first, the corrected one flagged, the '
      'item named, Unspecified as null', () async {
    final s = payoutsServer();
    seedPayouts(s.db);
    final rows = await _rows(s.server);
    expect(rows, hasLength(6));
    for (var i = 1; i < rows.length; i++) {
      expect(rows[i].createdAt.isAfter(rows[i - 1].createdAt), isFalse);
    }
    final byId = {for (final r in rows) r.id: r};
    expect(byId['po-wrong']!.corrected, isTrue);
    expect(byId['po-wrong']!.amount, 2000);
    expect(byId['po-clean']!.corrected, isFalse);
    expect(byId['po-milk']!.payoutItemName, 'Full cream milk');
    expect(byId['po-milk']!.tellerName, 'Karim Adel');
    expect(byId['po-old']!.payoutType, isNull);
    expect(byId['po-owner']!.branchId, SeedIds.maadi);
    // Corrections, pay-ins and drops are not pay-outs.
    expect(byId.keys, isNot(contains('po-wrong-fix')));
    expect(byId.keys, isNot(contains('pi-change')));
  });

  test('a named branch narrows; to before from is refused; plain till.read '
      'is the caller\'s own tills only', () async {
    final s = payoutsServer();
    seedPayouts(s.db);
    final zamalek = await _rows(s.server, branch: SeedIds.zamalek);
    expect({for (final r in zamalek) r.branchId}, {SeedIds.zamalek});
    final bad = await _refused(
      s.server.send(
        ApiRequest(
          method: 'GET',
          path: '/reports/branches/$allBranchesId/payouts/rows',
          query: {
            'from': [_to.toIso8601String()],
            'to': [_from.toIso8601String()],
          },
        ),
      ),
    );
    expect(bad.status, 400);
    final limited = payoutsServer(persona: Persona.limited);
    seedPayouts(limited.db);
    final own = {
      for (final t in limited.db['tills'].rows)
        if (t['teller_id'] == SeedIds.limited) t['id'],
    };
    final mine = await _rows(limited.server);
    // Maadi's only seeded pay-out, on whoever's till that was.
    expect(
      {for (final r in mine) r.id},
      own.contains(seedTill(3, branch: 'maadi', shift: 'evening'))
          ? {'po-owner'}
          : <String>{},
    );
  });
}
