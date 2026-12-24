/// "Only on this item" (the web's `section-options.tsx`): the add-ons kept on
/// this one item from before choices, each with an optional ingredient. The ones
/// it has stay as they are and can be changed or removed; a new one is made as a
/// choice private to the item. Drafts of the page's one Save. Without
/// `menu.items.edit` they show and nothing edits.
library;

import 'package:dashboard_api/dashboard_api.dart' show OrgIngredient;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../recipes/recipe_model.dart' show recipeLineCost;
import '../shared/ingredient_options.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_text.dart';
import 'studio_model.dart';
import 'studio_widgets.dart';

/// The price box (`w-32`), and the width where Name (`min-w-40`), Price,
/// Active and the trash share one line.
const double _priceWidth = Space.xxl * 4;
const double _oneLine =
    Space.xxl * 5 +
    _priceWidth +
    Space.xxl * 3 +
    DashMetrics.target +
    Space.md * 3;

class StudioOptionsSection extends ConsumerWidget {
  const StudioOptionsSection({
    required this.rows,
    required this.catalog,
    required this.onChanged,
    this.readOnly = false,
    super.key,
  });

  final List<OptionRow> rows;
  final List<OrgIngredient> catalog;
  final ValueChanged<List<OptionRow>> onChanged;
  final bool readOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final byId = ingredientsById(catalog);
    final options = ingredientOptions(catalog, t);
    // The web hard-codes "(EGP)"; the currency's own word reads right in
    // Arabic too.
    final priceLabel = '${t('common.price')} (${fmt.currencyLabel()})';

    void set(int i, OptionRow r) =>
        onChanged([for (final (j, x) in rows.indexed) j == i ? r : x]);

    Widget labelled(String label, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Text(
          label,
          style: DashType.smallMedium.copyWith(color: c.textSecondary),
        ),
        child,
      ],
    );

    Widget row(int i, OptionRow r) {
      final ing = r.ingredientId.isEmpty ? null : byId[r.ingredientId];
      final cost = recipeLineCost(ing, r.quantity, r.unit);
      final lineCost = cost == null ? null : fmt.fmtMoney(cost);
      return Container(
        key: ValueKey('studio-option-$i'),
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.control),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final name = labelled(
                  t('common.name'),
                  DashTextInput(
                    value: r.name,
                    enabled: !readOnly,
                    placeholder: t('menu.studio.options.namePh'),
                    semanticLabel: t('common.name'),
                    onChanged: (v) => set(i, r.copyWith(name: v)),
                  ),
                );
                final price = SizedBox(
                  width: _priceWidth,
                  child: labelled(
                    priceLabel,
                    DashFormField<String>(
                      errorText: dashNumberProblem(context, r.price),
                      builder: (context, invalid) => DashTextInput(
                        value: r.price,
                        invalid: invalid,
                        inputFormatters: dashAmountInput,
                        enabled: !readOnly,
                        mono: true,
                        textAlign: TextAlign.end,
                        semanticLabel: priceLabel,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (v) => set(i, r.copyWith(price: v)),
                      ),
                    ),
                  ),
                );
                final active = SizedBox(
                  height: DashMetrics.control,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.xs,
                    children: [
                      DashSwitch(
                        value: r.isActive,
                        enabled: !readOnly,
                        semanticLabel: t('menu.onSale'),
                        onChanged: (v) => set(i, r.copyWith(isActive: v)),
                      ),
                      Text(
                        t('menu.onSale'),
                        style: DashType.body.copyWith(color: c.textPrimary),
                      ),
                    ],
                  ),
                );
                final remove = readOnly
                    ? null
                    : DashIconButton(
                        icon: 'trash-2',
                        color: c.danger,
                        semanticLabel: t('common.remove'),
                        onPressed: () => onChanged([
                          for (final (j, x) in rows.indexed)
                            if (j != i) x,
                        ]),
                      );
                // The web's `flex-wrap`: Name grows (min-w-40 flex-1), the
                // trash sits at the row's end (ms-auto) on whichever line.
                if (box.maxWidth >= _oneLine) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: Space.md,
                    children: [
                      Expanded(child: name),
                      price,
                      active,
                      ?remove,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.sm,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: Space.md,
                      children: [
                        Expanded(child: name),
                        price,
                      ],
                    ),
                    Row(children: [active, const Spacer(), ?remove]),
                  ],
                );
              },
            ),
            Container(
              padding: const EdgeInsets.only(top: Space.md),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              child: Wrap(
                spacing: Space.md,
                runSpacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t('menu.studio.options.deducts'),
                    style: DashType.smallMedium.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                  SizedBox(
                    width: Space.xxl * 7,
                    child: DashSelect<String>(
                      options: options,
                      value: r.ingredientId.isEmpty ? null : r.ingredientId,
                      enabled: !readOnly,
                      searchable: true,
                      placeholder: t('menu.studio.options.noDeduction'),
                      semanticLabel: t('menu.studio.options.deducts'),
                      searchPlaceholder: t('common.search'),
                      emptyText: t('common.noResults'),
                      onChanged: (v) => set(
                        i,
                        r.copyWith(
                          ingredientId: v,
                          unit: byId[v]?.unit ?? r.unit,
                        ),
                      ),
                    ),
                  ),
                  if (r.ingredientId.isNotEmpty) ...[
                    SizedBox(
                      width: Space.xxl * 4 + Space.lg,
                      child: DashFormField<String>(
                        errorText: dashNumberProblem(context, r.quantity),
                        builder: (context, invalid) => DashTextInput(
                          value: r.quantity,
                          invalid: invalid,
                          inputFormatters: dashAmountInput,
                          enabled: !readOnly,
                          mono: true,
                          placeholder: '0.000',
                          textAlign: TextAlign.end,
                          semanticLabel: t('common.quantity'),
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          trailing: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              end: Space.sm,
                            ),
                            child: Text(
                              unitWord(t, r.unit),
                              style: DashType.small.copyWith(
                                color: c.textMuted,
                              ),
                            ),
                          ),
                          onChanged: (v) => set(i, r.copyWith(quantity: v)),
                        ),
                      ),
                    ),
                    if (lineCost != null)
                      StudioHint(
                        t('menu.studio.options.cost', args: {'cost': lineCost}),
                      ),
                    if (!readOnly)
                      DashButton(
                        label: t('common.clear'),
                        variant: DashButtonVariant.link,
                        size: DashButtonSize.compact,
                        onPressed: () =>
                            set(i, r.copyWith(ingredientId: '', quantity: '')),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: DashMetrics.hair,
          children: [
            Text(
              t('menu.studio.options.title'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            StudioHint(t('menu.studio.options.hint')),
          ],
        ),
        for (final (i, r) in rows.indexed) row(i, r),
      ],
    );
  }
}
