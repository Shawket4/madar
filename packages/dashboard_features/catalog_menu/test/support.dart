// Shared set-up for the menu area's page tests: the whole area through the real
// shell on the seeded mock server.
import 'dart:convert';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_core/dashboard_core.dart' show ScopePrefKeys;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Seeded = ({MockServer server, MockDb db});

/// A seeded server with the core's and the area's handlers. With [caps],
/// `/authz/me` grants exactly those (the server's own checks still follow the
/// persona).
Seeded menuServer({Persona persona = Persona.owner, List<String>? caps}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  if (caps != null) {
    server.on(
      'GET',
      '/authz/me',
      (req) => MockResponse.ok({
        'user_id': persona.userId,
        'capabilities': caps,
        'everywhere': caps,
        'ask_manager': <String>[],
        'limits': <String, Object>{},
        'owner': false,
        'platform': false,
        'role_kinds': persona.roleKinds,
        'epoch': 1,
        'spec_version': 2,
      }),
    );
  }
  return (server: server, db: db);
}

/// The app at [path], with [branch] in the top bar when given.
Future<DashHarness> pumpMenu(
  WidgetTester tester, {
  String path = '/menu/items',
  Seeded? seeded,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  String? branch,
}) => DashHarness.pump(
  tester,
  areas: const [catalogMenuArea],
  path: path,
  persona: seeded?.server.persona ?? Persona.owner,
  size: size,
  locale: locale,
  server: seeded?.server,
  db: seeded?.db,
  prefs: {
    if (branch != null)
      ScopePrefKeys.branch: jsonEncode({
        'org': SeedIds.sabahOrg,
        'branch': branch,
      }),
  },
);

/// The switch a screen reader calls [label].
Finder switchOf(String label) =>
    find.byWidgetPredicate((w) => w is DashSwitch && w.semanticLabel == label);

/// The button saying [label].
Finder button(String label) =>
    find.byWidgetPredicate((w) => w is DashButton && w.label == label);

/// Opens the ⋮ menu of the row called [name] and presses [act].
Future<void> rowAct(DashHarness h, String name, String act) async {
  await h.tap(
    find.descendant(
      of: find.byWidgetPredicate((w) => w is DashRowMenu && w.name == name),
      matching: find.byType(DashIconButton),
    ),
  );
  await h.tap(find.text(act).last);
}

/// The page's save bar, there only while it shows.
Finder get saveBar =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Bar');

/// [text] on the save bar.
Finder onSaveBar(String text) =>
    find.descendant(of: saveBar, matching: find.text(text));
