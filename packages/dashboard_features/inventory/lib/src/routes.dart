/// The inventory area's pages (`/inventory/today`, `/inventory/counts`,
/// `/inventory/ingredients`, `/inventory/purchasing`, `/inventory/waste`,
/// `/inventory/transfers`) with the web's capabilities (any-of, from the
/// generated nav) and module (`pos`); an order, a supplier and an ingredient
/// each have a page of their own. `/inventory/payables` (the `payables`
/// module) lives here too (`src/payables/`).
///
/// The legacy paths (`/inventory`, `/inventory/items`, `/inventory/reports`)
/// are the shell's redirects (INV-ALL-007).
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'counts/counts_page.dart';
import 'ingredients/ingredient_page.dart';
import 'ingredients/ingredients_page.dart';
import 'payables/payables_page.dart';
import 'payables/payables_prefetch.dart';
import 'purchasing/order_page.dart';
import 'purchasing/purchasing_data.dart';
import 'purchasing/purchasing_page.dart';
import 'purchasing/supplier_page.dart';
import 'shared/inventory_data.dart';
import 'today/today_page.dart';
import 'today/today_providers.dart';
import 'transfers/transfers_data.dart';
import 'transfers/transfers_page.dart';
import 'waste/waste_data.dart';
import 'waste/waste_page.dart';

Widget _today(BuildContext context, GoRouterState state) => const TodayPage();

Widget _counts(BuildContext context, GoRouterState state) => const CountsPage();

Widget _ingredients(BuildContext context, GoRouterState state) =>
    const IngredientsPage();

Widget _purchasing(BuildContext context, GoRouterState state) =>
    const PurchasingPage();

Widget _waste(BuildContext context, GoRouterState state) => const WastePage();

Widget _transfers(BuildContext context, GoRouterState state) =>
    const TransfersPage();

Widget _ingredient(BuildContext context, GoRouterState state) =>
    IngredientPage(ingredientId: state.pathParameters['ingredientId']!);

Widget _order(BuildContext context, GoRouterState state) =>
    OrderPage(orderId: state.pathParameters['orderId']!);

Widget _supplier(BuildContext context, GoRouterState state) =>
    SupplierPage(supplierId: state.pathParameters['supplierId']!);

Widget _payables(BuildContext context, GoRouterState state) =>
    const PayablesPage();

/// The tabs Bills & payments had before: debit notes, the schedule and aging
/// are second views, a statement is on its supplier's page, payment terms are
/// a setting (web `payables/search.ts`).
String? oldPayablesTab(Uri uri) {
  final q = Map<String, String>.of(uri.queryParameters);
  final supplier = q['supplier'];
  String at(String path, Map<String, String> query) =>
      Uri(path: path, queryParameters: query).toString();
  switch (q['tab']) {
    case 'debitNotes':
      return at(uri.path, {...q, 'tab': 'bills', 'view': 'debitNotes'});
    case 'schedule':
      return at(uri.path, {...q, 'tab': 'payments', 'view': 'schedule'});
    case 'aging':
      return at(uri.path, {...q, 'tab': 'balances', 'view': 'aging'});
    case 'statement' when supplier != null && supplier.isNotEmpty:
      return at(
        '/inventory/suppliers/$supplier',
        {...q, 'tab': 'statement'}..remove('supplier'),
      );
    case 'statement':
      return at(uri.path, {...q, 'tab': 'balances'});
    case 'terms':
      return at('/settings/stock', {'tab': 'terms'});
    default:
      return null;
  }
}

String? _oldPayables(BuildContext context, GoRouterState state) =>
    oldPayablesTab(state.uri);

const List<DashRoute> inventoryRoutes = [
  DashRoute(
    path: '/inventory/today',
    builder: _today,
    titleKey: 'nav.invToday',
    titleFallback: 'Today',
    caps: [Cap.inventoryRead],
    module: OrgModule.pos,
    prefetch: _prefetchToday,
  ),
  DashRoute(
    path: '/inventory/counts',
    builder: _counts,
    titleKey: 'nav.invCounts',
    titleFallback: 'Stock counts',
    caps: [Cap.inventoryCountsRead],
    module: OrgModule.pos,
    prefetch: _prefetchCounts,
  ),
  DashRoute(
    path: '/inventory/ingredients',
    builder: _ingredients,
    titleKey: 'nav.ingredients',
    titleFallback: 'Ingredients',
    caps: [Cap.inventoryRead],
    module: OrgModule.pos,
    prefetch: _prefetchIngredients,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/inventory/ingredients/:ingredientId',
    builder: _ingredient,
    titleKey: 'nav.ingredients',
    titleFallback: 'Ingredients',
    caps: [Cap.inventoryRead],
    module: OrgModule.pos,
    prefetch: _prefetchIngredient,
  ),
  DashRoute(
    path: '/inventory/purchasing',
    builder: _purchasing,
    titleKey: 'nav.invPurchasing',
    titleFallback: 'Purchasing',
    caps: [Cap.purchasingOrdersRead, Cap.purchasingSuppliersRead],
    module: OrgModule.pos,
    prefetch: _prefetchPurchasing,
    rememberQuery: ['tab', 'view'],
  ),
  DashRoute(
    path: '/inventory/purchasing/:orderId',
    builder: _order,
    titleKey: 'nav.invPurchasing',
    titleFallback: 'Purchasing',
    caps: [Cap.purchasingOrdersRead],
    module: OrgModule.pos,
    prefetch: _prefetchOrder,
  ),
  DashRoute(
    path: '/inventory/suppliers/:supplierId',
    builder: _supplier,
    titleKey: 'nav.invPurchasing',
    titleFallback: 'Purchasing',
    caps: [Cap.purchasingSuppliersRead],
    module: OrgModule.pos,
    prefetch: _prefetchSupplier,
  ),
  DashRoute(
    path: '/inventory/waste',
    builder: _waste,
    titleKey: 'nav.invWaste',
    titleFallback: 'Waste',
    caps: [Cap.inventoryWasteRead],
    module: OrgModule.pos,
    prefetch: _prefetchWaste,
  ),
  DashRoute(
    path: '/inventory/transfers',
    builder: _transfers,
    titleKey: 'nav.invTransfers',
    titleFallback: 'Transfers',
    caps: [Cap.inventoryTransfersRead],
    module: OrgModule.pos,
    prefetch: _prefetchTransfers,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/inventory/payables',
    builder: _payables,
    redirect: _oldPayables,
    titleKey: 'nav.invPayables',
    titleFallback: 'Bills & payments',
    caps: [
      Cap.purchasingBillsRead,
      Cap.purchasingPaymentsRead,
      Cap.purchasingStatementsRead,
    ],
    module: OrgModule.payables,
    prefetch: prefetchPayables,
    rememberQuery: ['tab', 'view', 'supplier'],
  ),
];

