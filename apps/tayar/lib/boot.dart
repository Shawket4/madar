import 'dart:io';

import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tayar/core/bridge_tayar.dart';
import 'package:tayar/platform/phone.dart';
import 'package:tayar/platform/push.dart';
import 'package:tayar/platform/vault.dart';
import 'package:tayar/providers.dart';

/// Where the server is. Another one:
/// `--dart-define=MADAR_API=http://10.0.2.2:8181`.
const _api = String.fromEnvironment(
  'MADAR_API',
  defaultValue: 'https://api.madar-pos.cloud',
);

const _theme = 'madar.theme';

/// Opens what this phone holds, with no signal needed: the core over its own
/// file, the key to the shop out of the vault, the chosen theme. The answer is
/// what the app is started with.
Future<List<Override>> boot() async {
  final prefs = await SharedPreferences.getInstance();
  final home = await getApplicationSupportDirectory();
  final about = await Phone.about();
  final (:id, :key) = await thisInstall(prefs);
  final core = await BridgeTayar.open(
    dir: home.path,
    baseUrl: _api,
    // Until the rider chooses; the core keeps that.
    lang: 'ar',
    installId: id,
    platform: Platform.isIOS ? 'ios' : 'android',
    model: about.model,
    appVersion: about.version,
    token: key,
    keepToken: Vault.keep,
  );
  return [
    tayarCoreProvider.overrideWithValue(core),
    themeProvider.overrideWith(
      () => ThemeNotifier(ThemeChoice.parse(prefs.getString(_theme))),
    ),
    themeKeeperProvider.overrideWithValue(
      (choice) => prefs.setString(_theme, choice.name),
    ),
    ringerProvider.overrideWith((ref) => ref.watch(pushProvider)),
  ];
}
