// A page this person may not open says who it is for (`DashRoute.whoKey`, the
// web's `<Restricted who>`), in the assembled app; Madar's own pages alone say
// "managed by Madar". And the settings list's Plan row, a Free shop's.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart'
    show DashBranchPicker, DashFooter, DashPeriodPicker;
import 'package:dashboard_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar_dashboard/areas.dart';

import 'support.dart';

void main() {
  for (final (path, key) in const [
    ('/staff/setup', 'dawam.setupNoAccess'),
    ('/staff/attendance', 'staff.attendanceNoAccess'),
    ('/staff/schedule', 'dawam.scheduleNoAccess'),
    ('/staff/payroll', 'dawam.payrollNoAccess'),
    ('/settings/attendance', 'staff.rulesNoAccess'),
    ('/reports/tills', 'reports.noAccess'),
    ('/people', 'people.noAccess'),
    ('/people/new', 'people.noAdd'),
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
      // It shows nothing by date or branch, so the top bar asks for neither.
      expect(find.byType(DashPeriodPicker), findsNothing);
      expect(find.byType(DashBranchPicker), findsNothing);
    });
  }

  // The limited cashier may open Orders; someone without that right may not.
  for (final (path, key) in const [('/orders', 'orderFlow.noAccess')]) {
    testWidgets('$path refused says $key', (tester) async {
      final h = await pumpShell(tester, persona: Persona.noOrders, path: path);
      expect(text(h.t('common.restrictedTitle')), findsOneWidget);
      expect(text(h.t(key)), findsOneWidget);
    });
  }

  testWidgets("a settings pane's buttons sit beside a long description", (
    tester,
  ) async {
    final h = await pumpShell(tester, path: '/settings/attendance');
    final title = tester.getRect(find.text(h.t('staff.rules')).last);
    final refresh = tester.getRect(labelled(h.t('common.refresh')).last);
    expect(refresh.top, lessThan(title.bottom + 1));
  });

  testWidgets('no words left out: every whoKey is in both languages', (
    tester,
  ) async {
    final h = await pumpShell(tester);
    final words = h.container.read(stringsProvider);
    Iterable<DashRoute> all(List<DashRoute> rs) =>
        rs.expand((r) => [r, ...all(r.children)]);
    for (final r in dashboardAreas.expand((a) => all(a.routes))) {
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

  testWidgets('a page that gets shorter in the frame its foot goes in keeps '
      'standing', (tester) async {
    // The scroll ends in the middle of that layout and says so, while the
    // foot is on its way out: its size may not be asked for.
    final height = ValueNotifier<double>(4000);
    addTearDown(height.dispose);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final h = await DashHarness.pump(
      tester,
      areas: [
        DashArea(
          key: 'foot',
          routes: [
            DashRoute(
              path: '/foot',
              titleFallback: 'Foot',
              builder: (_, _) => NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) {
                  if (n.metrics.extentAfter > 60) height.value = 10;
                  return false;
                },
                child: SingleChildScrollView(
                  controller: scroll,
                  child: ValueListenableBuilder(
                    valueListenable: height,
                    builder: (_, v, _) => SizedBox(height: v, width: 100),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
      path: '/foot',
    );
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await h.settle();
    expect(find.byType(DashFooter), findsOneWidget);
    (scroll.position as ScrollPositionWithSingleContext).goBallistic(-3000);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(height.value, 10);
    await h.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(DashFooter), findsOneWidget);
  });
}
