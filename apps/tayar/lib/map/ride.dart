/// One ride to one door, live while its map is open: the rider, the road, and
/// what is left of it.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/core/tayar_core.dart' show Stop, StopState, TayarError;
import 'package:tayar/map/way.dart';
import 'package:tayar/map/whereabouts.dart';
import 'package:tayar/providers.dart';

/// Where a bag goes now. The server draws the road to the same place.
typedef Goal = ({Spot spot, bool shop});

/// Whether that bag goes back to the shop: cancelled, or not taken at the door.
bool goesBack(Stop stop) => switch (stop.state) {
  StopState.cancelled || StopState.notDelivered => true,
  _ => false,
};

/// The customer's door, or the shop for a bag that goes back. Null when that
/// place is not known.
// ignore: specify_nonobvious_property_types
final goalProvider = Provider.autoDispose.family<Goal?, String>((ref, orderId) {
  final stop = ref.watch(stopProvider(orderId));
  if (stop == null) return null;
  final back = goesBack(stop);
  final (lat, lng) = back
      ? ref.watch(pictureProvider.select((p) => (p.shopLat, p.shopLng)))
      : (stop.lat, stop.lng);
  return lat == null || lng == null ? null : (spot: (lat, lng), shop: back);
});

/// The rider as the map draws them: on the road itself when they are on it.
typedef Here = ({Spot spot, double bearing, double speed, bool onRoad});

class Ride {
  const Ride({
    this.blind,
    this.here,
    this.road,
    this.at = 0,
    this.noRoad,
    this.there = false,
    this.beyond,
  });

  /// Why the rider cannot be read. What was known before stays.
  final Blind? blind;
  final Here? here;

  /// The road being followed: always a real one, never a straight line. The
  /// old one stays while another is asked for.
  final Line? road;

  /// How far along it the rider is, in metres.
  final double at;

  /// The last ask brought no road: what the core said, or that there was no
  /// signal.
  final ({bool lost, String words})? noRoad;
  final bool there;

  /// The road is done and the door is not here: this many metres are left, as
  /// a bird flies, through streets that are on no map.
  final double? beyond;

  double? get left => road == null ? null : road!.length - at;
}

/// The ride to one order's goal. It runs while something watches it.
// ignore: specify_nonobvious_property_types
final rideProvider = NotifierProvider.autoDispose
    .family<RideNotifier, Ride, String>(RideNotifier.new);

class RideNotifier extends Notifier<Ride> {
  RideNotifier(this.orderId);

  final String orderId;

  /// Without a reading for this long, the screen says so.
  static const patience = Duration(seconds: 20);

  /// The server is shared: questions are kept this far apart, and further when
  /// they bring nothing.
  static const askAgain = Duration(seconds: 5);
  static const askLater = Duration(seconds: 30);

  /// Nearer than this the rider is drawn on the road itself.
  static const _onRoad = 40.0;

  /// A reading that may be further off is used only when there is no better.
  static const _good = 50.0;

  /// The same question from the same place has the same answer: after one, they
  /// have to have been this far from there to ask another.
  static const _elsewhere = 50.0;

  Spot? _to;
  StreamSubscription<Fix>? _fixes;
  StreamSubscription<bool>? _switched;
  Timer? _waiting;
  var _starting = false;

  var _course = Course();
  Follower? _road;
  Fix? _last;
  DateTime? _lastGood;

  Timer? _rest;
  var _asking = false;
  var _wanted = false;
  var _failed = 0;

  /// Where the last answered question was asked, while they are still there.
  Spot? _answered;

  Whereabouts get _where => ref.read(whereaboutsProvider(orderId));

  @override
  Ride build() {
    ref.watch(whereaboutsProvider(orderId));
    _to = ref.watch(goalProvider(orderId))?.spot;
    _course = Course();
    _road = null;
    _last = null;
    _failed = 0;
    _answered = null;
    // The list came through again, so a road can: it need not wait its turn.
    ref.listen(pictureProvider.select((p) => p.online), (_, online) {
      if (!online || state.noRoad?.lost != true || _fixes == null) return;
      _rest?.cancel();
      _rest = null;
      _failed = 0;
      _want();
    });
    // GPS is for the rider who looks: none with the phone in the pocket.
    final life = AppLifecycleListener(onHide: _stop, onShow: _start);
    ref.onDispose(() {
      life.dispose();
      _stop();
    });
    scheduleMicrotask(_start);
    return const Ride();
  }

  /// Looks again, after a no or a phone with its location off.
  void retry() {
    _stop();
    unawaited(_start());
  }

  /// Opens the settings that put it right; coming back looks again by itself.
  void mend() {
    if (state.blind case final why?) unawaited(_where.mend(why));
  }

  void _stop() {
    unawaited(_fixes?.cancel());
    unawaited(_switched?.cancel());
    _fixes = null;
    _switched = null;
    _waiting?.cancel();
    _rest?.cancel();
    _rest = null;
    _wanted = false;
  }

