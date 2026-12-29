/// Step 5, "Where it is used": the drinks by category with tri-state ticks
/// and a search; per drink what it offers (all choices or some); and, per
/// drink, only what differs from the choice (how many, per-size start and
/// ceiling, named levels), each saying where its value comes from ("from the
/// choice" / "this drink's own") with Reset. Branch levels at the end. A
/// choice private to one drink shows only that drink.
library;

import 'package:dashboard_api/dashboard_api.dart' show MenuItem;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/menu_text.dart';
import '../studio/studio_providers.dart' show studioMenuItemProvider;
import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';

class StepUsedOn extends ConsumerWidget {
  const StepUsedOn({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  static String settingsToggle(String itemId) => 'used-$itemId';
  static const String branchesToggle = 'used-branches';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final org = choiceOrgId(ref);
    final items = [
      for (final i in ref.orgItems(org))
        if (i.isActive || d.usedOn.any((u) => u.itemId == i.id)) i,
    ];
    final categories = ref.menuCategories(org);
    final query = ref
        .watch(choiceSearchProvider(editorKey))
        .trim()
        .toLowerCase();
    final attached = {for (final u in d.usedOn) u.itemId: u};
    final private = d.ownerItemId != null;
    String nameOf(MenuItem i) =>
        translatedName(i.name, i.nameTranslations, t.lang);

    void setUsed(List<DraftUsedOn> Function(List<DraftUsedOn> u) f) =>
        ctl.edit((x) => x.copyWith(usedOn: f(x.usedOn)));

    void attach(Iterable<MenuItem> which) => setUsed((all) {
      final have = {for (final u in all) u.itemId};
      return [
        ...all,
        for (final i in which)
          if (!have.contains(i.id))
            DraftUsedOn(
              itemId: i.id,
              sort: all.length,
              itemName: i.name,
              categoryId: i.categoryId,
            ),
      ];
    });

    void detach(Iterable<MenuItem> which) {
      final ids = {for (final i in which) i.id};
      setUsed(
        (all) => [
          for (final u in all)
            if (!ids.contains(u.itemId)) u,
        ],
      );
    }

    if (private) {
      final owner = items.where((i) => i.id == d.ownerItemId).firstOrNull;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          StepHeading(t('choices.usedOn.title')),
          Note(
            t(
              'choices.kind.privateTo',
              args: {'item': owner == null ? '' : nameOf(owner)},
            ),
          ),
          for (final u in d.usedOn)
            _DrinkSettings(
              editorKey: editorKey,
              itemId: u.itemId,
              always: true,
            ),
          StepProblems(editorKey: editorKey, step: DraftStep.usedOn),
        ],
      );
    }

    final byCategory = <String?, List<MenuItem>>{};
    for (final i in items) {
      if (query.isNotEmpty && !nameOf(i).toLowerCase().contains(query)) {
        continue;
      }
      (byCategory[i.categoryId] ??= []).add(i);
    }
    final ordered = <(String?, String, List<MenuItem>)>[
      for (final k in categories)
        if (byCategory[k.id] != null)
          (
            k.id,
            translatedName(k.name, k.nameTranslations, t.lang),
            byCategory[k.id]!,
          ),
      if (byCategory.entries.any(
        (e) => e.key == null || !categories.any((k) => k.id == e.key),
      ))
        (
          null,
          t('choices.usedOn.uncategorised'),
          [
            for (final e in byCategory.entries)
              if (e.key == null || !categories.any((k) => k.id == e.key))
                ...e.value,
          ],
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.usedOn.title')),
        DashSearchInput(
          key: const ValueKey('choice-used-search'),
          value: query,
          placeholder: t('choices.usedOn.search'),
          onChanged: (v) =>
              ref.read(choiceSearchProvider(editorKey).notifier).set(v),
        ),
        if (items.isEmpty || d.usedOn.isEmpty && ordered.isEmpty)
          Text(
            t('choices.usedOn.none'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        for (final (id, name, list) in ordered)
          _CategoryBlock(
            editorKey: editorKey,
            categoryKey: id ?? 'none',
            name: name,
            items: list,
            attached: attached,
            nameOf: nameOf,
            onAttach: attach,
            onDetach: detach,
          ),
        // Drinks the choice is on that the list does not show (deleted or
        // from another page of the org): kept, listed last.
        StepProblems(editorKey: editorKey, step: DraftStep.usedOn),
        if (d.isAmount) _BranchLevels(editorKey: editorKey),
        Note(t('choices.usedOn.precedence')),
      ],
    );
  }
}

/// One category: a tri-state tick, its drinks.
class _CategoryBlock extends ConsumerWidget {
  const _CategoryBlock({
    required this.editorKey,
    required this.categoryKey,
    required this.name,
    required this.items,
    required this.attached,
    required this.nameOf,
    required this.onAttach,
    required this.onDetach,
  });

