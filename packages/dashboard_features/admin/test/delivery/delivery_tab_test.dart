// A branch's Delivery tab (the web's delivery-tab.test.tsx).
import 'package:dashboard_admin/src/mock/delivery_mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

String _at(String id) => '/branches/$id?tab=delivery';
const String _settings = '/delivery/settings';

void main() {
  testWidgets('one Save for every channel; distance typed in km, kept in '
      'metres; what the form does not show is sent back', (tester) async {
    final b = AdminBackend();
    b.db[DeliverySeed.settingsTable].rows.firstWhere(
      (r) => r['branch_id'] == SeedIds.maadi,
    )['auto_reject_minutes'] = 15;
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    expect(find.text('Save'), findsNothing);
    expect(textIn(tester, 'dlv-distance'), '5');
    await h.enterText(byKey('dlv-distance'), '8.5');
    await h.tapText('Save');
    await h.expectToast('Saved');
    final sent = b.sent(_settings, method: 'PUT');
    expect(sent['max_road_distance_meters'], 8500);
    expect(sent['auto_reject_minutes'], 15);
    expect(sent['pickup_enabled'], true);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets("a channel's hours and fee show once it is on", (tester) async {
    final h = await pumpAdmin(tester, _at(SeedIds.maadi));
    expect(byKey('dlv-in_mall_fee'), findsNothing);
    await h.tap(toggle('dlv-in_mall_enabled'));
    expect(byKey('dlv-in_mall_fee'), findsOne);
    expect(find.text('Require GPS location'), findsOne);
  });

  testWidgets('no distance is no limit; zero and an unreadable one are '
      'refused', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    await h.enterText(byKey('dlv-distance'), '0');
    await h.tapText('Save');
    expect(find.text('Distance must be greater than 0'), findsOne);
    expect(b.server.callsTo(_settings, method: 'PUT'), isEmpty);
    await h.enterText(byKey('dlv-distance'), '');
    await h.tapText('Save');
    await h.expectToast('Saved');
    expect(
      b.sent(_settings, method: 'PUT'),
      containsPair('max_road_distance_meters', null),
    );
  });

  testWidgets('outside delivery with no zone says nobody can order; off, zones '
      'are not shown', (tester) async {
    final b = AdminBackend();
    b.db[DeliverySeed.zonesTable].removeWhere(
      (z) => z['branch_id'] == SeedIds.maadi,
    );
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    expect(find.textContaining('Without a zone every outside'), findsOne);
    await h.tap(toggle('dlv-outside_enabled'));
    expect(find.text('Delivery zones'), findsNothing);
  });

  testWidgets('phone orders are switched on in the same Save, and bring the '
      'zones', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _at(SeedIds.zamalek), backend: b);
    expect(find.text('Delivery zones'), findsNothing);
    await h.tap(toggle('dlv-phone_orders_enabled'));
    expect(find.text('Delivery zones'), findsOne);
    expect(find.textContaining('On a phone order the cashier'), findsOne);
    // No outside delivery here: no address is out of range.
    expect(find.text('No delivery zones yet'), findsOne);
    expect(find.textContaining('Without a zone every outside'), findsNothing);
    await h.tapText('Save');
    await h.expectToast('Saved');
    expect(
      b.sent(_settings, method: 'PUT'),
      containsPair('phone_orders_enabled', true),
    );
  });

  testWidgets('a page opened before somebody switched phone orders on does not '
      'switch them off; the switch itself is sent as set here', (tester) async {
    final b = AdminBackend();
    Map<String, Object?> branch() => b.db[DeliverySeed.settingsTable].rows
        .firstWhere((r) => r['branch_id'] == SeedIds.maadi);
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    expect(switchOf(tester, 'dlv-phone_orders_enabled').value, isFalse);
    branch()['phone_orders_enabled'] = true;
    await h.enterText(byKey('dlv-distance'), '8.5');
    await h.tapText('Save');
    await h.expectToast('Saved');
    expect(
      b.sent(_settings, method: 'PUT'),
      containsPair('phone_orders_enabled', null),
    );
    expect(branch()['phone_orders_enabled'], true);
    // The page has read it again.
    expect(switchOf(tester, 'dlv-phone_orders_enabled').value, isTrue);
    await h.tap(toggle('dlv-phone_orders_enabled'));
    await h.tapText('Save');
    await h.expectToast('Saved');
    expect(
      b.sent(_settings, method: 'PUT'),
      containsPair('phone_orders_enabled', false),
    );
    expect(branch()['phone_orders_enabled'], false);
  });

  testWidgets('a zone: made, then deleted by its name', (tester) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    await h.tapText('New zone');
    await h.enterText(byKey('dzn-name'), 'Far ring');
    await h.enterText(byKey('dzn-fee'), '45');
    await h.tap(top('Create'));
    await h.expectToast('Zone created');
    expect(b.sent('/delivery/zones', method: 'POST')['fee'], 4500);
    expect(find.text('Far ring'), findsOne);
    await act(h, 'Actions for Far ring', 'Delete');
    expect(find.text('Delete the Far ring zone?'), findsOne);
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text('Delete'),
      ),
    );
    await h.expectToast('Zone deleted');
    expect(find.text('Far ring'), findsNothing);
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final b = AdminBackend();
    b.server.fail(
      'GET',
      _settings,
      MockResponse.error(500, 'Database error: down'),
    );
    final h = await pumpAdmin(tester, _at(SeedIds.maadi), backend: b);
    await h.tapText('Retry');
    expect(find.text('How customers get their order'), findsOne);
  });

  for (final size in [DashSize.phone, DashSize.desktop]) {
    for (final lang in ['en', 'ar']) {
      testWidgets('phone orders fit, ${size.name} $lang', (tester) async {
        final h = await pumpAdmin(
          tester,
          _at(SeedIds.heliopolis),
          size: size,
          locale: lang,
        );
        await Scrollable.ensureVisible(
          tester.element(byKey('dlv-phone_orders_enabled')),
          alignment: 0.5,
        );
        await h.settle();
        await h.shot('fl-dash/delivery-tab');
        await tester.ensureVisible(byKey('dzn-table'));
        await h.settle();
        await h.shot('fl-dash/delivery-tab-zones');
      });
    }
  }
}
