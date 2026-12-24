import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/live_map.dart';
import 'package:tayar/map/map_files.dart';
import 'package:tayar/map/map_parts.dart';
import 'package:tayar/map/ride.dart';
import 'package:tayar/map/whereabouts.dart';
import 'package:tayar/platform/links.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/widgets/widgets.dart';

/// The way to one door, and under it what matters there: how far, how much to
/// take, a call, and Google Maps for who wants it.
class MapScreen extends ConsumerWidget {
  const MapScreen(this.orderId, {super.key});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stop = ref.watch(stopProvider(orderId));
    void back() =>
        context.canPop() ? context.pop() : context.go('/orders/$orderId');
    if (stop == null) {
      return MadarPageScaffold(
        body: EmptyState(
          icon: 'bicycle',
          title: ref.tr('tayar.map.gone'),
          actionLabel: ref.tr('tayar.map.back'),
          onAction: () => context.go('/orders'),
        ),
      );
    }
    final goal = ref.watch(goalProvider(orderId));
    final files = ref.watch(mapFilesProvider);
    final map = files.value;
    final drawn = map != null && goal != null && map.holds(goal.spot);
    final flat = lying(context);
    final view = Stack(
      fit: StackFit.expand,
      children: [
        if (drawn)
          LiveMap(orderId, files: map)
        else if (!files.isLoading || goal == null)
          _NoMap(hasMap: map != null, hasGoal: goal != null),
        PositionedDirectional(
          top: 0,
          start: 0,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsetsDirectional.all(Space.md),
              child: OnMap(
                child: MadarGlyphTile(
                  glyph: MadarGlyph.chevronBack,
                  background: context.madarColors.surface,
                  size: MadarButtonSize.tool,
                  semanticLabel: ref.tr('tayar.map.back'),
                  onTap: back,
                ),
              ),
            ),
          ),
        ),
        // Upright, the panel keeps the phone's own bar off them.
        if (drawn) SafeArea(top: false, bottom: flat, child: _Views(orderId)),
      ],
    );
    final panel = _Panel(stop, goal: goal, drawn: drawn, onBack: back);
    return ClockInk(
      onInk: false,
      foot: context.madarColors.surface,
      child: MadarPageScaffold(
        safeTop: false,
        body: flat
            ? Row(
                children: [
                  Expanded(child: view),
                  ColoredBox(
                    color: context.madarColors.surface,
                    child: SizedBox(
                      width: 340,
                      child: SafeArea(
                        child: Center(
                          child: SingleChildScrollView(child: panel),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: view),
                  panel,
                ],
              ),
      ),
    );
  }
}

/// The whole way, or the rider again; and whose streets these are.
class _Views extends ConsumerWidget {
  const _Views(this.orderId);

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final view = ref.watch(mapViewProvider);
    final seen = ref.watch(rideProvider(orderId).select((r) => r.here != null));
    final change = ref.read(mapViewProvider.notifier);
    return Align(
      alignment: AlignmentDirectional.bottomEnd,
      child: Padding(
        padding: const EdgeInsetsDirectional.all(Space.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const MapCredit(),
            const Spacer(),
            if (seen)
              switch (view) {
                MapView.follow => OnMap(
                  child: MadarGlyphTile(
                    icon: 'route',
                    background: c.surface,
                    size: MadarButtonSize.regular,
                    semanticLabel: ref.tr('tayar.map.whole'),
                    onTap: change.whole,
                  ),
                ),
                MapView.whole || MapView.free => MadarButton(
                  label: ref.tr('tayar.map.follow'),
                  icon: 'locate-fixed',
                  onTap: change.follow,
                ),
              },
          ],
        ),
      ),
    );
  }
}

/// Where the map would be, and why it is not.
class _NoMap extends ConsumerWidget {
  const _NoMap({required this.hasMap, required this.hasGoal});

