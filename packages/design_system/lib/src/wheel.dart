/// THE wheel: a vertical column of stops that snaps, like a time picker.
///
/// It is for an amount someone dials inside a short range (a coffee dose in
/// grams). The wheel does no arithmetic: every stop arrives as a ready label,
/// in order, and the wheel reports the INDEX it rests on. What a stop is
/// worth is its owner's business.
///
/// A finger, or a mouse pressed and dragged, turns it; each notch of a mouse
/// wheel moves it exactly one stop; the arrow keys, Page Up / Down, Home and
/// End step it once it has the focus; a tap on a neighbour moves to it; a
/// screen reader hears the wheel's name with the chosen stop and can increase
/// or decrease it.
library;

import 'dart:async';

import 'package:design_system/src/tokens/colors.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:design_system/src/tokens/motion.dart';
import 'package:design_system/src/tokens/typography.dart';
import 'package:design_system/src/touch.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A vertical wheel over [labels], resting on [index].
class MadarWheel extends StatefulWidget {
  /// Creates a wheel. [labels] must not be empty.
  const MadarWheel({
    required this.labels,
    required this.index,
    required this.onChanged,
    required this.semanticLabel,
    this.suffix,
    this.width = 128,
    super.key,
  });

  /// Every stop, in order, ready to show ("17.5").
  final List<String> labels;

  /// The stop the wheel rests on. Changing it from outside turns the wheel
  /// there without reporting it back.
  final int index;

  /// The stop the wheel came to rest on, or passed under the centre.
  final ValueChanged<int> onChanged;

  /// What is being dialled, already localised ("Coffee").
  final String semanticLabel;

  /// The unit word shown once, beside the chosen stop ("g").
  final String? suffix;

  /// The wheel's width.
  final double width;

  /// The height of one stop: a full touch target.
  static const double rowExtent = Metrics.stepper;

  /// Stops in view: the chosen one and one neighbour each side.
  static const int rowsInView = 3;

  @override
  State<MadarWheel> createState() => _MadarWheelState();
}

class _MadarWheelState extends State<MadarWheel> {
  late final FixedExtentScrollController _controller;

  /// The last stop told to the owner (or handed down by it).
  late int _reported;

  /// Turning to a stop the owner set: nothing passed on the way is reported.
  bool _following = false;
  bool _focused = false;

  /// The wheel's own focus: a press on it takes the keys, so the arrows turn
  /// it without tabbing there first.
  final FocusNode _focus = FocusNode(debugLabel: 'MadarWheel');

  /// The stop a step is turning the wheel to, while it turns: two quick
  /// notches (or key presses) go two stops, never one.
  int? _heading;

  /// A mouse wheel's movement not yet worth a stop (a high-resolution wheel
  /// or a fine scroll sends many small ones).
  double _wheelTravel = 0;

  /// The scroll that makes one stop: under a notch of any mouse wheel, so
  /// one notch is always exactly one stop (owner, 2026-12-05: a notch jumped
  /// two or three stops of 0.5 g).
  static const double _wheelNotch = 24;

  int get _last => widget.labels.length - 1;

  int _held(int i) => i.clamp(0, widget.labels.length - 1);

  @override
  void initState() {
    super.initState();
    _reported = _held(widget.index);
    _controller = FixedExtentScrollController(initialItem: _reported);
  }

