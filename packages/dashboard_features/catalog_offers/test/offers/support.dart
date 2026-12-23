// Shared set-up for Offers' own tests: the whole area through the real shell
// on the seeded mock server.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_offers/dashboard_catalog_offers.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Seeded = ({MockServer server, MockDb db});

/// A seeded server with the core's and the area's handlers. With [caps],
/// `/authz/me` grants exactly those (the server's own checks still follow the
/// persona).
Seeded offersServer({Persona persona = Persona.owner, List<String>? caps}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  catalogOffersArea.registerMocks!(server, db);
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

Future<DashHarness> pumpOffers(
  WidgetTester tester, {
  String path = '/offers',
  Seeded? seeded,
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => DashHarness.pump(
  tester,
  areas: const [catalogOffersArea],
  path: path,
  persona: seeded?.server.persona ?? Persona.owner,
  size: size,
  locale: locale,
  server: seeded?.server,
  db: seeded?.db,
);

/// The switch a screen reader calls [label].
Finder switchOf(String label) =>
    find.byWidgetPredicate((w) => w is DashSwitch && w.semanticLabel == label);

/// The button saying [label].
Finder button(String label) =>
    find.byWidgetPredicate((w) => w is DashButton && w.label == label);

/// The box a screen reader calls [label].
Finder box(String label) => find.byWidgetPredicate(
  (w) => w is DashTextInput && w.semanticLabel == label,
);

/// Opens the ⋮ menu of the row called [name] and picks [act].
Future<void> rowAct(DashHarness h, String name, String act) async {
  await h.tap(rowMenu(name));
  await h.tap(find.text(act).last);
}

/// The ⋮ of the row called [name].
Finder rowMenu(String name) => find.descendant(
  of: find.byWidgetPredicate((w) => w is DashRowMenu && w.name == name),
  matching: find.byType(DashIconButton),
);

/// The page's save bar, there only while it shows.
Finder get saveBar =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Bar');

/// [text] on the save bar.
Finder onSaveBar(String text) =>
    find.descendant(of: saveBar, matching: find.text(text));
