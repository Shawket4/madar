// The owner's rule (2026-10-11): a filter carries through navigation. The
// settings panes' tabs, searches and filters come back after another page
// (`DashRememberedState`, `DashListMemory`).
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/payment_methods/availability_tab.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'loyalty/support.dart' as loyalty;
import 'payment_methods/pm_support.dart' as pm;

void main() {
  testWidgets('loyalty: the Members tab, its search and source come back', (
    tester,
  ) async {
    final h = await loyalty.pumpLoyalty(tester);
    await loyalty.openTab(h, 'Members');
    await h.enterText(loyalty.inPage(find.byType(DashSearchInput)), 'Nada');
    await tester.pump(const Duration(milliseconds: 350));
    await h.settle();
    await h.tap(loyalty.inPage(find.byType(DashFilterSelect<String>)));
    await h.tap(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is DashOptionList),
        matching: find.text('Loyalty sign-up'),
      ),
    );
    await h.go('/settings/links-qr');
    await h.go(loyalty.loyaltyPath);
    expect(
      loyalty.inPage(find.byKey(const ValueKey('loyalty-members'))),
      findsOneWidget,
    );
    final search = tester.widget<DashSearchInput>(
      loyalty.inPage(find.byType(DashSearchInput)),
    );
    expect(search.value, 'Nada');
    final select = tester.widget<DashFilterSelect<String>>(
      loyalty.inPage(find.byType(DashFilterSelect<String>)),
    );
    expect(select.value, 'loyalty');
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
    final h = await loyalty.pumpLoyalty(tester);
    await loyalty.openTab(h, 'Members');
    final memory = h.container.read(dashListMemoryProvider);
    expect(memory.recall('setup.loyalty').string('tab'), 'members');
    await h.container.read(sessionProvider.notifier).signOut();
    await h.settle();
    // Forgotten: at most the page's defaults are kept (a mounted page
    // resets itself on the org change and saves that).
    expect(memory.recall('setup.loyalty').string('tab'), isNot('members'));
  });
}
