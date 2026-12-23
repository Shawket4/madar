import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// How a floating window comes and goes: it **drops away**, a short slide and a
/// fade together, and it opens from the same place (owner, 2026-12-23; the
/// web's `lib/motion/recipes.ts`). Every dialog, confirm, side panel, menu,
/// popover and picker of the kit goes through here: [showDashWindow] for one
/// over the page, [DashDropAway] for one anchored to its trigger. Nothing
/// scales. Under reduced motion only the fade stays.
@immutable
class DashWindowMotion {
  const DashWindowMotion._(this.away, this.open, this.close);

  /// Moves [DashWindowMotion.drop] down.
  static const DashWindowMotion dialog = DashWindowMotion._(
    Offset(0, drop),
    Duration(milliseconds: 220),
    Duration(milliseconds: 160),
  );

  /// Towards the physical edge it stands on.
  static const DashWindowMotion panelRight = DashWindowMotion._(
    Offset(edge, 0),
    Duration(milliseconds: 220),
    Duration(milliseconds: 220),
  );
  static const DashWindowMotion panelLeft = DashWindowMotion._(
    Offset(-edge, 0),
    Duration(milliseconds: 220),
    Duration(milliseconds: 220),
  );

  /// Away from its trigger: down when it hangs under it, up when it stands
  /// over it.
  static const DashWindowMotion menuBelow = DashWindowMotion._(
    Offset(0, menu),
    Duration(milliseconds: 160),
    Duration(milliseconds: 160),
  );
  static const DashWindowMotion menuAbove = DashWindowMotion._(
    Offset(0, -menu),
    Duration(milliseconds: 160),
    Duration(milliseconds: 160),
  );

  /// A panel on the start or the end side of [context]'s reading direction.
  static DashWindowMotion panel(BuildContext context, {bool atEnd = true}) =>
      atEnd == (Directionality.of(context) == TextDirection.ltr)
      ? panelRight
      : panelLeft;

  static const double drop = 22;
  static const double edge = 60;
  static const double menu = 8;

  static const Curve openCurve = Cubic(0.22, 1, 0.36, 1);
  static const Curve closeCurve = Cubic(0.4, 0, 0.2, 1);

  /// Where it is when it is gone, from where it stands (physical).
  final Offset away;
  final Duration open;
  final Duration close;

  /// [open] and [close] for [context]: a fade alone is never longer than the
  /// short one.
  Duration openFor(BuildContext context) => _for(context, open);
  Duration closeFor(BuildContext context) => _for(context, close);

  static Duration _for(BuildContext context, Duration d) =>
      DashMotion.reduced(context) && d > DashMotion.fast ? DashMotion.fast : d;
}

/// [child] as [shown] says: 0 gone (faded out, [DashWindowMotion.away] from its
/// place), 1 there. The slide and the fade are one value, so neither can run
/// ahead of the other.
class DashDropAway extends StatefulWidget {
  const DashDropAway({
    required this.shown,
    required this.motion,
    required this.child,
    super.key,
  });

  /// The window's own time, linear: forward as it opens, back as it closes.
  final Animation<double> shown;

  /// Asked on every frame: a menu knows its side only once it is laid out.
  final DashWindowMotion Function() motion;
  final Widget child;

  @override
  State<DashDropAway> createState() => _DashDropAwayState();
}

class _DashDropAwayState extends State<DashDropAway> {
  // Kept while it lives: closed halfway through opening, it turns back on the
  // curve it is on instead of jumping to the other.
  late CurvedAnimation _eased = _ease();

  CurvedAnimation _ease() => CurvedAnimation(
    parent: widget.shown,
    curve: DashWindowMotion.openCurve,
    reverseCurve: DashWindowMotion.closeCurve.flipped,
  );

  @override
  void didUpdateWidget(DashDropAway old) {
    super.didUpdateWidget(old);
    if (old.shown == widget.shown) return;
    _eased.dispose();
    _eased = _ease();
  }

  @override
  void dispose() {
    _eased.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = DashMotion.reduced(context);
    return FadeTransition(
      opacity: _eased,
      child: AnimatedBuilder(
        animation: _eased,
        builder: (context, child) => Transform.translate(
          offset: still
              ? Offset.zero
              : widget.motion().away * (1 - _eased.value),
          child: child,
        ),
        // Moved as a painted layer, never repainted on the way.
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// Shows [builder]'s window over the page and its scrim, coming and going as
/// [motion]. The kit's dialogs, confirms and side panels; a page uses those.
Future<T?> showDashWindow<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  required DashWindowMotion motion,
  required Color barrierColor,
  required String barrierLabel,
  bool barrierDismissible = true,
}) => Navigator.of(context, rootNavigator: true).push<T>(
  _DashWindowRoute<T>(
    pageBuilder: (context, _, _) => builder(context),
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor,
    transitionDuration: motion.openFor(context),
    reverseTransitionDuration: motion.closeFor(context),
    transitionBuilder: (context, shown, _, child) =>
        DashDropAway(shown: shown, motion: () => motion, child: child),
  ),
);

class _DashWindowRoute<T> extends RawDialogRoute<T> {
  _DashWindowRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required this.reverseTransitionDuration,
    required super.transitionBuilder,
  });

  @override
  final Duration reverseTransitionDuration;
}
