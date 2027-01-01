import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/charge_strings.dart';
import 'package:feature_checkout/src/hub_way_on.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Refunds and voids the shop's main device allowed and nobody here heard of.
/// Always empty in a shop with no main device.
final hubUnfinishedProvider = Provider<List<HubUnfinishedView>>((ref) {
  ref.watch(ticketTickProvider);
  return ref.watch(bridgeProvider).hubUnfinished();
});

/// Somebody pressed what waits for an answer (`HUB_FINISH_FIRST`): ask it now.
class HubAskNow extends Notifier<int> {
  @override
  int build() => 0;

  /// Ask when [e] is that refusal.
  void on(MadarError e) {
    if (hubCodeOf(e) == 'HUB_FINISH_FIRST') state++;
  }
}

/// See [HubAskNow].
final NotifierProvider<HubAskNow, int> hubAskNowProvider = NotifierProvider(
  HubAskNow.new,
);

/// Ask about each of them, one after the other: "Did you give the money back?"
/// Nothing is booked before someone says. Turned away from, it is asked again
/// at the next refund of that sale, or the next start.
Future<void> _askHubQuestions(BuildContext context, WidgetRef ref) async {
  final bridge = ref.read(bridgeProvider);
  final toasts = ref.read(appToastProvider.notifier);
  for (final q in bridge.hubUnfinished()) {
    if (!context.mounted) return;
    final currency = ref.read(shellProvider).session?.currencyCode ?? '';
    final gave = await showMadarModal<bool>(
      context,
      dismissible: false,
      builder: (sheet) => MadarModalBody(
        key: const ValueKey('hub.question'),
        title: bridge.formatMoney(
          minor: q.amountMinor,
          currency: currency,
          signed: false,
        ),
        body: q.words,
        secondary: MadarModalAction(
          chargeTr(bridge, 'hub.gave_nothing'),
          () => Navigator.of(sheet).maybePop(false),
        ),
        primary: MadarModalAction(
          chargeTr(bridge, 'hub.gave_it'),
          () => Navigator.of(sheet).maybePop(true),
        ),
      ),
    );
    if (gave == null) return;
    try {
      bridge.hubFinish(key: q.key, gave: gave);
    } on MadarError catch (e) {
      toasts.show(
        UiText.error(e).of(bridge),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return;
    }
    ref.read(shellProvider.notifier).refresh();
    ref.read(drawerTickProvider.notifier).bump();
    // Nothing was given, and the bill was charged again meanwhile: the guest
    // paid twice, and whoever stands here can give it back now.
    final over = gave ? null : bridge.hubSaleWarning(orderId: q.orderId);
    if (over == null || !context.mounted) continue;
    await showMadarModal<void>(
      context,
      dismissible: false,
      builder: (sheet) => MadarModalBody(
        key: const ValueKey('hub.paid_too_much'),
        title: bridge.trChecked('hub.paid_too_much_title'),
        body: over,
        primary: MadarModalAction(
          bridge.trChecked('bill.seen'),
          () => Navigator.of(sheet).maybePop(),
        ),
      ),
    );
  }
}

/// Asks whoever is signed in, once for each, over whatever screen is in
/// front; and again whenever what waits for the answer is pressed.
class HubQuestionHost extends ConsumerStatefulWidget {
  const HubQuestionHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<HubQuestionHost> createState() => _HubQuestionHostState();
}

class _HubQuestionHostState extends ConsumerState<HubQuestionHost> {
  final Set<String> _asked = {};
  bool _open = false;

  Future<void> _ask() async {
    if (_open || !mounted) return;
    _open = true;
    _asked.addAll(ref.read(hubUnfinishedProvider).map((q) => q.key));
    try {
      await _askHubQuestions(context, ref);
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(hubAskNowProvider, (_, _) => unawaited(_ask()));
    final all = ref.watch(hubUnfinishedProvider);
    if (!all.every((q) => _asked.contains(q.key))) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask()));
    }
    return widget.child;
  }
}
