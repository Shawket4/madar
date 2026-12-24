// Release D2 on Purchasing (payables on): approval, send back, the price
// list's price against a typed total, editing an order, a delivery note on
// receipt. With payables off the page is today's.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';
import '../dialog_buttons.dart';

final String _po1042 = PurIds.po('po-1042'); // Zamalek, ordered
final String _po1040 = PurIds.po('po-1040'); // New Cairo, draft

Finder get _options => find.byType(DashOptionList<String>);

Future<void> _choose(
  DashHarness h,
  String key,
  String label, {
  String? search,
}) async {
  await h.tap(byKey(key));
  if (search != null) await h.enterText(_options, search);
  await h.tap(
    find
        .descendant(of: _options, matching: find.text(label))
        .hitTestable()
        .last,
  );
}

/// The org has payables.
({MockServer server, MockDb db}) _payablesServer() {
  final s = purchasingServer();
  final mods = [
    for (final m in (s.db['orgs'].get(SeedIds.sabahOrg)['modules'] as List))
      m as String,
  ];
  s.db['orgs'].update(SeedIds.sabahOrg, {
    'modules': [...mods, 'payables'],
  });
  return s;
}

void main() {
  group('payables off is today\'s page', () {
    testWidgets('no Price lists / Returns tabs, no Total column, no To '
        'approve filter', (tester) async {
      final h = await pumpPurchasing(tester);
      expect(
        find.descendant(of: tabStrip, matching: find.text('Price lists')),
        findsNothing,
      );
      expect(
        find.descendant(of: tabStrip, matching: find.text('Returns')),
        findsNothing,
      );
      expect(inOrders(find.text('TOTAL')), findsNothing);
      await h.tap(inPage(byKey('po-status-filter')));
      expect(find.text('To approve'), findsNothing);
    });
  });

  group('approval', () {
    testWidgets('Returns and the Total column appear; an order waiting is '
        'in "Waiting for you"; Approve places it', (tester) async {
      final s = _payablesServer();
      s.db[InvTables.purchaseOrders].update(_po1040, {'status': 'to_approve'});
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      // Returns is the orders' second list, Price lists the suppliers'.
      expect(inPage(find.text('Returns')), findsOneWidget);
      expect(inOrders(find.text('TOTAL')), findsOneWidget);
      expect(byKey('po-waiting'), findsOneWidget);
      expect(find.text('Waiting for you'), findsOneWidget);

      await h.tap(byKey('po-waiting-approve-$_po1040'));
      final post = h.server
          .callsTo('/purchasing/orders/{id}/approve', method: 'POST')
          .single;
      expect(post.path, '/purchasing/orders/$_po1040/approve');
      expect(s.db[InvTables.purchaseOrders].get(_po1040)['status'], 'ordered');
      await h.flushTimers();
    });

    testWidgets('Send back needs a note and returns the order to draft', (
      tester,
    ) async {
      final s = _payablesServer();
      s.db[InvTables.purchaseOrders].update(_po1040, {'status': 'to_approve'});
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(byKey('po-waiting-reject-$_po1040'));
      expect(tester.widget<DashButton>(dialogSave).onPressed, isNull);
      await h.enterText(
        find.descendant(
          of: byKey('reason-note'),
          matching: find.byType(EditableText),
        ),
        'Cheaper flour, please',
      );
      expect(tester.widget<DashButton>(dialogSave).onPressed, isNotNull);
      await h.tap(dialogSave);
      final post = h.server
          .callsTo('/purchasing/orders/{id}/reject', method: 'POST')
          .single;
      expect(post.body, {'note': 'Cheaper flour, please'});
      expect(s.db[InvTables.purchaseOrders].get(_po1040)['status'], 'draft');
      await h.flushTimers();
    });
  });

  group('price lists in New purchase order', () {
    testWidgets('a list price fills the total (auto); typing a total makes '
        'it typed and it is never overwritten', (tester) async {
      final s = _payablesServer();
      s.db['price_quotes'].insert({
        'org_ingredient_id': PurIds.ingredient('full-cream'),
        'price_exact': 5000.0,
        'price_line_id': mockUuid('price-line-1'),
        'min_qty': 0.0,
        'supplier_name': 'Delta Dairy',
      });
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        server: s.server,
        db: s.db,
      );
      await h.tap(byKey('purchasing-new-order'));
      await _choose(
        h,
        'po-line-ingredient-0',
        'Full Cream Milk',
        search: 'Full Cream Milk',
      );
      await _choose(h, 'po-line-unit-0', 'L');
      await h.enterText(byKey('po-line-qty-0'), '10');
      expect(inputText(tester, 'po-line-total-0'), '500.00');
      expect(find.textContaining('Price list'), findsWidgets);

      await h.enterText(byKey('po-line-total-0'), '480');
      expect(byKey('po-line-price-hint-0'), findsNothing);
      await h.enterText(byKey('po-line-qty-0'), '12');
      expect(inputText(tester, 'po-line-total-0'), '480');

      await h.tap(dialogSave);
      final post = h.server.callsTo(PurT.orders, method: 'POST').single;
      final line = (post.body! as Map)['lines'].single as Map;
      expect(line['price_source'], 'typed');
      expect(line['line_cost'], 48000);
      await h.flushTimers();
    });

    // The list's price is per the LIST's unit; the line may be counted in
    // another one (the web's `quoteLineTotal`).
    Future<DashHarness> quoted(
      WidgetTester tester, {
      required Map<String, Object?> quote,
      required String unit,
      required String qty,
    }) async {
      final s = _payablesServer();
      s.db['price_quotes'].insert({
        'org_ingredient_id': PurIds.ingredient('full-cream'),
        'price_line_id': mockUuid('price-line-1'),
        'min_qty': 0.0,
        'supplier_name': 'Delta Dairy',
        ...quote,
      });
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        server: s.server,
        db: s.db,
      );
      await h.tap(byKey('purchasing-new-order'));
      await _choose(
        h,
        'po-line-ingredient-0',
        'Full Cream Milk',
        search: 'Full Cream Milk',
      );
      await _choose(h, 'po-line-unit-0', unit);
      await h.enterText(byKey('po-line-qty-0'), qty);
      return h;
    }

    testWidgets('a price per crate is charged per crate, whatever unit the '
        'line is counted in; "from" is in the list\'s unit', (tester) async {
      // 500.00 a crate of 10,000 ml: 20 litres is two crates.
      final h = await quoted(
        tester,
        quote: {
          'purchase_unit': 'crate',
          'units_per_purchase_unit': 10000.0,
          'price_exact': 50000.0,
          'price_per_stock_unit': 5.0,
          'min_qty': 2.0,
        },
        unit: 'L',
        qty: '20',
      );
      expect(inputText(tester, 'po-line-total-0'), '1000.00');
      expect(find.textContaining('2 crate or more'), findsOneWidget);
      await h.flushTimers();
    });

    testWidgets('a price per ml on a line counted in the item\'s pack goes '
        'through the pack size', (tester) async {
      final h = await quoted(
        tester,
        quote: {
          'purchase_unit': 'ml',
          'units_per_purchase_unit': 1.0,
          'price_exact': 5.0,
          'price_per_stock_unit': 5.0,
        },
        unit: 'carton',
        qty: '2',
      );
      expect(inputText(tester, 'po-line-total-0'), '100.00');
      await h.flushTimers();
    });

    testWidgets('a price that does not convert fills nothing: the line keeps '
        'its own estimate', (tester) async {
      final h = await quoted(
        tester,
        quote: {'purchase_unit': 'crate', 'price_exact': 50000.0},
        unit: 'L',
        qty: '20',
      );
      expect(inputText(tester, 'po-line-total-0'), isNot('10000.00'));
      expect(byKey('po-line-price-hint-0'), findsNothing);
      await h.flushTimers();
    });
  });

  group('editing an order', () {
    testWidgets('Edit order on a draft opens the dialog on it; Save changes '
        'sends a PATCH', (tester) async {
      final s = _payablesServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await orderMenu(h, _po1040, 'Edit order');
      expect(poDialog, findsOneWidget);
      expect(inPo(find.text('Edit order')), findsWidgets);
      await h.enterText(byKey('po-reference'), 'PO-EDITED');
      await h.tap(dialogSave);
      final patch = h.server
          .callsTo('/purchasing/orders/{id}', method: 'PATCH')
          .single;
      expect(patch.path, '/purchasing/orders/$_po1040');
      expect((patch.body! as Map)['reference'], 'PO-EDITED');
      await h.flushTimers();
    });
  });

  group('receiving with payables on', () {
    testWidgets('a delivery note is sent with the receipt', (tester) async {
      final s = _payablesServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(inPage(byKey('po-next-$_po1042')));
      expect(receiveDialog, findsOneWidget);
      expect(byKey('receive-delivery-note'), findsOneWidget);
      await h.enterText(byKey('receive-delivery-note'), 'DN-77');
      await h.tap(dialogSave);
      final post = h.server.callsTo(PurT.receive, method: 'POST').single;
      expect((post.body! as Map)['delivery_note_ref'], 'DN-77');
      await h.flushTimers();
    });

    testWidgets('goods sent back for a replacement are still to come', (
      tester,
    ) async {
      final s = _payablesServer();
      final beans = PurIds.line('po-1042', 0); // 5 ordered
      s.db[InvTables.poLines].update(beans, {
        'quantity_received': 5,
        'quantity_returned': 2,
        'quantity_to_replace': 2,
      });
      s.db[InvTables.purchaseOrders].update(_po1042, {
        'status': 'partially_received',
      });
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(inPage(byKey('po-next-$_po1042')));
      expect(inputText(tester, 'receive-qty-$beans'), '2');
      await h.tap(dialogSave);
      final post = h.server.callsTo(PurT.receive, method: 'POST').single;
      final lines = ((post.body! as Map)['lines']! as List).cast<Map>();
      expect(
        lines.singleWhere((l) => l['line_id'] == beans)['quantity_received'],
        2,
      );
      await h.flushTimers();
    });

    testWidgets('of an order closed short only the replacement is to come', (
      tester,
    ) async {
      final s = _payablesServer();
      final beans = PurIds.line('po-1042', 0); // 5 ordered
      s.db[InvTables.poLines].update(beans, {
        'quantity_received': 3,
        'quantity_returned': 1,
        'quantity_to_replace': 1,
      });
      s.db[InvTables.purchaseOrders].update(_po1042, {
        'status': 'partially_received',
        'closed_short': true,
      });
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(inPage(byKey('po-next-$_po1042')));
      expect(inputText(tester, 'receive-qty-$beans'), '1');
      await h.flushTimers();
    });
  });
}
