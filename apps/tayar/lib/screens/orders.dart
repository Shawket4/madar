import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/platform/links.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/door.dart';
import 'package:tayar/widgets/widgets.dart';

/// The list's place, so that a word at the door brings the next stop to the
/// top.
final Provider<ScrollController> ordersScrollProvider = Provider.autoDispose((
  ref,
) {
  final c = ScrollController();
  ref.onDispose(c.dispose);
  return c;
});

/// What the rider carries: cancelled first, then to do, then what was said.
class OrdersTab extends ConsumerWidget {
  const OrdersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(pictureProvider);
    List<Stop> of(Set<StopState> states) => [
      for (final s in p.stops)
        if (states.contains(s.state)) s,
    ];
    final cancelled = of({StopState.cancelled});
    final toDo = of({StopState.toDo});
    final said = of({StopState.delivered, StopState.notDelivered});
    return MadarPageScaffold(
      safeTop: false,
      body: MadarRefresh(
        onRefresh: ref.read(pictureProvider.notifier).refresh,
        child: PageList(
          controller: ref.watch(ordersScrollProvider),
          children: [
            for (final n in p.notices) PocketCard(n),
            if (p.note case final note? when !nothingYet(p)) ListNote(note),
            for (final s in cancelled) _Cancelled(s, key: ValueKey(s.id)),
            for (final s in toDo) StopCard(s, key: ValueKey(s.id)),
            if (toDo.isEmpty && said.isNotEmpty) _AllDone(p),
            if (nothingYet(p))
              _NotYet(p)
            else if (p.stops.isEmpty)
              _None(p.counts.firstOrNull),
            if (said.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsetsDirectional.only(top: Space.sm),
                child: MadarSectionHeader(text: ref.tr('tayar.orders.said')),
              ),
              MadarCard(
                flush: true,
                child: Column(
                  children: [
                    for (final s in said) ...[
                      if (s != said.first) const MadarHairline.row(),
                      _Said(s, key: ValueKey(s.id)),
                    ],
                  ],
                ),
              ),
              if (p.unsent > 0)
                Fact(
                  ref.tr('tayar.orders.unsent', {'count': '${p.unsent}'}),
                  glyph: MadarGlyph.half,
                  style: MadarType.body.copyWith(height: 1.4),
                  color: context.madarColors.textSecondary,
                ),
            ],
            if (p.newerUrl case final url?) NewerTayar(url),
          ],
        ),
      ),
    );
  }
}

/// The shop's list never came to this phone: that is not "no orders".
bool nothingYet(Picture p) => p.checkedAt == null && p.stops.isEmpty;

