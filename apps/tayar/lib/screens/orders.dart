import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/data/models.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

/// Going online, the order on offer, and the orders in hand.
class OrdersTab extends ConsumerWidget {
  const OrdersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rider = ref.watch(riderProvider);
    final active = rider.active;
    return TayarPage(
      children: [
        if (!rider.connected)
          NoticeBanner(
            text: context.tr('error.noConnection'),
            icon: 'wifi.slash',
          ),
        for (final o in rider.offers) OfferCard(o, key: ValueKey(o.id)),
        _Availability(online: rider.online),
        if (active.isNotEmpty) ...[
          MadarSectionHeader(text: context.tr('orders.mine')),
          for (final o in active) _ActiveCard(o, key: ValueKey(o.id)),
        ] else if (rider.offers.isEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: Space.xxl),
            child: EmptyState(
              icon: 'bicycle',
              title: context.tr(
                rider.online ? 'orders.waiting' : 'orders.none',
              ),
              message: context.tr(
                rider.online ? 'orders.waiting_help' : 'online.off_help',
              ),
            ),
          ),
      ],
    );
  }
}

class _Availability extends ConsumerWidget {
  const _Availability({required this.online});

  final bool online;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return MadarCard(
      child: Row(
        spacing: Space.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr(online ? 'online.on' : 'online.off'),
                  style: MadarType.title,
                ),
                Text(
                  context.tr(online ? 'online.on_help' : 'online.off_help'),
                  style: MadarType.bodySm.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
          // Its own stop for a screen reader, not part of the card's words.
          Semantics(
            container: true,
            child: MadarButton(
              key: const ValueKey('online'),
              label: context.tr(online ? 'online.stop' : 'online.start'),
              size: MadarButtonSize.compact,
              variant: online
                  ? MadarButtonVariant.outline
                  : MadarButtonVariant.primary,
              loading: ref.watch(actionsProvider).contains('online'),
              onTap: () => unawaited(
                ref.act(context, 'online', (b) => b.setOnline(online: !online)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// An order on offer: where from, where to, what to collect, and how long is
/// left to answer. No name or phone until it is accepted.
class OfferCard extends ConsumerWidget {
  const OfferCard(this.order, {super.key});

  final RiderOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final busy = ref.watch(actionsProvider);
    final accept = 'accept.${order.id}';
    final decline = 'decline.${order.id}';
    return MadarCard.column(
      selected: true,
      children: [
        Row(
          spacing: Space.sm,
          children: [
            Expanded(
              child: Text(context.tr('offer.title'), style: MadarType.h3),
            ),
            if (order.distanceMeters case final meters?)
              Text(
                distance(context, meters),
                style: MadarType.body.copyWith(color: c.textSecondary),
              ),
          ],
        ),
        _Countdown(order),
        RouteStops(order: order),
        const MadarHairline(light: true),
        CollectLine(order: order),
        if (order.pay case final pay?)
          MadarSummaryLine(
            label: context.tr('order.pay'),
            minor: pay,
            currency: currency,
          ),
        Row(
          spacing: Space.md,
          children: [
            Expanded(
              child: MadarButton(
                label: context.tr('offer.decline'),
                variant: MadarButtonVariant.outline,
                loading: busy.contains(decline),
                enabled: !busy.contains(accept),
                onTap: () => unawaited(
                  ref.act(context, decline, (b) => b.decline(order.id)),
                ),
              ),
            ),
            Expanded(
              child: MadarButton(
                label: context.tr('offer.accept'),
                loading: busy.contains(accept),
                enabled: !busy.contains(decline),
                onTap: () => unawaited(
                  ref.act(context, accept, (b) => b.accept(order.id)),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Countdown extends ConsumerWidget {
  const _Countdown(this.order);

  final RiderOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final now =
        ref.watch(tickProvider).value ?? ref.read(backendProvider).now();
    final left = order.offerEndsAt!.difference(now);
    final seconds = left.isNegative ? 0 : left.inSeconds;
    final low = seconds <= 10;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        LinearProgressIndicator(
          value: (seconds / ref.read(backendProvider).offerLasts.inSeconds)
              .clamp(0, 1),
          minHeight: 6,
          borderRadius: BorderRadius.circular(Radii.pill),
          color: low ? c.danger : c.accent,
          backgroundColor: c.surfaceAlt,
        ),
        Text(
          context.tr('offer.left', {'seconds': MadarFormat.ltr('$seconds')}),
          style: MadarType.bodySm.copyWith(
            color: low ? c.danger : c.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard(this.order, {super.key});

  final RiderOrder order;

  @override
  Widget build(BuildContext context) => MadarCard.column(
    onTap: () => unawaited(context.push('/order/${order.id}')),
    children: [
      Row(
        spacing: Space.sm,
        children: [
          Expanded(
            child: Text(
              context.tr('order.title', {'ref': MadarFormat.ltr(order.ref)}),
              style: MadarType.title,
            ),
          ),
          MadarStatusPill(stageStatus(context, order)),
        ],
      ),
      RouteStops(order: order, full: true),
      const MadarHairline(light: true),
      CollectLine(order: order),
    ],
  );
}
