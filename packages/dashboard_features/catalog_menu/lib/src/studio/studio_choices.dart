/// The item's choices (the web's `section-choices.tsx`): which are offered,
/// which of their add-ons, and how many a customer picks here; for a dose, where
/// its dial starts per size and the drink's own named stops. All drafts of the
/// page's one Save. "New choice" opens the choice editor on one private to this
/// item; "Edit choice" opens the same editor on one that exists.
library;

import 'package:dashboard_api/dashboard_api.dart' show GroupAmount, GroupOut;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../choices/choice_draft.dart' show DraftPick, PickPreset;
import '../choices/choice_editor_dialog.dart';
import '../choices/choice_entry.dart';
import '../choices/choices_list.dart' show choiceName, pickOf;
import '../dose/dose_badge.dart';
import '../shared/menu_providers.dart';
import '../shared/menu_queries.dart';
import '../shared/menu_text.dart';
import 'studio_dose.dart';
import 'studio_model.dart';
import 'studio_widgets.dart';

class StudioChoicesSection extends ConsumerWidget {
  const StudioChoicesSection({
    required this.orgId,
    required this.itemId,
    required this.attached,
    required this.onChanged,
    required this.doses,
    required this.onDose,
    required this.showIssues,
    this.ownOptions,
    this.onGoToRecipe,
    super.key,
  });

  /// The item's SAVED doses as the page edits them, by choice id. One attached
  /// in this session has none until Save.
  final Map<String, DoseEdit> doses;
  final void Function(String groupId, DoseDraft draft) onDose;

  /// A save was tried: say what is wrong beside the fields.
  final bool showIssues;

  /// The item's own add-ons from before choices, when it has any.
  final Widget? ownOptions;

  /// A dose's "Go to the recipe" (its deducted-twice warning).
  final VoidCallback? onGoToRecipe;

  final String? orgId;
  final String itemId;
  final List<AttachDraft> attached;
  final ValueChanged<List<AttachDraft>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final fmt = ref.watch(formatProvider);
    final org = orgId;
    final canEditGroups = ref.watch(
      authzProvider.select((a) => a.canEverywhere(Cap.menuItemsEdit)),
    );
    final all = org == null
        ? const <GroupOut>[]
        : ref
                  .watch(
                    modifierGroupsProvider((
                      orgId: org,
                      includeInactive: false,
                    )),
                  )
                  .value ??
              const <GroupOut>[];
    final attachedIds = {for (final a in attached) a.groupId};
    final ruleOf = <String, GroupAmount>{for (final g in all) g.id: ?g.amount};
    // In the reader's language. The item's own read has the choice's
    // translations but not its options': those are the list's.
    final listed = {for (final g in all) g.id: g};
    final optionNames = {
      for (final g in all)
        for (final o in g.options)
          o.id: translatedName(o.name, o.nameTranslations, t.lang),
    };
    String nameOf(AttachDraft a) => switch (listed[a.groupId]) {
      final g? => choiceName(t, g),
      null => translatedName(a.name, a.nameTranslations, t.lang),
    };
    String optionName(AttachOption o) => optionNames[o.id] ?? o.name;
    // Another item's own options set is not a reusable group.
    final pickable = [
      for (final g in all)
        if (g.isActive &&
            g.isItemOptions != true &&
            !attachedIds.contains(g.id))
          g,
    ];

    // The one editor: on a choice that exists, or on a new one private to this
    // item. The server puts a new one on the item; the page's draft follows, so
    // its own Save keeps it.
    Future<void> openEditor(String? choiceId) async {
      final invalidate = ref.menuInvalidate;
      final saved = await showChoiceEditorDialog(
        context,
        choiceId: choiceId,
        itemId: itemId,
        isPrivate: choiceId == null,
      );
      if (saved == null) return;
      if (choiceId == null && org != null) {
        if (saved.id case final id?) {
          onChanged(
            await withMadeChoice(
              ref,
              orgId: org,
              choiceId: id,
              attached: attached,
            ),
          );
        }
      }
      invalidate.studio(itemId);
    }

    void update(int i, AttachDraft a) =>
        onChanged([for (final (j, x) in attached.indexed) j == i ? a : x]);

