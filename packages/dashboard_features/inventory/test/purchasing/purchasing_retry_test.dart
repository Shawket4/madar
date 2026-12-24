// A delivery or a return whose answer is lost, sent again from the window that
// is still open, is that same one, though the order was read again meanwhile
// (`attempt_keys.dart`, the server's `idempotency.rs`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/dashboard_inventory.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/purchasing/return_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

import '../dialog_buttons.dart';
import 'support.dart';

const _returns = '/purchasing/branches/{branch_id}/returns';
final String _lidsPo = PurIds.po('po-1039');

/// 1,000 lids came with this order's one delivery.
final String _lids = mockUuid('goods-receipt:r-1039-a:line:1');

/// Presses Return for [typed] lids, loses the answer, and presses Return again.
/// How many lids each return the server booked took back.
Future<List<double>> _returnTwice(WidgetTester tester, String typed) async {
  final s = purchasingServer();
  final receipts = s.db[InvTables.receipts];
  final booked = <double>[];
  final answers = <String, MockResponse>{};
  s.server.on(
    'POST',
    _returns,
    (r) => answers[r.json['client_ref']! as String] ??= () {
      final line = (r.json['lines']! as List).single as Map<String, Object?>;
      final qty = (line['quantity']! as num).toDouble();
      booked.add(qty);
      for (final d in [...receipts.rows]) {
        final lines = ((d['lines'] as List?) ?? const []).cast<MockRow>();
        if (!lines.any((l) => l['id'] == line['receipt_line_id'])) continue;
        receipts.update(d['id']! as String, {
          'lines': [
            for (final l in lines)
              {
                ...l,
                if (l['id'] == line['receipt_line_id'])
                  'returned_qty':
                      ((l['returned_qty'] as num?) ?? 0).toDouble() + qty,
              },
          ],
        });
      }
      return MockResponse.created({
        ...receipts.rows.first,
        'id': mockUuid('return-${booked.length}'),
        'is_return': true,
        'lines': const <Object?>[],
      });
    }(),
  );
  s.server.loseAnswer('POST', _returns);
  // Returns are offered on an order's page where the shop has the supplier
  // bills module.
  final h = await DashHarness.pump(
    tester,
    areas: const [inventoryArea],
    path: '$purchasingPath/$_lidsPo',
    persona: Persona.owner,
    server: s.server,
    db: s.db,
    overrides: [
      orgModulesProvider.overrideWithValue(
        const OrgModulesState(modules: OrgModule.all, known: true),
      ),
    ],
  );
  await pageAct(h, h.t('inventory.purchasing.newReturn'));
  expect(find.byType(ReturnDialog), findsOneWidget);
  await h.enterText(byKey('return-qty-$_lids'), typed);
  await h.tap(dialogSave);
  await h.expectToast("Couldn't confirm the save — checking…");
  expect(booked, hasLength(1), reason: 'the first press has landed');
  expect(find.byType(ReturnDialog), findsOneWidget);
  await h.tap(dialogSave);
  await h.flushTimers();
  return booked;
}

/// Zamalek, ordered: 5 beans and 1 other.
final String _po = PurIds.po('po-1042');
final String _beans = PurIds.line('po-1042', 0);
final String _other = PurIds.line('po-1042', 1);

double _received(MockDb db, String line) =>
    (db[InvTables.poLines].find(line)!['quantity_received']! as num).toDouble();

({MockServer server, MockDb db}) _backend() {
  final s = purchasingServer();
  final lines = s.db[InvTables.poLines];
  final seen = <String>{};
  s.server.on('POST', PurT.receive, (r) {
    if (seen.add(r.json['client_ref']! as String)) {
      for (final l in (r.json['lines']! as List).cast<Map<String, Object?>>()) {
        final id = l['line_id']! as String;
        lines.update(id, {
          'quantity_received':
              _received(s.db, id) + (l['quantity_received']! as num),
        });
      }
      final left = [_beans, _other].any(
        (id) =>
            _received(s.db, id) <
            (lines.find(id)!['quantity_ordered']! as num).toDouble(),
      );
      s.db[InvTables.purchaseOrders].update(_po, {
        'status': left ? 'partially_received' : 'received',
      });
    }
    return MockResponse.ok(s.db[InvTables.purchaseOrders].find(_po));
  });
  return s;
}

Future<DashHarness> _openReceive(
  WidgetTester tester,
  ({MockServer server, MockDb db}) s,
) async {
  final h = await pumpPurchasing(tester, server: s.server, db: s.db);
  await orderMenu(h, _po, 'View order');
  await h.tap(byKey('po-page-receive'));
  expect(receiveDialog, findsOneWidget);
  return h;
}

void main() {
  testWidgets('the first try never reached the server; Receive again '
      'is the one delivery', (tester) async {
    final s = _backend();
    final h = await _openReceive(tester, s);
    await h.enterText(byKey('receive-qty-$_beans'), '3');
    await h.enterText(byKey('receive-qty-$_other'), '0');
    s.server.offline = true;
    await h.tap(dialogSave);
    await h.expectToast("Couldn't confirm the save — checking…");
    s.server.offline = false;
    await h.tap(dialogSave);
    await h.expectToast('Received into stock');
    expect((_received(s.db, _beans), _received(s.db, _other)), (3, 0));
  });

  testWidgets('3 of the 5 came and the answer is lost: Receive again is the '
      'same delivery', (tester) async {
    final s = _backend();
    s.server.loseAnswer('POST', PurT.receive);
    final h = await _openReceive(tester, s);
    await h.enterText(byKey('receive-qty-$_beans'), '3');
    await h.enterText(byKey('receive-qty-$_other'), '0');
    await h.tap(dialogSave);
    await h.expectToast("Couldn't confirm the save — checking…");
    expect((_received(s.db, _beans), _received(s.db, _other)), (3, 0));
    expect(receiveDialog, findsOneWidget);
    await h.tap(dialogSave);
    await h.flushTimers();
    // What came is what is in stock: 3, and none of the other line.
    expect((_received(s.db, _beans), _received(s.db, _other)), (3, 0));
  });

  testWidgets('300 of the 1,000 lids, returned again after a lost '
      'answer, is one return', (tester) async {
    expect(await _returnTwice(tester, '300'), [300]);
  });

  testWidgets('600 of the 1,000 lids, returned again after a lost answer, is '
      'one return', (tester) async {
    expect(await _returnTwice(tester, '600'), [600]);
  });
}
