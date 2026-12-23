/// `/menu/import`: bring the menu over from Foodics (the Setup page's
/// "Import from Foodics" opens it). The card adds into an empty menu and
/// replaces any other; what the menu holds is read from the categories and
/// the first catalog page (its `total`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../items/items_providers.dart';
import '../shared/menu_no_org.dart';
import '../shared/menu_providers.dart';
import 'foodics_import.dart';

class MenuImportPage extends ConsumerWidget {
  const MenuImportPage({super.key});

  static const String path = '/menu/import';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(orgIdProvider);
    final categories = orgId == null
        ? null
        : ref.watch(menuCategoriesProvider(orgId));
    final items = orgId == null
        ? null
        : ref.watch(menuCatalogProvider(firstCatalogPage(orgId)));
    return DashRecordPage(
      back: DashBack(to: '/setup', label: t('nav.setup')),
      title: t('menuImport.title'),
      width: DashPageWidth.reading,
      loading: orgId != null && !(categories!.hasValue && items!.hasValue),
      error: categories?.error ?? items?.error,
      onRetry: orgId == null
          ? null
          : () => ref
              ..invalidate(menuCategoriesProvider(orgId))
              ..invalidate(menuCatalogProvider(firstCatalogPage(orgId))),
      child: orgId == null
          ? const MenuNoOrgState()
          : FoodicsImportCard(
              orgId: orgId,
              categories: categories?.value?.length ?? 0,
              items: items?.value?.total ?? 0,
            ),
    );
  }
}
