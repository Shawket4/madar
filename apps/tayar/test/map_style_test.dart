import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/map/ink.dart';
import 'package:tayar/map/shapes.dart';
import 'package:tayar/map/way.dart';

/// How far apart two colours are to the eye (WCAG): 1 is the same.
double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  final inks = {
    'light': MapInk(MadarColors.light, dark: false),
    'dark': MapInk(MadarColors.dark, dark: true),
  };

  for (final MapEntry(key: theme, value: ink) in inks.entries) {
    test('$theme: the streets are seen in the sun, the road over them', () {
      // The first map's white streets stood at 1.11 to 1 and were gone outside.
      expect(contrast(ink.street, ink.land), greaterThan(1.6));
      expect(contrast(ink.avenue, ink.land), greaterThan(2));
      expect(contrast(ink.highway, ink.land), greaterThan(2.5));
      for (final street in [ink.street, ink.avenue, ink.highway]) {
        expect(contrast(ink.road, street), greaterThan(3.5));
      }
      expect(contrast(ink.name, ink.land), greaterThan(7));
      expect(contrast(ink.quiet, ink.land), greaterThan(4.5));
    });
  }

  test('the style names only letters the app brings, and its own files', () {
    for (final lang in ['ar', 'en']) {
      final style =
          jsonDecode(
                mapStyle(
                  inks['light']!,
                  tiles: 'file:///a%20b/map.pmtiles',
                  glyphs: 'file:///a%20b/glyphs',
                  lang: lang,
                ),
              )
              as Map<String, dynamic>;
      expect(style['glyphs'], 'file:///a%20b/glyphs/{fontstack}/{range}.pbf');
      final sources = style['sources'] as Map<String, dynamic>;
      expect(
        (sources['map'] as Map)['url'],
        'pmtiles://file:///a%20b/map.pmtiles',
      );
      expect(jsonEncode(style), isNot(contains('http')), reason: 'no network');
      for (final layer
          in (style['layers'] as List).cast<Map<String, dynamic>>()) {
        final source = layer['source'];
        if (source != null) expect(sources, contains(source));
        final layout = layer['layout'] as Map?;
        final font = layout?['text-font'] as List?;
        if (font == null) continue;
        expect(
          File('assets/map/glyphs/${font.single}/1536-1791.pbf').existsSync(),
          isTrue,
          reason: '${layer['id']} is printed in ${font.single}',
        );
      }
      expect(jsonEncode(style), contains('name:$lang'));
    }
  });

  group('the marks on the road', () {
    final road = Line(const [(29.97, 30.94), (29.98, 30.94), (29.98, 30.95)]);
    List<Map<String, dynamic>> marks(double at) => [
      for (final f
          in (roadShape(road, at)['features'] as List)
              .cast<Map<String, dynamic>>())
        if ((f['geometry'] as Map)['type'] == 'Point') f,
    ];

    test('stand still while the rider passes them', () {
      Set<String> places(double at) => {
        for (final m in marks(at)) jsonEncode(m['geometry']),
      };
      final before = places(0);
      final after = places(500);
      expect(after, hasLength(lessThan(before.length)));
      expect(before.containsAll(after), isTrue);
    });

    test('point along the road, and thin out from afar', () {
      final all = marks(0);
      double says(Map<String, dynamic> m, String what) =>
          ((m['properties'] as Map)[what] as num).toDouble();
      // The last stretch goes east, the first north.
      expect(says(all.first, 'bearing'), closeTo(90, 1));
      expect(turnBetween(0, says(all.last, 'bearing')).abs(), lessThan(1));
      int shown(double zoom) =>
          all.where((m) => says(m, 'from') <= zoom).length;
      expect(shown(17), all.length);
      expect(shown(14), lessThan(all.length / 6));
      expect(shown(14), greaterThan(2));
    });

    test('a road that is done leaves nothing', () {
      expect(roadShape(road, road.length)['features'], isEmpty);
      expect(roadShape(null, 0)['features'], isEmpty);
    });
  });

  group('where the map looks from', () {
    const size = Size(360, 560);
    // Where a place stands on the screen, in points from its top left corner.
    Offset seen(Look look, Spot s) {
      final scale = metersPerPoint(look.centre.$1, look.zoom);
      final far = metersBetween(look.centre, s) / scale;
      final way = (bearingBetween(look.centre, s) - look.up) * 3.14159265 / 180;
      return size.center(Offset.zero) +
          Offset.fromDirection(way - 3.14159265 / 2, far);
    }

    test('close: the rider low in the middle, the way ahead above them', () {
      const rider = (29.97, 30.94);
      for (final up in [0.0, 90.0, 215.0]) {
        final look = closeLook(rider, up, size);
        final at = seen(look, rider);
        expect(at.dx, closeTo(180, 1));
        expect(at.dy, closeTo(560 * .72, 2));
        // A turn 100 metres on is on the screen, well clear of its top.
        final turn = seen(look, towards(rider, up, 100));
        expect(turn.dy, inInclusiveRange(150, 260));
      }
    });

    test('whole: every place on the screen, with room for its pin', () {
      for (final far in [0.002, 0.02, 0.15]) {
        final spots = [
          const (29.97, 30.94),
          (29.97 + far, 30.94 + far / 2),
          (29.97 + far / 3, 30.94 - far),
        ];
        final look = wholeLook(spots, size);
        for (final s in spots) {
          final at = seen(look, s);
          expect(at.dx, inInclusiveRange(38, 322));
          expect(at.dy, inInclusiveRange(70, 535));
        }
      }
      // One place alone is not looked at through a keyhole.
      expect(wholeLook(const [(29.97, 30.94)], size).zoom, 16);
    });
  });
}
