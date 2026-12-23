/// The menu area's pages, module `pos`: `/menu/items` (`?tab=categories`),
/// `/menu/items/:itemId`, `/menu/groups` (Choices & add-ons), `/menu/pricing`,
/// `/menu/recipe-setup` (`?tab=packaging`) and `/menu/import`. The old
/// addresses (`/menu/combined`, `/menu/addons`, `/menu/bases`,
/// `/menu/packaging`) redirect here (the shell's `legacyRedirects`).
///
/// No page carries capabilities: a person who types the address sees the page
/// and the server refuses what they may not read or write. The sidebar and the
/// command palette keep the nav's caps.
///
/// The item editor is its own top-level route: the items page is not built
/// under it.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'bases/recipe_setup_page.dart';
import 'choices/choices_page.dart';
import 'choices/choices_providers.dart' show choicesListProvider;
import 'items/items_data.dart' show MenuTab, RecipeFilter;
import 'items/items_page.dart';
import 'items/items_providers.dart'
    show firstCatalogPage, menuCatalogProvider, prefetchMenuItems;
import 'menu_import/menu_import_page.dart';
import 'pricing/pricing_page.dart';
import 'pricing/pricing_providers.dart' show prefetchPricing;
import 'shared/menu_providers.dart';
import 'studio/menu_studio_page.dart';
import 'studio/studio_providers.dart';

Widget _items(BuildContext context, GoRouterState state) {
  final q = state.uri.queryParameters;
  return MenuItemsPage(
    tab: MenuTab.values.asNameMap()[q['tab']] ?? MenuTab.items,
    recipe: RecipeFilter.values.asNameMap()[q['recipe']],
  );
}

Widget _studio(BuildContext context, GoRouterState state) => MenuStudioPage(
  // Another item is another page: nothing typed on one reaches the next.
  key: ValueKey(state.pathParameters['itemId']),
  itemId: state.pathParameters['itemId']!,
  tab: state.uri.queryParameters['tab'],
);

Widget _choices(BuildContext context, GoRouterState state) => ChoicesPage(
  edit: state.uri.queryParameters['edit'],
  q: state.uri.queryParameters['q'],
);

Widget _pricing(BuildContext context, GoRouterState state) =>
    PricingAvailabilityPage(tab: state.uri.queryParameters['tab']);

Widget _recipeSetup(BuildContext context, GoRouterState state) =>
    RecipeSetupPage(
      tab:
          RecipeSetupTab.values.asNameMap()[state.uri.queryParameters['tab']] ??
          RecipeSetupTab.bases,
    );

Widget _import(BuildContext context, GoRouterState state) =>
    const MenuImportPage();

const List<DashRoute> catalogMenuRoutes = [
  DashRoute(
    path: menuItemsPath,
    builder: _items,
    titleKey: 'nav.items',
    titleFallback: 'Items',
    module: OrgModule.pos,
    prefetch: prefetchMenuItems,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/menu/items/:itemId',
    builder: _studio,
    titleKey: 'menu.studio.itemTitle',
    titleFallback: 'Menu item',
    module: OrgModule.pos,
    prefetch: _prefetchStudio,
  ),
  DashRoute(
    path: choicesPath,
    builder: _choices,
    titleKey: 'menu.groups.title',
    titleFallback: 'Choices & add-ons',
    module: OrgModule.pos,
    prefetch: _prefetchChoices,
  ),
  DashRoute(
    path: '/menu/pricing',
    builder: _pricing,
    titleKey: 'menu.pricing.title',
    titleFallback: 'Pricing & availability',
    module: OrgModule.pos,
    prefetch: prefetchPricing,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: recipeSetupPath,
    builder: _recipeSetup,
    titleKey: 'modeling.setup.title',
    titleFallback: 'Recipe setup',
    module: OrgModule.pos,
    prefetch: prefetchRecipeSetup,
    rememberQuery: ['tab'],
  ),
  // The Foodics import, opened from the Setup page's menu row. Unlike the
  // pages above it gates itself: it only writes.
  DashRoute(
    path: MenuImportPage.path,
    builder: _import,
    titleKey: 'menuImport.title',
    titleFallback: 'Import your menu from Foodics',
    caps: [Cap.menuItemsCreate],
    module: OrgModule.pos,
    prefetch: _prefetchImport,
  ),
];

/// `/menu/import`: what the menu holds (add or replace).
void _prefetchImport(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  warm(menuCategoriesProvider(org));
  warm(menuCatalogProvider(firstCatalogPage(org)));
}

/// The studio's mount reads (`/menu/items/:itemId`): the aggregate, the item
/// (the meal section's target), the step library, the area's shared reads
/// (ingredients, categories, bases, active groups) and the meal section's
/// combos and full item list. A new item (`new`) reads nothing to warm; the
/// steps' animation files are fetched per step URL once the library lands,
/// and the recipe link only for a linked copy, so the page reads those.
void _prefetchStudio(DashPrefetcher warm, Scope s) {
  final id = warm.params['itemId'];
  final org = s.orgId;
  if (id == null || id == 'new' || org == null) return;
  warm(menuStudioProvider(id));
  warm(studioMenuItemProvider(id));
  // Modifiers: the item's dose groups and where each starts per size.
  warm(itemDosesProvider(id));
  warm(stepPresetsProvider);
  warm(ingredientCatalogProvider(org));
  warm(menuCategoriesProvider(org));
  warm(recipeBasesProvider(org));
  warm(modifierGroupsProvider((orgId: org, includeInactive: false)));
  warm(studioCombosProvider);
  warm(studioMenuOptionsProvider(org));
}

/// `/menu/groups`: the list, inactive included (the page's key), and where
/// each choice is used.
void _prefetchChoices(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  warm(modifierGroupsProvider((orgId: org, includeInactive: true)));
  warm(choicesListProvider((orgId: org, itemId: null)));
}