  @override
  void didUpdateWidget(MadarWheel old) {
    super.didUpdateWidget(old);
    final want = _held(widget.index);
    if (want == _reported) return;
    // The owner moved it (another size was chosen): follow, quietly.
    _reported = want;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_turnTo(want, quiet: true));
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _turnTo(int stop, {bool quiet = false}) async {
    if (!_controller.hasClients) return;
    final to = _held(stop);
    if (to == _controller.selectedItem) return;
    if (quiet) _following = true;
    _heading = to;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToItem(to);
    } else {
      await _controller.animateToItem(
        to,
        duration: MotionSpec.standardDuration,
        curve: MotionSpec.standardCurve,
      );
    }
    // A later step may have taken over the turn: only the last one clears it.
    if (_heading == to) _heading = null;
    if (quiet) _following = false;
  }

  void _passed(int stop) {
    if (_following || stop == _reported) return;
    _reported = stop;
    MadarHaptics.selection();
    widget.onChanged(stop);
  }

  /// Where the wheel is, or is already turning to.
  int get _at => _heading ?? _reported;

  void _step(int by) => unawaited(_turnTo(_at + by));

  /// A mouse wheel over the wheel: one notch, one stop. Taken only when the
  /// wheel can move that way; at an end the sheet around it scrolls instead.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;
    final by = dy > 0 ? 1 : -1;
    final next = _at + by;
    if (next < 0 || next > _last) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_wheelTravel != 0 && _wheelTravel.sign != dy.sign) _wheelTravel = 0;
      _wheelTravel += dy;
      if (_wheelTravel.abs() < _wheelNotch) return;
      _wheelTravel = 0;
      // At once, not animated: while the list turns it lets no pointer reach
      // its stops, and the next notch would scroll its pixels instead.
      final to = _held(_at + by);
      if (!_controller.hasClients || to == _controller.selectedItem) return;
      _heading = null;
      _controller.jumpToItem(to);
    });
  }

  String _said(int i) {
    final label = widget.labels[_held(i)];
    final suffix = widget.suffix;
    return suffix == null || suffix.isEmpty ? label : '$label $suffix';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final at = _held(widget.index);
    const height = MadarWheel.rowExtent * MadarWheel.rowsInView;
    final suffix = widget.suffix;
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      value: _said(at),
      increasedValue: at < _last ? _said(at + 1) : null,
      decreasedValue: at > 0 ? _said(at - 1) : null,
      onIncrease: at < _last ? () => _step(1) : null,
      onDecrease: at > 0 ? () => _step(-1) : null,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          focusNode: _focus,
          onShowFocusHighlight: (on) => setState(() => _focused = on),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowDown): _WheelStep(1),
            SingleActivator(LogicalKeyboardKey.arrowUp): _WheelStep(-1),
            SingleActivator(LogicalKeyboardKey.pageDown): _WheelStep(
              MadarWheel.rowsInView,
            ),
            SingleActivator(LogicalKeyboardKey.pageUp): _WheelStep(
              -MadarWheel.rowsInView,
            ),
            SingleActivator(LogicalKeyboardKey.home): _WheelStep.first(),
            SingleActivator(LogicalKeyboardKey.end): _WheelStep.last(),
          },
          actions: {
            _WheelStep: CallbackAction<_WheelStep>(
              onInvoke: (step) {
                unawaited(
                  _turnTo(switch (step.end) {
                    _WheelEnd.first => 0,
                    _WheelEnd.last => _last,
                    null => _at + step.by,
                  }),
                );
                return null;
              },
            ),
          },
          child: Listener(
            onPointerDown: (_) => _focus.requestFocus(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // A tap on a neighbour turns to it: which ROW was tapped, counted
              // from the middle one.
              onTapUp: (tap) {
                final rows =
                    ((tap.localPosition.dy - height / 2) / MadarWheel.rowExtent)
                        .round();
                if (rows != 0) _step(rows);
              },
              child: SizedBox(
                width: widget.width,
                height: height,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // The chosen stop's band: a raised row with a rule round
                    // it, so it reads on the paper and on a sunk sheet body.
                    Container(
                      height: MadarWheel.rowExtent,
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(Radii.sm),
                        border: Border.all(
                          color: _focused ? colors.accent : colors.border,
                          width: _focused ? 2 : 1,
                        ),
                      ),
                    ),
                    // A mouse pressed and dragged turns it too: a computer's
                    // lists leave the mouse out of dragging by default, so a
                    // press-and-drag did nothing and only a tap moved it.
                    ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: PointerDeviceKind.values.toSet(),
                        scrollbars: false,
                      ),
                      child: ListWheelScrollView.useDelegate(
                        controller: _controller,
                        itemExtent: MadarWheel.rowExtent,
                        physics: const FixedExtentScrollPhysics(),
                        diameterRatio: 1.8,
                        overAndUnderCenterOpacity: 0.45,
                        onSelectedItemChanged: _passed,
                        childDelegate: ListWheelChildBuilderDelegate(
                          childCount: widget.labels.length,
                          // The mouse wheel is heard on each stop, under the
                          // list's own scrolling, so a notch is a stop and
                          // never the list's pixels.
                          builder: (context, i) => Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerSignal: _onPointerSignal,
                            child: Center(
                              child: Text(
                                widget.labels[i],
                                maxLines: 1,
                                textDirection: TextDirection.ltr,
                                style: MadarType.numLg.copyWith(
                                  fontSize: 18,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (suffix != null && suffix.isNotEmpty)
                      PositionedDirectional(
                        end: Space.md,
                        child: IgnorePointer(
                          child: Text(
                            suffix,
                            style: MadarType.bodySm.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _WheelEnd { first, last }

class _WheelStep extends Intent {
  const _WheelStep(this.by) : end = null;
  const _WheelStep.first() : by = 0, end = _WheelEnd.first;
  const _WheelStep.last() : by = 0, end = _WheelEnd.last;

  final int by;
  final _WheelEnd? end;
}
