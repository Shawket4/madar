import 'package:rust_bridge/rust_bridge.dart';

/// The edition has no push project: nothing is asked for and nothing arrives.
/// The live stream and the in-app alert are what ring its tills.
class PosPush {
  PosPush({
    required MadarBridge bridge,
    required Future<void> Function({
      required String title,
      required String body,
      required String tag,
    })
    post,
    required void Function() openQueue,
    required String locale,
  });

  static const bool supported = false;

  Future<void> start() async {}
  void language(String value) {}
  Future<void> forget() async {}
  Future<void> dispose() async {}
}