    Widget card(int i, AttachDraft a) {
      final withRecipes = a.allOptions.any(
        (o) => (o.recipe ?? const []).isNotEmpty,
      );
      final edit = doses[a.groupId];
      final doseRule = edit?.dose.rule ?? ruleOf[a.groupId];
      return Container(
        key: ValueKey('studio-group-${a.groupId}'),
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.control),
          border: Border.all(color: c.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: Space.sm,
                    runSpacing: Space.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        nameOf(a),
                        style: DashType.bodyMedium.copyWith(
                          color: c.textPrimary,
                        ),
                      ),
                      if (doseRule != null) DoseBadge(doseRule),
                    ],
                  ),
                ),
                if (canEditGroups) ...[
                  DashButton(
                    label: t('choices.edit'),
                    icon: 'pencil',
                    variant: DashButtonVariant.ghost,
                    size: DashButtonSize.compact,
                    onPressed: () => openEditor(a.groupId),
                  ),
                  DashIconButton(
                    icon: 'trash-2',
                    color: c.danger,
                    semanticLabel: t(
                      'menu.studio.choices.takeOff',
                      args: {'name': nameOf(a)},
                    ),
                    onPressed: () => onChanged([
                      for (final (j, x) in attached.indexed)
                        if (j != i) x,
                    ]),
                  ),
                ],
              ],
            ),
            // Not for a dose: the till shows a dial, and the stored numbers
            // stay as they are.
            if (doseRule == null)
              Wrap(
                spacing: Space.sm,
                runSpacing: Space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    t('menu.studio.choices.howMany'),
                    style: DashType.body.copyWith(color: c.textSecondary),
                  ),
                  PickRuleSelect(
                    label: t(
                      'menu.studio.choices.howManyOf',
                      args: {'name': nameOf(a)},
                    ),
                    value: pickOf(
                      min: a.min,
                      max: a.max,
                      isRequired: a.isRequired,
                      typed: a.typed,
                    ),
                    enabled: canEditGroups,
                    onChanged: (p) => update(
                      i,
                      a.copyWith(
                        min: p.min,
                        max: () => p.max,
                        isRequired: p.min >= 1,
                        typed: p.typed,
                      ),
                    ),
                  ),
                ],
              ),
            if (doseRule == null && attachMinOverMax(a))
              Text(
                t('choices.problem.pick_min_above_max'),
                key: ValueKey('studio-min-over-max-${a.groupId}'),
                style: DashType.small.copyWith(color: c.errorText),
              ),
            if (a.allOptions.isEmpty)
              StudioHint(t('menu.studio.choices.noOptions'))
            else
              Wrap(
                spacing: Space.xs + DashMetrics.hair,
                runSpacing: Space.xs + DashMetrics.hair,
                children: [
                  for (final o in a.allOptions)
                    _OptionChip(
                      key: ValueKey('chip-${a.groupId}-${o.id}'),
                      label: optionName(o),
                      price: o.price > 0
                          ? fmt.fmtMoney(o.price, signed: true)
                          : null,
                      offered: a.offers(o.id),
                      onTap: canEditGroups
                          ? () => update(i, a.toggle(o.id))
                          : null,
                    ),
                ],
              ),
            if (withRecipes)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  for (final o in a.allOptions)
                    Wrap(
                      spacing: Space.sm,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        Text(
                          optionName(o),
                          style: DashType.smallMedium.copyWith(
                            color: c.textPrimary,
                          ),
                        ),
                        Text(
                          // The web prints "+" before any price, 0 too.
                          o.price > 0
                              ? fmt.fmtMoney(o.price, signed: true)
                              : '+${fmt.fmtMoney(o.price)}',
                          style: DashType.small.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                        Text(
                          (o.recipe ?? const []).isNotEmpty
                              ? [
                                  for (final r in o.recipe!)
                                    '${r.name} ${ltr(jsNumberText(typedNumber(r.quantity)))} ${unitWord(t, r.unit)}',
                                ].join(' · ')
                              : t('menu.groups.studio.noStock'),
                          style: DashType.small.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                        if (o.cost != null)
                          Text(
                            '${t('menu.groups.studio.cost')} '
                            '${fmt.fmtMoney(o.cost)}${o.costIncomplete ? '+' : ''}',
                            style: DashType.small.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            if (edit != null)
              StudioDoseBySize(
                edit: edit,
                onChanged: (d) => onDose(a.groupId, d),
                showIssues: showIssues,
                readOnly: !canEditGroups,
                onGoToRecipe: onGoToRecipe,
              ),
            // A server from before named stops says nothing of them (S1).
            if (edit != null && edit.dose.stopsSource != null)
              StudioDoseStops(
                edit: edit,
                onChanged: (d) => onDose(a.groupId, d),
                showIssues: showIssues,
                readOnly: !canEditGroups,
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        if (attached.isEmpty && ownOptions == null)
          DashEmptyState(icon: 'layers', title: t('menu.studio.choices.empty')),
        for (final (i, a) in attached.indexed) card(i, a),
        if (canEditGroups)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: Space.xxl * 8,
                child: DashSelect<String>(
                  key: const ValueKey('studio-attach-group'),
                  options: [
                    for (final g in pickable)
                      DashOption(value: g.id, label: choiceName(t, g)),
                  ],
                  value: null,
                  searchable: true,
                  enabled: pickable.isNotEmpty,
                  placeholder: t('menu.studio.choices.add'),
                  semanticLabel: t('menu.studio.choices.add'),
                  searchPlaceholder: t('common.search'),
                  emptyText: t('common.noResults'),
                  onChanged: (id) {
                    final g = all.where((x) => x.id == id).firstOrNull;
                    if (g != null) onChanged([...attached, attachFromGroup(g)]);
                  },
                ),
              ),
              DashButton(
                label: t('choices.new'),
                icon: 'plus',
                variant: DashButtonVariant.outline,
                onPressed: org == null ? null : () => openEditor(null),
                onIntent: () => warmChoiceEditor(ref),
              ),
            ],
          ),
        ?ownOptions,
      ],
    );
  }
}

