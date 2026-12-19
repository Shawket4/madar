import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/state/providers.dart';

/// Why the rider is not on the map. The screens hold the words (`nav.<name>`).
enum WayProblem {
  /// Location is switched off on the phone.
  locationOff,

  /// The rider said no; they can be asked again.
  locationDenied,

  /// The phone no longer asks; only its settings can allow it.
  locationBlocked,

  /// The phone has no fix yet.
  noFix,
}

typedef Fix = ({LatLng at, double bearing});

/// Where the rider is. The phone's GPS; tests give their own.
abstract interface class Whereabouts {
  /// Null once the rider's location may be read.
  Future<WayProblem?> ask();

  Stream<Fix> fixes();
}

final whereaboutsProvider = Provider<Whereabouts>((_) => PhoneWhereabouts());

/// Opens the phone's own settings for this app.
final openPhoneSettingsProvider = Provider<Future<bool> Function()>(
  (_) => Geolocator.openAppSettings,
);

/// The road between two points; null when there is none to give.
typedef Roads = Future<Road?> Function(LatLng from, LatLng to);

final roadsProvider = Provider<Roads>(
  (_) =>
      (_, _) async => null,
);

/// Who to thank for the road, when the service asks for its name on screen.
final roadsCreditProvider = Provider<String?>((_) => null);

/// A road as the service drew it, with the time it takes end to end.
class Road {
  Road(this.points, this.time)
    : meters = _length(points),
      assert(points.length > 1, 'a road has two ends');

  final List<LatLng> points;
  final Duration time;
  final double meters;

  /// The point of the road nearest to [p], and what is left from there.
  ({LatLng at, double off, double bearing, List<LatLng> ahead}) from(LatLng p) {
    var best = (at: points.first, off: double.infinity, i: 0);
    for (var i = 0; i < points.length - 1; i++) {
      final at = _nearest(p, points[i], points[i + 1]);
      final off = metersBetween(p, at);
      if (off < best.off) best = (at: at, off: off, i: i);
    }
    return (
      at: best.at,
      off: best.off,
      bearing: Geolocator.bearingBetween(
        points[best.i].latitude,
        points[best.i].longitude,
        points[best.i + 1].latitude,
        points[best.i + 1].longitude,
      ),
      ahead: [best.at, ...points.skip(best.i + 1)],
    );
  }
}

double metersBetween(LatLng a, LatLng b) => Geolocator.distanceBetween(
  a.latitude,
  a.longitude,
  b.latitude,
  b.longitude,
);

double _length(List<LatLng> points) {
  var sum = 0.0;
  for (var i = 1; i < points.length; i++) {
    sum += metersBetween(points[i - 1], points[i]);
  }
  return sum;
}

/// Streets are short enough to treat the ground as flat.
LatLng _nearest(LatLng p, LatLng a, LatLng b) {
  final squeeze = math.cos(a.latitude * math.pi / 180);
  final dx = (b.longitude - a.longitude) * squeeze;
  final dy = b.latitude - a.latitude;
  final long = dx * dx + dy * dy;
  if (long == 0) return a;
  final t =
      (((p.longitude - a.longitude) * squeeze * dx +
                  (p.latitude - a.latitude) * dy) /
              long)
          .clamp(0.0, 1.0);
  return LatLng(
    a.latitude + dy * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );
}

/// Google's packed line (the Encoded Polyline Algorithm).
List<LatLng> unpackLine(String packed) {
  final points = <LatLng>[];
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
    points.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}

typedef WayLeft = ({double meters, Duration? time});

/// The rider, the line ahead of them, and what is left of it.
class Way {
  const Way({
    this.problem,
    this.rider,
    this.line = const [],
    this.left,
    this.onRoad = false,
    this.arrived = false,
  });

  final WayProblem? problem;
  final Fix? rider;
  final List<LatLng> line;
  final WayLeft? left;

  /// False while [line] is only straight to the stop.
  final bool onRoad;
  final bool arrived;
}

/// One ride to one point, live while its screen is open.
final wayProvider = NotifierProvider.autoDispose
    .family<WayNotifier, Way, LatLng>(WayNotifier.new);

class WayNotifier extends Notifier<Way> {
  WayNotifier(this.to);

  final LatLng to;

  static const firstFix = Duration(seconds: 20);

  /// Questions are counted or billed, so they are kept apart.
  static const askAgain = Duration(seconds: 20);

  /// Closer than this the rider is drawn on the road itself.
  static const _onRoad = 40.0;

  /// Further than this they took another way.
  static const _lost = 70.0;
  static const _there = 40.0;

  StreamSubscription<Fix>? _fixes;
  Timer? _waiting;
  Road? _road;
  DateTime? _asked;
  var _asking = false;

  @override
  Way build() {
    ref.onDispose(_stop);
    unawaited(Future.microtask(_start));
    return const Way();
  }

  void retry() {
    _stop();
    state = const Way();
    unawaited(_start());
  }

  void _stop() {
    unawaited(_fixes?.cancel());
    _waiting?.cancel();
  }

  Future<void> _start() async {
    if (!ref.mounted) return;
    final where = ref.read(whereaboutsProvider);
    final problem = await where.ask();
    if (!ref.mounted) return;
    if (problem != null) {
      state = Way(problem: problem);
      return;
    }
    _waiting = Timer(firstFix, () {
      state = const Way(problem: WayProblem.noFix);
    });
    _fixes = where.fixes().listen(
      _moved,
      onError: (_) {
        _stop();
        state = const Way(problem: WayProblem.locationOff);
      },
    );
  }

