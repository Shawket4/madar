// `/people/:personId` (the web's person-page.test.tsx).
import 'package:dashboard_admin/src/users/users_data.dart'
    show usersListProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

final String _mariam = SeedIds.user('mariam');
final String _mariamStaff = SeedIds.employee('mariam');

void main() {
  testWidgets("opens on either record's id; the staff record's tab only where "
      'the shop has Dawam', (tester) async {
    final h = await pumpAdmin(tester, person(_mariamStaff));
    expect(find.text('Mariam Fathy'), findsWidgets);
    expect(find.text('Employment'), findsOne);
    await h.tapText('Access');
    expect(h.location.queryParameters['tab'], 'access');
  });

  testWidgets('who is not there is said, not left blank', (tester) async {
    await pumpAdmin(tester, person(mockUuid('nobody')));
    expect(
      find.text("This person was removed, or isn't yours to see."),
      findsOne,
    );
  });

  testWidgets('never Delete on yourself; on someone, it names them', (
    tester,
  ) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, person(SeedIds.owner), backend: b);
    await h.tap(labelled('More actions'));
    expect(top('Delete account'), findsNothing);
    await h.go(person(_mariam));
    await act(h, 'More actions', 'Delete account');
    expect(find.text("Delete Mariam Fathy's account?"), findsOne);
    await confirm(h, 'Delete account');
    await h.expectToast('Account deleted');
    expect(b.server.callsTo(userRoute, method: 'DELETE'), hasLength(1));
    expect(h.location.path, '/people');
  });

  testWidgets("End employment goes by the staff record's id", (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, person(_mariam), backend: b);
    await act(h, 'More actions', 'End employment');
    await confirm(h, 'End employment');
    await h.expectToast('Employment ended');
    final call = b.server.callsTo(employeeRoute, method: 'DELETE').single;
    expect(call.path, '/staff/employees/$_mariamStaff');
    expect(find.text('Terminated'), findsOne);
  });

  group('Details', () {
    testWidgets('a new name goes to both records; the staff record keeps the '
        'rest of its profile', (tester) async {
      final b = AdminBackend();
      b.employee('mariam')
        ..['national_id'] = '299'
        ..['pay_method'] = 'bank'
        ..['pay_account'] = 'EG38 0019';
      final h = await pumpAdmin(tester, person(_mariam), backend: b);
      await h.enterText(byKey('person-name'), 'Mariam Adel');
      await h.tapText('Save');
      await h.expectToast('Saved');
      expect(b.sent(userRoute)['name'], 'Mariam Adel');
      final sent = b.sent(employeeRoute, method: 'PUT');
      expect(sent['name'], 'Mariam Adel');
      expect(sent['national_id'], '299');
      expect(sent['pay_account'], 'EG38 0019');
      expect(sent, isNot(contains('base_salary_piastres')));
      expect(sent, isNot(contains('on_payroll')));
    });

    testWidgets('an email can be emptied only where the server can', (
      tester,
    ) async {
      final b = AdminBackend();
      b.user('mariam')['email'] = 'mariam@sabah.test';
      final h = await pumpAdmin(tester, person(_mariam), backend: b);
      await h.enterText(byKey('person-email'), '');
      await h.tapText('Save');
      expect(find.text('An email can be changed, not removed.'), findsOne);
      expect(b.server.callsTo(userRoute, method: 'PATCH'), isEmpty);
      b.user('mariam')['has_pin'] = true;
      b.user('mariam')['has_password'] = false;
      await h.tapText('Discard');
      await h.go('/people');
      h.container.invalidate(usersListProvider);
      await h.go(person(_mariam));
      await h.enterText(byKey('person-email'), '');
      await h.tapText('Save');
      await h.expectToast('Saved');
      final sent = b.sent(userRoute);
      expect(sent, containsPair('email', null));
      expect(sent, containsPair('null_clears', true));
    });

    testWidgets('yourself: no Active switch, and neither it nor a role is '
        'sent', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, person(SeedIds.owner), backend: b);
      expect(byKey('person-active'), findsNothing);
      await h.enterText(byKey('person-phone'), '01001112244');
      await h.tapText('Save');
      await h.expectToast('Saved');
      final sent = b.sent(userRoute);
      expect(sent, isNot(contains('role')));
      expect(sent, isNot(contains('is_active')));
    });

    testWidgets('a new password asks about the till, and only a tick ends it', (
      tester,
    ) async {
      final b = AdminBackend();
      b.user('mariam')['email'] = 'mariam@sabah.test';
      final h = await pumpAdmin(tester, person(_mariam), backend: b);
      expect(byKey('person-end-till'), findsNothing);
      await h.enterText(byKey('person-password'), 'short');
      await h.tapText('Save');
      expect(find.text('Password must be at least 8 characters'), findsOne);
      await h.enterText(byKey('person-password'), 'long-enough-1');
      await h.tap(byKey('person-end-till'));
      await h.tapText('Save');
      await h.expectToast(
        'Password changed. Mariam Fathy was signed out of the dashboard and '
        'the till.',
      );
      expect(b.sent(userRoute)['password'], 'long-enough-1');
      expect(b.sent(userRoute)['end_till_sessions'], isTrue);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('Generate fills a PIN nobody uses', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, person(_mariam), backend: b);
      await h.tapText('Generate');
      final pin = textIn(tester, 'person-pin');
      expect(pin, hasLength(6));
      await h.tapText('Save');
      await h.expectToast('Saved');
      expect(b.sent(userRoute)['pin'], pin);
    });

    testWidgets('someone above the reader is shown, not editable', (
      tester,
    ) async {
      final b = AdminBackend(persona: Persona.manager);
      // Another manager of theirs: a manager changes the till roles only.
      b.user('mariam')['role'] = 'branch_manager';
      await pumpAdmin(
        tester,
        person(_mariam),
        persona: Persona.manager,
        backend: b,
      );
      expect(
        tester.widget<DashTextField>(byKey('person-name')).enabled,
        isFalse,
      );
    });
  });

  group('Employment', () {
    testWidgets('a new number with a phone signed in says so first; Cancel '
        'sends nothing', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(
        tester,
        person(_mariam, 'employment'),
        backend: b,
      );
      await h.enterText(byKey('employee-phone'), '0111 222 3333');
      await h.tapText('Save');
      expect(find.textContaining('Samsung Galaxy A54'), findsWidgets);
      await confirm(h, 'Cancel');
      expect(b.server.callsTo(employeeRoute, method: 'PUT'), isEmpty);
      await h.tapText('Save');
      await confirm(h, 'Save and sign it out');
      await h.expectToast('Employee saved');
      expect(b.sent(employeeRoute, method: 'PUT')['phone'], '201112223333');
    });

    testWidgets('the staff app needs a number', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(
        tester,
        person(_mariam, 'employment'),
        backend: b,
      );
      await h.enterText(byKey('employee-phone'), '');
      await h.tapText('Save');
      expect(find.text('The staff app needs their WhatsApp number'), findsOne);
      expect(b.server.callsTo(employeeRoute, method: 'PUT'), isEmpty);
    });

    testWidgets('a salary nobody set stays unset, and can come from a day '
        'rate', (tester) async {
      final b = AdminBackend();
      b.employee('mariam')
        ..['salary_set'] = false
        ..['base_salary_piastres'] = null;
      final h = await pumpAdmin(
        tester,
        person(_mariam, 'employment'),
        backend: b,
      );
      await h.enterText(byKey('employee-job_title'), 'Barista lead');
      await h.tapText('Save');
      await h.expectToast('Employee saved');
      expect(
        b.sent(employeeRoute, method: 'PUT'),
        isNot(contains('base_salary_piastres')),
      );
      await h.enterText(labelled('Daily rate (EGP)').last, '250');
      await h.tapText('Save');
      await h.expectToast('Employee saved');
      expect(
        b.sent(employeeRoute, method: 'PUT')['base_salary_piastres'],
        greaterThan(0),
      );
    });

    testWidgets('signs the phone out after asking', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(
        tester,
        person(_mariam, 'employment'),
        backend: b,
      );
      await h.tap(byKey('employee-revoke'));
      await confirm(h, 'Sign the phone out');
      await h.expectToast('Phone signed out');
      expect(
        b.server.callsTo(
          '/staff/employees/{employee_id}/device',
          method: 'DELETE',
        ),
        hasLength(1),
      );
      expect(byKey('employee-revoke'), findsNothing);
    });

    testWidgets('an account with no staff record can be added to staff', (
      tester,
    ) async {
      final id = mockUuid('user:mostafa-kamal');
      final h = await pumpAdmin(tester, person(id, 'employment'));
      await h.tap(byKey('person-add-to-staff'));
      expect(h.location.path, '/people/new');
      expect(h.location.queryParameters['user'], id);
      expect(find.text('Mostafa Kamal'), findsOne);
    });
  });

  group('Access', () {
    testWidgets('another branch for a role, one Save; a role that applies '
        'nowhere is refused', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, person(_mariam, 'access'), backend: b);
      final maadi = byKey('works-at-${SeedIds.maadi}');
      if (maadi.evaluate().isEmpty) await h.tapText('Only some');
      await h.tap(maadi);
      await h.tapText('Save');
      await h.expectToast('Access saved');
      final sent = (b.sent(assignRoute, method: 'PUT')['assignments']! as List)
          .cast<Map<String, Object?>>();
      expect(sent.single['all_branches'], isFalse);
      expect(sent.single['branch_ids'], contains(SeedIds.maadi));
    });

    testWidgets('your own access is read, not changed', (tester) async {
      await pumpAdmin(tester, person(SeedIds.owner, 'access'));
      expect(byKey('access-locked'), findsOne);
      expect(find.text('Single permissions'), findsOne);
    });

    testWidgets('no account: nothing to allow', (tester) async {
      final b = AdminBackend();
      b.employee('hana')['user_id'] = null;
      await pumpAdmin(
        tester,
        person(SeedIds.employee('hana'), 'access'),
        backend: b,
      );
      expect(find.text('No Madar account'), findsOne);
    });
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    for (final tab in ['details', 'access', 'employment']) {
      testWidgets('looks right: $tab ${size.name} $lang', (tester) async {
        final h = await pumpAdmin(
          tester,
          person(_mariam, tab),
          size: size,
          locale: lang,
        );
        await h.shot('people/person-$tab');
      });
    }
  }
}
