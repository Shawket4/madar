import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' hide Line;
import 'package:tayar/core/tayar_core.dart' show Picture, Stop;
import 'package:tayar/map/ink.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/map/pins.dart';
import 'package:tayar/map/ride.dart';
import 'package:tayar/map/shapes.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/providers.dart';

/// What the map shows by itself. A finger on it takes over.
enum MapView {
  /// The rider, close, and what lies ahead of them.
  follow,

  /// All that is left of the way.
  whole,

  /// Wherever the finger left it.
  free,
}

class MapViewNotifier extends Notifier<MapView> {
  @override
  MapView build() => MapView.follow;

  void follow() => state = MapView.follow;
  void whole() => state = MapView.whole;
  void letGo() => state = MapView.free;
}

final NotifierProvider<MapViewNotifier, MapView> mapViewProvider =
    NotifierProvider.autoDispose<MapViewNotifier, MapView>(MapViewNotifier.new);

/// The style in the app's theme and language. The still pictures take it too.
// ignore: specify_nonobvious_property_types
final mapLookProvider = Provider.family<String, ({MapFiles files, bool dark})>(
  (ref, of) => mapStyle(
    MapInk(of.dark ? MadarColors.dark : MadarColors.light, dark: of.dark),
    tiles: of.files.tiles,
    glyphs: of.files.glyphs,
    lang: ref.watch(langProvider),
  ),
);

CameraPosition cameraOf(Look look) => CameraPosition(
  target: LatLng(look.centre.$1, look.centre.$2),
  zoom: look.zoom,
  bearing: look.up,
);

/// The map under a ride: the road ahead, the pins, and the rider gliding along.
class LiveMap extends ConsumerStatefulWidget {
  const LiveMap(this.orderId, {required this.files, super.key});

  final String orderId;
  final MapFiles files;

  @override
  ConsumerState<LiveMap> createState() => _LiveMapState();
}

