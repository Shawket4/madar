// Shared set-up for the setup area's tests: the whole app (router, frame,
// gates) with this area's pages and mocks, through DashHarness.
//
// ALWAYS pump through [pumpSetup] (or pass [setupTestArea] yourself): inside
// this package's own tests its assets are not under `packages/dashboard_setup/`,
// so the real `setupArea`'s supplement keys would not load and every
// supplement word would fail the harness as missing.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_setup/dashboard_setup.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// [setupArea] as this package's own tests load it: the same pages and
/// mocks, the supplement tables by their unprefixed keys.
final DashArea setupTestArea = DashArea(
  key: setupArea.key,
  routes: setupArea.routes,
  registerMocks: setupArea.registerMocks,
  i18nSupplements: [
    for (final k in setupArea.i18nSupplements)
      k.replaceFirst('packages/dashboard_setup/', ''),
  ],
);

/// The app at [path] with the setup area on the mock server. Screenshots go
/// to `<FDASH_SHOTS>/setup/<page>/…`.
Future<DashHarness> pumpSetup(
  WidgetTester tester, {
  String path = '/settings',
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  MockServer? server,
  MockDb? db,
  MockClock? clock,
  Map<String, String>? prefs,
  List<Override> overrides = const [],
}) => DashHarness.pump(
  tester,
  areas: [setupTestArea],
  path: path,
  persona: persona,
  size: size,
  locale: locale,
  dark: dark,
  server: server,
  db: db,
  clock: clock,
  prefs: prefs,
  overrides: overrides,
  shotArea: 'setup',
);

/// A seeded server with the core's and this area's mocks, for a test that
/// must hold, fail or inspect a route before the page opens:
///
/// ```dart
/// final m = setupMockServer();
/// final gate = m.server.hold('GET', '/delivery/settings');
/// final h = await pumpSetup(tester, path: '/settings/delivery',
///     server: m.server, db: m.db);
/// ```
({MockServer server, MockDb db}) setupMockServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerSetupMocks(server, db);
  return (server: server, db: db);
}

/// `/authz/me` grants exactly [caps] (the server's own checks still follow
/// the persona).
void grantOnly(MockServer server, List<String> caps) {
  final p = server.persona;
  server.on(
    'GET',
    '/authz/me',
    (req) => MockResponse.ok({
      'user_id': p.userId,
      'capabilities': caps,
      'everywhere': caps,
      'ask_manager': <String>[],
      'limits': <String, Object>{},
      'owner': false,
      'platform': false,
      'role_kinds': p.roleKinds,
      'epoch': 1,
      'spec_version': 2,
    }),
  );
}

/// The one Save of the page, in the bar at its foot. It shows once something
/// changed.
Finder get saveButton => find.widgetWithText(DashButton, 'Save');

/// `PATCH /branches/{id}` as the admin area answers it, for a page here that
/// saves a branch: the fields are laid over the row.
void mockBranchPatch(MockServer server, MockDb db) => server.on(
  'PATCH',
  '/branches/{id}',
  (req) => MockResponse.ok(
    db['branches'].get(req.param('id'))
      ..addAll(req.body! as Map<String, Object?>),
  ),
);

/// Whatever [text] labels, inside [scope].
Finder inside(Finder scope, Finder f) =>
    find.descendant(of: scope, matching: f);
