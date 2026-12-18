// Shared set-up for the choice editor's tests: the menu area on a seeded mock
// server with the choice API switched ON (the default backend is one from
// before it), and small helpers for the editor's keyed controls.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/choices/choices_providers.dart';
import 'package:dashboard_catalog_menu/src/mock/choices_mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A seeded server with the menu area's handlers and the choice API on.
({MockServer server, MockDb db}) choicesServer({
  Persona persona = Persona.owner,
  bool choiceApi = true,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  if (choiceApi) registerChoicesMocks(server, db);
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

/// Lets the debounced preview fire and answer.
Future<void> previewSettles(DashHarness h) async {
  await h.tester.pump(choicePreviewDelay + const Duration(milliseconds: 60));
  await h.settle();
}

/// Taps the keyed button.
Future<void> press(DashHarness h, String key) => h.tap(byKey(key));

/// Whether the keyed [DashButton] can be pressed.
bool canPress(WidgetTester tester, String key) =>
    tester.widget<DashButton>(byKey(key)).onPressed != null;

List<MockCall> posts(DashHarness h) =>
    h.server.callsTo('/choices', method: 'POST');

Map<String, Object?> bodyOf(MockCall c) => (c.body! as Map).cast();