  final ChoiceEditorKey editorKey;
  final String categoryKey;
  final String name;
  final List<MenuItem> items;
  final Map<String, DraftUsedOn> attached;
  final String Function(MenuItem) nameOf;
  final void Function(Iterable<MenuItem>) onAttach;
  final void Function(Iterable<MenuItem>) onDetach;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final selected = items.where((i) => attached.containsKey(i.id)).length;
    final collapsed = ref.watch(choiceToggleProvider('cat-$categoryKey'));
    final tri = selected == 0
        ? false
        : selected == items.length
        ? true
        : null;
    return Column(
      key: ValueKey('choice-category-$categoryKey'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        Row(
          spacing: Space.sm,
          children: [
            DashCheckbox(
              key: ValueKey('choice-category-tick-$categoryKey'),
              value: tri,
              semanticLabel: name,
              onChanged: (v) => tri == true ? onDetach(items) : onAttach(items),
            ),
            Expanded(
              child: DashButton(
                label:
                    '$name (${t('choices.usedOn.selectedCount', args: {'selected': selected, 'total': items.length})})',
                variant: DashButtonVariant.ghost,
                icon: collapsed ? 'chevron-right' : 'chevron-down',
                onPressed: () => ref
                    .read(choiceToggleProvider('cat-$categoryKey').notifier)
                    .toggle(),
              ),
            ),
          ],
        ),
        if (!collapsed)
          for (final i in items)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Space.xl),
              child: Column(
                key: ValueKey('choice-drink-${i.id}'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Row(
                    spacing: Space.sm,
                    children: [
                      DashCheckbox(
                        key: ValueKey('choice-drink-tick-${i.id}'),
                        value: attached.containsKey(i.id),
                        semanticLabel: nameOf(i),
                        onChanged: (v) => v ? onAttach([i]) : onDetach([i]),
                      ),
                      Expanded(
                        child: Text(
                          nameOf(i),
                          style: DashType.body.copyWith(color: c.textPrimary),
                        ),
                      ),
                    ],
                  ),
                  if (attached.containsKey(i.id))
                    _DrinkSettings(editorKey: editorKey, itemId: i.id),
                ],
              ),
            ),
      ],
    );
  }
}

/// What one drink offers and, opened, its own settings.
class _DrinkSettings extends ConsumerWidget {
  const _DrinkSettings({
    required this.editorKey,
    required this.itemId,
    this.always = false,
  });

  final ChoiceEditorKey editorKey;
  final String itemId;

  /// Settings open without the toggle (a private choice).
  final bool always;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final idx = d.usedOn.indexWhere((u) => u.itemId == itemId);
    if (idx < 0) return const SizedBox.shrink();
    final u = d.usedOn[idx];
    final item = ref.watch(studioMenuItemProvider(itemId)).value;
    final itemName = u.itemName ?? item?.name ?? '';
    final open =
        always ||
        ref.watch(choiceToggleProvider(StepUsedOn.settingsToggle(itemId)));
    final sizes = [
      ...u.sizeLabels,
      for (final z in item?.sizes ?? const [])
        if (z.label.isNotEmpty &&
            z.label != oneSize &&
            !u.sizeLabels.contains(z.label))
          z.label,
    ];

    void set(DraftUsedOn Function(DraftUsedOn u) f) => ctl.edit(
      (x) => x.copyWith(
        usedOn: [for (final (j, y) in x.usedOn.indexed) j == idx ? f(y) : y],
      ),
    );

    final activeOptions = [
      for (final o in d.options)
        if (o.isActive && o.name.trim().isNotEmpty) o,
    ];
    final offersSome = !u.offersAll;
    final pick = u.pick;

