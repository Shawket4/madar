// The kit's PIN field (a manager's approval, the review batch, a clock-in at
// the till) types from a computer's keyboard whether it has the focus or not
// (owner, 2026-12-12: "Typing in the pin on a computer still doesn't work
// sometimes"). On a computer a click outside a field takes its focus, and a
// field turned off while its PIN is checked gives its focus up; the field
// typed only through the focus, so after either the PIN went nowhere. It now
// types through the app's one PIN keyboard handler, `MadarPinKeys`.
//
// `_key` delivers a key the way the desktop engine does: to the app's key
// handlers first; only a key nobody handled reaches a focused field as text.
import 'package:design_system/design_system.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _onAComputer = TargetPlatformVariant.only(TargetPlatform.windows);

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  String? character,
  PhysicalKeyboardKey? physicalKey,
}) async {
  final handled = await tester.sendKeyEvent(
    key,
    character: character,
    physicalKey: physicalKey,
  );
  final primary = FocusManager.instance.primaryFocus;
  if (!handled && character != null) {
    for (final field in tester.stateList<EditableTextState>(
      find.byType(EditableText),
    )) {
      if (field.widget.focusNode != primary) continue;
      final value = field.textEditingValue;
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value.text + character,
          selection: TextSelection.collapsed(
            offset: value.text.length + character.length,
          ),
        ),
      );
    }
  }
  await tester.pump();
}

void main() {
  late TextEditingController pin;
  late TextEditingController note;
  late List<String> submitted;

  Future<void> mount(WidgetTester tester, {bool twoPins = false}) async {
    pin = TextEditingController();
    note = TextEditingController();
    submitted = [];
    addTearDown(pin.dispose);
    addTearDown(note.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: Column(
            children: [
              const Text('Ask a manager'),
              MadarField(
                key: const ValueKey('note'),
                controller: note,
                placeholder: 'Why',
              ),
              MadarField(
                key: const ValueKey('pin'),
                controller: pin,
                placeholder: 'Manager PIN',
                kind: MadarFieldKind.pin,
                maxLength: 6,
                autofocus: true,
                onSubmitted: submitted.add,
              ),
              if (twoPins)
                MadarField(
                  controller: TextEditingController(),
                  placeholder: 'Your PIN',
                  kind: MadarFieldKind.pin,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a PIN field types from the keyboard after a click took its focus',
    (tester) async {
      await mount(tester);
      await tester.tap(
        find.text('Ask a manager'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(madarTyping(), isFalse, reason: 'the click took the focus');

      await _key(tester, LogicalKeyboardKey.digit1, character: '1');
      await _key(tester, LogicalKeyboardKey.numpad2, character: '2');
      // Num Lock off: the keypad's 1 arrives as End.
      await _key(
        tester,
        LogicalKeyboardKey.end,
        physicalKey: PhysicalKeyboardKey.numpad1,
      );
      await _key(tester, LogicalKeyboardKey.digit4, character: '٤');
      expect(pin.text, '1214');
      await _key(tester, LogicalKeyboardKey.delete);
      await _key(tester, LogicalKeyboardKey.backspace);
      expect(pin.text, '12');
      // Ctrl with a digit is a shortcut.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await _key(tester, LogicalKeyboardKey.digit9, character: '9');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(pin.text, '12');
      await _key(tester, LogicalKeyboardKey.enter);
      expect(submitted, ['12']);

      // Another field with the focus keeps its keys.
      await tester.tap(find.byKey(const ValueKey('note')));
      await tester.pump();
      await _key(tester, LogicalKeyboardKey.digit5, character: '5');
      expect(note.text, '5');
      expect(pin.text, '12');
    },
    variant: _onAComputer,
  );

  testWidgets(
    'a PIN field turned off while it had the focus takes it back, and types',
    (tester) async {
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      pin = TextEditingController();
      addTearDown(pin.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: MadarTheme.light(),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: enabled,
              builder: (context, on, _) => MadarField(
                controller: pin,
                placeholder: 'Manager PIN',
                kind: MadarFieldKind.pin,
                enabled: on,
                autofocus: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      FocusNode focus() =>
          tester.widget<EditableText>(find.byType(EditableText)).focusNode;
      expect(focus().hasFocus, isTrue, reason: 'focused on open');

      // A wrong PIN is checked: the field turns off, then on again, cleared.
      enabled.value = false;
      await tester.pumpAndSettle();
      expect(focus().hasFocus, isFalse, reason: 'a disabled field lets go');
      enabled.value = true;
      await tester.pumpAndSettle();
      expect(focus().hasFocus, isTrue, reason: 'back for the next PIN');
      await _key(tester, LogicalKeyboardKey.digit3, character: '3');
      expect(pin.text, '3');
    },
    variant: _onAComputer,
  );

  testWidgets('of two PIN fields on one screen, one answers a key', (
    tester,
  ) async {
    await mount(tester, twoPins: true);
    await tester.tap(find.text('Ask a manager'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.digit8, character: '8');
    final texts = tester
        .widgetList<TextField>(find.byType(TextField))
        .map((f) => f.controller!.text)
        .toList();
    expect(texts.where((t) => t == '8'), hasLength(1), reason: '$texts');
  }, variant: _onAComputer);
}
