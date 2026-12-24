import 'package:flutter/services.dart';

/// What is asked of the phone itself (MainActivity.kt, AppDelegate.swift).
abstract final class Phone {
  static const _phone = MethodChannel('tayar/phone');

  /// How many want the screen lit. One that starts anew does not wait for its
  /// last end, so the two can come the wrong way round.
  static var _lit = 0;

  /// Keeps the screen lit until everybody who asked for it lets it sleep.
  static Future<void> awake({required bool on}) {
    _lit += on ? 1 : -1;
    return _ask<void>('awake', _lit > 0).then((_) {});
  }

  /// The sound of an order, for news that come while the app is open.
  static Future<void> ring() => _ask<void>('ring').then((_) {});

  /// Which phone this is, for the cashier to tell it from another, and which
  /// version of the app. Null when the phone does not say.
  static Future<({String? model, String? version})> about() async {
    final said = await _ask<Map<Object?, Object?>>('about');
    return (
      model: said?['model'] as String?,
      version: said?['version'] as String?,
    );
  }

  static Future<T?> _ask<T>(String what, [Object? how]) async {
    try {
      return await _phone.invokeMethod<T>(what, how);
    } on PlatformException {
      // The phone dims, or stays quiet: nothing depends on it.
    } on MissingPluginException {
      // A test, or a desktop.
    }
    return null;
  }
}
