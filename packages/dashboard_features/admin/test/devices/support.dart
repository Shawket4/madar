// Shared set-up for the device tests: a branch's Devices tab in the real app
// shell on the seeded mock server.
import 'package:dashboard_admin/dashboard_admin.dart';
import 'package:dashboard_admin/src/area_seed.dart';
import 'package:dashboard_admin/src/devices/devices_table.dart';
import 'package:dashboard_admin/src/shared/org_errors.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

export 'package:dashboard_admin/src/mock/devices_mock.dart' show DevicesRoutes;

void _mocks(MockServer server, MockDb db) => registerAdminMocks(server, db);

/// A branch's Devices tab.
String devicesOf(String branchId) => '/branches/$branchId?tab=devices';

/// Opens [branchId]'s Devices tab as [persona].
Future<DashHarness> pumpDevices(
  WidgetTester tester, {
  String? branchId,
  String query = '',
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  DevicesBackend? backend,
}) => DashHarness.pump(
  tester,
  areas: const [adminArea],
  path: '${devicesOf(branchId ?? SeedIds.zamalek)}$query',
  persona: persona,
  size: size,
  locale: locale,
  dark: dark,
  server: backend?.server,
  db: backend?.db,
);

/// A seeded server with the core's handlers, the area seed and the Devices
/// handlers, for a test that changes the data or the answers before the
/// page opens.
class DevicesBackend {
  DevicesBackend({Persona persona = Persona.owner}) {
    db = MockDb.seeded();
    server = MockServer(persona: persona, clock: db.clock);
    registerCoreMocks(server, db);
    _mocks(server, db);
  }

  late final MockDb db;
  late final MockServer server;

  MockTable get devices => db[AdminTables.devices];
  MockTable get codes => db[AdminTables.activationCodes];
  MockTable get clients => db[AdminTables.clientVersions];

  /// The typed API straight on the server (no app), for handler tests.
  DashboardApi get api => DashboardApi(server);
}

bool _keyed(Widget w, String prefix) =>
    w.key is ValueKey<String> &&
    (w.key! as ValueKey<String>).value.startsWith(prefix);

/// The device table's rows (one marker per row).
Finder deviceRows() => find.byWidgetPredicate((w) => _keyed(w, 'device-row-'));

/// The activation code cells.
Finder codeCells() =>
    find.byWidgetPredicate((w) => _keyed(w, 'activation-code-'));

/// The client rows.
Finder clientRows() => find.byWidgetPredicate((w) => _keyed(w, 'client-row-'));

/// The KPI card labelled [label].
DashStatCard kpi(WidgetTester tester, String label) => tester.widget(
  find.byWidgetPredicate((w) => w is DashStatCard && w.label == label).first,
);

/// [text] where a tap would land (the open dialog, sheet or menu; the page
/// under a dialog does not take taps).
Finder top(String text) => find.text(text).hitTestable();

/// A stamp cell showing [stamp] (its date and time may sit on two lines).
Finder stampShown(String stamp) =>
    find.byWidgetPredicate((w) => w is DevicesStamp && w.stamp == stamp);

/// The words the page shows for [response] (the web's `getErrorMessage`).
String wordsFor(DashHarness h, MockResponse response) => orgErrorWords(
  MockServer.toApiException(response),
  h.container.read(tProvider),
);

/// Texts containing [s].
Finder textHas(String s) => find.textContaining(s, findRichText: true);

/// The prefixes every invalidation on the realtime bus named, in order.
List<List<String>> watchInvalidations(DashHarness h) {
  final seen = <List<String>>[];
  final sub = h.container
      .read(realtimeBusProvider)
      .invalidations
      .listen(seen.add);
  addTearDown(sub.cancel);
  return seen;
}
