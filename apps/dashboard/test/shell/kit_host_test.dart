// The shell's half of the kit: a menu's link and a record's Back go through
// the router, and "pick a branch" offers what the top bar offers.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _area = DashArea(
  key: 'kit_host_test',
  routes: [
    DashRoute(
      path: '/list',
      titleFallback: 'List',
      builder: (_, _) => const DashListPage(
        title: 'List',
        more: [DashAct(label: 'Record', icon: 'eye', link: '/record')],
        child: Text('the list'),
      ),
    ),
    DashRoute(
      path: '/record',
      titleFallback: 'Record',
      builder: (_, _) => const DashRecordPage(
        back: DashBack(to: '/list', label: 'The list'),
        title: 'Record',
        loading: false,
        child: Text('the record'),
      ),
    ),
    DashRoute(
      path: '/pick',
      titleFallback: 'Pick',
      builder: (_, _) => const DashPickBranch(title: 'Which branch?'),
    ),
  ],
);

void main() {
  testWidgets("a page menu's link and a record's Back open their page", (
    tester,
  ) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/list');
    await h.tap(find.byType(DashPageMenu));
    await h.tapText('Record');
    expect(h.location.path, '/record');
    expect(find.text('the record'), findsOneWidget);
    await h.tap(find.bySemanticsLabel(RegExp('The list')).first);
    expect(h.location.path, '/list');
  });

  testWidgets("pick a branch offers the top bar's branches and sets it", (
    tester,
  ) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/pick');
    final open = h.container.read(activeBranchesProvider)!;
    expect(open.length, greaterThan(1));
    for (final b in open) {
      expect(find.text(b.name), findsWidgets);
    }
    await h.tapText(open.last.name);
    expect(h.container.read(scopeProvider).branchId, open.last.id);
  });

  testWidgets('a list that failed says so and is asked for again', (
    tester,
  ) async {
    final db = MockDb.seeded();
    final server = MockServer(clock: db.clock);
    registerCoreMocks(server, db);
    server.fail('GET', '/branches', MockResponse.json(500, {}), times: 1);
    final h = await DashHarness.pump(
      tester,
      areas: [_area],
      path: '/pick',
      server: server,
      db: db,
    );
    expect(find.text('Zamalek'), findsNothing);
    await h.tapText(h.t('common.retry'));
    expect(
      find.text(h.container.read(activeBranchesProvider)!.first.name),
      findsWidgets,
    );
  });
}
