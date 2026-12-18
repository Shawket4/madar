/// Step 2b, "The amount" (a dial): the unit word (and its Arabic), the range
/// as one sentence with four boxes, what is sold when the teller does not
/// touch the dial (with the old-till warning), named levels (at most 12) and
/// a small preview of the dial. No "decimals" field: the numbers decide.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';

class StepAmount extends ConsumerWidget {
  const StepAmount({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    final a = d?.amount;
    if (d == null || a == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);

    void set(DraftAmount Function(DraftAmount a) f) =>
        ctl.edit((x) => x.copyWith(amount: f(x.amount ?? const DraftAmount())));

    void setLevel(int i, DraftLevel Function(DraftLevel l) f) => set(
      (x) => x.copyWith(
        stops: [for (final (j, l) in x.stops.indexed) j == i ? f(l) : l],
      ),
    );

    final unit = a.unit ?? '';
    final word = Text(
      unit,
      style: DashType.body.copyWith(color: c.textPrimary),
    );
    final body = DashType.body.copyWith(color: c.textPrimary);
    Widget box(String key, double? v, String label, ValueChanged<double?> f) =>
        SizedBox(
          width: 110,
          child: AmountBox(
            key: ValueKey(key),
            value: v,
            semanticLabel: label,
            onChanged: f,
          ),
        );

    // The dial a teller sees around the start.
    final around = [
      for (final k in [-1, 0, 1])
        if (a.start + k * a.step >= a.min && a.start + k * a.step <= a.max)
          amountText(a.start + k * a.step),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.amount.title')),
        NamePair(
          label: t('choices.amount.unit'),
          labelAr: t('choices.amount.unitAr'),
          en: unit,
          ar: a.unitAr ?? '',
          maxLength: 12,
          enKey: const ValueKey('choice-unit'),
          arKey: const ValueKey('choice-unit-ar'),
          onEn: (v) =>
              set((x) => x.copyWith(unit: v.trim().isEmpty ? null : v)),
          onAr: (v) =>
              set((x) => x.copyWith(unitAr: v.trim().isEmpty ? null : v)),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.sm,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                Text(t('choices.amount.from'), style: body),
                box(
                  'choice-amount-min',
                  a.min,
                  t('choices.amount.from'),
                  (v) => set((x) => x.copyWith(min: v ?? 0)),
                ),
                Text(t('choices.amount.to'), style: body),
                box(
                  'choice-amount-max',
                  a.max,
                  t('choices.amount.to'),
                  (v) => set((x) => x.copyWith(max: v ?? 0)),
                ),
                Text(t('choices.amount.step'), style: body),
                box(
                  'choice-amount-step',
                  a.step,
                  t('choices.amount.step'),
                  (v) => set((x) => x.copyWith(step: v ?? 1)),
                ),
                Text(t('choices.amount.start'), style: body),
                box(
                  'choice-amount-start',
                  a.start,
                  t('choices.amount.start'),
                  (v) => set((x) => x.copyWith(start: v ?? 0)),
                ),
                if (unit.isNotEmpty) word,
              ],
            ),
            Text(
              t('choices.amount.decimalsNote'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
          ],
        ),
        StepProblems(
          editorKey: editorKey,
          step: DraftStep.amount,
          excludePrefixes: const ['amount.stops'],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              t('choices.amount.untouchedTitle'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            DashRadioGroup<DraftUntouched>(
              key: const ValueKey('choice-untouched'),
              value: a.ifUntouched,
              onChanged: (v) => set((x) => x.copyWith(ifUntouched: v)),
              options: [
                DashOption(
                  value: DraftUntouched.sellStart,
                  label: t('choices.amount.sellStart'),
                ),
                DashOption(
                  value: DraftUntouched.sellNone,
                  label: t('choices.amount.sellNone'),
                ),
              ],
            ),
            if (a.ifUntouched == DraftUntouched.sellNone && a.start > 0)
              Note(
                t(
                  'choices.amount.oldTillWarning',
                  args: {'amount': '${amountText(a.start)} $unit'.trim()},
                ),
                warning: true,
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              t('choices.amount.levels'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            for (final (i, l) in a.stops.indexed)
              Column(
                key: ValueKey('choice-level-$i'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.sm,
                    children: [
                      Expanded(
                        child: NamePair(
                          label: t('choices.amount.levelLabel'),
                          labelAr: t('choices.amount.levelLabelAr'),
                          en: l.label,
                          ar: l.labelAr ?? '',
                          maxLength: 40,
                          enKey: ValueKey('choice-level-label-$i'),
                          onEn: (v) => setLevel(i, (x) => x.copyWith(label: v)),
                          onAr: (v) => setLevel(
                            i,
                            (x) => x.copyWith(
                              labelAr: v.trim().isEmpty ? null : v,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: Space.lg),
                        child: Text(t('choices.amount.levelAt'), style: body),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: Space.md),
                        child: box(
                          'choice-level-amount-$i',
                          l.amount,
                          t('choices.amount.levelAt'),
                          (v) => setLevel(i, (x) => x.copyWith(amount: v ?? 0)),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: Space.lg),
                        child: DashIconButton(
                          key: ValueKey('choice-level-delete-$i'),
                          icon: 'trash-2',
                          semanticLabel: t('choices.options.delete'),
                          onPressed: () => set(
                            (x) => x.copyWith(
                              stops: [
                                for (final (j, y) in x.stops.indexed)
                                  if (j != i) y,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  StepProblems(
                    editorKey: editorKey,
                    step: DraftStep.amount,
                    fieldPrefix: 'amount.stops[$i]',
                  ),
                ],
              ),
            StepProblems(
              editorKey: editorKey,
              step: DraftStep.amount,
              fieldPrefix: 'amount.stops',
              excludePrefixes: [
                for (var i = 0; i < a.stops.length; i++) 'amount.stops[$i]',
              ],
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: const ValueKey('choice-level-add'),
                label: t('choices.amount.levelAdd'),
                icon: 'plus',
                variant: DashButtonVariant.outline,
                onPressed: a.stops.length >= maxLevels
                    ? null
                    : () => set(
                        (x) => x.copyWith(
                          stops: [
                            ...x.stops,
                            DraftLevel(label: '', amount: x.start),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            FieldLabel(t('choices.amount.previewDial')),
            Text(
              '◀  ${around.join('   ')}  ▶',
              key: const ValueKey('choice-dial-preview'),
              textDirection: TextDirection.ltr,
              style: DashType.bodyStrong.copyWith(color: c.textPrimary),
            ),
            if (a.stops.isNotEmpty)
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final l in a.stops)
                    DashBadge(
                      l.label.isEmpty ? amountText(l.amount) : l.label,
                      outline: true,
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
