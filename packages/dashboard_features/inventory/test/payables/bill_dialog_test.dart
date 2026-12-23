// Editing a draft bill made from orders keeps each line on the order line and
// the delivery it bills: without them the server drops the link, the price
// check stops and the order can be billed twice.
import 'package:dashboard_api/dashboard_api.dart' show SupplierDocFull;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/payables/bill_dialog.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../purchasing/support.dart';
import '../dialog_buttons.dart';

const _doc = '/purchasing/docs/{id}';

Map<String, Object?> _bill({bool fromOrder = true}) => {
  'id': mockUuid('bill-1'),
  'org_id': SeedIds.sabahOrg,
  'kind': 'bill',
  'status': 'draft',
  'ref': 'BL-1',
  'supplier_id': PurIds.supplier('delta-dairy'),
  'supplier_name': 'Delta Dairy',
  'supplier_number': 'INV-1',
  'doc_date': '2026-12-20',
  'due_date': '2026-12-20',
  'created_at': '2026-12-20T10:00:00Z',
  'subtotal': 40000,
  'vat': 0,
  'total': 40000,
  'allocated': 0,
  'residual': 40000,
  'match_warning_count': 0,
  'on_hold': false,
  'number': 1,
  'created_by': SeedIds.sabahOrg,
  'delivered_to': <Object?>[],
  'purchase_orders': <Object?>[],
  'installments': <Object?>[],
  'allocations': <Object?>[],
  'lines': [
    {
      'id': mockUuid('bill-line-1'),
      'position': 1,
      'org_ingredient_id': PurIds.ingredient('full-cream'),
      'item_name': 'Full Cream Milk',
      'quantity': 10.0,
      'purchase_unit': 'L',
      'unit_price_exact': 4000.0,
      'line_subtotal': 40000,
      'vat': 0,
      'vat_rate_bp': 0,
      'line_total': 40000,
      if (fromOrder) ...{
        'purchase_order_id': PurIds.po('po-1042'),
        'purchase_order_line_id': 'pol-1',
        'goods_receipt_line_id': 'grl-1',
      },
    },
  ],
};

Future<DashHarness> _open(WidgetTester tester, {bool fromOrder = true}) async {
  final s = purchasingServer();
  final bill = _bill(fromOrder: fromOrder);
  s.server.on('PATCH', _doc, (req) => MockResponse.ok(bill));
  final h = await pumpPurchasing(tester, server: s.server, db: s.db);
  showDocDialog(
    tester.element(page),
    orgId: SeedIds.sabahOrg,
    doc: SupplierDocFull.fromJson(bill),
  ).ignore();
  await h.settle();
  return h;
}

Future<Map<Object?, Object?>> _save(DashHarness h) async {
  await h.tap(dialogSave);
  final sent = h.server.callsTo(_doc, method: 'PATCH').single.body! as Map;
  await h.flushTimers();
  return (sent['lines'] as List).single as Map;
}

void main() {
  testWidgets('each line stays on the order and delivery it bills, in the '
      'unit it was billed in', (tester) async {
    final h = await _open(tester);
    await h.enterText(byKey('doc-number'), 'INV-2');
    final line = await _save(h);
    expect(line['purchase_order_line_id'], 'pol-1');
    expect(line['goods_receipt_line_id'], 'grl-1');
    expect(line['purchase_unit'], 'L');
  });

  testWidgets('a changed quantity is still that order\'s line (that is what '
      'the check compares)', (tester) async {
    final h = await _open(tester);
    await h.enterText(byKey('doc-line-0-qty'), '12');
    final line = await _save(h);
    expect(line['quantity'], 12);
    expect(line['purchase_order_line_id'], 'pol-1');
  });

  testWidgets('an order\'s line keeps its item: it says so, with no picker', (
    tester,
  ) async {
    await _open(tester);
    expect(byKey('doc-line-0-item'), findsNothing);
    expect(textHas('Full Cream Milk · '), findsOneWidget);
  });

  testWidgets('an item picked on a line of its own is sent alone', (
    tester,
  ) async {
    final h = await _open(tester, fromOrder: false);
    await h.tap(byKey('doc-line-0-item'));
    await h.enterText(find.byType(DashOptionList<String>), 'Skimmed');
    await h.tap(
      find
          .descendant(
            of: find.byType(DashOptionList<String>),
            matching: find.textContaining('Skimmed'),
          )
          .hitTestable()
          .last,
    );
    final line = await _save(h);
    expect(line['org_ingredient_id'], PurIds.ingredient('skimmed'));
    expect(line['purchase_order_line_id'], isNull);
    expect(line['goods_receipt_line_id'], isNull);
    expect(line['purchase_unit'], 'ml', reason: 'the new item\'s unit');
  });

  testWidgets('a line typed by hand names no order', (tester) async {
    final h = await _open(tester, fromOrder: false);
    expect((await _save(h))['purchase_order_line_id'], isNull);
  });
}
