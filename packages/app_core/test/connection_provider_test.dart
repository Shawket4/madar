// The till's ONE connection state (connection_provider.dart): how the core's
// answers become what every screen says, and the transitions the till must
// get right — boot, offline → online, a flaky link, a server error versus no
// network, sleep and wake, the outbox count, the auth park, realtime, LAN.
//
// The core is played by a fake bridge whose answers a test moves; the app's
// connection check is played by a fake checker; time is an injected clock.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart' show OutboxState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _session = SessionSnapshot(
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

/// The core, as far as the connection state reads it. Every read is local.
class _Core implements MadarBridge {
  SyncStatusView status = fakeSyncStatus();
  SessionSnapshot? session = _session;
  LanStatusView lan = kLanOff;
  bool subscribed = false;
  int refreshes = 0;

  /// The store is busy: every read throws.
  bool broken = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (broken) throw const MadarError.internal(detail: 'store busy');
    switch (invocation.memberName) {
      case #syncStatus:
        return status;
      case #currentSession:
        return session;
      case #lanStatus:
        return lan;
      case #isRealtimeSubscribed:
        return subscribed;
      case #clockSkewMinutes:
        return 0;
      case #refreshConnectivity:
        refreshes++;
        return Future<bool>.value(status.online);
    }
    return super.noSuchMethod(invocation);
  }
}

/// The app's connection check (ConnectivityService), played by hand: each
/// call starts a check the test finishes with [finish].
class _Checker {
  _Checker(this.connection);

  final TillConnectionNotifier connection;
  final calls = <bool>[];
  Completer<void>? _running;

  Future<void> call({required bool force}) {
    calls.add(force);
    final running = _running;
    if (running != null) return running.future;
    connection.checkStarted();
    return (_running = Completer<void>()).future;
  }

  void finish() {
    final running = _running;
    _running = null;
    connection.checkFinished();
    running?.complete();
  }
}

