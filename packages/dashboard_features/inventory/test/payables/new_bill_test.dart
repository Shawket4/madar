// One New bill: it starts from the supplier's orders, costs go beside them,
// and "one payment" is a choice of its own (`single_payment`).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/dashboard_inventory.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/payables/new_bill_dialog.dart';
import 'package:dashboard_inventory/src/payables/term_select.dart';
import 'package:dashboard_inventory/src/routes.dart' show oldPayablesTab;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payables_mock.dart';

PurchaseOrder _po(String id, {String status = 'received', int day = 1}) =>
    PurchaseOrder.fromJson({
      'id': id,
      'org_id': 'o',
      'branch_id': 'b',
      'supplier_id': 's1',
      'status': status,
      'created_by': 'u',
      'created_at': '2026-10-0${day}T10:00:00Z',
      'updated_at': '2026-10-0${day}T10:00:00Z',
    });

void main() {
  test('one payment is sent as itself; the terms that apply by themselves '
      'clear a term; leaving "one payment" undoes it', () {
    final single = termBody(termSingle);
    expect((single.termId, single.single), (null, true));
    expect(single.nulls, isEmpty);
    expect(termBody(termAuto).nulls, {'payment_term_id'});
    expect(termBody(termAuto, termSingle).single, isFalse);
    expect(termBody('net-30').termId, 'net-30');
  });

  test('orders to bill: placed or received ones of this supplier, the '
      'unbilled first, then the newest', () {
    final orders = [
      _po('a', day: 1),
      _po('b', status: 'draft', day: 2),
      _po('c', status: 'ordered', day: 3),
      _po('d', status: 'cancelled', day: 4),
    ];
    expect(
      [for (final o in ordersToBill(orders, const [], 's1')) o.po.id],
      ['c', 'a'],
    );
    expect(ordersToBill(orders, const [], 's2'), isEmpty);
    expect(ordersToBill(orders, const [], null), isEmpty);
  });

  test('the old tabs\' addresses open where they moved to', () {
    String? to(String query) =>
        oldPayablesTab(Uri.parse('/inventory/payables?$query'));
    expect(
      to('tab=debitNotes&supplier=s1'),
      '/inventory/payables?tab=bills&supplier=s1&view=debitNotes',
    );
    expect(
      to('tab=schedule'),
      '/inventory/payables?tab=payments&view=schedule',
    );
    expect(to('tab=aging'), '/inventory/payables?tab=balances&view=aging');
    expect(
      to('tab=statement&supplier=s1&branchId=b1'),
      '/inventory/suppliers/s1?tab=statement&branchId=b1',
    );
    expect(to('tab=statement'), '/inventory/payables?tab=balances');
    expect(to('tab=terms'), '/settings/stock?tab=terms');
    expect(to('tab=bills'), isNull);
    expect(to(''), isNull);
  });

  testWidgets('New bill from an order: its supplier and it are ticked', (
    tester,
  ) async {
    final h = await DashHarness.pump(
      tester,
      areas: [payablesArea],
      path: '/inventory/payables?forOrder=${InvIds.purchaseOrder('po-1039')}',
    );
    expect(find.byType(NewBillDialog), findsOneWidget);
    expect(find.textContaining('PO-1039'), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(NewBillDialog),
        matching: find.byType(DashDialog),
      ),
      findsOneWidget,
    );
    expect(h.location.path, '/inventory/payables');
    expect(find.byType(ErrorWidget), findsNothing);
  });

  testWidgets('without the payables module the page is not there', (
    tester,
  ) async {
    await DashHarness.pump(
      tester,
      areas: const [inventoryArea],
      path: '/inventory/payables',
      persona: Persona.dawamOnly,
    );
    expect(find.text('Bills & payments'), findsNothing);
  });
}