  void _moved(Fix fix) {
    _waiting?.cancel();
    final direct = metersBetween(fix.at, to);
    final arrived = state.arrived || direct < _there;
    final road = _road?.from(fix.at);
    if (road == null || road.off > _lost) {
      if (!arrived) unawaited(_ask(fix));
      state = Way(
        rider: fix,
        line: [fix.at, to],
        left: (meters: direct, time: null),
        arrived: arrived,
      );
      return;
    }
    final near = road.off < _onRoad;
    final meters = _length(road.ahead);
    state = Way(
      rider: near ? (at: road.at, bearing: road.bearing) : fix,
      line: [if (!near) fix.at, ...road.ahead],
      left: (
        meters: meters,
        time: _road!.time * (meters / math.max(_road!.meters, 1)),
      ),
      onRoad: true,
      arrived: arrived,
    );
  }

  Future<void> _ask(Fix fix) async {
    final now = ref.read(backendProvider).now();
    final asked = _asked;
    if (_asking || (asked != null && now.difference(asked) < askAgain)) return;
    _asking = true;
    _asked = now;
    final road = await ref.read(roadsProvider)(fix.at, to);
    _asking = false;
    if (!ref.mounted || road == null) return;
    _road = road;
    if (state.rider case final rider?) _moved(rider);
  }
}

/// The phone's GPS. The screen stays lit while it is being read.
class PhoneWhereabouts implements Whereabouts {
  static const _phone = MethodChannel('tayar/maps');

  @override
  Future<WayProblem?> ask() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      return WayProblem.locationOff;
    }
    var allowed = await Geolocator.checkPermission();
    if (allowed == LocationPermission.denied) {
      allowed = await Geolocator.requestPermission();
    }
    return switch (allowed) {
      LocationPermission.always || LocationPermission.whileInUse => null,
      LocationPermission.deniedForever => WayProblem.locationBlocked,
      _ => WayProblem.locationDenied,
    };
  }

  @override
  Stream<Fix> fixes() async* {
    await _awake(on: true);
    try {
      yield* Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 3,
        ),
      ).map((p) => (at: LatLng(p.latitude, p.longitude), bearing: p.heading));
    } finally {
      await _awake(on: false);
    }
  }

  Future<void> _awake({required bool on}) async {
    try {
      await _phone.invokeMethod<void>('awake', on);
    } on PlatformException {
      // The phone dims as usual.
    }
  }
}

/// openrouteservice by HeiGIT: free, 2,000 roads a day, no card. Only for
/// invented orders: its terms forbid sending personal data, and a real
/// customer's door is that.
class FreeRoads {
  FreeRoads(this.key);

  final String key;

  static const credit =
      '© openrouteservice by HeiGIT | Data from OpenStreetMap';

  static final _url = Uri.https(
    'api.heigit.org',
    '/openrouteservice/v2/directions/driving-car',
  );

  Future<Road?> call(LatLng from, LatLng to) => _ask(
    _url,
    {'Authorization': key},
    {
      'coordinates': [
        for (final p in [from, to]) [p.longitude, p.latitude],
      ],
      'instructions': false,
    },
    freeRoadFrom,
  );
}

/// Google's Routes API, asked with the app's own key. [headers] carry the key
/// and the app's identity, which a key locked to this app needs.
class GoogleRoads {
  GoogleRoads(this.headers);

  final Map<String, String> headers;

  static final _url = Uri.https(
    'routes.googleapis.com',
    '/directions/v2:computeRoutes',
  );

  Future<Road?> call(LatLng from, LatLng to) {
    Map<String, Object> point(LatLng p) => {
      'location': {
        'latLng': {'latitude': p.latitude, 'longitude': p.longitude},
      },
    };
    // Plain driving without traffic is the cheapest kind of request.
    return _ask(
      _url,
      {
        ...headers,
        'X-Goog-FieldMask': 'routes.duration,routes.polyline.encodedPolyline',
      },
      {
        'origin': point(from),
        'destination': point(to),
        'travelMode': 'DRIVE',
        'routingPreference': 'TRAFFIC_UNAWARE',
      },
      roadFrom,
    );
  }
}

/// Null for any refusal: the straight line stands in.
Future<Road?> _ask(
  Uri url,
  Map<String, String> headers,
  Map<String, Object> question,
  Road? Function(String body) read,
) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await http.postUrl(url);
    headers.forEach(request.headers.set);
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(question));
    final reply = await request.close().timeout(const Duration(seconds: 15));
    final body = await utf8.decodeStream(reply);
    if (reply.statusCode == HttpStatus.ok) return read(body);
    debugPrint('roads: no road (${reply.statusCode})');
  } on Exception catch (e) {
    debugPrint('roads: no road (${e.runtimeType})');
  } finally {
    http.close(force: true);
  }
  return null;
}

/// The first road in openrouteservice's reply, if it holds one.
Road? freeRoadFrom(String body) => switch (jsonDecode(body)) {
  {
    'routes': [
      {'summary': {'duration': final num time}, 'geometry': final String line},
      ...,
    ],
  } =>
    _road(line, time),
  _ => null,
};

/// The first road in the Routes API's reply, if it holds one.
Road? roadFrom(String body) => switch (jsonDecode(body)) {
  {
    'routes': [
      {
        'duration': final String time,
        'polyline': {'encodedPolyline': final String line},
      },
      ...,
    ],
  } =>
    _road(line, num.tryParse(time.replaceAll('s', ''))),
  _ => null,
};

Road? _road(String line, num? seconds) {
  final points = unpackLine(line);
  return points.length < 2 || seconds == null
      ? null
      : Road(points, Duration(seconds: seconds.round()));
}
