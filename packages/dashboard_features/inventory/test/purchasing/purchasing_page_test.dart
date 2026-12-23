// Purchasing: the page, its three tabs, their tables, filters, row actions
// and exports, driven through the real shell (INV-PUR-001…027, -058, -060…
// -062, -064, -072 and the INV-ALL rows that live on this page). The
// dialogs are in purchasing_dialogs_test.dart.
import 'dart:async';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_inventory/src/area_seed.dart';
import 'package:dashboard_inventory/src/purchasing/purchasing_data.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import 'support.dart';
import '../dialog_buttons.dart';

final String _po1044 = PurIds.po('po-1044'); // Zamalek, ordered, no ref
final String _po1042 = PurIds.po('po-1042'); // Zamalek, ordered
final String _po1041 = PurIds.po('po-1041'); // Maadi, partially received
final String _po1040 = PurIds.po('po-1040'); // New Cairo, draft
final String _po1039 = PurIds.po('po-1039'); // Zamalek, received
final String _po1038 = PurIds.po('po-1038'); // Heliopolis, cancelled

/// `#` and the first 8 characters of the id (an order with no reference).
String shortRef(String id) => '#${id.substring(0, 8)}';

/// The references the orders table shows, top to bottom.
List<String> shownRefs(WidgetTester tester, MockDb db) {
  final all = [
    for (final po in db[InvTables.purchaseOrders].rows)
      (po['reference'] as String?) ?? shortRef(po['id']! as String),
  ];
  final shown = <(double, String)>[
    for (final r in all)
      if (exactText(ordersTable, r).evaluate().isNotEmpty)
        (tester.getTopLeft(exactText(ordersTable, r)).dy, r),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final s in shown) s.$2];
}

Future<void> openPalette(DashHarness h, String query) async {
  await h.tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await h.tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await h.tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await h.settle();
  await h.enterText(find.byType(DashCommandPalette), query);
}

DashStatusPill pillOf(WidgetTester tester, Finder row, String label) =>
    tester.widget<DashStatusPill>(
      find.ancestor(of: row, matching: find.byType(DashStatusPill)).first,
    );

