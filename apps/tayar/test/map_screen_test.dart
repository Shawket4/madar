import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/app.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/live_map.dart';
import 'package:tayar/map/map.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/map/shapes.dart';
import 'package:tayar/map/way.dart';
import 'package:tayar/map/whereabouts.dart';
import 'package:tayar/providers.dart';

import 'map_support.dart';
import 'support.dart' show loadFonts;

/// The app with order `one` open, on made-up streets.
class Ridden {
  Ridden(this.t, {RideCore? core, HeldGps? gps, this.map = files})
    : core = core ?? RideCore(),
      gps = gps ?? HeldGps();

  final WidgetTester t;
  final RideCore core;
  final HeldGps gps;
  final MapFiles? map;
  final links = <Uri>[];
  final road = Line(const [shopAt, corner, doorAt]);

  Future<void> start({
    String at = '/orders/one/map',
    Size size = const Size(360, 800),
    double text = 1,
    ThemeChoice theme = ThemeChoice.light,
  }) async {
    Sheet.lay();
    t.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2
      ..viewPadding = const FakeViewPadding(top: 48, bottom: 32)
      ..padding = const FakeViewPadding(top: 48, bottom: 32);
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          tayarCoreProvider.overrideWithValue(core),
          whereaboutsProvider.overrideWith((_, _) => gps),
          mapFilesProvider.overrideWith(
            (ref) => ref.watch(pictureProvider.select((p) => p.mapPath)) == null
                ? map
                : files,
          ),
          themeProvider.overrideWith(() => ThemeNotifier(theme)),
          linkOpenerProvider.overrideWithValue((uri) async {
            links.add(uri);
            return true;
          }),
        ],
        child: const TayarApp(),
      ),
    );
    ProviderScope.containerOf(
      t.element(find.byType(TayarApp)),
    ).read(routerProvider).go(at);
    await settle();
  }

  /// Until the maps on the screen can be drawn on: the engine makes their
  /// pictures, which takes it a moment of real time.
  Future<void> settle({bool Function()? until}) async {
    await t.pump();
    final ready = until ?? () => Sheet.alive.every((s) => s.set);
    for (var i = 0; i < 100 && (i < 2 || !ready()); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump(const Duration(milliseconds: 20));
    }
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Rides on from [from] to [to] metres, a reading a second.
  Future<void> ride(double from, double to) async {
    for (var m = from; m <= to; m += 9) {
      gps.at(road.spot(m));
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 40));
      }
    }
  }

  String w(String key, [Map<String, String> a = const {}]) => core.tr(key, a);

  Future<void> tap(String key) async {
    await t.tap(find.text(w(key)));
    await settle();
  }

  Future<void> finish() async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 40));
    core.dispose();
    expect(gps.on, isFalse);
    expect(Sheet.alive, isEmpty);
  }
}

/// Without the marks that keep a number the right way round in Arabic.
List<String> tidy(Iterable<String> all) => [
  for (final one in all) one.replaceAll(RegExp('[\u2066-\u2069]'), ''),
];

