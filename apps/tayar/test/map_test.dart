import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart'
    show CameraPosition, LatLng;
import 'package:tayar/map.dart';

import 'support.dart';

/// Where Google draws [p] (Web Mercator, 256 px to the world at zoom 0).
Offset _onScreen(LatLng p, CameraPosition cam, Size size) {
  final world = 256 * math.pow(2, cam.zoom);
  double y(double lat) =>
      math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / (2 * math.pi);
  return Offset(
    size.width / 2 + (p.longitude - cam.target.longitude) / 360 * world,
    size.height / 2 + (y(cam.target.latitude) - y(p.latitude)) * world,
  );
}

void main() {
  setUpAll(loadFonts);

  test('the camera shows both pins whole, in the card and full screen', () {
    const shop = LatLng(30.0626, 31.2197);
    for (final (home, size) in [
      (const LatLng(30.0561, 31.2112), const Size(350, 200)),
      (const LatLng(30.0187, 31.2137), const Size(350, 200)),
      (const LatLng(30.0187, 31.2137), const Size(390, 600)),
      (shop, const Size(350, 200)),
    ]) {
      final cam = fitStops([shop, home], size);
      expect(cam.zoom, lessThanOrEqualTo(16));
      for (final p in [shop, home]) {
        final tip = _onScreen(p, cam, size);
        final room = Offset.zero & size;
        // The pin stands 58 above its tip and 24 to either side.
        expect(room.contains(tip - const Offset(24, 58)), isTrue);
        expect(room.contains(tip + const Offset(24, 8)), isTrue);
      }
    }
  });

  for (final (name, c, dark) in [
    ('light', MadarColors.light, false),
    ('dark', MadarColors.dark, true),
  ]) {
    test('the $name style is valid and keeps water apart from land', () {
      final rules = (jsonDecode(mapStyle(c, dark: dark)) as List)
          .cast<Map<String, dynamic>>();
      String colour(String feature, String element) =>
          ((rules.lastWhere(
                            (r) =>
                                r['featureType'] == feature &&
                                r['elementType'] == element,
                          )['stylers']
                          as List)
                      .single
                  as Map)['color']
              as String;
      final hex = RegExp(r'^#[0-9a-f]{6}$');
      final land = colour('all', 'geometry');
      final water = colour('water', 'geometry');
      final road = colour('road', 'geometry.fill');
      expect([land, water, road], everyElement(matches(hex)));
      expect({land, water, road}, hasLength(3));
    });

    testWidgets('the $name pins draw', (t) async {
      for (final (icon, heading) in [('storefront', true), ('house', false)]) {
        final png = await t.runAsync(
          () => drawPin(
            icon: icon,
            fill: heading ? c.accent : c.surface,
            ink: heading ? c.textOnAccent : c.textPrimary,
            ring: heading ? c.surface : c.accent,
            ratio: 3,
          ),
        );
        expect(png!.length, greaterThan(500));
        if (render) {
          Directory('build/shots').createSync(recursive: true);
          File('build/shots/pin-$name-$icon.png').writeAsBytesSync(png);
        }
      }
    });
  }

  testWidgets('with a key: the card opens the map, which gives directions', (
    t,
  ) async {
    final a = Walk(t, map: true);
    await a.start();
    await a.goOnline();
    expect(find.byKey(Walk.mapKey), findsNothing);
    await a.tap('offer.accept');
    await a.openOrder('1042');
    await a.shot('map-1-card');
    await t.tapAt(t.getCenter(find.byKey(Walk.mapKey)));
    await a.frames();
    await a.shot('map-2-full');
    await a.tap('nav.google_maps');
    expect(a.links.single.queryParameters['destination'], '30.0626,31.2197');
    await a.finish();
  });

  testWidgets('without a key there is no map, and directions still work', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await a.tap('offer.accept');
    await a.openOrder('1042');
    expect(find.byKey(Walk.mapKey), findsNothing);
    await a.tapOn(a.say('order.directions').first);
    expect(a.links.single.host, 'www.google.com');
    await a.finish();
  });
}
