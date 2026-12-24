import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:tayar/app.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/providers.dart';

/// Opens Firebase. It throws in a build without Firebase's file. A test puts
/// its own here.
final fireProvider = Provider<Future<FirebaseMessaging> Function()>(
  (_) => () async {
    await Firebase.initializeApp();
    return FirebaseMessaging.instance;
  },
);

/// The pushes of Firebase. A bonus: the list is right without them, and a build
/// without Firebase's file, or a phone without Google, never notices.
///
/// Watch it once, over the app.
final pushProvider = Provider<Push>((ref) {
  final push = Push(ref);
  // Shown again: it may have been allowed in the phone's settings meanwhile.
  final life = AppLifecycleListener(onShow: () => unawaited(push.settle()));
  // Somebody connected or left, or reads another language now; or the shop can
  // be told again what it missed.
  ref
    ..listen(
      pictureProvider.select(
        (p) => (p.connected && !p.demo, p.rider, p.online),
      ),
      (_, _) => push.settle(),
    )
    ..listen(langProvider, (_, _) => push.settle())
    ..onDispose(() {
      life.dispose();
      push.close();
    });
  unawaited(push.start());
  return push;
});

/// Where in the app a push leads, by what the server put in it (MadarRust
/// push/rider.rs): its one order, the count, or the list for several.
String placeOf(Map<String, dynamic> data) => switch (data) {
  {'order_id': final String id} when id.isNotEmpty => '/orders/$id',
  {'kind': 'counted'} => '/cash',
  _ => '/orders',
};

class Push implements Ringer {
  Push(this._ref);

  final Ref _ref;
  final _subs = <StreamSubscription<Object?>>[];

  /// Firebase is in this build and answered.
  FirebaseMessaging? _fire;

  /// Whom this phone rings for, as last settled: a rider and their language, or
  /// '' for nobody. Null: it has to be settled.
  String? _told;

  /// This phone's address, once the shop has it, and the rider it rings for.
  ({String address, String rider})? _bell;

  /// The question was put since the app started.
  var _asked = false;

  /// One after the other: an address being dropped is not one to tell the shop.
  Future<void> _turn = Future.value();

  /// A phone without Google's services may never answer.
  static const _patience = Duration(seconds: 20);

  Future<void> start() async {
    try {
      final fire = _fire = await _ref.read(fireProvider)();
      _subs
        ..add(FirebaseMessaging.onMessage.listen(_came))
        ..add(FirebaseMessaging.onMessageOpenedApp.listen(_open))
        ..add(fire.onTokenRefresh.listen((now) => unawaited(_moved(now))));
      // The tap that started the app.
      final first = await fire.getInitialMessage();
      if (first != null) _open(first);
    } on Object {
      return;
    }
    unawaited(settle());
  }

  void close() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
  }

  /// A push with the app in front. The app says itself what changed in the bag,
  /// with the sound, as it does when it finds out by asking; only without an
  /// answer from the shop are the push's own words all there is.
  Future<void> _came(RemoteMessage push) async {
    await _ref.read(pictureProvider.notifier).refresh();
    if (!_ref.mounted || _ref.read(pictureProvider).online) return;
    final words = [
      push.notification?.title,
      push.notification?.body,
    ].nonNulls.where((w) => w.isNotEmpty).join('\n');
    if (words.isEmpty) return;
    unawaited(Phone.ring());
    _ref
        .read(toastProvider.notifier)
        .show(
          words,
          tone: ChipTone.info,
          actionLabel: _ref.read(wordsProvider)('tayar.push.open'),
          onAction: () => _open(push),
        );
  }

  /// Opens what a push is about.
  void _open(RemoteMessage push) {
    if (!_ref.mounted) return;
    unawaited(_ref.read(pictureProvider.notifier).refresh());
    _ref.read(routerProvider).go(placeOf(push.data));
  }

  /// Tells the shop where to ring whoever is connected now. With nobody, this
  /// phone's address at Firebase is dropped: a rider who left with no signal
  /// would be rung for here. What did not work is tried again when something
  /// changes, when the app is shown, and at every start.
  Future<void> settle() => _turn = _turn.then((_) => _settle());

  /// Firebase gave this phone another address.
  Future<void> _moved(String address) => _turn = _turn.then((_) {
    // The one just told, or one for nobody.
    if (address == _bell?.address || _told == '') return null;
    _told = _bell = null;
    return _settle();
  });

  Future<void> _settle() async {
    final fire = _fire;
    if (fire == null || !_ref.mounted) return;
    final Picture(:connected, :demo, :rider) = _ref.read(pictureProvider);
    final who = connected && !demo ? '$rider|${_ref.read(langProvider)}' : '';
    if (who == _told) return;
    _told = null;
    // In another language the shop still has the address.
    if (who.isEmpty || rider != _bell?.rider) _bell = null;
    try {
      if (who.isEmpty) {
        await fire.deleteToken().timeout(_patience);
        _told = who;
      } else if (_lets(await _ask(fire))) {
        final address = await fire.getToken().timeout(_patience);
        if (!_ref.mounted) return;
        await _ref.read(tayarCoreProvider).registerPush(address!);
        _bell = (address: address, rider: rider);
        _told = who;
      }
    } on TayarError catch (e) {
      // Refused for good, it is not worth asking again.
      if (!e.lost) _told = who;
    } on Object {
      // No signal, or an iPhone that Apple has not answered yet.
    }
    if (_ref.mounted) _ref.invalidate(ringsProvider);
  }

  /// The question is put once after a start. From then on the answer is looked
  /// at: the rider can change it in the phone's settings.
  Future<NotificationSettings> _ask(FirebaseMessaging fire) {
    if (_asked) return fire.getNotificationSettings();
    _asked = true;
    return fire.requestPermission();
  }

  static bool _lets(NotificationSettings s) =>
      s.authorizationStatus == AuthorizationStatus.authorized ||
      s.authorizationStatus == AuthorizationStatus.provisional;

  /// Allowed is not enough: without an address at the shop nothing rings here,
  /// and it is not the rider who can put that right.
  @override
  Future<bool?> rings() async {
    final now = await _fire?.getNotificationSettings();
    if (now == null) return null;
    if (!_lets(now)) return false;
    return _bell == null ? null : true;
  }

  @override
  Future<void> allow() async {
    final fire = _fire;
    if (fire == null) return;
    _asked = true;
    // Refused before, only the phone's settings can allow it now. Coming back
    // from there settles it.
    await (_lets(await fire.requestPermission())
        ? settle()
        : Geolocator.openAppSettings());
  }
}
