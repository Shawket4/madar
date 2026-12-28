// A waiter's round not sent yet, when another bill is about to take the
// counter's cart. It used to be parked without a word, for a cashier to find;
// the waiter is asked instead: send it, keep it for later, or throw it away.
// Dismissing the sheet opens nothing and leaves the round where it was.
import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True when the counter's cart is free for bill [ticketId] (null = a new
/// one): nothing was in hand, or the waiter's pick for it went through.
Future<bool> askRoundInHand(
  BuildContext context,
  WidgetRef ref,
  String? ticketId,
) async {
  final notifier = ref.read(orderProvider.notifier);
  if (!await notifier.roundInHand(ticketId)) return true;
  if (!context.mounted) return false;
  final bridge = ref.read(bridgeProvider);
  String w(String key) => orderWord(bridge, key);
  final choice = await showMadarSheet<RoundInHand>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (sheetContext) {
      void pick(RoundInHand c) => Navigator.of(sheetContext).maybePop(c);
      return Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            Text(
              w('waiter.round_in_hand'),
              style: MadarType.h3.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(
              w('waiter.round_in_hand_hint'),
              style: MadarType.body.copyWith(
                color: sheetContext.madarColors.textMuted,
              ),
            ),
            const SizedBox(height: Space.sm),
            MadarButton(
              key: const ValueKey('round-in-hand.send'),
              label: w('waiter.round_send'),
              onTap: () => pick(RoundInHand.send),
            ),
            MadarButton(
              key: const ValueKey('round-in-hand.keep'),
              label: w('waiter.round_keep'),
              variant: MadarButtonVariant.secondary,
              onTap: () => pick(RoundInHand.keep),
            ),
            MadarButton(
              key: const ValueKey('round-in-hand.discard'),
              label: w('waiter.round_discard'),
              variant: MadarButtonVariant.danger,
              onTap: () => pick(RoundInHand.discard),
            ),
          ],
        ),
      );
    },
  );
  if (choice == null) return false;
  return await notifier.settleRoundInHand(choice);
}
