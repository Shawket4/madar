// Shared set-up: the real app shell with the accounting area on the seeded
// mock server, opened as the owner on the accounting pages.
import 'package:dashboard_accounting/dashboard_accounting.dart';
import 'package:dashboard_accounting/src/mock/accounting_mock.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// The area without the settings supplements (those belong to the settings
/// page's own tests).
const DashArea testArea = DashArea(
  key: 'accounting',
  routes: accountingRoutes,
  registerMocks: _registerMocks,
  i18nSupplements: [
    'packages/dashboard_accounting/assets/i18n/en.json',
    'packages/dashboard_accounting/assets/i18n/ar.json',
  ],
);

/// The entry dialog also asks for suppliers, which the inventory area answers
/// in the app.
void _registerMocks(MockServer server, MockDb db) {
  registerAccountingMocks(server, db);
  server.on(
    'GET',
    '/purchasing/orgs/{org_id}/suppliers',
    (_) => MockResponse.ok(const <Object?>[]),
  );
}

Future<DashHarness> pumpAccounting(
  WidgetTester tester, {
  String path = '/accounting/journal',
  Persona? persona = Persona.owner,
  MockServer? server,
  MockDb? db,
  String locale = 'en',
  DashSize size = DashSize.desktop,
  List<Override> overrides = const [],
}) => DashHarness.pump(
  tester,
  areas: const [testArea],
  path: path,
  persona: persona,
  server: server,
  db: db,
  locale: locale,
  size: size,
  overrides: overrides,
);

/// A seeded server with the core's and the accounting handlers.
({MockServer server, MockDb db}) accountingServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  _registerMocks(server, db);
  return (server: server, db: db);
}

/// The rent entry of the seed (posted, manual).
String get rentEntryId => AccountingIds.entry(16);