class _LiveMapState extends ConsumerState<LiveMap>
    with SingleTickerProviderStateMixin {
  MapLibreMapController? _map;

  /// The style is up and holds the pictures: the map can be drawn on.
  var _ready = false;
  Size _size = Size.zero;

  /// The panel under the map grew or shrank: the rider is not where the camera
  /// left them.
  void _sized(Size size) {
    if (size == _size) return;
    _size = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _look();
    });
  }

  /// Runs while something on the map moves, and stops when nothing does.
  late final Ticker _ticker = createTicker(_tick);

  /// The ticker's clock, when the last reading came, and the last drawing.
  Duration _now = Duration.zero;
  Duration _read = Duration.zero;
  Duration _drawn = Duration.zero;
  static const _frame = Duration(milliseconds: 30);

  Here? _here;
  Glide? _glide;
  Spot? _shown;
  double _bearing = 0;

  /// The bearing at the top of the screen. It turns after the arrow, softly.
  double _up = 0;

  /// The road the map holds, and from where on.
  Line? _road;
  double _from = 0;

  /// The last drawing is still on its way to the map: a slow phone draws less
  /// often, and is never handed more than it can do.
  var _drawing = false;

  /// A long move of the camera is under way.
  var _flights = 0;

  /// Where the finger came down.
  Offset _finger = Offset.zero;

  Ride get _ride => ref.read(rideProvider(widget.orderId));
  Goal? get _goal => ref.read(goalProvider(widget.orderId));

  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: () => unawaited(_repaint()));
  }

  @override
  void dispose() {
    _life.dispose();
    _ticker.dispose();
    super.dispose();
  }

  /// Back from a call or from Google Maps, Android gives the map a new sheet to
  /// draw on, and MapLibre draws only when something moves: it would stay
  /// black. Setting this again makes it draw once.
  Future<void> _repaint() async {
    for (final wait in const [100, 400, 1000]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      if (!mounted) return;
      await _tell((map) => map.setSymbolPlacementTransitionsEnabled(false));
    }
  }

  // ── What came in ────────────────────────────────────────────

  void _rode(Ride ride) {
    final here = ride.here;
    if (here != null && here != _here && !_stands(here)) {
      _wake();
      final first = _here == null;
      _here = here;
      _glide = Glide(
        spot: here.spot,
        bearing: here.bearing,
        speed: here.speed,
        line: here.onRoad ? ride.road : null,
        at: ride.at,
        shown: _shown,
      );
      _read = _now;
      if (first) {
        _bearing = _up = here.bearing;
        _shown = here.spot;
        _look();
      }
    }
    if (!identical(ride.road, _road)) {
      _wake();
      if (ref.read(mapViewProvider) == MapView.whole) _look();
    }
  }

  /// The rider waits, and their readings wander about them: no reason to draw
  /// the map again every second at a red light.
  bool _stands(Here here) {
    final shown = _shown;
    return !_ticker.isActive &&
        shown != null &&
        here.speed == 0 &&
        metersBetween(shown, here.spot) < 2 &&
        turnBetween(_bearing, here.bearing).abs() < 2;
  }

  void _wake() {
    if (_ticker.isActive) return;
    _now = _read = Duration.zero;
    _drawn = -_frame;
    _ticker.start();
  }

  /// Turns the camera to what the view asks for, in one sweep.
  void _look() {
    if (!_ready) return;
    final shown = _shown;
    final goal = _goal;
    switch (ref.read(mapViewProvider)) {
      case MapView.free:
        return;
      case MapView.follow when shown != null:
        // To where the rider will be when it lands.
        final glide = _glide!;
        final then = glide.shown(_since + _sweep.inMilliseconds / 1000);
        _up = then.bearing;
        unawaited(_fly(closeLook(then.spot, _up, _size)));
      case MapView.follow || MapView.whole:
        unawaited(
          _fly(
            wholeLook([
              ?shown,
              ...?_ride.road?.ahead(_ride.at),
              ?goal?.spot,
              if (shown == null) ?_shop,
            ], _size),
          ),
        );
    }
  }

  Spot? get _shop => switch (ref.read(pictureProvider)) {
    Picture(shopLat: final lat?, shopLng: final lng?) => (lat, lng),
    _ => null,
  };

  static const _sweep = Duration(milliseconds: 600);

  Future<void> _fly(Look look) async {
    _flights++;
    await _tell(
      (map) => map.animateCamera(
        CameraUpdate.newCameraPosition(cameraOf(look)),
        duration: _sweep,
      ),
    );
    _flights--;
  }

  // ── Drawing ─────────────────────────────────────────────────

  double get _since => (_now - _read).inMicroseconds / 1e6;

  void _tick(Duration now) {
    final last = _drawn;
    _now = now;
    if (!_ready || _drawing || now - last < _frame) return;
    _drawn = now;
    final glide = _glide;
    if (glide == null) return _ticker.stop();
    final shown = glide.shown(_since);
    _shown = shown.spot;
    // Turns take a moment, whatever the frame rate.
    double turned(double from, double to, double slowness) {
      final time = (now - last).inMicroseconds / 1e6;
      return (from + turnBetween(from, to) * (1 - math.exp(-time / slowness))) %
          360;
    }

    _bearing = turned(_bearing, shown.bearing, .15);
    _up = turned(_up, _bearing, .35);
    _drawing = true;
    unawaited(_draw(glide).whenComplete(() => _drawing = false));
    if (glide.done(_since) &&
        turnBetween(_bearing, shown.bearing).abs() < 1 &&
        turnBetween(_up, _bearing).abs() < 1) {
      _ticker.stop();
    }
  }

  Future<void> _draw(Glide glide) async {
    final ride = _ride;
    final from = glide.line == null ? ride.at : glide.along(_since);
    // The arrow covers the last few metres of the line behind it.
    final roadMoved = !identical(ride.road, _road) || (from - _from).abs() > 4;
    if (roadMoved) {
      _road = ride.road;
      _from = from;
    }
    await _tell(
      (map) => Future.wait([
        map.setGeoJsonSource(MapPart.rider, riderShape(_shown!, _bearing)),
        if (roadMoved)
          map.setGeoJsonSource(MapPart.road, roadShape(_road, from)),
        if (_flights == 0 && ref.read(mapViewProvider) == MapView.follow)
          map.moveCamera(
            CameraUpdate.newCameraPosition(
              cameraOf(closeLook(_shown!, _up, _size)),
            ),
          ),
      ]),
    );
  }

  /// The map can go away in the middle of anything: then nothing is left to do.
  Future<void> _tell(
    Future<Object?> Function(MapLibreMapController) what,
  ) async {
    final map = _map;
    if (map == null || map.isDisposed) return;
    try {
      await what(map);
    } on PlatformException catch (e) {
      if (mounted) debugPrint('map: ${e.code} ${e.message}');
    }
  }

  // ── The map itself ──────────────────────────────────────────

  /// A new style, for a new theme or language, starts empty.
  Future<void> _styled() async {
    _ready = false;
    if (!mounted) return;
    final c = context.madarColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final (:heading, :other) = mapPinInks(c, MapInk(c, dark: dark).paper);
    final toShop = _goal?.shop ?? false;
    final pictures = {
      MapPart.arrow: await drawArrow(heading, ratio),
      MapPart.chevron: await drawChevron(heading, ratio),
      MapPart.stopPin: await drawPin('house', toShop ? other : heading, ratio),
      MapPart.shopPin: await drawPin(
        'storefront',
        toShop ? heading : other,
        ratio,
      ),
    };
    if (!mounted) return;
    await _tell(
      (map) => Future.wait([
        for (final MapEntry(:key, :value) in pictures.entries)
          map.addImage(key, value, false, ratio),
      ]),
    );
    await _pin();
    if (!mounted) return;
    _ready = true;
    // The road is drawn anew also when there is none now: the old one leads to
    // the old place.
    _from = double.negativeInfinity;
    _rode(_ride);
    _wake();
    _look();
  }

  Future<void> _pin() => _tell((map) {
    final stop = ref.read(stopProvider(widget.orderId));
    return map.setGeoJsonSource(
      MapPart.pins,
      pinShape(
        stop: switch (stop) {
          Stop(lat: final lat?, lng: final lng?) => (lat, lng),
          _ => null,
        },
        shop: _shop,
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(rideProvider(widget.orderId), (_, now) => _rode(now))
      ..listen(mapViewProvider, (_, _) {
        _look();
        _wake();
      })
      ..listen(goalProvider(widget.orderId), (_, _) => unawaited(_styled()));
    final dark = Theme.of(context).brightness == Brightness.dark;
    final goal = _goal;
    return LayoutBuilder(
      builder: (context, box) {
        _sized(box.biggest);
        return Listener(
          // A tap changes nothing; a finger that moves the map has it.
          onPointerDown: (e) => _finger = e.position,
          onPointerMove: (e) {
            if ((e.position - _finger).distance > kTouchSlop) {
              ref.read(mapViewProvider.notifier).letGo();
            }
          },
          child: MapLibreMap(
            styleString: ref.watch(
              mapLookProvider((files: widget.files, dark: dark)),
            ),
            initialCameraPosition: cameraOf(
              wholeLook([?goal?.spot, ?_shop], _size),
            ),
            onMapCreated: (map) => _map = map,
            onStyleLoadedCallback: () => unawaited(_styled()),
            // The rider's arrow is moved many times a second: faded in anew
            // each time it would flicker.
            symbolPlacementTransitionsEnabled: false,
            annotationOrder: const [],
            minMaxZoomPreference: const MinMaxZoomPreference(10, 19),
            compassEnabled: false,
            attributionEnabled: false,
            rotateGesturesEnabled: false,
            tiltGesturesEnabled: false,
            foregroundLoadColor: context.madarColors.bg,
          ),
        );
      },
    );
  }
}
