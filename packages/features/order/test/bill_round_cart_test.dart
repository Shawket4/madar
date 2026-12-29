// Whose lines are in the counter's cart: a bill with no table borrows it for a
// round, and nobody else's order may go on that bill, nor its round on the
// next sale. The fake keeps the cart as madar-core does: a round sends every
// line of the cart it names, and a park empties it.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

TicketView _bill(String id, String guest) => TicketView(
  id: id,
  ticketRef: id,
  status: 'open',
  ready: false,
  customerName: guest,
  subtotalMinor: 5000,
  openedAt: '2026-09-12T10:00:00Z',
  queuedOffline: false,
  lines: const [],
);

CartLineView _line(String id) => CartLineView(
  key: id,
  itemId: id,
  name: id,
  kind: 'item',
  parts: const [],
  addons: const [],
  optionals: const [],
  unitPriceMinor: 5000,
  qty: 1,
  lineTotalMinor: 5000,
  dealCutMinor: 0,
);

class _Till implements MadarBridge {
  _Till({this.role = 'teller'});

  final String role;
  String userId = 'u-1';
  bool signedIn = true;
  List<CartLineView> lines = [];
  CartMeta meta = const CartMeta(name: '');

  /// What each bill was sent, by item; a new bill under its guest's name.
  final Map<String, List<String>> sent = {};

  /// Each order parked on the strip, by its items.
  final List<List<String>> parked = [];

  List<String> get _ids => [for (final l in lines) l.itemId];

  void _empty() {
    lines = [];
    meta = const CartMeta(name: '');
  }

