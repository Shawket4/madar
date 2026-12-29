// "Sell this product" makes the menu item, its size and its recipe in three
// requests: pressing Create again finishes the item the first press made, or
// the first stays on sale and never takes stock.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _at = '2026-09-01T09:00:00Z';
Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  /// Items by id, the item each client_ref made (the server answers a key it
  /// has seen with that item), and what each item's sale takes from stock.
  late Map<String, Map<String, Object?>> items;
  late Map<String, String> byRef;
  late Map<String, Object?> recipes;

  Future<DashHarness> openSell(WidgetTester tester) async {
    items = {};
    byRef = {};
    recipes = {};
    final s = factoryServer();
    s.server
      ..on(
        'GET',
        '/categories',
        (req) => MockResponse.ok([
          {
            'id': 'cakes',
            'org_id': SeedIds.sabahOrg,
            'name': 'Cakes',
            'name_translations': <String, Object?>{},
            'display_order': 0,
            'is_active': true,
            'created_at': _at,
            'updated_at': _at,
          },
        ]),
      )
      ..on('POST', '/menu-items', (req) {
        final b = req.json;
        final id = byRef.putIfAbsent(
          '${b['client_ref']}',
          () => 'item-${items.length + 1}',
        );
        items.putIfAbsent(
          id,
          () => {
            'id': id,
            'org_id': b['org_id'],
            'category_id': b['category_id'],
            'name': b['name'],
            'name_translations': <String, Object?>{},
            'description_translations': <String, Object?>{},
            'base_price': b['base_price'],
            'is_active': true,
            'created_at': _at,
            'updated_at': _at,
            for (final k in const [
              'sizes',
              'addon_slots',
              'optional_fields',
              'recipes',
              'allowed_addon_ids',
            ])
              k: const <Object?>[],
          },
        );
        return MockResponse.created(items[id]);
      })
      ..on('PATCH', '/menu-items/{id}', (req) {
        final item = items[req.param('id')]!..addAll(req.json);
        return MockResponse.ok(item);
      })
      ..on('PUT', '/menu-items/{id}/sizes', (req) {
        final item = items[req.param('id')]!;
        return MockResponse.ok({
          'id': item['id'],
          'org_id': item['org_id'],
          'name': item['name'],
          'is_active': true,
          'catalog_revision': 1,
          'availability': {'branches': const <Object?>[], 'org_active': true},
          'modifier_groups': const <Object?>[],
          'options': const <Object?>[],
          'recipe_steps': const <Object?>[],
          'sizes': [
            {
              'id': 'size-${item['id']}',
              'label': ((req.json['sizes']! as List).single as Map)['label'],
              'price': item['base_price'],
              'sort': 0,
              'is_active': true,
              'cost_incomplete': false,
              'recipe': const <Object?>[],
            },
          ],
        });
      })
      ..on('PUT', '/menu-item-sizes/{size_id}/recipe', (req) {
        final size = req.param('size_id');
        recipes[size.replaceFirst('size-', '')] = req.json['lines'];
        return MockResponse.ok({
          'size_id': size,
          'recipe': const <Object?>[],
          'cost_incomplete': false,
          'catalog_revision': 2,
        });
      });
    final h = await pumpFactory(
      tester,
      path: '/factory/products',
      server: s.server,
      db: s.db,
    );
    await h.tap(
      find.descendant(
        of: _key('products-table'),
        matching: find.text('Carrot cake'),
      ),
    );
    await h.tap(_key('recipe-sell'));
    tester
        .widget<DashSelectField<String>>(_key('sell-category'))
        .onChanged('cakes');
    await h.settle();
    await h.enterText(_key('sell-price'), '90');
    return h;
  }

  List<Object?> onSaleWithoutRecipe() => [
    for (final i in items.values)
      if (recipes[i['id']] == null) i['name'],
  ];

  testWidgets('one press puts one item on the menu, with its recipe', (
    tester,
  ) async {
    final h = await openSell(tester);
    await h.tap(find.text('Create menu item'));
    expect(items, hasLength(1));
    expect(onSaleWithoutRecipe(), isEmpty);
    final sizes =
        h.server.callsTo('/menu-items/{id}/sizes', method: 'PUT').single.body!
            as Map;
    expect(((sizes['sizes']! as List).single as Map)['label'], 'one_size');
    await h.flushTimers();
  });

  testWidgets('a recipe that did not go through is finished by pressing '
      'Create again, on the same item', (tester) async {
    final h = await openSell(tester);
    h.server.fail(
      'PUT',
      '/menu-item-sizes/{size_id}/recipe',
      MockResponse.error(503, 'Service unavailable'),
    );
    await h.tap(find.text('Create menu item'));
    expect(_key('sell-price'), findsOneWidget, reason: 'the window stays');
    await h.flushTimers();
    await h.tap(find.text('Create menu item'));
    await h.flushTimers();
    expect(_key('sell-price'), findsNothing, reason: 'the second press saved');
    expect(
      [for (final i in items.values) i['name']],
      ['Carrot cake'],
      reason: 'one product, one menu item',
    );
    expect(onSaleWithoutRecipe(), isEmpty);
  });

  testWidgets('a price put right between the two presses is the one item\'s '
      'price', (tester) async {
    final h = await openSell(tester);
    h.server.fail(
      'PUT',
      '/menu-items/{id}/sizes',
      MockResponse.error(503, 'Service unavailable'),
    );
    await h.tap(find.text('Create menu item'));
    await h.flushTimers();
    await h.enterText(_key('sell-price'), '95');
    await h.tap(find.text('Create menu item'));
    await h.flushTimers();
    expect(_key('sell-price'), findsNothing, reason: 'the second press saved');
    expect([for (final i in items.values) i['base_price']], [9500]);
    expect(onSaleWithoutRecipe(), isEmpty);
  });
}
