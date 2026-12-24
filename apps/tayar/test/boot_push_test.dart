import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/app.dart';
import 'package:tayar/core/tayar_core.dart' show TayarError;
import 'package:tayar/platform/push.dart';
import 'package:tayar/platform/signal.dart';
import 'package:tayar/providers.dart';

import 'fake/fake_tayar.dart';
import 'map_support.dart';

/// Firebase in the test's hand: what the phone allows, and whether Google's
/// services answer.
class HeldFire implements FirebaseMessaging {
  HeldFire({this.allowed = true});

  bool allowed;

  /// This phone's address; null when nobody answers for one.
  String? address = 'address-1';

  /// Dropping the address reaches Firebase.
  bool signal = true;

  /// Dropping it takes until this is done.
  Completer<void>? dropping;

  /// How often the phone put the question on the screen.
  int questions = 0;
  final did = <String>[];
  final _moved = StreamController<String>.broadcast();

  void moveTo(String now) => _moved.add(address = now);

  @override
  Stream<String> get onTokenRefresh => _moved.stream;

  @override
  Future<RemoteMessage?> getInitialMessage() async => null;

  @override
  Future<NotificationSettings> requestPermission({
    bool alert = true,
    bool announcement = false,
    bool badge = true,
    bool carPlay = false,
    bool criticalAlert = false,
    bool provisional = false,
    bool sound = true,
    bool providesAppNotificationSettings = false,
  }) async {
    questions++;
    return _Answer(allowed: allowed);
  }

  @override
  Future<NotificationSettings> getNotificationSettings() async =>
      _Answer(allowed: allowed);

  @override
  Future<String?> getToken({
    String? vapidKey,
    String? serviceWorkerScriptPath,
  }) async {
    did.add('get');
    return address ?? (throw Exception('no Google services'));
  }