    Widget source(bool own, VoidCallback reset) => Row(
      spacing: Space.sm,
      children: [
        DashBadge(
          own ? t('choices.usedOn.drinksOwn') : t('choices.usedOn.fromChoice'),
          outline: true,
        ),
        if (own)
          DashButton(
            label: t('choices.usedOn.reset'),
            variant: DashButtonVariant.link,
            size: DashButtonSize.compact,
            onPressed: reset,
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              t('choices.usedOn.offers'),
              style: DashType.small.copyWith(color: c.textSecondary),
            ),
            if (!d.isAmount)
              SizedBox(
                width: 200,
                child: DashSelect<bool>(
                  key: ValueKey('choice-offers-$itemId'),
                  semanticLabel: t('choices.usedOn.offers'),
                  value: u.offersAll,
                  options: [
                    DashOption(
                      value: true,
                      label: t('choices.usedOn.offersAll'),
                    ),
                    DashOption(
                      value: false,
                      label: t(
                        'choices.usedOn.offersSome',
                        args: {'count': u.offeredOptionIds.length},
                      ),
                    ),
                  ],
                  onChanged: (all) => set(
                    (x) => x.copyWith(
                      offersAll: all,
                      offeredOptionIds: all
                          ? const []
                          : [for (final o in activeOptions) o.id],
                    ),
                  ),
                ),
              )
            else
              Text(t('choices.usedOn.offersAll')),
            if (!always)
              DashButton(
                key: ValueKey('choice-settings-$itemId'),
                label: t(
                  'choices.usedOn.settingsFor',
                  args: {'item': itemName},
                ),
                variant: DashButtonVariant.ghost,
                size: DashButtonSize.compact,
                icon: open ? 'chevron-down' : 'chevron-right',
                onPressed: () => ref
                    .read(
                      choiceToggleProvider(
                        StepUsedOn.settingsToggle(itemId),
                      ).notifier,
                    )
                    .toggle(),
              ),
          ],
        ),
        if (offersSome && !d.isAmount)
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final o in activeOptions)
                DashCheckChip(
                  label: o.name,
                  value: u.offeredOptionIds.contains(o.id),
                  onChanged: (v) => set(
                    (x) => x.copyWith(
                      offeredOptionIds: [
                        for (final id in x.offeredOptionIds)
                          if (id != o.id) id,
                        if (v) o.id,
                      ],
                    ),
                  ),
                ),
            ],
          ),
        StepProblems(
          editorKey: editorKey,
          step: DraftStep.usedOn,
          fieldPrefix: 'used_on[$idx]',
        ),
        if (open) ...[
          if (!d.isAmount) ...[
            Text(
              t('choices.usedOn.howMany'),
              style: DashType.smallMedium.copyWith(color: c.textSecondary),
            ),
            source(pick != null, () => set((x) => x.copyWith(pick: null))),
            SizedBox(
              width: 260,
              child: DashSelect<String>(
                key: ValueKey('choice-drink-pick-$itemId'),
                semanticLabel: t('choices.usedOn.howMany'),
                value: pick == null ? 'same' : pick.shown.name,
                options: [
                  DashOption(
                    value: 'same',
                    label: t('choices.usedOn.sameAsChoice'),
                  ),
                  DashOption(
                    value: PickPreset.exactlyOne.name,
                    label: t('choices.options.exactlyOne'),
                  ),
                  DashOption(
                    value: PickPreset.oneAtMost.name,
                    label: t('choices.options.oneAtMost'),
                  ),
                  DashOption(
                    value: PickPreset.any.name,
                    label: t('choices.options.any'),
                  ),
                  DashOption(
                    value: PickPreset.between.name,
                    label: t('choices.options.between'),
                  ),
                ],
                onChanged: (v) => set(
                  (x) => x.copyWith(
                    pick: v == 'same'
                        ? null
                        : DraftPick.of(
                            PickPreset.values.firstWhere((p) => p.name == v),
                          ),
                  ),
                ),
              ),
            ),
            if (pick != null && pick.shown == PickPreset.between)
              Row(
                spacing: Space.sm,
                children: [
                  SizedBox(
                    width: 100,
                    child: DashNumberInput(
                      value: pick.min.toDouble(),
                      decimals: 0,
                      max: 1000,
                      grouped: false,
                      semanticLabel: t('choices.options.between'),
                      onChanged: (v) => set(
                        (x) => x.copyWith(
                          pick: DraftPick(
                            min: dashWhole(v) ?? 0,
                            max: pick.max,
                            typed: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Text(t('choices.options.and')),
                  SizedBox(
                    width: 130,
                    child: DashNumberInput(
                      value: pick.max?.toDouble(),
                      decimals: 0,
                      max: 1000,
                      grouped: false,
                      allowEmpty: true,
                      emptyLabel: t('choices.options.noMax'),
                      semanticLabel: t('choices.options.and'),
                      onChanged: (v) => set(
                        (x) => x.copyWith(
                          pick: DraftPick(
                            min: pick.min,
                            max: dashWhole(v),
                            typed: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ] else ...[
            Text(
              t('choices.usedOn.perSize'),
              style: DashType.smallMedium.copyWith(color: c.textSecondary),
            ),
            source(
              u.sizes.any((z) => z.start != null || z.max != null),
              () => set((x) => x.copyWith(sizes: const [])),
            ),
            for (final label in sizes)
              _SizeRow(
                label: sizeLabelText(label, t('recipes.oneSize')),
                size:
                    u.sizes.where((z) => z.label == label).firstOrNull ??
                    DraftSize(label: label),
                startWord: t('choices.usedOn.sizeStarts'),
                maxWord: t('choices.usedOn.sizeUpTo'),
                keyPrefix: 'choice-size-$itemId-$label',
                onChanged: (z) => set(
                  (x) => x.copyWith(
                    sizes: [
                      for (final y in x.sizes)
                        if (y.label != label) y,
                      if (z.start != null || z.max != null) z,
                    ],
                  ),
                ),
              ),
            Text(
              t('choices.usedOn.levels'),
              style: DashType.smallMedium.copyWith(color: c.textSecondary),
            ),
            source(u.stops != null, () => set((x) => x.copyWith(stops: null))),
            SizedBox(
              width: 260,
              child: DashSelect<bool>(
                key: ValueKey('choice-drink-levels-$itemId'),
                semanticLabel: t('choices.usedOn.levels'),
                value: u.stops != null,
                options: [
                  DashOption(
                    value: false,
                    label: t('choices.usedOn.sameAsChoice'),
                  ),
                  DashOption(value: true, label: t('choices.usedOn.ownList')),
                ],
                onChanged: (own) => set(
                  (x) => x.copyWith(
                    stops: own
                        ? [
                            for (final l
                                in d.amount?.stops ?? const <DraftLevel>[])
                              l,
                          ]
                        : null,
                  ),
                ),
              ),
            ),
            if (u.stops != null)
              LevelsEditor(
                keyPrefix: 'choice-drink-level-$itemId',
                levels: u.stops!,
                unit: d.amount?.unit ?? '',
                onChanged: (v) => set((x) => x.copyWith(stops: v)),
              ),
          ],
        ],
      ],
    );
  }
}

class _SizeRow extends StatelessWidget {
  const _SizeRow({
    required this.label,
    required this.size,
    required this.startWord,
    required this.maxWord,
    required this.keyPrefix,
    required this.onChanged,
  });

  final String label;
  final DraftSize size;
  final String startWord;
  final String maxWord;
  final String keyPrefix;
  final ValueChanged<DraftSize> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.sm,
    runSpacing: Space.xs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(width: 90, child: Text(label)),
      Text(startWord),
      SizedBox(
        width: 100,
        child: AmountBox(
          key: ValueKey('$keyPrefix-start'),
          value: size.start,
          allowEmpty: true,
          semanticLabel: '$label $startWord',
          onChanged: (v) => onChanged(size.copyWith(start: v)),
        ),
      ),
      Text(maxWord),
      SizedBox(
        width: 100,
        child: AmountBox(
          key: ValueKey('$keyPrefix-max'),
          value: size.max,
          allowEmpty: true,
          semanticLabel: '$label $maxWord',
          onChanged: (v) => onChanged(size.copyWith(max: v)),
        ),
      ),
    ],
  );
}

/// A compact list of named levels (label, Arabic, amount, delete, add).
class LevelsEditor extends ConsumerWidget {
  const LevelsEditor({
    required this.keyPrefix,
    required this.levels,
    required this.unit,
    required this.onChanged,
    super.key,
  });

  final String keyPrefix;
  final List<DraftLevel> levels;
  final String unit;
  final ValueChanged<List<DraftLevel>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    void setAt(int i, DraftLevel Function(DraftLevel l) f) =>
        onChanged([for (final (j, l) in levels.indexed) j == i ? f(l) : l]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xs,
      children: [
        for (final (i, l) in levels.indexed)
          Wrap(
            key: ValueKey('$keyPrefix-$i'),
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 150,
                child: DashTextInput(
                  value: l.label,
                  maxLength: 40,
                  semanticLabel: t('choices.amount.levelLabel'),
                  placeholder: t('choices.amount.levelLabel'),
                  onChanged: (v) => setAt(i, (x) => x.copyWith(label: v)),
                ),
              ),
              SizedBox(
                width: 150,
                child: DashTextInput(
                  value: l.labelAr ?? '',
                  maxLength: 40,
                  semanticLabel: t('choices.amount.levelLabelAr'),
                  placeholder: t('choices.amount.levelLabelAr'),
                  textDirection: TextDirection.rtl,
                  onChanged: (v) => setAt(
                    i,
                    (x) => x.copyWith(labelAr: v.trim().isEmpty ? null : v),
                  ),
                ),
              ),
              Text(t('choices.amount.levelAt')),
              SizedBox(
                width: 100,
                child: AmountBox(
                  value: l.amount,
                  semanticLabel: t('choices.amount.levelAt'),
                  onChanged: (v) => setAt(i, (x) => x.copyWith(amount: v ?? 0)),
                ),
              ),
              Text(unit),
              DashIconButton(
                icon: 'trash-2',
                semanticLabel: t('choices.options.delete'),
                onPressed: () => onChanged([
                  for (final (j, y) in levels.indexed)
                    if (j != i) y,
                ]),
              ),
            ],
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: ValueKey('$keyPrefix-add'),
            label: t('choices.amount.levelAdd'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: levels.length >= maxLevels
                ? null
                : () => onChanged([
                    ...levels,
                    const DraftLevel(label: '', amount: 0),
                  ]),
          ),
        ),
      ],
    );
  }
}

/// Named levels per branch (an amount choice): a branch with its own list.
class _BranchLevels extends ConsumerWidget {
  const _BranchLevels({required this.editorKey});

  final ChoiceEditorKey editorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final d = ref.watch(choiceEditorProvider(editorKey)).draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final branches = ref.branches();
    if (branches.isEmpty) return const SizedBox.shrink();
    final open = ref.watch(choiceToggleProvider(StepUsedOn.branchesToggle));

    void setBranches(List<DraftBranch> Function(List<DraftBranch> b) f) =>
        ctl.edit((x) => x.copyWith(branches: f(x.branches)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        CollapseHeader(
          toggleKey: StepUsedOn.branchesToggle,
          label: t('choices.usedOn.branches'),
        ),
        if (open)
          for (final b in branches)
            () {
              final own = d.branches
                  .where((x) => x.branchId == b.id)
                  .firstOrNull;
              return Column(
                key: ValueKey('choice-branch-${b.id}'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Text(
                    '${b.name} · ${t('choices.usedOn.branchLevels')}',
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                  Row(
                    spacing: Space.sm,
                    children: [
                      DashBadge(
                        own != null
                            ? t('choices.usedOn.drinksOwn')
                            : t('choices.usedOn.fromChoice'),
                        outline: true,
                      ),
                      SizedBox(
                        width: 220,
                        child: DashSelect<bool>(
                          semanticLabel: t('choices.usedOn.branchLevels'),
                          value: own != null,
                          options: [
                            DashOption(
                              value: false,
                              label: t('choices.usedOn.sameAsChoice'),
                            ),
                            DashOption(
                              value: true,
                              label: t('choices.usedOn.ownList'),
                            ),
                          ],
                          onChanged: (isOwn) => setBranches(
                            (all) => [
                              for (final x in all)
                                if (x.branchId != b.id) x,
                              if (isOwn)
                                DraftBranch(
                                  branchId: b.id,
                                  stops: d.amount?.stops ?? const [],
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (own != null)
                        DashButton(
                          label: t('choices.usedOn.reset'),
                          variant: DashButtonVariant.link,
                          size: DashButtonSize.compact,
                          onPressed: () => setBranches(
                            (all) => [
                              for (final x in all)
                                if (x.branchId != b.id) x,
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (own != null)
                    LevelsEditor(
                      keyPrefix: 'choice-branch-level-${b.id}',
                      levels: own.stops,
                      unit: d.amount?.unit ?? '',
                      onChanged: (v) => setBranches(
                        (all) => [
                          for (final x in all)
                            if (x.branchId == b.id) x.copyWith(stops: v) else x,
                        ],
                      ),
                    ),
                ],
              );
            }(),
      ],
    );
  }
}
