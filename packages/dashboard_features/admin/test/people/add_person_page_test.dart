// `/people/new` (the web's add-person-page.test.tsx).
import 'package:dashboard_kit/dashboard_kit.dart';
import 'dart:ui' show CheckedState;

import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'people_support.dart';

const String _new = '/people/new';

Future<void> _add(DashHarness h, [String label = 'Add person']) => h.tap(
  find.byWidgetPredicate((w) => w is DashButton && w.label == label).last,
);

void main() {
  testWidgets('a teller: a name and a PIN, every branch unless said '
      'otherwise, and no staff record', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _new, backend: b);
    expect(byKey('add-email'), findsNothing);
    await h.enterText(byKey('add-name'), 'Samir');
    await h.enterText(byKey('add-pin'), '482913');
    await _add(h);
    await h.expectToast('Added');
    final sent = b.sent(usersRoute, method: 'POST');
    expect(sent['name'], 'Samir');
    expect(sent['role'], 'teller');
    expect(sent['pin'], '482913');
    expect(sent, isNot(contains('branch_ids')));
    expect(sent['client_ref'], isNotNull);
    expect(b.server.callsTo(staffRoute, method: 'POST'), isEmpty);
    expect(h.location.path, startsWith('/people/'));
    expect(find.text('Samir'), findsWidgets);
  });

  testWidgets('what is missing is said under its field, and nothing is sent', (
    tester,
  ) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _new, backend: b);
    await _add(h);
    expect(find.text('This field is required'), findsOne);
    expect(find.text('PIN is required'), findsOne);
    await h.tap(byKey('use-till'));
    await _add(h);
    expect(find.text('Tick at least one'), findsOne);
    expect(b.server.callsTo(usersRoute, method: 'POST'), isEmpty);
  });

  testWidgets('a branch manager names the branch', (tester) async {
    final b = AdminBackend(persona: Persona.manager);
    final h = await pumpAdmin(
      tester,
      _new,
      persona: Persona.manager,
      backend: b,
    );
    expect(byKey('works-at-all'), findsNothing);
  });

  testWidgets('the dashboard asks for an email and a password', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _new, backend: b);
    await h.tap(byKey('use-till'));
    await h.tap(byKey('use-dashboard'));
    await h.enterText(byKey('add-name'), 'Mona');
    await _add(h);
    expect(find.text('Email is required'), findsOne);
    expect(find.text('Choose at least one branch'), findsOne);
    await h.enterText(byKey('add-email'), 'mona@x.eg');
    await h.enterText(byKey('add-password'), 'long-enough');
    await h.tap(byKey('works-at-${SeedIds.maadi}'));
    await _add(h);
    await h.expectToast('Added');
    final sent = b.sent(usersRoute, method: 'POST');
    expect(sent['role'], 'branch_manager');
    expect(sent['branch_ids'], [SeedIds.maadi]);
    expect(sent, isNot(contains('pin')));
  });

  testWidgets('the staff app alone: one staff record with a canonical number, '
      'and no account', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _new, backend: b);
    await h.tap(byKey('use-till'));
    await h.tap(byKey('use-app'));
    final staff = tester.getSemantics(byKey('use-staff'));
    expect(staff.flagsCollection.isChecked, CheckedState.isTrue);
    await h.enterText(byKey('add-name'), 'Sara');
    await _add(h);
    expect(find.text('The staff app needs their WhatsApp number'), findsOne);
    await h.enterText(byKey('add-phone'), '0100 123 4567');
    await h.tap(byKey('works-at-${SeedIds.zamalek}'));
    await h.enterText(labelled('Monthly salary (EGP)').last, '9000');
    await _add(h);
    await h.expectToast(
      'Added. They sign in to the staff app with a WhatsApp code.',
    );
    final sent = b.sent(staffRoute, method: 'POST');
    expect(sent['name'], 'Sara');
    expect(sent['phone'], '201001234567');
    expect(sent['app_access'], isTrue);
    expect(sent['base_salary_piastres'], 900000);
    expect(b.server.callsTo(usersRoute, method: 'POST'), isEmpty);
  });

  testWidgets('a cashier who clocks in: both records, joined; when the second '
      'fails the account is never made twice', (tester) async {
    final b = AdminBackend();
    b.server.fail(
      'POST',
      staffRoute,
      MockResponse.error(409, 'Conflict: That number is in use.'),
    );
    final h = await pumpAdmin(tester, _new, backend: b);
    await h.tap(byKey('use-staff'));
    await h.enterText(byKey('add-name'), 'Samir');
    await h.enterText(byKey('add-pin'), '482913');
    await _add(h);
    expect(
      find.textContaining("Their account was made, the rest wasn't"),
      findsOne,
    );
    await _add(h);
    await h.expectToast('Added');
    expect(b.server.callsTo(usersRoute, method: 'POST'), hasLength(1));
    final sent = b.sent(staffRoute, method: 'POST');
    expect(sent['user_id'], isNotNull);
    expect(sent, isNot(contains('name')));
    expect(sent['app_access'], isFalse);
  });

  testWidgets('puts an existing account on the staff records, with its own '
      'number', (tester) async {
    final b = AdminBackend();
    final id = mockUuid('user:mostafa-kamal');
    final h = await pumpAdmin(tester, '$_new?user=$id', backend: b);
    expect(byKey('use-till'), findsNothing);
    await h.tap(byKey('works-at-${SeedIds.zamalek}'));
    await _add(h, 'Add to staff');
    await h.expectToast('Added');
    final sent = b.sent(staffRoute, method: 'POST');
    expect(sent['user_id'], id);
    expect(sent['phone'], '201110010101');
    expect(b.server.callsTo(usersRoute, method: 'POST'), isEmpty);
    expect(h.location.path, '/people/$id');
  });

  testWidgets('leaving with something typed asks', (tester) async {
    final h = await pumpAdmin(tester, _new);
    await h.enterText(byKey('add-name'), 'S');
    await h.tap(labelled('Back to People'));
    expect(find.text('Leave without saving?'), findsOne);
    await h.tapText('Leave');
    expect(h.location.path, '/people');
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    testWidgets('looks right ${size.name} $lang', (tester) async {
      final h = await pumpAdmin(tester, _new, size: size, locale: lang);
      await h.tap(byKey('use-app'));
      await h.shot('people/new');
    });
  }
}
