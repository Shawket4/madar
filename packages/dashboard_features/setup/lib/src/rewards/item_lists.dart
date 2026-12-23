/// The menu items a rule names: the ones that earn a stamp, as chips, and the
/// ones a full card can be spent on, each at its own price ("espresso, 5
/// stamps" beside "cake, 10 stamps").
library;

import 'package:dashboard_api/dashboard_api.dart' show MenuItem;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rewards_data.dart';

/// One box to add another item: a tap adds it.
class _AddItem extends ConsumerWidget {
  const _AddItem({
    required this.label,
    required this.menu,
    required this.taken,
    required this.onAdd,
    super.key,
  });

  final String label;
  final List<MenuItem>? menu;
  final Set<String> taken;
  final ValueChanged<MenuItem> onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final offered = [
      for (final m in menu ?? const <MenuItem>[])
        if (menuItemOfferable(m) && !taken.contains(m.id)) m,
    ];
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: DashSelect<String>(
          options: [
            for (final m in offered)
              DashOption(
                value: m.id,
                label: '${m.name} · ${f.fmtMoney(m.basePrice)}',
              ),
          ],
          value: null,
          onChanged: (id) => onAdd(offered.firstWhere((m) => m.id == id)),
          placeholder: label,
          semanticLabel: label,
          searchable: true,
          searchPlaceholder: t('common.search'),
          emptyText: t('common.noResults'),
        ),
      ),
    );
  }
}

/// The items that earn a stamp; none = the whole menu does.
class EarningItems extends ConsumerWidget {
  const EarningItems({
    required this.rows,
    required this.menu,
    required this.onChanged,
    super.key,
  });

  final List<EarningRow> rows;
  final List<MenuItem>? menu;

  /// Null: read only.
  final ValueChanged<List<EarningRow>>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final change = onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (rows.isNotEmpty)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final r in rows)
                Container(
                  key: ValueKey('earning-${r.menuItemId}'),
                  padding: EdgeInsetsDirectional.only(
                    start: Space.md,
                    end: change == null ? Space.md : 0,
                  ),
                  constraints: const BoxConstraints(
                    minHeight: DashMetrics.target,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(Radii.pill),
                    border: Border.all(color: c.hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: MadarClippedText(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DashType.body.copyWith(color: c.textPrimary),
                        ),
                      ),
                      if (change != null)
                        DashIconButton(
                          icon: 'x',
                          semanticLabel: t(
                            'rewards.tracks.removeItem',
                            args: {'item': r.name},
                          ),
                          onPressed: () => change([
                            for (final x in rows)
                              if (x != r) x,
                          ]),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        if (change != null)
          _AddItem(
            key: const ValueKey('earning-add'),
            label: t('loyalty.addEarningItem'),
            menu: menu,
            taken: {for (final r in rows) r.menuItemId},
            onAdd: (m) => change([...rows, (menuItemId: m.id, name: m.name)]),
          ),
      ],
    );
  }
}

/// What a full card can be spent on.
class RewardItems extends ConsumerWidget {
  const RewardItems({
    required this.rows,
    required this.menu,
    required this.mode,
    required this.startsAt,
    required this.onChanged,
    super.key,
  });

  final List<RewardRow> rows;
  final List<MenuItem>? menu;
  final String mode;

  /// The price a new reward starts at: the card's size.
  final int startsAt;

  /// Null: read only.
  final ValueChanged<List<RewardRow>>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final problems = rewardProblems(rows, menu);
    final change = onChanged;
    String words(RewardProblem p) => t(switch (p) {
      RewardProblem.cost => 'loyalty.errors.rewardCost',
      RewardProblem.duplicate => 'loyalty.errors.rewardDuplicate',
      RewardProblem.unavailable => 'loyalty.errors.rewardUnavailable',
      RewardProblem.inactive => 'loyalty.rewardInactive',
    });
    Widget row(int i) {
      final r = rows[i];
      final problem = problems[i];
      final unit = loyaltyUnit(t, mode, num.tryParse(r.cost.trim()));
      return Column(
        key: ValueKey('reward-${r.menuItemId}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.xs,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: MadarClippedText(
                  r.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                ),
              ),
              SizedBox(
                width: 80,
                child: DashTextInput(
                  key: ValueKey('reward-cost-${r.menuItemId}'),
                  value: r.cost,
                  onChanged: (v) => change?.call([
                    for (final (j, x) in rows.indexed)
                      j == i
                          ? (menuItemId: x.menuItemId, name: x.name, cost: v)
                          : x,
                  ]),
                  semanticLabel: '${r.name} · $unit',
                  mono: true,
                  enabled: change != null,
                  invalid: problem == RewardProblem.cost,
                  keyboardType: TextInputType.number,
                  inputFormatters: [dashLatinDigits],
                  textDirection: TextDirection.ltr,
                ),
              ),
              SizedBox(
                width: 56,
                child: Text(
                  unit,
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ),
              if (change != null)
                DashIconButton(
                  icon: 'trash-2',
                  semanticLabel: t(
                    'rewards.tracks.removeItem',
                    args: {'item': r.name},
                  ),
                  onPressed: () => change([
                    for (final (j, x) in rows.indexed)
                      if (j != i) x,
                  ]),
                ),
            ],
          ),
          if (problem != null)
            Semantics(
              liveRegion: true,
              child: Text(
                words(problem),
                style: DashType.small.copyWith(
                  color: rewardBlocking(problem)
                      ? c.errorText
                      : DashTone.warning.foreground(c),
                ),
              ),
            ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        for (var i = 0; i < rows.length; i++) row(i),
        if (change != null)
          _AddItem(
            key: const ValueKey('reward-add'),
            label: t('loyalty.addReward'),
            menu: menu,
            taken: {for (final r in rows) r.menuItemId},
            onAdd: (m) => change([
              ...rows,
              (menuItemId: m.id, name: m.name, cost: '$startsAt'),
            ]),
          ),
      ],
    );
  }
}