void main() {
  setUpAll(loadFonts);

  testWidgets('the rider glides along their road, close, going up', (t) async {
    final r = Ridden(t);
    await r.start();
    expect(Sheet.only.pins, {'shop-pin', 'stop-pin'});
    await r.ride(0, 90);
    final map = Sheet.only;
    expect(map.camera!.zoom, 17);
    // The road goes north here, and north is up.
    expect(turnBetween(0, map.camera!.bearing).abs(), lessThan(2));
    // The rider stands low on the screen: the camera looks ahead of them.
    final rider = map.rider!;
    expect(map.camera!.target.latitude, greaterThan(rider.$1 + .0002));
    // It moved many times a second, not once.
    expect(map.moves, greaterThan(100));
    // The line starts under the arrow and ends at the door.
    expect(metersBetween(map.line.first, rider), lessThan(12));
    expect(metersBetween(map.line.last, doorAt), lessThan(1));
    // Round the corner, the arrow and the map turn east.
    await r.ride(99, 700);
    expect(turnBetween(90, map.riderBearing!).abs(), lessThan(3));
    expect(turnBetween(90, map.camera!.bearing).abs(), lessThan(8));
    expect(find.textContaining('m', findRichText: true), findsWidgets);
    await r.finish();
  });

  testWidgets('at a red light the map rests', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 45);
    // The readings go on, a hand's width apart, with a breath of speed.
    Future<void> wait(int seconds) async {
      for (var i = 0; i < seconds; i++) {
        final at = shifted(r.road.spot(45), i.isEven ? .3 : -.3, .2);
        r.gps.at(at, speed: .05);
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(milliseconds: 40));
      }
    }

    await wait(4);
    final moves = Sheet.only.moves;
    await wait(20);
    expect(Sheet.only.moves, moves, reason: 'nothing moves, nothing is drawn');
    await r.ride(54, 63);
    expect(Sheet.only.moves, greaterThan(moves + 20));
    await r.finish();
  });

  testWidgets('the panel grows at a red light: the rider stays in sight', (
    t,
  ) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 9);
    r.gps.at(r.road.spot(9), speed: 0);
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 40));
    }
    final map = Sheet.only;
    final (moves, high) = (map.moves, t.getSize(find.byType(LiveMap)).height);
    r.gps.flip(on: false);
    await r.settle();
    final now = t.getSize(find.byType(LiveMap)).height;
    expect(now, lessThan(high - 60), reason: 'words and a button came');
    expect(map.moves, moves, reason: 'the map had come to rest');
    final looks = map.camera!.target;
    final below = metersBetween((looks.latitude, looks.longitude), map.rider!);
    expect(below / metersPerPoint(map.rider!.$1, 17), closeTo(now * .22, 2));
    await r.finish();
  });

  testWidgets('how far, how much, a call and Google Maps', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 18);
    expect(find.textContaining('1.0', findRichText: true), findsOneWidget);
    expect(find.textContaining('240.00', findRichText: true), findsOneWidget);
    await r.tap('tayar.order.call');
    await r.tap('tayar.map.google');
    expect(r.links.first.toString(), 'tel:01001234567');
    expect(r.links.last.queryParameters, {
      'api': '1',
      'destination': '29.975,30.945',
      'travelmode': 'two-wheeler',
      'dir_action': 'navigate',
    });
    await r.finish();
  });

  testWidgets('a finger lets go, and Follow me brings it back', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 27);
    final map = Sheet.only;
    await t.dragFrom(const Offset(180, 300), const Offset(0, 120));
    await r.settle();
    final moves = map.moves;
    await r.ride(36, 63);
    expect(
      map.moves,
      moves,
      reason: 'the camera stays where the finger put it',
    );
    expect(metersBetween(map.rider!, r.road.spot(63)), lessThan(20));
    await r.tap('tayar.map.follow');
    await r.ride(72, 90);
    expect(map.moves, greaterThan(moves));
    await r.finish();
  });

  testWidgets('the whole way, north up', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 27);
    await t.tap(find.bySemanticsLabel(r.w('tayar.map.whole')));
    await r.settle();
    final look = Sheet.only.camera!;
    expect(look.bearing, 0);
    expect(look.zoom, lessThan(16));
    expect(find.text(r.w('tayar.map.follow')), findsOneWidget);
    await r.finish();
  });

  group('in words', () {
    testWidgets('location is not allowed; allowed, it rides', (t) async {
      final r = Ridden(t, gps: HeldGps()..blind = Blind.denied);
      await r.start();
      expect(find.text(r.w('tayar.map.denied')), findsOneWidget);
      r.gps.blind = null;
      await r.tap('tayar.map.allow');
      expect(find.text(r.w('tayar.map.finding_you')), findsOneWidget);
      await r.ride(0, 9);
      expect(find.text(r.w('tayar.map.finding_you')), findsNothing);
      await r.finish();
    });

    for (final (blind, words, act) in [
      (Blind.off, 'tayar.map.location_off', 'tayar.map.turn_on'),
      (Blind.blocked, 'tayar.map.blocked', 'tayar.map.settings'),
      (Blind.rough, 'tayar.map.rough', 'tayar.map.settings'),
    ]) {
      testWidgets('${blind.name}: its page of the settings', (t) async {
        final r = Ridden(t, gps: HeldGps()..blind = blind);
        await r.start();
        expect(find.text(r.w(words)), findsOneWidget);
        await r.tap(act);
        expect(r.gps.mended, [blind]);
        // The call and the money are there whatever the GPS says.
        expect(find.text(r.w('tayar.order.call')), findsOneWidget);
        await r.finish();
      });
    }

    testWidgets('no signal, and none where they stand', (t) async {
      final r = Ridden(t, core: RideCore()..signal = false);
      await r.start();
      await r.ride(0, 9);
      expect(find.text(r.w('tayar.map.no_signal')), findsOneWidget);
      expect(Sheet.only.line, isEmpty, reason: 'never a line of our own');
      expect(Sheet.only.rider, isNotNull);
      await t.pump(const Duration(seconds: 25));
      expect(find.text(r.w('tayar.map.no_fix')), findsOneWidget);
      await r.finish();
    });

    testWidgets('there: the way back to the order is the big button', (
      t,
    ) async {
      final r = Ridden(t);
      await r.start();
      await r.ride(900, 1020);
      expect(find.text(r.w('tayar.map.arrived')), findsOneWidget);
      expect(find.text(r.w('tayar.map.google')), findsNothing);
      await r.tap('tayar.map.back');
      expect(find.byType(MapScreen), findsNothing);
      await r.finish();
    });

    testWidgets('no map on this phone yet: fetched, it opens', (t) async {
      final r = Ridden(t, map: null);
      await r.start();
      expect(Sheet.alive, isEmpty);
      expect(r.gps.asked, 0, reason: 'no map, no GPS');
      expect(find.text(r.w('tayar.map.none')), findsOneWidget);
      r.core.mapPath = '/map.pmtiles';
      await r.tap('tayar.map.get');
      expect(r.core.mapsAsked, 1);
      r.core.changed();
      await r.settle();
      expect(Sheet.alive, hasLength(1));
      await r.finish();
    });

    testWidgets('a door outside it, and one with no place at all', (t) async {
      final far = Ridden(t, core: RideCore(stop: const (31.2, 29.9)));
      await far.start();
      expect(find.text(far.w('tayar.map.outside')), findsOneWidget);
      await far.tap('tayar.map.google');
      expect(far.links.single.path, '/maps/dir/');
      await far.finish();
      final none = Ridden(t, core: RideCore(stop: null));
      await none.start();
      expect(find.text(none.w('tayar.map.no_point')), findsOneWidget);
      await none.tap('tayar.map.google');
      expect(none.links.single.path, '/maps/search/');
      await none.finish();
    });

    testWidgets('the order went to somebody else on the way', (t) async {
      final r = Ridden(t);
      await r.start();
      await r.ride(0, 9);
      r.core
        ..gone = true
        ..changed();
      await r.settle();
      expect(find.text(r.w('tayar.map.gone')), findsOneWidget);
      expect(Sheet.alive, isEmpty);
      await r.finish();
    });
  });

  testWidgets('cancelled on the way: the map turns to the shop', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 90);
    expect(r.core.roadsAsked, hasLength(1));
    final before = Sheet.only.pinned;
    r.core
      ..state = StopState.cancelled
      ..way = [r.road.spot(90), shopAt]
      ..changed();
    // Its pin is the ink one now: they are drawn again.
    await r.settle(until: () => Sheet.only.pinned > before);
    await r.ride(90, 90);
    expect(r.core.roadsAsked, hasLength(2));
    expect(metersBetween(Sheet.only.line.last, shopAt), lessThan(1));
    expect(find.text(r.w('tayar.order.cancelled')), findsOneWidget);
    expect(find.text(r.w('tayar.order.bring_back')), findsOneWidget);
    expect(find.textContaining('240.00', findRichText: true), findsNothing);
    expect(find.text(r.w('tayar.order.call')), findsNothing);
    await r.finish();
  });

  testWidgets('cancelled with no signal: no line leads to the customer', (
    t,
  ) async {
    final r = Ridden(t);
    await r.start();
    // Before they set off: nothing moves but the news.
    r.gps.at(shopAt, speed: 0);
    await r.settle();
    await t.pump(const Duration(seconds: 3));
    expect(Sheet.only.line, isNotEmpty);
    final before = Sheet.only.pinned;
    r.core
      ..state = StopState.cancelled
      ..signal = false
      ..changed();
    await r.settle(until: () => Sheet.only.pinned > before);
    expect(Sheet.only.line, isEmpty);
    await r.finish();
  });

  testWidgets('said to be delivered: what was said, and no amount', (t) async {
    final r = Ridden(t, core: RideCore(state: StopState.delivered));
    await r.start();
    await r.ride(0, 9);
    expect(find.textContaining('240.00', findRichText: true), findsNothing);
    expect(find.text(r.w('tayar.order.collect')), findsNothing);
    expect(
      find.textContaining(r.w('tayar.order.delivered'), findRichText: true),
      findsOneWidget,
    );
    await r.finish();
  });

  testWidgets('the road ends far from the door: words, and Google Maps', (
    t,
  ) async {
    final r = Ridden(t, core: RideCore(stop: shifted(doorAt, 0, 400)));
    await r.start();
    await r.ride(1000, 1037);
    expect(find.text(r.w('tayar.map.arrived')), findsNothing);
    final says = r.w('tayar.map.road_ends', {'distance': '400 m'});
    expect(
      tidy(t.widgetList<Text>(find.byType(Text)).map((x) => x.data ?? '')),
      contains(tidy([says]).single),
    );
    expect(find.text(r.w('tayar.map.google')), findsOneWidget);
    await r.finish();
  });

  testWidgets('a bag goes back to a shop with no place on the map', (t) async {
    final r = Ridden(
      t,
      core: RideCore(state: StopState.notDelivered)..shop = null,
    );
    await r.start();
    expect(find.text(r.w('tayar.order.not_delivered')), findsOneWidget);
    expect(find.text(r.w('tayar.order.bring_back')), findsOneWidget);
    // Google Maps would lead them to the customer again.
    expect(find.text(r.w('tayar.map.google')), findsNothing);
    await r.finish();
  });

  testWidgets('one live map at most: the small one is a picture', (t) async {
    final r = Ridden(t);
    await r.start(at: '/orders/one');
    expect(find.byType(MapCard), findsOneWidget);
    expect(Sheet.alive, hasLength(1), reason: 'long enough to take it');
    expect(r.gps.asked, 0);
    await t.tap(find.byType(MapCard));
    await r.settle();
    expect(find.byType(MapScreen), findsOneWidget);
    expect(Sheet.alive, hasLength(1));
    // Back, its picture taken: no live map at all.
    await t.binding.handlePopRoute();
    await r.settle();
    Sheet.only.onMapIdlePlatform(null);
    await r.settle();
    expect(Sheet.alive, isEmpty);
    expect(find.byType(MapCard), findsOneWidget);
    await r.finish();
  });

  testWidgets('in the pocket the GPS rests; back, the map is drawn', (t) async {
    final r = Ridden(t);
    await r.start();
    await r.ride(0, 9);
    t.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(r.gps.on, isFalse);
    expect(Sheet.only.redrawn, 0);
    t.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await r.settle();
    expect(r.gps.on, isTrue);
    // Android gave it a new, black sheet, and nothing on it has moved.
    await t.pump(const Duration(seconds: 2));
    expect(Sheet.only.redrawn, greaterThan(0));
    await r.finish();
  });

  group('fits', () {
    for (final (name, size, text) in [
      ('a common phone', const Size(360, 800), 1.0),
      ('a small phone', const Size(320, 568), 1.0),
      ('large letters', const Size(360, 640), 1.5),
      ('on its side', const Size(800, 360), 1.0),
    ]) {
      for (final lang in ['ar', 'en']) {
        testWidgets('$name, $lang', (t) async {
          for (final blind in [null, Blind.blocked]) {
            final r = Ridden(
              t,
              core: RideCore(lang: lang),
              gps: HeldGps()..blind = blind,
            );
            await r.start(size: size, text: text, theme: ThemeChoice.dark);
            if (blind == null) await r.ride(0, 9);
            expect(t.takeException(), isNull);
            final map = t.getSize(find.byType(MapScreen));
            expect(map, size);
            await r.finish();
          }
        });
      }
    }
  });
}
