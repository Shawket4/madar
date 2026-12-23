// Shared set-up: the real app shell with the factory area on the seeded mock
// server, opened as the owner on the Factory's pages.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_factory/dashboard_factory.dart';
import 'package:flutter_test/flutter_test.dart';

Future<DashHarness> pumpFactory(
  WidgetTester tester, {
  String path = '/factory/orders',
  Persona? persona = Persona.owner,
  MockServer? server,
  MockDb? db,
  DashSize size = DashSize.desktop,
  String locale = 'en',
}) => DashHarness.pump(
  tester,
  areas: const [factoryArea],
  path: path,
  persona: persona,
  server: server,
  db: db,
  size: size,
  locale: locale,
);

/// A seeded server with the core's and the factory's handlers.
({MockServer server, MockDb db}) factoryServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerFactoryMocks(server, db);
  // The dialogs also read the catalog and the factory's stock, which the
  // inventory area answers in the app.
  for (final route in const [
    '/inventory/orgs/{org_id}/catalog',
    '/inventory/branches/{branch_id}/stock',
  ]) {
    server.on('GET', route, (_) => MockResponse.ok(const <Object?>[]));
  }
  return (server: server, db: db);
}
