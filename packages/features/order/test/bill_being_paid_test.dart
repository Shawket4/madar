// A bill somebody in the shop is being paid for says so everywhere it is
// listed, on a till and on a waiter's phone, and stops saying it when it is let
// go. Where the shop has no main device nothing is said.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _words = 'Being paid on Till 2';

const _paying = HubBillView(
  billKey: 'key-1',
  ticketId: 'karim',
  state: 'being_paid',
  here: false,
  card: false,
  words: _words,
);

TicketView _bill(String id, String guest) => TicketView(
  id: id,
  customerName: guest,
  status: 'open',
  ready: false,
  subtotalMinor: 5000,
  openedAt: '2026-12-29T10:00:00Z',
  queuedOffline: false,
  lines: const [],
);

class _Core implements MadarBridge {
  _Core(this.role);

  final String role;
  List<HubBillView> paying = const [];

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #hubBills) return paying;
    final can = fakeCanInvocation(i, () => role);
    if (can != null) return can;
    final row = fakeCategoryRowInvocation(i, () => const []);
    if (row != null) return row;
    final a = i.namedArguments;
    switch (i.memberName) {
      case #tr || #trChecked:
        return coreWord(
          (a[#key] ?? i.positionalArguments.firstOrNull) as String,
        );
      case #isRtl || #isRealtimeSubscribed:
        return false;
      case #locale:
        return 'en';
      case #appRoute:
        return AppRoute.order;
      case #formatTime:
        return '19:00';
      case #currentSession:
        return SessionSnapshot(
          userId: 'u-1',
          displayName: 'S',
          role: role,
          currencyCode: 'EGP',
          taxRate: 0,
          taxInclusive: false,
          serviceChargeRate: 0,
          serviceChargeTaxable: false,
          requireTableForOrders: false,
          online: true,
          permissionsLoaded: true,
        );
      case #orderFlowSettings:
        return const FlowSettings(
          enabled: false,
          receiptQr: false,
          lateAfterMinutes: 10,
          undoToastSeconds: 6,
        );
      case #clockSkewMinutes:
        return 0;
      case #cartBillSoFarMinor:
        return Future<int>.value(0);
      case #currentTill || #refreshTill:
        return Future<TillView?>.value();
      case #ownOpenTill:
        return null;
      case #listOpenTickets:
        return Future<List<TicketView>>.value([
          _bill('karim', 'Karim'),
          _bill('hany', 'Hany'),
        ]);
      case #floorLayout:
        return Future<FloorLayoutView>.value(
          const FloorLayoutView(sections: [], tables: []),
        );
      case #listCategories:
        return Future<List<CategoryView>>.value([]);
      case #listCombinedCategories:
        return Future<List<CombinedCategoryView>>.value([]);
      case #listMenuItems:
        return Future<List<MenuItemView>>.value([]);
      case #decideDraftAct || #decideTicketVoid:
        return const ActDecisionView(outcome: 'allow', reason: '');
      case #listDrafts:
        return Future<List<DraftView>>.value([]);
      case #listTransferQueue:
        return Future<List<TransferQueueView>>.value([]);
      case #listArrivals:
        return Future<List<BookingView>>.value([]);
      case #cartLines:
        return Future<List<CartLineView>>.value([]);
      case #cartMeta:
        return Future<CartMeta>.value(const CartMeta(name: ''));
      case #cartTotals:
        return Future<CartTotals>.value(
          const CartTotals(
            itemCount: 0,
            subtotalMinor: 0,
            discountMinor: 0,
            taxMinor: 0,
            serviceChargeMinor: 0,
            totalMinor: 0,
          ),
        );
      case #listTillOrders:
        return Future<List<OrderSummaryView>>.value([]);
      case #tillStats || #tillStatsChecked:
        return Future<TillStatsView>.value(
          const TillStatsView(salesMinor: 0, orderCount: 0),
        );
      case #kitchenRoundChits:
        return const <CartLineChit>[];
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #searchCustomers:
        return const <CustomerView>[];
    }
    final name = i.memberName.toString();
    if (name.contains('"refresh') || name.contains('"cart')) {
      return Future<void>.value();
    }
    return fakeConnectionInvocation(i);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<ProviderContainer> _show(
  WidgetTester tester,
  _Core core,
  Widget home,
  Size size,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(core)],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Material(child: home),
      ),
    ),
  );
  await _settle(tester);
  return c;
}

void main() {
  for (final (role, size) in [
    ('waiter', const Size(390, 844)),
    ('teller', const Size(1194, 834)),
  ]) {
    testWidgets('the bills of a $role say which one, and only while it is', (
      tester,
    ) async {
      final core = _Core(role);
      final c = await _show(
        tester,
        core,
        const BillsScreen(canCharge: false),
        size,
      );
      expect(find.textContaining('Karim'), findsWidgets);
      expect(find.text(_words), findsNothing);

      core.paying = const [_paying];
      c.read(ticketTickProvider.notifier).bump();
      await _settle(tester);
      expect(find.text(_words), findsOneWidget, reason: "not on Hany's");

      core.paying = const [];
      c.read(ticketTickProvider.notifier).bump();
      await _settle(tester);
      expect(find.text(_words), findsNothing);
    });

    testWidgets("the bill's own screen says it on a $role's device", (
      tester,
    ) async {
      final core = _Core(role)..paying = const [_paying];
      await _show(
        tester,
        core,
        BillScreen(ticketId: 'karim', canCharge: role == 'teller'),
        size,
      );
      final note = find.byKey(const ValueKey('bill.paying'));
      await tester.scrollUntilVisible(
        note,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(note, findsOneWidget);
      expect(find.text(_words), findsOneWidget);
    });
  }
}