  final bool hasMap;
  final bool hasGoal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (words, act) = switch ((hasGoal, hasMap)) {
      (false, _) => ('tayar.map.no_point', null),
      (_, true) => ('tayar.map.outside', null),
      _ => ('tayar.map.none', 'tayar.map.get'),
    };
    final getting = ref.watch(mapFetchProvider);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.lg,
            children: [
              MadarIcon(
                'map-pin',
                size: 48,
                tint: context.madarColors.textSecondary,
              ),
              Text(
                ref.tr(words),
                textAlign: TextAlign.center,
                style: Faces.line.copyWith(
                  color: context.madarColors.textPrimary,
                ),
              ),
              if (getting.hasError)
                Text(
                  '${getting.error}',
                  textAlign: TextAlign.center,
                  style: MadarType.body.copyWith(
                    color: context.madarColors.danger,
                  ),
                ),
              if (act != null)
                MadarButton(
                  label: ref.tr(getting.isLoading ? 'tayar.map.getting' : act),
                  loading: getting.isLoading,
                  variant: MadarButtonVariant.secondary,
                  onTap: ref.read(mapFetchProvider.notifier).fetch,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How far it is: "850 m", "1.4 km".
String distanceOf(Words t, double meters) {
  final km = meters / 1000;
  return meters < 995
      ? t('tayar.unit.m', {'n': MadarFormat.ltr('${(km * 100).round() * 10}')})
      : t('tayar.unit.km', {
          'n': MadarFormat.ltr(km.toStringAsFixed(km < 9.95 ? 1 : 0)),
        });
}

/// Under the map.
class _Panel extends ConsumerWidget {
  const _Panel(
    this.stop, {
    required this.goal,
    required this.drawn,
    required this.onBack,
  });

  final Stop stop;
  final Goal? goal;

  /// The map is up: then there is a ride to tell of.
  final bool drawn;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final back = goesBack(stop);
    final ride = drawn ? ref.watch(rideProvider(stop.id)) : const Ride();
    final left = ride.left;
    final trouble = drawn ? _troubleOf(ride) : null;
    final address = back ? null : stop.address;
    final phone = back ? null : stop.phone;
    final call = phone == null
        ? null
        : MadarButton(
            key: const ValueKey('call'),
            label: ref.tr('tayar.order.call'),
            icon: 'phone',
            // One ink button on the screen: the one to press next.
            variant: ride.there || trouble?.button != null
                ? MadarButtonVariant.secondary
                : MadarButtonVariant.primary,
            onTap: () => unawaited(ref.open(callLink(phone))),
          );
    final google = switch (goal) {
      (:final spot, shop: _) => googleWay(spot.$1, spot.$2),
      null when address != null => googleSearch(address),
      null => null,
    };
    final onwards = ride.there
        ? MadarButton(label: ref.tr('tayar.map.back'), onTap: onBack)
        : google == null
        ? null
        : MadarButton(
            key: const ValueKey('google'),
            label: ref.tr('tayar.map.google'),
            variant: MadarButtonVariant.secondary,
            onTap: () => unawaited(ref.open(google)),
          );
    return ThumbBar(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          LayoutBuilder(
            builder: (context, box) => Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: Space.md,
              children: [
                Expanded(
                  child: ride.there
                      ? Text(
                          ref.tr('tayar.map.arrived'),
                          style: MadarType.h1.copyWith(color: c.textPrimary),
                        )
                      : left == null || ride.beyond != null
                      ? Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: BagNumber(stop.number),
                        )
                      : Amount(
                          distanceOf(ref.watch(wordsProvider), left),
                          size: 40,
                        ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth * .6),
                  child: stop.state == StopState.toDo
                      ? _Take(stop)
                      : _Done(stop),
                ),
              ],
            ),
          ),
          if (trouble != null)
            _Says(trouble, act: ref.read(rideProvider(stop.id).notifier)),
          if (back ? ref.tr('tayar.order.bring_back') : address
              case final where?)
            MadarClippedText(
              where,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Faces.line.copyWith(color: c.textPrimary),
            ),
          if (call != null && onwards != null)
            ButtonPair(main: onwards, other: call)
          else
            ?call ?? onwards,
        ],
      ),
    );
  }
}

/// How it ended: cancelled, or what was said at the door. There is nothing to
/// take any more.
class _Done extends ConsumerWidget {
  const _Done(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final words = ref.watch(wordsProvider);
    return Text(
      stop.state == StopState.cancelled
          ? words('tayar.order.cancelled')
          : wordOf(words, stop),
      textAlign: TextAlign.end,
      style: MadarType.h2.copyWith(
        height: 1.2,
        letterSpacing: 0,
        color: stop.state == StopState.delivered ? c.success : c.danger,
      ),
    );
  }
}

/// What to take at the door.
class _Take extends ConsumerWidget {
  const _Take(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (stop.paid) return const PaidMark();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          ref.tr('tayar.order.collect'),
          style: MadarType.body.copyWith(
            color: context.madarColors.textSecondary,
          ),
        ),
        Amount(stop.collectLabel),
      ],
    );
  }
}

/// What stands between the rider and the way: the words, and the button that
/// puts it right when there is one.
typedef _Trouble = ({
  String words,
  double? meters,
  String? why,
  String? button,
  bool ask,
});

_Trouble? _troubleOf(Ride ride) => switch (ride) {
  Ride(blind: Blind.off) => (
    words: 'tayar.map.location_off',
    meters: null,
    why: null,
    button: 'tayar.map.turn_on',
    ask: false,
  ),
  Ride(blind: Blind.denied) => (
    words: 'tayar.map.denied',
    meters: null,
    why: 'tayar.map.location_why',
    button: 'tayar.map.allow',
    ask: true,
  ),
  Ride(blind: Blind.blocked) => (
    words: 'tayar.map.blocked',
    meters: null,
    why: 'tayar.map.location_why',
    button: 'tayar.map.settings',
    ask: false,
  ),
  Ride(blind: Blind.rough) => (
    words: 'tayar.map.rough',
    meters: null,
    why: null,
    button: 'tayar.map.settings',
    ask: false,
  ),
  Ride(blind: Blind.noFix) => _only('tayar.map.no_fix'),
  Ride(there: true) => null,
  Ride(:final beyond?) => _only('tayar.map.road_ends', beyond),
  Ride(here: null) => _only('tayar.map.finding_you'),
  Ride(noRoad: (lost: true, words: _)) => _only('tayar.map.no_signal'),
  Ride(noRoad: != null) => _only('tayar.map.no_road'),
  Ride(road: null) => _only('tayar.map.finding_road'),
  _ => null,
};

_Trouble _only(String words, [double? meters]) =>
    (words: words, meters: meters, why: null, button: null, ask: false);

class _Says extends ConsumerWidget {
  const _Says(this.trouble, {required this.act});

  final _Trouble trouble;
  final RideNotifier act;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Semantics(
    liveRegion: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          ref.tr(trouble.words, {
            if (trouble.meters case final far?)
              'distance': distanceOf(ref.watch(wordsProvider), far),
          }),
          style: Faces.line.copyWith(color: context.madarColors.warning),
        ),
        if (trouble.why case final why?)
          Text(
            ref.tr(why),
            style: MadarType.body.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
        if (trouble.button case final button?)
          MadarButton(
            label: ref.tr(button),
            size: MadarButtonSize.tool,
            onTap: trouble.ask ? act.retry : act.mend,
          ),
      ],
    ),
  );
}
