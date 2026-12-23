// Channels, Branches, Tellers and Waiters: a chart and a table over one read,
// and a file that is the period, not the top of it.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/frame/columns.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

const _channels = '/reports/branches/{branch_id}/channel-breakdown';
const _tellers = '/reports/branches/{branch_id}/tellers';
const _waiters = '/reports/branches/{branch_id}/waiters';
const _branches = '/reports/orgs/{org_id}/comparison';

void main() {
  testWidgets('a channel this build does not know shows its code', (
    tester,
  ) async {
    final s = reportsServer();
    s.server.on('GET', _channels, (_) {
      return MockResponse.ok([
        {
          'channel': 'kiosk',
          'orders': 3,
          'revenue': 45000,
          'avg_order_value': 15000,
        },
      ]);
    });
    await pumpReport(tester, '/reports/sales?tab=channels', on: s);
    expect(find.byKey(reportCellKey('kiosk', 'channel')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(reportCellKey('kiosk', 'average')),
        matching: find.textContaining('150.00'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a failed read says so in each card, with Retry; none reads as '
      'an empty period', (tester) async {
    final s = reportsServer();
    s.server.on('GET', _channels, (_) {
      return MockResponse.json(500, {'error': 'x'});
    });
    final h = await pumpReport(tester, '/reports/sales?tab=channels', on: s);
    expect(inReport(find.byType(DashErrorState)), findsNWidgets(2));
    expect(find.text(h.t('analytics.noData')), findsNothing);
  });

  testWidgets('Branches is the whole business, whatever branch is picked', (
    tester,
  ) async {
    final h = await pumpReport(
      tester,
      '/reports/sales?tab=branches',
      branchId: SeedIds.zamalek,
    );
    expect(h.server.callsTo(_branches), hasLength(1));
    expect(inReport(find.textContaining('All branches · ')), findsWidgets);
    expect(inReport(find.text('Maadi')), findsWidgets);
  });

  testWidgets('a teller\'s average is the sales over the orders beside it', (
    tester,
  ) async {
    final s = reportsServer();
    s.server.on('GET', _tellers, (_) {
      return MockResponse.ok([
        {
          'teller_id': 't1',
          'teller_name': 'Nour',
          'orders': 4,
          'revenue': 100000,
          // Before refunds: never shown.
          'avg_order_value': 99999,
          'voided': 1,
          'shifts': 2,
        },
      ]);
    });
    await pumpReport(tester, '/reports/people?tab=tellers', on: s);
    expect(
      find.descendant(
        of: find.byKey(reportCellKey('t1', 'average')),
        matching: find.textContaining('250.00'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the file asks again for the most the endpoint gives, counted '
      'against the export budget', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=tellers');
    expect(h.server.callsTo(_tellers).single.query['limit'], ['50']);
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    final last = h.server.callsTo(_tellers).last;
    expect(last.query['limit'], ['1000']);
    expect(last.headers['X-Madar-Export'], '1');
    expect(h.exports.built.single.sheets.single.name, 'Tellers');
  });

  testWidgets('Waiters says how many orders came through them, on the page and '
      'in the file', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=waiters');
    expect(find.textContaining('orders came through waiters'), findsOneWidget);
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    expect(h.server.callsTo(_waiters).last.query['limit'], ['1000']);
    expect(
      h.exports.built.single.sheets.single.subtitle,
      contains('orders came through waiters'),
    );
  });
}
