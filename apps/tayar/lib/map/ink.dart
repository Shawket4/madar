/// The map's look: ink on paper, from the kit's own colours, over the tiles of
/// Protomaps (OpenStreetMap's data). The style says everything the map draws;
/// the road, the pins and the rider are sources that are filled in later.
library;

import 'dart:convert';

import 'package:design_system/design_system.dart';
import 'package:flutter/painting.dart';

/// The names the map is filled in by.
abstract final class MapPart {
  static const road = 'road';
  static const pins = 'pins';
  static const rider = 'rider';

  /// The pictures: the way the road goes, the rider from above, the two pins.
  static const chevron = 'chevron';
  static const arrow = 'arrow';
  static const stopPin = 'stop-pin';
  static const shopPin = 'shop-pin';
}

/// What to print in, light or dark.
class MapInk {
  MapInk(MadarColors c, {required bool dark})
    : land = c.bg,
      // Streets are grey ink, not white: white on paper is gone in the sun.
      street = Color.lerp(c.border, c.textMuted, dark ? .2 : .42)!,
      avenue = Color.lerp(c.border, c.textMuted, dark ? .42 : .7)!,
      highway = Color.lerp(c.border, c.textMuted, dark ? .62 : 1)!,
      path = Color.lerp(c.border, c.textMuted, dark ? .1 : .2)!,
      building = dark ? c.surface : c.borderLight,
      water = dark
          ? Color.lerp(c.chrome, c.info, .22)!
          : Color.lerp(c.border, c.info, .22)!,
      park = Color.lerp(c.bg, c.success, .16)!,
      name = c.textPrimary,
      quiet = c.textSecondary,
      road = c.accent,
      paper = dark ? c.chrome : c.surface;

  final Color land;
  final Color street;
  final Color avenue;
  final Color highway;
  final Color path;
  final Color building;
  final Color water;
  final Color park;

  /// Names, and the quieter ones.
  final Color name;
  final Color quiet;

  /// The rider's road, and the edge that keeps it clear of the streets.
  final Color road;
  final Color paper;
}

/// People here find a door by what is beside it.
const _landmarks = [
  'hospital', 'place_of_worship', 'school', 'university', 'college', 'mall', //
  'supermarket', 'pharmacy', 'bank', 'fuel', 'police', 'post_office', 'park',
  'station', 'bus_station', 'stadium', 'sports_centre', 'cinema', 'hotel',
  'marketplace', 'library', 'museum',
];

const _green = [
  'park', 'garden', 'grass', 'forest', 'golf_course', 'village_green', //
  'recreation_ground', 'pitch', 'grassland', 'cemetery', 'wood',
];