/// What Today reads (`TodayData.watch`): the branch's valuation, low stock,
/// stock and waste, or the org roll-up; the orders due by the end of today
/// either way; the branch's counts too.
void _prefetchToday(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  final b = s.branchId;
  if (b != null) {
    warm(todayBranchValuationProvider(b));
    warm(todayBranchLowStockProvider(b));
    warm(branchStockProvider(b));
    warm(todayWasteProvider(b));
  } else if (orgId != null) {
    warm(todayOrgValuationProvider(orgId));
    warm(todayOrgLowStockProvider(orgId));
  }
  if (b != null) warm(stocktakesProvider(b));
  if (orgId != null) {
    // The Receive dialog marks archived ingredients from it.
    warm(inventoryCatalogProvider(orgId));
    // Keyed by the end of today in the shop's zone: the same key all day.
    final bounds = warm.read(todayBoundsProvider);
    warm(todayOrdersProvider((orgId: orgId, expectedBefore: bounds.endIso)));
  }
}

/// The web's `prefetchRoute('/inventory/counts')`: the counts list, the
/// picked branch's or every branch's (the page's first key).
void _prefetchCounts(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(stocktakesProvider(s.scopeBranchId));
}

/// The web's `prefetchRoute('/inventory/purchasing')`, with the page's own
/// first key (the all-branches id with All branches, every status). The
/// suppliers and the catalog are for its next tabs and New order.
void _prefetchPurchasing(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(inventorySuppliersProvider(orgId));
  warm(inventoryCatalogProvider(orgId));
  warm(purchaseOrdersProvider((branchId: s.scopeBranchId, status: null)));
}

/// An order's page: the order, its deliveries, and the ingredients' units.
void _prefetchOrder(DashPrefetcher warm, Scope s) {
  final id = warm.params['orderId'];
  if (id == null) return;
  warm(purchaseOrderProvider(id));
  warm(poReceiptsProvider(id));
  if (s.orgId case final orgId?) warm(inventoryCatalogProvider(orgId));
}

/// A supplier's page: they are a row of the shop's list; the Orders tab, when
/// the link asks for it, reads the orders.
void _prefetchSupplier(DashPrefetcher warm, Scope s) {
  if (s.orgId case final orgId?) warm(inventorySuppliersProvider(orgId));
  if (warm.query['tab'] == 'orders') {
    warm(purchaseOrdersProvider((branchId: s.scopeBranchId, status: null)));
  }
}

/// An ingredient's page: its row of the catalog, what its form picks from, and
/// its level at every place that is open.
void _prefetchIngredient(DashPrefetcher warm, Scope s) {
  _prefetchIngredients(warm, s);
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(ingredientCategoriesProvider(orgId));
  warm(inventorySuppliersProvider(orgId));
  for (final b in warm.read(branchesProvider).value ?? const <Branch>[]) {
    if (b.isActive) warm(branchStockProvider(b.id));
  }
}

/// The web's `prefetchRoute('/inventory/ingredients')`: the org catalog, the
/// org's branches and, with a branch, its stock — the keys the page watches.
void _prefetchIngredients(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) {
    warm(inventoryCatalogProvider(s.orgId!));
    warm(branchesProvider);
  }
  if (s.branchId != null) {
    warm(branchStockProvider(s.branchId!));
  }
}

/// The web's `prefetchRoute('/inventory/waste')`: the log and the period's
/// waste by reason, the picked branch's or every branch's.
void _prefetchWaste(DashPrefetcher warm, Scope s) {
  if (s.orgId == null) return;
  warm(wasteLogProvider((branchId: s.scopeBranchId, limit: wasteWindow)));
  warm(wasteReportProvider(s.wasteRange));
}

/// The web's `prefetchRoute('/inventory/transfers')`: the org's branches
/// (and, with the cap, the places a transfer can go), the first list (both
/// ways, every status) and, with a location picked, the person's rights
/// there.
void _prefetchTransfers(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId != null) {
    warm(branchesProvider);
    // The org's transfer switches (Release D): the tab bar, dialogs and
    // drawer read them on open.
    warm(inventorySettingsProvider(orgId));
    // Only with the cap, as the page asks (INV-TRF-041).
    if (warm.read(authzProvider).can(Cap.inventoryTransfersCreate)) {
      warm(transferLocationsProvider(orgId));
    }
    warm(transfersProvider(s.transfersKey()));
  }
  final b = s.branchId;
  if (b != null) {
    // Whether this person may send from here.
    warm(authzAtProvider(b));
  }
}
