import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tayar/app.dart';
import 'package:tayar/data/mock_backend.dart';
import 'package:tayar/map.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/way.dart';

// The language and theme keep the names every Madar app uses.
const _localeKey = 'madar.locale';
const _themeKey = 'madar.theme';
const _signedInKey = 'tayar.demo_signed_in';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final backend = MockRiderBackend(
    signedIn: prefs.getBool(_signedInKey) ?? false,
    onSignedIn: ({required signedIn}) =>
        unawaited(prefs.setBool(_signedInKey, signedIn)),
  );
  final mapKey = await loadMapKey();
  final routesKey = await loadRoutesKey();
  runApp(
    ProviderScope(
      overrides: [
        backendProvider.overrideWithValue(backend),
        if (mapKey != null) ...[
          mapViewProvider.overrideWithValue(googleMap),
          // The free service while Google's is not open to this project.
          roadsProvider.overrideWithValue(
            routesKey == null
                ? GoogleRoads(mapKey).call
                : FreeRoads(routesKey).call,
          ),
          if (routesKey != null)
            roadsCreditProvider.overrideWithValue(FreeRoads.credit),
        ],
        localeProvider.overrideWith(
          () => LocaleNotifier(prefs.getString(_localeKey) ?? 'ar'),
        ),
        localePersisterProvider.overrideWithValue(
          (locale) => unawaited(prefs.setString(_localeKey, locale)),
        ),
        themeProvider.overrideWith(
          () => ThemeNotifier(ThemeChoice.parse(prefs.getString(_themeKey))),
        ),
        themePersisterProvider.overrideWithValue(
          (theme) => unawaited(prefs.setString(_themeKey, theme.name)),
        ),
      ],
      child: const TayarApp(),
    ),
  );
}
