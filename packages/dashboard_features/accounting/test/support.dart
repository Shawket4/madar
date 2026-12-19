// Shared set-up: the real app shell with the accounting area on the seeded
// mock server, opened as the owner on the accounting pages.
import 'package:dashboard_accounting/dashboard_accounting.dart';
import 'package:dashboard_accounting/src/mock/accounting_mock.dart';
import 'package:dashboard_accounting/src/routes.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The area without the settings supplements (those belong to the settings
/// page's own tests).
const DashArea testArea = DashArea(
  key: 'accounting',
  routes: accountingRoutes,
  registerMocks: registerAccountingMocks,
  i18nSupplements: [
    'packages/dashboard_accounting/assets/i18n/en.json',
    'packages/dashboard_accounting/assets/i18n/ar.json',
  ],
);

Future<DashHarness> pumpAccounting(
  WidgetTester tester, {
  String path = '/accounting/journal',
  Persona? persona = Persona.owner,
  MockServer? server,
  MockDb? db,
  String locale = 'en',
  List<Override> overrides = const [],
}) => DashHarness.pump(
  tester,
  areas: const [testArea],
  path: path,
  persona: persona,
  server: server,
  db: db,
  locale: locale,
  overrides: overrides,
);

/// A seeded server with the core's and the accounting handlers.
({MockServer server, MockDb db}) accountingServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerAccountingMocks(server, db);
  return (server: server, db: db);
}

/// The rent entry of the seed (posted, manual).
String get rentEntryId => AccountingIds.entry(16);
