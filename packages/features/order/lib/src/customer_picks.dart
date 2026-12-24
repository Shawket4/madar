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
        chargeOpenProvider,
        customerProfileProvider,
        showCustomerCard,
        showCustomerProfile,
        tapMemberId,
        tapQueueProvider;
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/phone_order.dart';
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
      doses: l.doses,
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

/// Whether Charge is up: the counter's cart is then what is being charged, so
/// another tab may not change it. The teller is told why, as on the locked
/// cart beside it.
bool cartHeldByCharge(WidgetRef ref) {
  if (!ref.read(chargeOpenProvider)) return false;
  ref
      .read(appToastProvider.notifier)
      .show(
        ref.read(bridgeProvider).tr(key: 'sell.cart_locked'),
        tone: ChipTone.warning,
        icon: 'exclamationmark.triangle',
      );
  return true;
}

/// Start (or carry on) the counter's order for [customer] from the Customers
/// tab, with [lines] on it. An order in hand for nobody yet is carried on
/// (the customer is put on it); an order in hand that is SOMEONE ELSE'S (their
/// customer's, or a caller's) is parked first, with whoever it is for, so it
/// waits on the strip instead of becoming this customer's.
///
/// While Charge is up nothing changes here ([cartHeldByCharge]).
Future<void> startOrderFor(
  WidgetRef ref,
  CustomerView customer, {
  List<ProfileLineView> lines = const [],
}) async {
  if (cartHeldByCharge(ref)) return;
  if (ref.read(phoneDraftProvider) != null) {
    // An order on its way still owns the cart, and words just typed for the
    // caller are not kept yet: neither may land on this customer's.
    await ref.read(phoneOrderProvider.notifier).settled();
    await ref.read(phoneDraftProvider.notifier).save();
  }
  final cart = ref.read(cartProvider(null).notifier);
  final theirs = ref.read(cartProvider(null)).meta.customerId;
  final caller = ref.read(phoneDraftProvider);
  final callersOwn =
      caller == null ||
      _withPhone(ref.read(bridgeProvider), caller.phone)?.id == customer.id;
  if (!callersOwn || (theirs != null && theirs != customer.id)) {
    if (!await cart.parkForNext()) return;
    // A caller with nothing ordered yet: there is no order to park, and their
    // address must not go on this customer's.
    if (!callersOwn && ref.read(phoneDraftProvider) != null) {
      await ref.read(phoneDraftProvider.notifier).remove();
    }
  }
  await switchTappedCustomer(ref, null, customer);
  if (lines.isNotEmpty) await addProfileLines(ref, null, lines);
}

CustomerView? _withPhone(MadarBridge bridge, String phone) {
  try {
    return bridge.customerWithPhone(phone: phone);
  } on MadarError {
    return null;
  }
}

CustomerView? _held(MadarBridge bridge, String id) {
  try {
    return bridge.customerById(id: id);
  } on Object {
    return null;
  }
}

/// The customer on the order, their standing and their usual, at the top of
/// the cart, with the one-tap × that takes them off (2026-12-13). Shown for
/// ANYONE the order names: someone this till has no profile for (a tap from
/// a customer who joined a minute ago, a customer added offline) still shows,
/// by the name the order knows them by, so nobody is on a sale unseen.
/// Nothing when the order names nobody.
class CustomerPicksBar extends ConsumerWidget {
  const CustomerPicksBar({required this.tableId, super.key});

  final String? tableId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meta = ref.watch(cartProvider(tableId).select((c) => c.meta));
    final customerId = meta.customerId;
    if (customerId == null) return const SizedBox.shrink();
    final p = ref.watch(customerProfileProvider(customerId)).value;
    final bridge = ref.bridge;
    final colors = context.madarColors;
    // The tap queue's bar already names whoever is on the order (and has
    // their ×).
    final named = ref.watch(
      tapQueueProvider.select(
        (q) => q.any((c) => c.id == customerId || tapMemberId(c) == customerId),
      ),
    );
    final usual = p?.usual;
    final canAdd = usual != null && usual.available;
    Future<void> add(List<ProfileLineView> lines) =>
        addProfileLines(ref, tableId, lines);
    // Named by the tap queue's bar already: the profile stays one tap away
    // (a tapped customer's usual and favourites, review U1 S12).
    final viewOnly = named && !canAdd;
    if (p == null && named) return const SizedBox.shrink();
    // The till's own row for them (with their balance in words, when the
    // feed carries one), else the profile's.
    final held = _held(bridge, customerId) ?? p?.row.customer;
    final name =
        held?.name ??
        meta.customerName ??
        bridge.tr(key: 'customers.card_title');
    return Material(
      color: colors.brand.withValues(alpha: Opacities.press),
      child: InkWell(
        key: const ValueKey('cart.customer-picks'),
        onTap: switch ((p, held)) {
          (_?, _) => () => unawaited(
            showCustomerProfile(context, customerId, onAddLines: add),
          ),
          (null, final c?) => () => unawaited(
            showCustomerCard(context, c, onAddLines: add),
          ),
          _ => null,
        },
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
                    // The name first; the standing after it.
                    Expanded(
                      child: Row(
                        spacing: Space.sm,
                        children: [
                          Flexible(
                            child: MadarClippedText(
                              name,
                              key: const ValueKey('cart.customer-name'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MadarType.title.copyWith(
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          if (p != null)
                            CustomerTierTag(
                              tier: p.row.tier,
                              label: p.row.tierLabel,
                            ),
                        ],
                      ),
                    ),
                    if (p != null || held != null)
                      MadarGlyphIcon(
                        MadarGlyph.chevronForward,
                        size: IconSize.xs,
                        color: colors.brand,
                        semanticLabel: bridge.tr(key: 'customers.view_profile'),
                      ),
                    RemoveCustomerButton(tableId: tableId),
                  ],
                ),
              // A member's balance in their programme's words, where the feed
              // carries it: the first thing they ask, on its own line so it
              // is never squeezed out by the name.
              if (!kEdition && !named && held?.balanceLabel != null)
                Row(
                  key: const ValueKey('cart.customer-balance'),
                  spacing: Space.sm,
                  children: [
                    MadarGlyphIcon(
                      MadarGlyph.bookmark,
                      size: IconSize.xs,
                      color: colors.brand,
                      filled: true,
                    ),
                    Expanded(
                      child: MadarClippedText(
                        bridge
                            .tr(key: 'customers.member_balance')
                            .replaceAll('{balance}', held!.balanceLabel!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.bodySm.copyWith(
                          color: colors.brand,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