/// An allowlist chip: filled with a check while offered.
class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.offered,
    required this.onTap,
    this.price,
    super.key,
  });

  final String label;
  final String? price;
  final bool offered;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      enabled: onTap != null,
      checked: offered,
      isButton: true,
      semanticLabel: price == null ? label : '$label $price',
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => SizedBox(
        height: DashMetrics.target,
        child: Center(
          widthFactor: 1,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.sm + DashMetrics.hair,
              vertical: DashMetrics.hair,
            ),
            decoration: BoxDecoration(
              color: offered ? c.muted : null,
              borderRadius: BorderRadius.circular(Radii.pill),
              border: Border.all(
                color: offered || s.hovered
                    ? c.hairline
                    : c.hairline.withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                if (offered)
                  DashIcon(
                    'check',
                    size: IconSize.xs - 2,
                    color: c.textPrimary,
                  ),
                Text(
                  label,
                  style: DashType.smallMedium.copyWith(
                    color: offered || s.hovered
                        ? c.textPrimary
                        : c.textSecondary,
                  ),
                ),
                if (price != null)
                  Text(
                    price!,
                    style: DashType.small.copyWith(color: c.textSecondary),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How many a customer picks, in one line: Exactly one, One at most, Any
/// number, Between (the choice editor's four rules, for one item).
class PickRuleSelect extends ConsumerWidget {
  const PickRuleSelect({
    required this.label,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    super.key,
  });

  final String label;
  final DraftPick value;
  final ValueChanged<DraftPick> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final preset = value.shown;
    Widget number(
      String name,
      double? now,
      ValueChanged<double?> changed, {
      bool mayBeEmpty = false,
    }) => SizedBox(
      width: Space.xxl * 3,
      child: DashNumberInput(
        value: now,
        decimals: 0,
        max: 1000,
        grouped: false,
        allowEmpty: mayBeEmpty,
        emptyLabel: mayBeEmpty ? t('choices.options.noMax') : null,
        semanticLabel: name,
        enabled: enabled,
        onChanged: changed,
      ),
    );
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: Space.xxl * 5.5,
          child: DashSelect<PickPreset>(
            options: [
              for (final (p, key) in const [
                (PickPreset.exactlyOne, 'choices.options.exactlyOne'),
                (PickPreset.oneAtMost, 'choices.options.oneAtMost'),
                (PickPreset.any, 'choices.options.any'),
                (PickPreset.between, 'choices.options.between'),
              ])
                DashOption(value: p, label: t(key)),
            ],
            value: preset,
            semanticLabel: label,
            enabled: enabled,
            onChanged: (p) {
              if (p != preset) onChanged(DraftPick.of(p));
            },
          ),
        ),
        if (preset == PickPreset.between) ...[
          number(
            t('choices.options.least'),
            value.min.toDouble(),
            (v) => onChanged(
              DraftPick(min: dashWhole(v) ?? 0, max: value.max, typed: true),
            ),
          ),
          Text(
            t('choices.options.and'),
            style: DashType.body.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
          number(
            t('choices.options.most'),
            value.max?.toDouble(),
            (v) => onChanged(
              DraftPick(min: value.min, max: dashWhole(v), typed: true),
            ),
            mayBeEmpty: true,
          ),
        ],
      ],
    );
  }
}
