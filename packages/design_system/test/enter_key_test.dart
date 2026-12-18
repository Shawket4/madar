// Enter presses a form's or a dialog's main action on a computer (owner,
// 2026-12-05: "enter doesn't work for like the open till button").
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _onAComputer = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  late int pressed;
  late FocusNode elsewhere;

  /// A form: an amount with no Return of its own, and a spot the focus can
  /// rest on outside any field (a button the person clicked).
  Future<void> mount(WidgetTester tester, {bool enabled = true}) async {
    pressed = 0;
    elsewhere = FocusNode(debugLabel: 'elsewhere');
    addTearDown(elsewhere.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: MadarTheme.light(),
        home: Scaffold(
          body: MadarEnterKey(
            onEnter: enabled ? () => pressed++ : null,
            child: Column(
              children: [
                Focus(focusNode: elsewhere, child: const SizedBox(height: 8)),
                const MadarAmountField(amountMinor: 0, currencyCode: 'EGP'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    elsewhere.requestFocus();
    await tester.pump();
  }

  testWidgets('Enter presses it with no field focused', (tester) async {
    await mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 1);
    // Held: one press, not a burst.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(pressed, 2);
    // Ctrl+Enter is something else.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(pressed, 2);
  }, variant: _onAComputer);

  testWidgets("a field with no Return of its own takes the form's, once", (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byType(MadarAmountField));
    await tester.pump();
    // The key itself is the field's while it has the focus …
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 0);
    // … and its Return presses the form's action.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(pressed, 1);
  }, variant: _onAComputer);

  testWidgets('null: Enter does nothing (busy, blocked)', (tester) async {
    await mount(tester, enabled: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 0);
  }, variant: _onAComputer);

  testWidgets('a dialog over the form has the Enter; its primary answers', (
    tester,
  ) async {
    await mount(tester);
    final context = tester.element(find.byType(MadarAmountField));
    var confirmed = false;
    final answer = showMadarConfirm(
      context,
      title: 'Remove?',
      confirmLabel: 'Remove',
      cancelLabel: 'Cancel',
    ).then((v) => confirmed = v);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await answer;
    expect(confirmed, isTrue, reason: "the dialog's primary");
    expect(pressed, 0, reason: 'never the form under it');
  }, variant: _onAComputer);

  testWidgets('off a computer Enter does nothing', (tester) async {
    await mount(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 0);
  });
}