class _Rig {
  _Rig() {
    container = ProviderContainer(
      overrides: [
        bridgeProvider.overrideWithValue(core),
        connectionClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
  }

  final core = _Core();
  DateTime now = DateTime.utc(2026, 12, 18, 9);
  late final ProviderContainer container;

  TillConnection get state => container.read(tillConnectionProvider);
  TillConnectionNotifier get notifier =>
      container.read(tillConnectionProvider.notifier);

  /// The core announced the `sync`/`outbox` table (what `watchTables` does).
  void syncTick() => container.read(syncTickProvider.notifier).bump();

  void advance(Duration d) => now = now.add(d);

  _Checker installChecker() {
    final checker = _Checker(notifier);
    notifier.registerChecker(checker.call);
    return checker;
  }
}

void main() {
  test('boot: "checking" until the first check answers, then the core', () {
    final rig = _Rig();
    // A cold-restored session is offline-until-proven in the core.
    rig.core.status = fakeSyncStatus(online: false);
    rig.notifier.expectCheck();
    expect(rig.state.server, ServerReach.unknown);
    expect(rig.state.pill, OutboxState.checking);
    expect(rig.state.pillWordKey, 'chrome.checking');

    final checker = rig.installChecker();
    unawaited(checker(force: true));
    expect(rig.state.server, ServerReach.unknown, reason: 'still checking');

    // The probe reached the server: the core says online.
    rig.core.status = fakeSyncStatus();
    checker.finish();
    expect(rig.state.server, ServerReach.online);
    expect(rig.state.pill, OutboxState.synced);
    expect(rig.state.checkedAt, rig.now);
    expect(rig.state.reconnects, 0, reason: 'a first answer is no reconnect');
  });

  test('boot offline: the check answers offline, said as offline', () {
    final rig = _Rig();
    rig.core.status = fakeSyncStatus(online: false, pending: 2);
    rig.notifier.expectCheck();
    final checker = rig.installChecker();
    unawaited(checker(force: true));
    checker.finish();
    expect(rig.state.server, ServerReach.offline);
    expect(rig.state.problem, ConnectionProblem.network);
    expect(rig.state.pill, OutboxState.offline);
    expect(rig.state.pillCount, 2);
  });

  test('offline → online: one reconnect, the problem clears', () {
    final rig = _Rig();
    rig.core.status = fakeSyncStatus(online: false);
    // A check answered: offline.
    rig.notifier
      ..checkStarted()
      ..checkFinished();
    expect(rig.state.server, ServerReach.offline);

    rig.advance(const Duration(seconds: 30));
    rig.core.status = fakeSyncStatus();
    rig.syncTick(); // the core announces its flip
    expect(rig.state.server, ServerReach.online);
    expect(rig.state.problem, ConnectionProblem.none);
    expect(rig.state.reconnects, 1);

    // Staying online is no new reconnect.
    rig.syncTick();
    expect(rig.state.reconnects, 1);
  });

  test('offline → checking → online still counts as a reconnect', () {
    final rig = _Rig();
    final checker = rig.installChecker();
    rig.core.status = fakeSyncStatus(online: false);
    rig.syncTick();
    expect(rig.state.server, ServerReach.offline);

    rig.notifier.markStale(); // woke up: the old answer is stale
    expect(rig.state.server, ServerReach.unknown);
    expect(checker.calls, [true], reason: 'a forced check is asked for');

    rig.core.status = fakeSyncStatus();
    checker.finish();
    expect(rig.state.server, ServerReach.online);
    expect(rig.state.reconnects, 1);
  });

  test('a flaky link does not flap: one change per dwell window', () {
    final rig = _Rig();
    expect(rig.state.server, ServerReach.online);
    final shown = <ServerReach>[rig.state.server];
    rig.container.listen(
      tillConnectionProvider.select((c) => c.server),
      (_, next) => shown.add(next),
    );

    // The core flips every 500 ms for 3 s.
    var online = true;
    for (var i = 0; i < 6; i++) {
      rig.advance(const Duration(milliseconds: 500));
      online = !online;
      rig.core.status = fakeSyncStatus(online: online);
      rig.syncTick();
    }
    // First change is immediate; every later one waits out the window.
    expect(shown, [ServerReach.online, ServerReach.offline]);

    // The window ends: the latest answer (online) is shown, once.
    rig.advance(TillConnectionNotifier.dwell);
    rig.notifier.sample();
    expect(shown, [
      ServerReach.online,
      ServerReach.offline,
      ServerReach.online,
    ]);
    expect(rig.state.server, ServerReach.online);
  });

  test('a server error is not offline; no network is', () {
    final rig = _Rig();
    rig.core.status = fakeSyncStatus(
      freshness: 'stale',
      freshnessReason: 'server_error',
      freshnessBanner: 'sync.freshness_stale',
      pending: 1,
    );
    rig.syncTick();
    expect(rig.state.server, ServerReach.online);
    expect(rig.state.problem, ConnectionProblem.server);
    expect(rig.state.pill, OutboxState.queued, reason: 'not offline');
    expect(rig.state.freshnessBanner, 'sync.freshness_stale');

    rig.advance(const Duration(seconds: 10));
    rig.core.status = fakeSyncStatus(online: false, pending: 1);
    rig.syncTick();
    expect(rig.state.server, ServerReach.offline);
    expect(rig.state.problem, ConnectionProblem.network);
    expect(rig.state.pill, OutboxState.offline);
  });

  test('sleep: a late beat marks the state stale and forces a check', () {
    final rig = _Rig();
    final checker = rig.installChecker();
    rig.notifier
      ..beat()
      ..beat();
    expect(rig.state.server, ServerReach.online);
    expect(checker.calls, isEmpty, reason: 'on-time beats only re-read');

    // The lid closed for 20 minutes: the beat arrives very late.
    rig.advance(const Duration(minutes: 20));
    rig.notifier.beat();
    expect(rig.state.server, ServerReach.unknown);
    expect(rig.state.pill, OutboxState.checking);
    expect(checker.calls, [true]);

    // The network did not come back with it.
    rig.core.status = fakeSyncStatus(online: false);
    checker.finish();
    expect(rig.state.server, ServerReach.offline);
  });

  test('wake without a checker falls back to the core, never stuck', () {
    final rig = _Rig();
    rig.notifier.markStale();
    expect(
      rig.state.server,
      ServerReach.online,
      reason: 'no check will run, so the core answer stands',
    );
  });

  test('the outbox count follows the core on every table change', () {
    final rig = _Rig();
    expect(rig.state.pill, OutboxState.synced);

    rig.core.status = fakeSyncStatus(pending: 3);
    rig.syncTick();
    expect(rig.state.pending, 3);
    expect(rig.state.pill, OutboxState.queued);
    expect(rig.state.pillCount, 3);

    rig.core.status = fakeSyncStatus(pending: 1, dead: 2);
    rig.container.read(drawerTickProvider.notifier).bump();
    expect(rig.state.pill, OutboxState.stuck, reason: 'refused outranks');
    expect(rig.state.pillCount, 2);

    rig.core.status = fakeSyncStatus();
    rig.syncTick();
    expect(rig.state.pill, OutboxState.synced);
    expect(rig.state.pillCount, 0);
  });

  test('the auth park raises the re-auth sheet once per park', () {
    final rig = _Rig();
    expect(rig.state.authPaused, isFalse);
    expect(rig.container.read(reauthRequestProvider), 0);

    rig.core.status = fakeSyncStatus(authPaused: true);
    rig.syncTick();
    expect(rig.state.problem, ConnectionProblem.auth);
    expect(rig.container.read(reauthRequestProvider), 1);

    rig.syncTick();
    expect(rig.container.read(reauthRequestProvider), 1, reason: 'no edge');

    rig.core.status = fakeSyncStatus();
    rig.syncTick();
    rig.core.status = fakeSyncStatus(authPaused: true);
    rig.syncTick();
    expect(rig.container.read(reauthRequestProvider), 2);
  });

  test('a park told while checking is asked once the till is back online', () {
    final rig = _Rig();
    final checker = rig.installChecker();
    rig.notifier.markStale();
    rig.core.status = fakeSyncStatus(authPaused: true);
    rig.syncTick();
    expect(rig.state.server, ServerReach.unknown);
    expect(rig.container.read(reauthRequestProvider), 0);

    checker.finish();
    expect(rig.state.isOnline, isTrue);
    expect(rig.container.read(reauthRequestProvider), 1);
  });

  test(
    'a park already there when the state is first read is said too',
    () async {
      final rig = _Rig();
      rig.core.status = fakeSyncStatus(authPaused: true);
      expect(rig.state.authPaused, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(rig.container.read(reauthRequestProvider), 1);
    },
  );

  test('signed out: nothing to know about the server', () {
    final rig = _Rig();
    rig.core.session = null;
    rig.core.status = fakeSyncStatus(online: false);
    rig.syncTick();
    expect(rig.state.signedIn, isFalse);
    expect(rig.state.server, ServerReach.unknown);

    // Signing in answers the question itself.
    rig.core.session = _session;
    rig.core.status = fakeSyncStatus();
    rig.notifier.sample();
    expect(rig.state.signedIn, isTrue);
    expect(rig.state.server, ServerReach.online);
  });

  // T10: "Online · no live updates" for minutes. Two refreshes at once armed
  // the stream twice; the second wiped the "connected" the first had heard.
  test('realtime: armed twice, a live stream stays live', () {
    final rig = _Rig();
    rig.core.subscribed = true;
    rig.notifier
      ..realtimeArmed()
      ..realtimeEdge(connected: true)
      ..realtimeArmed();
    expect(rig.state.realtime, RealtimeLink.live);
  });

  test('realtime: connecting, live, down; a drop asks for a check', () {
    final rig = _Rig();
    final checker = rig.installChecker();
    expect(rig.state.realtime, RealtimeLink.off);

    rig.core.subscribed = true;
    rig.notifier.realtimeArmed();
    expect(rig.state.realtime, RealtimeLink.connecting);

    rig.notifier.realtimeEdge(connected: true);
    expect(rig.state.realtime, RealtimeLink.live);
    expect(checker.calls, isEmpty);

    rig.notifier.realtimeEdge(connected: false);
    expect(rig.state.realtime, RealtimeLink.down);
    expect(checker.calls, [false], reason: 'one debounced check');

    rig.core.subscribed = false;
    rig.notifier.realtimeDisarmed();
    expect(rig.state.realtime, RealtimeLink.off);
  });

  test('a failed request asks for a check only when it is a transport one', () {
    final rig = _Rig();
    final checker = rig.installChecker();
    rig.notifier.reportError(
      const MadarError.validation(field: 'pin', detail: 'no'),
    );
    expect(checker.calls, isEmpty);
    rig.notifier.reportError(const MadarError.offline(detail: 'down'));
    expect(checker.calls, [false]);
  });

  test(
    "a person's check waits for the answer; without the app, the core",
    () async {
      final rig = _Rig();
      await rig.notifier.checkNow();
      expect(rig.core.refreshes, 1);
      expect(rig.state.checkedAt, rig.now);

      final checker = rig.installChecker();
      var done = false;
      unawaited(rig.notifier.checkNow().then((_) => done = true));
      await Future<void>.delayed(Duration.zero);
      expect(checker.calls, [true]);
      expect(done, isFalse, reason: 'waits for the check');
      checker.finish();
      await Future<void>.delayed(Duration.zero);
      expect(done, isTrue);
      expect(rig.core.refreshes, 1, reason: 'the app checked, not the bridge');
    },
  );

  test('the LAN is its own fact: peers while the server is offline', () {
    final rig = _Rig();
    rig.core
      ..status = fakeSyncStatus(online: false)
      ..lan = const LanStatusView(
        running: true,
        peerCount: 2,
        manualHubCount: 0,
        beaconActive: true,
        mdnsActive: false,
        nativeDiscoveryActive: false,
        peerSkewMinutes: -3,
      );
    rig.syncTick();
    expect(rig.state.server, ServerReach.offline);
    expect(rig.state.lan.running, isTrue);
    expect(rig.state.lan.peers, 2);
    expect(rig.state.lan.peerSkewMinutes, 3);
  });

  test('a core that cannot answer keeps the last honest reading', () {
    final rig = _Rig();
    expect(rig.state.server, ServerReach.online);
    rig.core.status = fakeSyncStatus(online: false, pending: 4);
    rig.syncTick();
    rig.core.broken = true;
    rig.syncTick();
    expect(rig.state.server, ServerReach.offline);
    expect(rig.state.pending, 4);
  });
}
