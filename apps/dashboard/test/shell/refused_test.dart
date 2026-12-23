// A page this person may not open says who it is for (`DashRoute.whoKey`, the
// web's `<Restricted who>`), in the assembled app; Madar's own pages alone say
// "managed by Madar". And the settings list's Plan row, a Free shop's.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  for (final (path, key) in const [
    ('/staff/setup', 'dawam.setupNoAccess'),
    ('/staff/attendance', 'staff.attendanceNoAccess'),
    ('/staff/schedule', 'dawam.scheduleNoAccess'),
    ('/staff/payroll', 'dawam.payrollNoAccess'),
    ('/settings/attendance', 'staff.rulesNoAccess'),
    ('/reports/sales', 'reports.noAccess'),
    ('/reports/tills', 'reports.noAccess'),
    ('/people', 'people.noAccess'),
    ('/people/new', 'people.noAdd'),
    ('/customers', 'customers.noAccess'),
    ('/settings/till-rules', 'servePick.noAccess'),
    ('/rewards/members', 'rewards.members.restricted'),
    // No words of its own: the owner can give them access.
    ('/settings/integrations', 'common.restrictedAsk'),
    // Madar's own.
    ('/orgs', 'common.restrictedBody'),
  ]) {
    testWidgets('$path refused says $key', (tester) async {
      final h = await pumpShell(tester, persona: Persona.limited, path: path);
      expect(text(h.t('common.restrictedTitle')), findsOneWidget);
      expect(text(h.t(key)), findsOneWidget);
    });
  }

  testWidgets('no words left out: every whoKey is in both languages', (
    tester,
  ) async {
    final h = await pumpShell(tester);
    final words = h.container.read(stringsProvider);
    Iterable<DashRoute> all(List<DashRoute> rs) =>
        rs.expand((r) => [r, ...all(r.children)]);
    for (final r in h.areas.expand((a) => all(a.routes))) {
      final key = r.whoKey;
      if (key == null) continue;
      for (final lang in ['en', 'ar']) {
        expect(words.table(lang)[key], isNotNull, reason: '$lang $key');
      }
    }
  });

  group('Settings > Plan', () {
    Future<DashHarness> open(WidgetTester tester, String? plan) async {
      final h = await pumpShell(tester, path: '/settings');
      h.container.read(planNameProvider.notifier).set(plan);
      await h.settle();
      return h;
    }

    final row = find.descendant(
      of: find.byKey(const ValueKey('settings-rail')),
      matching: find.text('Plan'),
    );

    testWidgets('a Free shop has it in the list', (tester) async {
      await open(tester, 'free');
      expect(row, findsOneWidget);
    });

    for (final plan in ['paid', null]) {
      testWidgets('a shop on the ${plan ?? 'unknown'} plan does not', (
        tester,
      ) async {
        await open(tester, plan);
        expect(row, findsNothing);
      });
    }
  });

  testWidgets('a page made shorter under a scroll at its end keeps standing '
      '(the foot reads no size in the middle of layout)', (tester) async {
    final h = await pumpShell(tester, path: '/orders');
    final scroll = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .evaluate()
        .map((e) => (e as StatefulElement).state as ScrollableState)
        .firstWhere((s) => s.position.maxScrollExtent > 200);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await h.settle();
    // Much taller: the page now ends before where it stood.
    tester.view.physicalSize = Size(
      tester.view.physicalSize.width,
      tester.view.physicalSize.height * 3,
    );
    await h.settle();
    expect(tester.takeException(), isNull);
  });
}
