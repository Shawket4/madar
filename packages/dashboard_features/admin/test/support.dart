// The admin area as the app mounts it (`adminArea`), in the real shell on the
// seeded mock server; what its page tests share.
import 'package:dashboard_admin/dashboard_admin.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

export 'package:dashboard_api/mock.dart';
export 'package:dashboard_core/testing.dart';

/// A seeded server with the core's and the area's handlers, for a test that
/// changes the data or the answers before the page opens.
class AdminBackend {
  AdminBackend({Persona persona = Persona.owner}) {
    db = MockDb.seeded();
    server = MockServer(persona: persona, clock: db.clock);
    registerCoreMocks(server, db);
    registerAdminMocks(server, db);
  }

  late final MockDb db;
  late final MockServer server;

  /// The branch row named [name].
  Map<String, Object?> branch(String name) =>
      db['branches'].rows.firstWhere((r) => r['name'] == name);

  /// Adds a location with nothing selling there.
  Map<String, Object?> addLocation({
    String name = 'Obour Warehouse',
    String kind = 'warehouse',
    bool active = true,
  }) => locate(db, name: name, kind: kind, active: active);

  static Map<String, Object?> locate(
    MockDb db, {
    String name = 'Obour Warehouse',
    String kind = 'warehouse',
    bool active = true,
  }) {
    final row = <String, Object?>{
      'id': db.newId('branches'),
      'org_id': SeedIds.sabahOrg,
      'code': name.replaceAll(' ', '').substring(0, 5).toUpperCase(),
      'name': name,
      'address': 'Industrial Zone A, Obour City',
      'timezone': 'Africa/Cairo',
      'is_active': active,
      'geo_radius_meters': 200,
      'old_bill_hours': 3,
      'kind': kind,
      'created_at': db.nowIso,
      'updated_at': db.nowIso,
    };
    db['branches'].insert(row, timestamps: false);
    return row;
  }

  /// The body of the last [method] call to [route].
  Map<String, Object?> sent(String route, {String method = 'PATCH'}) {
    final calls = server.callsTo(route, method: method);
    expect(calls, isNotEmpty, reason: 'no $method $route');
    return (calls.last.body! as Map).cast<String, Object?>();
  }
}

Future<DashHarness> pumpAdmin(
  WidgetTester tester,
  String path, {
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  AdminBackend? backend,
}) => DashHarness.pump(
  tester,
  areas: const [adminArea],
  path: path,
  persona: persona,
  size: size,
  locale: locale,
  dark: dark,
  server: backend?.server,
  db: backend?.db,
);

Finder byKey(String k) => find.byKey(ValueKey(k));

/// [text] where a tap would land (the open dialog, panel or menu).
Finder top(String text) => find.text(text).hitTestable();

/// The control a screen reader calls [label].
Finder labelled(Pattern label) => find.bySemanticsLabel(label);

/// The switch under the field [k].
DashSwitch switchOf(WidgetTester tester, String k) => tester.widget(
  find.descendant(of: byKey(k), matching: find.byType(DashSwitch)),
);

Finder toggle(String k) =>
    find.descendant(of: byKey(k), matching: find.byType(DashSwitch));

/// The text in the field [k].
String textIn(WidgetTester tester, String k) => tester
    .widget<EditableText>(
      find.descendant(of: byKey(k), matching: find.byType(EditableText)),
    )
    .controller
    .text;

/// Opens the ⋮ named [menu] and presses [act].
Future<void> act(DashHarness h, Pattern menu, String act) async {
  await h.tap(labelled(menu));
  await h.tap(top(act));
}

/// The branches of Sabah, typed.
Branch branchOf(Map<String, Object?> row) => Branch.fromJson(row);
