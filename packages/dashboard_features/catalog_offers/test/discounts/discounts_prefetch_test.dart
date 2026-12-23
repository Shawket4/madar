// The web's intent prefetch (`prefetchRoute('/offers?tab=discounts')`): pointing at the
// Discounts tab warms the org's list with the page's own key, so opening
// the page asks the server nothing more.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/shell.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  testWidgets('pointing at Discounts warms its list; opening it refetches '
      'nothing', (tester) async {
    final h = await pumpDiscounts(tester, path: '/offers?tab=combos');
    List<MockCall> lists() => h.server.callsTo(listRoute, method: 'GET');
    expect(lists(), isEmpty);

    final row = find.text(h.t('offers.tabs.discounts')).first;
    await h.settle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    await h.settle();
    expect(lists(), hasLength(1), reason: 'warmed on hover');
    expect(lists().single.query['org_id'], [SeedIds.sabahOrg]);

    await h.tap(row);
    expect(h.location.path, '/offers');
    expect(page, findsOneWidget);
    expect(lists(), hasLength(1), reason: 'served from the cache');
  });
}
