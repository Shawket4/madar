/// A hardware keyboard on the till: the helpers every screen's key handling
/// shares, and the legend — hold Alt and each control that has a key shows it,
/// so nobody has to memorise them.
///
/// Nothing here shows or changes anything without a keyboard attached, and
/// all of it is for a computer only ([madarOnDesktop]).
library;

import 'dart:async';

import 'package:design_system/src/tab_stack.dart';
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

/// Whether a key pressed now is for the page or surface at [context]: on a
/// computer, its tab is the tab shown, its route is the top of its navigator,
/// and no surface over the window (a sheet, a dialog, a menu) holds the
/// keyboard. The Done card, which blocks nothing, does not count. [own] is a
/// focus node in the screen's own tree (it tells which surface it is on).
///
/// What a screen's keys are gated on. They listen to the keyboard itself
/// ([HardwareKeyboard]), never through the focus: in the app the till's
/// other tabs are built beside the Sell screen, and whichever of them took
/// the focus first left the Sell screen's keys deaf on Windows (owner,
/// 2026-12-05: "the keyboard shortcuts don't work on windows; alt shows the
/// legends").
bool madarKeysAreFor(BuildContext context, FocusNode own) =>
    madarOnDesktop && madarKeysReach(context, own);

/// [madarKeysAreFor] on any device: for what a keyboard does on a tablet too
/// (a PIN typed on an iPad's keyboard).
bool madarKeysReach(BuildContext context, FocusNode own) {
  if (!context.mounted || !MadarPages.inFront(context)) return false;
  // Not `route.isCurrent`: the Done card is a route over the screen that
  // blocks nothing; the focus test below is what tells a surface over it.
  final route = ModalRoute.of(context);
  final primary = FocusManager.instance.primaryFocus;
  if (route == null || primary == null) return true;
  // The surface on the window each node belongs to: its ancestor just under
  // the root navigator. A sheet or a dialog takes the focus as it opens, so
  // the focus being in another surface means one is over this one.
  final root = Navigator.of(context, rootNavigator: true).focusNode;
  FocusNode? surfaceOf(FocusNode node) {
    if (node == root) return null;
    var under = node;
    for (final above in node.ancestors) {
      if (above == root) return under;
      under = above;
    }
    return null;
  }

  final theirs = surfaceOf(primary);
  return theirs == null || theirs == surfaceOf(own);
}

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

final _numpadKeys = <PhysicalKeyboardKey, int>{
  PhysicalKeyboardKey.numpad0: 0,
  PhysicalKeyboardKey.numpad1: 1,
  PhysicalKeyboardKey.numpad2: 2,
  PhysicalKeyboardKey.numpad3: 3,
  PhysicalKeyboardKey.numpad4: 4,
  PhysicalKeyboardKey.numpad5: 5,
  PhysicalKeyboardKey.numpad6: 6,
  PhysicalKeyboardKey.numpad7: 7,
  PhysicalKeyboardKey.numpad8: 8,
  PhysicalKeyboardKey.numpad9: 9,
};

/// 0–9 as typed on any layout: the digit row, the numpad (Num Lock on or
/// off: off, its keys arrive as arrows and Home / End), or an Arabic
/// keyboard's Arabic-Indic digits. Null for any other key.
int? madarDigitOf(KeyEvent event) {
  final char = event.character;
  if (char != null && char.length == 1) {
    final unit = char.codeUnitAt(0);
    for (final zero in const [0x30, 0x660, 0x6F0]) {
      if (unit >= zero && unit <= zero + 9) return unit - zero;
    }
  }
  return _digitKeys[event.logicalKey] ?? _numpadKeys[event.physicalKey];
}

/// Whether a digit came from the numeric keypad rather than the number row.
bool madarOnNumpad(KeyEvent event) =>
    _numpadKeys.containsKey(event.physicalKey);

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

