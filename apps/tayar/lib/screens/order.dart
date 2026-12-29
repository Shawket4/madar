import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show FutureProviderFamily, NotifierProviderFamily;
import 'package:go_router/go_router.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/map/map.dart';
import 'package:tayar/platform/links.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/door.dart';
import 'package:tayar/widgets/widgets.dart';

/// One order: the money on ink, the door on paper, the word under the thumb.
class OrderScreen extends ConsumerWidget {
  const OrderScreen(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stopProvider(id));
    final seen = ref.watch(_seenProvider(id));
    void back() => context.canPop() ? context.pop() : context.go('/orders');
    if (s == null) {
      if (seen) return _Gone(onBack: back);
      if (ref.watch(_askedProvider(id)).isLoading) return _Coming(onBack: back);
      // Without the shop's answer nobody knows whose it is. The page draws
      // itself when the list has it.
      final heard = ref.watch(pictureProvider.select((p) => p.online));
      return heard ? _Gone(onBack: back) : _Unheard(onBack: back);
    }
    final hidden = s.address == null && s.phone == null;
    return ClockInk(
      onInk: true,
      foot: context.madarColors.surface,
      child: StillPage(
        child: MadarPageScaffold(
          safeTop: false,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Head(s, onBack: back),
              Expanded(
                child: PageList(
                  children: [
                    if (!hidden) _Door(s),
                    if (hidden && s.state != StopState.cancelled)
                      const _Hidden(),
                    if (hasMapOf(ref, s)) MapCard(s),
                    _Bag(s),
                  ],
                ),
              ),
              _Bar(s, onBack: back),
            ],
          ),
        ),
      ),
    );
  }
}

/// This order was on the page once: gone now is gone.
class _Seen extends Notifier<bool> {
  _Seen(this.id);

  final String id;

  @override
  bool build() {
    ref.listen(stopProvider(id), (_, s) => state = state || s != null);
    return ref.read(stopProvider(id)) != null;
  }
}

final NotifierProviderFamily<_Seen, bool, String> _seenProvider =
    NotifierProvider.autoDispose.family(_Seen.new);

/// A push opens its order before the list has it: the shop is asked first.
final FutureProviderFamily<void, String> _askedProvider = FutureProvider
    .autoDispose
    .family((ref, _) => ref.read(pictureProvider.notifier).refresh());

class _Coming extends ConsumerWidget {
  const _Coming({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClockInk(
    onInk: true,
    child: MadarPageScaffold(
      safeTop: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkHead(
            underClock: true,
            builder: (_) => Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                vertical: Space.md,
              ),
              child: MadarHeader(
                title: ref.tr('tayar.orders.title'),
                onBack: onBack,
                backLabel: ref.tr('tayar.back'),
              ),
            ),
          ),
          const Expanded(child: PageList(children: [SkeletonList(count: 3)])),
        ],
      ),
    ),
  );
}

/// Counted, taken back, or given to another rider while it was open.
class _Gone extends ConsumerWidget {
  const _Gone({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClockInk(
    onInk: false,
    child: MadarPageScaffold(
      body: EmptyState(
        icon: 'bicycle',
        title: ref.tr('tayar.map.gone'),
        actionLabel: ref.tr('tayar.back'),
        onAction: onBack,
      ),
    ),
  );
}

/// Opened by a push, and the shop does not answer.
class _Unheard extends ConsumerWidget {
  const _Unheard({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ClockInk(
    onInk: false,
    child: MadarPageScaffold(
      body: EmptyState(
        icon: 'bicycle',
        title: ref.tr('tayar.orders.no_signal_yet'),
        actionLabel: ref.tr('tayar.back'),
        onAction: onBack,
      ),
    ),
  );
}

/// Out for so long that the shop no longer says whose it is.
class _Hidden extends ConsumerWidget {
  const _Hidden();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(pictureProvider.select((p) => p.shopPhone));
    return MadarCard.column(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      children: [
        Text(
          ref.tr('tayar.order.hidden'),
          style: Faces.line.copyWith(color: context.madarColors.textPrimary),
        ),
        if (phone != null)
          MadarButton(
            label: ref.tr('tayar.settings.call_shop'),
            icon: 'phone',
            variant: MadarButtonVariant.secondary,
            onTap: () => unawaited(ref.open(callLink(phone))),
          ),
      ],
    );
  }
}

/// The ink at the top: which bag, and what to take for it.
class _Head extends ConsumerWidget {
  const _Head(this.stop, {required this.onBack});

  final Stop stop;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stop;
    final flat = lying(context);
    return InkHead(
      underClock: true,
      builder: (context) {
        final c = context.madarColors;
        final words = ref.watch(wordsProvider);
        final money = switch (s.state) {
          StopState.cancelled => _Verdict(
            glyph: MadarGlyph.undo,
            tone: c.danger,
            title: ref.tr('tayar.order.cancelled'),
            under: ref.tr('tayar.order.bring_back'),
          ),
          StopState.notDelivered => _Verdict(
            glyph: MadarGlyph.undo,
            tone: c.danger,
            title: wordOf(words, s),
            under: ref.tr('tayar.order.bring_back'),
            word: s.word,
          ),
          StopState.delivered => _Verdict(
            glyph: MadarGlyph.check,
            tone: c.success,
            title: wordOf(words, s),
            word: s.word,
          ),
          StopState.toDo when s.paid => PaidMark(big: !flat),
          StopState.toDo => _Collect(s, flat: flat),
        };
        return Padding(
          padding: EdgeInsetsDirectional.only(
            top: flat ? Space.sm : Space.md,
            bottom: flat ? Space.sm : Space.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              MadarHeader(
                title: MadarFormat.ltr(s.number),
                onBack: onBack,
                backLabel: ref.tr('tayar.back'),
                actions: [
                  if (flat)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .55,
                      ),
                      child: money,
                    ),
                ],
              ),
              if (!flat) money,
            ],
          ),
        );
      },
    );
  }
}

