// A sheet's form over its buttons: why a press did nothing is between the two,
// in view, and the keyboard coming up takes neither the focus nor the words.

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const field = ValueKey('field');
  final said = find.byType(MadarRefusal);

  Future<void> pump(WidgetTester t, String? refusal) => t.pumpWidget(
    MaterialApp(
      theme: MadarTheme.light(),
      home: Scaffold(
        body: MadarSheetForm(
          refusal: refusal,
          form: const Column(
            children: [
              TextField(key: field),
              SizedBox(height: 900, child: Text('form')),
            ],
          ),
          buttons: MadarButton(label: 'Send', onTap: () {}),
        ),
      ),
    ),
  );

  testWidgets('the refusal is over the buttons, and a keyboard that leaves no '
      'room keeps the field being typed in', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(800, 480);
    addTearDown(t.view.reset);
    await pump(t, null);
    await t.tap(find.byKey(field));
    await t.enterText(find.byKey(field), 'typed');
    await pump(t, 'No.');
    await t.pumpAndSettle();
    expect(said.hitTestable(), findsOneWidget);
    expect(
      t.getBottomLeft(said).dy,
      lessThan(t.getTopLeft(find.byType(MadarButton)).dy),
    );

    t.view.viewInsets = const FakeViewPadding(bottom: 280);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('typed').hitTestable(), findsOneWidget);
    expect(
      t
          .state<EditableTextState>(find.byType(EditableText))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );
    await t.ensureVisible(find.byType(MadarButton));
    await t.pumpAndSettle();
    expect(find.byType(MadarButton).hitTestable(), findsOneWidget);

    // Said while the sheet scrolls: it comes into view with its button.
    await pump(t, 'No, again.');
    await t.pumpAndSettle();
    expect(said.hitTestable(), findsOneWidget);
    expect(find.byType(MadarButton).hitTestable(), findsOneWidget);
  });
}