/// THE keyboard of every PIN entry in the app: the sign-in pad, the
/// re-sign-in sheet, and every PIN field (a manager's approval, the review
/// batch, a clock-in at the till). One handler, so no PIN entry can be deaf
/// in a way another is not (owner, 2026-12-12: "Typing in the pin on a
/// computer still doesn't work sometimes").
///
/// It listens to the keyboard itself ([HardwareKeyboard]), never through the
/// focus: a click anywhere on a computer takes the focus out of a field, and
/// a field disabled while a wrong PIN is checked gives its focus up, and a
/// PIN typed through the focus went nowhere after either. A key is the PIN's
/// while its surface is in front ([madarKeysReach], on any device: a tablet
/// with a keyboard types its PIN too), no OTHER field holds the keyboard
/// ([madarTyping]; [field], the PIN's own field, does not count) and no
/// Ctrl, Alt or Cmd is held.
///
/// * A digit, on any layout ([madarDigitOf]: the number row, the keypad with
///   Num Lock on or off, Arabic-Indic digits) types once: a key held down
///   does not repeat into a PIN that then submits itself wrong and starts the
///   wrong-PIN wait.
/// * Backspace and Delete take the last digit back, held or not.
/// * Enter or the keypad's Enter submits ([onEnter]), once per press.
///
/// A PIN is a row of digits, not text to edit: on a computer the keys are
/// taken here with [field] focused too. On a tablet a focused field types
/// the way it always has. When two PIN entries could hear the same key, only
/// the one mounted last (the one on top) answers it.
class MadarPinKeys extends StatefulWidget {
  const MadarPinKeys({
    required this.onDigit,
    required this.onBackspace,
    required this.child,
    this.onEnter,
    this.enabled = true,
    this.field,
    super.key,
  });

  /// A digit typed, as "0"–"9".
  final ValueChanged<String> onDigit;

  /// Backspace or Delete.
  final VoidCallback onBackspace;

  /// Enter. Null: Enter is left to whatever else wants it.
  final VoidCallback? onEnter;

  /// False while the PIN is being checked or the wrong-PIN wait runs: the
  /// keys do nothing.
  final bool enabled;

  /// The PIN's own text field, when it has one: its having the focus is not
  /// "someone typing elsewhere".
  final FocusNode? field;

  final Widget child;

  @override
  State<MadarPinKeys> createState() => _MadarPinKeysState();
}

class _MadarPinKeysState extends State<MadarPinKeys> {
  /// Every PIN entry mounted now, oldest first. ONE keyboard handler serves
  /// them all, newest first, so a key is answered once.
  static final List<_MadarPinKeysState> _live = [];

  /// Tells which surface the entry is on ([madarKeysReach]); never focused.
  final FocusNode _own = FocusNode(
    debugLabel: 'MadarPinKeys',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _live.add(this);
    // Taken off first, as the legend does: a keyboard whose handlers were
    // cleared (the test binding does, between tests) gets it back, and it is
    // never there twice.
    HardwareKeyboard.instance
      ..removeHandler(_dispatch)
      ..addHandler(_dispatch);
  }

  @override
  void dispose() {
    _live.remove(this);
    if (_live.isEmpty) HardwareKeyboard.instance.removeHandler(_dispatch);
    _own.dispose();
    super.dispose();
  }

  static bool _dispatch(KeyEvent event) {
    for (final entry in _live.reversed.toList()) {
      if (entry._onKey(event)) return true;
    }
    return false;
  }

  /// Whether this entry took [event]; false leaves it to the next one down.
  bool _onKey(KeyEvent event) {
    final pressed = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        !mounted ||
        !widget.enabled ||
        pressed.isControlPressed ||
        pressed.isAltPressed ||
        pressed.isMetaPressed ||
        !madarKeysReach(context, _own)) {
      return false;
    }
    final field = widget.field;
    final ownField =
        field != null && FocusManager.instance.primaryFocus == field;
    // Another field has the keyboard: its keys are its own.
    if (madarTyping() && !ownField) return false;
    // A tablet types into its focused field the way it always has. On a
    // computer the keys are taken here even then (the field leaves its caret
    // and delete keys to this, [madarPinFieldKeys]): the keypad with Num Lock
    // off moves the caret instead of typing, and a held digit repeats.
    if (ownField && !madarOnDesktop) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      widget.onBackspace();
      return true;
    }
    if (madarIsEnter(event)) {
      final enter = widget.onEnter;
      if (enter == null) return false;
      if (event is KeyDownEvent) enter();
      return true;
    }
    final digit = madarDigitOf(event);
    if (digit == null) return false;
    if (event is KeyDownEvent) widget.onDigit('$digit');
    return true;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _own, child: widget.child);
}

/// The keys a PIN field leaves to [MadarPinKeys] on a computer: the caret
/// keys (the keypad's digits with Num Lock off arrive as these) and the two
/// delete keys. Bound to nothing inside the field, so a digit typed on the
/// keypad does not also move the caret, and a delete takes one digit, not
/// two.
const Map<ShortcutActivator, Intent> madarPinFieldKeys = {
  SingleActivator(LogicalKeyboardKey.arrowLeft): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.arrowRight): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.arrowUp): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.arrowDown): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.home): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.end): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.pageUp): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.pageDown): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.backspace): DoNothingIntent(),
  SingleActivator(LogicalKeyboardKey.delete): DoNothingIntent(),
};

