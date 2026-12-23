// `/people` (the web's people-page.test.tsx).
import 'package:dashboard_api/dashboard_api.dart' show MyAuthz;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

void main() {
  testWidgets('one row per person, with what they can sign in to; the staff '
      'app alone is a row too', (tester) async {
    final b = AdminBackend();
    b.employee('hana')
      ..['user_id'] = null
      ..['name'] = 'Sara Ahmed'
      ..['app_access'] = true;
    b.db['users'].delete(SeedIds.user('hana'));
    final h = await pumpAdmin(tester, '/people?q=sara', backend: b);
    expect(find.text('Sara Ahmed'), findsOne);
    expect(find.text('Staff app'), findsWidgets);
    expect(find.text('Nothing'), findsNothing);
    await h.enterText(find.byType(DashSearchInput), 'karim branch');
    await tester.pump(const Duration(milliseconds: 400));
    await h.settle();
    expect(h.location.queryParameters['q'], 'karim branch');
    expect(find.text('Karim Adel'), findsOne);
    expect(find.text('Sara Ahmed'), findsNothing);
  });

  testWidgets('filters live in the address; Clear drops them; a role nobody '
      'holds falls back to everyone', (tester) async {
    final h = await pumpAdmin(tester, '/people?role=gone');
    expect(h.location.queryParameters, isEmpty);
    await h.tap(byKey('people-status'));
    await h.tap(top('Active').last);
    expect(h.location.queryParameters, {'status': 'active'});
    await h.tap(byKey('people-clear'));
    expect(h.location.queryParameters, isEmpty);
  });

  testWidgets('a row opens the person; Back finds the list as it was', (
    tester,
  ) async {
    final h = await pumpAdmin(tester, '/people?status=active&q=karim');
    await h.tap(find.text('Karim Adel'));
    expect(h.location.path, '/people/${SeedIds.user('karim')}');
    await h.tap(labelled('Back to People'));
    expect(h.location.queryParameters, {'status': 'active', 'q': 'karim'});
  });

  testWidgets('the owner reads Not set where nobody set a salary', (
    tester,
  ) async {
    final b = AdminBackend();
    b.employee('karim')
      ..['salary_set'] = false
      ..['base_salary_piastres'] = null;
    await pumpAdmin(tester, '/people?q=karim', backend: b);
    expect(find.text('Not set'), findsOne);
  });

  testWidgets('a manager: the accounts and staff of theirs, no Roles, and a '
      'link to it opens Everyone', (tester) async {
    await pumpAdmin(tester, '/people?tab=roles', persona: Persona.manager);
    expect(find.text('Roles'), findsNothing);
    expect(find.byType(DashDataTable<Never>), findsNothing);
    expect(find.text('Mariam Fathy'), findsOne);
  });

  testWidgets('nobody without a right to people gets in', (tester) async {
    final b = AdminBackend(persona: Persona.limited);
    b.server.on(
      'GET',
      '/authz/me',
      (req) => MockResponse.ok(
        const MyAuthz(
          askManager: [],
          epoch: 1,
          limits: {},
          capabilities: [],
          owner: false,
          platform: false,
          roleKinds: ['teller'],
          specVersion: 2,
          userId: 'x',
        ).toJson(),
      ),
    );
    await pumpAdmin(tester, '/people', persona: Persona.limited, backend: b);
    expect(
      find.text('Only people who manage accounts or staff can open this page.'),
      findsOne,
    );
  });

  testWidgets('half an answer is a failure, not people without an account', (
    tester,
  ) async {
    final b = AdminBackend();
    b.server.fail(
      'GET',
      usersRoute,
      MockResponse.error(500, 'Database error: down'),
    );
    final h = await pumpAdmin(tester, '/people', backend: b);
    expect(find.text('Karim Adel'), findsNothing);
    await h.tapText('Retry');
    expect(find.text('Karim Adel'), findsOne);
  });

  testWidgets('Departments: added, then deleted by its name', (tester) async {
    final h = await pumpAdmin(tester, '/people');
    await act(h, 'More actions', 'Departments');
    await h.enterText(find.byType(DashTextInput).last, 'Bakery');
    await h.tap(labelled('Add department'));
    expect(top('Bakery'), findsWidgets);
    await act(h, 'Actions for Bakery', 'Delete');
    expect(find.text('Delete the Bakery department?'), findsOne);
    await confirm(h, 'Delete');
    expect(find.text('Bakery'), findsNothing);
  });

  testWidgets('See who has it goes from a role to its people', (tester) async {
    final h = await pumpAdmin(tester, '/people?tab=roles');
    await h.tap(byKey('role-people'));
    expect(h.location.queryParameters['tab'], isNull);
    expect(h.location.queryParameters['role'], isNotNull);
    expect(find.text('Karim Adel'), findsOne);
    expect(find.text('Mariam Fathy'), findsNothing);
  });

  testWidgets('old addresses land here', (tester) async {
    final h = await pumpAdmin(tester, '/access/roles');
    expect(h.location.path, '/people');
    expect(find.text('New role'), findsOne);
    await h.go('/access/users?edit=${SeedIds.user('karim')}');
    expect(h.location.path, '/people/${SeedIds.user('karim')}');
    await h.go('/staff/employees?status=suspended');
    expect(h.location.queryParameters['status'], 'suspended');
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
    (DashSize.tablet, 'en'),
  ]) {
    for (final tab in PeopleTabName.values) {
      testWidgets('looks right: ${tab.name} ${size.name} $lang', (
        tester,
      ) async {
        final h = await pumpAdmin(
          tester,
          '/people${tab == PeopleTabName.everyone ? '' : '?tab=${tab.name}'}',
          size: size,
          locale: lang,
        );
        await h.shot('people/${tab.name}');
      });
    }
  }
}

enum PeopleTabName { everyone, roles, review }
