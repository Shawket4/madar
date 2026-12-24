// The network rule, on the Dart side: provider ticks, pulses and table
// changes re-read the core's LOCAL rows and never call a bridge method that
// can reach the server. (The core side is `madar-core/tests/network_budget.rs`
// and the unit tests in `offline_b_tests.rs`.)
//
// A fake bridge counts every call. The screens' providers are kept alive while
// every tick the app fires (drawer, ticket, kitchen, delivery, floor, booking,
// sync) is bumped many times, and the connection state is told a check
// finished and beats — the realtime / table watcher storm an online idle
// device sees. Afterwards no method that may touch the network has been
// called by a tick: those run only from a person's action (search, a loyalty
// scan, a manual sync) or the ConnectivityService.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_history/feature_history.dart';
import 'package:feature_incoming/feature_incoming.dart';
import 'package:feature_order/feature_order.dart';
import 'package:feature_till/feature_till.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Bridge methods whose core implementation may use the network. Every other
/// read answers from the device's rows.
const _networkCapable = <Symbol>{
  #refreshConnectivity,
  #probeConnectivity,
  #syncNow,
  #syncFull,
  #refreshCatalog,
  #searchOrders,
  #loyaltyLookup,
  #loyaltyLookupPhone,
  // Re-reading a member before a charge, and adding a sale's points: both
  // asked by a PERSON. (An offline press of "add points" is queued instead.)
  #loyaltyRefresh,
  #loyaltyAward,
  // Saved addresses: asked when a PERSON opens the customer card.
  #customerAddresses,
  // Answering a customer's tap: the teller's Accept or Ignore, never the
  // tap arriving or the question being shown.
  #acceptTap,
  #ignoreTap,
  #tableHistory,
  #deliveryOrderDetail,
  #deliverySetAccepting,
  // The shop's riders and a caller's order: a PERSON sends, counts the cash,
  // changes the list, shows a code, prices or places an order. Who has what
  // (riders, riderCount) and the draft are local reads.
  #sendWithRider,
  #riderTakeCash,
  #addRider,
  #updateRider,
  #stopRider,
  #riderLink,
  #disconnectRiderPhone,
  #deliverySetPrepaid,
  #phoneOrderQuote,
  #placePhoneOrder,
  #setKitchenRoutingMode,
  #forceCloseTill,
  // A pay-out's Fix: asked who may when a PERSON opens the list or pays out,
  // sent when they press Save, its history when they open one.
  #refreshPayoutFixes,
  #fixPayout,
  #cancelPayout,
  #payoutHistory,
  #retryOutbox,
  #listBranches,
  #branchSales,
  #branchSalesTimeseries,
  #posMetrics,
  // The Windows update check and its download: the DOWNLOADS host only, on
  // the update package's own timer (launch, then every 6 h) or a person's
  // "Check for updates", never a provider tick (packages/app_update).
  #updateCheck,
  #updateDownload,
};

