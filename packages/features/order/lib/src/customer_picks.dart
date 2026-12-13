/// The customer on the order, and what they usually have, in the cart.
///
/// When the order in hand names a customer the core knows something about,
/// [CustomerPicksBar] sits at the top of the cart: who it is for, their
/// standing (colour-coded), and their usual with a one-tap Add. Tapping the
/// bar opens their whole profile (customer_profile.dart in feature_checkout),
/// where a favourite or the last order is one tap away too. Everything is the
/// core's local read; nothing here waits on the network.
///
/// [addProfileLines] and [startOrderFor] are the two ways a profile puts
/// lines on a sale: onto this cart, or onto the counter's cart from the
/// Customers tab.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show
        CustomerTierTag,
        customerProfileProvider,
        showCustomerProfile,
        tapQueueProvider;
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/tap_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Put [lines] on the cart of [tableId], each as it was ordered (size,
/// add-ons, how many), and say so. Lines the menu no longer sells are left
/// out by the core's view already (`available`).
Future<void> addProfileLines(
  WidgetRef ref,
  String? tableId,
  List<ProfileLineView> lines,
) async {
  final notifier = ref.read(cartProvider(tableId).notifier);
  var added = 0;
  for (final l in lines.where((l) => l.available)) {
    final ok = await notifier.addConfigured(
      itemId: l.itemId,
      addons: l.addons,
      optionalIds: l.optionalFieldIds,
      qty: l.qty,
      sizeLabel: l.sizeLabel,
    );
    if (ok) added += 1;
  }
  if (added == 0) return;
  final bridge = ref.read(bridgeProvider);
  ref
      .read(appToastProvider.notifier)
      .show(
        bridge.tr(key: 'customers.added'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
}

/// Start (or carry on) the counter's order for [customer] from the Customers
/// tab, with [lines] on it. An order in hand for nobody yet is carried on
/// (the customer is put on it); an order in hand that is SOMEONE ELSE'S is
/// parked first, with its customer, so it waits on the strip instead of
/// becoming this customer's.
Future<void> startOrderFor(
  WidgetRef ref,
  CustomerView customer, {
  List<ProfileLineView> lines = const [],
}) async {
  final inHand = ref.read(cartProvider(null));
  final theirs = inHand.meta.customerId;
  if (inHand.lines.isNotEmpty && theirs != null && theirs != customer.id) {
    await ref.read(cartProvider(null).notifier).hold();
    // The park may not have happened: refused, or another park or resume
    // was already running (the hold joins it and parks nothing). The order
    // in hand is then still the other customer's — its lines must never
    // become this customer's.
    final after = ref.read(cartProvider(null));
    if (after.lines.isNotEmpty && after.meta.customerId == theirs) {
      final bridge = ref.read(bridgeProvider);
      final name = inHand.meta.name.trim();
      ref
          .read(appToastProvider.notifier)
          .show(
            bridge
                .tr(key: 'customers.park_first')
                .replaceAll(
                  '{name}',
                  name.isEmpty ? bridge.tr(key: 'drafts.this_order') : name,
                ),
            tone: ChipTone.warning,
            icon: 'exclamationmark.circle',
            seconds: 6,
          );
      return;
    }
  }
  await switchTappedCustomer(ref, null, customer);
  if (lines.isNotEmpty) await addProfileLines(ref, null, lines);
}

/// The customer on the order and their usual, at the top of the cart.
/// Nothing when the order names nobody, or someone this till has no profile
/// for.
class CustomerPicksBar extends ConsumerWidget {
  const CustomerPicksBar({required this.tableId, super.key});

  final String? tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customerId = ref.watch(
      cartProvider(tableId).select((c) => c.meta.customerId),
    );
    if (customerId == null) return const SizedBox.shrink();
    final p = ref.watch(customerProfileProvider(customerId)).value;
    if (p == null) return const SizedBox.shrink();
    final bridge = ref.bridge;
    final colors = context.madarColors;
    // The tap queue's bar already names whoever is on the order.
    final named = ref.watch(
      tapQueueProvider.select((q) => q.any((c) => c.id == customerId)),
    );
    final usual = p.usual;
    final canAdd = usual != null && usual.available;
    Future<void> add(List<ProfileLineView> lines) =>
        addProfileLines(ref, tableId, lines);
    // Named by the tap queue's bar already: the profile stays one tap away
    // (a tapped customer's usual and favourites, review U1 S12).
    final viewOnly = named && !canAdd;
    return Material(
      color: colors.brand.withValues(alpha: Opacities.press),
      child: InkWell(
        key: const ValueKey('cart.customer-picks'),
        onTap: () => unawaited(
          showCustomerProfile(context, customerId, onAddLines: add),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.lg,
            Space.sm,
            Space.sm,
            Space.sm,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: [
              if (viewOnly)
                Row(
                  spacing: Space.sm,
                  children: [
                    MadarGlyphIcon(
                      MadarGlyph.user,
                      size: IconSize.xs,
                      color: colors.brand,
                    ),
                    Expanded(
                      child: MadarClippedText(
                        bridge.tr(key: 'customers.view_profile'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.bodySm.copyWith(
                          color: colors.brand,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    MadarGlyphIcon(
                      MadarGlyph.chevronForward,
                      size: IconSize.xs,
                      color: colors.brand,
                    ),
                  ],
                ),
              if (!named)
                Row(
                  spacing: Space.sm,
                  children: [
                    MadarGlyphIcon(
                      MadarGlyph.user,
                      size: IconSize.sm,
                      color: colors.brand,
                    ),
                    Flexible(
                      child: MadarClippedText(
                        p.row.customer.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.title.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    CustomerTierTag(tier: p.row.tier, label: p.row.tierLabel),
                    const Spacer(),
                    MadarGlyphIcon(
                      MadarGlyph.chevronForward,
                      size: IconSize.xs,
                      color: colors.brand,
                      semanticLabel: bridge.tr(key: 'customers.view_profile'),
                    ),
                  ],
                ),
              if (canAdd)
                Row(
                  spacing: Space.sm,
                  children: [
                    MadarGlyphIcon(
                      MadarGlyph.star,
                      size: IconSize.xs,
                      color: colors.brand,
                      filled: true,
                    ),
                    Expanded(
                      child: MadarClippedText(
                        bridge
                            .tr(key: 'customers.usually')
                            .replaceAll(
                              '{usual}',
                              [
                                usual.name,
                                if (usual.words.isNotEmpty) usual.words,
                              ].join(' · '),
                            ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.bodySm.copyWith(
                          color: colors.brand,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    MadarButton(
                      key: const ValueKey('cart.add-usual'),
                      label: bridge.tr(key: 'customers.add'),
                      glyph: MadarGlyph.plus,
                      size: MadarButtonSize.compact,
                      onTap: () => unawaited(add([usual])),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
