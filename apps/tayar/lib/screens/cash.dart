import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

/// The cash in the rider's pocket, branch by branch, and what today came to.
class CashTab extends ConsumerWidget {
  const CashTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final rider = ref.watch(riderProvider);
    final held = rider.cashByBranch;
    final today = rider.deliveredOn(ref.read(backendProvider).now());
    return TayarPage(
      children: [
        if (held.isEmpty)
          EmptyState(
            icon: 'checkmark.circle',
            title: context.tr('cash.none'),
            message: context.tr('cash.none_help'),
          )
        else ...[
          MadarCard.column(
            spacing: Space.sm,
            children: [
              Text(
                context.tr('cash.held'),
                style: MadarType.body.copyWith(color: c.textSecondary),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AnimatedMoneyText(
                  rider.cashHeld,
                  currency: currency,
                  style: MadarType.moneyDisplay,
                  color: c.textPrimary,
                ),
              ),
              Text(
                context.tr('cash.held_help'),
                style: MadarType.bodySm.copyWith(color: c.textSecondary),
              ),
            ],
          ),
          for (final h in held)
            _BranchCash(
              branch: h.branch,
              amount: h.amount,
              count: h.count,
              key: ValueKey(h.branch.id),
            ),
        ],
        MadarSectionHeader(text: context.tr('today.title')),
        MadarCard(
          child: Column(
            children: [
              MadarSummaryLine(
                label: context.tr('today.deliveries'),
                value: MadarFormat.ltr('${today.length}'),
              ),
              MadarSummaryLine(
                label: context.tr('today.fees'),
                minor: today.fold<int>(0, (sum, o) => sum + o.fee),
                currency: currency,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BranchCash extends ConsumerWidget {
  const _BranchCash({
    required this.branch,
    required this.amount,
    required this.count,
    super.key,
  });

  final Branch branch;
  final int amount;
  final int count;

  Future<void> _handIn(BuildContext context, WidgetRef ref) async {
    final args = {
      'amount': money(context, amount),
      'branch': branch.name.on(context),
    };
    final ok = context.tr('done.handed_in', args);
    final go = await confirmStep(
      context,
      title: context.tr('cash.hand_in_title', args),
      body: context.tr('cash.hand_in_body'),
      confirmLabel: context.tr('cash.hand_in_yes'),
      cancelLabel: context.tr('act.not_yet'),
    );
    if (!go || !context.mounted) return;
    await ref.act(
      context,
      'handIn.${branch.id}',
      (b) => b.handIn(branch.id),
      ok: ok,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return MadarCard.column(
      children: [
        Row(
          spacing: Space.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${branch.org.name.on(context)} · '
                    '${branch.name.on(context)}',
                    style: MadarType.title,
                  ),
                  Text(
                    context.tr('cash.orders', {
                      'count': MadarFormat.ltr('$count'),
                    }),
                    style: MadarType.bodySm.copyWith(color: c.textSecondary),
                  ),
                ],
              ),
            ),
            MoneyText(amount, currency: currency, color: c.textPrimary),
          ],
        ),
        Semantics(
          container: true,
          child: MadarButton(
            label: context.tr('cash.hand_in'),
            size: MadarButtonSize.compact,
            variant: MadarButtonVariant.secondary,
            loading: ref.watch(actionsProvider).contains('handIn.${branch.id}'),
            onTap: () => unawaited(_handIn(context, ref)),
          ),
        ),
      ],
    );
  }
}
