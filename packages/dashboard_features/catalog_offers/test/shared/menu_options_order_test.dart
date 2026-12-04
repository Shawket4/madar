// The combo editor's and the deal dialog's item pick list is in the menu's
// order (owner, 2026-12-04): by category in the manager's order, then A to Z
// by the name the reader sees, what has no category on the menu last. The
// order is the bridge's (`inMenuOrder`); the expectations are written by hand.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_catalog_offers/src/shared/menu_options.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/mock.dart' show MemoryPreferences;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _at = '2026-12-04T00:00:00Z';

Category _category(
  String id,
  String name,
  String ar,
  int order, {
  bool on = true,
}) => Category.fromJson({
  'id': id,
  'name': name,
  'name_translations': {'ar': ar},
  'display_order': order,
  'is_active': on,
  'org_id': 'org',
  'created_at': _at,
  'updated_at': _at,
});

MenuItemFull _item(
  String id,
  String name,
  String ar,
  String? categoryId, {
  String? kind,
}) => MenuItemFull.fromJson({
  'id': id,
  'name': name,
  'name_translations': {'ar': ar},
  'category_id': categoryId,
  'kind': kind,
  'base_price': 4500,
  'is_active': true,
  'org_id': 'org',
  'created_at': _at,
  'updated_at': _at,
  'description_translations': const <String, Object?>{},
  'addon_slots': const <Object?>[],
  'allowed_addon_ids': const <Object?>[],
  'optional_fields': const <Object?>[],
  'recipes': const <Object?>[],
  'sizes': const <Object?>[],
});

Future<List<String>> _names(String locale) async {
  final c = ProviderContainer(
    overrides: [
      initialLocaleProvider.overrideWithValue(locale),
      preferencesProvider.overrideWithValue(MemoryPreferences()),
      branchesProvider.overrideWith((ref) async => const <Branch>[]),
      // The manager's order: Food (0), Hot (1); Old (2) is switched off.
      offersCategoriesProvider.overrideWith(
        (ref) async => [
          _category('c1', 'Hot', 'ساخن', 1),
          _category('c2', 'Food', 'مأكولات', 0),
          _category('c3', 'Old', 'قديم', 2, on: false),
        ],
      ),
      // As a server older than the rule lists them: A to Z.
      offersMenuItemsProvider.overrideWith(
        (ref) async => [
          _item('a1', 'Americano', 'أمريكانو', 'c1'),
          _item('a2', 'Bag', 'كيس', null),
          _item('a3', 'Coffee', 'قهوة', 'c1'),
          _item('a8', 'Lunch deal', 'عرض الغداء', 'c2', kind: 'combo'),
          _item('a4', 'Retro shake', 'مخفوق', 'c3'),
          _item('a5', 'Salad', 'سلطة', 'c2'),
          _item('a6', 'Tea', 'شاي', 'c1'),
          _item('a7', 'Toast', 'توست', 'c2'),
        ],
      ),
    ],
  );
  addTearDown(c.dispose);
  final sub = c.listen(menuOptionsProvider, (_, _) {});
  addTearDown(sub.close);
  await c.read(offersCategoriesProvider.future);
  await c.read(offersMenuItemsProvider.future);
  return [for (final i in c.read(menuOptionsProvider).items) i.name];
}

void main() {
  test('in English: Food, then Hot, then what holds no place', () async {
    expect(await _names('en'), [
      'Salad',
      'Toast',
      'Americano',
      'Coffee',
      'Tea',
      // No category; a category that is switched off. A combo is never here.
      'Bag',
      'Retro shake',
    ]);
  });

  test('in Arabic: the same categories, each A to Z in Arabic', () async {
    // Food: توست (ت U+062A) < سلطة (س U+0633). Hot: أمريكانو (أ U+0623) <
    // شاي (ش U+0634) < قهوة (ق U+0642). Last: كيس (ك U+0643) < مخفوق (م U+0645).
    expect(await _names('ar'), [
      'توست',
      'سلطة',
      'أمريكانو',
      'شاي',
      'قهوة',
      'كيس',
      'مخفوق',
    ]);
  });
}
