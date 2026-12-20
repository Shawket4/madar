import 'dart:async';
import 'dart:math';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tayar/app.dart';
import 'package:tayar/data/backend.dart';
import 'package:tayar/data/madar_backend.dart';
import 'package:tayar/data/mock_backend.dart';
import 'package:tayar/map.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/way.dart';

// The language and theme keep the names every Madar app uses.
const _localeKey = 'madar.locale';
const _themeKey = 'madar.theme';
const _signedInKey = 'tayar.demo_signed_in';
const _installKey = 'tayar.install_id';

/// Another server: `--dart-define=MADAR_API=http://localhost:8080`.
const _api = String.fromEnvironment(
  'MADAR_API',
  defaultValue: 'https://api.madar-pos.cloud',
);

/// Invented orders, no server: `--dart-define=MADAR_MOCK=true`.
const _demo = bool.fromEnvironment('MADAR_MOCK');

class _PhoneVault implements TokenVault {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  static const _key = 'tayar.device_token';

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } on Exception {
      // Unreadable (a restored phone): the rider signs in again.
      return null;
    }
  }

  @override
  Future<void> write(String? token) => token == null
      ? _storage.delete(key: _key)
      : _storage.write(key: _key, value: token);
}

/// A random UUID (version 4), kept for the life of this install.
Future<String> _installId(SharedPreferences prefs) async {
  final kept = prefs.getString(_installKey);
  if (kept != null) return kept;
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final hex = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  final id = [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
  await prefs.setString(_installKey, id);
  return id;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final RiderBackend backend;
  final Roads roads;
  if (_demo) {
    backend = MockRiderBackend(
      signedIn: prefs.getBool(_signedInKey) ?? false,
      onSignedIn: ({required signedIn}) =>
          unawaited(prefs.setBool(_signedInKey, signedIn)),
    );
    roads = osrmRoad;
  } else {
    final madar = MadarRiderBackend(
      send: sendTo(_api),
      vault: _PhoneVault(),
      installId: await _installId(prefs),
    );
    await madar.start();
    // Lives as long as the app does.
    AppLifecycleListener(
      onShow: () => madar.inFront(yes: true),
      onHide: () => madar.inFront(yes: false),
    );
    backend = madar;
    roads = madar.road;
  }
  final hasMap = await hasMapKey();
  runApp(
    ProviderScope(
      overrides: [
        backendProvider.overrideWithValue(backend),
        demoProvider.overrideWithValue(_demo),
        if (hasMap) ...[
          mapViewProvider.overrideWithValue(googleMap),
          roadsProvider.overrideWithValue(roads),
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
