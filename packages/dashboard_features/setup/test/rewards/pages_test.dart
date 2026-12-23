// Rewards › Overview, Members and Automations (the web's `pages.test.tsx`,
// `members-page.test.tsx`, `automations-page.test.tsx`).
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dashboard_api/mock.dart';

import 'support.dart';

DashStatCard _card(WidgetTester tester, String label) => tester.widget(
  find.byWidgetPredicate((w) => w is DashStatCard && w.label == label).first,
);

void main() {
  group('Overview', () {
    testWidgets('one set of figures, how they use it, each track, campaigns '
        'and the latest message', (tester) async {
      final h = await pumpRewards(tester, path: '/rewards');
      expect(_card(tester, h.t('rewards.overview.active')).value, 41);
      expect(find.text(h.t('rewards.overview.owed')), findsOneWidget);
      for (final key in [
        'rewards-daily',
        'rewards-how-used',
        'rewards-per-track',
        'rewards-top',
        'rewards-campaigns',
        'rewards-messages',
        'rewards-owed',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.text('Bakery'), findsOneWidget);
      expect(find.text('Two stamps on iced drinks this week'), findsOneWidget);
      expect(find.textContaining('5 of 8'), findsOneWidget);
    });

    testWidgets('asks for the top bar\'s branch, and says what cannot be told '
        'for one', (tester) async {
      final b = loyaltyServer();
      // An older server: it answers for the shop, and says so by not echoing
      // the branch.
      final stats = b.server;
      final h = await pumpRewards(
        tester,
        path: '/rewards',
        branchId: SeedIds.zamalek,
        backend: b,
      );
      expect(
        q1(stats.callsTo('/loyalty/behavior').last)['branch_id'],
        SeedIds.zamalek,
      );
      // This one narrowed them: the members say who joined.
      expect(
        _card(tester, h.t('rewards.overview.members')).hint,
        h.t('rewards.overview.membersHint', args: {'n': '14'}),
      );
      // Campaigns never narrow.
      expect(find.text(h.t('rewards.overview.everyBranch')), findsWidgets);
    });

    testWidgets('leaves the books out for someone who may not read them', (
      tester,
    ) async {
      final b = loyaltyServer();
      grantOnly(b.server, const ['loyalty.members.list']);
      final h = await pumpRewards(tester, path: '/rewards', backend: b);
      expect(find.text(h.t('rewards.overview.owed')), findsNothing);
      expect(find.byKey(const ValueKey('rewards-top')), findsNothing);
      expect(h.server.callsTo(LoyaltyRoutes.analytics), isEmpty);
    });

    testWidgets('is refused without loyalty.members.list, and asks for no '
        'figures', (tester) async {
      final b = loyaltyServer();
      grantOnly(b.server, const ['loyalty.read']);
      final h = await pumpRewards(tester, path: '/rewards', backend: b);
      expect(find.byType(DashListPage), findsNothing);
      expect(h.server.callsTo('/loyalty/stats'), isEmpty);
    });

    testWidgets('a failed read is said once, with Retry, never as zeros', (
      tester,
    ) async {
      final b = loyaltyServer();
      b.server.on('GET', '/loyalty/stats', (_) {
        return MockResponse.json(500, {'error': 'x'});
      });
      await pumpRewards(tester, path: '/rewards', backend: b);
      expect(
        find.byKey(const ValueKey('rewards-overview-failed')),
        findsOneWidget,
      );
      expect(find.byType(DashFigures), findsNothing);
    });
  });

  group('Members', () {
    testWidgets('lists members with their card and opt-out; a row opens the '
        'customer on their card', (tester) async {
      final h = await pumpRewards(tester, path: '/rewards/members');
      expect(find.text(h.t('rewards.members.optedOut')), findsOneWidget);
      expect(find.textContaining('Apple ×1'), findsWidgets);
      final table = tester.widget<DashDataTable<dynamic>>(
        find.byKey(const ValueKey('rewards-members')),
      );
      final first = (table.rows.first as dynamic).id as String;
      expect(
        (table as dynamic).rowTo(table.rows.first),
        '/customers/$first?tab=card',
      );
    });

    testWidgets('searches and orders on the server', (tester) async {
      final h = await pumpRewards(tester, path: '/rewards/members');
      await h.enterText(inPage(find.byType(DashSearchInput)), 'Nada');
      await tester.pump(const Duration(milliseconds: 400));
      await h.settle();
      await h.tap(find.byKey(const ValueKey('members-direction')));
      final body = bodyOf(
        h.server.callsTo('/loyalty/members/query', method: 'POST').last,
      );
      expect(body['q'], 'Nada');
      expect(body['desc'], false);
      expect(body['sort'], 'joined');
    });

    testWidgets('is refused without loyalty.members.list', (tester) async {
      final b = loyaltyServer();
      grantOnly(b.server, const ['loyalty.read']);
      await pumpRewards(tester, path: '/rewards/members', backend: b);
      expect(find.byType(DashListPage), findsNothing);
    });
  });

  group('Automations', () {
    const path = '/rewards/automations';
    DashSaveBar bar(WidgetTester tester) =>
        tester.widget(find.byType(DashSaveBar));

    testWidgets('a free item asks for its days, not an amount, and is sent as '
        'one', (tester) async {
      final b = loyaltyServer();
      settingsRow(b.db)['birthday_enabled'] = true;
      final h = await pumpRewards(tester, path: path, backend: b);
      await h.tap(
        find.descendant(
          of: find.byKey(const ValueKey('birthday-gift')),
          matching: find.text(h.t('loyalty.birthdayGiftKindItem')),
        ),
      );
      expect(programField('birthday_reward_amount'), findsNothing);
      await h.enterText(inputOf(programField('birthday_gift_days')), '14');
      bar(tester).onSave!();
      await h.settle();
      final body = bodyOf(
        h.server.callsTo(LoyaltyRoutes.settings, method: 'PUT').single,
      );
      expect(body['birthday_gift'], 'item');
      expect(body['birthday_gift_days'], 14);
      expect(body['birthday_reward_amount'], isNull);
      await h.flushTimers();
    });

    testWidgets('a visible bad gift blocks Save, and says to fix it', (
      tester,
    ) async {
      final b = loyaltyServer();
      settingsRow(b.db)['birthday_enabled'] = true;
      final h = await pumpRewards(tester, path: path, backend: b);
      await h.enterText(inputOf(programField('birthday_reward_amount')), '0');
      bar(tester).onSave!();
      await h.settle();
      expect(bar(tester).error, h.t('loyalty.fixErrors'));
      expect(h.server.callsTo(LoyaltyRoutes.settings, method: 'PUT'), isEmpty);
    });

    testWidgets('read-only for someone who may not change the programme', (
      tester,
    ) async {
      final b = loyaltyServer();
      grantOnly(b.server, const ['loyalty.read']);
      final h = await pumpRewards(tester, path: path, backend: b);
      expect(pageText(h.t('loyalty.readOnly')), findsOneWidget);
    });
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    for (final (path, name) in [
      ('/rewards', 'overview'),
      ('/rewards/members', 'members'),
      ('/rewards/programme', 'programme'),
      ('/rewards/programme?tab=codes', 'codes'),
      ('/rewards/automations', 'automations'),
    ]) {
      testWidgets('$name looks, ${size.name} $lang', (tester) async {
        final h = await pumpRewards(
          tester,
          path: path,
          size: size,
          locale: lang,
        );
        // A name the design system does not know draws nothing.
        expect(
          [
            for (final i in tester.widgetList<MadarIcon>(
              find.byType(MadarIcon),
            ))
              if (i.name != null &&
                  !madarIconGlyphs.containsKey(i.name) &&
                  !madarIconCatalog.containsKey(i.name))
                i.name,
          ],
          isEmpty,
          reason: 'icons named, but not drawn',
        );
        await h.shot('rewards/$name');
      });
    }
  }
}
