// A till the core flipped offline by itself (a send got no answer) asks again
// on its own. Reads and the live stream may go on working then, so the
// phone's network, the stream and the screens all have nothing to report:
// the app's own re-check is the only way back, and the queue waits for it.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar/app/connectivity.dart';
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

/// The core: [online] is its own flag, [up] whether the server answers a
/// check. A check that is answered brings it back and sends the queue.
class _Bridge implements MadarBridge {
  bool online = true;
  bool up = true;
  bool signedIn = true;
  int queued = 0;
  int checks = 0;

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #syncStatus => fakeSyncStatus(online: online, pending: queued),
    #currentSession => signedIn ? _session : null,
    #lanStatus => kLanOff,
    #isRealtimeSubscribed => true,
    #clockSkewMinutes => 0,
    #probeConnectivity => _probe(),
    #refreshConnectivity => Future<bool>.value(online),
    _ => super.noSuchMethod(i),
  };

  Future<bool> _probe() async {
    checks++;
    if (up) {
      online = true;
      queued = 0;
    }
    return up;
  }
}

class _Core implements MadarCore {
  _Core(this.bridge);

  @override
  final MadarBridge bridge;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Rig {
  _Rig(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    service = ConnectivityService(
      core: _Core(bridge),
      connection: container.read(tillConnectionProvider.notifier),
      onReconnect: () => reconnects++,
    )..start();
  }

  final bridge = _Bridge();
  late final ProviderContainer container;
  late final ConnectivityService service;
  int reconnects = 0;

  /// A send got no answer: the core says offline and announces it.
  void sendLost() => flip(online: false, queued: 1);

  void flip({required bool online, required int queued}) {
    bridge
      ..online = online
      ..queued = queued;
    container.read(syncTickProvider.notifier).bump();
  }

  void close() {
    service.dispose();
    container.dispose();
  }
}

void main() {
  testWidgets('a lost answer: it asks again by itself and sends', (t) async {
    final rig = _Rig(t);
    await t.pump();
    expect(rig.bridge.checks, 1, reason: 'the check at start');
    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, 1, reason: 'online and empty: no traffic');

    rig.sendLost();
    await t.pump(const Duration(seconds: 21));
    expect(rig.bridge.checks, 2);
    expect(rig.bridge.queued, 0);
    expect(rig.reconnects, 1);

    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, 2, reason: 'back: the timer stopped');
    rig.close();
  });

  testWidgets('a server that is away: one check every 20 s, no more', (
    t,
  ) async {
    final rig = _Rig(t);
    await t.pump();
    rig.bridge.up = false;
    rig.sendLost();
    for (var s = 0; s < 200; s++) {
      // The core keeps announcing things; that starts nothing extra.
      rig.container.read(syncTickProvider.notifier).bump();
      await t.pump(const Duration(seconds: 1));
    }
    expect(rig.bridge.checks, inInclusiveRange(10, 11));
    rig.bridge.up = true;
    await t.pump(const Duration(seconds: 21));
    expect(rig.bridge.online, isTrue);
    final then = rig.bridge.checks;
    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, then);
    rig.close();
  });

  testWidgets('a flapping core does not put the check off for ever', (t) async {
    final rig = _Rig(t);
    await t.pump();
    rig.bridge.up = false;
    for (var s = 0; s < 12; s++) {
      rig
        ..flip(online: true, queued: 1)
        ..flip(online: false, queued: 1);
      await t.pump(const Duration(seconds: 5));
    }
    expect(rig.bridge.checks, inInclusiveRange(3, 4));
    rig.close();
  });

  testWidgets('signed out or closed, it asks nothing', (t) async {
    final rig = _Rig(t);
    await t.pump();
    rig.bridge.signedIn = false;
    rig.flip(online: false, queued: 0);
    await t.pump(const Duration(minutes: 2));
    expect(rig.bridge.checks, 1);
    rig.bridge.signedIn = true;
    rig
      ..flip(online: true, queued: 0)
      ..sendLost()
      ..close();
    await t.pump(const Duration(minutes: 2));
    expect(rig.bridge.checks, 1);
  });

  testWidgets('signed out while offline, it stops asking', (t) async {
    final rig = _Rig(t);
    await t.pump();
    rig.bridge.up = false;
    rig.sendLost();
    await t.pump(const Duration(seconds: 21));
    expect(rig.bridge.checks, 2);
    rig.bridge.signedIn = false;
    rig.flip(online: false, queued: 1);
    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, 2);
    // A check for another reason (the phone's network) starts nothing either.
    await rig.service.check(force: true);
    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, 3);
    rig.close();
  });

  testWidgets('signed in offline with work queued, it asks, once every 20 s', (
    t,
  ) async {
    final rig = _Rig(t);
    await t.pump();
    rig.bridge
      ..signedIn = false
      ..up = false;
    rig.flip(online: false, queued: 3);
    await t.pump(const Duration(minutes: 10));
    final then = rig.bridge.checks;
    rig.bridge.signedIn = true;
    rig.flip(online: false, queued: 3);
    for (var s = 0; s < 100; s++) {
      rig.container.read(syncTickProvider.notifier).bump();
      await t.pump(const Duration(seconds: 1));
    }
    expect(rig.bridge.checks - then, inInclusiveRange(4, 5));
    rig.bridge.up = true;
    await t.pump(const Duration(seconds: 21));
    expect(rig.bridge.queued, 0);
    expect(rig.reconnects, 1);
    final sent = rig.bridge.checks;
    await t.pump(const Duration(minutes: 5));
    expect(rig.bridge.checks, sent);
    rig.close();
  });
}
