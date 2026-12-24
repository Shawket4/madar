import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show NotifierProviderFamily;
import 'package:go_router/go_router.dart';
import 'package:tayar/app.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/providers.dart';
import 'package:tayar/screens/orders.dart';
import 'package:tayar/widgets/widgets.dart';

/// Why an order comes back: the end of the word's key, and what the shop is
/// told.
const reasons = ['no_answer', 'refused', 'wrong_address', 'other'];

/// What is being answered at a door.
@immutable
class DoorState {
  const DoorState({
    this.method,
    this.inPart = false,
    this.cash,
    this.busy = false,
    this.refused,
  });

  /// The way it was paid that is picked now.
  final String? method;

  /// Part of it came in cash, and how much was typed.
  final bool inPart;
  final int? cash;

  final bool busy;

  /// Why the word was not taken, in words.
  final String? refused;
}

class DoorNotifier extends Notifier<DoorState> {
  DoorNotifier(this.id);

  final String id;

  /// Opens as it was said already, else as the customer said, else cash. A way
  /// this shop does not take picks nothing: the rider says which it was.
  @override
  DoorState build() {
    final stop = ref.read(stopProvider(id));
    final word = stop?.word;
    final methods = ref.read(pictureProvider).methods;
    final said = word?.method ?? stop?.saidMethod;
    return DoorState(
      method: methods
          .where((m) => said == null ? m.isCash : m.name == said)
          .firstOrNull
          ?.name,
      inPart: word?.cashMinor != null,
      cash: word?.cashMinor,
    );
  }

  void pick(String method) => state = DoorState(method: method);

  void type(int? cash) =>
      state = DoorState(method: state.method, inPart: true, cash: cash);

  /// Keeps the word. False: it was refused, and the sheet says why.
  Future<bool> say(DoorWord word) async {
    if (state.busy) return false;
    final s = state;
    DoorState now({bool busy = false, String? refused}) => DoorState(
      method: s.method,
      inPart: s.inPart,
      cash: s.cash,
      busy: busy,
      refused: refused,
    );
    state = now(busy: true);
    try {
      await ref.read(pictureProvider.notifier).say(id, word);
      return true;
    } on TayarError catch (e) {
      if (ref.mounted) state = now(refused: e.words);
      return false;
    }
  }
}

final NotifierProviderFamily<DoorNotifier, DoorState, String> doorProvider =
    NotifierProvider.autoDispose.family(DoorNotifier.new);

/// Opens one order over the list. What the list was still saying goes. Gone to
/// and not pushed: two quick taps on a slow phone open one page.
void openOrder(BuildContext context, WidgetRef ref, String id) {
  ref.read(toastProvider.notifier).dismiss();
  context.go('/orders/$id');
}

Future<void> sayDelivered(BuildContext context, String id) =>
    _ask(context, id, HowPaidSheet.new);

Future<void> sayNotDelivered(BuildContext context, String id) =>
    _ask(context, id, WhatHappenedSheet.new);

/// Another word for an order that has one, or none after all. From the list the
/// order itself can be opened too; on its own page ([opened]) it is.
Future<void> changeWord(
  BuildContext context,
  String id, {
  bool opened = false,
}) async {
  final of = ProviderScope.containerOf(context, listen: false);
  // The list may move under the sheet, and the row this began on with it.
  final under = Navigator.of(context, rootNavigator: true).context;
  final stop = of.read(stopProvider(id));
  if (stop == null) return;
  final fix = await openSheet<Fix>(context, FixSheet(stop, opened: opened));
  if (fix == null || !under.mounted) return;
  switch (fix) {
    case Fix.delivered:
      await sayDelivered(under, id);
    case Fix.notDelivered:
      await sayNotDelivered(under, id);
    case Fix.still:
      await _After(of, stop).takeBack();
    case Fix.open:
      of.read(toastProvider.notifier).dismiss();
      of.read(routerProvider).go('/orders/$id');
  }
}

