// Factory ▸ Today: what is due, what runs low, what is short.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Cap;
import 'package:dashboard_factory/src/mock/factory_mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets('its five figures; a due order opens its page', (tester) async {
    final h = await pumpFactory(tester, path: '/factory/today');
    final items = tester.widget<DashFigures>(_key('today-figures')).items;
    expect(items, hasLength(5));
    // Both cakes run low, for want of butter.
    expect(items[1].value, 2);
    expect(items[2].value, 1);
    expect(
      find.descendant(
        of: _key('today-shortages'),
        matching: find.textContaining('Butter'),
      ),
      findsWidgets,
    );
    await h.tap(
      find.descendant(
        of: _key('today-due'),
        matching: find.textContaining('PR-14'),
      ),
    );
    expect(h.location.path, startsWith('/factory/orders/'));
  });

  testWidgets('Make on a low product starts an order for it', (tester) async {
    final s = factoryServer();
    final h = await pumpFactory(
      tester,
      path: '/factory/today',
      server: s.server,
      db: s.db,
    );
    await h.tap(_key('good-make-${FactoryIds.carrot}'));
    expect(
      find.descendant(
        of: find.byType(DashDialog),
        matching: find.text('Carrot cake'),
      ),
      findsWidgets,
    );
  });

  testWidgets('without production.orders.create nothing offers to make', (
    tester,
  ) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {Cap.productionOrdersCreate});
    await pumpFactory(
      tester,
      path: '/factory/today',
      server: s.server,
      db: s.db,
    );
    expect(_key('today-make'), findsNothing);
    expect(_key('good-make-${FactoryIds.carrot}'), findsNothing);
    expect(_key('today-figures'), findsOneWidget);
  });

  testWidgets('a failed load says so with Retry, never zeros', (tester) async {
    final s = factoryServer();
    const route = '/production/branches/{branch_id}/today';
    final boom = MockResponse.error(500, 'The oven is resting');
    s.server.fail('GET', route, boom, times: null);
    final h = await pumpFactory(
      tester,
      path: '/factory/today',
      server: s.server,
      db: s.db,
    );
    expect(find.text(h.refusalWords(boom)), findsOneWidget);
    expect(find.byType(DashFigures), findsNothing);
    s.server.clearFailures();
    await h.tapText('Retry');
    expect(_key('today-figures'), findsOneWidget);
  });
}
