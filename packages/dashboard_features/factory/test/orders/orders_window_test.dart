// The orders list is a window from the newest: a status is asked of the server,
// paging past the window widens it, and the file is every order.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_factory/src/orders/orders_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _route = '/production/branches/{branch_id}/orders';

/// [n] orders, newest first; the oldest (PR-1) is still in progress, the rest
/// are done. Answered as the server does: `status`, `limit` (100 when none is
/// sent, 500 at most), `offset`.
({MockServer server, MockDb db}) _factoryWith(int n) {
  final s = factoryServer();
  const at = {'by': 'mock', 'by_name': 'Mona', 'at': '2026-09-01T08:00:00Z'};
  final all = [
    for (var i = n; i >= 1; i--)
      {
        'id': mockUuid('window:order:$i'),
        'org_id': mockUuid('window:org'),
        'branch_id': mockUuid('window:factory'),
        'branch_name': 'Factory',
        'number': i,
        'reference': 'PR-$i',
        'status': i == 1 ? 'in_progress' : 'done',
        'output_item_id': mockUuid('window:item'),
        'output_name': 'Croissant',
        'unit': 'pcs',
        'bom_id': mockUuid('window:bom'),
        'bom_version': 1,
        'bom_output_qty': 10.0,
        'extra_cost_per_batch': 0,
        'planned_qty': 10.0,
        'good_qty': i == 1 ? null : 10.0,
        'scrap_qty': i == 1 ? null : 0.0,
        'due_date': '2026-09-01',
        'cost_missing': false,
        'inputs': <Object>[],
        'created': at,
        'started': at,
        'completed': i == 1 ? null : at,
      },
  ];
  s.server.on('GET', _route, (r) {
    final status = r.q('status');
    final from = r.qInt('offset') ?? 0;
    final limit = (r.qInt('limit') ?? 100).clamp(1, 500);
    return MockResponse.ok([
      ...all
          .where((o) => status == null || o['status'] == status)
          .skip(from)
          .take(limit),
    ]);
  });
  return s;
}

Future<List<Object?>> _file(WidgetTester tester, int n) async {
  final s = _factoryWith(n);
  final h = await pumpFactory(tester, server: s.server, db: s.db);
  await h.exportVia('Excel', find.byKey(const ValueKey('orders-export')));
  await h.settle();
  await h.flushTimers();
  return [
    for (final row in h.exports.built.single.sheets.single.rows) row.first,
  ];
}

void main() {
  testWidgets('200 orders, the file has every one', (tester) async {
    expect(await _file(tester, 200), hasLength(200));
  });

  testWidgets('201 orders: the file has every one', (tester) async {
    final refs = await _file(tester, 201);
    expect(refs, hasLength(201));
    expect(refs, contains('PR-1'));
  });

  testWidgets('the oldest of 200 is under In progress', (tester) async {
    final s = _factoryWith(200);
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    await h.tapText('In progress');
    expect(find.text('PR-1'), findsOneWidget);
  });

  testWidgets('an order still in progress behind 200 newer ones is under In '
      'progress', (tester) async {
    final s = _factoryWith(201);
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    await h.tapText('In progress');
    expect(find.text('PR-1'), findsOneWidget);
  });

  testWidgets('paging past the window reads further', (tester) async {
    final s = _factoryWith(201);
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    OrdersTable table() => tester.widget(find.byType(OrdersTable));
    expect(table().rows, hasLength(200));
    table().more!.onMore();
    await h.settle();
    // The oldest order is open: it has the first group to itself.
    expect(find.text('PR-1'), findsOneWidget);
  });
}
