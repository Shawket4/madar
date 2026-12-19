import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:tayar/data/models.dart';
import 'package:tayar/map.dart';
import 'package:tayar/state/providers.dart';
import 'package:tayar/way.dart';
import 'package:tayar/widgets.dart';
import 'package:tayar/words.dart';

bool _toCustomer(RiderOrder o) => o.stage == RideStage.pickedUp;

List<MapStop> _stops(RiderOrder o) => [
  (
    icon: 'storefront',
    at: LatLng(o.branch.lat, o.branch.lng),
    heading: !_toCustomer(o),
  ),
  (icon: 'house', at: LatLng(o.drop.lat, o.drop.lng), heading: _toCustomer(o)),
];

/// The two stops at a glance; a tap opens the map whole. Nothing without a
/// Google Maps key.
class OrderMapCard extends ConsumerWidget {
  const OrderMapCard(this.order, {super.key});

  final RiderOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final map = ref.watch(mapViewProvider);
    if (map == null) return const SizedBox.shrink();
    return Semantics(
      button: true,
      label: context.tr('map.open'),
      excludeSemantics: true,
      onTap: () => _open(context),
      child: MadarCard(
        flush: true,
        clip: true,
        child: SizedBox(
          height: 200,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(child: map(_stops(order))),
              // The land is the page's own colour, so the card keeps its edge.
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: context.madarColors.border),
                    borderRadius: BorderRadius.circular(Radii.card),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _open(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context) => unawaited(
    context.push<void>(_mapOf(order, toCustomer: _toCustomer(order))),
  );
}

String _mapOf(RiderOrder o, {required bool toCustomer}) =>
    '/order/${o.id}/map/${toCustomer ? 'customer' : 'branch'}';

Uri _link(RiderOrder o, {required bool toCustomer}) => toCustomer
    ? directionsLink(o.drop.lat, o.drop.lng)
    : directionsLink(o.branch.lat, o.branch.lng);

extension Directions on WidgetRef {
  /// The way on Tayar's own map; Google Maps when this build has none.
  Future<void> directions(
    BuildContext context,
    RiderOrder order, {
    required bool toCustomer,
  }) async {
    if (read(mapViewProvider) == null) {
      return open(context, _link(order, toCustomer: toCustomer));
    }
    await context.push<void>(_mapOf(order, toCustomer: toCustomer));
  }
}

/// The map whole: the road to one stop, and the rider moving along it.
class OrderMapScreen extends ConsumerWidget {
  const OrderMapScreen(this.id, {required this.toCustomer, super.key});

  final String id;
  final bool toCustomer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = ref.watch(riderProvider.select((s) => s.order(id)));
    final map = ref.watch(mapViewProvider);
    void back() => context.canPop() ? context.pop() : context.go('/order/$id');
    // A ride that is over keeps no customer on the map.
    if (order == null || !order.stage.isActive || map == null) {
      return MadarPageScaffold(
        title: context.tr('order.directions'),
        onBack: back,
        body: EmptyState(
          icon: 'mappin.and.ellipse',
          title: context.tr('order.gone'),
          actionLabel: context.tr('back'),
          onAction: back,
        ),
      );
    }
    final b = order.branch;
    final d = order.drop;
    final stop = (
      icon: toCustomer ? 'house' : 'storefront',
      at: toCustomer ? LatLng(d.lat, d.lng) : LatLng(b.lat, b.lng),
      heading: true,
    );
    final way = ref.watch(wayProvider(stop.at));
    final following = ref.watch(followProvider);
    return MadarPageScaffold(
      title: toCustomer ? d.customer.on(context) : b.org.name.on(context),
      subtitle: (toCustomer ? d.address : b.address).on(context),
      onBack: back,
      width: MadarContentWidth.form,
      bodyInset: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: Space.md),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  onPointerDown: (_) =>
                      ref.read(followProvider.notifier).follow(on: false),
                  child: map([stop], interactive: true, way: way),
                ),
                if (!following && way.rider != null)
                  PositionedDirectional(
                    end: Space.md,
                    bottom: Space.md,
                    child: MadarButton(
                      label: context.tr('nav.recentre'),
                      icon: 'locate-fixed',
                      variant: MadarButtonVariant.secondary,
                      onTap: () =>
                          ref.read(followProvider.notifier).follow(on: true),
                    ),
                  ),
              ],
            ),
          ),
          BottomAction(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                _Left(way),
                if (way.arrived)
                  MadarButton(
                    label: context.tr('nav.back_to_order'),
                    onTap: back,
                  )
                else ...[
                  if (way.problem == WayProblem.locationBlocked)
                    MadarButton(
                      label: context.tr('nav.settings'),
                      onTap: () =>
                          unawaited(ref.read(openPhoneSettingsProvider)()),
                    )
                  else if (way.problem != null)
                    MadarButton(
                      label: context.tr('nav.retry'),
                      onTap: ref.read(wayProvider(stop.at).notifier).retry,
                    ),
                  MadarButton(
                    label: context.tr('nav.google_maps'),
                    icon: 'navigation',
                    variant: MadarButtonVariant.secondary,
                    onTap: () => unawaited(
                      ref.open(context, _link(order, toCustomer: toCustomer)),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Minutes, distance and arrival time; or why there are none.
class _Left extends ConsumerWidget {
  const _Left(this.way);

  final Way way;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final left = way.left;
    final credit = way.onRoad ? ref.watch(roadsCreditProvider) : null;
    final km = left == null ? '' : distance(context, left.meters.round());
    final time = left?.time;
    String? more;
    final String say;
    if (way.problem case final problem?) {
      say = context.tr('nav.${problem.name}');
    } else if (way.arrived) {
      say = context.tr('nav.arrived');
    } else if (left == null) {
      say = context.tr('nav.starting');
    } else if (time == null) {
      say = km;
      more = context.tr('nav.straight');
    } else {
      final at = ref.read(backendProvider).now().add(time);
      final clock = MadarFormat.clock(at.hour, at.minute, locale: context.lang);
      say = context.tr('nav.min', {
        'n': MadarFormat.ltr('${(time.inSeconds / 60).ceil().clamp(1, 999)}'),
      });
      more =
          '$km · '
          '${context.tr('nav.arrive_at', {'time': MadarFormat.isolate(clock)})}';
    }
    return Semantics(
      liveRegion: way.problem != null || way.arrived,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(say, style: way.problem == null ? MadarType.h2 : MadarType.body),
          if (more != null)
            Text(
              more,
              style: MadarType.body.copyWith(
                color: context.madarColors.textSecondary,
              ),
            ),
          if (credit != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: Space.xs),
              child: Text(
                credit,
                textDirection: TextDirection.ltr,
                style: MadarType.labelSm.copyWith(
                  color: context.madarColors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
