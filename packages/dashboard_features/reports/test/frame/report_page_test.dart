// The one frame: every tab of every report opens from its address, says what
// it covers, and names its own file; rights, modules and plans per tab.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/frame/report_page.dart';
import 'package:dashboard_reports/src/tabs.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

/// Tabs with nothing of their own to put in a file.
const _noFile = {'repricing', 'decisions'};

void main() {
  for (final report in Report.values) {
    for (final tab in report.tabs) {
      for (final (size, lang) in [
        (DashSize.desktop, 'en'),
        (DashSize.phone, 'ar'),
      ]) {
        testWidgets('${report.name} ▸ ${tab.id} opens, ${size.name} $lang', (
          tester,
        ) async {
          final h = await pumpReport(
            tester,
            '${report.path}?tab=${tab.id}',
            size: size,
            locale: lang,
            // The staff drinks pool is one branch's day.
            branchId: tab.id == 'staffDrinks' ? SeedIds.zamalek : null,
          );
          expect(inReport(find.byType(DashErrorState)), findsNothing);
          expect(find.text(h.t(report.titleKey)), findsWidgets);
          final strip = tester.widget<DashPageTabs<Object?>>(
            find.byType(DashPageTabs<Object?>),
          );
          expect(strip.value, tab.id);
          expect(
            find.byKey(const ValueKey('report-export')),
            _noFile.contains(tab.id) ? findsNothing : findsOneWidget,
          );
          await h.shot('${report.name}-${tab.id}');
        });
      }
    }
  }

  testWidgets('a tab is the address: tapping one opens it, and a bare link '
      'comes back to it', (tester) async {
    final h = await pumpReport(tester, '/reports/sales');
    await openTab(h, 'Items');
    expect(h.location.queryParameters, {'tab': 'items'});
    await h.go('/reports/legal');
    await h.go('/reports/sales');
    expect(h.location.queryParameters, {'tab': 'items'});
  });

  testWidgets('a report says the branch and dates it covers; one that reads '
      'no dates says "as of now"', (tester) async {
    final h = await pumpReport(
      tester,
      '/reports/profit',
      branchId: SeedIds.zamalek,
    );
    expect(inReport(find.textContaining('Zamalek · ')), findsWidgets);
    expect(inReport(find.textContaining(' to ')), findsWidgets);
    await openTab(h, 'Stock value');
    expect(inReport(find.textContaining('Zamalek · as of now')), findsWidgets);
    expect(h.server.callsTo('/reports/branches/{branch_id}/inventory-valuation'),
        isNotEmpty);
  });

  testWidgets('nothing of a report is the person\'s: said in words, nothing '
      'asked', (tester) async {
    final s = reportsServer(persona: Persona.limited);
    final h = await pumpReport(
      tester,
      '/reports/legal',
      persona: Persona.limited,
      on: s,
    );
    expect(find.byType(Restricted), findsOneWidget);
    expect(find.text(h.t('reports.noAccess')), findsOneWidget);
    expect(
      h.server.calls.where((c) => (c.template ?? '').startsWith('/reports')),
      isEmpty,
    );
  });

  testWidgets('a tab the SHOP lacks says the module, not a right', (
    tester,
  ) async {
    final h = await pumpReport(
      tester,
      '/reports/stock?tab=inputVat',
      on: reportsServer(modules: const ['pos']),
    );
    expect(find.byType(ReportClosed), findsOneWidget);
    expect(find.text(h.t('org.modulePayablesOff')), findsOneWidget);
    // The rest of the report is still one tap away.
    expect(tabLabels(), contains('Consumption'));
  });

  testWidgets('a Free shop asked for Waste is told of the plan', (
    tester,
  ) async {
    final h = await pumpReport(tester, '/reports/stock?tab=waste');
    h.container.read(planFeaturesProvider.notifier).set({'floor'});
    await h.settle();
    expect(find.byType(PlanLocked), findsOneWidget);
  });

  testWidgets('an old address opens its tab', (tester) async {
    final h = await pumpReport(tester, '/reports/financial?tab=revenue');
    expect(h.location.toString(), '/reports/sales?tab=revenue');
  });
}
