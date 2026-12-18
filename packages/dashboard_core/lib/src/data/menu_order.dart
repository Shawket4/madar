/// The menu's order (owner, 2026-12-04: "by category first, then A to Z, no
/// matter what screen"): a list of the org's menu items by the place of its
/// category (the manager's order, the one the category list shows), then A
/// to Z by the name the reader sees, then the id; an item with no category,
/// or whose category is deleted or switched off, after the rest.
///
/// The rule is madar-shared's (madar-catalog `order::item_order`), run in
/// Rust through the bridge (`rules.itemOrder`), never a Dart copy. The web's
/// `inItemOrder` and `useInMenuOrder` (`features/menu/use-in-menu-order.ts`).
///
/// The server already lists the menu in this order as a reader in English
/// sees it, so a list the server pages (Menu > Items, Pricing, Combos)
/// follows it with nothing done here. This file is for a list read whole that
/// shows translated names: it asks again for the reader's own language, so a
/// dashboard in Arabic is A to Z in Arabic.
library;

import 'dart:convert';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/src/api_provider.dart';
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/data/query_cache.dart';
import 'package:dashboard_core/src/generated/capabilities.dart';
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

/// What the rule reads of one menu row: the API's own fields.
typedef MenuOrderRow = ({
  String id,
  String name,
  Object? nameTranslations,
  String? categoryId,
});

/// [items] in the menu's order for a reader in [locale], each read by [row].
///
/// [categories] is the org's category list (`GET /categories`; a deleted one
/// holds no place). The list comes back as given when the rule cannot read
/// it, so a list is never lost to its order.
List<T> inMenuOrder<T>(
  List<T> items, {
  required List<Category> categories,
  required String locale,
  required MenuOrderRow Function(T item) row,
}) {
  if (items.length < 2) return items;
  final order = rules.itemOrder(
    itemsJson: jsonEncode([
      for (final item in items)
        () {
          final r = row(item);
          return {
            'id': r.id,
            'name': r.name,
            'name_translations': r.nameTranslations is Map
                ? r.nameTranslations
                : null,
            'category_id': r.categoryId,
          };
        }(),
    ]),
    categoriesJson: jsonEncode([
      for (final c in categories)
        if (c.deletedAt == null)
          {
            'id': c.id,
            'name': c.name,
            'name_translations': c.nameTranslations,
            'display_order': c.displayOrder,
            'is_active': c.isActive,
          },
    ]),
    locale: locale,
  );
  if (order.length != items.length) return items;
  return [for (final i in order) items[i]];
}

/// `GET /menu-items` rows in the menu's order ([inMenuOrder]).
List<MenuItem> menuItemsInOrder(
  List<MenuItem> items,
  List<Category> categories,
  String locale,
) => inMenuOrder(
  items,
  categories: categories,
  locale: locale,
  row: (m) => (
    id: m.id,
    name: m.name,
    nameTranslations: m.nameTranslations,
    categoryId: m.categoryId,
  ),
);

/// `GET /categories?org_id=`: the categories the menu is ordered by (a web
/// query: `ref.webCache()`, fresh for five minutes, as the web's hook reads
/// it; a reorder on another screen reaches it through the realtime epoch).
final menuOrderCategoriesProvider = FutureProvider.autoDispose
    .family<List<Category>, String>((ref, orgId) {
      ref.webCache(staleTime: const Duration(minutes: 5));
      ref.watch(realtimeEpochProvider('/categories'));
      return ref.watch(apiProvider).menu.listCategories(orgId: orgId);
    });

/// For a provider that derives from an unpaged read of the org's menu:
/// [items] in the menu's order for this reader. Until the categories arrive
/// (or if they fail, or the person may not read them) the items stay as the
/// server listed them.
AsyncValue<List<MenuItem>> watchInMenuOrder(
  Ref ref,
  String orgId,
  AsyncValue<List<MenuItem>> items,
) {
  // A person who may not read the categories keeps the server's order (the
  // rule for a reader in English) rather than asking for a refusal.
  final mayRead = ref.watch(
    authzProvider.select((a) => a.can(Cap.menuCategoriesRead)),
  );
  if (!mayRead) return items;
  final categories = ref.watch(menuOrderCategoriesProvider(orgId)).value;
  final locale = ref.watch(localeProvider);
  if (categories == null) return items;
  return items.whenData((v) => menuItemsInOrder(v, categories, locale));
}
