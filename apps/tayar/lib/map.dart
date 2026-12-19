import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:tayar/way.dart';

/// A place on the map. The one the rider is [heading] for is drawn in ink,
/// the other on paper.
typedef MapStop = ({String icon, LatLng at, bool heading});

/// The stops, and over them the [way] when the rider is on one.
typedef MapView =
    Widget Function(List<MapStop> stops, {bool interactive, Way? way});

/// Draws the map; null when this build has no Google Maps key, and then no
/// screen shows one (the iOS SDK crashes when a map is made without a key).
final mapViewProvider = Provider<MapView?>((_) => null);

/// What Google's web services want with each question, when the phone's side
/// says a key was built in.
Future<Map<String, String>?> loadMapKey() async {
  try {
    return await const MethodChannel(
      'tayar/maps',
    ).invokeMapMethod<String, String>('key');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// The free route service's key, when the build has one.
Future<String?> loadRoutesKey() async {
  try {
    return await const MethodChannel(
      'tayar/maps',
    ).invokeMethod<String>('routes');
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

Widget googleMap(List<MapStop> stops, {bool interactive = false, Way? way}) =>
    _StopsMap(stops, interactive: interactive, way: way);

/// Whether the camera keeps the rider and the stop in view; a finger on the
/// map lets go of it.
final followProvider = NotifierProvider.autoDispose<FollowNotifier, bool>(
  FollowNotifier.new,
);

class FollowNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  void follow({required bool on}) => state = on;
}

class _StopsMap extends ConsumerStatefulWidget {
  const _StopsMap(this.stops, {required this.interactive, this.way});

  final List<MapStop> stops;
  final bool interactive;
  final Way? way;

  @override
  ConsumerState<_StopsMap> createState() => _StopsMapState();
}

class _StopsMapState extends ConsumerState<_StopsMap> {
  GoogleMapController? _map;
  Size _size = Size.zero;

  CameraPosition get _camera => fitStops([
    for (final s in widget.stops) s.at,
    ...?widget.way?.line,
  ], _size);

  @override
  void didUpdateWidget(_StopsMap old) {
    super.didUpdateWidget(old);
    if (widget.way?.rider != old.way?.rider) _follow();
  }

  void _follow() {
    if (widget.way?.rider == null || !ref.read(followProvider)) return;
    unawaited(_map?.animateCamera(CameraUpdate.newCameraPosition(_camera)));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.way != null) {
      ref.listen(followProvider, (_, on) {
        if (on) _follow();
      });
    }
    final c = context.madarColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    BitmapDescriptor? pin(_Pin p) => ref.watch(_pinProvider(p)).value;
    final rider = widget.way?.rider;
    final arrow = rider == null
        ? null
        : pin((
            icon: null,
            fill: c.accent,
            ink: c.textOnAccent,
            ring: c.surface,
            ratio: ratio,
          ));
    final line = widget.way?.line ?? const <LatLng>[];
    final road = widget.way?.onRoad ?? false;
    return LayoutBuilder(
      builder: (_, box) {
        _size = box.biggest;
        return GoogleMap(
          // The colour scheme is set once, so a new theme is a new map.
          key: ValueKey(dark),
          initialCameraPosition: _camera,
          onMapCreated: (map) => _map = map,
          style: mapStyle(c, dark: dark),
          colorScheme: dark ? MapColorScheme.dark : MapColorScheme.light,
          compassEnabled: false,
          mapToolbarEnabled: false,
          zoomControlsEnabled: false,
          myLocationButtonEnabled: false,
          buildingsEnabled: false,
          tiltGesturesEnabled: false,
          rotateGesturesEnabled: false,
          scrollGesturesEnabled: widget.interactive,
          zoomGesturesEnabled: widget.interactive,
          polylines: {
            if (line.length > 1) ...[
              // A paper edge keeps the line clear of the streets under it.
              if (road)
                Polyline(
                  polylineId: const PolylineId('edge'),
                  points: line,
                  color: c.surface,
                  width: _px(9),
                  jointType: JointType.round,
                  startCap: Cap.roundCap,
                  endCap: Cap.roundCap,
                ),
              Polyline(
                polylineId: const PolylineId('way'),
                points: line,
                color: c.accent,
                width: _px(road ? 5 : 3),
                zIndex: 1,
                jointType: JointType.round,
                startCap: Cap.roundCap,
                endCap: Cap.roundCap,
                patterns: road
                    ? const []
                    : [PatternItem.dash(14), PatternItem.gap(10)],
              ),
            ],
          },
          markers: {
            for (final s in widget.stops)
              if (pin((
                    icon: s.icon,
                    fill: s.heading ? c.accent : c.surface,
                    ink: s.heading ? c.textOnAccent : c.textPrimary,
                    ring: s.heading ? c.surface : c.accent,
                    ratio: ratio,
                  ))
                  case final icon?)
                Marker(
                  markerId: MarkerId(s.icon),
                  position: s.at,
                  icon: icon,
                  zIndexInt: s.heading ? 2 : 1,
                  consumeTapEvents: true,
                ),
            if (rider != null && arrow != null)
              Marker(
                markerId: const MarkerId('rider'),
                position: rider.at,
                rotation: rider.bearing,
                anchor: const Offset(0.5, 0.5),
                flat: true,
                icon: arrow,
                zIndexInt: 3,
                consumeTapEvents: true,
              ),
          },
        );
      },
    );
  }

  /// Android measures lines in pixels, iOS in points.
  int _px(int width) => defaultTargetPlatform == TargetPlatform.android
      ? (width * MediaQuery.devicePixelRatioOf(context)).round()
      : width;
}

/// The camera that shows every stop with room for its pin.
CameraPosition fitStops(List<LatLng> at, Size size) {
  const tile = 256.0;
  // A pin stands 58 tall on its point; Google's name sits at the bottom.
  const above = 68.0;
  const below = 32.0;
  const beside = 36.0;
  const closest = 16.0;
  double x(LatLng p) => (p.longitude + 180) / 360;
  double y(LatLng p) {
    final s = math.sin(p.latitude * math.pi / 180);
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  final xs = at.map(x);
  final ys = at.map(y);
  final left = xs.reduce(math.min);
  final right = xs.reduce(math.max);
  final top = ys.reduce(math.min);
  final bottom = ys.reduce(math.max);
  double zoom(double room, double span) => span <= 0
      ? closest
      : math.log(math.max(room, tile / 8) / (tile * span)) / math.ln2;
  final z = math.min(
    closest,
    math.min(
      zoom(size.width - beside * 2, right - left),
      zoom(size.height - above - below, bottom - top),
    ),
  );
  // The camera looks a little north of the middle, which leaves the pins
  // the taller margin above them.
  final midY =
      (top + bottom) / 2 - (above - below) / 2 / (tile * math.pow(2, z));
  final lat =
      (2 * math.atan(math.exp((1 - 2 * midY) * math.pi)) - math.pi / 2) *
      180 /
      math.pi;
  return CameraPosition(
    target: LatLng(lat, (left + right) / 2 * 360 - 180),
    zoom: z,
  );
}

/// Ink on paper, from the kit's own colours: quiet land, clear roads, the
/// Nile easy to find. Shops' names are dropped; schools, mosques, hospitals
/// and parks stay, since that is how people give directions here.
String mapStyle(MadarColors c, {required bool dark}) {
  final land = dark ? c.surface : c.bg;
  final road = dark ? c.border : c.surface;
  final highway = dark ? Color.lerp(c.border, c.textMuted, 0.3)! : c.border;
  final water = dark ? c.chrome : Color.lerp(c.border, c.textMuted, 0.25)!;
  final park = Color.lerp(land, c.success, dark ? 0.12 : 0.10)!;
  String hex(Color color) =>
      '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  Map<String, Object> rule(
    String feature,
    String element,
    Map<String, Object> styler,
  ) => {
    'featureType': feature,
    'elementType': element,
    'stylers': [styler],
  };
  Map<String, Object> paint(String feature, String element, Color color) =>
      rule(feature, element, {'color': hex(color)});
  Map<String, Object> hide(String feature, String element) =>
      rule(feature, element, {'visibility': 'off'});
  return jsonEncode([
    paint('all', 'geometry', land),
    paint('all', 'labels.text.fill', c.textSecondary),
    paint('all', 'labels.text.stroke', land),
    hide('all', 'labels.icon'),
    hide('administrative.land_parcel', 'all'),
    // Governorate names run along the Nile and crowd the streets.
    hide('administrative.province', 'labels'),
    paint('administrative.neighborhood', 'labels.text.fill', c.textPrimary),
    paint('administrative.locality', 'labels.text.fill', c.textPrimary),
    hide('poi.business', 'all'),
    paint('poi', 'labels.text.fill', c.textMuted),
    paint('poi.park', 'geometry', park),
    paint('road', 'geometry.fill', road),
    paint('road', 'geometry.stroke', dark ? land : c.borderLight),
    paint('road.arterial', 'geometry.stroke', dark ? land : c.border),
    paint('road.highway', 'geometry.fill', highway),
    paint('road.highway', 'geometry.stroke', dark ? land : c.surface),
    paint('road.highway', 'labels.text.fill', c.textPrimary),
    hide('transit.line', 'all'),
    paint('transit.station', 'labels.text.fill', c.textMuted),
    paint('water', 'geometry', water),
    paint('water', 'labels.text.fill', c.textSecondary),
    paint('water', 'labels.text.stroke', water),
  ]);
}

/// No icon is the rider's own arrow.
typedef _Pin = ({
  String? icon,
  Color fill,
  Color ink,
  Color ring,
  double ratio,
});

final _pinProvider = FutureProvider.family<BitmapDescriptor, _Pin>(
  (_, pin) async => BitmapDescriptor.bytes(
    pin.icon == null
        ? await drawRider(
            fill: pin.fill,
            ink: pin.ink,
            ring: pin.ring,
            ratio: pin.ratio,
          )
        : await drawPin(
            icon: pin.icon!,
            fill: pin.fill,
            ink: pin.ink,
            ring: pin.ring,
            ratio: pin.ratio,
          ),
    imagePixelRatio: pin.ratio,
  ),
);

/// The rider from above: an arrow on a disc, pointing north. PNG bytes.
Future<Uint8List> drawRider({
  required Color fill,
  required Color ink,
  required Color ring,
  required double ratio,
}) => _png(const Size.square(40), ratio, (canvas) {
  const centre = Offset(20, 20);
  canvas
    ..drawCircle(centre, 18, Paint()..color = ring)
    ..drawCircle(centre, 15, Paint()..color = fill)
    ..drawPath(
      Path()
        ..moveTo(20, 10.5)
        ..lineTo(27, 27)
        ..lineTo(20, 23.5)
        ..lineTo(13, 27)
        ..close(),
      Paint()..color = ink,
    );
});

/// A round pin with the stop's glyph, its tip on the point. PNG bytes.
Future<Uint8List> drawPin({
  required String icon,
  required Color fill,
  required Color ink,
  required Color ring,
  required double ratio,
}) {
  const size = Size(48, 58);
  const centre = Offset(24, 24);
  const radius = 20.0;
  final shape = Path.combine(
    PathOperation.union,
    Path()..addOval(Rect.fromCircle(center: centre, radius: radius)),
    Path()
      ..moveTo(centre.dx - 9, centre.dy + 15)
      ..lineTo(centre.dx, size.height - 3)
      ..lineTo(centre.dx + 9, centre.dy + 15)
      ..close(),
  );
  return _png(size, ratio, (canvas) {
    canvas
      ..drawPath(shape, Paint()..color = fill)
      ..drawPath(
        shape,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2.5,
      );
    final glyph = madarIconCatalog[icon]!;
    final text = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(glyph.codePoint),
        style: TextStyle(
          fontFamily: glyph.fontFamily,
          package: glyph.fontPackage,
          fontSize: 22,
          height: 1,
          color: ink,
        ),
      ),
    )..layout();
    text
      ..paint(canvas, centre - Offset(text.width / 2, text.height / 2))
      ..dispose();
  });
}

Future<Uint8List> _png(
  Size size,
  double ratio,
  void Function(Canvas canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  draw(Canvas(recorder)..scale(ratio));
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (size.width * ratio).ceil(),
    (size.height * ratio).ceil(),
  );
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}
