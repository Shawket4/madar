// An old report address, or a link to one report, opens that report's TAB: not
// just its page on whatever tab was open last.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/dashboard_reports.dart';
import 'package:flutter_test/flutter_test.dart';

String _tab(DashHarness h) => h.tester
    .widget<DashPageTabs<String>>(find.byType(DashPageTabs<String>).first)
    .value;

Future<DashHarness> _pump(WidgetTester tester, String path) => DashHarness.pump(
  tester,
  areas: const [reportsArea],
  path: path,
  persona: Persona.owner,
  reducedMotion: true,
);

void main() {
  for (final (from, path, tab) in [
    (
      '/reports/operations/profitability',
      '/reports/financial',
      'profitability',
    ),
    ('/insights/profitability', '/reports/financial', 'profitability'),
    ('/reports/operations/tables', '/reports/operations', 'tables'),
    ('/insights/tables', '/reports/operations', 'tables'),
    ('/reports/sales', '/reports/operations', 'overview'),
    ('/insights/sales', '/reports/operations', 'overview'),
    ('/analytics', '/reports/operations', 'overview'),
  ]) {
    testWidgets('REP-ALL-006 $from opens the $tab tab, without the scope '
        'params', (tester) async {
      final h = await _pump(tester, '$from?preset=7d');
      expect(h.location.path, path);
      expect(h.location.queryParameters, {'tab': tab});
      expect(_tab(h), tab);
      await h.flushTimers();
    });
  }

  testWidgets('a named tab wins over the one open last; the page then keeps '
      'what the person picks', (tester) async {
    final h = await _pump(tester, '/reports/operations');
    await h.tap(find.text('Tellers').first);
    expect(_tab(h), 'tellers');
    await h.go('/reports/loyalty');
    await h.go('/reports/operations?tab=overview');
    expect(_tab(h), 'overview');
    // Already on the page: another address still opens its tab.
    await h.go('/reports/operations?tab=tables');
    expect(_tab(h), 'tables');
    await h.tap(find.text('Items').first);
    expect(_tab(h), 'items');
    // Another branch is no reason to leave the picked tab.
    await h.container.read(scopeProvider.notifier).setBranch(SeedIds.maadi);
    await h.settle();
    expect(_tab(h), 'items');
    await h.go('/reports/loyalty');
    await h.go('/reports/operations');
    expect(_tab(h), 'items');
    await h.go('/reports/operations?tab=nonsense');
    expect(_tab(h), 'items');
    await h.flushTimers();
  });
}
