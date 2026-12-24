/// The map without a phone: a sheet that notes down what it is told to draw, a
/// GPS the test holds in its hand, and a shop with streets around it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl_platform_interface/maplibre_gl_platform_interface.dart'
    hide Line;
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/map/whereabouts.dart';

import 'fake/fake_tayar.dart';

/// Every map on the screen now, and those that went.
class Sheet extends MapLibrePlatform {
  Sheet() {
    all.add(this);
  }

  static final List<Sheet> all = [];

  static Iterable<Sheet> get alive => all.where((p) => p.up);

  /// The one map there is.
  static Sheet get only => alive.single;

  /// Puts paper where the native map would be, for this test.
  static void lay() {
    all.clear();
    final before = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = Sheet.new;
    addTearDown(() => MapLibrePlatform.createInstance = before);
  }

  bool up = false;
  late String style;
  final sources = <String, Map<String, dynamic>>{};
  final images = <String>{};

  /// How often the pins were put in: the last thing before a big map is ridden
  /// on.
  int pinned = 0;

  /// The big map has its pictures and its pins; a small one needs none.
  bool get set => !_gestures || pinned > 0;
  bool _gestures = true;

  /// The last place the camera was sent, and how.
  CameraPosition? camera;
  int flights = 0;
  int moves = 0;

  /// How often it was made to draw itself with nothing new to show.
  int redrawn = 0;

  List<Map<String, dynamic>> features(String source) =>
      ((sources[source]?['features'] as List?) ?? const []).cast();

  /// The line on the map now, as places.
  List<Spot> get line => [
    for (final f in features('road'))
      if ((f['geometry'] as Map)['type'] == 'LineString')
        for (final p in ((f['geometry'] as Map)['coordinates'] as List))
          ((p as List)[1] as double, p[0] as double),
  ];

  Spot? get rider {
    final at = (sources['rider']?['geometry'] as Map?)?['coordinates'] as List?;
    return at == null ? null : (at[1] as double, at[0] as double);
  }

  double? get riderBearing =>
      (sources['rider']?['properties'] as Map?)?['bearing'] as double?;

  Set<String> get pins => {
    for (final f in features('pins')) (f['properties'] as Map)['pin'] as String,
  };

  void _look(CameraUpdate to) {
    final json = to.toJson() as List;
    expect(json.first, 'newCameraPosition');
    camera = CameraPosition.fromMap(json[1]);
  }

  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) {
    style = creationParams['styleString'] as String;
    _gestures = creationParams['dragEnabled'] as bool? ?? true;
    return _Laid(
      onUp: () {
        up = true;
        onPlatformViewCreated(0);
        scheduleMicrotask(() => onMapStyleLoadedPlatform(null));
      },
    );
  }

  @override
  Future<void> initPlatform(int id) async {}

  @override
  void dispose() {
    up = false;
    super.dispose();
  }

  @override
  Future<CameraPosition?> updateMapOptions(Map<String, dynamic> update) async {
    if (update.containsKey('symbolPlacementTransitionsEnabled')) redrawn++;
    if (update['styleString'] case final String s) {
      style = s;
      sources.clear();
      images.clear();
      scheduleMicrotask(() => onMapStyleLoadedPlatform(null));
    }
    return camera;
  }

  @override
  Future<bool?> moveCamera(CameraUpdate cameraUpdate) async {
    moves++;
    _look(cameraUpdate);
    return true;
  }

  @override
  Future<bool?> animateCamera(
    CameraUpdate cameraUpdate, {
    Duration? duration,
  }) async {
    flights++;
    await Future<void>.delayed(duration ?? Duration.zero);
    _look(cameraUpdate);
    return true;
  }

  @override
  Future<void> addImage(
    String name,
    Uint8List bytes, [
    bool sdf = false,
    double? pixelRatio,
  ]) async => images.add(name);

  @override
  Future<void> setGeoJsonSource(
    String sourceId,
    Map<String, dynamic> geojson,
  ) async {
    sources[sourceId] = geojson;
    if (sourceId == 'pins') pinned++;
  }

  @override
  Future<Uint8List> takeSnapshot({int? width, int? height}) async => _dot;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Laid extends StatefulWidget {
  const _Laid({required this.onUp});

  final VoidCallback onUp;

  @override
  State<_Laid> createState() => _LaidState();
}

