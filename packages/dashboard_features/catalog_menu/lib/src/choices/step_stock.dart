/// Step 4, "Stock": what leaves stock when the choice is picked. A list:
/// nothing, each choice's own ingredients (a recipe, optionally per size) or
/// it replaces the drink's ingredient of a category (then each choice pours
/// one ingredient of it). "Advanced" holds "takes out" (the drink's own lines
/// of an ingredient are not deducted). An amount: nothing, or each unit uses
/// some ingredients; it never replaces. Without inventory on the plan the
/// step is one line (and is skipped by the stepper).
library;

import 'package:dashboard_api/dashboard_api.dart' show MenuItemFull;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/ingredient_options.dart';
import '../shared/menu_text.dart';
import '../studio/studio_providers.dart' show studioMenuItemProvider;
import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';

/// The size labels of the drinks the choice is used on: what the document
/// knows, plus each drink's own sizes once read.
List<String> usedOnSizeLabels(WidgetRef ref, ChoiceDraft d) {
  final out = <String>{};
  for (final u in d.usedOn) {
    out.addAll(u.sizeLabels);
    if (u.sizeLabels.isEmpty) {
      final MenuItemFull? item = ref.watch(studioMenuItemProvider(u.itemId)).value;
      for (final z in item?.sizes ?? const []) {
        if (z.label.isNotEmpty && z.label != oneSize) out.add(z.label);
      }
    }
  }
  return out.toList();
}

