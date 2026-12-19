// The orders list against the factory mock: the seeded rows, the tabs, the
// groups, and the buttons the caps decide.
import 'package:dashboard_api/mock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../support.dart';

Finder byKey(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets('lists PR-14 (draft) and PR-13 (done), grouped by due date', (
    tester,
  ) async {
    final h = await pumpFactory(tester);
    expect(find.text('PR-14'), findsOneWidget);
    expect(find.text('PR-13'), findsOneWidget);
    expect(byKey('orders-group-dueToday'), findsOneWidget);
    expect(byKey('orders-group-earlier'), findsOneWidget);
    expect(
      h.server.callsTo('/production/branches/{branch_id}/orders'),
      isNotEmpty,
    );
  });

  testWidgets('the Done tab shows only done orders', (tester) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('Done'));
    expect(find.text('PR-13'), findsOneWidget);
    expect(find.text('PR-14'), findsNothing);
  });

  testWidgets('New production order needs production.orders.create', (
    tester,
  ) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {'production.orders.create'});
    await pumpFactory(tester, server: s.server, db: s.db);
    expect(byKey('orders-new'), findsNothing);
  });

  testWidgets('a draft opens its drawer with Start, and no Void', (
    tester,
  ) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-14'));
    expect(byKey('order-start'), findsOneWidget);
    expect(byKey('order-void'), findsNothing);
    expect(byKey('order-short-${_butter()}'), findsOneWidget);
  });
}

String _butter() => mockUuid('fac:item:butter');
