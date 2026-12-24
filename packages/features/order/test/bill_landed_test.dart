// The bill's own screen, open on a bill this till sent offline: listed under
// the till's id until it lands, then under the server's. And the floor's
// Arrivals list, with a guest who is already sitting on it.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

TicketView _bill(String id, {required bool queued}) => TicketView(
  id: id,
  ticketRef: queued ? null : 'T-0001',
  tableId: 't2',
  status: queued ? 'queued' : 'open',
  ready: false,
  subtotalMinor: 5000,
  openedAt: '2026-09-12T10:00:00Z',
  queuedOffline: queued,
  lines: const [],
);

BookingView _guest(String name, {required String status}) => BookingView(
  id: name,
  status: status,
  partySize: 2,
  startsAt: '2026-12-24T18:00:00Z',
  endsAt: '2026-12-24T20:00:00Z',
  heldFrom: '2026-12-24T17:45:00Z',
  guestName: name,
  guestPhone: '',
  tableIds: const [],
  tableLabels: const [],
  needsTable: false,
  source: 'host',
);

class _Till implements MadarBridge {
  List<TicketView> floor = [_bill('till-id', queued: true)];
  List<BookingView> arrivals = [];

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => currentSession()?.role);
    if (can != null) return can;
    final categoryRow = fakeCategoryRowInvocation(i, () => const []);
    if (categoryRow != null) return categoryRow;
    switch (i.memberName) {
      case #tr || #trChecked:
        return coreWord(
          (i.namedArguments[#key] ?? i.positionalArguments.firstOrNull)
              as String,
        );
      case #isRtl || #isRealtimeSubscribed:
        return false;
      case #locale:
        return 'en';
      case #appRoute:
        return AppRoute.order;
      case #clockSkewMinutes:
        return 0;
      case #formatTime:
        return '19:00';
      case #currentSession:
        return const SessionSnapshot(
          userId: 'u',
          displayName: 'S',
          role: 'teller',
          currencyCode: 'EGP',
          taxRate: 0,
          taxInclusive: false,
          serviceChargeRate: 0,
          serviceChargeTaxable: false,
          requireTableForOrders: false,
          online: true,
          permissionsLoaded: true,
        );
      case #currentTill || #refreshTill:
        return Future<TillView?>.value();
      case #listOpenTickets:
        return Future<List<TicketView>>.value(floor);
      case #getTicket:
        return floor.isEmpty
            ? Future<TicketView>.error(const MadarError.offline(detail: 'gone'))
            : Future<TicketView>.value(floor.first);
      case #floorLayout:
        return Future<FloorLayoutView>.value(
          const FloorLayoutView(sections: [], tables: []),
        );
      case #listCategories:
        return Future<List<CategoryView>>.value([]);
      case #listMenuItems:
        return Future<List<MenuItemView>>.value([]);
      case #decideDraftAct || #decideTicketVoid:
        return const ActDecisionView(outcome: 'allow', reason: '');
      case #listDrafts:
        return Future<List<DraftView>>.value([]);
      case #listTransferQueue:
        return Future<List<TransferQueueView>>.value([]);
      case #listArrivals:
        return Future<List<BookingView>>.value(arrivals);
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
      case #cartBillSoFarMinor:
        return Future<int>.value(0);
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #ownOpenTill:
        return null;
      case #holdCartOnTable:
        return Future<bool>.value(false);
      case #listTillOrders:
        return Future<List<OrderSummaryView>>.value([]);
      case #tillStats || #tillStatsChecked:
        return Future<TillStatsView>.value(
          const TillStatsView(salesMinor: 0, orderCount: 0),
        );
      case #listItemModifierGroups:
        return Future<List<ModifierGroupView>>.value([]);
      case #listItemAddons:
        return Future<List<ItemAddonView>>.value([]);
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

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Till till,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(till)],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(theme: MadarTheme.light(), home: home),
    ),
  );
  return c;
}

/// The bill's screen, open on the bill this till sent.
Future<(ProviderContainer, _Till)> _open(WidgetTester tester) async {
  final till = _Till();
  final c = await _mount(tester, till, const Text('the floor'));
  tester
      .state<NavigatorState>(find.byType(Navigator))
      .push(
        MaterialPageRoute<void>(
          builder: (_) => const BillScreen(ticketId: 'till-id'),
        ),
      );
  await _settle(tester);
  expect(find.byKey(const ValueKey('bill.unseat')), findsOneWidget);
  return (c, till);
}

/// What every ticket event makes this screen do: read the floor again.
Future<void> _floorIsReadAgain(WidgetTester tester, ProviderContainer c) async {
  await c.read(orderProvider.notifier).loadOpenTickets();
  await _settle(tester);
}

/// The floor's Arrivals list, with this guest on it.
Future<void> _openArrivals(WidgetTester tester, BookingView guest) async {
  await _mount(tester, _Till()..arrivals = [guest], const FloorScreen());
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('floor.arrivals')));
  await _settle(tester);
  expect(find.text(guest.guestName), findsOneWidget);
}

void main() {
  testWidgets('a bill another till closed says so', (tester) async {
    final (c, till) = await _open(tester);
    till.floor = [];
    await _floorIsReadAgain(tester, c);
    expect(c.read(appToastProvider)?.text, coreWord('bill.gone'));
    expect(find.byType(BillScreen), findsNothing);
  });

  testWidgets('the same bill, read again, stays open', (tester) async {
    final (c, _) = await _open(tester);
    await _floorIsReadAgain(tester, c);
    expect(c.read(appToastProvider), isNull);
    expect(find.byType(BillScreen), findsOneWidget);
  });

  testWidgets('a bill that reaches the server while it is open stays open', (
    tester,
  ) async {
    final (c, till) = await _open(tester);
    till.floor = [_bill('server-id', queued: false)];
    await _floorIsReadAgain(tester, c);
    expect(
      c.read(appToastProvider)?.text,
      isNull,
      reason: 'nobody closed it: it was just sent',
    );
    expect(find.byType(BillScreen), findsOneWidget);
  });

  testWidgets('a guest still to come can be marked a no-show', (tester) async {
    await _openArrivals(tester, _guest('Omar', status: 'confirmed'));
    expect(find.text(coreWord('tables.no_show')), findsOneWidget);
  });

  testWidgets('a guest who is already sitting is not offered a no-show', (
    tester,
  ) async {
    await _openArrivals(tester, _guest('Mona', status: 'seated'));
    expect(
      find.text(coreWord('tables.no_show')),
      findsNothing,
      reason: 'she came; the server answers "The party was seated"',
    );
  });
}
