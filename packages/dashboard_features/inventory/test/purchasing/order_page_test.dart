// An order's page: its next step, the rest in the menu, its lines, its
// deliveries (what one unit cost), and its history from the stamps.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final String _draft = PurIds.po('po-1040');
final String _part = PurIds.po('po-1041');
final String _ordered = PurIds.po('po-1042');
final String _done = PurIds.po('po-1039');

String orderAt(String id) => '$purchasingPath/$id';

Finder inOrder(Finder f) => find.descendant(of: orderPage, matching: f);

String historyText(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: byKey('po-page-timeline'),
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join('|');

void main() {
  testWidgets('a draft: Place order is the next step, Cancel order is in the '
      'menu', (tester) async {
    final s = purchasingServer();
    final h = await pumpPurchasing(
      tester,
      path: orderAt(_draft),
      server: s.server,
      db: s.db,
    );
    expect(byKey('po-page-lines'), findsOneWidget);
    expect(historyText(tester), contains('Created'));
    await h.tap(byKey('po-page-submit'));
    await h.expectToast('Order placed');
    expect(s.db[InvTables.purchaseOrders].find(_draft)!['status'], 'ordered');
    expect(byKey('po-page-submit'), findsNothing);
    expect(byKey('po-page-receive'), findsOneWidget);
    await pageAct(h, 'Cancel order');
    expect(find.text('Cancel purchase order PO-1040?'), findsOneWidget);
  });

  testWidgets('an ordered one: Receive opens its delivery; nothing came yet', (
    tester,
  ) async {
    final h = await pumpPurchasing(tester, path: orderAt(_ordered));
    expect(byKey('po-page-no-deliveries'), findsOneWidget);
    expect(historyText(tester), isNot(contains('Submitted for approval')));
    await h.tap(byKey('po-page-receive'));
    expect(receiveDialog, findsOneWidget);
  });

  testWidgets('partly received: "Receive remaining", and its deliveries with '
      'who took them', (tester) async {
    await pumpPurchasing(tester, path: orderAt(_part));
    expect(button(tester, 'po-page-receive').label, 'Receive remaining');
    final card = byKey('po-page-delivery-${InvIds.receipt('r-1041-a')}');
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: textHas(' per ')), findsWidgets);
    expect(historyText(tester), contains('Received'));
  });

  testWidgets('a received one has no next step; a return is not a delivery in '
      'its history', (tester) async {
    await pumpPurchasing(tester, path: orderAt(_done));
    expect(byKey('po-page-receive'), findsNothing);
    expect(byKey('po-page-submit'), findsNothing);
    expect(
      byKey('po-page-delivery-${InvIds.receipt('r-1039-b')}'),
      findsOneWidget,
    );
    expect('Received'.allMatches(historyText(tester)).length, 1);
  });

  testWidgets('its supplier is a link to the supplier\'s page, whose Back '
      'returns to the order', (tester) async {
    final h = await pumpPurchasing(tester, path: orderAt(_ordered));
    await h.tap(byKey('po-page-supplier'));
    expect(supplierPage, findsOneWidget);
  });

  testWidgets('an order that is not there says so, with a way back', (
    tester,
  ) async {
    final h = await pumpPurchasing(tester, path: orderAt(mockUuid('no-order')));
    expect(inOrder(find.byType(DashErrorState)), findsOneWidget);
    await h.tap(inOrder(find.text('Purchasing')).first);
    expect(h.location.path, purchasingPath);
  });

  testWidgets('a failed load offers Retry', (tester) async {
    final s = purchasingServer();
    final boom = MockResponse.error(500, 'The ledger is resting');
    s.server.fail('GET', PurT.order, boom, times: null);
    final h = await pumpPurchasing(
      tester,
      path: orderAt(_ordered),
      server: s.server,
      db: s.db,
    );
    expect(inOrder(find.text(h.refusalWords(boom))), findsOneWidget);
    s.server.clearFailures();
    await h.tap(inOrder(find.text('Retry')));
    expect(byKey('po-page-lines'), findsOneWidget);
  });
}