class _Collect extends ConsumerWidget {
  const _Collect(this.stop, {required this.flat});

  final Stop stop;
  final bool flat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final said = switch (stop.saidLabel) {
      final said? => ref.tr('tayar.order.customer_said', {
        'method': MadarFormat.isolate(said),
      }),
      null => null,
    };
    if (flat) return Amount(stop.collectLabel, size: 34);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ref.tr('tayar.order.collect'),
          style: MadarType.title.copyWith(color: c.textSecondary),
        ),
        Amount(stop.collectLabel, size: 46),
        if (said != null)
          Text(said, style: MadarType.title.copyWith(color: c.textPrimary)),
      ],
    );
  }
}

/// What stands where the money stood, once a word was said or the shop
/// cancelled.
class _Verdict extends ConsumerWidget {
  const _Verdict({
    required this.glyph,
    required this.tone,
    required this.title,
    this.under,
    this.word,
  });

  final MadarGlyph glyph;
  final Color tone;
  final String title;
  final String? under;
  final DoorWord? word;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final flat = lying(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        Disc(glyph, tone: tone, size: flat ? 36 : 56),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                title,
                style: (flat ? MadarType.title : MadarType.h2).copyWith(
                  height: 1.25,
                  letterSpacing: 0,
                  color: c.textPrimary,
                ),
              ),
              if (under != null && !flat)
                Text(under!, style: Faces.line.copyWith(color: c.textPrimary)),
              if (word case final w? when !flat)
                Text(
                  dotted([
                    tight(w.at),
                    if (!w.sent) ref.tr('tayar.order.not_sent'),
                  ]),
                  style: MadarType.body.copyWith(
                    color: w.sent ? c.textSecondary : c.warning,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Who and where, and the three ways to reach them.
class _Door extends ConsumerWidget {
  const _Door(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    final s = stop;
    final phone = s.phone;
    final address = s.address;
    final big = bigText(context);
    return MadarCard.column(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xs,
          children: [
            if (s.name case final name?)
              Text(
                MadarFormat.isolate(name),
                style: MadarType.title.copyWith(color: c.textPrimary),
              ),
            if (address != null)
              Text(
                MadarFormat.isolate(joined(address)),
                style: Faces.addressBig.copyWith(color: c.textPrimary),
              )
            else
              Text(
                ref.tr('tayar.order.no_address'),
                style: Faces.line.copyWith(color: c.textPrimary),
              ),
            if (s.landmark case final mark?)
              Fact(MadarFormat.isolate(mark), icon: 'map-pin'),
          ],
        ),
        if (s.note case final note?) NoteBlock(MadarFormat.isolate(note)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            if (phone != null) ...[
              // Big letters leave the button no room for the number.
              if (big)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    MadarFormat.ltr(phone),
                    style: MadarType.title.copyWith(color: c.textPrimary),
                  ),
                ),
              MadarButton(
                key: const ValueKey('call'),
                label: big
                    ? ref.tr('tayar.order.call')
                    : '${ref.tr('tayar.order.call')}  ${MadarFormat.ltr(phone)}',
                icon: 'phone',
                variant: MadarButtonVariant.secondary,
                onTap: () => unawaited(ref.open(callLink(phone))),
              ),
            ],
            _Ways(s),
          ],
        ),
      ],
    );
  }
}

