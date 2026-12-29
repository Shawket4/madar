// Shared set-up for the choice editor's tests: the menu area on a seeded mock
// server (the choice API is part of the menu area's mocks), and small
// helpers for the editor's keyed controls.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/choices/choices_providers.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A seeded server with the menu area's handlers (the choice API is in them).
({MockServer server, MockDb db}) choicesServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  return (server: server, db: db);
}

Future<DashHarness> pumpChoices(
  WidgetTester tester, {
  String path = '/menu/groups?edit=new',
  Persona persona = Persona.owner,
  String locale = 'en',
  ({MockServer server, MockDb db})? seeded,
}) => DashHarness.pump(
  tester,
  areas: const [catalogMenuArea],
  path: path,
  persona: persona,
  locale: locale,
  server: (seeded ?? choicesServer(persona: persona)).server,
  db: (seeded ?? choicesServer(persona: persona)).db,
);

final Finder dialog = find.byType(ChoiceEditorDialog);

Finder byKey(String key) => find.byKey(ValueKey(key));

/// Types [text] into the field with [key] (the editable inside it).
Future<void> typeIn(DashHarness h, String key, String text) => h.enterText(
  find.descendant(of: byKey(key), matching: find.byType(EditableText)),
  text,
);

/// Focuses the box [key] and types [chars] one key at a time at the cursor;
/// `<` is Backspace.
Future<void> typeKeys(DashHarness h, String key, String chars) async {
  final editable = find.descendant(
    of: byKey(key),
    matching: find.byType(EditableText),
  );
  await h.tester.ensureVisible(editable);
  await h.tester.tap(editable);
  await h.tester.pump();
  var first = true;
  for (final ch in chars.split('')) {
    final v = h.tester
        .state<EditableTextState>(editable)
        .currentTextEditingValue;
    final sel = first || !v.selection.isValid
        ? TextSelection(baseOffset: 0, extentOffset: v.text.length)
        : v.selection;
    first = false;
    final back = ch == '<';
    final from = back && sel.isCollapsed
        ? (sel.start - 1).clamp(0, v.text.length)
        : sel.start;
    h.tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: v.text.replaceRange(from, sel.end, back ? '' : ch),
        selection: TextSelection.collapsed(offset: back ? from : sel.start + 1),
      ),
    );
    await h.tester.pump();
  }
}

/// Lets the debounced preview fire and answer.
Future<void> previewSettles(DashHarness h) async {
  await h.tester.pump(choicePreviewDelay + const Duration(milliseconds: 60));
  await h.settle();
}

/// The dialog's own buttons by what the tests call them; any other is keyed.
Finder _pressed(DashHarness h, String key) {
  final word = switch (key) {
    'choice-save' => 'choices.actions.save',
    'choice-cancel' => 'choices.actions.cancel',
    _ => null,
  };
  return word == null
      ? byKey(key)
      : find.descendant(
          of: dialog,
          matching: find.widgetWithText(DashButton, h.t(word)),
        );
}

/// Taps that button.
Future<void> press(DashHarness h, String key) => h.tap(_pressed(h, key));

/// Whether it can be pressed.
bool canPress(DashHarness h, String key) =>
    h.tester.widget<DashButton>(_pressed(h, key)).onPressed != null;

List<MockCall> posts(DashHarness h) =>
    h.server.callsTo('/choices', method: 'POST');

Map<String, Object?> bodyOf(MockCall c) => (c.body! as Map).cast();
