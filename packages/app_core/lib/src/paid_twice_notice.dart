/// Money taken for a bill that was paid already is said the moment it is
/// found, over every route, and stays until somebody has tapped OK. What became
/// of it is then settled in Sync, where it waits (and counts on the badge)
/// until a manager says.
library;

import 'dart:async';

import 'package:app_core/src/connection/connection_provider.dart';
import 'package:app_core/src/providers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The entry to be read now, or null.
final paidTwiceNoticeProvider =
    NotifierProvider<PaidTwiceNotice, PaidTwiceView?>(PaidTwiceNotice.new);

/// Every entry nobody has read yet, one after another.
class PaidTwiceNotice extends Notifier<PaidTwiceView?> {
  /// Read since the app started; Sync still has them.
  final Set<String> _seen = {};

  @override
  PaidTwiceView? build() {
    // Any change of the queue, not of how many are stuck: one may go as
    // another comes.
    ref
      ..listen(syncTickProvider, (_, _) => _look())
      ..listen(tillConnectionProvider, (_, _) => _look())
      ..listen(localeGenerationProvider, (_, _) => _look());
    _look();
    return null;
  }

  /// Somebody has read [id].
  void seen(String id) {
    _seen.add(id);
    _look();
  }

  void _look() => Future.microtask(() {
    if (!ref.mounted) return;
    List<PaidTwiceView> open;
    try {
      open = ref.read(bridgeProvider).paidTwice();
    } on MadarError catch (_) {
      return;
    }
    // Settled in Sync, it goes: saying it still would have the money given
    // back twice.
    final unread = open.where((p) => !_seen.contains(p.id));
    final next =
        unread.where((p) => p.id == state?.id).firstOrNull ??
        unread.firstOrNull;
    if (next?.id != state?.id || next?.words != state?.words) state = next;
  });
}

/// [child] (the app's navigator) with the message above it. The message takes
/// its own room at the top instead of lying over the app: nothing is under it,
/// whatever the window's size, and Charge keeps its place at the foot.
class PaidTwiceLayer extends ConsumerWidget {
  const PaidTwiceLayer({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(paidTwiceNoticeProvider);
    return Column(
      children: [
        if (notice != null)
          _Notice(
            key: ValueKey(notice.id),
            notice: notice,
            ok: ref.bridge.tr(key: 'bill.seen'),
            onOk: () =>
                ref.read(paidTwiceNoticeProvider.notifier).seen(notice.id),
          ),
        Expanded(
          key: const ValueKey('app'),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: notice != null,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Notice extends StatefulWidget {
  const _Notice({
    required this.notice,
    required this.ok,
    required this.onOk,
    super.key,
  });

  final PaidTwiceView notice;
  final String ok;
  final VoidCallback onOk;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> {
  /// A tap on its way to what stood here, or to the message before this one,
  /// is not an answer to this one.
  static const _settle = Duration(milliseconds: 700);
  bool _ready = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_settle, () => _ready = true);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('paid.twice'),
    color: context.madarColors.surface,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Semantics(
          liveRegion: true,
          child: NoticeBanner(
            text: widget.notice.words,
            tone: widget.notice.certain ? ChipTone.danger : ChipTone.warning,
            icon: 'exclamationmark.circle',
            // Big letters on a small phone: the app keeps its room and OK
            // stays in reach.
            maxTextHeight: MediaQuery.sizeOf(context).height * 0.3,
            trailing: MadarButton(
              key: const ValueKey('paid.twice.ok'),
              label: widget.ok,
              size: MadarButtonSize.tool,
              variant: MadarButtonVariant.secondary,
              onTap: () {
                if (_ready) widget.onOk();
              },
            ),
          ),
        ),
      ),
    ),
  );
}
