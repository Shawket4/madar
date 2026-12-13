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
///
/// Taking the customer OFF the order ([removeCartCustomer], the bars' ×) is
/// one tap too, with Undo: they leave the order and the queue together, and
/// nothing of them stays on the sale (2026-12-13).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show sameCartOrder, tapMemberId, tapQueueProvider;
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
    // Back to whoever it was for, on THAT order only and while the switched
    // customer is still on it: never onto the next order in this cart.
    action: () => unawaited(
      notifier.updateMeta(
        (m) => sameCartOrder(m, before) && m.customerId == customer.id
            ? cartMetaWith(
                m,
                name: before.name,
                customerId: before.customerId,
                customerName: before.customerName,
              )
            : m,
      ),
    ),
  );
}

/// The name the cart of [tableId] shows its customer under: the till's own
/// row, else the tap that put them there, else the name the order took from
/// them. Null when the order names nobody (or nobody can say who).
String? cartCustomerName(WidgetRef ref, String? tableId) {
  final meta = ref.read(cartProvider(tableId)).meta;
  final id = meta.customerId;
  if (id == null) return null;
  String? held;
  try {
    held = ref.read(bridgeProvider).customerById(id: id)?.name;
  } on Object {
    held = null;
  }
  final tapped = ref
      .read(tapQueueProvider)
      .where((c) => c.id == id || tapMemberId(c) == id)
      .firstOrNull
      ?.name;
  final name = (held ?? tapped ?? meta.customerName)?.trim();
  return (name?.isEmpty ?? true) ? null : name;
}

/// Take the customer off the cart of [tableId], in one tap, with Undo.
///
/// Nothing of them stays: the core drops the id and the order name their
/// pick gave it, so the sale rung next names nobody (no points, no rewards,
/// no name on the receipt). A customer who came from a tap leaves the queue
/// too: otherwise its bar names them again and Next puts them straight back.
/// Undo puts both back as they were.
Future<void> removeCartCustomer(WidgetRef ref, String? tableId) async {
  final bridge = ref.read(bridgeProvider);
  final toast = ref.read(appToastProvider.notifier);
  final notifier = ref.read(cartProvider(tableId).notifier);
  final queue = ref.read(tapQueueProvider.notifier);
  if (ref.read(cartProvider(tableId)).meta.customerId == null) return;
  final name = cartCustomerName(ref, tableId);
  final removal = await notifier.removeCustomer();
  // Refused: the core said why, and nothing is said to have happened.
  if (removal == null || !removal.removed) return;
  MadarHaptics.impact();
  final before = removal.before;
  final tapped = removal.tapped;
  toast.show(
    name == null
        ? bridge.tr(key: 'customers.removed_nameless')
        : bridge
              .tr(key: 'customers.removed_from_order')
              .replaceAll('{name}', name),
    icon: 'person',
    actionLabel: bridge.tr(key: 'order.undo'),
    seconds: 6,
    // Back on THAT order only, and only while nobody else was put on it: a
    // sale charged, parked or emptied since is another order, and Undo then
    // does nothing (review A.1, S2).
    action: () => unawaited(() async {
      var back = false;
      await notifier.updateMeta((m) {
        if (!sameCartOrder(m, removal.after) || m.customerId != null) return m;
        back = true;
        return cartMetaWith(
          m,
          name: m.name.isEmpty ? before.name : m.name,
          customerId: before.customerId,
          customerName: before.customerName,
        );
      });
      if (back && tapped != null) queue.restore(tapped.at, tapped.customer);
    }()),
  );
}

/// The × that takes the customer off the order: a real 44/48 target, worded
/// for a screen reader and on a long press.
class RemoveCustomerButton extends ConsumerWidget {
  const RemoveCustomerButton({required this.tableId, super.key});

  final String? tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MadarGlyphTile(
    key: const ValueKey('cart.customer-remove'),
    glyph: MadarGlyph.close,
    semanticLabel: ref.bridge.tr(key: 'customers.remove_from_order'),
    onTap: () => unawaited(removeCartCustomer(ref, tableId)),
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
              // The customer on the order comes off in one tap.
              if (current != null) RemoveCustomerButton(tableId: tableId),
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
                    // Out of the queue; the one on the order comes off the
                    // order too (and says so, with Undo): leaving them on it
                    // kept a customer nobody could see was still there.
                    trailing: MadarGlyphTile(
                      glyph: MadarGlyph.close,
                      semanticLabel: bridge.tr(
                        key: c.id == onOrder
                            ? 'customers.remove_from_order'
                            : 'tap.queue_remove',
                      ),
                      onTap: c.id == onOrder
                          ? () {
                              unawaited(removeCartCustomer(ref, tableId));
                              MadarSheet.close<void>(context);
                            }
                          : () => ref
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
