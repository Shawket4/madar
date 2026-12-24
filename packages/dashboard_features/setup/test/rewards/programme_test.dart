// Rewards › Programme: one form over the rules and the two lists, one Save
// (the web's `programme-form.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/rewards/item_lists.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Finder _choice(String key, String label) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(label));

DashSaveBar _bar(WidgetTester tester) =>
    tester.widget(find.byType(DashSaveBar));

Future<void> _save(DashHarness h) async {
  _bar(h.tester).onSave!();
  await h.settle();
}

/// The writes of the form, in the order the server got them.
List<String> _writes(DashHarness h) => [
  for (final c in h.server.calls)
    if (c.method == 'PUT') c.path,
];

void main() {
  testWidgets('holds its size, what earns and what it gives; nothing to save', (
    tester,
  ) async {
    final h = await pumpRewards(tester);
    expect(pageText(h.t('rewards.tracks.size')), findsOneWidget);
    expect(pageText(h.t('rewards.tracks.earns')), findsWidgets);
    expect(pageText(h.t('rewards.tracks.gives')), findsWidgets);
    expect(inPage(find.byType(RewardItems)), findsOneWidget);
    expect(_bar(tester).dirty, isFalse);
  });

  testWidgets('a rule not in force hides its list', (tester) async {
    final h = await pumpRewards(tester);
    await h.tap(_choice('rewards-earns', h.t('rewards.tracks.everyOrder')));
    expect(find.byType(EarningItems), findsNothing);
    await h.tap(_choice('rewards-earns', h.t('rewards.tracks.everyItem')));
    expect(find.byType(EarningItems), findsOneWidget);
  });

  testWidgets('with "Any item" on, a listed reward keeps its price and stays '
      'on screen', (tester) async {
    final h = await pumpRewards(tester);
    await h.tap(_choice('rewards-gives', h.t('rewards.tracks.givesAny')));
    expect(find.byType(RewardItems), findsOneWidget);
    expect(find.textContaining('Everything else on the menu'), findsOneWidget);
  });

  testWidgets('points have no stamps to earn', (tester) async {
    final h = await pumpRewards(tester);
    await h.tap(_choice('loyalty-mode', h.t('loyalty.modePoints')));
    expect(find.byKey(const ValueKey('rewards-earns')), findsNothing);
    expect(pageText(h.t('rewards.tracks.firstReward')), findsOneWidget);
    expect(programField('earn_egp_per_point'), findsOneWidget);
  });

  testWidgets('Save sends only what changed: a reward\'s price is the rewards '
      'alone', (tester) async {
    final h = await pumpRewards(tester);
    final row = find.byWidgetPredicate(
      (w) => w is DashTextInput && '${w.key}'.contains('reward-cost-'),
    );
    await h.enterText(row.first, '9');
    expect(_bar(tester).dirty, isTrue);
    await _save(h);
    expect(_writes(h), [LoyaltyRoutes.rewards]);
    expect(_bar(tester).dirty, isFalse);
    await h.flushTimers();
  });

  testWidgets('the rules go first, whole, then the rest', (tester) async {
    final h = await pumpRewards(tester);
    await h.enterText(inputOf(programField('program_name')), 'Bean Club+');
    await h.enterText(
      find
          .byWidgetPredicate(
            (w) => w is DashTextInput && '${w.key}'.contains('reward-cost-'),
          )
          .first,
      '9',
    );
    await _save(h);
    expect(_writes(h), [LoyaltyRoutes.settings, LoyaltyRoutes.rewards]);
    final body = bodyOf(
      h.server.callsTo(LoyaltyRoutes.settings, method: 'PUT').single,
    );
    expect(body['program_name'], 'Bean Club+');
    // Whole: what the form does not show is carried too.
    expect(body.keys, containsAll(['terms', 'birthday_gift', 'require_otp']));
    await h.flushTimers();
  });

  testWidgets('a refusal stops it, is said, and nothing after it is sent', (
    tester,
  ) async {
    final b = loyaltyServer();
    b.server.on('PUT', LoyaltyRoutes.settings, (_) {
      return MockResponse.json(400, {'error': 'No such thing'});
    });
    final h = await pumpRewards(tester, backend: b);
    await h.enterText(inputOf(programField('program_name')), 'X');
    await h.enterText(
      find
          .byWidgetPredicate(
            (w) => w is DashTextInput && '${w.key}'.contains('reward-cost-'),
          )
          .first,
      '9',
    );
    await _save(h);
    expect(_writes(h), [LoyaltyRoutes.settings]);
    expect(_bar(tester).error, isNotNull);
    expect(_bar(tester).dirty, isTrue);
  });

  testWidgets('a bad size is refused here, beside its field', (tester) async {
    final h = await pumpRewards(tester);
    await h.enterText(inputOf(programField('default_reward_cost')), '0');
    await _save(h);
    expect(_writes(h), isEmpty);
    expect(pageText(h.t('loyalty.errors.positiveInt')), findsOneWidget);
    expect(_bar(tester).error, h.t('loyalty.fixErrors'));
  });

  testWidgets('Discard puts everything back', (tester) async {
    final h = await pumpRewards(tester);
    await h.enterText(inputOf(programField('program_name')), 'X');
    _bar(tester).onDiscard();
    await h.settle();
    expect(_bar(tester).dirty, isFalse);
    expect(find.text('X'), findsNothing);
  });

  testWidgets('with no branch picked: every branch without its own', (
    tester,
  ) async {
    final h = await pumpRewards(tester);
    expect(pageText(h.t('rewards.scope.all')), findsOneWidget);
    expect(find.byKey(const ValueKey('loyalty-revert')), findsNothing);
  });

  testWidgets('a branch with rules of its own says so, and can follow the '
      'business again after asking', (tester) async {
    final h = await pumpRewards(tester, branchId: SeedIds.zamalek);
    expect(
      pageText(h.t('rewards.scope.own', args: {'branch': 'Zamalek'})),
      findsOneWidget,
    );
    await h.tap(find.byKey(const ValueKey('loyalty-revert')));
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text(h.t('loyalty.revert')),
      ),
    );
    expect(
      h.server.callsTo(LoyaltyRoutes.settings, method: 'DELETE'),
      hasLength(1),
    );
    expect(
      pageText(h.t('rewards.scope.follows', args: {'branch': 'Zamalek'})),
      findsOneWidget,
    );
    // The toast that says so goes by itself.
    await tester.pump(const Duration(seconds: 10));
    await h.settle();
  });

  testWidgets('without loyalty.use everything is read-only', (tester) async {
    final b = loyaltyServer();
    grantOnly(b.server, const ['loyalty.read']);
    final h = await pumpRewards(tester, backend: b);
    expect(pageText(h.t('loyalty.readOnly')), findsOneWidget);
    expect(find.byKey(const ValueKey('reward-add')), findsNothing);
    final name = tester.widget<EditableText>(
      inputOf(programField('program_name')),
    );
    expect(name.readOnly, isTrue);
  });

  testWidgets('without either right the page is refused and asks nothing', (
    tester,
  ) async {
    final b = loyaltyServer();
    grantOnly(b.server, const ['orders.read']);
    final h = await pumpRewards(tester, backend: b);
    expect(find.byType(DashListPage), findsNothing);
    expect(h.server.callsTo(LoyaltyRoutes.settings), isEmpty);
  });

  testWidgets('Join codes: the sign-up code, in Arabic on a phone', (
    tester,
  ) async {
    final h = await pumpRewards(
      tester,
      path: '/rewards/programme?tab=codes',
      size: DashSize.phone,
      locale: 'ar',
    );
    expect(find.byKey(const ValueKey('loyalty-code')), findsOneWidget);
    await h.shot('rewards/codes');
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    testWidgets('looks, ${size.name} $lang', (tester) async {
      final h = await pumpRewards(tester, size: size, locale: lang);
      await h.shot('rewards/programme');
    });
  }
}