/// One stop: the bag, the door, the money, and a call in one tap.
class StopCard extends ConsumerWidget {
  const StopCard(this.stop, {super.key});

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final s = stop;
    final phone = s.phone;
    final big = bigText(context);
    final callLabel = ref.tr('tayar.order.call');
    final call = phone == null
        ? null
        : MadarButton(
            key: ValueKey('call-${s.number}'),
            label: callLabel,
            glyph: MadarGlyph.phone,
            variant: MadarButtonVariant.secondary,
            onTap: () => unawaited(ref.open(callLink(phone))),
          );
    final callWidth = call == null
        ? 0.0
        : MadarButton.widthFor(context, callLabel, leading: true);
    // The call lies over the card and not in it: a call is no press on the
    // order.
    return Stack(
      children: [
        _Pressed(
          child: MadarCard.column(
            padding: const EdgeInsetsDirectional.all(Space.lg),
            spacing: 0,
            onTap: () => openOrder(context, ref, s.id),
            children: [
              Row(
                spacing: 10,
                children: [
                  BagNumber(s.number),
                  Expanded(
                    child: MadarClippedText(
                      MadarFormat.isolate(s.name ?? ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MadarType.title.copyWith(color: c.textPrimary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (s.address case final address?)
                Text(
                  MadarFormat.isolate(joined(address)),
                  style: Faces.address.copyWith(color: c.textPrimary),
                )
              else
                Text(
                  ref.tr(
                    phone == null
                        ? 'tayar.order.hidden'
                        : 'tayar.order.no_address',
                  ),
                  style: Faces.line.copyWith(color: c.textPrimary),
                ),
              if (s.landmark case final mark?) ...[
                const SizedBox(height: Space.xs),
                Fact(MadarFormat.isolate(mark), icon: 'map-pin', maxLines: 2),
              ],
              if (s.note case final note?) ...[
                const SizedBox(height: 10),
                NoteBlock(MadarFormat.isolate(note), maxLines: 2),
              ],
              const SizedBox(height: Space.lg),
              Row(
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: Metrics.buttonHeight,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: s.paid ? const PaidMark() : _Collect(s),
                      ),
                    ),
                  ),
                  if (!big && call != null)
                    SizedBox(width: callWidth + Space.md),
                ],
              ),
              if (big && call != null)
                const SizedBox(height: Metrics.buttonHeight + Space.md),
            ],
          ),
        ),
        if (call != null)
          PositionedDirectional(
            bottom: Space.lg,
            end: Space.lg,
            start: big ? Space.lg : null,
            child: big ? call : SizedBox(width: callWidth, child: call),
          ),
      ],
    );
  }
}

/// A card that opens something, read out as one button.
class _Pressed extends StatelessWidget {
  const _Pressed({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      MergeSemantics(child: Semantics(button: true, child: child));
}

class _Collect extends ConsumerWidget {
  const _Collect(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MadarClippedText.rich(
          TextSpan(
            text: ref.tr('tayar.order.collect'),
            children: [
              if (stop.saidLabel case final said?) ...[
                const TextSpan(text: ' · '),
                // How it comes matters as much as how much.
                TextSpan(
                  text: MadarFormat.isolate(said),
                  style: TextStyle(color: c.textPrimary),
                ),
              ],
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: MadarType.body.copyWith(color: c.textSecondary),
        ),
        Amount(stop.collectLabel),
      ],
    );
  }
}

class _Cancelled extends ConsumerWidget {
  const _Cancelled(this.stop, {super.key});

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return _Pressed(
      child: MadarCard(
        onTap: () => openOrder(context, ref, stop.id),
        padding: const EdgeInsetsDirectional.all(Space.lg),
        child: Row(
          spacing: Space.md,
          children: [
            Disc(MadarGlyph.undo, tone: c.danger),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.xs,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: Space.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      BagNumber(stop.number),
                      Text(
                        ref.tr('tayar.order.cancelled'),
                        style: MadarType.h2.copyWith(
                          height: 1.2,
                          letterSpacing: 0,
                          color: c.danger,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    ref.tr('tayar.order.bring_back'),
                    style: Faces.line.copyWith(color: c.textPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What was said, smaller, and one tap to change it.
class _Said extends ConsumerWidget {
  const _Said(this.stop, {super.key});

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final s = stop;
    final w = s.word!;
    return _Pressed(
      child: TactileScale(
        scale: .985,
        onTap: () => unawaited(changeWord(context, ref, s.id)),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.lg,
            vertical: Space.md,
          ),
          child: Row(
            spacing: Space.md,
            children: [
              MadarGlyphIcon(
                w.delivered ? MadarGlyph.checkCircle : MadarGlyph.undo,
                size: IconSize.xl,
                color: w.delivered ? c.success : c.danger,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      dotted([
                        MadarFormat.ltr(s.number),
                        if (s.name case final name?) MadarFormat.isolate(name),
                      ]),
                      style: MadarType.title.copyWith(color: c.textPrimary),
                    ),
                    Text(
                      dotted([
                        wordOf(ref.watch(wordsProvider), s),
                        tight(w.at),
                      ]),
                      style: MadarType.body.copyWith(color: c.textSecondary),
                    ),
                    if (!w.sent)
                      Fact(
                        ref.tr('tayar.order.not_sent'),
                        glyph: MadarGlyph.half,
                        color: c.warning,
                        style: MadarType.body,
                      ),
                  ],
                ),
              ),
              MadarGlyphIcon(
                MadarGlyph.chevronForward,
                size: IconSize.md,
                color: c.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Before the first list: why there is none, or that it is coming.
class _NotYet extends ConsumerWidget {
  const _NotYet(this.picture);

  final Picture picture;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final why = whyNothing(ref, picture);
    return why == null
        ? const SkeletonList(count: 3)
        : Padding(
            padding: const EdgeInsetsDirectional.only(top: Space.lg),
            child: EmptyState(icon: 'exclamationmark.circle', title: why),
          );
  }
}

/// Why no list came yet; null while the shop is being asked. For want of signal
/// there is no list whose age could be told: what the signal will bring stands
/// there instead.
String? whyNothing(WidgetRef ref, Picture p) {
  final words = p.note;
  if (words == null && p.online) return null;
  final noSignal = words == null || words == ref.tr('tayar.list.no_signal');
  return noSignal ? ref.tr('tayar.orders.no_signal_yet') : words;
}

/// Nothing in hand: what they wait for, whether they will hear it, and the
/// receipt of what the cashier just took.
class _None extends ConsumerWidget {
  const _None(this.last);

  final CountDone? last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final silent = ref.watch(ringsProvider).value == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(top: Space.lg),
          child: EmptyState(
            icon: 'bicycle',
            title: ref.tr('tayar.orders.none'),
            message: ref.tr('tayar.orders.none_help'),
          ),
        ),
        if (silent)
          MadarCard.column(
            padding: const EdgeInsetsDirectional.all(Space.lg),
            children: [
              Fact(
                ref.tr('tayar.push.title'),
                icon: 'bell-off',
                style: MadarType.title.copyWith(height: 1.4),
              ),
              Text(
                ref.tr('tayar.push.body'),
                style: MadarType.body.copyWith(
                  height: 1.4,
                  color: context.madarColors.textSecondary,
                ),
              ),
              const AllowRing(),
            ],
          ),
        if (last case final last?) ...[
          const SizedBox(height: Space.xl),
          MadarSectionHeader(text: ref.tr('tayar.cash.counts')),
          const SizedBox(height: Space.md),
          _Pressed(
            child: TactileScale(
              onTap: () => context.go('/cash'),
              child: Receipt(last),
            ),
          ),
        ],
      ],
    );
  }
}

/// The last word was said: what the rider brings the cashier.
class _AllDone extends ConsumerWidget {
  const _AllDone(this.picture);

  final Picture picture;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return _Pressed(
      child: MadarCard(
        onTap: () => context.go('/cash'),
        child: Row(
          spacing: Space.lg,
          children: [
            const SettleMark(size: 60),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ref.tr('tayar.orders.all_done'),
                    style: MadarType.h2.copyWith(
                      height: 1.25,
                      letterSpacing: 0,
                      color: c.textPrimary,
                    ),
                  ),
                  if (picture.bringMinor > 0) ...[
                    const SizedBox(height: Space.sm),
                    Text(
                      ref.tr('tayar.cash.bring'),
                      style: MadarType.body.copyWith(color: c.textSecondary),
                    ),
                    Amount(picture.bringLabel),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
