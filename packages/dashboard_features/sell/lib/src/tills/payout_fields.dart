/// The pay-out fields the cash movement and the fix share (the web's
/// `payout-fields.tsx`): what it was for (asked, never pre-selected) and,
/// for a stock purchase, the inventory item it bought.
library;

import 'package:dashboard_api/dashboard_api.dart' show OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../orders/orders_providers.dart' show orderCatalogProvider;

class PayoutTypeField extends ConsumerWidget {
  const PayoutTypeField({
    required this.value,
    required this.onChanged,
    super.key,
  });

  /// One of [payoutTypes], or none picked yet.
  final String? value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashFormField<String>(
      label: t('tills.payoutFor'),
      requiredMark: true,
      description: value == null ? t('tills.payoutTypeRequired') : null,
      value: value,
      builder: (context, invalid) => Semantics(
        container: true,
        label: t('tills.payoutFor'),
        child: Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          children: [
            for (final type in payoutTypes)
              DashChoiceChip(
                key: ValueKey('payout-type:$type'),
                label: payoutTypeLabel(t, type),
                selected: value == type,
                onTap: () => onChanged(type),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether a pay-out of [type] is asked which item it bought: a stock
/// purchase, by someone who can read the inventory, on a plan that has it.
/// Everyone else records the type alone (`useAsksPayoutItem`).
bool watchAsksPayoutItem(WidgetRef ref, String? type) {
  final orgId = ref.watch(currentScopeProvider.select((s) => s.orgId));
  final canRead = ref.watch(
    authzProvider.select((a) => a.can(Cap.inventoryRead)),
  );
  final has = planHasFeature(ref.watch(planFeaturesProvider), 'inventory');
  return type == payoutStockPurchase && has && canRead && orgId != null;
}

/// "What was bought": the org's active, unarchived items, "Not named" first.
/// Show it only under [watchAsksPayoutItem].
class PayoutItemField extends ConsumerWidget {
  const PayoutItemField({
    required this.value,
    required this.onChanged,
    this.current,
    super.key,
  });

  final String? value;
  final ValueChanged<String?> onChanged;

  /// The item it names already: listed even when it is no longer offered.
  final ({String id, String name})? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final orgId = ref.watch(currentScopeProvider.select((s) => s.orgId));
    if (orgId == null) return const SizedBox.shrink();
    final items = [
      for (final i
          in ref.watch(orderCatalogProvider(orgId)).value ??
              const <OrgIngredient>[])
        if (i.isActive && i.archivedAt == null) i,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final kept = current;
    return DashSelectField<String>(
      label: t('tills.payoutItem'),
      description: t('tills.payoutItemHint'),
      searchable: true,
      searchPlaceholder: t('common.search'),
      emptyText: t('common.noResults'),
      value: value ?? '',
      options: [
        DashOption(value: '', label: t('tills.payoutItemNone')),
        if (kept != null && !items.any((i) => i.id == kept.id))
          DashOption(value: kept.id, label: kept.name),
        for (final i in items) DashOption(value: i.id, label: i.name),
      ],
      onChanged: (v) => onChanged(v.isEmpty ? null : v),
    );
  }
}
