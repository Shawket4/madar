/// `/menu/items` (`?tab=categories`): everything the shop sells, and the
/// categories it is grouped in (the web's `features/menu/menu-items-page.tsx`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashRoutePrefetch;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/menu_no_org.dart';
import 'categories_tab.dart';
import 'items_data.dart';
import 'items_tab.dart';

/// Items' address.
const String menuItemsPath = '/menu/items';

class MenuItemsPage extends ConsumerWidget {
  const MenuItemsPage({this.tab = MenuTab.items, this.recipe, super.key});

  final MenuTab tab;

  /// `?recipe=missing|has` (the Setup page's recipes row): opens the items on
  /// that filter, over what the page remembered.
  final RecipeFilter? recipe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final tabs = DashTabs<MenuTab>(
      value: tab,
      onChange: (v) => context.go('$menuItemsPath?tab=${v.name}'),
      onIntent: (v) => ref.prefetchRoute('$menuItemsPath?tab=${v.name}'),
      items: [
        DashTab(value: MenuTab.items, label: t('nav.items')),
        DashTab(value: MenuTab.categories, label: t('menu.categories')),
      ],
    );
    return DashPageScope(
      branch: true,
      dates: false,
      child: orgId == null
          ? DashListPage(title: t('nav.items'), child: const MenuNoOrgState())
          : switch (tab) {
              MenuTab.items => ItemsTab(
                orgId: orgId,
                tabs: tabs,
                recipe: recipe,
              ),
              MenuTab.categories => CategoriesTab(orgId: orgId, tabs: tabs),
            },
    );
  }
}
