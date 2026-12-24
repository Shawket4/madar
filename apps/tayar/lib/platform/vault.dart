import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// This phone's key to its shop: in the Keychain or the Keystore, and nowhere
/// else. No backup takes it, and no other phone gets it.
abstract final class Vault {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  static const _token = 'tayar.phone_token';

  /// Null: this phone is connected to nobody, or its vault cannot be opened.
  /// Then the rider scans the code again; it never keeps the app from opening.
  static Future<String?> read() async {
    try {
      return await _storage.read(key: _token);
    } on Object {
      return null;
    }
  }

  /// Null forgets it.
  static Future<void> keep(String? token) async {
    try {
      await (token == null
          ? _storage.delete(key: _token)
          : _storage.write(key: _token, value: token));
    } on Object {
      // Kept nowhere else on purpose: the phone is connected until it closes.
    }
  }
}

const _install = 'tayar.install_id';

/// Who this install is, and the key it holds to a shop.
///
/// The id is made once: a phone belongs to one rider at a time, and this is how
/// the shop knows it is the same phone. An iPhone's Keychain outlives the app,
/// so what an install before this one left there is emptied out first.
Future<({String id, String? key})> thisInstall(SharedPreferences prefs) async {
  final kept = prefs.getString(_install);
  if (kept != null) return (id: kept, key: await Vault.read());
  await Vault.keep(null);
  final dice = math.Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      dice.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  await prefs.setString(_install, id);
  return (id: id, key: null);
}
