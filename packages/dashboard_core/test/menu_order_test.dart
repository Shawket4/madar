// The menu's order (owner, 2026-12-04): by category, then A to Z. The rule
// is madar-shared's, run in Rust through the bridge; these hold the bridge
// (`rules.itemOrder`) and the dashboard's way in (`inMenuOrder`) to the
// hand-computed vectors every other reader is pinned by
// (madar-catalog `menu_order_vectors.json`, `items`).
import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

typedef _Json = Map<String, Object?>;

List<_Json> _list(Object? v) => (v! as List).cast<_Json>();

/// A vector's category as `GET /categories` sends it: the fields the rule
/// reads as given (a missing position is 0, a missing switch is on, as the
/// rule reads them), the rest filled in.
Category _category(_Json c) => Category.fromJson({
  'id': c['id'],
  'name': c['name'],
  'name_translations': c['name_translations'] ?? const <String, Object?>{},
  'display_order': c['display_order'] ?? 0,
  'is_active': c['is_active'] ?? true,
  'org_id': 'org',
  'created_at': '2026-12-04T00:00:00Z',
  'updated_at': '2026-12-04T00:00:00Z',
});

void main() {
  final cases = _list((sharedVectors('menu_order')! as Map)['items']);

  test('rules.itemOrder: the item vectors, as the API sends the rows', () {
    expect(cases.length, greaterThanOrEqualTo(16));
    for (final c in cases) {
      final items = _list(c['items']);
      final order = rules.itemOrder(
        itemsJson: jsonEncode(items),
        categoriesJson: jsonEncode(c['categories']),
        locale: c['locale']! as String,
      );
      expect(
        [for (final i in order) items[i]['id']],
        c['expected'],
        reason: c['name']! as String,
      );
    }
  });

  test('inMenuOrder: the item vectors, from any starting order', () {
    for (final c in cases) {
      final categories = _list(c['categories']).map(_category).toList();
      for (final items in [
        _list(c['items']),
        _list(c['items']).reversed.toList(),
      ]) {
        final got = inMenuOrder(
          items,
          categories: categories,
          locale: c['locale']! as String,
          row: (i) => (
            id: i['id']! as String,
            name: i['name']! as String,
            nameTranslations: i['name_translations'],
            categoryId: i['category_id'] as String?,
          ),
        );
        expect(
          [for (final i in got) i['id']],
          c['expected'],
          reason: c['name']! as String,
        );
      }
    }
  });

  test('a list the rule cannot read keeps the order it has', () {
    expect(
      rules.itemOrder(
        itemsJson: 'not json',
        categoriesJson: '[]',
        locale: 'en',
      ),
      isEmpty,
    );
    expect(
      rules.itemOrder(itemsJson: '[]', categoriesJson: '{', locale: 'en'),
      isEmpty,
    );
  });
}
