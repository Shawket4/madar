// Production by Madar in the Users unit (C6): the role is offered with the
// factory module, a new Production person needs email + password and no PIN
// and starts at the factory locations, and giving someone a Production role
// in their access sheet ticks the factory locations (not "All branches").
import 'package:dashboard_api/dashboard_api.dart' show BranchKind, UserRole;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// The factory the factory area's mock seeds (the same ids).
final String _factoryId = SeedIds.factory;

/// Sabah runs the factory module and has a Factory location.
void _runFactory(MockDb db) {
  final org = db['orgs'].find(SeedIds.sabahOrg)!;
  db['orgs'].update(SeedIds.sabahOrg, {
    'modules': [...(org['modules']! as List).cast<String>(), 'factory'],
  });
  final template = db['branches'].firstWhere(
    (b) => b['org_id'] == SeedIds.sabahOrg,
  )!;
  db['branches'].insert({
    ...template,
    'id': _factoryId,
    'name': 'Factory',
    'kind': BranchKind.factory_.toJson(),
    'code': 'FAC',
  });
}

/// A Production role of the org, as the roles list carries it.
void _addProductionRole(MockDb db) => db['roles'].insert({
  'id': mockUuid('role:sabah:production'),
  'org_id': SeedIds.sabahOrg,
  'key': 'production',
  'kind': 'production',
  'name_en': 'Production',
  'name_ar': 'الإنتاج',
  'is_system': true,
  'editable': false,
  'members': 0,
  'grants': <Object?>[],
});

List<String> _roleOptions(WidgetTester tester) => [
  for (final o
      in tester
          .widget<DashSelectField<Object?>>(
            find.byWidgetPredicate(
              (w) =>
                  w is DashSelectField && w.key == const ValueKey('user-role'),
            ),
          )
          .options)
    o.label,
];

Future<void> _type(DashHarness h, String key, String text) =>
    h.enterText(field(key), text);

void main() {
  testWidgets('Production is not a role to give without the factory module', (
    tester,
  ) async {
    await pumpUsers(tester, path: '$usersPath?edit=new');
    expect(_roleOptions(tester), isNot(contains('Production')));
  });

  testWidgets('with the factory module the Role field offers Production', (
    tester,
  ) async {
    final s = usersServer();
    _runFactory(s.db);
    await pumpUsers(
      tester,
      path: '$usersPath?edit=new',
      server: s.server,
      db: s.db,
    );
    expect(_roleOptions(tester), contains('Production'));
  });

  testWidgets('a new Production person: no PIN, email and password required, '
      'starts at the factory', (tester) async {
    final s = usersServer();
    _runFactory(s.db);
    final h = await pumpUsers(
      tester,
      path: '$usersPath?edit=new',
      server: s.server,
      db: s.db,
    );
    await h.tap(field('user-role'));
    await pick(h, 'Production');
    expect(field('user-pin'), findsNothing);
    await _type(h, 'user-name', 'Rasha Farouk');
    await h.tapKey(const ValueKey('user-submit'));
    expect(inSurface('Email is required'), findsOneWidget);
    expect(h.server.callsTo(listRoute, method: 'POST'), isEmpty);
    await _type(h, 'user-email', 'rasha@sabah.test');
    await h.tapKey(const ValueKey('user-submit'));
    expect(inSurface('Password is required'), findsOneWidget);
    await _type(h, 'user-password', 'Latte2026!');
    await h.tapKey(const ValueKey('user-submit'));
    final body = lastBody(h.server, listRoute, method: 'POST');
    expect(body['role'], UserRole.production.toJson());
    expect(body['pin'], isNull);
    expect(body['email'], 'rasha@sabah.test');
    expect(body['branch_ids'], [_factoryId]);
    await h.expectToast('User created');
  });

  testWidgets('the Users list labels a Production person', (tester) async {
    final s = usersServer();
    _runFactory(s.db);
    s.db['users'].insert({
      'id': uid('rasha'),
      'org_id': SeedIds.sabahOrg,
      'name': 'Rasha Farouk',
      'email': 'rasha@sabah.test',
      'role': 'production',
      'is_active': true,
    });
    await pumpUsers(tester, server: s.server, db: s.db);
    expect(onPage('Rasha Farouk'), findsOneWidget);
    expect(onPage('Production'), findsWidgets);
  });

  testWidgets('giving a person a Production role ticks the factory '
      'locations; All branches stays one tick away', (tester) async {
    final s = usersServer();
    _runFactory(s.db);
    _addProductionRole(s.db);
    final h = await pumpUsers(
      tester,
      path: '$usersPath?access=${uid('mariam')}',
      server: s.server,
      db: s.db,
    );
    await h.tapKey(const ValueKey('access-roles-edit'));
    Finder inRoles(String text) => find.descendant(
      of: find.byKey(const ValueKey('access-roles')),
      matching: find.text(text),
    );
    // The role just ticked is the last row: its boxes are the last of each.
    bool ticked(String label) => tester
        .widget<DashCheckChip>(
          find
              .ancestor(
                of: inRoles(label).last,
                matching: find.byType(DashCheckChip),
              )
              .first,
        )
        .value;
    await h.tap(inRoles('Production'));
    expect(ticked('Factory'), isTrue);
    expect(ticked('Zamalek'), isFalse);
    expect(ticked('All branches'), isFalse);
    final factoryBoxes = inRoles('Factory').evaluate().length;
    await h.tap(inRoles('All branches').last);
    expect(inRoles('Factory').evaluate().length, factoryBoxes - 1);
  });
}
