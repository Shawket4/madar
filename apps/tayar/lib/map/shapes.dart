/// What the map is given to draw, and where it looks from. Arithmetic only.
library;

import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:tayar/map/ink.dart';
import 'package:tayar/map/way.dart';

typedef Shape = Map<String, dynamic>;

/// Where the map looks from, and the bearing at the top of the screen.
typedef Look = ({Spot centre, double zoom, double up});

/// Close enough to see the next turn: 100 metres are as wide as a thumb is
/// long.
const closeZoom = 17.0;

/// Nothing is shown from nearer than this unless the rider's finger asks.
const _wholeZoom = 16.0;

/// Marks that say which way the road goes stand this far apart, up close.
const _markEvery = 32.0;

Shape _feature(String type, Object at, [Map<String, Object> says = const {}]) =>
    {
      'type': 'Feature',
      'properties': says,
      'geometry': {'type': type, 'coordinates': at},
    };

List<double> _place(Spot s) => [s.$2, s.$1];

Shape _all(List<Shape> features) => {
  'type': 'FeatureCollection',
  'features': features,
};

/// The road from [at] on, and the marks along it. The marks are measured from
/// the road's end, so they stand still while the rider passes them.
Shape roadShape(Line? road, double at) => _all([
  if (road != null && road.length - at > 1) ...[
    _feature('LineString', [for (final s in road.ahead(at)) _place(s)]),
    for (var n = 1; road.length - n * _markEvery > at; n++)
      _feature('Point', _place(road.spot(road.length - n * _markEvery)), {
        'bearing': road.bearing(road.length - n * _markEvery - 6),
        'from': _markFrom(n),
      }),
  ],
]);

/// Every mark shows up close, every second one a step further out, and so on.
int _markFrom(int n) {
  var from = closeZoom.toInt();
  for (var k = n; k.isEven && from > 11; k ~/= 2) {
    from--;
  }
  return from;
}

Shape pinShape({Spot? stop, Spot? shop}) => _all([
  if (shop != null) _feature('Point', _place(shop), {'pin': MapPart.shopPin}),
  if (stop != null) _feature('Point', _place(stop), {'pin': MapPart.stopPin}),
]);

Shape riderShape(Spot at, double bearing) =>
    _feature('Point', _place(at), {'bearing': bearing});

/// Metres in one point of the screen.
double metersPerPoint(double lat, double zoom) =>
    78271.517 * math.cos(lat * math.pi / 180) / math.pow(2, zoom);

/// Behind the rider, going their way: they stand low on the screen, so most of
/// it is what lies ahead.
Look closeLook(Spot rider, double up, Size size) => (
  centre: towards(
    rider,
    up,
    size.height * .22 * metersPerPoint(rider.$1, closeZoom),
  ),
  zoom: closeZoom,
  up: up,
);

/// All of [spots], north up, with room for a pin above each.
Look wholeLook(List<Spot> spots, Size size) {
  const tile = 512.0;
  const above = 76.0;
  const below = 28.0;
  const beside = 40.0;
  double x(Spot s) => (s.$2 + 180) / 360;
  double y(Spot s) {
    final n = math.sin(s.$1 * math.pi / 180);
    return .5 - math.log((1 + n) / (1 - n)) / (4 * math.pi);
  }

  final xs = spots.map(x);
  final ys = spots.map(y);
  final (left, right) = (xs.reduce(math.min), xs.reduce(math.max));
  final (top, bottom) = (ys.reduce(math.min), ys.reduce(math.max));
  double fits(double room, double span) => span <= 0
      ? _wholeZoom
      : math.log(math.max(room, 40) / (tile * span)) / math.ln2;
  final zoom = [
    _wholeZoom,
    fits(size.width - beside * 2, right - left),
    fits(size.height - above - below, bottom - top),
  ].reduce(math.min);
  final midY =
      (top + bottom) / 2 - (above - below) / 2 / (tile * math.pow(2, zoom));
  final lat =
      (2 * math.atan(math.exp((1 - 2 * midY) * math.pi)) - math.pi / 2) *
      180 /
      math.pi;
  return (centre: (lat, (left + right) / 2 * 360 - 180), zoom: zoom, up: 0);
}
