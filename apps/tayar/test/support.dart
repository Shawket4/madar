import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/app.dart';
import 'package:tayar/data/mock_backend.dart';
import 'package:tayar/map.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/way.dart';
import 'package:tayar/words.dart';

const render = bool.fromEnvironment('MADAR_RENDER');

/// The real Plex faces, so text measures as it does on a phone.
Future<void> loadFonts() async {
  const ds = '../../packages/design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        File('$ds/$family-$cut.ttf').readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
  final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(
      rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
    );
  await lucide.load();
}

/// A rider the test moves by hand.
class FakeRider implements Whereabouts {
  FakeRider([this.problem]);

  WayProblem? problem;
  final _fixes = StreamController<Fix>.broadcast();

  bool get watched => _fixes.hasListener;

  void at(double lat, double lng, {double bearing = 0}) =>
      _fixes.add((at: LatLng(lat, lng), bearing: bearing));

  @override
  Future<WayProblem?> ask() async => problem;

  @override
  Stream<Fix> fixes() => _fixes.stream;
}

/// The app on a phone (or [size]), with the mock server on the test's clock.
class Walk {
  Walk(this.t, {this.lang = 'en', this.map = false, this.rider, this.roads});

  /// Stands where Google's map would be: the real one needs a phone.
  static const mapKey = ValueKey('map');

  final WidgetTester t;
  final String lang;
  final bool map;
  final FakeRider? rider;
  final Roads? roads;

  /// What the map was last given to draw.
  Way? way;
  final links = <Uri>[];
  late final MockRiderBackend backend;

  Future<void> start({
    bool signedIn = true,
    Size size = const Size(390, 844),
    ThemeChoice theme = ThemeChoice.light,
  }) async {
    t.view
      ..physicalSize = size * 3
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 141, bottom: 102)
      ..viewPadding = const FakeViewPadding(top: 141, bottom: 102);
    addTearDown(t.view.reset);
    // A fixed afternoon, so "today" never straddles midnight.
    final began = t.binding.clock.now();
    backend = MockRiderBackend(
      signedIn: signedIn,
      clock: () => DateTime(
        2026,
        12,
        18,
        17,
      ).add(t.binding.clock.now().difference(began)),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: ProviderScope(
          overrides: [
            backendProvider.overrideWithValue(backend),
            if (map)
              mapViewProvider.overrideWithValue((
                stops, {
                interactive = false,
                way,
              }) {
                this.way = way;
                return const ColoredBox(
                  key: mapKey,
                  color: Color(0xFFBDC6C8),
                  child: SizedBox.expand(),
                );
              }),
            whereaboutsProvider.overrideWithValue(rider ?? FakeRider()),
            if (roads != null) roadsProvider.overrideWithValue(roads!),
            roadsCreditProvider.overrideWithValue(FreeRoads.credit),
            localeProvider.overrideWith(() => LocaleNotifier(lang)),
            themeProvider.overrideWith(() => ThemeNotifier(theme)),
            linkOpenerProvider.overrideWithValue((uri) async {
              links.add(uri);
              return uri.scheme != 'tel';
            }),
          ],
          child: const TayarApp(),
        ),
      ),
    );
    await frames();
  }

  /// Real frames: sheets spring and spinners never settle.
  Future<void> frames([int n = 16]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  String w(String key, [Map<String, Object> args = const {}]) =>
      word(key, lang, args);

  Finder say(String key, [Map<String, Object> args = const {}]) =>
      find.text(w(key, args));

  /// Taps the words, scrolling down to them first when they are below.
  Future<void> tap(String key) async {
    final f = say(key);
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        f,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tapOn(f.last);
  }

  Future<void> tapOn(Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await frames();
  }

  Future<void> goOnline() async {
    await tap('online.start');
    await t.pump(MockRiderBackend.firstOfferAfter);
    await frames();
  }

  /// Opens the one order in hand.
  Future<void> openOrder(String ref) =>
      tapOn(find.text(w('order.title', {'ref': MadarFormat.ltr(ref)})).first);

  Future<void> shot(String name) async {
    expect(t.takeException(), isNull, reason: name);
    if (!render) return;
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('build/shots').createSync(recursive: true);
      File(
        'build/shots/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> finish() async {
    await t.pumpWidget(const SizedBox());
    backend.dispose();
    await t.pump(const Duration(seconds: 10));
  }
}
