// `/settings/riders` through the real app shell on the mock server.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/mock/riders_mock.dart';
import 'package:dashboard_setup/src/riders/rider_dialog.dart';
import 'package:dashboard_setup/src/riders/riders_data.dart';
import 'package:dashboard_setup/src/riders/riders_page.dart';
import 'package:flutter_test/flutter_test.dart';

import 'delivery/support.dart' show atBranch, byKey, lastBody, typeIn;
import 'support.dart';

Future<DashHarness> _pump(
  WidgetTester tester, {
  String query = '',
  Persona persona = Persona.owner,
  String locale = 'en',
  DashSize size = DashSize.desktop,
}) => pumpSetup(
  tester,
  path: '${RidersPage.path}$query',
  persona: persona,
  locale: locale,
  size: size,
);

Finder _in(Finder f) =>
    find.descendant(of: find.byType(RidersPage), matching: f);

void main() {
  test('a draft keeps what the server holds, and knows its limits', () {
    const d = RulesDraft(pay: PayChoice.percent, amount: 100);
    expect(d.valid, isTrue);
    expect(d.toRules().pay!.value, 10000);
    expect(RulesDraft.of(d.toRules()), d);
    expect(d.withAmount(100.5).valid, isFalse);
    expect(d.withAmount(null).valid, isFalse);
    expect(
      d.withPay(PayChoice.fixed).withAmount(10001).valid,
      isFalse,
    );
  });

  testWidgets('lists the riders, and only a branch\'s own under it', (
    tester,
  ) async {
    final h = await _pump(tester);
    expect(_in(find.text('Karim Saad')), findsOneWidget);
    expect(_in(find.text('عمر فتحي')), findsOneWidget);
    expect(_in(find.text('Rules for the whole business')), findsOneWidget);
    await h.go('${RidersPage.path}${atBranch(SeedIds.maadi)}');
    expect(_in(find.text('Karim Saad')), findsNothing);
    expect(_in(find.text('عمر فتحي')), findsOneWidget);
  });

  testWidgets('saves the rules of the branch in the header', (tester) async {
    final h = await _pump(tester, query: atBranch(SeedIds.maadi));
    await typeIn(h, 'rid-amount-fixed', '30');
    await h.tap(byKey('rid-rules-save'));
    expect(lastBody(h, 'PUT', RidersRoutes.rules), {
      'branch_id': SeedIds.maadi,
      'rules': {
        'pay': {'kind': 'fixed', 'value': 3000},
      },
    });
    expect(
      tester.widget<DashButton>(byKey('rid-rules-save')).onPressed,
      isNull,
      reason: 'saved: nothing left to save',
    );
    await h.flushTimers();
  });

  testWidgets('adds a rider; the same number twice says why', (tester) async {
    final h = await _pump(tester);
    await h.tap(byKey('rid-add'));
    expect(find.byType(RiderDialog), findsOneWidget);
    await typeIn(h, 'rid-name', 'Sami');
    await typeIn(h, 'rid-phone', '01001112233');
    await h.tap(byKey('rid-branch-${SeedIds.maadi}'));
    await h.tap(byKey('rid-save'));
    expect(find.byType(RiderDialog), findsOneWidget);
    expect(find.text(h.t('errors.codes.RIDER_EXISTS')), findsOneWidget);
    await typeIn(h, 'rid-phone', '01555555555');
    await h.tap(byKey('rid-save'));
    expect(find.byType(RiderDialog), findsNothing);
    expect(_in(find.text('Sami')), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('a cashier is refused in place and nothing is asked', (
    tester,
  ) async {
    final h = await _pump(tester, persona: Persona.limited);
    expect(byKey('rid-restricted'), findsOneWidget);
    expect(h.server.callsTo(RidersRoutes.riders), isEmpty);
  });

  for (final size in [DashSize.phone, DashSize.desktop]) {
    testWidgets('lays out in Arabic at ${size.name}', (tester) async {
      await _pump(tester, locale: 'ar', size: size);
      expect(tester.takeException(), isNull);
    });
  }
}
