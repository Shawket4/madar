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
        // Counted from past orders, so it goes where they go.
        if (rider.showsHistory) ...[
          MadarSectionHeader(text: context.tr('today.title')),
          MadarCard(
            child: Column(
              children: [
                MadarSummaryLine(
                  label: context.tr('today.deliveries'),
                  value: MadarFormat.ltr('${today.length}'),
                ),
                if (today.any((o) => o.pay != null))
                  MadarSummaryLine(
                    label: context.tr('today.pay'),
                    minor: today.fold<int>(0, (sum, o) => sum + (o.pay ?? 0)),
                    currency: currency,
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _BranchCash extends StatelessWidget {
  const _BranchCash({
    required this.branch,
    required this.amount,
    required this.count,
    super.key,
  });

  final Branch branch;
  final int amount;
  final int count;

  @override
  Widget build(BuildContext context) {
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
      ],
    );
  }
}