/// Enter, on a computer, presses the main action of the form or dialog it
/// wraps (owner, 2026-12-05: "enter doesn't work for like the open till
/// button").
///
/// Enter presses [onEnter] while this surface has the keyboard
/// ([madarKeysAreFor]) and no field holds it. A kit field inside with no
/// Return of its own takes [onEnter] as its Return ([MadarEnterKey.of]), so
/// Enter typed in the field presses it too; a note keeps its Enter for a new
/// line. Null: Enter does nothing here now (busy, blocked).
class MadarEnterKey extends StatefulWidget {
  const MadarEnterKey({required this.onEnter, required this.child, super.key});

  final VoidCallback? onEnter;
  final Widget child;

  /// The action of the [MadarEnterKey] around [context], on a computer only.
  static VoidCallback? of(BuildContext context) => madarOnDesktop
      ? context.getInheritedWidgetOfExactType<_EnterScope>()?.onEnter
      : null;

  @override
  State<MadarEnterKey> createState() => _MadarEnterKeyState();
}

class _MadarEnterKeyState extends State<MadarEnterKey> {
  /// Tells which surface this is ([madarKeysAreFor]); never takes the focus.
  final FocusNode _own = FocusNode(
    debugLabel: 'MadarEnterKey',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    if (madarOnDesktop) HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _own.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    final enter = widget.onEnter;
    if (enter == null || event is! KeyDownEvent || !madarIsEnter(event)) {
      return false;
    }
    final pressed = HardwareKeyboard.instance;
    if (!mounted ||
        !madarKeysAreFor(context, _own) ||
        // A field's Enter is its own Return (this action, through the kit).
        madarTyping() ||
        pressed.isControlPressed ||
        pressed.isAltPressed ||
        pressed.isMetaPressed) {
      return false;
    }
    enter();
    return true;
  }

  @override
  Widget build(BuildContext context) => _EnterScope(
    onEnter: widget.onEnter,
    child: Focus(focusNode: _own, child: widget.child),
  );
}

class _EnterScope extends InheritedWidget {
  const _EnterScope({required this.onEnter, required super.child});

  final VoidCallback? onEnter;

  @override
  bool updateShouldNotify(_EnterScope old) => old.onEnter != onEnter;
}

/// The legend's switch: on while Alt is held by itself, or all the time.
abstract final class MadarKeyLegend {
  /// Whether Alt is held for the keys right now.
  static final ValueNotifier<bool> shown = ValueNotifier<bool>(false);

  /// The keys on their controls all the time, not only while Alt is held
  /// (owner, 2026-12-05: a Settings choice, on by default). The app sets it
  /// from the device's saved choice at boot.
  static final ValueNotifier<bool> always = ValueNotifier<bool>(true);

  /// Whether the keys show now.
  static bool get visible => shown.value || always.value;

  /// Fires when [visible] may have changed.
  static final Listenable changes = Listenable.merge([shown, always]);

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
    return ListenableBuilder(
      listenable: MadarKeyLegend.changes,
      child: widget.child,
      builder: (context, child) {
        if (!MadarKeyLegend.visible || keys.isEmpty) return child!;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            child!,
            PositionedDirectional(
              top: alignment.y <= 0 ? -Space.xs : null,
              bottom: alignment.y > 0 ? -Space.xs : null,
              start: alignment.start <= 0 ? -Space.xs : null,
              end: alignment.start > 0 ? -Space.xs : null,
              child: _KeyCap(keys),
            ),
          ],
        );
      },
    );
  }
}

/// The key alone, with room of its own beside a control's words, for a control
/// whose words reach the corner [MadarKeyHint] sits on. Nothing where no keys
/// show.
class MadarInlineKey extends StatefulWidget {
  /// Creates the key.
  const MadarInlineKey(this.keys, {super.key});

  /// What is printed on the key.
  final String keys;

  @override
  State<MadarInlineKey> createState() => _MadarInlineKeyState();
}

class _MadarInlineKeyState extends State<MadarInlineKey> {
  @override
  void initState() {
    super.initState();
    if (madarOnDesktop) MadarKeyLegend.ensureListening();
  }

  @override
  Widget build(BuildContext context) {
    if (!madarOnDesktop) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: MadarKeyLegend.changes,
      builder: (context, _) => MadarKeyLegend.visible
          ? _KeyCap(widget.keys)
          : const SizedBox.shrink(),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.keys);

  final String keys;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return IgnorePointer(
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
    );
  }
}
