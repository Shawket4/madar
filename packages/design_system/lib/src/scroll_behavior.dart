import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// How every list in the app scrolls, set once on each app's `MaterialApp`
/// (`scrollBehavior: const MadarScrollBehavior()`).
///
/// It is Material's behaviour with one thing a computer needs added: **a
/// mouse wheel scrolls a horizontal strip.** Flutter turns a wheel into
/// horizontal scrolling only while Shift is held, and does not let a mouse
/// drag a list. So on a Windows till worked with a mouse, everything past
/// the edge of a sideways strip (the orders waiting to be handed over, the
/// parked orders, a sheet's chips) was out of reach: no wheel, no drag, and
/// a scrollbar only while hovering a 4-pixel line. Over a horizontal list the
/// wheel now moves it, toward the end as the wheel turns down, in either
/// reading direction; once the list is at its end the wheel goes on to the
/// page around it, as it always did.
///
/// A trackpad's sideways swipe and Shift + wheel are the list's own, as
/// before. Touch is unchanged. A mouse still does not DRAG a list: a drag
/// inside a field selects its text, and a drag on a reorderable strip moves
/// the chip.
class MadarScrollBehavior extends MaterialScrollBehavior {
  const MadarScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final scrollbar = super.buildScrollbar(context, child, details);
    final controller = details.controller;
    if (axisDirectionToAxis(details.direction) != Axis.horizontal ||
        controller == null) {
      return scrollbar;
    }
    return MadarWheelToHorizontal(controller: controller, child: scrollbar);
  }
}

/// Turns a mouse wheel's up/down over [child] into scrolling [controller]'s
/// horizontal list (see [MadarScrollBehavior], which puts it around every
/// horizontal list; use it directly only for a list that builds its own
/// [ScrollConfiguration]).
class MadarWheelToHorizontal extends StatelessWidget {
  const MadarWheelToHorizontal({
    required this.controller,
    required this.child,
    super.key,
  });

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerSignal: _onSignal, child: child);

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // A trackpad (or a tilting wheel) already says sideways; the list's own
    // handler takes it. Only a plain up/down wheel is turned.
    if (event.kind != PointerDeviceKind.mouse) return;
    final delta = event.scrollDelta;
    if (delta.dy == 0 || delta.dx.abs() >= delta.dy.abs()) return;
    if (controller.positions.length != 1) return;
    final position = controller.position;
    // Pixels grow toward the list's end in both directions (an Arabic strip
    // runs right to left and its pixels grow leftward), so wheel-down moves
    // toward the end either way.
    final target = (position.pixels + delta.dy).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // At the end already: leave the wheel to the page around the strip.
    if (target == position.pixels) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      if (resolved is PointerScrollEvent) {
        position.pointerScroll(resolved.scrollDelta.dy);
      }
    });
  }
}
