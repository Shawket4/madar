/// Step 3, "Prices": one price per choice (piastres on the wire, EGP in the
/// box), or the price per unit of an amount with "18 g costs ..."; the note
/// of a replace choice; and a collapsible list of different prices at a
/// branch or on a delivery channel (written to `prices`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'choice_draft.dart';
import 'choice_widgets.dart';
import 'choices_providers.dart';

class StepPrices extends ConsumerWidget {
  const StepPrices({required this.editorKey, super.key});

  final ChoiceEditorKey editorKey;

  static const String overridesToggle = 'prices-overrides';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final s = ref.watch(choiceEditorProvider(editorKey));
    final d = s.draft;
    if (d == null) return const SizedBox.shrink();
    final ctl = ref.read(choiceEditorProvider(editorKey).notifier);
    final org = choiceOrgId(ref);
    final branches = ref.branches();
    final open = ref.watch(choiceToggleProvider(overridesToggle));
    final cur = t('choices.prices.currency');
    String money(int piastres) => '${egpText(piastres)} $cur';

    void setOption(int i, int price) => ctl.edit(
      (x) => x.copyWith(
        options: [
          for (final (j, o) in x.options.indexed)
            j == i ? o.copyWith(price: price) : o,
        ],
      ),
    );

    void setPrices(List<DraftPrice> Function(List<DraftPrice> p) f) =>
        ctl.edit((x) => x.copyWith(prices: f(x.prices)));

    final category = ref
        .ingredientCategories(org)
        .where((x) => x.id == d.stock.categoryId)
        .firstOrNull;
    final a = d.amount;
    final unit = a?.unit ?? '';

    String costs(double amount) => t(
      'choices.prices.costs',
      args: {
        'amount': '${amountText(amount)} $unit'.trim(),
        // An amount its box could not read has no price.
        'price': amount.isFinite
            ? money(((a?.pricePerUnit ?? 0) * amount).round())
            : '—',
      },
    );