Future<void> _ask(
  BuildContext context,
  String id,
  Widget Function(Stop stop) sheet,
) async {
  final of = ProviderScope.containerOf(context, listen: false);
  final stop = of.read(stopProvider(id));
  if (stop == null) return;
  final after = _After(of, stop);
  final said = await openSheet<bool>(context, sheet(stop));
  if (said ?? false) after.show();
}

/// Once a word is said: back to the list, the next stop on top, and a way to
/// take it back. It outlives the page it was said on.
class _After {
  _After(this._of, this.before);

  final ProviderContainer _of;

  /// The order as it stood before the word.
  final Stop before;

  Words get _t => _of.read(wordsProvider);

  void _toList() {
    _of.read(routerProvider).go('/orders');
    final scroll = _of.read(ordersScrollProvider);
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void _tell(
    String key, {
    ChipTone tone = ChipTone.success,
    String? icon,
    VoidCallback? undo,
  }) => _of
      .read(toastProvider.notifier)
      .show(
        '${MadarFormat.ltr(before.number)} · ${_t(key)}',
        tone: tone,
        icon: icon,
        actionLabel: undo == null ? null : _t('tayar.door.undo'),
        onAction: undo,
      );

  void show() {
    MadarHaptics.success();
    _toList();
    final now = _of
        .read(pictureProvider)
        .stops
        .where((s) => s.id == before.id)
        .firstOrNull;
    void undo() => unawaited(_undo());
    if (now?.state == StopState.notDelivered) {
      _tell(
        'tayar.order.bring_back',
        tone: ChipTone.danger,
        icon: 'arrow.uturn.backward',
        undo: undo,
      );
    } else {
      _tell('tayar.order.delivered', undo: undo);
    }
  }

  /// As it was before the word: the one said earlier, or none.
  Future<void> _undo() => _run(() {
    final picture = _of.read(pictureProvider.notifier);
    final word = before.word;
    return word == null
        ? picture.unsay(before.id)
        : picture.say(before.id, word);
  });

  Future<void> takeBack() =>
      _run(() => _of.read(pictureProvider.notifier).unsay(before.id));

  Future<void> _run(Future<void> Function() act) async {
    try {
      await act();
    } on TayarError catch (e) {
      _of.read(toastProvider.notifier).show(e.words, tone: ChipTone.danger);
      return;
    }
    MadarHaptics.impact();
    _toList();
    if (_of.read(stopProvider(before.id))?.state == StopState.toDo) {
      _tell('tayar.order.still', tone: ChipTone.info, icon: 'bicycle');
    }
  }
}

/// The order a sheet is about, as it stands now. When the shop cancels it or
/// takes it away under the sheet, the sheet says that instead of asking.
class _About extends ConsumerWidget {
  const _About(this.asked, {required this.builder});

  /// The order as it stood when the sheet opened.
  final Stop asked;
  final Widget Function(BuildContext context, Stop stop) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stopProvider(asked.id));
    if (s != null && s.state != StopState.cancelled) return builder(context, s);
    return SheetFrame(
      bag: asked.number,
      title: ref.tr(s == null ? 'tayar.map.gone' : 'tayar.order.cancelled'),
      action: MadarButton(
        label: ref.tr('tayar.close'),
        onTap: () => MadarSheet.close<void>(context),
      ),
      children: [
        if (s != null)
          Text(
            ref.tr('tayar.order.bring_back'),
            style: Faces.line.copyWith(color: context.madarColors.textPrimary),
          ),
      ],
    );
  }
}

/// "How did they pay?": the customer's way first, and picked already.
class HowPaidSheet extends ConsumerWidget {
  const HowPaidSheet(this.asked, {super.key});

