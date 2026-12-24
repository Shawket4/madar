import 'package:flutter/widgets.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The edition has no member cards, so it carries no camera and asks for none.
class LoyaltyScanCapture extends StatelessWidget {
  const LoyaltyScanCapture({
    required this.onCaptured,
    required this.busy,
    this.error,
    super.key,
  });

  final Future<void> Function({String? token, String? phone}) onCaptured;
  final bool busy;
  final UiText? error;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
