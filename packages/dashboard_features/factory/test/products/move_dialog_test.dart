// "Move a recipe to the factory": a one-price item can be moved, and only the
// item's own lines are: a box its packaging rule adds stays on the menu item.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_factory/src/mock/factory_mock.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _at = '2026-09-01T09:00:00Z';
Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  Map<String, Object?> line(String id, String name, String? source) => {
    'id': 'line-$id',
    'ingredient_id': id,
    'ingredient_name': name,
    'quantity': '0.625',
    'usable_quantity': '0.500',
    'unit': 'kg',
    'source': source,
  };

  for (final (what, label, shown) in [
    ('an item with a named size', 'Large', 'Large'),
    ('an item with one price', 'one_size', 'One size'),
  ]) {
    testWidgets('$what is moved with its own lines only', (tester) async {
      final s = factoryServer();
      s.server
        ..on(
          'GET',
          '/menu-items',
          (_) => MockResponse.ok([
            {
              'id': 'm',
              'org_id': SeedIds.sabahOrg,
              'category_id': 'cakes',
              'name': 'Honey cake',
              'name_translations': <String, Object?>{},
              'description_translations': <String, Object?>{},
              'base_price': 9000,
              'is_active': true,
              'created_at': _at,
              'updated_at': _at,
            },
          ]),
        )
        ..on(
          'GET',
          '/menu-items/{id}/studio',
          (_) => MockResponse.ok({
            'id': 'm',
            'org_id': SeedIds.sabahOrg,
            'name': 'Honey cake',
            'is_active': true,
            'catalog_revision': 1,
            'availability': {'branches': const <Object?>[], 'org_active': true},
            'modifier_groups': const <Object?>[],
            'options': const <Object?>[],
            'recipe_steps': const <Object?>[],
            'sizes': [
              for (final (id, name, active) in [
                ('old', 'Old size', false),
                ('z', label, true),
              ])
                {
                  'id': id,
                  'label': name,
                  'price': 9000,
                  'sort': 0,
                  'is_active': active,
                  'cost_incomplete': false,
                  'recipe': [
                    line('flour', 'Flour', null),
                    line('honey', 'Honey', 'own'),
                    line('box', 'Cake box', 'rule'),
                    line('dough', 'Dough', 'base'),
                  ],
                },
            ],
          }),
        )
        ..on(
          'GET',
          '/inventory/orgs/{org_id}/catalog',
          (_) => MockResponse.ok([
            {
              'id': FactoryIds.carrot,
              'org_id': SeedIds.sabahOrg,
              'name': 'Carrot cake',
              'unit': 'pcs',
              'category_id': 'c',
              'category_name': 'General',
              'category_slug': 'general',
              'is_active': true,
              'created_at': _at,
              'updated_at': _at,
            },
          ]),
        );
      final h = await pumpFactory(
        tester,
        path: '/factory/products',
        server: s.server,
        db: s.db,
      );
      await h.tap(find.byType(DashPageMenu));
      await h.tap(find.text('Move a recipe to the factory'));
      DashSelectField<String> field(String key) =>
          tester.widget<DashSelectField<String>>(_key(key));
      field('move-item').onChanged('m');
      await h.settle();
      field('move-product').onChanged(FactoryIds.carrot);
      await h.settle();
      expect([for (final o in field('move-size').options) o.label], [shown]);
      expect(field('move-size').value, label, reason: 'its only size');
      await h.enterText(_key('move-batch'), '12');
      expect(find.text('Cake box'), findsNothing);
      await h.tap(find.text('Move to the factory'));
      final sent = h.server
          .callsTo('/production/orgs/{org_id}/boms', method: 'POST')
          .single;
      expect(
        [
          for (final l
              in ((sent.body! as Map)['lines']! as List)
                  .cast<Map<Object?, Object?>>())
            (l['org_ingredient_id'], l['quantity'], l['unit']),
        ],
        [('flour', 6, 'kg'), ('honey', 6, 'kg')],
      );
      await h.flushTimers();
    });
  }
}