  final Stop asked;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _About(
    asked,
    builder: (context, stop) {
      final c = context.madarColors;
      final door = ref.watch(doorProvider(stop.id));
      final does = ref.read(doorProvider(stop.id).notifier);
      Future<void> say(DoorWord word) async {
        if (await does.say(word) && context.mounted) {
          MadarSheet.close(context, true);
        }
      }

      final refusal = switch (door.refused) {
        final words? => Refusal(words),
        null => null,
      };
      if (stop.paid) {
        return SheetFrame(
          bag: stop.number,
          title: MadarFormat.isolate(stop.name ?? ''),
          action: MadarButton(
            key: const ValueKey('say'),
            label: ref.tr('tayar.order.delivered'),
            loading: door.busy,
            onTap: () => unawaited(say(const DoorWord(delivered: true))),
          ),
          children: [
            PaidMark(big: true, under: ref.tr('tayar.door.nothing')),
            ?refusal,
          ],
        );
      }
      final all = ref.watch(pictureProvider.select((p) => p.methods));
      final methods = [
        ...all.where((m) => m.name == stop.saidMethod),
        ...all.where((m) => m.name != stop.saidMethod),
      ];
      final picked = all.where((m) => m.name == door.method).firstOrNull;
      final cash = picked?.isCash ?? true;
      final part = picked != null && !cash && door.inPart;
      final typed = part ? door.cash ?? 0 : 0;
      // What cash leaves for the other way: all of it until some is typed.
      final rest = typed == 0
          ? stop.collectLabel
          : ref.read(tayarCoreProvider).restLabel(stop.id, typed);
      final wrong = rest == null;
      // Beside the button, so that the keyboard never covers it.
      final left = Text(
        wrong
            ? ref.tr('tayar.err.part', {'total': tight(stop.collectLabel)})
            : ref.tr('tayar.door.part_rest', {
                'method': MadarFormat.isolate(picked?.label ?? ''),
                'amount': tight(rest),
              }),
        style: MadarType.title.copyWith(
          height: 1.3,
          color: wrong ? c.danger : c.textPrimary,
        ),
      );
      final delivered = MadarButton(
        key: const ValueKey('say'),
        label: ref.tr('tayar.order.delivered'),
        loading: door.busy,
        // "A part in cash" with no amount says nothing yet.
        enabled: picked != null && !wrong && (!part || typed > 0),
        onTap: () => unawaited(
          say(
            DoorWord(
              delivered: true,
              method: door.method,
              cashMinor: typed == 0 ? null : typed,
            ),
          ),
        ),
      );
      return SheetFrame(
        bag: stop.number,
        title: ref.tr(part ? 'tayar.door.part_how' : 'tayar.door.how_paid'),
        onBack: part ? () => does.pick(picked.name) : null,
        action: part && lying(context)
            ? Row(
                spacing: Space.lg,
                children: [
                  Expanded(child: left),
                  Expanded(child: delivered),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [if (part) left, delivered],
              ),
        children: [
          if (part)
            MadarAmountField(
              amountMinor: door.cash,
              currencyCode: Amount.currencyIn(stop.collectLabel),
              autofocus: true,
              onAmount: does.type,
            )
          else ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Amount(stop.collectLabel, size: 36),
                if (picked == null && stop.saidLabel != null)
                  Text(
                    ref.tr('tayar.order.customer_said', {
                      'method': MadarFormat.isolate(stop.saidLabel!),
                    }),
                    style: Faces.line.copyWith(color: c.textPrimary),
                  ),
              ],
            ),
            MadarCard(
              flush: true,
              child: Column(
                children: [
                  for (final m in methods) ...[
                    if (m != methods.first) const MadarHairline.row(),
                    ColoredBox(
                      color: m.name == door.method
                          ? c.accentBg
                          : Colors.transparent,
                      child: MadarListRow.pick(
                        key: ValueKey('method-${m.name}'),
                        title: m.label,
                        meta: m.name == stop.saidMethod
                            ? ref.tr('tayar.door.as_said')
                            : null,
                        selected: m.name == door.method,
                        onTap: () => does.pick(m.name),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!cash)
              MadarButton(
                key: const ValueKey('in-part'),
                label: ref.tr('tayar.door.part'),
                glyph: MadarGlyph.banknote,
                size: MadarButtonSize.tool,
                variant: MadarButtonVariant.secondary,
                onTap: () => does.type(null),
              ),
            if (!cash)
              Text(
                ref.tr('tayar.door.shop_checks'),
                style: MadarType.body.copyWith(color: c.textSecondary),
              ),
          ],
          ?refusal,
        ],
      );
    },
  );
}

/// "What happened?": one tap says it.
class WhatHappenedSheet extends ConsumerWidget {
  const WhatHappenedSheet(this.asked, {super.key});

  final Stop asked;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _About(
    asked,
    builder: (context, stop) {
      final c = context.madarColors;
      final door = ref.watch(doorProvider(stop.id));
      final does = ref.read(doorProvider(stop.id).notifier);
      Future<void> say(String reason) async {
        final word = DoorWord(delivered: false, reason: reason);
        if (await does.say(word) && context.mounted) {
          MadarSheet.close(context, true);
        }
      }

      return SheetFrame(
        bag: stop.number,
        title: ref.tr('tayar.door.why'),
        children: [
          MadarCard(
            flush: true,
            child: Column(
              children: [
                for (final reason in reasons) ...[
                  if (reason != reasons.first) const MadarHairline.row(),
                  MadarListRow.nav(
                    key: ValueKey('reason-$reason'),
                    title: ref.tr('tayar.door.$reason'),
                    titleLines: 2,
                    onTap: () => unawaited(say(reason)),
                  ),
                ],
              ],
            ),
          ),
          Fact(
            ref.tr('tayar.order.bring_back'),
            glyph: MadarGlyph.undo,
            color: c.textSecondary,
          ),
          if (door.refused case final words?) Refusal(words),
        ],
      );
    },
  );
}

/// What can be put right about a word that was said.
enum Fix { delivered, notDelivered, still, open }

class FixSheet extends ConsumerWidget {
  const FixSheet(this.asked, {required this.opened, super.key});

  final Stop asked;
  final bool opened;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _About(
    asked,
    builder: (context, stop) {
      final c = context.madarColors;
      final word = stop.word;
      final delivered = word?.delivered ?? false;
      final rows = <(Fix, String, MadarGlyph)>[
        if (delivered && !stop.paid)
          (Fix.delivered, 'tayar.door.else_paid', MadarGlyph.wallet),
        if (delivered)
          (Fix.notDelivered, 'tayar.order.not_delivered', MadarGlyph.undo)
        else ...[
          (Fix.delivered, 'tayar.order.delivered', MadarGlyph.checkCircle),
          (Fix.notDelivered, 'tayar.door.else_why', MadarGlyph.edit),
        ],
        (Fix.still, 'tayar.door.still', MadarGlyph.bag),
        if (!opened) (Fix.open, 'tayar.order.open', MadarGlyph.receipt),
      ];
      return SheetFrame(
        bag: stop.number,
        title: MadarFormat.isolate(stop.name ?? ''),
        children: [
          Text(
            dotted([
              wordOf(ref.watch(wordsProvider), stop),
              if (word != null) tight(word.at),
            ]),
            style: Faces.line.copyWith(color: c.textPrimary),
          ),
          MadarCard(
            flush: true,
            child: Column(
              children: [
                for (final (fix, key, glyph) in rows) ...[
                  if (fix != rows.first.$1) const MadarHairline.row(),
                  MadarListRow.nav(
                    key: ValueKey('fix-${fix.name}'),
                    title: ref.tr(key),
                    titleLines: 2,
                    glyph: glyph,
                    onTap: () => MadarSheet.close(context, fix),
                  ),
                ],
              ],
            ),
          ),
          Text(
            ref.tr(word?.sent ?? true ? 'tayar.door.until' : 'tayar.door.kept'),
            style: MadarType.body.copyWith(color: c.textSecondary),
          ),
        ],
      );
    },
  );
}
