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
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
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

  testWidgets('a saved shelf life stays on show, and can be put back from '
      'the same panel', (tester) async {
    final s = factoryServer();
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
    await h.tap(_inTable(find.text('Carrot cake')));
    String box() => tester
        .widget<EditableText>(
          find.descendant(
            of: _key('recipe-shelf'),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    expect(box(), '3');
    for (final days in ['7', '3']) {
      await h.enterText(_key('recipe-shelf'), days);
      await h.tap(_key('recipe-save'));
      await h.flushTimers();
      expect(box(), days);
    }
    expect(
      [
        for (final c in h.server.callsTo(
          '/production/items/{org_ingredient_id}',
          method: 'PATCH',
        ))
          (c.body! as Map)['shelf_life_days'],
      ],
      [7, 3],
    );
  });

  testWidgets('an added ingredient costs what the factory pays, else the '
      'standard cost', (tester) async {
    final s = factoryServer();
    Map<String, Object?> row(String id, String name, num cost) => {
      'org_ingredient_id': id,
      'ingredient_name': name,
      'unit': 'kg',
      'branch_id': FactoryIds.factory,
      'category_id': 'c',
      'category_name': 'General',
      'category_slug': 'general',
      'cost_per_unit': cost,
      'on_hand': 40,
      'has_activity': true,
      'below_par': false,
    };
    s.server
      ..on(
        'GET',
        '/inventory/orgs/{org_id}/catalog',
        (_) => MockResponse.ok([
          for (final (id, name) in [('honey', 'Honey'), ('nuts', 'Nuts')])
            {
              'id': id,
              'org_id': SeedIds.sabahOrg,
              'name': name,
              'unit': 'kg',
              'category_id': 'c',
              'category_name': 'General',
              'category_slug': 'general',
              'cost_per_unit': 10000,
              'is_active': true,
              'created_at': '2026-09-01T09:00:00Z',
              'updated_at': '2026-09-01T09:00:00Z',
            },
        ]),
      )
      ..on(
        'GET',
        '/inventory/branches/{branch_id}/stock',
        (_) => MockResponse.ok([row('honey', 'Honey', 25000)]),
      );
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
    await h.tap(_inTable(find.text('Carrot cake')));
    for (final id in ['honey', 'nuts']) {
      tester.widget<DashSelectField<String>>(_key('recipe-add')).onChanged(id);
      await h.settle();
    }
    expect(find.text('EGP 250.00 / kg at the factory'), findsOneWidget);
    expect(find.text('EGP 100.00 / kg at the factory'), findsOneWidget);
  });

  testWidgets('a recipe shows and sends the amounts before yield loss', (
    tester,
  ) async {
    final s = factoryServer();
    // At 80% a batch takes 3.75 kg for the 3 kg typed.
    s.server.on(
      'GET',
      '/production/boms/{id}',
      (_) => MockResponse.ok({
        'id': FactoryIds.bomCarrot1,
        'org_id': FactoryIds.org,
        'output_item_id': FactoryIds.carrot,
        'output_name': 'Carrot cake',
        'unit': 'pcs',
        'version': 1,
        'is_active': true,
        'output_qty': 12.0,
        'extra_cost_per_batch': 0,
        'lines': [
          {
            'id': FactoryIds.flour,
            'org_ingredient_id': FactoryIds.flour,
            'name': 'Flour',
            'unit': 'kg',
            'quantity': 3.75,
            'usable_quantity': 3.0,
            'position': 0,
            'is_producible': false,
          },
        ],
        'cost_missing': true,
        'created': {
          'at': '2026-12-01T00:00:00Z',
          'by': FactoryIds.flour,
          'by_name': 'Owner',
        },
      }),
    );
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
    await h.tap(_inTable(find.text('Carrot cake')));
    await h.tap(_key('recipe-save'));
    final sent = h.server
        .callsTo('/production/boms/{id}/versions', method: 'POST')
        .single;
    final lines = (sent.body! as Map)['lines']! as List;
    expect((lines.first as Map)['quantity'], 3);
    await h.flushTimers();
  });

  testWidgets('without production.boms.edit it is only read', (tester) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {Cap.productionBomsEdit});
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
    expect(_key('products-new'), findsNothing);
    expect(find.byType(DashPageMenu), findsNothing);
    await h.tap(_inTable(find.text('Carrot cake')));
    expect(_key('recipe-save'), findsNothing);
  });

  testWidgets('a manager is not offered to create a stock item or a menu item '
      'the server would refuse', (tester) async {
    final s = factoryServer(persona: Persona.manager);
    s.server.on(
      'GET',
      '/inventory/orgs/{org_id}/categories',
      (_) => MockResponse.ok(const <Object?>[]),
    );
    final h = await pumpFactory(
      tester,
      path: path,
      persona: Persona.manager,
      server: s.server,
      db: s.db,
    );
    await h.tap(_key('products-new'));
    expect(_key('new-product-item'), findsOneWidget);
    expect(_key('new-product-create'), findsNothing);
    await h.tap(find.text('Cancel'));
    await h.tap(_inTable(find.text('Carrot cake')));
    expect(_key('recipe-save'), findsOneWidget);
    expect(_key('recipe-sell'), findsNothing);
  });

  testWidgets('"Stop making this product" asks first', (tester) async {
    final s = factoryServer();
    final h = await pumpFactory(tester, path: path, server: s.server, db: s.db);
    await h.tap(_inTable(find.text('Carrot cake')));
    Iterable<Object> sent() => h.server.callsTo(
      '/production/items/{org_ingredient_id}',
      method: 'PATCH',
    );
    await h.tap(_key('recipe-stop'));
    expect(find.text('Stop making Carrot cake?'), findsOneWidget);
    expect(sent(), isEmpty);
    await h.tap(
      find.descendant(
        of: find.byType(DashConfirmDialog),
        matching: find.text('Stop making this product'),
      ),
    );
    expect(sent(), hasLength(1));
    await h.flushTimers();
  });
}
