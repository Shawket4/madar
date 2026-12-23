/// The items page's own reads (the shared ones — categories, add-ons, groups,
/// the ingredient catalog — are in `shared/menu_providers.dart`). Each is
/// keyed by exactly the params its request sends, as the web's query key.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../combined/combined_providers.dart' show prefetchCombined;
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';

/// `listMenuCatalog`'s params (`per_page` is the device's
/// `pageSizeProvider`; [page] is 1-based).
typedef CatalogQuery = ({
  String orgId,
  String? categoryId,
  String? search,
  bool? hasRecipe,
  int page,
});

/// `GET /costing/catalog`: one page of items with their per-size costs.
final menuCatalogProvider = FutureProvider.autoDispose
    .family<PaginatedMenuItems, CatalogQuery>((ref, q) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.costingCatalog);
      return ref
          .watch(apiProvider)
          .menu
          .listMenuCatalog(
            orgId: q.orgId,
            categoryId: q.categoryId,
            search: q.search,
            hasRecipe: q.hasRecipe,
            page: q.page,
            perPage: ref.watch(pageSizeProvider),
          );
    });

/// `GET /branch-menu-overrides?branch_id` (one branch scoped).
final branchMenuOverridesProvider = FutureProvider.autoDispose
    .family<List<BranchMenuOverride>, String>((ref, branchId) {
      ref.webCache();
      watchMenuPath(ref, MenuPaths.branchMenuOverrides);
      return ref
          .watch(apiProvider)
          .menu
          .listBranchMenuOverrides(branchId: branchId);
    });

/// The catalog page the page opens on (and the route warms).
CatalogQuery firstCatalogPage(String orgId) =>
    (orgId: orgId, categoryId: null, search: null, hasRecipe: null, page: 1);

/// The route's prefetch: catalog page 1 and the categories, with the page's own
/// keys; with a branch picked, its item overrides. On the Categories tab, the
/// combined ones under them too.
void prefetchMenuItems(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  warm(menuCategoriesProvider(org));
  if (warm.query['tab'] == 'categories') return prefetchCombined(warm, s);
  warm(menuCatalogProvider(firstCatalogPage(org)));
  if (s.branchId case final b?) warm(branchMenuOverridesProvider(b));
}
