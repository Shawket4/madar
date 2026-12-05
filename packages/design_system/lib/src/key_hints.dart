/// A hardware keyboard on the till: the helpers every screen's key handling
/// shares, and the legend — hold Alt and each control that has a key shows it,
/// so nobody has to memorise them.
///
/// Nothing here shows or changes anything without a keyboard attached, and
/// all of it is for a computer only ([madarOnDesktop]).
library;

import 'dart:async';

import 'package:design_system/src/tokens/colors.dart';
import 'package:design_system/src/tokens/dimens.dart';
import 'package:design_system/src/tokens/typography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Whether this till is a computer: Windows, Linux or macOS. The keyboard
/// shortcuts and their legend are for those only (owner, 2026-12-05): a
/// tablet or a phone keeps exactly its touch behaviour, a keyboard clipped
/// onto it included.
bool get madarOnDesktop => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.linux ||
  TargetPlatform.macOS => true,
  _ => false,
};

/// Whether a text field has the keyboard: its keys are its own.
bool madarTyping() {
  final focused = FocusManager.instance.primaryFocus?.context;
  return focused != null &&
      (focused.widget is EditableText ||
          focused.findAncestorWidgetOfExactType<EditableText>() != null);
}

final _digitKeys = <LogicalKeyboardKey, int>{
  LogicalKeyboardKey.digit0: 0,
  LogicalKeyboardKey.digit1: 1,
  LogicalKeyboardKey.digit2: 2,
  LogicalKeyboardKey.digit3: 3,
  LogicalKeyboardKey.digit4: 4,
  LogicalKeyboardKey.digit5: 5,
  LogicalKeyboardKey.digit6: 6,
  LogicalKeyboardKey.digit7: 7,
  LogicalKeyboardKey.digit8: 8,
  LogicalKeyboardKey.digit9: 9,
  LogicalKeyboardKey.numpad0: 0,
  LogicalKeyboardKey.numpad1: 1,
  LogicalKeyboardKey.numpad2: 2,
  LogicalKeyboardKey.numpad3: 3,
  LogicalKeyboardKey.numpad4: 4,
  LogicalKeyboardKey.numpad5: 5,
  LogicalKeyboardKey.numpad6: 6,
  LogicalKeyboardKey.numpad7: 7,
  LogicalKeyboardKey.numpad8: 8,
  LogicalKeyboardKey.numpad9: 9,
};

/// 0–9 as typed on any layout: the digit row, the numpad, or an Arabic
/// keyboard's Arabic-Indic digits. Null for any other key.
int? madarDigitOf(KeyEvent event) {
  final char = event.character;
  if (char != null && char.length == 1) {
    final unit = char.codeUnitAt(0);
    for (final zero in const [0x30, 0x660, 0x6F0]) {
      if (unit >= zero && unit <= zero + 9) return unit - zero;
    }
  }
  return _digitKeys[event.logicalKey];
}

/// F1–F12 as 1–12; null for any other key.
int? madarFunctionKeyOf(KeyEvent event) {
  const keys = [
    LogicalKeyboardKey.f1,
    LogicalKeyboardKey.f2,
    LogicalKeyboardKey.f3,
    LogicalKeyboardKey.f4,
    LogicalKeyboardKey.f5,
    LogicalKeyboardKey.f6,
    LogicalKeyboardKey.f7,
    LogicalKeyboardKey.f8,
    LogicalKeyboardKey.f9,
    LogicalKeyboardKey.f10,
    LogicalKeyboardKey.f11,
    LogicalKeyboardKey.f12,
  ];
  final i = keys.indexOf(event.logicalKey);
  return i < 0 ? null : i + 1;
}

/// Whether Enter (either one) was pressed.
bool madarIsEnter(KeyEvent event) =>
    event.logicalKey == LogicalKeyboardKey.enter ||
    event.logicalKey == LogicalKeyboardKey.numpadEnter;

/// The legend's switch: on while Alt is held by itself.
abstract final class MadarKeyLegend {
  /// Whether the keys are shown on their controls right now.
  static final ValueNotifier<bool> shown = ValueNotifier<bool>(false);

  /// Held this long before the legend shows: Alt on the way to another key
  /// (Alt+Tab, a typed character) never flashes it.
  static const Duration holdFor = Duration(milliseconds: 300);

  static Timer? _timer;

  /// Listen for Alt. Called as each [MadarKeyHint] mounts, so a screen with
  /// no hints costs nothing. Taken off first: registered twice it would
  /// answer every key twice, and a keyboard whose handlers were cleared (the
  /// test binding does, between tests) gets it back.
  static void ensureListening() {
    HardwareKeyboard.instance
      ..removeHandler(_onKey)
      ..addHandler(_onKey);
  }

  static void _hide() {
    _timer?.cancel();
    _timer = null;
    shown.value = false;
  }

  static bool _onKey(KeyEvent event) {
    final alt =
        event.logicalKey == LogicalKeyboardKey.altLeft ||
        event.logicalKey == LogicalKeyboardKey.altRight ||
        event.logicalKey == LogicalKeyboardKey.alt;
    if (!alt) {
      // Any other key ends it: Alt was on its way somewhere.
      _hide();
      return false;
    }
    if (event is KeyDownEvent) {
      _timer?.cancel();
      _timer = Timer(holdFor, () => shown.value = true);
    } else if (event is KeyUpEvent) {
      _hide();
    }
    // Taken: on Windows a bare Alt left to the system opens the window's
    // menu when it is let go, and the next key typed goes to that menu.
    return true;
  }
}

/// [child] with its key shown on its corner while the legend is on.
///
/// The words a control is known by stay as they are; this only adds the key
/// cap. [keys] is what is printed on the key ("F1", "Enter", "1").
class MadarKeyHint extends StatefulWidget {
  const MadarKeyHint({
    required this.keys,
    required this.child,
    this.alignment = AlignmentDirectional.topEnd,
    super.key,
  });

  final String keys;
  final Widget child;

  /// The corner of [child] the key cap sits on.
  final AlignmentDirectional alignment;

  @override
  State<MadarKeyHint> createState() => _MadarKeyHintState();
}

class _MadarKeyHintState extends State<MadarKeyHint> {
  @override
  void initState() {
    super.initState();
    if (madarOnDesktop) MadarKeyLegend.ensureListening();
  }

  @override
  Widget build(BuildContext context) {
    // A computer only: elsewhere Alt is left alone and nothing is drawn.
    if (!madarOnDesktop) return widget.child;
    final keys = widget.keys;
    final alignment = widget.alignment;
    return ValueListenableBuilder<bool>(
      valueListenable: MadarKeyLegend.shown,
      child: widget.child,
      builder: (context, shown, child) {
        if (!shown || keys.isEmpty) return child!;
        final colors = context.madarColors;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            PositionedDirectional(
              top: alignment.y <= 0 ? -Space.xs : null,
              bottom: alignment.y > 0 ? -Space.xs : null,
              start: alignment.start <= 0 ? -Space.xs : null,
              end: alignment.start > 0 ? -Space.xs : null,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.textPrimary,
                      borderRadius: BorderRadius.circular(Radii.xs),
                      border: Border.all(color: colors.surface),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: Space.xs + 2,
                        vertical: 2,
                      ),
                      child: Text(
                        keys,
                        textDirection: TextDirection.ltr,
                        style: MadarType.num.copyWith(
                          fontSize: 12,
                          color: colors.surface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