  Future<void> _start() async {
    if (!ref.mounted || _to == null || _starting || _fixes != null) return;
    _starting = true;
    final where = _where;
    Blind? blind;
    try {
      blind = await where.ask();
    } on Exception {
      // The phone could not put the question now: the button asks again.
      blind = Blind.denied;
    }
    _starting = false;
    if (!ref.mounted) return;
    unawaited(_switched?.cancel());
    _switched = where.switched().listen((on) => on ? retry() : _blind(.off));
    if (blind != null) return _blind(blind);
    _see();
    _fixes = where.fixes().listen(_moved, onError: (_) => _blind(.off));
  }

  void _blind(Blind why) {
    _waiting?.cancel();
    if (why != .noFix) {
      unawaited(_fixes?.cancel());
      _fixes = null;
    }
    _set(blind: why);
  }

  void _see() {
    _waiting?.cancel();
    _waiting = Timer(patience, () => _blind(.noFix));
    if (state.blind != null) _set();
  }

  void _set({Blind? blind, ({bool lost, String words})? noRoad}) =>
      state = Ride(
        blind: blind,
        here: state.here,
        road: state.road,
        at: state.at,
        noRoad: noRoad ?? state.noRoad,
        there: state.there,
        beyond: state.beyond,
      );

  void _moved(Fix fix) {
    final good = fix.accuracy <= _good;
    final lastGood = _lastGood;
    if (fix.accuracy > 200 ||
        (!good && lastGood != null && fix.at.difference(lastGood) < patience)) {
      return;
    }
    if (good) _lastGood = fix.at;
    _see();
    _course.read(fix.spot, speed: fix.speed);
    _place(fix);
  }

  /// Puts the rider on the road they follow, or beside it.
  void _place(Fix fix) {
    final gap = _last == null
        ? 1
        : fix.at.difference(_last!.at).inMilliseconds / 1000;
    _last = fix;
    final course = _course.bearing;
    final line = _road?.line;
    final found = _road?.follow(
      fix.spot,
      // As far as a motorcycle goes in the time, and what the GPS adds.
      reach: 25 * gap.clamp(0, 30) + 15,
      heading: course,
    );
    final off = found == null || found.off > Follower.offRoad;
    final direct = metersBetween(fix.spot, _to!);
    // Before the first answer nobody knows how far the door is by road.
    final there =
        (found != null || _failed > 0) &&
        isThere(
          direct: direct,
          left: off ? null : line!.length - found.at,
          already: state.there,
        );
    // At its end, or past it and not going away: no road leads nearer.
    final done =
        found != null &&
        !there &&
        line!.length - found.at <= 25 &&
        direct <= metersBetween(line.points.last, _to!) + Follower.offRoad;
    final lost = found == null || (found.lost && !done);
    final asked = _answered;
    if (asked != null && metersBetween(asked, fix.spot) > _elsewhere) {
      _answered = null;
    }
    if (!lost) {
      _wanted = false;
    } else if (!there && _answered == null) {
      _want();
    }
    final way = found == null || found.off > _onRoad || line!.length == 0
        ? null
        : line.bearing(found.at);
    final onRoad =
        way != null && (course == null || turnBetween(course, way).abs() < 100);
    state = Ride(
      here: (
        spot: onRoad ? line!.spot(found!.at) : fix.spot,
        bearing: onRoad ? way : course ?? state.here?.bearing ?? 0,
        // Standing, a phone still reads a few centimetres a second.
        speed: fix.speed < .5 ? 0 : fix.speed,
        onRoad: onRoad,
      ),
      road: line,
      at: found?.at ?? 0,
      noRoad: lost ? state.noRoad : null,
      there: there,
      beyond: done ? direct : null,
    );
  }

  /// Wants a road from where the rider is: asked now, or as soon as it may be.
  /// Standing still is no reason not to ask again.
  void _want() {
    _wanted = true;
    if (!_asking && _rest == null) unawaited(_ask());
  }

  Future<void> _ask() async {
    final (from, to) = (_last!.spot, _to);
    _wanted = false;
    _asking = true;
    ({bool lost, String words})? no;
    Line? line;
    try {
      final road = await ref
          .read(tayarCoreProvider)
          .road(orderId, from.$1, from.$2);
      if (road.points.length > 1) line = Line(road.points);
    } on TayarError catch (e) {
      no = (lost: e.lost, words: e.words);
    }
    _asking = false;
    if (!ref.mounted) return;
    if (to != _to) {
      // The bag goes elsewhere now, and this road does not. The new place has
      // been read off the GPS already, or its first reading asks.
      if (_wanted && _last != null) unawaited(_ask());
      return;
    }
    _failed = line == null ? _failed + 1 : 0;
    _answered = line == null ? null : from;
    _rest = Timer(_failed > 3 ? askLater : askAgain, () {
      _rest = null;
      if (_wanted && _fixes != null) unawaited(_ask());
    });
    if (line == null) {
      _wanted = true;
      return _set(blind: state.blind, noRoad: no ?? (lost: false, words: ''));
    }
    _road = Follower(line);
    _place(_last!);
  }
}
