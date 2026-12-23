// A page's "leave?" (DashLeaveGuard, the web's useBlocker): every in-app way
// out (the sidebar, the palette and the header all go through the router)
// asks while there is something to lose; signing out never asks.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart'
    show DashBranchPicker, DashLeaveGuard, DashPeriodPicker;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashPageScope;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _dirty = ValueNotifier(false);
final _busy = ValueNotifier(false);
var _acrossTabs = false;
var _asked = 0;
var _answer = false;

final _area = DashArea(
  key: 'leave_guard_test',
  routes: [
    DashRoute(
      path: '/guarded',
      titleFallback: 'Guarded',
      builder: (_, _) => DashLeaveGuard(
        when: _dirty,
        busy: _busy,
        acrossTabs: _acrossTabs,
        ask: () async {
          _asked++;
          return _answer;
        },
        child: const Text('editor'),
      ),
    ),
    DashRoute(
      path: '/other',
      titleFallback: 'Other',
      builder: (_, _) => const Text('other'),
    ),
  ],
);

void main() {
  setUp(() {
    _dirty.value = false;
    _busy.value = false;
    _acrossTabs = false;
    _asked = 0;
    _answer = false;
  });

  testWidgets('nothing to lose: no question; something to lose: No stays, '
      'Yes goes', (tester) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/guarded');
    h.router.go('/other');
    await h.settle();
    expect(_asked, 0);
    expect(h.location.path, '/other');
    h.router.go('/guarded');
    await h.settle();
    _dirty.value = true;
    h.router.go('/other');
    await h.settle();
    expect(_asked, 1);
    expect(h.location.path, '/guarded');
    expect(find.text('editor'), findsOneWidget);
    _answer = true;
    h.router.go('/other');
    await h.settle();
    expect(_asked, 2);
    expect(h.location.path, '/other');
  });

  testWidgets('signing out never asks', (tester) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/guarded');
    _dirty.value = true;
    await h.container.read(sessionProvider.notifier).signOut();
    await h.settle();
    expect(_asked, 0);
    expect(h.location.path, '/login');
  });

  testWidgets('another tab asks; one form across the tabs does not; never '
      'while it saves', (tester) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/guarded');
    _dirty.value = true;
    h.router.go('/guarded?tab=b');
    await h.settle();
    expect(_asked, 1);
    expect(h.location.toString(), '/guarded');
    _answer = true;
    h.router.go('/guarded?tab=b');
    await h.settle();
    expect(_asked, 2);
    expect(h.location.queryParameters['tab'], 'b');
    // A filter of the same tab loses nothing.
    h.router.go('/guarded?tab=b&q=x');
    await h.settle();
    expect(_asked, 2);
    _busy.value = true;
    h.router.go('/guarded?tab=c');
    await h.settle();
    h.router.go('/other');
    await h.settle();
    expect(_asked, 2);
    expect(h.location.path, '/other');

    _busy.value = false;
    _acrossTabs = true;
    h.router.go('/guarded');
    await h.settle();
    h.router.go('/guarded?tab=b');
    await h.settle();
    expect(_asked, 2);
  });

  testWidgets('another branch asks: the top bar and a link', (tester) async {
    final h = await DashHarness.pump(tester, areas: [_area], path: '/guarded');
    _dirty.value = true;
    final branch = h.container.read(activeBranchesProvider)!.first.id;
    h.router.go('/guarded?branchId=$branch');
    await h.settle();
    expect(_asked, 1);
    expect(h.container.read(scopeProvider).branchId, isNull);
    _answer = true;
    h.router.go('/guarded?branchId=$branch');
    await h.settle();
    expect(_asked, 2);
    expect(h.container.read(scopeProvider).branchId, branch);
  });

  testWidgets('the top bar shows the pickers the page uses', (tester) async {
    final uses = ValueNotifier((branch: true, dates: false));
    final area = DashArea(
      key: 'page_scope_test',
      routes: [
        DashRoute(
          path: '/a',
          titleFallback: 'A',
          builder: (_, _) => ValueListenableBuilder(
            valueListenable: uses,
            builder: (_, u, _) => DashPageScope(
              branch: u.branch,
              dates: u.dates,
              child: const Text('a'),
            ),
          ),
          children: [
            DashRoute(
              path: 'b',
              titleFallback: 'B',
              builder: (_, _) => const DashPageScope(
                branch: false,
                dates: false,
                child: Text('b'),
              ),
            ),
          ],
        ),
        DashRoute(
          path: '/says-nothing',
          titleFallback: 'C',
          builder: (_, _) => const Text('c'),
        ),
      ],
    );
    final h = await DashHarness.pump(tester, areas: [area], path: '/a');
    Future<void> shows({required bool branch, required bool dates}) async {
      await h.settle();
      expect(
        find.byType(DashBranchPicker),
        branch ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(DashPeriodPicker),
        dates ? findsOneWidget : findsNothing,
      );
    }

    await shows(branch: true, dates: false);
    uses.value = (branch: false, dates: true);
    await shows(branch: false, dates: true);
    // The page under the open one does not speak.
    h.router.go('/a/b');
    await shows(branch: false, dates: false);
    h.router.go('/a');
    await shows(branch: false, dates: true);
    h.router.go('/says-nothing');
    await shows(branch: true, dates: true);
  });
}