/// The style, as MapLibre reads it. [tiles] is the branch's file and [glyphs]
/// the folder of the letters, both `file:` addresses.
String mapStyle(
  MapInk ink, {
  required String tiles,
  required String glyphs,
  required String lang,
}) {
  String hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  List<Object> kind(String of) => [
    '==',
    ['get', 'kind'],
    of,
  ];
  List<Object> among(List<String> kinds) => [
    'in',
    ['get', 'kind'],
    ['literal', kinds],
  ];
  // From far off to the street itself: a line's width at zooms 11, 14 and 18.
  List<Object> width(num far, num middle, num near) => [
    'interpolate', ['exponential', 1.6], ['zoom'], //
    11, far, 14, middle, 18, near,
  ];
  final name = [
    'coalesce',
    ['get', 'name:$lang'],
    ['get', 'name'],
  ];

  Map<String, Object> area(
    String id,
    String layer,
    Object filter,
    Color color, {
    num from = 0,
  }) => {
    'id': id,
    'type': 'fill',
    'source': 'map',
    'source-layer': layer,
    'minzoom': from,
    'filter': filter,
    'paint': {'fill-color': hex(color)},
  };

  Map<String, Object> street(
    String id,
    Object filter,
    Color color,
    Object width, {
    num from = 0,
  }) => {
    'id': id,
    'type': 'line',
    'source': 'map',
    'source-layer': 'roads',
    'minzoom': from,
    'filter': filter,
    'layout': {'line-cap': 'round', 'line-join': 'round'},
    'paint': {'line-color': hex(color), 'line-width': width},
  };

  Map<String, Object> label(
    String id,
    String layer,
    Object filter,
    Object size,
    Color color, {
    Object? field,
    bool along = false,
    bool bold = false,
    num from = 0,
  }) => {
    'id': id,
    'type': 'symbol',
    'source': 'map',
    'source-layer': layer,
    'minzoom': from,
    'filter': filter,
    'layout': {
      'text-field': field ?? name,
      'text-font': [if (bold) 'Plex-Bold' else 'Plex-Medium'],
      'text-size': size,
      if (along) 'symbol-placement': 'line' else 'text-max-width': 7,
      // The kit's font stands low in its line: up to the middle of the street.
      if (along) 'text-offset': [0, -.1],
    },
    'paint': {
      'text-color': hex(color),
      'text-halo-color': hex(ink.land),
      'text-halo-width': 1.6,
    },
  };

  final narrow = [
    'any',
    kind('minor_road'),
    [
      '==',
      ['get', 'kind_detail'],
      'living_street',
    ],
  ];
  final wide = kind('major_road');
  final highway = kind('highway');

  Map<String, Object> empty() => {
    'type': 'geojson',
    'data': {'type': 'FeatureCollection', 'features': <Object>[]},
  };
  Map<String, Object> road(String id, Color color, Object width) => {
    'id': id,
    'type': 'line',
    'source': MapPart.road,
    'filter': [
      '==',
      ['geometry-type'],
      'LineString',
    ],
    'layout': {'line-cap': 'round', 'line-join': 'round'},
    'paint': {'line-color': hex(color), 'line-width': width},
  };

  return jsonEncode({
    'version': 8,
    'glyphs': '$glyphs/{fontstack}/{range}.pbf',
    'sources': {
      'map': {'type': 'vector', 'url': 'pmtiles://$tiles'},
      MapPart.road: empty(),
      MapPart.pins: empty(),
      MapPart.rider: empty(),
    },
    'layers': [
      {
        'id': 'land',
        'type': 'background',
        'paint': {'background-color': hex(ink.land)},
      },
      area('park', 'landuse', among(_green), ink.park),
      area('water', 'water', [
        '==',
        ['geometry-type'],
        'Polygon',
      ], ink.water),
      area(
        'building',
        'buildings',
        [
          '!=',
          ['get', 'kind'],
          'address',
        ],
        ink.building,
        from: 15,
      ),
      street('path', kind('path'), ink.path, width(.3, .6, 4), from: 15),
      street('street', narrow, ink.street, width(.3, 1.6, 18), from: 12),
      street('avenue', wide, ink.avenue, width(1.2, 4, 26)),
      street('highway', highway, ink.highway, width(2, 6, 32)),
      road('road-edge', ink.paper, width(7, 9, 15)),
      road('road', ink.road, width(4.5, 6, 10)),
      label('landmark', 'pois', among(_landmarks), 11.5, ink.quiet, from: 15),
      label(
        'house',
        'buildings',
        kind('address'),
        11,
        ink.quiet,
        field: ['get', 'addr_housenumber'],
        from: 16.5,
      ),
      label(
        'area',
        'pois',
        among(['residential', 'administrative']),
        12.5,
        ink.quiet,
        from: 14,
      ),
      label(
        'street-name',
        'roads',
        narrow,
        12,
        ink.name,
        along: true,
        from: 15,
      ),
      label(
        'avenue-name',
        'roads',
        ['any', wide, highway],
        13,
        ink.name,
        along: true,
        from: 13,
      ),
      label(
        'place',
        'places',
        among(['neighbourhood', 'macrohood', 'locality']),
        [
          'interpolate', ['linear'], ['zoom'], //
          11, 12, 15, 16,
        ],
        ink.name,
        bold: true,
      ),
      {
        // Which way the road goes. Each mark says from how close it shows, so
        // there are never too many.
        'id': 'road-marks',
        'type': 'symbol',
        'source': MapPart.road,
        'filter': [
          'all',
          [
            '==',
            ['geometry-type'],
            'Point',
          ],
          [
            '>=',
            ['zoom'],
            ['get', 'from'],
          ],
        ],
        'layout': {
          'icon-image': MapPart.chevron,
          'icon-rotate': ['get', 'bearing'],
          'icon-rotation-alignment': 'map',
          'icon-allow-overlap': true,
          'icon-size': [
            'interpolate', ['linear'], ['zoom'], //
            13, .7, 17, 1,
          ],
        },
      },
      {
        'id': 'pins',
        'type': 'symbol',
        'source': MapPart.pins,
        'layout': {
          'icon-image': ['get', 'pin'],
          'icon-anchor': 'bottom',
          'icon-allow-overlap': true,
        },
      },
      {
        'id': 'rider',
        'type': 'symbol',
        'source': MapPart.rider,
        'layout': {
          'icon-image': MapPart.arrow,
          'icon-rotate': ['get', 'bearing'],
          'icon-rotation-alignment': 'map',
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
        },
      },
    ],
  });
}
