// A keyboard types the PIN (owner, 2026-12-05: "typing on the keypad
// sometimes works sometimes doesn't"). The sign-in screen listened through
// the focus, so a click anywhere else left it deaf, and the re-sign-in sheet
// had no keys at all. The pad now listens to the keyboard itself, through
// the app's one PIN keyboard handler (`MadarPinKeys`; owner, 2026-12-12:
// "still doesn't work sometimes"). Every PIN entry, scenario by scenario:
// apps/madar/test/pin_keyboard_test.dart.
import 'package:design_system/design_system.dart';
import 'package:feature_auth/src/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> typed;
  late int deletes;
  late int enters;

  Future<FocusNode> mount(WidgetTester tester, {bool enabled = true}) async {
    typed = [];
    deletes = 0;
    enters = 0;
    final elsewhere = FocusNode(debugLabel: 'elsewhere');
    addTearDown(elsewhere.dispose);
    final name = TextEditingController();
    addTearDown(name.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: Column(
            children: [
              // A button the person clicked: it took the focus.
              Focus(focusNode: elsewhere, child: const SizedBox(height: 8)),
              TextField(key: const ValueKey('name'), controller: name),
              PinPad(
                pin: typed.join(),
                onDigit: typed.add,
                onBackspace: () => deletes++,
                onEnter: () => enters++,
                enabled: enabled,
              ),
            ],
          ),
        ),
      ),
    );
    elsewhere.requestFocus();
    await tester.pump();
    return elsewhere;
  }

  // A computer, and a tablet with a keyboard clipped on.
  testWidgets(
    'digits, keypad, delete and Enter, with the focus elsewhere',
    (tester) async {
      final elsewhere = await mount(tester);
      expect(FocusManager.instance.primaryFocus, elsewhere);

      await tester.sendKeyEvent(LogicalKeyboardKey.digit1, character: '1');
      await tester.sendKeyEvent(LogicalKeyboardKey.numpad2, character: '2');
      // Num Lock off: the keypad's 3 arrives as Page Down.
      await tester.sendKeyEvent(
        LogicalKeyboardKey.pageDown,
        physicalKey: PhysicalKeyboardKey.numpad3,
      );
      // An Arabic keyboard's digit.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit4, character: '٤');
      expect(typed, ['1', '2', '3', '4']);

      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      expect(deletes, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(enters, 1);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'a held digit types once, Delete takes one back, the keypad Enter submits',
    (tester) async {
      await mount(tester);
      // Held a moment too long: one digit, not a run of them that fills the
      // pad, submits a wrong PIN and starts the wrong-PIN wait.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.digit7, character: '7');
      await tester.sendKeyRepeatEvent(
        LogicalKeyboardKey.digit7,
        character: '7',
      );
      await tester.sendKeyRepeatEvent(
        LogicalKeyboardKey.digit7,
        character: '7',
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit7);
      expect(typed, ['7']);

      // Delete (the keypad's . with Num Lock off) erases like Backspace, and
      // a held Backspace keeps erasing.
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(deletes, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.backspace);
      expect(deletes, 3);

      await tester.sendKeyEvent(
        LogicalKeyboardKey.numpadEnter,
        platform: 'linux',
      );
      expect(enters, 1);
      // Ctrl, Alt or Cmd with a digit is a shortcut, not a PIN digit.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1, character: '1');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(typed, ['7']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('a text field that has the focus keeps its keys', (tester) async {
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('name')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5, character: '5');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(typed, isEmpty);
    expect(enters, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('while the wrong-PIN wait runs the keys do nothing', (
    tester,
  ) async {
    await mount(tester, enabled: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5, character: '5');
    expect(typed, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
