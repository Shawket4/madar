// Picking a rider for a delivery order: who may be picked, what is sent, what
// the block says at each step, and that a refusal is shown in words.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_incoming/src/rider_block.dart';
import 'package:feature_incoming/src/rides_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

DeliveryOrderView _order({
  String channel = 'outside',
  String status = 'ready',
}) => DeliveryOrderView(
  byPhone: true,
  id: 'o1',
  orderRef: 'D-1',
  channel: channel,
  status: status,
  customerName: 'Sara',
  customerPhone: '201000000000',
  address: '12 Abbas El Akkad',
  subtotalMinor: 20000,
  discountMinor: 0,
  deliveryFeeMinor: 2500,
  taxMinor: 0,
  taxInclusive: false,
  totalMinor: 22500,
  itemCount: 2,
  lines: const [],
  createdAt: '2026-12-20T10:00:00Z',
  extraPrepMinutes: 0,
  isTerminal: false,
  contactOverride: false,
);

RideView _ride(String status, {String? why}) => RideView(
  orderId: 'o1',
  riderId: 'r1',
  riderName: 'Hassan',
  riderPhone: '201112223334',
  status: status,
  isLive: const {
    'offered',
    'accepted',
    'picked_up',
    'returning',
    'delivered',
  }.contains(status),
  canTakeBack: const {
    'offered',
    'accepted',
    'picked_up',
    'returning',
  }.contains(status),
  failReason: why,
  expiresAt: DateTime.now().add(const Duration(minutes: 2)).toIso8601String(),
);

class _Fake implements MadarBridge {
  _Fake({this.ride, this.arabic = false, this.may = true});

  RideView? ride;
  final bool arabic;
  final bool may;

  /// The next offer is refused with this code.
  String? refuse;
  final List<(String, String)> offers = [];
  final List<String> takenBack = [];

  @override
  bool can({required String cap}) => may;

  @override
  Future<List<RideView>> deliveryRides() async => [?ride];

  @override
  Future<List<RiderView>> availableRiders() async => const [
    RiderView(
      id: 'r1',
      name: 'Hassan',
      phone: '201112223334',
      online: true,
      carrying: 1,
    ),
    RiderView(
      id: 'r2',
      name: 'Omar',
      phone: '201223334445',
      online: false,
      carrying: 0,
    ),
  ];

  @override
  Future<RideView> riderAssign({
    required String orderId,
    required String riderId,
  }) async {
    final code = refuse;
    if (code != null) {
      throw MadarError.server(status: 409, detail: 'no', code: code);
    }
    offers.add((orderId, riderId));
    return ride = _ride('offered');
  }

  @override
  Future<void> riderTakeBack({required String orderId}) async {
    takenBack.add(orderId);
    ride = _ride('withdrawn');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr || name == #trChecked) {
      return coreWord(a[#key] as String? ?? '', arabic: arabic);
    }
    if (name == #humanMessage) return 'refused';
    if (name == #isRtl) return arabic;
    if (name == #locale) return arabic ? 'ar' : 'en';
    return null;
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Fake bridge, {
  DeliveryOrderView? order,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
      child: MaterialApp(
        theme: MadarTheme.light(),
        locale: Locale(bridge.arabic ? 'ar' : 'en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Material(
          child: Align(
            alignment: Alignment.topCenter,
            child: RiderBlock(order: order ?? _order()),
          ),
        ),
      ),
    ),
  );
  await ProviderScope.containerOf(
    tester.element(find.byType(RiderBlock)),
  ).read(ridesProvider.notifier).load();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the teller picks an online rider and the offer is shown', (
    tester,
  ) async {
    final bridge = _Fake();
    await _pump(tester, bridge);
    await tester.tap(find.byKey(const ValueKey('rider-pick')));
    await tester.pumpAndSettle();

    // Offline is listed, and cannot be picked.
    await tester.tap(
      find.byKey(const ValueKey('rider-r2')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(bridge.offers, isEmpty);
    expect(find.byKey(const ValueKey('rider-r1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rider-r1')));
    await tester.pumpAndSettle();
    expect(bridge.offers, [('o1', 'r1')]);
    expect(find.text(coreWord('rider.status.offered')), findsOneWidget);
    // One rider at a time.
    expect(find.byKey(const ValueKey('rider-pick')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rider-take-back')));
    await tester.pumpAndSettle();
    expect(bridge.takenBack, ['o1']);
    expect(find.byKey(const ValueKey('rider-pick')), findsOneWidget);
  });

  testWidgets('a refusal is said in the till’s words', (tester) async {
    final bridge = _Fake()..refuse = 'RIDER_OFFLINE';
    await _pump(tester, bridge);
    await tester.tap(find.byKey(const ValueKey('rider-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rider-r1')));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeBanner), findsOneWidget);
    expect(find.byKey(const ValueKey('rider-pick')), findsOneWidget);
  });

  for (final arabic in [false, true]) {
    testWidgets('each step reads in ${arabic ? 'Arabic' : 'English'}', (
      tester,
    ) async {
      for (final status in const [
        'offered',
        'accepted',
        'picked_up',
        'returning',
        'returned',
        'delivered',
        'declined',
        'expired',
        'withdrawn',
      ]) {
        final word = coreWord('rider.status.$status', arabic: arabic);
        expect(word, isNot(contains('rider.status')));
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          _Fake(
            ride: _ride(
              status,
              why: status == 'returning' ? 'no_answer' : null,
            ),
            arabic: arabic,
          ),
        );
        expect(find.text(word), findsOneWidget, reason: status);
        // Once it is with the customer, only the cash is left.
        if (status == 'delivered') {
          expect(find.byType(MadarButton), findsNothing);
        }
      }
    });
  }

  testWidgets('no block for a pickup, a new order, or without the permission', (
    tester,
  ) async {
    await _pump(tester, _Fake(), order: _order(channel: 'pickup'));
    expect(find.byType(MadarCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Fake(), order: _order(status: 'received'));
    expect(find.byType(MadarCard), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Fake(may: false));
    expect(find.byType(MadarCard), findsNothing);
  });
}
