/// What uses an ingredient, by kind (web `ingredient-usage.tsx`): on its page,
/// where each one opens, and in the archive question, which only lists them.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show IngredientUsage, IngredientUsageRef, ProductionBom;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_parts.dart';

typedef IngredientKey = ({String orgId, String id});

/// `GET /inventory/orgs/{org_id}/catalog/{id}/usage`: what uses it and the
/// places that hold some.
final ingredientUsageProvider = FutureProvider.autoDispose
    .family<IngredientUsage, IngredientKey>((ref, k) {
      ref.watch(
        realtimeEpochProvider('/inventory/orgs/${k.orgId}/catalog/${k.id}'),
      );
      return ref
          .watch(apiProvider)
          .inventory
          .getCatalogItemUsage(orgId: k.orgId, id: k.id);
    });

/// The factory's recipes that use it: the usage endpoint does not list them.
/// None without the factory, or for who may not read its recipes.
final factoryUsagesProvider = FutureProvider.autoDispose
    .family<List<IngredientUsageRef>, IngredientKey>((ref, k) async {
      final on =
          ref.watch(
            orgModulesProvider.select((m) => m.has(OrgModule.factory)),
          ) &&
          ref.watch(authzProvider.select((a) => a.can(Cap.productionBomsRead)));
      if (!on) return const [];
      ref.watch(realtimeEpochProvider('/production/orgs/${k.orgId}/boms'));
      final List<ProductionBom> boms = await ref
          .watch(apiProvider)
          .production
          .listProductionBoms(orgId: k.orgId);
      return [
        for (final b in boms)
          if (b.isActive && b.lines.any((l) => l.orgIngredientId == k.id))
            IngredientUsageRef(
              kind: 'factory_recipe',
              id: b.id,
              name: b.outputName,
            ),
      ];
    });

/// The order the groups show in.
const List<String> usageKinds = [
  'recipe',
  'modifier_option',
  'swap',
  'recipe_base',
  'packaging_rule',
  'factory_recipe',
  'purchase_order',
  'stocktake',
  'transfer',
];

/// A usage kind's label (`inventory.archive.kind.*`).
String usageKindLabel(Translator t, String kind) => switch (kind) {
  'recipe' => t('inventory.archive.kind.recipe'),
  'modifier_option' => t('inventory.archive.kind.modifierOption'),
  'swap' => t('inventory.archive.kind.swap'),
  'recipe_base' => t('inventory.archive.kind.recipeBase'),
  'packaging_rule' => t('inventory.archive.kind.packagingRule'),
  'factory_recipe' => t('inventory.archive.kind.factoryRecipe'),
  'purchase_order' => t('inventory.archive.kind.purchaseOrder'),
  'stocktake' => t('inventory.archive.kind.stocktake'),
  'transfer' => t('inventory.archive.kind.transfer'),
  _ => kind,
};

/// [usages] grouped by kind, in [usageKinds] order (an unknown kind last).
List<(String, List<IngredientUsageRef>)> groupUsages(
  List<IngredientUsageRef> usages,
) {
  final by = <String, List<IngredientUsageRef>>{};
  for (final u in usages) {
    (by[u.kind] ??= []).add(u);
  }
  int rank(String k) {
    final i = usageKinds.indexOf(k);
    return i < 0 ? usageKinds.length : i;
  }

  final kinds = by.keys.toList()..sort((a, b) => rank(a) - rank(b));
  return [for (final k in kinds) (k, by[k]!)];
}

/// Where a usage opens, or null: a person must be allowed in.
String? usagePath(IngredientUsageRef u, Authz a) => switch (u.kind) {
  'purchase_order' when a.can(Cap.purchasingOrdersRead) => orderPath(u.id),
  _ when !a.can(Cap.menuItemsRead) => null,
  'recipe' => '/menu/items/${u.id}',
  'modifier_option' || 'swap' => '/menu/groups',
  'recipe_base' => '/menu/recipe-setup?tab=bases',
  'packaging_rule' => '/menu/recipe-setup?tab=packaging',
  _ => null,
};

/// [links] opens each one.
class UsageList extends ConsumerWidget {
  const UsageList({required this.usages, this.links = false, super.key});

  final List<IngredientUsageRef> usages;
  final bool links;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final a = ref.watch(authzProvider);
    final ink = DashType.body.copyWith(color: c.textPrimary);
    final muted = DashType.body.copyWith(color: c.textSecondary);
    Widget row(IngredientUsageRef u) {
      final to = links ? usagePath(u, a) : null;
      Text words(TextStyle style) => Text.rich(
        TextSpan(
          text: u.name,
          style: style,
          children: [
            if (u.detail != null && u.detail!.isNotEmpty)
              TextSpan(text: ' · ${u.detail}', style: muted),
          ],
        ),
      );
      if (to == null) return words(ink);
      return DashPressable(
        key: ValueKey('usage-${u.kind}-${u.id}'),
        onTap: () {
          final uri = Uri.parse(to);
          ref.openRecord(context, uri.path, uri.queryParameters);
        },
        to: to,
        semanticLabel: u.name,
        builder: (context, _) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Space.xxl),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: words(ink.copyWith(decoration: TextDecoration.underline)),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        for (final (kind, rows) in groupUsages(usages))
          Column(
            key: ValueKey('usage-kind-$kind'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.xs,
            children: [
              Text(
                '${usageKindLabel(t, kind)} · '
                '${dashFigure(f.fmtNumber(rows.length))}',
                style: DashType.smallMedium.copyWith(color: c.textSecondary),
              ),
              for (final u in rows)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: Space.md),
                  child: row(u),
                ),
            ],
          ),
      ],
    );
  }
}