class _LaidState extends State<_Laid> {
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(widget.onUp);
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFFB4BDC1), child: SizedBox.expand());
}

/// A picture of one point.
final _dot = Uint8List.fromList(const [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, //
  0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84,
  120, 156, 99, 248, 207, 192, 240, 31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0,
  0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
]);

/// The phone's GPS, in the test's hand.
class HeldGps implements Whereabouts {
  Blind? blind;

  /// The phone cannot even put the question.
  bool mute = false;
  int asked = 0;
  final mended = <Blind>[];
  StreamController<Fix>? _fixes;
  final _switch = StreamController<bool>.broadcast();
  var _now = DateTime.utc(2026, 12, 24, 18);

  /// Being read, right now.
  bool get on => _fixes?.hasListener ?? false;

  /// One reading, a second after the last one unless told otherwise.
  void at(Spot spot, {double accuracy = 6, double speed = 9, int after = 1}) {
    _now = _now.add(Duration(seconds: after));
    _fixes!.add((spot: spot, accuracy: accuracy, speed: speed, at: _now));
  }

  /// The location switch of the phone, from its shade.
  void flip({required bool on}) {
    blind = on ? null : Blind.off;
    _switch.add(on);
  }

  @override
  Future<Blind?> ask() async {
    asked++;
    if (mute) throw Exception('no activity');
    return blind;
  }

  @override
  Stream<Fix> fixes() => (_fixes = StreamController<Fix>()).stream;

  @override
  Stream<bool> switched() => _switch.stream;

  @override
  Future<void> mend(Blind why) async => mended.add(why);
}

/// Made-up streets: a road north, then east to the door, with the shop at its
/// start.
const shopAt = (29.970, 30.940);
const corner = (29.975, 30.940);
const doorAt = (29.975, 30.945);

/// A shop with one order, and a road the test can take away.
class RideCore extends FakeTayar {
  RideCore({
    super.lang,
    super.connected,
    this.stop = doorAt,
    this.state = StopState.toDo,
  });

  Spot? stop;
  Spot? shop = shopAt;
  StopState state;
  bool gone = false;
  bool paid = false;

  /// What the server answers, and what it was asked.
  List<Spot>? way = const [shopAt, corner, doorAt];
  bool signal = true;
  final roadsAsked = <Spot>[];

  /// The answer to a question already put waits for this.
  Completer<void>? thinking;

  @override
  Picture picture() => Picture(
    connected: connected,
    online: signal,
    rider: 'Karim',
    shop: 'Made-up Café · October',
    shopLat: shop?.$1,
    shopLng: shop?.$2,
    mapPath: mapPath,
    stops: [
      if (!gone)
        Stop(
          id: 'one',
          number: 'D42',
          state: state,
          totalMinor: 24000,
          collectMinor: paid ? 0 : 24000,
          collectLabel: paid ? money(0) : money(24000),
          paid: paid,
          name: 'Salma Hany',
          phone: '01001234567',
          address:
              'Building 14, Abdel Hakim Haggag Street, Neighborhood 1, floor 3, flat 8',
          lat: stop?.$1,
          lng: stop?.$2,
          leftAt: '7:58 PM',
          word: switch (state) {
            StopState.notDelivered => const DoorWord(
              delivered: false,
              reason: 'refused',
            ),
            StopState.delivered => const DoorWord(
              delivered: true,
              method: 'cash',
              methodLabel: 'Cash',
            ),
            _ => null,
          },
        ),
    ],
  );

  /// The branch's map, fetched or refused.
  @override
  Future<void> fetchMap() async {
    await super.fetchMap();
    if (!signal) throw const TayarError('No signal', lost: true);
  }

  @override
  Future<Road> road(String orderId, double lat, double lng) async {
    roadsAsked.add((lat, lng));
    if (!signal) throw const TayarError('No signal', lost: true);
    final points = way;
    await thinking?.future;
    if (points == null) throw const TayarError('No road to this address');
    return (points: points, meters: 0.0, seconds: 0.0);
  }
}

/// A map of all of them.
const files = MapFiles(
  tiles: 'file:///map.pmtiles',
  glyphs: 'file:///glyphs',
  southWest: (29.90, 30.90),
  northEast: (30.00, 31.00),
);
