// The owner's rule (2026-10-11): a filter carries through navigation. The
// settings panes' tabs, searches and filters come back after another page
// (`DashRememberedState`, `DashListMemory`).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/payment_methods/availability_tab.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payment_methods/pm_support.dart' as pm;
import 'rewards/support.dart' as rewards;

void main() {
  testWidgets('rewards members: the search and the order come back', (
    tester,
  ) async {
    final h = await rewards.pumpRewards(tester, path: '/rewards/members');
    await h.enterText(rewards.inPage(find.byType(DashSearchInput)), 'Nada');
    await tester.pump(const Duration(milliseconds: 350));
    await h.settle();
    await h.tap(find.byKey(const ValueKey('members-direction')));
    await h.go('/settings/links-qr');
    await h.go('/rewards/members');
    expect(
      tester
          .widget<DashSearchInput>(rewards.inPage(find.byType(DashSearchInput)))
          .value,
      'Nada',
    );
    expect(
      find.bySemanticsLabel(h.t('rewards.members.ascending')),
      findsOneWidget,
    );
  });

  testWidgets('payment methods: the By branch tab comes back', (tester) async {
    final h = await pm.pumpPm(tester, query: pm.zamalek);
    await h.tap(pm.pageTab(h.t('settings.pm.byBranch')));
    expect(find.byType(AvailabilityTab), findsOneWidget);
    await h.go('/settings/links-qr');
    await h.go(pm.pmPath);
    expect(find.byType(AvailabilityTab), findsOneWidget);
  });

  testWidgets('another org forgets them', (tester) async {
    final h = await rewards.pumpRewards(tester, path: '/rewards/members');
    await h.enterText(rewards.inPage(find.byType(DashSearchInput)), 'Nada');
    await tester.pump(const Duration(milliseconds: 350));
    await h.settle();
    final memory = h.container.read(dashListMemoryProvider);
    expect(memory.recall('rewards.members').string('q'), 'Nada');
    await h.container.read(sessionProvider.notifier).signOut();
    await h.settle();
    expect(memory.recall('rewards.members').string('q'), isNot('Nada'));
  });
}
