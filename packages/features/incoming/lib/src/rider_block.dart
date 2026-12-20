/// Who carries a delivery order: the block on the order's details, and the
/// picker behind it. The teller offers it to a rider; the rider answers on
/// their own phone (Tayar). Declined or no answer: pick again.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_incoming/src/rides_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The statuses an order may be given to a rider in (accepted, not finished).
const Set<String> kRiderStatuses = {
  'confirmed',
  'preparing',
  'ready',
  'out_for_delivery',
};

/// "Hassan · On the way to the customer"; null when nobody has it.
String? rideLabel(MadarBridge bridge, RideView? ride) => ride == null
    ? null
    : '${ride.riderName} · ${bridge.tr(key: 'rider.status.${ride.status}')}';

MadarTone _toneOf(String status) => switch (status) {
  'delivered' => MadarTone.success,
  'declined' || 'expired' || 'returning' || 'returned' => MadarTone.warning,
  _ => MadarTone.accent,
};

class RiderBlock extends ConsumerWidget {
  const RiderBlock({required this.order, super.key});

  final DeliveryOrderView order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final o = order;
    if (o.channel == 'pickup' || !kRiderStatuses.contains(o.status)) {
      return const SizedBox.shrink();
    }
    final ride = ref.watch(ridesProvider.select((s) => s.rides[o.id]));
    final may = bridge.can(cap: Cap.deliveryOrdersAssign);
    if (ride == null && !may) return const SizedBox.shrink();
    final busy = ref.watch(ridesProvider.select((s) => s.busy.contains(o.id)));
    final error = ref.watch(ridesProvider.select((s) => s.error));
    final colors = context.madarColors;
    final live = ride?.isLive ?? false;
    return MadarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          MadarSectionHeader(text: bridge.tr(key: 'rider.title')),
          if (ride != null) ...[
            Text(
              '${ride.riderName} · ${MadarFormat.ltr(ride.riderPhone)}',
              style: MadarType.body.copyWith(color: colors.textPrimary),
            ),
            MadarStatusPill(
              MadarStatus(
                bridge.tr(key: 'rider.status.${ride.status}'),
                tone: _toneOf(ride.status),
              ),
            ),
            if (ride.failReason case final why?)
              Text(
                bridge.tr(key: 'rider.fail.$why'),
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
          ],
          if (error != null)
            NoticeBanner(
              text: error.of(bridge),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
              onTap: ref.read(ridesProvider.notifier).clearError,
            ),
          if (may && !live)
            MadarButton(
              key: const ValueKey('rider-pick'),
              label: bridge.tr(
                key: ride == null ? 'rider.pick' : 'rider.pick_another',
              ),
              glyph: MadarGlyph.bike,
              variant: MadarButtonVariant.secondary,
              loading: busy,
              onTap: () => unawaited(_pick(context, ref)),
            ),
          if (may && (ride?.canTakeBack ?? false))
            MadarButton(
              key: const ValueKey('rider-take-back'),
              label: bridge.tr(key: 'rider.take_back'),
              variant: MadarButtonVariant.ghost,
              loading: busy,
              onTap: () => unawaited(
                ref.read(ridesProvider.notifier).takeBack(o.id),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final rides = ref.read(ridesProvider.notifier)..clearError();
    final rider = await showMadarSheet<String>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => const RiderPickerSheet(),
    );
    if (rider != null) await rides.assign(order.id, rider);
  }
}

/// The branch's riders, online first. An offline one is shown, so the teller
/// sees why nobody can take it, and cannot be picked.
class RiderPickerSheet extends ConsumerWidget {
  const RiderPickerSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final riders = ref.watch(availableRidersProvider);
    return Padding(
      padding: const EdgeInsetsDirectional.all(Space.card),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            bridge.tr(key: 'rider.pick'),
            style: MadarType.h2.copyWith(color: colors.textPrimary),
          ),
          riders.when(
            loading: () => const SkeletonBlock(height: Metrics.chipHeight),
            error: (e, _) => NoticeBanner(
              text: e is MadarError
                  ? UiText.error(e).of(bridge)
                  : bridge.tr(key: 'history.retry'),
              tone: ChipTone.danger,
              icon: 'exclamationmark.circle',
              onTap: () => ref.invalidate(availableRidersProvider),
            ),
            data: (riders) => riders.isEmpty
                ? NoticeBanner(text: bridge.tr(key: 'rider.none'))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final r in riders)
                        Opacity(
                          opacity: r.online ? 1 : 0.5,
                          child: MadarRow(
                            key: ValueKey('rider-${r.id}'),
                            title: r.name,
                            subtitle: [
                              bridge.tr(
                                key: r.online
                                    ? 'rider.online'
                                    : 'rider.offline',
                              ),
                              if (r.carrying > 0)
                                bridge
                                    .tr(key: 'rider.carrying')
                                    .replaceAll('{count}', '${r.carrying}'),
                              MadarFormat.ltr(r.phone),
                            ].join(' · '),
                            glyph: MadarGlyph.bike,
                            chevron: false,
                            onTap: r.online
                                ? () => Navigator.of(context).maybePop(r.id)
                                : null,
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
