/// The customers who tapped the stand and were accepted, as a queue the
/// teller serves from (owner, 2026-12-04).
///
/// Several customers tap while one is being served. Each accepted tap joins
/// [tapQueueProvider]; the first goes on the order on screen, the rest wait.
/// [TapQueueBar] sits at the top of the cart whenever anyone is queued: it
/// names who the order is for and how many wait, its Next button moves to the
/// next customer in one tap, and tapping it opens the whole queue.
///
/// Switching NEVER empties the cart: it changes who the order is for and
/// nothing else. When the cart holds lines the switch is said on a toast
/// with Undo, because lines rung for one customer are now another's.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show tapMemberId, tapQueueProvider;
import 'package:feature_order/src/order_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Put [customer] on the cart of [tableId], keeping its lines. With lines in
/// the cart it says so, with Undo back to whoever the order was for.
Future<void> switchTappedCustomer(
  WidgetRef ref,
  String? tableId,
  CustomerView customer,
) async {
  final bridge = ref.read(bridgeProvider);
  final toast = ref.read(appToastProvider.notifier);
  final cart = ref.read(cartProvider(tableId));
  final notifier = ref.read(cartProvider(tableId).notifier);
  final before = cart.meta;
  if (before.customerId == customer.id) return;
  await notifier.setCustomer(customer);
  final name = customer.name.trim();
  final serving = '${bridge.tr(key: 'tap.queue_serving')} $name'.trim();
  if (cart.lines.isEmpty) {
    toast.show(serving, tone: ChipTone.success, icon: 'checkmark.circle');
    return;
  }
  // Lines rung for one customer are now another's: said, and undoable.
  toast.show(
    '$serving. ${bridge.tr(key: 'tap.queue_kept')}',
    tone: ChipTone.warning,
    icon: 'exclamationmark.circle',
    actionLabel: bridge.tr(key: 'tap.queue_undo'),
    seconds: 6,
    action: () => unawaited(
      notifier.updateMeta(
        (m) =>
            cartMetaWith(m, name: before.name, customerId: before.customerId),
      ),
    ),
  );
}

/// The queue's bar at the top of the cart. Nothing while nobody is queued.
class TapQueueBar extends ConsumerWidget {
  const TapQueueBar({required this.tableId, super.key});

  final String? tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(tapQueueProvider);
    if (queue.isEmpty) return const SizedBox.shrink();
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final onOrder = ref.watch(
      cartProvider(tableId).select((c) => c.meta.customerId),
    );
    final at = queue.indexWhere((c) => c.id == onOrder);
    final current = at < 0 ? null : queue[at];
    final waiting = queue.length - (current == null ? 0 : 1);
    // The next in line after whoever is on the order, round and round.
    final next = queue[(at + 1) % queue.length];
    final canStep = current == null || queue.length > 1;
    return Material(
      color: colors.surfaceAlt,
      child: InkWell(
        key: const ValueKey('tap-queue-bar'),
        onTap: () => unawaited(_openQueue(context, tableId)),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.lg,
            Space.sm,
            Space.sm,
            Space.sm,
          ),
          child: Row(
            spacing: Space.sm,
            children: [
              MadarGlyphIcon(MadarGlyph.user, color: colors.accent),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MadarClippedText(
                      current?.name ?? bridge.tr(key: 'tap.queue_none'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.title.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    if (waiting > 0)
                      Text(
                        '$waiting ${bridge.tr(key: 'tap.queue_waiting')}',
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              if (canStep)
                MadarButton(
                  key: const ValueKey('tap-queue-next'),
                  label: bridge.tr(key: 'tap.queue_next'),
                  size: MadarButtonSize.compact,
                  variant: MadarButtonVariant.secondary,
                  onTap: () =>
                      unawaited(switchTappedCustomer(ref, tableId, next)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _openQueue(BuildContext context, String? tableId) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => _TapQueueSheet(tableId: tableId),
    );

/// The whole queue: one tap on a customer puts them on the order.
class _TapQueueSheet extends ConsumerWidget {
  const _TapQueueSheet({required this.tableId});

  final String? tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(tapQueueProvider);
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final onOrder = ref.watch(
      cartProvider(tableId).select((c) => c.meta.customerId),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          Text(
            bridge.tr(key: 'tap.queue_title'),
            style: MadarType.h3.copyWith(color: colors.textPrimary),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in queue)
                  MadarListRow.nav(
                    key: ValueKey('tap-queue:${c.id}'),
                    title: c.name,
                    meta: switch (c.phone ?? c.phoneHint) {
                      final p? => MadarFormat.ltr(p),
                      null => null,
                    },
                    valueText: c.id == onOrder
                        ? bridge.tr(key: 'tap.queue_serving')
                        : null,
                    onTap: () {
                      unawaited(switchTappedCustomer(ref, tableId, c));
                      MadarSheet.close<void>(context);
                    },
                    trailing: MadarGlyphTile(
                      glyph: MadarGlyph.close,
                      semanticLabel: bridge.tr(key: 'tap.queue_remove'),
                      onTap: () => ref
                          .read(tapQueueProvider.notifier)
                          .remove(tapMemberId(c)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
