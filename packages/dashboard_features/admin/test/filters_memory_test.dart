// The owner's rule (2026-10-11): a filter carries through navigation. The
// admin pages' filters come back after another page: a table's search and
// Review's "Show reviewed" (`DashRememberedState`).
import 'package:dashboard_admin/dashboard_admin.dart';
import 'package:dashboard_admin/src/branches/branches_page.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const String _people = '/people';

Future<DashHarness> _pump(WidgetTester tester, String path) =>
    DashHarness.pump(tester, areas: const [adminArea], path: path);

void main() {
  testWidgets('users: the table search comes back', (tester) async {
    final h = await _pump(tester, _people);
    final search = find.descendant(
      of: find.byType(DashListPage),
      matching: find.byType(DashSearchInput),
    );
    await h.enterText(search, 'karim');
    await tester.pump(const Duration(milliseconds: 400));
    await h.settle();
    await h.go(BranchesPage.path);
    await h.go(_people);
    expect(tester.widget<DashSearchInput>(search).value, 'karim');
  });

  testWidgets('review: Show reviewed comes back', (tester) async {
    final h = await _pump(tester, '/people?tab=review');
    final toggle = find.byKey(const ValueKey('review-show-reviewed'));
    await h.tap(toggle);
    expect(tester.widget<DashSwitch>(toggle).value, isTrue);
    await h.go(_people);
    await h.go('/people?tab=review');
    expect(tester.widget<DashSwitch>(toggle).value, isTrue);
  });
}