  /// lib.rs `logout`: the counter's cart is parked and nothing is left in it.
  void _logout() {
    if (lines.isNotEmpty) parked.add(_ids);
    _empty();
    signedIn = false;
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => role);
    if (can != null) return can;
    final row = fakeCategoryRowInvocation(i, () => const []);
    if (row != null) return row;
    final a = i.namedArguments;
    switch (i.memberName) {
      case #tr || #trChecked:
        return coreWord(a[#key] as String);
      case #humanMessage:
        return 'refused';
      case #isRtl || #isRealtimeSubscribed:
        return false;
      case #locale:
        return 'en';
      case #appRoute:
        return signedIn ? AppRoute.order : AppRoute.login;
      case #clockSkewMinutes:
        return 0;
      case #formatTime:
        return '19:00';
      case #orderFlowSettings:
        return const FlowSettings(
          enabled: false,
          receiptQr: false,
          lateAfterMinutes: 10,
          undoToastSeconds: 6,
        );
      case #currentSession:
        if (!signedIn) return null;
        return SessionSnapshot(
          userId: userId,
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
      case #logout:
        _logout();
        return Future<void>.value();
      case #lanStop:
        return Future<void>.value();
      case #currentTill || #refreshTill:
        return Future<TillView?>.value();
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
        return Future<List<CartLineView>>.value(List.of(lines));
      case #cartAddConfigured:
        lines = [...lines, _line(a[#itemId] as String)];
        return Future<List<CartLineView>>.value(List.of(lines));
      case #cartMeta:
        return Future<CartMeta>.value(meta);
      case #cartSetMeta:
        meta = a[#meta] as CartMeta;
        return Future<void>.value();
      case #cartClear:
        _empty();
        return Future<void>.value();
      case #holdCartOnTable:
        if (lines.isNotEmpty) parked.add(_ids);
        _empty();
        return Future<bool>.value(false);
      case #addTicketRound:
        (sent[a[#ticketId] as String] ??= []).addAll(_ids);
        _empty();
        return Future<TicketFiredView>.value(
          TicketFiredView(
            ticketId: a[#ticketId] as String,
            queuedOffline: false,
            refused: false,
          ),
        );
      case #fireTicket:
        (sent[a[#customerName] as String? ?? ''] ??= []).addAll(_ids);
        _empty();
        return Future<TicketFiredView>.value(
          const TicketFiredView(
            ticketId: 'new',
            queuedOffline: false,
            refused: false,
          ),
        );
      case #kitchenRoundChits:
        return const <CartLineChit>[];
      case #cartTotals:
        return Future<CartTotals>.value(
          CartTotals(
            itemCount: lines.length,
            subtotalMinor: 5000 * lines.length,
            discountMinor: 0,
            taxMinor: 0,
            serviceChargeMinor: 0,
            totalMinor: 5000 * lines.length,
          ),
        );
      case #cartBillSoFarMinor:
        return Future<int>.value(0);
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #ownOpenTill:
        return null;
      case #listTillOrders:
        return Future<List<OrderSummaryView>>.value([]);
      case #tillStats || #tillStatsChecked:
        return Future<TillStatsView>.value(
          const TillStatsView(salesMinor: 0, orderCount: 0),
        );
      case #searchCustomers:
        return const <CustomerView>[_omar];
      case #customerById:
        return a[#id] == _omar.id ? _omar : null;
      case #syncStatus:
        return SyncStatusView(
          repairedTypes: const [],
          catalogFreshness: const FreshnessView(state: 'fresh'),
          blockedClose: false,
          pendingOutbox: 0,
          deadOutbox: 0,
          blocked: 0,
          freshness: const FreshnessView(state: 'fresh'),
          online: true,
          authPaused: false,
          phase: 'idle',
          assets: AssetSyncView(
            needed: 0,
            missing: 0,
            downloading: false,
            bytesDone: BigInt.zero,
            bytesTotal: BigInt.zero,
          ),
        );
    }
    final name = i.memberName.toString();
    if (name.contains('"refresh') || name.contains('"cart')) {
      return Future<void>.value();
    }
    return fakeConnectionInvocation(i);
  }
}

const _omar = CustomerView(
  id: 'c-omar',
  name: 'Omar',
  pending: false,
  isMember: false,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

ProviderContainer _scope(_Till till) {
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(till)],
  );
  addTearDown(c.dispose);
  return c;
}

Future<ProviderContainer> _show(
  WidgetTester tester,
  _Till till,
  Widget home, {
  Size size = const Size(1194, 834),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final c = _scope(till);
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

CartNotifier _counter(ProviderContainer c) =>
    c.read(cartProvider(null).notifier);

Future<void> _ring(WidgetTester t, ProviderContainer c, String item) async {
  await _counter(c).addConfigured(
    itemId: item,
    addons: const [],
    optionalIds: const [],
    qty: 1,
  );
  await _settle(t);
}

Future<void> _addRound(WidgetTester tester) async {
  await tester.tap(find.text(coreWord('tables.add_round')));
  await _settle(tester);
  expect(find.byType(TakeawaySellScreen), findsOneWidget);
}

Future<void> _back(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await _settle(tester);
}

Future<void> _fire(WidgetTester tester, ProviderContainer c) async {
  await _counter(c).fireOrAddRound();
  await _settle(tester);
}

void main() {
  group('a round for a bill with no table', () {
    testWidgets('control: nothing in hand, the bill gets its round', (t) async {
      final till = _Till();
      final c = await _show(t, till, const BillScreen(ticketId: 'karim'));
      await _addRound(t);
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent, {
        'karim': ['espresso'],
      });
    });

    testWidgets("Omar's order in hand at the counter never goes on "
        "Karim's bill", (t) async {
      final till = _Till()
        ..lines = [_line('omars-latte')]
        ..meta = const CartMeta(name: 'Omar', customerId: 'c-omar');
      final c = await _show(t, till, const BillScreen(ticketId: 'karim'));
      await _counter(c).load();
      await _addRound(t);
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent['karim'], ['espresso']);
      expect(till.parked, [
        ['omars-latte'],
      ], reason: 'his order waits on the strip');
    });

    testWidgets("a teller's round left unfired is not in the next sale", (
      t,
    ) async {
      final till = _Till();
      final c = await _show(t, till, const BillScreen(ticketId: 'karim'));
      await _addRound(t);
      await _ring(t, c, 'karims-tea');
      await _back(t);
      expect(till.lines, isEmpty);
      expect(till.parked, [
        ['karims-tea'],
      ]);
    });

    testWidgets("a waiter's half-built round is still there for its bill", (
      t,
    ) async {
      final till = _Till(role: 'waiter');
      final c = await _show(t, till, const BillScreen(ticketId: 'karim'));
      await _addRound(t);
      await _ring(t, c, 'karims-tea');
      await _back(t);
      await _addRound(t);
      await _fire(t, c);
      expect(till.sent['karim'], ['karims-tea']);
    });
  });

  group('a waiter with a round in hand opens another bill', () {
    // Karim's round rung and left, then Add round on Hany's bill: asked.
    Future<(_Till, ProviderContainer)> roundLeftThenHany(WidgetTester t) async {
      final till = _Till(role: 'waiter');
      final c = await _show(t, till, const BillsScreen(canCharge: false));
      await t.tap(find.textContaining('Karim').first);
      await _settle(t);
      await _addRound(t);
      await _ring(t, c, 'karims-tea');
      await _back(t);
      await _back(t);
      await t.tap(find.textContaining('Hany').first);
      await _settle(t);
      await t.tap(find.text(coreWord('tables.add_round')));
      await _settle(t);
      expect(find.text(coreWord('waiter.round_in_hand')), findsOneWidget);
      return (till, c);
    }

    Future<void> pick(WidgetTester t, String choice) async {
      await t.tap(find.byKey(ValueKey('round-in-hand.$choice')));
      await _settle(t);
      expect(find.byType(TakeawaySellScreen), findsOneWidget);
    }

    testWidgets('Send it: Karim gets his round, Hany only hers', (t) async {
      final (till, c) = await roundLeftThenHany(t);
      await pick(t, 'send');
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent, {
        'karim': ['karims-tea'],
        'hany': ['espresso'],
      });
      expect(till.parked, isEmpty);
    });

    testWidgets("Keep it for later: parked, never on Hany's bill", (t) async {
      final (till, c) = await roundLeftThenHany(t);
      await pick(t, 'keep');
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent, {
        'hany': ['espresso'],
      });
      expect(till.parked, [
        ['karims-tea'],
      ]);
    });

    testWidgets('Throw it away: gone, sent nowhere, parked nowhere', (t) async {
      final (till, c) = await roundLeftThenHany(t);
      await pick(t, 'discard');
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent, {
        'hany': ['espresso'],
      });
      expect(till.parked, isEmpty);
    });

    testWidgets("no answer: Hany's bill is not opened, the round stays", (
      t,
    ) async {
      final (till, _) = await roundLeftThenHany(t);
      await _back(t);
      expect(find.byType(TakeawaySellScreen), findsNothing);
      expect(till.lines.map((l) => l.itemId), ['karims-tea']);
      expect(till.sent, isEmpty);
      expect(till.parked, isEmpty);
    });
  });

  group('New bill', () {
    // `_newBill` once its sheet has answered (bills_screen.dart).
    Future<void> newBill(
      WidgetTester t,
      ProviderContainer c,
      String name,
    ) async {
      await c.read(orderProvider.notifier).startNewBill(name);
      await _settle(t);
    }

    testWidgets('control: a first bill has what was rung for it', (t) async {
      final till = _Till(role: 'waiter');
      final c = await _show(t, till, const BillsScreen(canCharge: false));
      await newBill(t, c, 'Nour');
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent, {
        'Nour': ['espresso'],
      });
    });

    testWidgets('a bill for Nour starts empty when one for Adel was left '
        'half rung', (t) async {
      final till = _Till(role: 'waiter');
      final c = await _show(t, till, const BillsScreen(canCharge: false));
      await newBill(t, c, 'Adel');
      await _ring(t, c, 'adels-cake');
      await newBill(t, c, 'Nour');
      await _ring(t, c, 'espresso');
      await _fire(t, c);
      expect(till.sent['Nour'], ['espresso']);
    });
  });
}