    final named = [
      for (final o in d.options)
        if (o.name.trim().isNotEmpty) o,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        StepHeading(t('choices.prices.title')),
        if (d.isAmount && a != null) ...[
          DashMoneyField(
            key: const ValueKey('choice-price-per-unit'),
            label: t('choices.prices.pricePerUnit', args: {'unit': unit}),
            value: s.unread.contains(ChoiceEditorController.perUnitBox)
                ? null
                : a.pricePerUnit,
            onChanged: (v) {
              ctl.unread(ChoiceEditorController.perUnitBox, v == null);
              if (v != null) {
                ctl.edit(
                  (x) =>
                      x.copyWith(amount: x.amount?.copyWith(pricePerUnit: v)),
                );
              }
            },
          ),
          Text(
            '${costs(a.start)}  ·  ${costs(a.max)}',
            key: const ValueKey('choice-price-costs'),
            style: DashType.body.copyWith(color: c.textPrimary),
          ),
          Text(
            t('choices.prices.roundingNote'),
            style: DashType.small.copyWith(color: c.textSecondary),
          ),
        ] else ...[
          for (final (i, o) in d.options.indexed)
            Column(
              key: ValueKey('choice-price-row-${o.id}'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xs,
              children: [
                DashMoneyField(
                  key: ValueKey('choice-price-$i'),
                  label: o.name.trim().isEmpty ? '#${i + 1}' : o.name,
                  value: s.unread.contains(o.id) ? null : o.price,
                  onChanged: (v) {
                    ctl.unread(o.id, v == null);
                    if (v != null) setOption(i, v);
                  },
                ),
                StepProblems(
                  editorKey: editorKey,
                  step: DraftStep.prices,
                  fieldPrefix: 'options[$i]',
                ),
              ],
            ),
          if (d.stock.effect == DraftEffect.replace)
            Note(
              t(
                'choices.prices.replaceNote',
                args: {'category': category?.name ?? ''},
              ),
            ),
        ],
        StepProblems(
          editorKey: editorKey,
          step: DraftStep.prices,
          excludePrefixes: const ['options['],
        ),
        if (!d.isAmount && named.isNotEmpty) ...[
          CollapseHeader(
            toggleKey: overridesToggle,
            label: t(
              'choices.prices.overrides',
              args: {'count': d.prices.length},
            ),
          ),
          if (open) ...[
            for (final (i, p) in d.prices.indexed)
              _OverrideRow(
                key: ValueKey('choice-override-$i'),
                editorKey: editorKey,
                index: i,
                price: p,
                options: named,
                branches: [for (final b in branches) (id: b.id, name: b.name)],
                onChanged: (np) => setPrices(
                  (all) => [for (final (j, x) in all.indexed) j == i ? np : x],
                ),
                onRemove: () => setPrices(
                  (all) => [
                    for (final (j, x) in all.indexed)
                      if (j != i) x,
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: const ValueKey('choice-override-add'),
                label: t('choices.prices.addOverride'),
                icon: 'plus',
                variant: DashButtonVariant.outline,
                onPressed: () => setPrices(
                  (all) => [
                    ...all,
                    DraftPrice(
                      optionId: named.first.id,
                      channel: priceChannels.firstWhere(
                        (ch) => !all.any(
                          (p) =>
                              p.optionId == named.first.id &&
                              p.branchId == null &&
                              p.channel == ch,
                        ),
                        orElse: () => priceChannels.first,
                      ),
                      price: named.first.price,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// One different price: which choice, where (branch, channel), the price and
/// whether it is on sale there.
class _OverrideRow extends ConsumerWidget {
  const _OverrideRow({
    required this.editorKey,
    required this.index,
    required this.price,
    required this.options,
    required this.branches,
    required this.onChanged,
    required this.onRemove,
    super.key,
  });

  final ChoiceEditorKey editorKey;
  final int index;
  final DraftPrice price;
  final List<DraftOption> options;
  final List<({String id, String name})> branches;
  final ValueChanged<DraftPrice> onChanged;
  final VoidCallback onRemove;

  DraftPrice _with({
    String? optionId,
    Object? branchId = 'keep',
    Object? channel = 'keep',
    Object? priceV = 'keep',
    Object? isAvailable = 'keep',
  }) => DraftPrice(
    optionId: optionId ?? price.optionId,
    branchId: branchId == 'keep' ? price.branchId : branchId as String?,
    channel: channel == 'keep' ? price.channel : channel as String?,
    price: priceV == 'keep' ? price.price : priceV as int?,
    isAvailable: isAvailable == 'keep'
        ? price.isAvailable
        : isAvailable as bool?,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              SizedBox(
                width: 200,
                child: DashSelect<String>(
                  semanticLabel: t('choices.steps.options'),
                  value: price.optionId,
                  options: [
                    for (final o in options)
                      DashOption(value: o.id, label: o.name),
                  ],
                  onChanged: (v) => onChanged(_with(optionId: v)),
                ),
              ),
              SizedBox(
                width: 200,
                child: DashSelect<String>(
                  semanticLabel: t('choices.prices.branch'),
                  value: price.branchId ?? '',
                  options: [
                    DashOption(
                      value: '',
                      label: t('choices.prices.allBranches'),
                    ),
                    for (final b in branches)
                      DashOption(value: b.id, label: b.name),
                  ],
                  onChanged: (v) =>
                      onChanged(_with(branchId: v.isEmpty ? null : v)),
                ),
              ),
              SizedBox(
                width: 200,
                child: DashSelect<String>(
                  semanticLabel: t('choices.prices.channel'),
                  value: price.channel ?? '',
                  options: [
                    DashOption(
                      value: '',
                      label: t('choices.prices.anyChannel'),
                    ),
                    for (final ch in priceChannels)
                      DashOption(
                        value: ch,
                        label: t('choices.prices.channels.$ch'),
                      ),
                  ],
                  onChanged: (v) =>
                      onChanged(_with(channel: v.isEmpty ? null : v)),
                ),
              ),
            ],
          ),
          Row(
            spacing: Space.md,
            children: [
              Expanded(
                child: DashMoneyField(
                  label: t('choices.prices.price'),
                  value: price.price,
                  allowEmpty: true,
                  onChanged: (v) => onChanged(_with(priceV: v)),
                ),
              ),
              Row(
                spacing: Space.xs,
                children: [
                  DashSwitch(
                    value: price.isAvailable ?? true,
                    semanticLabel: t('choices.prices.available'),
                    onChanged: (v) => onChanged(_with(isAvailable: v)),
                  ),
                  Text(t('choices.prices.available')),
                ],
              ),
              DashIconButton(
                icon: 'trash-2',
                semanticLabel: t('choices.prices.removeOverride'),
                onPressed: onRemove,
              ),
            ],
          ),
          StepProblems(
            editorKey: editorKey,
            step: DraftStep.prices,
            fieldPrefix: 'prices[$index]',
          ),
        ],
      ),
    );
  }
}
