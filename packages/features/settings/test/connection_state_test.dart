// The settings surfaces follow the till's one connection state: the Sync
// health row, the outbox rows, the Device sheet's LAN rows and the avatar's
// online dot. Each test moves a fixed state and expects the surface to move
// with it, with no timer and no pull.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _session = SessionSnapshot(
  userId: 'u1',
  displayName: 'Sara',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0.14,
  taxInclusive: true,
  serviceChargeRate: 0.12,
  serviceChargeTaxable: false,
  requireTableForOrders: true,
  online: true,
  permissionsLoaded: true,
);

class _Bridge implements MadarBridge {
  /// How many times the outbox rows were read.
  int listOutboxCalls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => _session.role);
    if (can != null) return can;
    final name = invocation.memberName;
    if (name == #tr) {
      return coreWord(invocation.namedArguments[#key] as String? ?? '');
    }
    if (name == #locale) return 'en';
    if (name == #isRtl) return false;
    if (name == #currentSession) return _session;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #deviceCode) return 'T1';
    if (name == #listOutbox) {
      listOutboxCalls++;
      return Future<List<OutboxItemView>>.value(const []);
    }
    if (name == #syncStatus) return fakeSyncStatus();
    if (name == #ownOpenTill) return null;
    if (name == #currentTill) return Future<TillView?>.value();
    if (name == #recentLogs) {
      return Future<List<DiagLogView>>.value(const []);
    }
    if (name == #floorLayout) {
      return Future<FloorLayoutView>.value(
        const FloorLayoutView(sections: [], tables: []),
      );
    }
    if (name == #kdsListStations) {
      return Future<List<KdsStationView>>.value(const []);
    }
    if (name == #kitchenChitOverride) return 'follow';
    if (name == #kitchenRoutingMode) return Future<String?>.value('till');
    if (name == #offlineSignInNeedsManager) return false;
    if (name == #baseUrl) return 'https://api.madar-pos.cloud';
    if (name == #version) return '0.5.1';
    if (name == #environment) return 'prod';
    return fakeConnectionInvocation(invocation);
  }
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Bridge bridge,
  TillConnection start,
  Widget home, {
  bool scroll = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final container = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      tillConnectionOverride(start),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: scroll ? SingleChildScrollView(child: home) : home,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

void _move(ProviderContainer c, TillConnection next) {
  (c.read(tillConnectionProvider.notifier) as FixedTillConnection).set(next);
}

void main() {
  testWidgets('the sync health row goes Checking, Offline, Online · Live', (
    tester,
  ) async {
    final c = await _mount(
      tester,
      _Bridge(),
      const TillConnection(signedIn: true),
      const SyncSection(),
    );
    expect(find.text('Checking'), findsOneWidget);
    expect(find.text('Offline'), findsNothing);

    _move(c, kOfflineConnection);
    await tester.pump();
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Checking'), findsNothing);

    _move(c, kOnlineConnection.copyWith(realtime: RealtimeLink.live));
    await tester.pump();
    expect(find.textContaining('Online'), findsOneWidget);
    expect(find.textContaining(coreWord('sync.live_on')), findsOneWidget);
    expect(find.text('Offline'), findsNothing);
  });

  testWidgets('the outbox rows reload when the connection counts move', (
    tester,
  ) async {
    final bridge = _Bridge();
    final c = await _mount(
      tester,
      bridge,
      kOnlineConnection,
      const SyncSection(),
    );
    final before = bridge.listOutboxCalls;
    expect(before, greaterThan(0));

    _move(c, kOnlineConnection.copyWith(pending: 3));
    await tester.pump();
    expect(bridge.listOutboxCalls, greaterThan(before));

    final mid = bridge.listOutboxCalls;
    // A beat that changes nothing the lists depend on does not reload them.
    _move(c, kOnlineConnection.copyWith(pending: 3, reconnects: 1));
    await tester.pump();
    expect(bridge.listOutboxCalls, mid);

    // The core words the rows as it reads them out: in another language they
    // are read again.
    c.read(localeGenerationProvider.notifier).bump();
    await tester.pump();
    expect(bridge.listOutboxCalls, greaterThan(mid));
  });

  testWidgets('the Device sheet LAN rows follow the state, with no timer', (
    tester,
  ) async {
    final c = await _mount(
      tester,
      _Bridge(),
      kOnlineConnection,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDeviceSheet(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text(coreWord('settings.lan_offline')), findsOneWidget);

    _move(
      c,
      kOnlineConnection.copyWith(
        lan: const LanLink(running: true, peers: 2, status: kLanOff),
      ),
    );
    await tester.pump();
    expect(find.text(coreWord('settings.lan_active')), findsOneWidget);
    expect(find.textContaining(coreWord('settings.lan_peers')), findsWidgets);
    expect(find.textContaining('2'), findsWidgets);
  });

  testWidgets('the settings avatar follows isOnline', (tester) async {
    final c = await _mount(
      tester,
      _Bridge(),
      kOfflineConnection,
      const SettingsScreen(),
      scroll: false,
    );
    bool dot() => tester
        .widget<MadarAvatar>(find.byType(MadarAvatar).first)
        .person
        .online;
    expect(dot(), isFalse);
    _move(c, kOnlineConnection);
    await tester.pump();
    expect(dot(), isTrue);
  });
}
