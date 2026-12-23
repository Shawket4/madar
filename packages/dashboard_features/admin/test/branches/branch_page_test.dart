// `/branches/:branchId`: its tabs and who sees them, Details with its one
// Save, and Delete.
import 'package:dashboard_api/dashboard_api.dart' show Branch;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

final String _zamalek = '/branches/${SeedIds.zamalek}';
const String _route = '/branches/{id}';

void main() {
  testWidgets('its name, its tabs, and no scope pickers in the top bar', (
    tester,
  ) async {
    final h = await pumpAdmin(tester, _zamalek);
    for (final tab in ['Details', 'Devices', 'Kitchen', 'Delivery']) {
      expect(find.text(tab), findsWidgets, reason: tab);
    }
    expect(find.text('All branches'), findsNothing);
    await h.tapText('Kitchen');
    expect(h.location.queryParameters['tab'], 'kitchen');
    await h.tapText('Details');
    expect(h.location.toString(), _zamalek);
  });

  testWidgets('a warehouse has details alone', (tester) async {
    final b = AdminBackend();
    final w = b.addLocation();
    await pumpAdmin(tester, '/branches/${w['id']}?tab=devices', backend: b);
    expect(find.text('Warehouse'), findsWidgets);
    expect(find.text('Devices'), findsNothing);
    expect(find.text('About'), findsOne);
  });

  testWidgets('a tab the plan lacks says so instead of opening Details', (
    tester,
  ) async {
    final h = await pumpAdmin(tester, _zamalek);
    h.container.read(planFeaturesProvider.notifier).set({'inventory'});
    await h.settle();
    expect(find.text('Kitchen'), findsNothing);
    await h.go('$_zamalek?tab=kitchen');
    expect(find.byType(PlanLocked), findsOne);
    expect(find.text('About'), findsNothing);
  });

  testWidgets('a branch that is not there says so', (tester) async {
    await pumpAdmin(tester, '/branches/${mockUuid('nobody')}');
    expect(
      find.text("This branch was deleted, or your account can't see it."),
      findsOne,
    );
  });

  group('Details', () {
    testWidgets('Save shows once something changed, sends it, and is quiet '
        'again', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, _zamalek, backend: b);
      expect(find.text('Save'), findsNothing);
      await h.enterText(byKey('branch-name'), 'Zamalek 2');
      await h.tapText('Save');
      await h.expectToast('Saved');
      final sent = b.sent(_route);
      expect(sent['name'], 'Zamalek 2');
      expect(sent, isNot(contains('serve_pick')));
      expect(sent, isNot(contains('printer_brand')));
      expect(find.text('Save'), findsNothing);
      expect(find.text('Zamalek 2'), findsWidgets);
    });

    testWidgets('a phone taken off is gone', (tester) async {
      final b = AdminBackend();
      b.branch('Zamalek')['phone'] = '01001234567';
      final h = await pumpAdmin(tester, _zamalek, backend: b);
      await h.enterText(byKey('branch-phone'), '');
      await h.tapText('Save');
      await h.expectToast('Saved');
      expect(b.sent(_route)['phone'], '');
    });

    testWidgets('a refused save says why and keeps the typing', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, _zamalek, backend: b);
      b.server.fail(
        'PATCH',
        _route,
        MockResponse.error(409, 'Conflict: That name is taken'),
      );
      await h.enterText(byKey('branch-name'), 'Maadi');
      await h.tapText('Save');
      expect(find.text('That name is taken'), findsOne);
      expect(textIn(tester, 'branch-name'), 'Maadi');
    });

    testWidgets('a bad field is marked, and nothing is sent', (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, _zamalek, backend: b);
      await h.enterText(byKey('branch-name'), ' ');
      await h.enterText(byKey('branch-phone'), '12');
      await h.enterText(byKey('branch-latitude'), '91');
      await h.tapText('Save');
      expect(find.text('This field is required'), findsOne);
      expect(find.text('Not a phone number'), findsOne);
      expect(find.text('Fix the fields marked above, then save.'), findsOne);
      expect(b.server.callsTo(_route, method: 'PATCH'), isEmpty);
    });

    testWidgets('leaving with changes asks; Discard forgets them', (
      tester,
    ) async {
      final h = await pumpAdmin(tester, _zamalek);
      await h.enterText(byKey('branch-name'), 'X');
      await h.tapText('Devices');
      expect(find.text('Leave without saving?'), findsOne);
      await h.tapText('Keep editing');
      expect(h.location.toString(), _zamalek);
      expect(textIn(tester, 'branch-name'), 'X');
      await h.tapText('Discard');
      expect(textIn(tester, 'branch-name'), 'Zamalek');
      await h.tapText('Devices');
      expect(h.location.queryParameters['tab'], 'devices');
    });

    testWidgets('someone who only looks sees it, closed', (tester) async {
      await pumpAdmin(tester, _zamalek, persona: Persona.manager);
      expect(
        find.text('Your account can see this but not change it.'),
        findsOne,
      );
      expect(
        tester.widget<DashTextField>(byKey('branch-name')).enabled,
        isFalse,
      );
    });

    testWidgets("where its till rules are, with the way there; not on a "
        'warehouse', (tester) async {
      final b = AdminBackend();
      final w = b.addLocation();
      final h = await pumpAdmin(tester, '/branches/${w['id']}', backend: b);
      expect(labelled('Settings, Till rules'), findsNothing);
      await h.go(_zamalek);
      expect(labelled('Settings, Till rules'), findsOne);
    });

    testWidgets('the type can be changed, with what it takes first', (
      tester,
    ) async {
      final h = await pumpAdmin(tester, _zamalek);
      await h.tap(
        find.descendant(
          of: byKey('branch-kind'),
          matching: find.byType(DashSelectTrigger),
        ),
      );
      await h.tap(top('Warehouse'));
      expect(find.textContaining('It must have no open tills'), findsOne);
    });

    testWidgets("tax is Madar's only", (tester) async {
      await pumpAdmin(tester, _zamalek);
      expect(find.text('This branch taxes differently'), findsNothing);
    });
  });

  testWidgets('Delete names it, then back to the list without it', (
    tester,
  ) async {
    final b = AdminBackend();
    final w = b.addLocation();
    final h = await pumpAdmin(
      tester,
      '/branches/${w['id']}?branchId=${w['id']}',
      backend: b,
    );
    await act(h, 'More actions', 'Delete');
    expect(find.text('Delete Obour Warehouse?'), findsOne);
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text('Delete'),
      ),
    );
    await h.expectToast('Branch deleted');
    expect(h.location.path, '/branches');
    expect(h.location.queryParameters, isNot(contains('branchId')));
    expect(find.text('Obour Warehouse'), findsNothing);
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    for (final tab in ['details', 'devices', 'kitchen', 'delivery']) {
      testWidgets('looks right: $tab ${size.name} $lang', (tester) async {
        final id = tab == 'delivery' ? SeedIds.newCairo : SeedIds.zamalek;
        final h = await pumpAdmin(
          tester,
          '/branches/$id?tab=$tab',
          size: size,
          locale: lang,
        );
        await h.shot('branches/branch-$tab');
      });
    }
  }

  test('the seed parses', () {
    expect(Branch.fromJson(AdminBackend().branch('Zamalek')).name, 'Zamalek');
  });
}