class StepStock extends ConsumerWidget {
  const StepStock({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  static const String advancedToggle = 'stock-advanced';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    if (!ref.hasInventory) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          StepHeading(t('choices.stock.title')),
          Note(t('choices.stock.paidPlan')),
        ],
      );
    }
    final org = choiceOrgId(ref);
    final catalog = ref.ingredients(org);
    final categories = [
      for (final k in ref.ingredientCategories(org))
        if (!k.isPackaging) k,
    ];
    final effect = d.stock.effect;
    final sizes = usedOnSizeLabels(ref, d);
    final advanced = ref.watch(choiceToggleProvider(advancedToggle));

    void setEffect(DraftEffect e) => ctl.edit((x) {
      var next = x.copyWith(
        stock: DraftStock(
          effect: e,
          categoryId: e == DraftEffect.replace ? x.stock.categoryId : null,
        ),
      );
      next = next.copyWith(
        options: [
          for (final o in next.options)
            o.copyWith(
              poursIngredientId: e == DraftEffect.replace
                  ? o.poursIngredientId
                  : null,
              recipe: e == DraftEffect.recipe ? o.recipe : const [],
            ),
        ],
      );
      // A drink has one of an ingredient: only a single pick fits.
      if (e == DraftEffect.replace) {
        final p = next.pick ?? const DraftPick(min: 1, max: 1);
        if (p.max != 1) {
          next = next.copyWith(pick: const DraftPick(min: 1, max: 1));
        }
      }
      return next;
    });

    void setCategory(String id) => ctl.edit(
      (x) => x.copyWith(
        stock: DraftStock(effect: DraftEffect.replace, categoryId: id),
        options: [for (final o in x.options) o.copyWith(poursIngredientId: null)],
      ),
    );

    void setOption(int i, DraftOption Function(DraftOption o) f) => ctl.edit(
      (x) => x.copyWith(
        options: [for (final (j, o) in x.options.indexed) j == i ? f(o) : o],
      ),
    );

    Widget lineEditor({
      required List<DraftLine> lines,
      required ValueChanged<List<DraftLine>> onChanged,
      required String keyPrefix,
      required bool perSize,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        for (final (i, l) in lines.indexed)
          Wrap(
            key: ValueKey('$keyPrefix-line-$i'),
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 220,
                child: DashSelect<String>(
                  semanticLabel: t('choices.stock.ingredient'),
                  placeholder: t('choices.stock.ingredient'),
                  searchable: true,
                  searchPlaceholder: t('choices.stock.ingredient'),
                  value: l.ingredientId.isEmpty ? null : l.ingredientId,
                  options: ingredientOptions(catalog, t),
                  onChanged: (v) => onChanged([
                    for (final (j, y) in lines.indexed)
                      j == i ? y.copyWith(ingredientId: v) : y,
                  ]),
                ),
              ),
              SizedBox(
                width: 110,
                child: AmountBox(
                  key: ValueKey('$keyPrefix-qty-$i'),
                  value: l.quantity,
                  semanticLabel: t('choices.stock.quantity'),
                  onChanged: (v) => onChanged([
                    for (final (j, y) in lines.indexed)
                      j == i ? y.copyWith(quantity: v ?? 0) : y,
                  ]),
                ),
              ),
              Text(
                catalog
                        .where((k) => k.id == l.ingredientId)
                        .map((k) => unitWord(t, k.unit))
                        .firstOrNull ??
                    '',
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              if (perSize)
                SizedBox(
                  width: 160,
                  child: DashSelect<String>(
                    semanticLabel: t('choices.stock.size'),
                    value: l.sizeLabel ?? '',
                    options: [
                      DashOption(value: '', label: t('choices.stock.allSizes')),
                      for (final z in sizes) DashOption(value: z, label: z),
                    ],
                    onChanged: (v) => onChanged([
                      for (final (j, y) in lines.indexed)
                        j == i
                            ? y.copyWith(sizeLabel: v.isEmpty ? null : v)
                            : y,
                    ]),
                  ),
                ),
              DashIconButton(
                icon: 'trash-2',
                semanticLabel: t('choices.options.delete'),
                onPressed: () => onChanged([
                  for (final (j, y) in lines.indexed)
                    if (j != i) y,
                ]),
              ),
            ],
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: ValueKey('$keyPrefix-add'),
            label: t('choices.stock.addLine'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: () => onChanged([
              ...lines,
              const DraftLine(ingredientId: '', quantity: 1),
            ]),
          ),
        ),
      ],
    );

    final named = [for (final (i, o) in d.options.indexed) (i, o)];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.stock.title')),
        if (d.isAmount) ...[
          DashRadioGroup<DraftEffect>(
            key: const ValueKey('choice-stock-effect'),
            value: effect == DraftEffect.none
                ? DraftEffect.none
                : DraftEffect.recipe,
            onChanged: (e) => ctl.edit(
              (x) => x.copyWith(
                stock: DraftStock(effect: e),
                amount: e == DraftEffect.none
                    ? x.amount?.copyWith(unitRecipe: const [])
                    : x.amount,
              ),
            ),
            options: [
              DashOption(
                value: DraftEffect.none,
                label: t('choices.stock.amountNone'),
              ),
              DashOption(
                value: DraftEffect.recipe,
                label: t(
                  'choices.stock.amountUses',
                  args: {'unit': d.amount?.unit ?? ''},
                ),
              ),
            ],
          ),
          if (effect != DraftEffect.none)
            lineEditor(
              lines: d.amount?.unitRecipe ?? const [],
              keyPrefix: 'choice-unit-recipe',
              perSize: false,
              onChanged: (v) => ctl.edit(
                (x) => x.copyWith(amount: x.amount?.copyWith(unitRecipe: v)),
              ),
            ),
        ] else ...[
          DashRadioGroup<DraftEffect>(
            key: const ValueKey('choice-stock-effect'),
            value: effect,
            onChanged: setEffect,
            options: [
              DashOption(
                value: DraftEffect.none,
                label: t('choices.stock.none'),
              ),
              DashOption(
                value: DraftEffect.recipe,
                label: t('choices.stock.recipe'),
              ),
              DashOption(
                value: DraftEffect.replace,
                label: t('choices.stock.replace'),
              ),
            ],
          ),
          if (effect == DraftEffect.replace) ...[
            DashSelect<String>(
              key: const ValueKey('choice-stock-category'),
              semanticLabel: t('choices.stock.category'),
              placeholder: t('choices.stock.category'),
              value: d.stock.categoryId,
              options: [
                for (final k in categories)
                  DashOption(value: k.id, label: k.name),
              ],
              onChanged: setCategory,
            ),
            for (final (i, o) in named)
              Row(
                key: ValueKey('choice-pour-$i'),
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: Text(
                      o.name.isEmpty ? '#${i + 1}' : o.name,
                      style: DashType.body.copyWith(color: c.textPrimary),
                    ),
                  ),
                  Text(
                    t('choices.stock.pours'),
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
                  SizedBox(
                    width: 240,
                    child: DashSelect<String>(
                      semanticLabel: t('choices.stock.pours'),
                      placeholder: t('choices.stock.ingredient'),
                      searchable: true,
                      searchPlaceholder: t('choices.stock.ingredient'),
                      value: o.poursIngredientId,
                      options: ingredientOptions(
                        [
                          for (final k in catalog)
                            if (k.categoryId == d.stock.categoryId) k,
                        ],
                        t,
                      ),
                      onChanged: (v) => setOption(
                        i,
                        (x) => x.copyWith(poursIngredientId: v),
                      ),
                    ),
                  ),
                ],
              ),
          ],
          if (effect == DraftEffect.recipe)
            for (final (i, o) in named)
              Column(
                key: ValueKey('choice-recipe-$i'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Row(
                    spacing: Space.sm,
                    children: [
                      Expanded(
                        child: Text(
                          o.name.isEmpty ? '#${i + 1}' : o.name,
                          style: DashType.bodyMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      if (sizes.isNotEmpty)
                        _PerSizeToggle(
                          optionId: o.id,
                          label: t('choices.stock.perSize'),
                          hasSized: o.recipe.any((l) => l.sizeLabel != null),
                          onOff: () => setOption(
                            i,
                            (x) => x.copyWith(
                              recipe: [
                                for (final l in x.recipe)
                                  l.copyWith(sizeLabel: null),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  lineEditor(
                    lines: o.recipe,
                    keyPrefix: 'choice-recipe-$i',
                    perSize:
                        sizes.isNotEmpty &&
                        (o.recipe.any((l) => l.sizeLabel != null) ||
                            ref.watch(
                              choiceToggleProvider('persize-${o.id}'),
                            )),
                    onChanged: (v) =>
                        setOption(i, (x) => x.copyWith(recipe: v)),
                  ),
                ],
              ),
          if (!d.isAmount) ...[
            CollapseHeader(
              toggleKey: advancedToggle,
              label: t('choices.stock.advanced'),
            ),
            if (advanced) ...[
              Text(
                t('choices.stock.takesOut'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(
                t('choices.stock.takesOutHint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
              for (final (i, o) in named)
                Row(
                  key: ValueKey('choice-takes-out-$i'),
                  spacing: Space.sm,
                  children: [
                    Expanded(child: Text(o.name.isEmpty ? '#${i + 1}' : o.name)),
                    SizedBox(
                      width: 240,
                      child: DashSelect<String>(
                        semanticLabel: t('choices.stock.takesOut'),
                        placeholder: t('choices.stock.ingredient'),
                        searchable: true,
                        searchPlaceholder: t('choices.stock.ingredient'),
                        value: o.takesOutIngredientId ?? '',
                        options: [
                          DashOption(
                            value: '',
                            label: t('choices.options.staffDefaultNone'),
                          ),
                          ...ingredientOptions(catalog, t),
                        ],
                        onChanged: (v) => setOption(
                          i,
                          (x) => x.copyWith(
                            takesOutIngredientId: v.isEmpty ? null : v,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ],
        ],
        StepProblems(editorKey: editorKey, step: DraftStep.stock),
      ],
    );
  }
}

/// "Different amounts per size" for one option's recipe. On = the size
/// column shows; turning it off clears the sizes.
class _PerSizeToggle extends ConsumerWidget {
  const _PerSizeToggle({
    required this.optionId,
    required this.label,
    required this.hasSized,
    required this.onOff,
  });

  final String optionId;
  final String label;
  final bool hasSized;
  final VoidCallback onOff;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = 'persize-$optionId';
    final on = ref.watch(choiceToggleProvider(key)) || hasSized;
    return Row(
      spacing: Space.xs,
      children: [
        DashCheckbox(
          value: on,
          semanticLabel: label,
          onChanged: (v) {
            ref.read(choiceToggleProvider(key).notifier).set(v);
            if (!v) onOff();
          },
        ),
        Text(label),
      ],
    );
  }
}
