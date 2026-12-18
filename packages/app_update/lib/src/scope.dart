import 'package:app_update/src/controller.dart';
import 'package:flutter/widgets.dart';

/// Puts the app's [UpdateController] above its screens, so the settings
/// section and the overlay find it (and rebuild when it changes).
class UpdateScope extends InheritedNotifier<UpdateController> {
  /// The scope for [controller].
  const UpdateScope({
    required UpdateController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  /// The nearest controller, or `null` when the app has none (an `off`
  /// build may still have one; its widgets then draw nothing).
  static UpdateController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UpdateScope>()?.notifier;
}
