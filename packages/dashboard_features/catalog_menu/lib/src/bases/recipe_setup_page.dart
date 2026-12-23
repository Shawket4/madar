/// `/menu/recipe-setup` (`?tab=packaging`): what many recipes share, the bases
/// and the packaging (the web's `features/menu/recipe/recipe-setup-page.tsx`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashRoutePrefetch;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/menu_no_org.dart';
import '../shared/menu_providers.dart';
import 'bases_providers.dart';
import 'bases_tab.dart';
import 'packaging_tab.dart';

const String recipeSetupPath = '/menu/recipe-setup';

/// The page's tabs (`?tab=`).
enum RecipeSetupTab { bases, packaging }

class RecipeSetupPage extends ConsumerWidget {
  const RecipeSetupPage({this.tab = RecipeSetupTab.bases, super.key});

  final RecipeSetupTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    String at(RecipeSetupTab v) => '$recipeSetupPath?tab=${v.name}';
    final tabs = DashTabs<RecipeSetupTab>(
      value: tab,
      onChange: (v) => context.go(at(v)),
      onIntent: (v) => ref.prefetchRoute(at(v)),
      items: [
        DashTab(value: RecipeSetupTab.bases, label: t('modeling.setup.bases')),
        DashTab(
          value: RecipeSetupTab.packaging,
          label: t('modeling.setup.packaging'),
        ),
      ],
    );
    return DashPageScope(
      branch: false,
      dates: false,
      child: orgId == null
          ? DashListPage(
              title: t('modeling.setup.title'),
              child: const MenuNoOrgState(),
            )
          : switch (tab) {
              RecipeSetupTab.bases => BasesTab(orgId: orgId, tabs: tabs),
              RecipeSetupTab.packaging => PackagingTab(
                orgId: orgId,
                tabs: tabs,
              ),
            },
    );
  }
}

/// The route's prefetch: the open tab's reads.
void prefetchRecipeSetup(DashPrefetcher warm, Scope s) {
  final org = s.orgId;
  if (org == null) return;
  warm(ingredientCatalogProvider(org));
  if (warm.query['tab'] != RecipeSetupTab.packaging.name) {
    warm(recipeBasesProvider(org));
    return;
  }
  warm(packagingRulesProvider(org));
  warm(menuCategoriesProvider(org));
  warm(packagingItemOptionsProvider(org));
}
