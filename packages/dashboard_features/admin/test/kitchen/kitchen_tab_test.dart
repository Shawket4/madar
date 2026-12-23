// A branch's Kitchen tab (the web's kitchen-tab.test.tsx and kitchen.test.ts).
import 'package:dashboard_admin/src/kitchen/kitchen_data.dart';
import 'package:dashboard_admin/src/mock/branch_plan_mock.dart';
import 'package:dashboard_admin/src/mock/kitchen_mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

final String _path = '/branches/${SeedIds.zamalek}?tab=kitchen';
String _section(String key) => mockUuid('kitchen-station:zamalek:$key');

void main() {
  test('a printer address: an IP, a port, nothing, or not one', () {
    expect(parsePrinter(' '), (ok: true, printer: null));
    expect(parsePrinter('192.168.1.50').printer, (
      ip: '192.168.1.50',
      port: 9100,
    ));
    expect(parsePrinter('192.168.1.50:9101').printer?.port, 9101);
    for (final bad in [
      'x',
      '192.168.1',
      '1.2.3.4:0',
      '1.2.3.4:x',
      '1.2.3.4:1:2',
    ]) {
      expect(parsePrinter(bad).ok, isFalse, reason: bad);
    }
  });

  testWidgets('saving a section sends its change and only the categories that '
      'moved', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _path, backend: b);
    await h.tap(byKey('section-${_section('kitchen')}'));
    final free = tester
        .widgetList<DashPressable>(
          find.byWidgetPredicate(
            (w) =>
                w is DashPressable &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'section-category-',
                ),
          ),
        )
        .toList();
    expect(free, isNotEmpty);
    final mine = free.firstWhere((w) => w.checked ?? false);
    final other = free.firstWhere(
      (w) => (w.semanticLabel ?? '').contains('Now in'),
    );
    await h.tap(find.byWidget(other));
    expect(labelled(RegExp('Moves here from')), findsWidgets);
    await h.tap(byKey((mine.key! as ValueKey<String>).value));
    await h.tap(top('Save'));
    await h.expectToast('Saved');
    final sent = b.sent(KitchenRoutes.station);
    expect(sent, {'name': 'Kitchen', 'is_active': true});
    expect(
      b.server.callsTo(KitchenRoutes.categoryRoute, method: 'PUT'),
      hasLength(1),
    );
    expect(
      b.server.callsTo(KitchenRoutes.categoryRoute, method: 'DELETE'),
      hasLength(1),
    );
    expect(b.server.callsTo(KitchenRoutes.routingMode, method: 'PUT'), isEmpty);
  });

  testWidgets('taking the printer off says it means it', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _path, backend: b);
    await h.tap(byKey('section-${_section('bar')}'));
    await h.enterText(byKey('section-printer'), '');
    await h.tap(top('Save'));
    await h.expectToast('Saved');
    expect(b.sent(KitchenRoutes.station), {
      'name': 'Bar',
      'is_active': true,
      'printer_ip': null,
      'printer_port': null,
      'printer_brand': null,
      'null_clears': true,
    });
  });

  testWidgets('a section still cooking, or the one that takes the rest, is not '
      'deleted', (tester) async {
    final b = AdminBackend();
    BranchPlanMock.cook(b.db, SeedIds.zamalek, _section('kitchen'), 2);
    final h = await pumpAdmin(tester, _path, backend: b);
    await h.tap(byKey('section-${_section('kitchen')}'));
    await h.tap(byKey('section-delete'));
    await h.expectToast('2 items are still cooking here. Finish them first.');
    await h.tap(top('Cancel'));
    await h.tap(byKey('section-${_section('bar')}'));
    await h.tap(byKey('section-delete'));
    await h.expectToast(
      "This section takes everything the others don't. Turn that on for "
      'another section first.',
    );
    expect(b.server.callsTo(KitchenRoutes.station, method: 'DELETE'), isEmpty);
  });

  testWidgets(
    'screens only: a printer stays silent, and prints too when asked',
    (tester) async {
      final b = AdminBackend();
      final h = await pumpAdmin(tester, _path, backend: b);
      // Auto with sections goes to the screens.
      expect(find.textContaining('orders go to screens only'), findsOne);
      await h.tapText('Print them too');
      await h.expectToast('Saved');
      expect(b.sent(KitchenRoutes.routingMode, method: 'PUT'), {
        'branch_id': SeedIds.zamalek,
        'mode': 'both',
      });
      expect(find.textContaining('orders go to screens only'), findsNothing);
    },
  );

  testWidgets('where orders go: Automatic is sent as null', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(
      tester,
      '/branches/${SeedIds.heliopolis}?tab=kitchen',
      backend: b,
    );
    await h.tapText('Change');
    await h.tap(top('Automatic'));
    await h.tap(top('Save'));
    await h.expectToast('Saved');
    expect(
      b.sent(KitchenRoutes.routingMode, method: 'PUT'),
      containsPair('mode', null),
    );
  });

  testWidgets('an item goes elsewhere, and back to its category', (
    tester,
  ) async {
    final b = AdminBackend();
    final h = await pumpAdmin(
      tester,
      '/branches/${SeedIds.heliopolis}?tab=kitchen',
      backend: b,
    );
    final before = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('elsewhere-'),
    );
    final n = before.evaluate().length;
    await h.tapText('Send an item elsewhere');
    await h.tap(
      find.descendant(
        of: byKey('send-item'),
        matching: find.byType(DashSelectTrigger),
      ),
    );
    final name =
        '${b.db['menu_items'].rows.firstWhere((m) => m['org_id'] == SeedIds.sabahOrg && m['deleted_at'] == null)['name']}';
    await h.enterText(find.byType(DashTextInput).last, name);
    await h.tap(top(name).last);
    await h.tap(
      find.descendant(
        of: byKey('send-section'),
        matching: find.byType(DashSelectTrigger),
      ),
    );
    await h.tap(top('Kitchen').last);
    await h.tap(top('Save'));
    expect(before, findsNWidgets(n + 1));
    await act(h, 'Actions for $name', 'Follow its category again');
    expect(before, findsNWidgets(n));
  });

  testWidgets('a branch with no sections says what that means', (tester) async {
    await pumpAdmin(tester, '/branches/${SeedIds.maadi}?tab=kitchen');
    expect(find.text('No sections yet'), findsOne);
    expect(find.text('Items that go somewhere else'), findsNothing);
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final b = AdminBackend();
    b.server.fail(
      'GET',
      KitchenRoutes.stations,
      MockResponse.error(500, 'Database error: down'),
    );
    final h = await pumpAdmin(tester, _path, backend: b);
    expect(find.text("Couldn't load this branch's kitchen"), findsOne);
    await h.tapText('Retry');
    expect(find.text('Sections'), findsOne);
  });
}
