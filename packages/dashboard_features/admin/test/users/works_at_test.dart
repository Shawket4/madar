// "Works at" on the New User form (web `works-at.ts`, `works-at-field.tsx`):
// the server refuses a branch manager's till account with no branch named, and
// a manager or production person with none works nowhere.
import 'package:dashboard_admin/src/area_seed.dart' show AdminTables;
import 'package:dashboard_admin/src/users/works_at.dart';
import 'package:dashboard_api/dashboard_api.dart' show UserRole;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<DashHarness> _new(
  WidgetTester tester, {
  Persona persona = Persona.owner,
  MockServer? server,
  MockDb? db,
  String locale = 'en',
}) => pumpUsers(
  tester,
  path: '$usersPath?edit=new',
  persona: persona,
  server: server,
  db: db,
  locale: locale,
);

Future<void> _fill(DashHarness h) async {
  await h.enterText(field('user-name'), 'Sara Lotfy');
  await h.enterText(field('user-pin'), '135790');
}

Future<void> _create(DashHarness h) => h.tap(field('user-submit'));

Map<String, Object?> _sent(DashHarness h) =>
    lastBody(h.server, listRoute, method: 'POST');

bool _ticked(WidgetTester tester, String branchId) =>
    tester.widget<DashCheckboxField>(field('works-at-$branchId')).value;

void main() {
  group('the rule', () {
    test('an owner may give a till role every branch, or only some', () {
      for (final r in [UserRole.teller, UserRole.waiter, UserRole.kitchen]) {
        expect(worksAtRule(r, creatorEverywhere: true), (
          ask: true,
          everywhere: true,
        ));
      }
    });

    test('someone who runs only some branches must name them', () {
      expect(worksAtRule(UserRole.teller, creatorEverywhere: false), (
        ask: true,
        everywhere: false,
      ));
    });

    test('a manager or production person with no place works nowhere: the '
        'places are always named', () {
      for (final r in [UserRole.branchManager, UserRole.production]) {
        expect(worksAtRule(r, creatorEverywhere: true), (
          ask: true,
          everywhere: false,
        ));
      }
    });

    test('an owner is never asked: they work everywhere', () {
      for (final r in [UserRole.orgAdmin, UserRole.superAdmin]) {
        expect(worksAtRule(r, creatorEverywhere: true).ask, isFalse);
      }
    });
  });

  testWidgets('a branch manager of two branches names one, and it is sent', (
    tester,
  ) async {
    final s = usersServer(persona: Persona.manager);
    final two = [SeedIds.maadi, SeedIds.zamalek];
    s.db[AdminTables.userBranches].insert({
      'id': mockUuid('karim-maadi'),
      'user_id': SeedIds.manager,
      'branch_id': SeedIds.maadi,
    }, timestamps: false);
    s.server.on(
      'GET',
      branchesRoute,
      (req) =>
          MockResponse.ok([for (final id in two) s.db['branches'].get(id)]),
    );
    final h = await _new(
      tester,
      persona: Persona.manager,
      server: s.server,
      db: s.db,
    );
    await _fill(h);
    expect(inSurface('Works at'), findsOneWidget);
    expect(inSurface('All branches'), findsNothing);
    expect(find.byType(DashCheckboxField), findsNWidgets(2));
    await _create(h);
    expect(inSurface('Choose at least one branch'), findsOneWidget);
    expect(h.server.callsTo(listRoute, method: 'POST'), isEmpty);
    await h.tap(field('works-at-${SeedIds.maadi}'));
    expect(inSurface('Choose at least one branch'), findsNothing);
    await _create(h);
    await h.expectToast('User created');
    expect(_sent(h)['branch_ids'], [SeedIds.maadi]);
  });

  testWidgets('with one branch it is already chosen', (tester) async {
    final h = await _new(tester, persona: Persona.manager);
    expect(find.byType(DashCheckboxField), findsOneWidget);
    expect(_ticked(tester, SeedIds.zamalek), isTrue);
    await _fill(h);
    await _create(h);
    await h.expectToast('User created');
    expect(_sent(h)['branch_ids'], [SeedIds.zamalek]);
  });

  testWidgets('an owner\'s teller works at every branch unless they say '
      'otherwise, and the form says so', (tester) async {
    final h = await _new(tester);
    await _fill(h);
    expect(inSurface('All branches'), findsOneWidget);
    expect(find.byType(DashCheckboxField), findsNothing);
    await _create(h);
    await h.expectToast('User created');
    expect(_sent(h).containsKey('branch_ids'), isFalse);
  });

  testWidgets('an owner can keep them to some branches', (tester) async {
    final h = await _new(tester);
    await _fill(h);
    await h.tap(inSurface('Only some'));
    await _create(h);
    expect(inSurface('Choose at least one branch'), findsOneWidget);
    await h.tap(field('works-at-${SeedIds.zamalek}'));
    await _create(h);
    await h.expectToast('User created');
    expect(_sent(h)['branch_ids'], [SeedIds.zamalek]);
  });

  testWidgets('another role starts again: a new branch manager is asked, an '
      'owner is not', (tester) async {
    final h = await _new(tester);
    await h.tap(inSurface('Only some'));
    await h.tap(field('works-at-${SeedIds.zamalek}'));
    await h.tap(field('user-role'));
    await pick(h, 'Branch Manager');
    expect(inSurface('All branches'), findsNothing);
    expect(_ticked(tester, SeedIds.zamalek), isFalse);
    await h.tap(field('user-role'));
    await pick(h, 'Organization Admin');
    expect(inSurface('Works at'), findsNothing);
  });

  testWidgets('the branches did not load: it says so, with Retry', (
    tester,
  ) async {
    final s = usersServer();
    s.server.fail(
      'GET',
      branchesRoute,
      MockResponse.error(400, 'boom'),
      times: null,
    );
    final h = await _new(tester, server: s.server, db: s.db);
    await h.tap(inSurface('Only some'));
    expect(inSurface('The branches didn\'t load.'), findsOneWidget);
    s.server.clearFailures();
    await h.tap(field('works-at-retry'));
    expect(field('works-at-${SeedIds.zamalek}'), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('is not asked when editing', (tester) async {
    await pumpUsers(tester, path: '$usersPath?edit=${uid('mariam')}');
    expect(inSurface('Works at'), findsNothing);
  });

  testWidgets('in Arabic', (tester) async {
    await _new(tester, locale: 'ar');
    for (final w in ['يعمل في', 'فروع محددة']) {
      expect(inSurface(w), findsOneWidget, reason: w);
    }
  });
}
