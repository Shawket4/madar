/// Following a road: where on it the rider is, what is left, and how the arrow
/// moves between two readings of the GPS. Arithmetic only: no phone, no
/// network, and no clock of its own.
library;

import 'dart:math' as math;

/// A place on the ground, in degrees.
typedef Spot = (double lat, double lng);

/// Metres in one degree of latitude.
const _degree = 111195.0;

/// A line packed by Google's algorithm, five decimals: what the server sends.
List<Spot> unpackLine(String packed) {
  final spots = <Spot>[];
  var i = 0;
  var lat = 0;
  var lng = 0;
  int next() {
    var bits = 0;
    var shift = 0;
    int b;
    do {
      b = packed.codeUnitAt(i++) - 63;
      bits |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    return bits.isOdd ? ~(bits >> 1) : bits >> 1;
  }

  while (i < packed.length) {
    lat += next();
    lng += next();
    spots.add((lat / 1e5, lng / 1e5));
  }
  return spots;
}

/// East and north of [from], in metres. Streets are short enough to treat the
/// ground as flat.
(double, double) _offset(Spot from, Spot to) => (
  (to.$2 - from.$2) * _degree * math.cos(from.$1 * math.pi / 180),
  (to.$1 - from.$1) * _degree,
);

double metersBetween(Spot a, Spot b) {
  final (x, y) = _offset(a, b);
  return math.sqrt(x * x + y * y);
}

/// 0 is north, 90 is east.
double bearingBetween(Spot a, Spot b) {
  final (x, y) = _offset(a, b);
  return (math.atan2(x, y) * 180 / math.pi) % 360;
}

/// The place [east] and [north] metres from [from].
Spot shifted(Spot from, double east, double north) => (
  from.$1 + north / _degree,
  from.$2 + east / (_degree * math.cos(from.$1 * math.pi / 180)),
);

/// The place [meters] from [from], going [bearing].
Spot towards(Spot from, double bearing, double meters) {
  final r = bearing * math.pi / 180;
  return shifted(from, math.sin(r) * meters, math.cos(r) * meters);
}

/// How far to turn from one bearing to another, the short way round: -180 to
/// 180, right is more.
double turnBetween(double from, double to) => (to - from + 540) % 360 - 180;

/// A road with its metres counted from the start.
class Line {
  Line(this.points)
    : assert(points.length > 1, 'a road has two ends'),
      _along = _count(points);

  final List<Spot> points;
  final List<double> _along;

  double get length => _along.last;

  static List<double> _count(List<Spot> points) {
    final along = <double>[0];
    for (var i = 1; i < points.length; i++) {
      along.add(along.last + metersBetween(points[i - 1], points[i]));
    }
    return along;
  }

  /// The piece of road [at] metres from the start is on.
  int _piece(double at) {
    var low = 0;
    var high = points.length - 2;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (_along[mid] <= at) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  /// The place [at] metres from the start.
  Spot spot(double at) {
    final i = _piece(at);
    final long = _along[i + 1] - _along[i];
    final t = long == 0 ? 0.0 : ((at - _along[i]) / long).clamp(0.0, 1.0);
    final (a, b) = (points[i], points[i + 1]);
    return (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
  }

  /// Which way the road goes there. Taken over a few metres, so that a kink
  /// in the drawing does not spin the arrow.
  double bearing(double at) {
    final to = math.min(at + 12, length);
    final from = math.min(at, math.max(0, to - 12)).toDouble();
    return bearingBetween(spot(from), spot(to));
  }

  /// What is left of the road from [at], starting exactly there.
  List<Spot> ahead(double at) => [
    spot(at),
    if (at < length) ...points.skip(_piece(at) + 1),
  ];

  /// The place on the road between [from] and [to] that fits [spot] best:
  /// the nearest, and [cost] can count more than the distance. Null when that
  /// part of the road has nothing in it.
  ///
  /// Asked for by a rider who stands at the door, a road can have two ends and
  /// no length: then there is one place.
  ({double at, double off})? fit(
    Spot spot, {
    double from = 0,
    double to = double.infinity,
    double Function(double at, double bearing)? cost,
  }) {
    if (length == 0) return (at: 0, off: metersBetween(spot, points.first));
    ({double at, double off})? best;
    var least = double.infinity;
    for (
      var i = _piece(math.max(0, from));
      i < points.length - 1 && _along[i] <= to;
      i++
    ) {
      final (ax, ay) = _offset(spot, points[i]);
      final (bx, by) = _offset(spot, points[i + 1]);
      final (dx, dy) = (bx - ax, by - ay);
      final long = _along[i + 1] - _along[i];
      if (long == 0) continue;
      final t = (-(ax * dx + ay * dy) / (dx * dx + dy * dy)).clamp(
        ((from - _along[i]) / long).clamp(0.0, 1.0),
        ((to - _along[i]) / long).clamp(0.0, 1.0),
      );
      final (x, y) = (ax + dx * t, ay + dy * t);
      final off = math.sqrt(x * x + y * y);
      final at = _along[i] + long * t;
      final sum =
          off + (cost?.call(at, math.atan2(dx, dy) * 180 / math.pi) ?? 0);
      if (sum < least) {
        least = sum;
        best = (at: at, off: off);
      }
    }
    return best;
  }
}

/// Which way the rider goes, read off the last metres they went. Not off the
/// phone's own heading: at a walking pace many phones make one up, and it
/// would turn the arrow, and the road under it, the wrong way.
class Course {
  /// Null until they have gone a few metres.
  double? bearing;
  Spot? _from;
  var _tellsSpeed = false;

  /// [speed] in metres a second. Some phones do not know it and say 0; one that
  /// does says when the rider stands, and then the readings only wander.
  void read(Spot spot, {double speed = 0}) {
    _tellsSpeed |= speed > 0;
    final from = _from ??= spot;
    if (_tellsSpeed && speed < 1) return;
    if (metersBetween(from, spot) < 15) return;
    bearing = bearingBetween(from, spot);
    _from = spot;
  }
}

/// Where the rider is on the road.
typedef OnRoad = ({double at, double off, bool lost});

/// Keeps the rider's place on a road.
///
/// An avenue's two directions are ten metres apart, and a road that turns back
/// passes beside itself: the nearest point alone would throw the rider from
/// one side to the other. So the place is looked for around the last one, and
/// on the whole road only when it is not there.
class Follower {
  Follower(this.line);

  final Line line;
  double _at = 0;
  double _farthest = 0;

  /// Looked at behind and ahead of the last place.
  static const _behind = 60.0;
  static const _ahead = 250.0;

  /// Further than this from the road, they took another one.
  static const offRoad = 70.0;

  /// The rider is read at [spot]. [reach] is how far they can have gone since
  /// the last reading: a longer jump along the road needs a better reason.
  /// [heading] when it is known: the way back beside the road goes against it.
  OnRoad follow(Spot spot, {double reach = 40, double? heading}) {
    double against(double bearing) =>
        heading != null && turnBetween(heading, bearing).abs() > 100 ? 40 : 0;
    var place = line.fit(
      spot,
      from: _at - _behind,
      to: _at + math.max(_ahead, reach),
      cost: (at, bearing) =>
          math.max(0, (at - _at).abs() - reach) * 0.15 + against(bearing),
    )!;
    if (place.off > offRoad) {
      // A short cut, or a road that comes past here further on.
      final all = line.fit(spot, cost: (_, bearing) => against(bearing))!;
      if (all.off < offRoad / 2) place = all;
    }
    if (place.off <= offRoad) {
      _at = place.at;
      _farthest = math.max(_farthest, _at);
    }
    return (
      at: _at,
      off: place.off,
      // Riding back along the road is another road too.
      lost: place.off > offRoad || _at < _farthest - _behind,
    );
  }
}

/// The arrow between two readings: it keeps the speed it was read at, and what
/// it was wrong by melts away within a second. It neither jumps nor lags.
class Glide {
  Glide({
    required this.spot,
    required this.bearing,
    this.speed = 0,
    this.line,
    this.at = 0,
    Spot? shown,
  }) : _wrong = shown == null || metersBetween(shown, spot) > 150
           ? (0, 0)
           : _offset(spot, shown);

  /// Where the rider was read, on the road when they are on one.
  final Spot spot;
  final double bearing;

  /// Metres a second.
  final double speed;

  /// The road they are on, and how far along it.
  final Line? line;
  final double at;

  /// The arrow's place then, from [spot].
  final (double, double) _wrong;

  /// With no new reading the arrow stops guessing after this.
  static const _guess = 2.0;

  /// How far along the road the arrow is, [seconds] after the reading.
  double along(double seconds) => math.min(
    at + speed * math.min(seconds, _guess),
    line?.length ?? double.infinity,
  );

  ({Spot spot, double bearing}) shown(double seconds) {
    final on = line;
    final there = on == null
        ? towards(spot, bearing, speed * math.min(seconds, _guess))
        : on.spot(along(seconds));
    final left = 1 - math.min(seconds, 1.0);
    return (
      spot: shifted(there, _wrong.$1 * left, _wrong.$2 * left),
      bearing: on == null ? bearing : on.bearing(along(seconds)),
    );
  }

  /// Nothing moves any more.
  bool done(double seconds) =>
      seconds >= _guess || (seconds >= 1 && speed == 0);
}

/// They are at the stop: near it, and with no more than a last bit of road to
/// it. The door alone is not enough: across the avenue it can be a kilometre
/// away. Nor is the end of the road: in a compound whose streets nobody has
/// drawn it ends at the nearest one, and the door can be far inside. [left] is
/// null when there is no road to go by. Once there, a few steps away change
/// nothing.
bool isThere({
  required double direct,
  required double? left,
  bool already = false,
}) {
  final near = already ? 80 : 40;
  if (left == null) return direct <= near;
  if (left <= (already ? 60 : 25)) return direct <= (already ? 130 : 100);
  return direct <= near && left <= (already ? 200 : 100);
}