const _till = TillView(
  id: 'sh-1',
  branchId: 'br-1',
  tellerId: 'u-1',
  tellerName: 'Sara',
  openingCashMinor: 1000,
  openedAt: '2026-09-12T15:02:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

const _rider = RiderView(
  id: 'r-1',
  name: 'Ahmed',
  onList: true,
  ordersOut: 2,
  cashMinor: 64000,
  todayOrders: 5,
  todayFeesMinor: 12500,
  unsaved: false,
);

class _CountingBridge implements MadarBridge {
  final Map<Symbol, int> calls = {};

  int networkCalls() => calls.entries
      .where((e) => _networkCapable.contains(e.key))
      .fold(0, (a, e) => a + e.value);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    calls[name] = (calls[name] ?? 0) + 1;
    final args = invocation.namedArguments;
    // Nobody here may fix a pay-out (an older server says nothing).
    if (name == #refreshPayoutFixes) return Future<bool>.value(false);
    if (name == #tr) return args[#key];
    if (name == #appRoute) return AppRoute.order;
    if (name == #currentSession) {
      return const SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: true,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: false,
        online: true,
        permissionsLoaded: true,
      );
    }
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #syncStatus) {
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
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) return _till;
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value(_till);
    }
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(const []);
    }
    if (name == #listCashMovements) {
      return Future<List<CashMovementView>>.value(const []);
    }
    if (name == #branchOpenTills) {
      return Future<List<BranchOpenTillView>>.value(const []);
    }
    // The device lock: a purely local read of the till record, no network.
    if (name == #tillLock) {
      return const TillLockView(
        locked: false,
        reason: '',
        title: '',
        body: '',
        canOpen: true,
        holdsDrawer: true,
      );
    }
    // The shop's riders and its phone orders: the core's local rows.
    if (name == #riders) return const [_rider];
    if (name == #phoneOrdersOn) return true;
    if (name == #deliveryZones) {
      return const [DeliveryZoneView(id: 'z-1', name: 'Maadi', feeMinor: 2500)];
    }
    if (name == #kitchenRoutingMode) return Future<String?>.value('till');
    if (name == #clockSkewMinutes) return 0;
    // Local reads the connection state makes on every re-read. None
    // touches the network — they are counted like any other call, and the
    // assertion below is on `networkCalls()`, not on the total.
    final connection = fakeConnectionInvocation(invocation);
    if (connection != null) return connection;
    // What to tell the teller about a pay-out's refused advance tag (D10):
    // a local read the Till makes when the drawer moves.
    if (name == #takePayOutNotices) return const <String>[];
    if (name == #hasPermission) return true;
    // A customer's tap waiting for its answer: the core's own list, local.
    if (name == #pendingTaps) {
      return const [
        TapView(
          tapId: 'tap-1',
          standName: 'Counter',
          customerId: 'c-1',
          name: 'Mona Adel',
          phoneHint: '•••• 4567',
          mode: 'visits',
          balance: 3,
          nextRewardCost: 5,
          rewardsReady: 0,
          secondsLeft: 60,
          waitedMs: 6000,
        ),
      ];
    }
    // Everything else: a read the device cannot answer here. The providers
    // treat it as they treat an offline core.
    return Future<Never>.error(const MadarError.offline(detail: 'fake'));
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('ticks, pulses and table changes never reach the network', () async {
    final bridge = _CountingBridge();
    final container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    addTearDown(container.dispose);
    final errors = <Object>[];

    // The screens an idle till keeps mounted.
    void onError(Object e, StackTrace _) => errors.add(e);
    container
      ..listen(tillProvider, (_, _) {}, onError: onError)
      ..listen(cashMovementsProvider, (_, _) {}, onError: onError)
      ..listen(historyProvider, (_, _) {}, onError: onError)
      ..listen(incomingProvider, (_, _) {}, onError: onError)
      ..listen(kitchenRoutingModeProvider, (_, _) {}, onError: onError)
      // The till's one connection state: every surface reads it.
      ..listen(tillConnectionProvider, (_, _) {}, onError: onError)
      // The tap question, with a tap waiting: its re-reads are local too.
      ..listen(tapQuestionDueProvider, (_, _) {}, onError: onError)
      // Who is out with what, and whether a caller's order may be taken.
      ..listen(ridersProvider, (_, _) {}, onError: onError)
      ..listen(phoneOrdersOnProvider, (_, _) {}, onError: onError)
      ..listen(deliveryZonesProvider, (_, _) {}, onError: onError);
    await _settle();
    final atRest = bridge.networkCalls();

    final ticks = [
      drawerTickProvider,
      ticketTickProvider,
      kitchenTickProvider,
      deliveryTickProvider,
      floorTickProvider,
      bookingTickProvider,
      syncTickProvider,
      tapTickProvider,
    ];
    for (var round = 0; round < 50; round++) {
      for (final t in ticks) {
        container.read(t.notifier).bump();
      }
      // A connection check answered, and the state's own beat: both only
      // re-read local rows.
      container.read(tillConnectionProvider.notifier)
        ..checkStarted()
        ..checkFinished()
        ..beat();
      await _settle();
    }

    final byTick = bridge.networkCalls() - atRest;
    final named = bridge.calls.entries
        .where((e) => _networkCapable.contains(e.key))
        .map((e) => '${e.key}: ${e.value}')
        .join(', ');
    expect(
      byTick,
      0,
      reason: 'network-capable calls after 50 tick rounds: $named',
    );
    // The screens did re-read (the ticks are live), from the rows.
    expect(bridge.calls[#listTillOrders] ?? 0, greaterThan(50));
    expect(bridge.calls[#pendingTaps] ?? 0, greaterThan(50));
    expect(bridge.calls[#riders] ?? 0, greaterThan(50));
    expect(container.read(ridersProvider).single.ordersOut, greaterThan(0));
  });
}
