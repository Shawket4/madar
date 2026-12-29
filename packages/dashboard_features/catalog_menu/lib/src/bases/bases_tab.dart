/// Recipe setup › Bases (the web's `features/menu/recipe/bases-tab.tsx`): line
/// sets several drinks share ("Blended matcha"), expanded into the sizes that
/// use them. A save reaches every one of those sizes.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show RecipeBaseOut;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'base_editor_dialog.dart';
import 'bases_providers.dart';
import 'bases_widgets.dart';
import 'recipe_setup_page.dart' show RecipeSetupTab;

class BasesTab extends ConsumerWidget {
  const BasesTab({required this.orgId, required this.tabs, super.key});

  final String orgId;
  final DashTabs<RecipeSetupTab> tabs;

  static String _name(RecipeBaseOut b, String lang) =>
      translatedName(b.name, {'ar': b.nameAr}, lang);

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    RecipeBaseOut b,
  ) async {
    final t = ref.read(tProvider);
    // Captured first: the refresh happens even if the page goes away while the
    // request is out.
    final container = ProviderScope.containerOf(context, listen: false);
    final invalidate = ref.menuInvalidate;
    final ok = await dashConfirm(
      context,
      title: t('modeling.bases.deleteTitle', args: {'name': _name(b, t.lang)}),
      text: t('modeling.bases.deleteReach', count: b.sizeCount),
      verb: t('common.delete'),
      danger: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await container.read(apiProvider).menu.deleteBase(id: b.id);
      invalidateBases(container, invalidate);
      if (!context.mounted) return;
      DashToast.success(context, t('modeling.bases.deleted'));
    } on Object catch (e) {
      if (!context.mounted) return;
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuItemsEdit)),
    );
    // What the editor's ingredient picker reads, with the page.
    ref.watch(ingredientCatalogProvider(orgId));
    final provider = recipeBasesProvider(orgId);
    final q = ref.watch(provider);
    void edit(RecipeBaseOut? b) =>
        unawaited(showBaseEditor(context, orgId: orgId, base: b));
    String used(RecipeBaseOut b) => t(
      'modeling.bases.affects',
      args: {'items': b.itemCount, 'sizes': b.sizeCount},
    );
    int ingredients(RecipeBaseOut b) =>
        {for (final l in b.lines) l.ingredientId}.length;

    return DashListPage(
      title: t('modeling.setup.title'),
      description: t('modeling.bases.subtitle'),
      tabs: tabs,
      primary: canEdit
          ? DashButton(
              label: t('modeling.bases.new'),
              icon: 'plus',
              onPressed: () => edit(null),
            )
          : null,
      child: DashDataTable<RecipeBaseOut>(
        columns: [
          DashColumn(
            id: 'name',
            label: t('common.name'),
            text: (b) => _name(b, t.lang),
            phone: DashPhoneRole.title,
            flex: 3,
            cell: (context, b) =>
                NameWithState(name: _name(b, t.lang), active: b.isActive),
          ),
          DashColumn(
            id: 'used',
            label: t('modeling.setup.usedBy'),
            text: used,
            flex: 2,
            cell: (context, b) => Text(
              used(b),
              style: DashType.body.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
          ),
          DashColumn(
            id: 'lines',
            label: t('modeling.setup.ingredients'),
            text: (b) => '${ingredients(b)}',
            numeric: true,
          ),
        ],
        rows: q.value ?? const [],
        rowKey: (b) => b.id,
        loading: q.awaitingFirst,
        errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
        onRetry: () => ref.invalidate(provider),
        retrying: q.isLoading,
        onRowTap: canEdit ? edit : null,
        // The editor reads the base's usage.
        onRowIntent: (b) => ref.warm(baseUsageProvider(b.id)),
        rowSemanticLabel: (b) => _name(b, t.lang),
        rowActions: canEdit
            ? (context, b) => DashRowMenu(
                name: _name(b, t.lang),
                acts: [
                  DashAct(
                    label: t('common.edit'),
                    icon: 'pencil',
                    run: () => edit(b),
                  ),
                  DashAct(
                    label: t('common.delete'),
                    icon: 'trash-2',
                    danger: true,
                    run: () => unawaited(_delete(context, ref, b)),
                  ),
                ],
              )
            : null,
        empty: DashEmptyState(
          icon: 'layers-3',
          title: t('modeling.bases.empty'),
          description: t('modeling.bases.emptyHint'),
        ),
      ),
    );
  }
}