  @override
  Future<void> deleteToken() async {
    did.add('drop');
    await dropping?.future;
    if (!signal) throw Exception('no signal');
    did.add('dropped');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Answer implements NotificationSettings {
  _Answer({required bool allowed})
    : authorizationStatus = allowed
          ? AuthorizationStatus.authorized
          : AuthorizationStatus.denied;

  @override
  final AuthorizationStatus authorizationStatus;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A shop that writes down where it is told to ring.
class RungCore extends RideCore {
  RungCore({super.connected});

  final addresses = <String>[];

  /// Refused with this.
  TayarError? no;

  @override
  Future<void> registerPush(String token) async {
    if (no case final no?) throw no;
    addresses.add(token);
  }
}

/// The app with that Firebase, as it is watched in main.dart.
Future<ProviderContainer> ringing(RungCore core, HeldFire fire) async {
  final box = ProviderContainer(
    overrides: [
      tayarCoreProvider.overrideWithValue(core),
      fireProvider.overrideWithValue(() async => fire),
      ringerProvider.overrideWith((ref) => ref.watch(pushProvider)),
    ],
  )..listen(pushProvider, (_, _) {});
  addTearDown(box.dispose);
  await pumpEventQueue();
  return box;
}

/// Into the pocket, or to the phone's settings, and back.
Future<void> away() async {
  const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged);
  await pumpEventQueue();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('where this phone is rung', () {
    test('told to the shop at the start, and it says that it rings', () async {
      final (core, fire) = (RungCore(), HeldFire());
      final box = await ringing(core, fire);
      expect(core.addresses, ['address-1']);
      expect(await box.read(ringerProvider).rings(), isTrue);
      await away();
      expect(core.addresses, hasLength(1), reason: 'nothing is new');
      fire.moveTo('address-2');
      await pumpEventQueue();
      expect(core.addresses.last, 'address-2');
      expect(fire.did, isNot(contains('drop')));
    });

    test('refused, then allowed in the phone’s settings: told then', () async {
      final (core, fire) = (RungCore(), HeldFire(allowed: false));
      final box = await ringing(core, fire);
      expect(core.addresses, isEmpty);
      expect(await box.read(ringerProvider).rings(), isFalse);
      await away();
      expect(core.addresses, isEmpty);
      fire.allowed = true;
      await away();
      expect(core.addresses, ['address-1']);
      expect(await box.read(ringerProvider).rings(), isTrue);
      expect(fire.questions, 1, reason: 'the question is put once');
    });

    test('allowed, but no address or no shop: it does not ring', () async {
      final (core, fire) = (RungCore(), HeldFire()..address = null);
      final box = await ringing(core, fire);
      Future<bool?> rings() => box.read(ringerProvider).rings();
      expect(await rings(), isNull);
      // Now there is an address, and the shop cannot be reached.
      fire.address = 'address-1';
      core.no = const TayarError('No signal', lost: true);
      await away();
      expect(await rings(), isNull);
      core.no = null;
      await away();
      expect(await rings(), isTrue);
    });

    test('another language with no signal: it rings, in the old one', () async {
      final (core, fire) = (RungCore(), HeldFire());
      final box = await ringing(core, fire);
      core.no = const TayarError('No signal', lost: true);
      box.read(langProvider.notifier).set('ar');
      await pumpEventQueue();
      expect(await box.read(ringerProvider).rings(), isTrue);
      core.no = null;
      await away();
      expect(core.addresses, hasLength(2), reason: 'told the language');
    });

    test('an address refused for good is not sent over and over', () async {
      final core = RungCore()..no = const TayarError('Not that one');
      final fire = HeldFire();
      final box = await ringing(core, fire);
      await away();
      await away();
      expect(fire.did, ['get']);
      expect(await box.read(ringerProvider).rings(), isNull);
    });

    test('with nobody here the address is dropped, until it works', () async {
      final fire = HeldFire()..signal = false;
      await ringing(RungCore(connected: false), fire);
      expect(fire.did, ['drop']);
      expect(fire.questions, 0, reason: 'nobody to ask yet');
      fire.signal = true;
      await away();
      expect(fire.did, ['drop', 'drop', 'dropped']);
      await away();
      expect(fire.did, hasLength(3), reason: 'it is gone');
    });

    test('the next rider is not told an address that is going', () async {
      final core = RungCore(connected: false);
      final fire = HeldFire()..dropping = Completer();
      await ringing(core, fire);
      core
        ..connected = true
        ..changed();
      await pumpEventQueue();
      expect(fire.did, ['drop']);
      fire.dropping!.complete();
      await pumpEventQueue();
      expect(fire.did, ['drop', 'dropped', 'get']);
      expect(core.addresses, ['address-1']);
    });
  });

  test('a tapped push opens what it is about', () {
    expect(
      placeOf(const {'kind': 'cancelled', 'order_id': 'abc'}),
      '/orders/abc',
    );
    // Several orders at once: the server names none.
    expect(placeOf(const {'kind': 'sent', 'order_id': ''}), '/orders');
    expect(placeOf(const {'kind': 'counted', 'order_id': ''}), '/cash');
    expect(placeOf(const {}), '/orders');
  });

  test('the network comes back: the server is asked at once', () async {
    final network = StreamController<bool>();
    final core = FakeTayar();
    final box = ProviderContainer(
      overrides: [
        tayarCoreProvider.overrideWithValue(core),
        networkProvider.overrideWith((_) => network.stream),
      ],
    )..listen(signalProvider, (_, _) {});
    addTearDown(box.dispose);
    Future<void> says({required bool there}) async {
      network.add(there);
      await pumpEventQueue();
    }

    await says(there: true);
    expect(core.asked, 0, reason: 'it was never gone');
    await says(there: false);
    await says(there: true);
    expect(core.asked, 1);
    // From the shop's Wi-Fi to the phone's own data.
    await says(there: true);
    expect(core.asked, 1);
  });

  // This is how it runs on a phone without Google, and in a build without
  // Firebase's file: here there is no Firebase either.
  testWidgets('without Firebase the app works, and says it cannot ring', (
    t,
  ) async {
    final core = FakeTayar();
    late WidgetRef app;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          tayarCoreProvider.overrideWithValue(core),
          ringerProvider.overrideWith((ref) => ref.watch(pushProvider)),
        ],
        child: Consumer(
          builder: (_, ref, _) {
            app = ref..watch(pushProvider);
            return const TayarApp();
          },
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
    expect(find.textContaining('D42'), findsWidgets);
    expect(await app.read(ringerProvider).rings(), isNull);
    await app.read(ringerProvider).allow();
    await t.pumpWidget(const SizedBox());
    core.dispose();
    await t.pump(const Duration(seconds: 20));
  });
}
