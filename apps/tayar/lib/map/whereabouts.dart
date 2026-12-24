/// Where the rider is, as the phone reads it. Asked only while a map is open.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:tayar/core/tayar_core.dart' show TayarCore;
import 'package:tayar/map/way.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/providers.dart';

/// Why the rider is not on the map.
enum Blind {
  /// Location is switched off on the phone.
  off,

  /// The rider said no, and can be asked again.
  denied,

  /// The phone does not ask any more: only its settings can allow it.
  blocked,

  /// Only the area is allowed: the arrow would be streets away.
  rough,

  /// No satellites: a garage, a basement.
  noFix,
}

/// One reading of the GPS.
typedef Fix = ({
  Spot spot,

  /// Metres it may be wrong by.
  double accuracy,

  /// Metres a second; 0 as well when the phone does not say.
  double speed,
  DateTime at,
});

abstract interface class Whereabouts {
  /// Asks the phone, and the rider when they were never asked. Null: it may be
  /// read.
  Future<Blind?> ask();

  Stream<Fix> fixes();

  /// The phone's location was switched on or off.
  Stream<bool> switched();

  /// Opens the page of the phone's settings that puts [why] right.
  Future<void> mend(Blind why);
}

/// The phone's own GPS. In the demo the rider rides by themselves.
// ignore: specify_nonobvious_property_types
final whereaboutsProvider = Provider.autoDispose.family<Whereabouts, String>((
  ref,
  orderId,
) {
  final demo = ref.watch(pictureProvider.select((p) => p.demo));
  return demo
      ? DemoRide(ref.watch(tayarCoreProvider), orderId)
      : const PhoneWhereabouts();
});

/// [fixes], with the screen lit for as long as they are read.
Stream<Fix> _lit(Stream<Fix> fixes) async* {
  unawaited(Phone.awake(on: true));
  try {
    yield* fixes;
  } finally {
    unawaited(Phone.awake(on: false));
  }
}

class PhoneWhereabouts implements Whereabouts {
  const PhoneWhereabouts();

  @override
  Future<Blind?> ask() async {
    if (!await Geolocator.isLocationServiceEnabled()) return Blind.off;
    var allowed = await Geolocator.checkPermission();
    if (allowed == LocationPermission.denied) {
      allowed = await Geolocator.requestPermission();
    }
    return switch (allowed) {
      LocationPermission.deniedForever => Blind.blocked,
      LocationPermission.always || LocationPermission.whileInUse =>
        await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced
            ? Blind.rough
            : null,
      _ => Blind.denied,
    };
  }

  @override
  Stream<Fix> fixes() => _lit(
    Geolocator.getPositionStream(
      locationSettings: Platform.isAndroid
          ? AndroidSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              // Left alone, Android gives a reading every five seconds.
              intervalDuration: const Duration(seconds: 1),
            )
          : AppleSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              activityType: ActivityType.automotiveNavigation,
              allowBackgroundLocationUpdates: false,
            ),
    ).map(
      (p) => (
        spot: (p.latitude, p.longitude),
        accuracy: p.accuracy,
        // An iPhone says -1 when it does not know.
        speed: p.speed > 0 ? p.speed : 0,
        at: p.timestamp,
      ),
    ),
  );

  @override
  Stream<bool> switched() => Geolocator.getServiceStatusStream().map(
    (s) => s == ServiceStatus.enabled,
  );

  @override
  Future<void> mend(Blind why) => why == Blind.off
      ? Geolocator.openLocationSettings()
      : Geolocator.openAppSettings();
}

/// The demo's rider goes along the order's own road, from the shop to the door.
class DemoRide implements Whereabouts {
  const DemoRide(this._core, this._orderId);

  final TayarCore _core;
  final String _orderId;

  static const _speed = 11.0;

  @override
  Future<Blind?> ask() async => null;

  @override
  Stream<Fix> fixes() => _lit(_ridden());

  Stream<Fix> _ridden() async* {
    final Line road;
    try {
      road = Line((await _core.road(_orderId, 0, 0)).points);
    } on Exception {
      return;
    }
    final start = DateTime.now();
    var gone = 0.0;
    while (true) {
      yield (
        spot: road.spot(gone),
        accuracy: 4,
        speed: gone < road.length ? _speed : 0,
        at: start.add(Duration(milliseconds: (gone / _speed * 1000).round())),
      );
      if (gone >= road.length) return;
      await Future<void>.delayed(const Duration(seconds: 1));
      gone = gone + _speed > road.length ? road.length : gone + _speed;
    }
  }

  @override
  Stream<bool> switched() => const Stream.empty();

  @override
  Future<void> mend(Blind why) async {}
}
