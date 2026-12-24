/// The reads several inventory pages share, as providers (one cache per org
/// or branch, so Today, Ingredients, Purchasing, Counts and the dialogs
/// agree), and the web's `invalidateInventory()`.
///
/// Every provider here watches the core's [realtimeEpochProvider] for its
/// path, so [invalidateInventory] (and a realtime `resync`) refetches it. A
/// unit's own providers do the same with their own paths.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The path families an inventory change makes stale (`lib.ts:16`).
const List<String> inventoryPathFamilies = [
  '/inventory',
  '/stocktakes',
  '/purchasing',
  '/reports',
  // An ingredient's cost is in every food cost figure.
  '/costing',
  '/menu-items',
  '/recipes',
  '/insights',
];

/// `invalidateInventory()`: every read under [inventoryPathFamilies] —
/// this area's and the reports area's — refetches. Call it after every
/// successful inventory mutation, before the success toast.
void invalidateInventory(WidgetRef ref) =>
    ref.read(realtimeBusProvider).invalidate(inventoryPathFamilies);

/// [invalidateInventory] from inside a provider or notifier.
void invalidateInventoryFrom(Ref ref) =>
    ref.read(realtimeBusProvider).invalidate(inventoryPathFamilies);

/// `GET /inventory/orgs/{org_id}/catalog` (listCatalog), by name.
final inventoryCatalogProvider = FutureProvider.autoDispose
    .family<List<OrgIngredient>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/catalog'));
      return ref.watch(apiProvider).inventory.listCatalog(orgId: orgId);
    });

/// `GET /inventory/orgs/{org_id}/categories` (listIngredientCategories).
final ingredientCategoriesProvider = FutureProvider.autoDispose
    .family<List<IngredientCategory>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/categories'));
      return ref
          .watch(apiProvider)
          .inventory
          .listIngredientCategories(orgId: orgId);
    });

/// `GET /purchasing/orgs/{org_id}/suppliers` (listSuppliers), by name.
final inventorySuppliersProvider = FutureProvider.autoDispose
    .family<List<Supplier>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/suppliers'));
      return ref.watch(apiProvider).purchasing.listSuppliers(orgId: orgId);
    });

/// `GET /inventory/branches/{branch_id}/stock` (listBranchStock): the whole
/// catalog as one branch sees it.
final branchStockProvider = FutureProvider.autoDispose
    .family<List<BranchStockRow>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/branches/$branchId/stock'));
      return ref
          .watch(apiProvider)
          .inventory
          .listBranchStock(branchId: branchId);
    });

/// `GET /stocktakes/branches/{branch_id}` (listStocktakes); pass
/// [Scope.scopeBranchId] (the all-branches sentinel rolls the org up).
final stocktakesProvider = FutureProvider.autoDispose
    .family<List<Stocktake>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/stocktakes/branches/$branchId'));
      return ref
          .watch(apiProvider)
          .stocktakes
          .listStocktakes(branchId: branchId);
    });

/// `GET /inventory/branches/{branch_id}/waste` (the server's default page:
/// the 200 most recent): Today's waste section and the Waste log share it.
final todayWasteProvider = FutureProvider.autoDispose
    .family<List<StockMovement>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/branches/$branchId/waste'));
      return ref.watch(apiProvider).inventory.listWaste(branchId: branchId);
    });

/// The active suppliers a picker offers (inactive ones are listed on the
/// Suppliers tab only, INV-PUR-059).
List<Supplier> activeSuppliers(List<Supplier> all) => [
  for (final s in all)
    if (s.isActive) s,
];

/// A read as a table or a section shows it: the web's `isLoading` is a
/// FIRST load only (a refetch keeps the rows), and an error wins over rows
/// (React Query keeps `error` beside stale `data`).
extension InventoryAsyncX<T> on AsyncValue<T> {
  /// The words for a failed read once its automatic retries are spent, kept
  /// while a manual Retry runs (never an empty state in between), or null.
  String? errorText(Translator t) =>
      hasError && !retrying ? errorMessage(error, t) : null;
}

// ── Settings ───────────────────────────────────────────────────────────────

/// `GET /inventory/orgs/{org_id}/settings` (getInventorySettings): the org's
/// stock rules, set under Settings, Stock and suppliers; read here for the
/// transfer switches.
final inventorySettingsProvider = FutureProvider.autoDispose
    .family<OrgInventorySettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .inventory
          .getInventorySettings(orgId: orgId);
    });