/// WhatsApp and the way there. Without a place on the map WhatsApp asks for
/// one, and Google Maps gets the address as it was typed.
class _Ways extends ConsumerWidget {
  const _Ways(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stop;
    final phone = s.phone;
    final address = s.address;
    MadarButton button(String key, String icon, VoidCallback onTap) =>
        MadarButton(
          key: ValueKey(key.split('.').last),
          label: ref.tr(key),
          icon: icon,
          size: MadarButtonSize.tool,
          variant: MadarButtonVariant.secondary,
          onTap: onTap,
        );
    MadarButton write(String key, String kind) => button(
      key,
      'message-circle',
      () => unawaited(
        ref.open(
          whatsAppLink(
            phone!,
            ref.read(tayarCoreProvider).messageFor(s.id, kind),
          ),
        ),
      ),
    );
    // Once it was said how it went nobody is on the way: a greeting, and no way
    // to that door.
    final toDo = s.state == StopState.toDo;
    final hello = phone == null
        ? null
        : write('tayar.order.whatsapp', toDo ? 'hello' : 'hi');
    if (!toDo) return hello ?? const SizedBox.shrink();
    if (s.lat case final lat? when s.lng != null) {
      final drawn = hasMapOf(ref, s);
      final way = button('tayar.order.directions', 'navigation', () {
        if (drawn) {
          context.go('/orders/${s.id}/map');
        } else {
          unawaited(ref.open(googleWay(lat, s.lng!)));
        }
      });
      return hello == null ? way : ButtonPair(main: way, other: hello);
    }
    return LayoutBuilder(
      builder: (context, box) {
        const long = 'tayar.order.ask_location';
        // A button's word steps down a little before it is cut.
        final fits =
            MadarButton.widthFor(
                  context,
                  ref.tr(long),
                  leading: true,
                  size: MadarButtonSize.tool,
                ) *
                .92 <=
            box.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            if (phone != null) write(fits ? long : '${long}_short', 'location'),
            if (address != null)
              button('tayar.map.google', 'map-pin', () {
                unawaited(ref.open(googleSearch(address)));
              }),
          ],
        );
      },
    );
  }
}

class _Bag extends ConsumerWidget {
  const _Bag(this.stop);

  final Stop stop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return MadarCard.column(
      padding: const EdgeInsetsDirectional.all(Space.lg),
      spacing: Space.sm,
      children: [
        if (stop.lines.isNotEmpty)
          MadarSectionHeader(text: ref.tr('tayar.order.bag')),
        for (final line in stop.lines)
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            spacing: Space.md,
            children: [
              Text(
                MadarFormat.ltr('${line.qty}×'),
                style: MadarType.numLg.copyWith(
                  height: Faces.line.height,
                  color: c.textPrimary,
                ),
              ),
              Expanded(
                child: Text(
                  line.name,
                  style: Faces.line.copyWith(color: c.textPrimary),
                ),
              ),
            ],
          ),
        const SizedBox(height: Space.xs),
        Fact(
          ref.tr('tayar.order.left', {'time': tight(stop.leftAt)}),
          glyph: MadarGlyph.clock,
          style: MadarType.body,
          color: c.textSecondary,
        ),
      ],
    );
  }
}

/// Under the thumb: what happened at the door.
class _Bar extends ConsumerWidget {
  const _Bar(this.stop, {required this.onBack});

  final Stop stop;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stop;
    return ThumbBar(
      child: switch (s.state) {
        StopState.toDo => ButtonPair(
          mainFlex: 1.4,
          main: MadarButton(
            key: const ValueKey('delivered'),
            label: ref.tr('tayar.order.delivered'),
            onTap: () => unawaited(sayDelivered(context, s.id)),
          ),
          other: MadarButton(
            key: const ValueKey('not-delivered'),
            label: ref.tr('tayar.order.not_delivered'),
            variant: MadarButtonVariant.secondary,
            onTap: () => unawaited(sayNotDelivered(context, s.id)),
          ),
        ),
        StopState.cancelled => MadarButton(
          label: ref.tr('tayar.back'),
          variant: MadarButtonVariant.secondary,
          onTap: onBack,
        ),
        _ => MadarButton(
          key: const ValueKey('change'),
          label: ref.tr('tayar.door.change'),
          variant: MadarButtonVariant.secondary,
          onTap: () => unawaited(changeWord(context, s.id, opened: true)),
        ),
      },
    );
  }
}
