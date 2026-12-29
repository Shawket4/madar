/// Step 6, "Review": one sentence per step with Edit, the till and
/// storefront sheets, the sample receipt lines and stock from the preview,
/// and every warning.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_text.dart' show sizeLabelText;
import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';
import 'preview_pane.dart';

class StepReview extends ConsumerWidget {
  const StepReview({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final preview = ref.watch(choicePreviewProvider(editorKey)).data;
    final org = choiceOrgId(ref);
    final cur = t('choices.prices.currency');
    final category = ref
        .ingredientCategories(org)
        .where((x) => x.id == d.stock.categoryId)
        .firstOrNull;
    final inventory = ref.hasInventory;

    String count(num n) => amountText(n.toDouble());
    String pickSentence(DraftPick p) => switch (p.preset) {
      PickPreset.exactlyOne => t('choices.review.pickExactlyOne'),
      PickPreset.oneAtMost => t('choices.review.pickOneAtMost'),
      PickPreset.any => t('choices.review.pickAny'),
      PickPreset.between =>
        p.max == null
            ? t('choices.review.pickAtLeast', args: {'min': count(p.min)})
            : t(
                'choices.review.pickBetween',
                args: {'min': count(p.min), 'max': count(p.max!)},
              ),
    };

    final a = d.amount;
    final unit = a?.unit ?? '';
    final lines = <(DraftStep, String)>[
      (
        DraftStep.kind,
        '${d.name.trim().isEmpty ? '—' : d.name} — '
            '${d.isAmount ? t('choices.review.kindAmount') : t('choices.review.kindList')}',
      ),
      if (d.isAmount && a != null)
        (
          DraftStep.amount,
          t(
            'choices.review.amountRange',
            args: {
              'min': amountText(a.min),
              'max': amountText(a.max),
              'unit': unit,
              'start': amountText(a.start),
            },
          ),
        )
      else
        (
          DraftStep.options,
          [
            pickSentence(d.pick ?? const DraftPick(min: 1, max: 1)),
            [
              for (final o in d.options)
                if (o.name.trim().isNotEmpty)
                  o.price > 0 ? '${o.name} +${egpText(o.price)} $cur' : o.name,
            ].join(' · '),
          ].where((x) => x.isNotEmpty).join('. '),
        ),
      (
        DraftStep.prices,
        '${t('choices.review.pricesCount', count: d.prices.length)}'
            '${d.isAmount && a != null ? ' ${egpText(a.pricePerUnit)} $cur / $unit' : ''}',
      ),
      if (inventory)
        (
          DraftStep.stock,
          switch (d.stock.effect) {
            DraftEffect.none => t('choices.review.stockNone'),
            DraftEffect.recipe => t('choices.review.stockRecipe'),
            DraftEffect.replace => t(
              'choices.review.stockReplace',
              args: {'category': category?.name ?? ''},
            ),
          },
        ),
      (
        DraftStep.usedOn,
        t('choices.review.usedOnCount', count: d.usedOn.length),
      ),
    ];

    final warnings = [
      for (final p in s.problems)
        if (!p.blocking) p,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.review.title')),
        for (final (step, text) in lines)
          Row(
            key: ValueKey('choice-review-${step.name}'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Expanded(
                child: Text(
                  text,
                  style: DashType.body.copyWith(color: c.textPrimary),
                ),
              ),
              DashButton(
                key: ValueKey('choice-review-edit-${step.name}'),
                label: t('choices.actions.editStep'),
                semanticLabel:
                    '${t('choices.actions.editStep')} ${t(step.wordKey)}',
                variant: DashButtonVariant.link,
                size: DashButtonSize.compact,
                onPressed: () => ctl.goTo(step),
              ),
            ],
          ),
        for (final p in warnings) Note(problemWords(t, p, d), warning: true),
        if (preview != null) ...[
          PreviewSheetView(
            sheetKey: const ValueKey('choice-review-till'),
            heading: t('choices.review.till'),
            sheet: preview.till,
          ),
          PreviewSheetView(
            sheetKey: const ValueKey('choice-review-storefront'),
            heading: t('choices.review.storefront'),
            sheet: preview.storefront,
          ),
          if (preview.receiptLines.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                FieldLabel(t('choices.review.receiptLine')),
                for (final l in preview.receiptLines)
                  Text(l, style: DashType.body.copyWith(color: c.textPrimary)),
              ],
            ),
          if (preview.stockSample.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs,
              children: [
                FieldLabel(t('choices.review.stockLine')),
                for (final l in preview.stockSample)
                  Text(
                    '${l.itemName}${l.sizeLabel == null ? '' : ' (${sizeLabelText(l.sizeLabel!, t('recipes.oneSize'))})'}: '
                    '${amountText(l.quantity)} ${f.fmtUnit(l.unit)} ${l.ingredientName}',
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
              ],
            ),
        ],
      ],
    );
  }
}