void main() {
  group('header and reads', () {
    testWidgets('INV-PUR-001 header: title, Export Excel, New purchase '
        'order, the tab bar', (tester) async {
      final h = await pumpPurchasing(tester);
      expect(h.location.path, purchasingPath);
      expect(inPage(find.text('Purchasing')), findsOneWidget);
      expect(inPage(find.text('Export')), findsOneWidget);
      expect(inPage(find.text('New purchase order')), findsOneWidget);
      for (final tab in ['Orders', 'Suppliers', 'Reorder']) {
        expect(
          find.descendant(of: tabStrip, matching: find.text(tab)),
          findsOneWidget,
          reason: tab,
        );
      }
    });

    testWidgets('INV-PUR-002 / INV-ALL-009 no organization in scope: the '
        'title and "Select an organization to manage inventory" only', (
      tester,
    ) async {
      final h = await pumpPurchasing(tester, persona: Persona.platform);
      expect(
        inPage(find.text('Select an organization to manage inventory')),
        findsOneWidget,
      );
      expect(inPage(find.text('Purchasing')), findsOneWidget);
      expect(tabStrip, findsNothing);
      expect(inPage(find.text('Export')), findsNothing);
      expect(h.server.callsTo(PurT.suppliers), isEmpty);
      expect(h.server.callsTo(PurT.orders), isEmpty);
      expect(h.server.callsTo(PurT.catalog), isEmpty);
    });

    testWidgets('INV-PUR-003 / INV-ALL-008 reads with All branches: the '
        'orders with the all-branches id '
        'and no status', (tester) async {
      final h = await pumpPurchasing(tester);
      // The suppliers wait for their tab, the catalog for a form.
      expect(h.server.callsTo(PurT.suppliers), isEmpty);
      expect(h.server.callsTo(PurT.catalog), isEmpty);
      final orders = h.server.callsTo(PurT.orders).single;
      expect(orders.path, '/purchasing/branches/$allBranchesId/orders');
      expect(orders.query.containsKey('status'), isFalse);
      // The Reorder read waits for its tab.
      expect(h.server.callsTo(PurT.reorder), isEmpty);
    });

    testWidgets('INV-PUR-003 / INV-ALL-008 a ?branchId= deep link reads '
        'that branch\'s orders', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      expect(
        h.server.callsTo(PurT.orders).single.path,
        '/purchasing/branches/${SeedIds.zamalek}/orders',
      );
      expect(inOrders(find.text('PO-1042')), findsOneWidget);
      expect(inOrders(find.text('PO-1043')), findsNothing); // New Cairo's
    });
  });

  group('tabs (INV-PUR-004, -005, -022, -072)', () {
    testWidgets('INV-PUR-004 Purchase orders is the default; Suppliers and '
        'Reorder switch the table; the tab is in the address', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      expect(ordersTable, findsOneWidget);
      await openTab(h, 'Suppliers');
      expect(suppliersTable, findsOneWidget);
      expect(ordersTable, findsNothing);
      expect(h.location.queryParameters['tab'], 'suppliers');
      await openTab(h, 'Reorder');
      expect(suppliersTable, findsNothing);
      expect(inPage(find.text('Order these')), findsWidgets);
      expect(h.location.path, purchasingPath);
      await openTab(h, 'Orders');
      expect(ordersTable, findsOneWidget);
    });

    testWidgets('INV-PUR-004 the tab bar scrolls sideways when narrow', (
      tester,
    ) async {
      await pumpPurchasing(tester, size: DashSize.phone);
      expect(
        find.descendant(
          of: tabStrip,
          matching: find.byWidgetPredicate(
            (w) =>
                w is SingleChildScrollView &&
                w.scrollDirection == Axis.horizontal,
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('INV-PUR-005 the header button follows the tab: New '
        'purchase order, New supplier, none on Reorder', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      expect(button(tester, 'purchasing-new-order').onPressed, isNotNull);
      expect(byKey('purchasing-new-supplier'), findsNothing);
      await h.tap(byKey('purchasing-new-order'));
      expect(poDialog, findsOneWidget);
      await h.tap(inPo(find.text('Cancel')));

      await openTab(h, 'Suppliers');
      expect(byKey('purchasing-new-order'), findsNothing);
      await h.tap(byKey('purchasing-new-supplier'));
      expect(supplierDialog, findsOneWidget);
      expect(inSupplier(find.text('New supplier')), findsOneWidget);
      await h.tap(inSupplier(find.text('Cancel')));

      await openTab(h, 'Reorder');
      expect(byKey('purchasing-new-order'), findsNothing);
      expect(byKey('purchasing-new-supplier'), findsNothing);
      expect(inPage(find.text('Export')), findsOneWidget);
    });

    testWidgets('INV-PUR-022 / INV-PUR-058 Reorder works with All branches '
        '(Release D): its read runs only while the tab is open, for every '
        'place', (tester) async {
      final h = await pumpPurchasing(tester);
      final reorder = find.ancestor(
        of: find.descendant(of: tabStrip, matching: find.text('Reorder')),
        matching: find.byType(DashPressable),
      );
      expect(tester.widget<DashPressable>(reorder.first).enabled, isTrue);
      expect(h.server.callsTo(PurT.reorder), isEmpty);
    });

    testWidgets('INV-PUR-022 with a branch, the suggestions are read when '
        'the tab opens, for that branch', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      expect(h.server.callsTo(PurT.reorder), isEmpty);
      await openTab(h, 'Reorder');
      expect(
        h.server.callsTo(PurT.reorder).single.path,
        '/purchasing/branches/${SeedIds.zamalek}/reorder-suggestions',
      );
    });

    testWidgets('INV-PUR-072 Reorder open, then All branches: the tab stays '
        'and reads every place', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      await h.tap(inPage(byKey('po-status-filter')));
      await pick(h, 'Ordered');
      await openTab(h, 'Reorder');

      await h.container.read(scopeProvider.notifier).setBranch(null);
      await h.settle();
      expect(ordersTable, findsNothing);
      expect(byKey('purchasing-new-order'), findsNothing);
      expect(
        h.server.callsTo(PurT.reorder).last.path,
        '/purchasing/branches/$allBranchesId/reorder-suggestions',
      );

      await h.container.read(scopeProvider.notifier).setBranch(SeedIds.zamalek);
      await h.settle();
      expect(inPage(find.text('Order these')), findsWidgets);
    });
  });

  group('orders table (INV-PUR-008…016, -058, -060, -064)', () {
    testWidgets('INV-PUR-009 / INV-PUR-058 / INV-PUR-064 columns with All '
        'branches: Reference, Delivers to, Supplier, Status, Expected, Created; '
        'newest first', (tester) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      for (final head in [
        'REFERENCE',
        'DELIVERS TO',
        'SUPPLIER',
        'STATUS',
        'EXPECTED',
        'CREATED',
      ]) {
        expect(inOrders(find.text(head)), findsOneWidget, reason: head);
      }
      expect(shownRefs(tester, s.db), [
        'PO-1040',
        'PO-1043',
        shortRef(_po1044),
        'PO-1042',
        'PO-1041',
        'PO-1036',
        'PO-1039',
        'PO-1038',
        'PO-1037',
      ]);
      // PO-1044 has no reference: "#" + the first 8 of its id, left to right.
      final ref = tester.widget<MadarClippedText>(
        find.ancestor(
          of: exactText(ordersTable, shortRef(_po1044)),
          matching: find.byType(MadarClippedText),
        ),
      );
      expect(ref.textDirection, TextDirection.ltr);
      expect(inOrders(find.text('Zamalek')), findsNWidgets(3));
      final f = h.container.read(formatProvider);
      // Expected and created as dates; PO-1040 has no expected date.
      expect(
        inOrders(textHas(f.fmtDate('2026-10-07T15:10:00Z'))),
        findsWidgets,
      );
      expect(inOrders(textHas('—')), findsWidgets);
    });

    testWidgets('INV-PUR-009 / INV-PUR-064 status pills: Open neutral, '
        'Ordered accent, Partially received warning, Received success, '
        'Cancelled danger', (tester) async {
      await pumpPurchasing(tester);
      final tones = <String, DashTone>{
        for (final p in tester.widgetList<DashStatusPill>(
          inOrders(find.byType(DashStatusPill)),
        ))
          p.label: p.tone,
      };
      expect(tones, {
        'Open': DashTone.neutral,
        'Ordered': DashTone.accent,
        'Partially received': DashTone.warning,
        'Received': DashTone.success,
        'Cancelled': DashTone.danger,
      });
    });

    testWidgets('INV-PUR-009 with a branch: no Branch column; an order with '
        'no supplier reads a muted "—"', (tester) async {
      final s = purchasingServer();
      s.db[InvTables.purchaseOrders].update(_po1042, {
        'supplier_id': null,
        'supplier_name': null,
      });
      await pumpPurchasing(
        tester,
        server: s.server,
        db: s.db,
        path: purchasingAt(SeedIds.zamalek),
      );
      expect(inOrders(find.text('DELIVERS TO')), findsNothing);
      expect(inOrders(find.text('Zamalek')), findsNothing);
      expect(inOrders(find.text('Nile Roasters')), findsNothing);
      expect(inOrders(find.text('—')), findsWidgets);
    });

    testWidgets('INV-PUR-008 the status filter: All statuses + the five; a '
        'status re-reads with status=, All statuses omits it', (tester) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      expect(inPage(find.text('All statuses')), findsOneWidget);
      await h.tap(inPage(byKey('po-status-filter')));
      for (final label in [
        'Open',
        'Ordered',
        'Partially received',
        'Received',
        'Cancelled',
      ]) {
        expect(find.text(label).hitTestable(), findsWidgets, reason: label);
      }
      await pick(h, 'Received');
      final call = h.server.callsTo(PurT.orders).last;
      expect(call.query['status'], ['received']);
      expect(shownRefs(tester, s.db), ['PO-1036', 'PO-1039', 'PO-1037']);

      await h.tap(inPage(byKey('po-status-filter')));
      await pick(h, 'All statuses');
      // The all-statuses answer is still cached (under 30 s): served as it
      // is, as React Query would.
      final calls = h.server.callsTo(PurT.orders);
      expect(calls, hasLength(2));
      expect(calls.first.query.containsKey('status'), isFalse);
      expect(shownRefs(tester, s.db), hasLength(9));
    });

    testWidgets('INV-ALL-025 the orders table has no search box', (
      tester,
    ) async {
      await pumpPurchasing(tester);
      expect(inOrders(find.byType(DashSearchInput)), findsNothing);
    });

    testWidgets('INV-PUR-010 Place order on a draft: the submit, Order '
        'placed, the list re-read; the order is Ordered', (tester) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      // Only the draft offers it.
      expect(inPage(byKey('po-next-$_po1040')), findsOneWidget);
      expect(
        tester.widget<DashButton>(inPage(byKey('po-next-$_po1040'))).label,
        'Place order',
      );
      final reads = h.server.callsTo(PurT.orders).length;
      await h.tap(inPage(byKey('po-next-$_po1040')));
      final post = h.server.callsTo(PurT.submit).single;
      expect(post.method, 'POST');
      expect(post.path, '/purchasing/orders/$_po1040/submit');
      await h.expectToast('Order placed');
      expect(
        s.db[InvTables.purchaseOrders].find(_po1040)!['status'],
        'ordered',
      );
      expect(h.server.callsTo(PurT.orders).length, greaterThan(reads));
      expect(
        tester.widget<DashButton>(inPage(byKey('po-next-$_po1040'))).label,
        'Receive',
      );
      expect(orderPage, findsNothing, reason: 'the row did not open');
    });

    testWidgets('INV-PUR-010 the spinner shows on that row while placing', (
      tester,
    ) async {
      final s = purchasingServer();
      final gate = s.server.hold('POST', PurT.submit);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      await h.tap(inPage(byKey('po-next-$_po1040')));
      expect(button(tester, 'po-next-$_po1040').loading, isTrue);
      gate.release();
      await h.settle();
      await h.expectToast('Order placed');
    });

    testWidgets('INV-PUR-010 placing an order no longer a draft: the '
        'conflict\'s words', (tester) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      // Placed meanwhile on another screen.
      s.db[InvTables.purchaseOrders].update(_po1040, {'status': 'ordered'});
      await h.tap(inPage(byKey('po-next-$_po1040')));
      expect(h.server.callsTo(PurT.submit).single.status, 409);
      await h.expectToast(
        h.refusalWords(
          MockResponse.conflict(
            'Only a draft purchase order can be placed (submitted).',
          ),
        ),
      );
    });

    testWidgets('INV-PUR-011 the next step of a row: Place order, Receive, '
        'Receive remaining on partially received; none on received or '
        'cancelled', (tester) async {
      final h = await pumpPurchasing(tester);
      final draft = tester.widget<DashButton>(
        inPage(byKey('po-next-$_po1040')),
      );
      expect(draft.label, 'Place order');
      expect(
        tester.widget<DashButton>(inPage(byKey('po-next-$_po1042'))).label,
        'Receive',
      );
      expect(
        tester.widget<DashButton>(inPage(byKey('po-next-$_po1041'))).label,
        'Receive remaining',
      );
      expect(inPage(byKey('po-next-$_po1039')), findsNothing);
      expect(inPage(byKey('po-next-$_po1038')), findsNothing);
      await h.tap(inPage(byKey('po-next-$_po1041')));
      expect(receiveDialog, findsOneWidget);
      expect(
        h.server.callsTo(PurT.order).last.path,
        '/purchasing/orders/$_po1041',
      );
    });

    testWidgets('INV-PUR-012 View order opens the order as a page; a '
        'received one has nothing left to receive', (tester) async {
      final h = await pumpPurchasing(tester);
      await orderMenu(h, _po1039, 'View order');
      expect(orderPage, findsOneWidget);
      expect(h.location.path, '/inventory/purchasing/$_po1039');
      expect(byKey('po-page-timeline'), findsOneWidget);
      expect(byKey('po-page-receive'), findsNothing);
      expect(byKey('po-page-submit'), findsNothing);
    });

    testWidgets('INV-PUR-013 Cancel order only on draft and ordered; the '
        'destructive confirm, then the cancel, Done, the list re-read', (
      tester,
    ) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      // Partially received: View order only.
      await h.tap(inPage(byKey('po-menu-$_po1041')));
      expect(find.text('View order').hitTestable(), findsOneWidget);
      expect(find.text('Cancel order').hitTestable(), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();

      await orderMenu(h, _po1042, 'Cancel order');
      expect(find.text('Cancel purchase order PO-1042?'), findsOneWidget);
      expect(
        find.text(
          'The supplier order is voided and nothing more can be received '
          'against it.',
        ),
        findsOneWidget,
      );
      // "Cancel" keeps the order.
      await h.tap(find.text('Cancel').hitTestable());
      expect(h.server.callsTo(PurT.cancel), isEmpty);

      final reads = h.server.callsTo(PurT.orders).length;
      await orderMenu(h, _po1042, 'Cancel order');
      await h.tap(find.text('Cancel order').hitTestable().last);
      expect(
        h.server.callsTo(PurT.cancel).single.path,
        '/purchasing/orders/$_po1042/cancel',
      );
      await h.expectToast('Done');
      expect(
        s.db[InvTables.purchaseOrders].find(_po1042)!['status'],
        'cancelled',
      );
      expect(h.server.callsTo(PurT.orders).length, greaterThan(reads));
      expect(receiveDialog, findsNothing);
    });

    testWidgets('INV-PUR-013 the title names an order with no reference by '
        'its short id; a 409 (stock already received) is a toast', (
      tester,
    ) async {
      final s = purchasingServer();
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      // Received meanwhile.
      s.db[InvTables.purchaseOrders].update(_po1044, {
        'status': 'partially_received',
      });
      await orderMenu(h, _po1044, 'Cancel order');
      expect(
        find.text('Cancel purchase order ${shortRef(_po1044)}?'),
        findsOneWidget,
      );
      await h.tap(find.text('Cancel order').hitTestable().last);
      expect(h.server.callsTo(PurT.cancel).single.status, 409);
      await h.expectToast(
        h.refusalWords(
          MockResponse.conflict(
            'Cannot cancel a purchase order that has already received '
            'stock. Reverse the received goods (return to supplier / stock '
            'adjustment) first.',
          ),
        ),
      );
    });

    testWidgets('INV-PUR-014 / INV-ALL-020 a row opens the order; its Back '
        'returns to the list as it was', (tester) async {
      final h = await pumpPurchasing(tester);
      await h.tap(inPage(byKey('po-status-filter')));
      await pick(h, 'Ordered');
      await h.tap(exactText(ordersTable, 'PO-1043'));
      expect(orderPage, findsOneWidget);
      expect(
        h.server.callsTo(PurT.order).last.path,
        '/purchasing/orders/${PurIds.po('po-1043')}',
      );
      await h.tap(backTo('Purchasing'));
      expect(orderPage, findsNothing);
      expect(ordersTable, findsOneWidget);
      expect(exactText(ordersTable, 'PO-1040'), findsNothing);
    });

    testWidgets('INV-PUR-060 Place order, Receive and ⋯ never open the row', (
      tester,
    ) async {
      final h = await pumpPurchasing(tester);
      await h.tap(inPage(byKey('po-next-$_po1042')));
      expect(receiveDialog, findsOneWidget);
      expect(h.server.callsTo(PurT.order), hasLength(1));
      await h.tap(inReceive(find.text('Cancel')));
      await h.tap(inPage(byKey('po-menu-$_po1042')));
      expect(receiveDialog, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      await h.tap(inPage(byKey('po-next-$_po1040')));
      expect(orderPage, findsNothing);
      await h.expectToast('Order placed');
    });

    testWidgets('INV-PUR-015 / INV-ALL-018 loading: skeleton rows, then the '
        'orders', (tester) async {
      final s = purchasingServer();
      final gate = s.server.hold('GET', PurT.orders);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      expect(inOrders(find.byType(DashSkeleton)), findsWidgets);
      expect(inPage(find.text('No purchase orders yet')), findsNothing);
      gate.release();
      await h.settle();
      expect(inOrders(find.byType(DashSkeleton)), findsNothing);
      expect(inOrders(find.text('PO-1042')), findsOneWidget);
    });

    testWidgets('INV-PUR-015 / INV-ALL-018 error: "Couldn\'t load this", '
        'the server\'s words, Retry re-reads the orders only', (tester) async {
      final s = purchasingServer();
      final boom = MockResponse.error(500, 'The ledger is resting');
      s.server.fail('GET', PurT.orders, boom, times: null);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      expect(inPage(find.text("Couldn't load this")), findsOneWidget);
      expect(inPage(find.text(h.refusalWords(boom))), findsOneWidget);
      expect(inPage(find.text('No purchase orders yet')), findsNothing);
      hold.complete();
      h.exports.hold = null;
      await h.settle();
      await h.flushTimers();
      h.exports.failNext = StateError('disk full');
      await h.exportVia('Excel', inPage(byKey('purchasing-export')));
      await h.expectToast('Export failed');
    });
  });

  group('phone (INV-PUR-061, INV-ALL-019)', () {
    testWidgets('INV-PUR-061 orders are cards: the reference leads, the '
        'labelled grid, the buttons and ⋯ inside; no Columns menu', (
      tester,
    ) async {
      final h = await pumpPurchasing(tester, size: DashSize.phone);
      expect(inPage(find.text('Columns')), findsNothing);
      await h.scrollUntilVisible(inOrders(find.text('PO-1041')));
      for (final label in [
        'Delivers to',
        'Supplier',
        'Status',
        'Expected',
        'Created',
      ]) {
        expect(
          inOrders(find.text(label)),
          findsWidgets,
          reason: label,
        );
      }
      expect(
        inOrders(find.text('Receive remaining')),
        findsOneWidget,
      );
      expect(
        inOrders(byKey('po-menu-$_po1041')),
        findsOneWidget,
      );
      expect(find.text('actions'), findsNothing);
      await h.tap(inOrders(find.text('PO-1041')));
      expect(orderPage, findsOneWidget);
    });

    testWidgets('INV-PUR-061 suppliers are cards with the name as title', (
      tester,
    ) async {
      final h = await pumpPurchasing(tester, size: DashSize.phone);
      await openTab(h, 'Suppliers');
      expect(inSuppliers(find.text('Delta Dairy')), findsOneWidget);
      expect(inSuppliers(find.text('Contact name')), findsWidgets);
      expect(inPage(find.text('Columns')), findsNothing);
      await h.tap(inSuppliers(find.text('Metro Wholesale')));
      expect(supplierPage, findsOneWidget);
    });
  });

  group('gating (INV-PUR-062, INV-ALL-002…006)', () {
    // FDASH-W2-8 (the web's WEB-21): only what the server would take
    // (purchase_orders:create/update, suppliers:create/update/delete).
    testWidgets('FDASH-W2-8 a default branch manager is offered no New '
        'supplier, Edit or Delete (owners only by default); the order '
        'actions they hold stay', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        persona: Persona.manager,
      );
      expect(inPage(byKey('purchasing-new-order')), findsOneWidget);
      await openTab(h, 'Suppliers');
      expect(inPage(byKey('purchasing-new-supplier')), findsNothing);
      await h.tap(inSuppliers(find.text('Metro Wholesale')));
      expect(supplierPage, findsOneWidget);
      expect(find.byType(DashPageMenu), findsNothing);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('FDASH-W2-8 without purchasing.orders.create / .edit: no New '
        'order, Place order, Receive, Cancel or Create draft PO; View order '
        'is read-only', (tester) async {
      final s = purchasingServer(persona: Persona.manager);
      grantWithout(s.server, Persona.manager, {
        'purchasing.orders.create',
        'purchasing.orders.edit',
      });
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
        persona: Persona.manager,
        server: s.server,
        db: s.db,
      );
      final po = PurIds.po('po-1042');
      expect(inOrders(find.text('PO-1042')), findsOneWidget);
      expect(inPage(byKey('purchasing-new-order')), findsNothing);
      expect(inPage(byKey('po-next-$po')), findsNothing);
      await h.tap(inPage(byKey('po-menu-$po')));
      expect(find.text('Cancel order').hitTestable(), findsNothing);
      await pick(h, 'View order');
      expect(orderPage, findsOneWidget);
      for (final k in ['submit', 'receive', 'approve', 'edit']) {
        expect(byKey('po-page-$k'), findsNothing, reason: k);
      }
      await h.tap(backTo('Purchasing'));
      await openTab(h, 'Reorder');
      expect(inPage(byKey('reorder-create-0')), findsNothing);
    });

    testWidgets('INV-PUR-062 only purchasing.suppliers.read: the Orders tab '
        'still shows, its read refused into the table\'s error', (
      tester,
    ) async {
      final s = purchasingServer();
      final denied = MockResponse.denied('purchasing.orders.read');
      s.server.fail('GET', PurT.orders, denied, times: null);
      final h = await pumpPurchasing(tester, server: s.server, db: s.db);
      expect(inPage(find.text("Couldn't load this")), findsOneWidget);
      expect(inPage(find.text(h.refusalWords(denied))), findsOneWidget);
      await openTab(h, 'Suppliers');
      expect(inSuppliers(find.text('Delta Dairy')), findsOneWidget);
    });

    testWidgets('INV-ALL-002 a manager (orders and suppliers read) sees the '
        'Purchasing leaf; Zamalek\'s orders only', (tester) async {
      await pumpPurchasing(tester, persona: Persona.manager);
      expect(
        find.descendant(
          of: find.byType(DashSidebar),
          matching: find.text('Purchasing'),
        ),
        findsOneWidget,
      );
      expect(inOrders(find.text('PO-1042')), findsOneWidget);
      expect(inOrders(find.text('PO-1043')), findsNothing);
    });

    testWidgets('INV-ALL-002 / INV-ALL-006 (divergence) without either read '
        'capability: no leaf, no palette entry, the shell\'s Restricted and '
        'nothing read', (tester) async {
      final h = await pumpPurchasing(tester, persona: Persona.limited);
      expect(
        find.descendant(
          of: find.byType(DashSidebar),
          matching: find.text('Purchasing'),
        ),
        findsNothing,
      );
      expect(find.byType(Restricted), findsOneWidget);
      expect(page, findsNothing);
      expect(h.server.callsTo(PurT.orders), isEmpty);
      await openPalette(h, 'Purchas');
      expect(
        find.descendant(
          of: find.byType(DashCommandPalette),
          matching: find.text('Purchasing'),
        ),
        findsNothing,
      );
    });

    testWidgets('INV-ALL-004 the palette lists Purchasing', (tester) async {
      final h = await pumpPurchasing(tester, persona: Persona.manager);
      await openPalette(h, 'Purchas');
      expect(
        find.descendant(
          of: find.byType(DashCommandPalette),
          matching: find.text('Purchasing'),
        ),
        findsWidgets,
      );
    });

    testWidgets('INV-ALL-005 module gate: a Dawam-only business sees "Not '
        'part of this business\'s plan"', (tester) async {
      final h = await pumpPurchasing(tester, persona: Persona.dawamOnly);
      expect(page, findsNothing);
      expect(find.text(h.t('dawam.moduleOffTitle')), findsOneWidget);
      expect(h.server.callsTo(PurT.orders), isEmpty);
    });

    testWidgets('INV-ALL-015 a realtime resync re-reads what is on screen', (tester) async {
      final h = await pumpPurchasing(
        tester,
        path: purchasingAt(SeedIds.zamalek),
      );
      final o = h.server.callsTo(PurT.orders).length;
      h.realtime.current!.emit('resync');
      await h.settle();
      expect(h.server.callsTo(PurT.orders).length, o + 1);
    });
  });
}
