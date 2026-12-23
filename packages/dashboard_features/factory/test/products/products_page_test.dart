// Factory ▸ Products: the list, a product's recipe, and who may change it.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Cap;
import 'package:dashboard_factory/src/mock/factory_mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));
Finder _inTable(Finder f) =>
    find.descendant(of: _key('products-table'), matching: f);

void main() {
  const path = '/factory/products';

  testWidgets('each product with its batch and its recipe\'s version; the '
      'search narrows it', (tester) async {
    final h = await pumpFactory(tester, path: path);
    expect(_inTable(find.text('Chocolate cake')), findsOneWidget);
    expect(_inTable(find.text('Version 2 · active')), findsOneWidget);
    expect(_inTable(find.text('Version 1 · active')), findsOneWidget);
    await h.enterText(find.byType(DashSearchInput), 'carrot');
    expect(_inTable(find.text('Chocolate cake')), findsNothing);
    expect(_inTable(find.text('Carrot cake')), findsOneWidget);
    await h.enterText(find.byType(DashSearchInput), 'bread');
    expect(_inTable(find.text('No results found')), findsOneWidget);
  });

  testWidgets('saving a changed recipe makes the next version, not an edit '
      'of this one', (tester) async {
    final s = factoryServer();
    final h = await pumpFactory(
      tester,
      path: path,
      server: s.server,
      db: s.db,
    );
    await h.tap(_inTable(find.text('Carrot cake')));
    await h.enterText(_key('recipe-qty-${FactoryIds.flour}'), '4');
    await h.tap(_key('recipe-save'));
    final sent = h.server
        .callsTo('/production/boms/{id}/versions', method: 'POST')
        .single;
    final lines = (sent.body! as Map)['lines']! as List;
    expect(
      lines.cast<Map<Object?, Object?>>().singleWhere(
        (l) => l['org_ingredient_id'] == FactoryIds.flour,
      )['quantity'],
      4,
    );
    await h.flushTimers();
    expect(_inTable(find.text('Version 2 · active')), findsNWidgets(2));
  });

  testWidgets('without production.boms.edit it is only read', (tester) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {Cap.productionBomsEdit});
    final h = await pumpFactory(
      tester,
      path: path,
      server: s.server,
      db: s.db,
    );
    expect(_key('products-new'), findsNothing);
    expect(find.byType(DashPageMenu), findsNothing);
    await h.tap(_inTable(find.text('Carrot cake')));
    expect(_key('recipe-save'), findsNothing);
  });
}
