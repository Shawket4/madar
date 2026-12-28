/// Studio section 6, Make it a meal (the web's `section-meal.tsx`): point
/// this item at a combo and the slot it fills; the till then offers "Make
/// it a meal +X". A draft of the page's one Save (`PUT
/// /menu-items/{id}/meal`). Only slots whose choices admit this item are offered.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ComboSlot, ComboSummary, MenuItemFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/menu_text.dart';
import 'meal_model.dart';
import 'studio_model.dart' show MealDraft;
import 'studio_providers.dart';
import 'studio_widgets.dart';

const String _none = '__none__';

class StudioMealSection extends ConsumerWidget {
  const StudioMealSection({
    required this.itemId,
    required this.categoryId,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String itemId;
  final String? categoryId;
  final MealDraft value;
  final ValueChanged<MealDraft> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final comboId = value.comboId;
    var slotId = value.slotId;
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final lang = ref.watch(localeProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuCombosEdit)),
    );
    final itemQ = ref.watch(studioMenuItemProvider(itemId));
    final combosQ = ref.watch(studioCombosProvider);
    final orgId = ref.watch(orgIdProvider);
    final full = orgId == null
        ? const <MenuItemFull>[]
        : ref.watch(studioMenuOptionsProvider(orgId)).value ??
              const <MenuItemFull>[];
    // The branches the web's menu options also read: the shell's list.
    ref.watch(branchesProvider);
    final items = mealItemsOf(full);
    final item = items[itemId];
    final comboQ = comboId.isEmpty
        ? null
        : ref.watch(studioComboProvider(comboId));
    final combo = comboQ?.value;
    final slots = combo == null
        ? const <ComboSlot>[]
        : slotsAdmitting(combo, itemId, categoryId);
    // A combo with exactly one slot for this item needs no second choice.
    if (comboId.isNotEmpty && slots.length == 1 && slotId != slots.first.id) {
      slotId = slots.first.id;
      final only = (comboId: comboId, slotId: slotId);
      WidgetsBinding.instance.addPostFrameCallback((_) => onChanged(only));
    }
    final delta = combo != null && slotId.isNotEmpty && item != null
        ? mealDelta(combo, slotId, item, (id) => items[id])
        : null;
    final combos = combosQ.value?.data ?? const <ComboSummary>[];

    Widget note(
      String text, {
      String? icon,
      required String link,
      required String to,
    }) => StudioDashedBox(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.md,
        runSpacing: Space.sm,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              if (icon != null)
                DashIcon(icon, size: IconSize.sm, color: c.textSecondary),
              Flexible(
                child: Text(
                  text,
                  style: DashType.body.copyWith(color: c.textSecondary),
                ),
              ),
            ],
          ),
          DashButton(
            label: link,
            variant: DashButtonVariant.ghost,
            size: DashButtonSize.compact,
            trailingIcon: DashIcon.arrowForward(context),
            to: to,
            onPressed: () => context.go(to),
          ),
        ],
      ),
    );

    // A combo is not made a meal; its slots live in the combo editor.
    if (itemQ.value?.kind == 'combo') {
      return note(
        t('combos.meal.isCombo'),
        link: t('combos.meal.openEditor'),
        to: '/offers/combos/$itemId',
      );
    }
    if (combosQ.hasValue && combos.isEmpty) {
      return note(
        t('combos.meal.noCombos'),
        icon: 'utensils-crossed',
        link: t('offers.tabs.combos'),
        to: '/offers?tab=combos',
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= StudioMetrics.sm;
    // DashSelectField has no option intent: its label and select, unrolled.
    final comboField = DashFormField<String>(
      label: t('combos.meal.combo'),
      builder: (context, invalid) => DashSelect<String>(
        options: [
          DashOption(value: _none, label: t('combos.meal.none')),
          for (final cb in combos)
            DashOption(
              value: cb.id,
              label: translatedName(cb.name, cb.nameTranslations, lang),
            ),
        ],
        value: comboId.isEmpty ? _none : comboId,
        semanticLabel: t('combos.meal.combo'),
        enabled: canEdit,
        // Picking a combo reads it (its slots).
        onOptionIntent: (v) {
          if (v != _none) ref.warm(studioComboProvider(v));
        },
        onChanged: (v) => onChanged((comboId: v == _none ? '' : v, slotId: '')),
      ),
    );
    final slotField = comboId.isEmpty
        ? null
        : DashFormField<String>(
            label: t('combos.meal.slot'),
            builder: (context, invalid) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xs,
              children: [
                DashSelect<String>(
                  options: [
                    for (final s in slots)
                      DashOption(
                        value: s.id,
                        label: translatedName(s.name, s.nameTranslations, lang),
                      ),
                  ],
                  value: slotId.isEmpty ? null : slotId,
                  semanticLabel: t('combos.meal.slot'),
                  placeholder: comboQ?.isLoading == true && combo == null
                      ? t('common.loading')
                      : t('combos.meal.pickSlot'),
                  enabled: canEdit && slots.isNotEmpty,
                  onChanged: (v) => onChanged((comboId: comboId, slotId: v)),
                ),
                if (combo != null && slots.isEmpty)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      t('errors.codes.MEAL_TARGET_INVALID'),
                      style: DashType.small.copyWith(color: c.errorText),
                    ),
                  ),
              ],
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.md,
            children: [
              Expanded(child: comboField),
              Expanded(child: slotField ?? const SizedBox.shrink()),
            ],
          )
        else ...[
          comboField,
          ?slotField,
        ],
        if (delta != null)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.md,
              vertical: Space.sm,
            ),
            decoration: BoxDecoration(
              color: c.muted.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(Radii.control),
            ),
            child: Text(
              t(
                'combos.meal.preview',
                args: {'delta': fmt.fmtMoney(delta, signed: true)},
              ),
              style: DashType.body.copyWith(color: c.textPrimary),
            ),
          ),
      ],
    );
  }
}
