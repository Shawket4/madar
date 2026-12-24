/// Stands where MapLibre draws: the real one needs a phone. In the pictures it
/// shows streets drawn on this box in the app's own style, where there are
/// some (`TAYAR_MAP_PICTURES`), else the bare ground.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl_platform_interface/maplibre_gl_platform_interface.dart';
import 'package:tayar/map/map_files.dart';

/// A map of 6 October, as far as the app can tell.
const octoberMap = MapFiles(
  tiles: 'file:///no.pmtiles',
  glyphs: 'file:///no',
  southWest: (29.85, 30.80),
  northEast: (30.10, 31.10),
);

const _pictures = String.fromEnvironment('TAYAR_MAP_PICTURES');

/// Read before the pictures are taken: a widget test cannot wait for a file.
final _streets = <bool, ui.Image>{};

Future<void> loadStreets() async {
  if (_pictures.isEmpty) return;
  for (final dark in [false, true]) {
    final file = File('$_pictures-${dark ? 'dark' : 'light'}.png');
    if (!file.existsSync()) continue;
    final codec = await ui.instantiateImageCodec(await file.readAsBytes());
    _streets[dark] = (await codec.getNextFrame()).image;
  }
}

class FakeMap extends MapLibrePlatform {
  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => Builder(
    builder: (context) =>
        switch (_streets[Theme.of(context).brightness == Brightness.dark]) {
          final streets? => RawImage(image: streets, fit: BoxFit.cover),
          null => const SizedBox.expand(),
        },
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
