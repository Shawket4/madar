import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart' hide Line;
import 'package:tayar/core/tayar_core.dart' show Stop;
import 'package:tayar/map/ink.dart';
import 'package:tayar/map/live_map.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/map/map_parts.dart';
import 'package:tayar/map/pins.dart';
import 'package:tayar/map/ride.dart';
import 'package:tayar/map/shapes.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/providers.dart';

/// Where the bag goes, on a few streets: a still picture that opens the map.
/// Nothing at all when this phone has no map of the place.
class MapCard extends ConsumerWidget {
  const MapCard(this.stop, {super.key});

  final Stop stop;

  static const _zoom = 15.6;

  /// How far under the middle the place is, to leave the pin its room.
  static const _under = 22.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(goalProvider(stop.id));
    final map = ref.watch(mapFilesProvider).value;
    if (goal == null || map == null || !map.holds(goal.spot)) {
      return const SizedBox.shrink();
    }
    final c = context.madarColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final inks = mapPinInks(c, MapInk(c, dark: dark).paper);
    final style = ref.watch(mapLookProvider((files: map, dark: dark)));
    // Not pushed: two quick taps on a slow phone open one map.
    void open() => context.go('/orders/${stop.id}/map');
    return Semantics(
      button: true,
      label: ref.tr('tayar.map.open'),
      onTap: open,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: open,
        child: IgnorePointer(
          child: Container(
            height: 176,
            clipBehavior: Clip.antiAlias,
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(Radii.card),
            ),
            decoration: BoxDecoration(
              color: c.bg,
              borderRadius: BorderRadius.circular(Radii.card),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                LayoutBuilder(
                  builder: (_, box) => _Streets((
                    look: (
                      centre: towards(
                        goal.spot,
                        0,
                        _under * metersPerPoint(goal.spot.$1, _zoom),
                      ),
                      zoom: _zoom,
                      up: 0,
                    ),
                    style: style,
                    size: box.biggest,
                  )),
                ),
                Center(
                  child: Transform.translate(
                    // The pin's tip, 60 down its 63, on the place.
                    offset: const Offset(0, _under - 28.5),
                    child: MapPin(
                      goal.shop ? 'storefront' : 'house',
                      inks.heading,
                    ),
                  ),
                ),
                const PositionedDirectional(
                  start: Space.md,
                  bottom: Space.sm,
                  child: MapCredit(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A picture of the streets, by what they were drawn from.
typedef _Still = ({Look look, String style, Size size});

/// The pictures drawn so far. A bag holds a few stops, not a hundred.
class _Stills extends Notifier<Map<_Still, Uint8List>> {
  static const _most = 12;

  @override
  Map<_Still, Uint8List> build() => const {};

  void keep(_Still what, Uint8List png) => state = {
    for (final e in state.entries.skip(state.length < _most ? 0 : 1))
      e.key: e.value,
    what: png,
  };
}

final _stillsProvider = NotifierProvider<_Stills, Map<_Still, Uint8List>>(
  _Stills.new,
);

/// A live map just long enough to take its picture. A map on the screen costs
/// memory and battery; ten of them, one behind the other, cost a cheap phone
/// the app.
class _Streets extends ConsumerStatefulWidget {
  const _Streets(this.what);

  final _Still what;

  @override
  ConsumerState<_Streets> createState() => _StreetsState();
}

class _StreetsState extends ConsumerState<_Streets> {
  MapLibreMapController? _map;

  /// MapLibre writes its name along the foot of a picture. It is taken this
  /// much higher than it is shown: our own credit stands there instead.
  static const _spare = 72;

  Future<void> _take(_Still what) async {
    final stills = ref.read(_stillsProvider.notifier);
    try {
      final png = await _map?.takeSnapshot(
        width: what.size.width.ceil(),
        height: what.size.height.ceil() + _spare,
      );
      if (png != null) stills.keep(what, png);
    } on PlatformException catch (e) {
      debugPrint('map card: ${e.code} ${e.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final what = widget.what;
    final still = ref.watch(_stillsProvider.select((s) => s[what]));
    if (still != null) {
      return Image.memory(
        still,
        scale: MediaQuery.devicePixelRatioOf(context),
        fit: BoxFit.none,
        gaplessPlayback: true,
      );
    }
    // Under another page it is not seen, and the big map may be up.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) {
      return const SizedBox.expand();
    }
    return MapLibreMap(
      key: ValueKey(what),
      styleString: what.style,
      initialCameraPosition: cameraOf(what.look),
      onMapCreated: (map) => _map = map,
      onMapIdle: () => unawaited(_take(what)),
      annotationOrder: const [],
      compassEnabled: false,
      attributionEnabled: false,
      dragEnabled: false,
      foregroundLoadColor: context.madarColors.bg,
    );
  }
}
