import 'dart:io';

// ExternalLibrary is only exported via the for_generated entrypoint; this
// package IS the binding layer, so the import is intentional.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:rust_bridge_tayar/src/generated/api/tayar.dart';
import 'package:rust_bridge_tayar/src/generated/frb_generated.dart';

/// The core on this phone: boots the Rust library once and passes each call on.
/// Nothing is decided here. A refusal is thrown as a [TayarRefusal].
class BridgeTayar {
  BridgeTayar._(this._core);

  final TayarBridge _core;

  static bool _ready = false;

  /// Opens what the phone holds. [dir] is a folder of the app's own, kept out
  /// of the phone's backups; [lang] counts until one is chosen with [setLang].
  static Future<BridgeTayar> open({
    required String dir,
    required String baseUrl,
    required String lang,
    required String installId,
    required String platform,
    String? model,
    String? appVersion,
  }) async {
    if (!_ready) {
      // On an iPhone the Rust library is linked INTO the app (Cargokit's
      // podspec), so its symbols are the process's own.
      await TayarRust.init(
        externalLibrary: Platform.isIOS
            ? ExternalLibrary.process(iKnowHowToUseIt: true)
            : null,
      );
      _ready = true;
    }
    return BridgeTayar._(
      await TayarBridge.open(
        dir: dir,
        baseUrl: baseUrl,
        lang: lang,
        installId: installId,
        platform: platform,
        model: model,
        appVersion: appVersion,
      ),
    );
  }

  /// Loads the library from a path: for a test on this machine against what
  /// `cargo build -p madar_frb_tayar` made.
  static Future<void> initForTest(String library) async {
    if (_ready) return;
    await TayarRust.init(externalLibrary: ExternalLibrary.open(library));
    _ready = true;
  }

  /// The token out of the phone's vault, at each start. The core never keeps
  /// it.
  void setToken(String? token) => _core.setToken(token: token);

  TayarPicture picture() => _core.picture();

  /// Answers the token, for the phone's vault.
  Future<String> connect(String code) => _core.connect(code: code);

  void startDemo() => _core.startDemo();

  Future<void> leave() => _core.leave();

  /// True: the picture changed.
  Future<bool> refresh() => _core.refresh();

  /// Kept once this completes; [flush] sends it.
  Future<void> say(String orderId, TayarWord word) =>
      _core.say(orderId: orderId, word: word);

  Future<void> unsay(String orderId) => _core.unsay(orderId: orderId);

  /// True: the picture changed.
  Future<bool> flush() => _core.flush();

  String? restLabel(String orderId, int cashMinor) =>
      _core.restLabel(orderId: orderId, cashMinor: cashMinor);

  Future<TayarRoad> road(String orderId, double lat, double lng) =>
      _core.road(orderId: orderId, lat: lat, lng: lng);

  /// The path of the branch's map on this phone; null: the shop has none.
  Future<String?> fetchMap() => _core.fetchMap();

  Future<void> registerPush(String token) => _core.registerPush(token: token);

  String messageFor(String orderId, String kind) =>
      _core.messageFor(orderId: orderId, kind: kind);

  String get lang => _core.lang();

  void setLang(String lang) => _core.setLang(lang: lang);

  String tr(String key, Map<String, String> args) => _core.tr(
    key: key,
    blanks: [for (final MapEntry(:key, :value) in args.entries) (key, value)],
  );
}
