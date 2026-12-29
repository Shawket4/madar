/// Step 2a, "The choices" (a list): one row per choice (name, Arabic name,
/// On / Off, delete, reorder), the pick rule as one radio group (including
/// "Between"), and, when the customer must answer, "Staff drinks include".
/// A choice that replaces an ingredient allows only "Exactly one" / "One at
/// most" and says why.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';

class StepOptions extends ConsumerWidget {
  const StepOptions({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final org = choiceOrgId(ref);
    final pick = d.pick ?? const DraftPick(min: 1, max: 1);
    final replaces = d.stock.effect == DraftEffect.replace;
    final category = ref
        .ingredientCategories(org)
        .where((x) => x.id == d.stock.categoryId)
        .firstOrNull;

    void setOption(int i, DraftOption Function(DraftOption o) f) => ctl.edit(
      (x) => x.copyWith(
        options: [for (final (j, o) in x.options.indexed) j == i ? f(o) : o],
      ),
    );

    void setPick(DraftPick p) => ctl.edit((x) => x.copyWith(pick: p));

    final preset = pick.shown;
    final activeNames = [
      for (final o in d.options)
        if (o.isActive && o.name.trim().isNotEmpty) o,
    ];
    final staff = d.options.where((o) => o.staffDefault).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.options.title')),
        ReorderableListView(
          key: const ValueKey('choice-options'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          proxyDecorator: (child, _, _) => Material(
            type: MaterialType.transparency,
            child: Opacity(opacity: 0.7, child: child),
          ),
          onReorderItem: (from, to) => ctl.edit((x) {
            final next = [...x.options];
            if (to < 0 || to >= next.length || to == from) return x;
            next.insert(to, next.removeAt(from));
            return x.copyWith(options: next);
          }),
          children: [
            for (final (i, o) in d.options.indexed)
              Padding(
                key: ValueKey('choice-option-${o.id}'),
                padding: const EdgeInsets.only(bottom: Space.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Space.xs,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.sm,
                      children: [
                        ReorderableDragStartListener(
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.only(top: Space.md),
                            child: Semantics(
                              label: t('choices.options.drag'),
                              child: DashIcon(
                                'grip-vertical',
                                color: c.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: NamePair(
                            label: t('choices.options.name'),
                            labelAr: t('choices.options.nameAr'),
                            en: o.name,
                            ar: o.nameAr ?? '',
                            maxLength: 80,
                            autofocus: o.id == ctl.newOption,
                            enKey: ValueKey('choice-option-name-$i'),
                            arKey: ValueKey('choice-option-name-ar-$i'),
                            onEn: (v) =>
                                setOption(i, (x) => x.copyWith(name: v)),
                            onAr: (v) => setOption(
                              i,
                              (x) => x.copyWith(
                                nameAr: v.trim().isEmpty ? null : v,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: Space.lg),
                          child: DashSwitch(
                            key: ValueKey('choice-option-on-$i'),
                            value: o.isActive,
                            semanticLabel: o.isActive
                                ? t('choices.options.on')
                                : t('choices.options.off'),
                            onChanged: (v) =>
                                setOption(i, (x) => x.copyWith(isActive: v)),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: Space.lg),
                          child: DashIconButton(
                            key: ValueKey('choice-option-delete-$i'),
                            icon: 'trash-2',
                            semanticLabel: t('choices.options.delete'),
                            onPressed: () =>
                                ctl.edit((x) => x.withoutOption(o.id)),
                          ),
                        ),
                      ],
                    ),
                    StepProblems(
                      editorKey: editorKey,
                      step: DraftStep.options,
                      fieldPrefix: 'options[$i]',
                    ),
                  ],
                ),
              ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: const ValueKey('choice-option-add'),
            label: t('choices.options.add'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            onPressed: () => ctl.edit(
              (x) => x.copyWith(options: [...x.options, DraftOption.blank()]),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              t('choices.options.pickTitle'),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            DashRadioGroup<PickPreset>(
              key: const ValueKey('choice-pick'),
              value: preset,
              onChanged: (p) => setPick(
                p == PickPreset.between && preset == PickPreset.between
                    ? pick
                    : DraftPick.of(p),
              ),
              options: [
                DashOption(
                  value: PickPreset.exactlyOne,
                  label: t('choices.options.exactlyOne'),
                  hint: t('choices.options.exactlyOneHint'),
                ),
                DashOption(
                  value: PickPreset.oneAtMost,
                  label: t('choices.options.oneAtMost'),
                  hint: t('choices.options.oneAtMostHint'),
                ),
                DashOption(
                  value: PickPreset.any,
                  label: t('choices.options.any'),
                  hint: t('choices.options.anyHint'),
                  enabled: !replaces,
                ),
                DashOption(
                  value: PickPreset.between,
                  label: t('choices.options.between'),
                  enabled: !replaces,
                ),
              ],
            ),
            if (preset == PickPreset.between)
              Row(
                spacing: Space.sm,
                children: [
                  SizedBox(
                    width: 120,
                    child: DashNumberInput(
                      key: const ValueKey('choice-pick-min'),
                      value: pick.min.toDouble(),
                      decimals: 0,
                      max: 1000,
                      grouped: false,
                      semanticLabel: t('choices.options.between'),
                      onChanged: (v) => setPick(
                        DraftPick(
                          min: dashWhole(v) ?? 0,
                          max: pick.max,
                          typed: true,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    t('choices.options.and'),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                  SizedBox(
                    width: 140,
                    child: DashNumberInput(
                      key: const ValueKey('choice-pick-max'),
                      value: pick.max?.toDouble(),
                      decimals: 0,
                      max: 1000,
                      grouped: false,
                      allowEmpty: true,
                      emptyLabel: t('choices.options.noMax'),
                      semanticLabel: t('choices.options.and'),
                      onChanged: (v) => setPick(
                        DraftPick(
                          min: pick.min,
                          max: dashWhole(v),
                          typed: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (replaces)
              Note(
                t(
                  'choices.options.replaceForces',
                  args: {'category': category?.name ?? ''},
                ),
              ),
            StepProblems(
              editorKey: editorKey,
              step: DraftStep.options,
              fieldPrefix: 'pick',
            ),
          ],
        ),
        if (pick.min >= 1 && activeNames.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              FieldLabel(t('choices.options.staffDefault')),
              DashSelect<String>(
                key: const ValueKey('choice-staff-default'),
                semanticLabel: t('choices.options.staffDefault'),
                value: staff?.id ?? '',
                options: [
                  DashOption(
                    value: '',
                    label: t('choices.options.staffDefaultNone'),
                  ),
                  for (final o in activeNames)
                    DashOption(value: o.id, label: o.name),
                ],
                onChanged: (id) => ctl.edit(
                  (x) => x.copyWith(
                    options: [
                      for (final o in x.options)
                        o.copyWith(staffDefault: o.id == id),
                    ],
                  ),
                ),
              ),
              Text(
                t('choices.options.staffDefaultHint'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          ),
        StepProblems(
          editorKey: editorKey,
          step: DraftStep.options,
          excludePrefixes: const ['options[', 'pick'],
        ),
      ],
    );
  }
}
