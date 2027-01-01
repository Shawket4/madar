/// The Sync section — the outbox, told honestly. It answers three questions:
/// is anything waiting, is anything stuck, and can the server hear us. One
/// widget renders it everywhere it appears: the full Sync screen (from the
/// outbox pill), a section of Settings, and the waiter's Me tab.
///
/// A refused command is ACTIONABLE here. The old client acked every 409 as
/// success, which is how work vanished silently; this section shows the
/// server's own sentence under the row and offers the two honest answers —
/// retry (all, because the core's retry is all-or-nothing) or discard (with
/// a confirm, because a discarded row never reaches the server).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart' show askManagerWith;
import 'package:feature_settings/src/sync_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Rows shown under WAITING before the section folds the rest into "N more"
/// — only in [SyncSection.compact] (Settings, Me); the Sync screen lists all.
const int _compactWaitingCap = 5;

/// Clock drift at which the chit times start to lie; the strip's banner
/// threshold, repeated here so Sync says the same thing.
const int _skewBannerMinutes = 5;

/// Localised label for an outbox op type. Every op the core enqueues has a
/// key (`every_queued_op_has_words` in the core); a wire name the till has
/// never heard of is shown humanised rather than raw, so the row still reads
/// as words.
String outboxOpLabel(MadarBridge bridge, String op) {
  final key = switch (op) {
    'open_till' || 'open_shift' => 'sync.op_open_till',
    'close_till' || 'close_shift' => 'sync.op_close_till',
    'create_order' => 'sync.op_create_order',
    'void_order' => 'sync.op_void_order',
    'cash_movement' => 'sync.op_cash_movement',
    'open_ticket' => 'sync.op_open_ticket',
    'ticket_add_round' => 'sync.op_ticket_add_round',
    'void_ticket' => 'sync.op_void_ticket',
    'settle_open_ticket' => 'sync.op_settle_open_ticket',
    'award_loyalty_points' when !kEdition => 'sync.op_award_loyalty_points',
    'attach_customer' => 'sync.op_attach_customer',
    'set_ticket_customer' => 'sync.op_set_ticket_customer',
    'lan_mirror' => 'sync.op_lan_mirror',
    'drawer_opened' => 'sync.op_drawer_opened',
    'record_discard' when !kEdition => 'sync.op_record_discard',
    _ => null,
  };
  if (key != null) return bridge.tr(key: key);
  // Named as the op is. Unknown to the core, the key comes back as it went.
  final named = 'sync.op_$op';
  final words = bridge.tr(key: named);
  return words == named ? op.replaceAll('_', ' ') : words;
}

/// The outbox ops a waiter's work produces — what "rounds waiting to send"
/// counts on the Me tab. A teller's queue holds sales and drawer movements
/// too; those are not a waiter's to worry about.
const Set<String> waiterOutboxOps = {
  'open_ticket',
  'ticket_add_round',
  'void_ticket',
};

/// A figure — a count, a clock time — set LTR in mono so it stays an island
/// inside Arabic text.
class SyncFigure extends StatelessWidget {
  const SyncFigure(this.text, {this.style, this.color, super.key});

  final String text;
  final TextStyle? style;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final base = style ?? MadarType.num;
    return Text(
      text,
      textDirection: TextDirection.ltr,
      style: base.copyWith(color: color ?? context.madarColors.textSecondary),
    );
  }
}

/// The section. Loads on mount; the health row reads the connection state,
/// so offline → online flips it without a pull-to-refresh.
class SyncSection extends ConsumerStatefulWidget {
  const SyncSection({
    this.compact = false,
    this.onSeeAll,
    this.waiterOnly = false,
    super.key,
  });

  /// Cap the waiting list and fold the rest behind [onSeeAll].
  final bool compact;

  /// Opens the full Sync screen; the "N more" row's target.
  final VoidCallback? onSeeAll;

  /// Show only the ops a waiter produced ([waiterOutboxOps]). The Me tab
  /// passes this; a waiter's queue is rounds, not drawer movements.
  final bool waiterOnly;

  @override
  ConsumerState<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends ConsumerState<SyncSection> {
  @override
  void initState() {
    super.initState();
    // Post-frame: notifier writes during initState land mid-build (crash).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(syncProvider.notifier).load());
    });
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.bridge;
    final state = ref.watch(syncProvider);
    final waiting = widget.waiterOnly
        ? state.waiting.where((i) => waiterOutboxOps.contains(i.opType))
        : state.waiting;
    final stuck = widget.waiterOnly
        ? state.stuck.where((i) => waiterOutboxOps.contains(i.opType))
        : state.stuck;
    final waitingRows = waiting.toList(growable: false);
    final stuckRows = stuck.toList(growable: false);
    final capped = widget.compact && waitingRows.length > _compactWaitingCap;
    final shown = capped
        ? waitingRows.sublist(0, _compactWaitingCap)
        : waitingRows;
    // A waiter's view hides a teller's stranded work: nothing they can do.
    final heldRows = widget.waiterOnly ? const <OutboxItemView>[] : state.held;
    final blocked = widget.waiterOnly ? 0 : state.blocked;
    final clear = waitingRows.isEmpty && stuckRows.isEmpty && blocked == 0;
    _HealthCard card({required bool saysClear}) => _HealthCard(
      pendingCount: waitingRows.length,
      clear: saysClear,
      compact: widget.compact,
    );
    final health = card(saysClear: clear);
    // A second payment is not sent again: a person clears it.
    final second = {
      if (stuckRows.isNotEmpty)
        for (final p in bridge.paidTwice()) p.id,
    };
    final retryable = stuckRows.any((r) => !second.contains(r.id));
    final queue = <Widget>[
      if (stuckRows.isNotEmpty) ...[
        MadarSectionHeader(
          text:
              '${bridge.tr(key: 'sync.stuck')} · '
              '${bridge.tr(key: 'sync.needs_you')}',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Space.md,
            children: [
              SyncFigure('${stuckRows.length}'),
              if (retryable)
                MadarButton(
                  label: bridge.tr(key: 'sync.retry_all'),
                  variant: MadarButtonVariant.ghost,
                  size: MadarButtonSize.compact,
                  glyph: MadarGlyph.refresh,
                  onTap: () =>
                      unawaited(ref.read(syncProvider.notifier).retryAll()),
                ),
            ],
          ),
        ),
        MadarCard(
          flush: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, item) in stuckRows.indexed) ...[
                if (index > 0) const MadarHairline.row(),
                _StuckItem(item: item),
              ],
            ],
          ),
        ),
      ],
      if (blocked > 0) ...[
        MadarSectionHeader(
          text: bridge.tr(key: 'sync.blocked'),
          trailing: SyncFigure('$blocked'),
        ),
        if (heldRows.isNotEmpty)
          MadarCard(
            flush: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, item) in heldRows.indexed) ...[
                  if (index > 0) const MadarHairline.row(),
                  _WaitingItem(item: item),
                ],
              ],
            ),
          ),
        const _BlockedCard(),
      ],
      if (waitingRows.isNotEmpty) ...[
        MadarSectionHeader(
          text: bridge.tr(key: 'sync.waiting'),
          trailing: SyncFigure('${waitingRows.length}'),
        ),
        MadarCard(
          flush: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, item) in shown.indexed) ...[
                if (index > 0) const MadarHairline.row(),
                _WaitingItem(item: item),
              ],
              if (capped) ...[
                const MadarHairline.row(),
                MadarListRow.nav(
                  title: bridge.tr(key: 'sync.more'),
                  valueText: MadarFormat.ltr(
                    '${waitingRows.length - _compactWaitingCap}',
                  ),
                  onTap: widget.onSeeAll,
                ),
              ],
            ],
          ),
        ),
      ],
    ];
    // Inside Settings and Me it is one block among others; the Sync screen has
    // the room to put the queue beside the connection.
    if (widget.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [health, ...queue],
      );
    }
    return MadarSplit(
      main: queue.isEmpty ? [const _NothingWaiting()] : queue,
      // The pane beside it already says there is nothing waiting.
      side: [card(saysClear: false)],
      narrow: [health, ...queue],
    );
  }
}

/// The queue's pane with nothing in it: the good answer, said plainly.
class _NothingWaiting extends ConsumerWidget {
  const _NothingWaiting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MadarCard(
      child: EmptyState(
        icon: 'checkmark.circle',
        title: ref.bridge.tr(key: 'sync.empty'),
      ),
    );
  }
}

/// Reachability + live updates + LAN on one row, the two banners that
/// change what the queue can do (auth parked, clock off), and the one
/// button: Sync now. When the queue is empty the row says so in one line —
/// no illustration.
class _HealthCard extends ConsumerWidget {
  const _HealthCard({
    required this.pendingCount,
    required this.clear,
    required this.compact,
  });

  final int pendingCount;
  final bool clear;

  /// Settings / Me render a compact strip; the full Sync screen has room for
  /// the rebuild action and what it does.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final repaired = ref.watch(
      tillConnectionProvider.select((c) => c.sync?.repairedTypes.length ?? 0),
    );
    final pushing = ref.watch(syncProvider.select((s) => s.pushing));
    final server = ref.watch(tillConnectionProvider.select((c) => c.server));
    final live = ref.watch(
      tillConnectionProvider.select((c) => c.realtime == RealtimeLink.live),
    );
    final authPaused = ref.watch(
      tillConnectionProvider.select((c) => c.authPaused),
    );
    // The device's own skew against the SERVER, and the largest difference a
    // branch PEER's catch-up frame showed. Either one means a clock in this
    // branch is wrong, and the peer one used to be invisible: a skewed tablet
    // was simply dropped out of catch-up while every screen said it was fine.
    final skew = ref.watch(
      tillConnectionProvider.select(
        (c) => c.clockSkewMinutes.abs() > c.lan.peerSkewMinutes.abs()
            ? c.clockSkewMinutes.abs()
            : c.lan.peerSkewMinutes.abs(),
      ),
    );
    final lanPeers = ref.watch(
      tillConnectionProvider.select((c) => c.lan.running ? c.lan.peers : 0),
    );
    final online = server == ServerReach.online;
    final String healthTitle;
    if (server == ServerReach.unknown) {
      healthTitle = bridge.tr(key: 'chrome.checking');
    } else if (!online) {
      healthTitle = bridge.tr(key: 'chrome.offline');
    } else {
      healthTitle =
          '${bridge.tr(key: 'chrome.online')} · '
          '${bridge.tr(key: live ? 'sync.live_on' : 'sync.live_off')}';
    }
    return MadarCard(
      flush: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MadarRow(
            title: healthTitle,
            subtitle: clear ? bridge.tr(key: 'sync.empty') : null,
            leading: MadarIconTile(
              server == ServerReach.offline
                  ? MadarGlyph.wifiOff
                  : MadarGlyph.wifi,
              tone: switch (server) {
                ServerReach.online => MadarTone.success,
                ServerReach.offline => MadarTone.warning,
                ServerReach.unknown => MadarTone.neutral,
              },
            ),
            trailing: lanPeers > 0
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Space.xs,
                    children: [
                      SyncFigure('$lanPeers'),
                      Text(
                        bridge.tr(key: 'settings.lan_peers'),
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  )
                : null,
          ),
          if (authPaused)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: NoticeBanner(
                text: bridge.tr(key: 'chrome.auth_paused'),
                tone: ChipTone.danger,
                icon: 'lock',
                trailing: BannerActionPill(
                  label: bridge.tr(key: 'chrome.auth_paused_action'),
                ),
                onTap: () => ref.read(reauthRequestProvider.notifier).request(),
              ),
            ),
          // The server serves the offline sign-in list only to a tablet
          // holding its own key (sweep 2026-12-11): an old-way tablet gets
          // one when a manager signs in on it once.
          if (bridge.offlineSignInNeedsManager())
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: NoticeBanner(
                text: bridge.tr(key: 'offline.needs_manager_setup'),
                icon: 'lock',
              ),
            ),
          // A repair is not a failure, but it is not nothing: a device that
          // keeps having to be rebuilt from the server is a device with a
          // problem, and healing in silence is what hid that.
          if (repaired > 0)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: NoticeBanner(
                text:
                    '${bridge.tr(key: 'sync.repaired')} · '
                    '$repaired',
                icon: 'shield',
              ),
            ),
          if (skew >= _skewBannerMinutes)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: NoticeBanner(
                text: bridge.tr(key: 'chrome.clock_skew'),
                icon: 'clock',
                trailing: SyncFigure('$skew′', color: colors.warning),
              ),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              Space.lg,
              0,
              Space.lg,
              Space.lg,
            ),
            child: MadarButton(
              label: bridge.tr(key: pushing ? 'sync.pushing' : 'sync.push'),
              glyph: MadarGlyph.refresh,
              // One ink button per surface: the queue's is this one. Where
              // the section sits inside Settings or Me it is still the one
              // action that changes something on the server.
              variant: pendingCount > 0
                  ? MadarButtonVariant.primary
                  : MadarButtonVariant.secondary,
              trailing: pendingCount > 0
                  ? SyncFigure(
                      '$pendingCount',
                      style: MadarType.numMd,
                      color: colors.textOnAccent,
                    )
                  : null,
              loading: pushing,
              onTap: () => unawaited(ref.read(syncProvider.notifier).syncNow()),
              // A long press downloads everything again, after a confirm that
              // says unsent sales stay. Not gated on a role: nobody signs in to
              // the POS with a manager role (managers only set the device up),
              // so a role gate left the long press dead for everyone.
              onLongPress: () => unawaited(confirmFullSync(context, ref)),
            ),
          ),
          // The same act, but FINDABLE. It was only ever a long press on Push
          // — a gesture nobody discovers and nothing announces, so the one
          // action that repairs a device that has drifted was effectively not
          // there. On the full Sync screen it is a plain button with a line
          // saying what it does; the long press stays for anyone used to it.
          if (!compact)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(
                Space.lg,
                0,
                Space.lg,
                Space.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  MadarButton(
                    label: bridge.tr(key: 'sync.rebuild'),
                    glyph: MadarGlyph.undo,
                    variant: MadarButtonVariant.ghost,
                    enabled: !pushing,
                    onTap: () => unawaited(confirmFullSync(context, ref)),
                  ),
                  Text(
                    bridge.tr(key: 'sync.rebuild_hint'),
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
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

/// Ask before downloading everything again; runs it on yes.
Future<void> confirmFullSync(BuildContext context, WidgetRef ref) async {
  final bridge = ref.read(bridgeProvider);
  final notifier = ref.read(syncProvider.notifier);
  final yes = await showMadarConfirm(
    context,
    title: bridge.tr(key: 'sync.full_confirm_title'),
    body: bridge.tr(key: 'sync.full_confirm_body'),
    confirmLabel: bridge.tr(key: 'sync.push'),
    cancelLabel: bridge.tr(key: 'common.cancel'),
  );
  if (yes) await notifier.syncFull();
}

/// A queued or in-flight item: what it is, when, how many tries, as a bill
/// row with its state pill.
class _WaitingItem extends ConsumerWidget {
  const _WaitingItem({required this.item});

  final OutboxItemView item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final sending = item.status == 'inflight';
    final tries = item.attempts;
    return MadarListRow.bill(
      title: outboxOpLabel(bridge, item.opType),
      meta: [
        MadarFormat.isolate(bridge.formatStamp(rfc3339: item.eventAt)),
        // A first try is not news; a second one is.
        if (tries > 1)
          '${MadarFormat.ltr('$tries')} ${bridge.tr(key: 'sync.tries')}',
      ].join(' · '),
      status: sending
          ? MadarStatus(bridge.tr(key: 'sync.sending'), tone: MadarTone.accent)
          : MadarStatus(bridge.tr(key: 'sync.queued')),
      chevron: false,
    );
  }
}

/// A refused item: the op, its time, the server's sentence, and Discard.
/// Retry is at the section head (all-or-nothing on the bridge).
class _StuckItem extends ConsumerWidget {
  const _StuckItem({required this.item});

  final OutboxItemView item;

  /// Money taken for a bill that was paid already: what became of it is a
  /// manager's word, as throwing any payment away is.
  Future<void> _closeSecond(
    BuildContext context,
    WidgetRef ref, {
    required bool inDrawer,
  }) async {
    final bridge = ref.read(bridgeProvider);
    final decision = bridge.decideDiscard(id: item.id);
    ApprovalView? approval;
    if (decision.outcome != 'allow') {
      final second = bridge
          .paidTwice()
          .where((p) => p.id == item.id)
          .firstOrNull;
      approval = await askManagerWith(
        context,
        reason: second?.words ?? decision.reason,
        who: second?.who ?? '',
        approve: (pin) =>
            bridge.approveSecondPayment(id: item.id, approverPin: pin),
      );
      if (approval == null) return;
    }
    await ref
        .read(syncProvider.notifier)
        .closeSecondPayment(item.id, inDrawer: inDrawer, approval: approval);
  }

  Future<void> _confirmDiscard(BuildContext context, WidgetRef ref) async {
    final bridge = ref.read(bridgeProvider);
    // Nobody throws money away blind: what goes, before the question is
    // answered.
    final what = [
      outboxOpLabel(bridge, item.opType),
      if (item.amountMinor case final minor?)
        MadarFormat.isolate(
          bridge.formatMoney(
            minor: minor,
            currency: ref.read(shellProvider).session?.currencyCode ?? '',
            signed: false,
          ),
        ),
      // Its parts keep their own order already; the line is the till's.
      ?item.about,
    ].join(' · ');
    final ok = await showMadarConfirm(
      context,
      title: bridge.tr(key: 'sync.discard_title'),
      // The core says what becomes of it: a manager's word has its own.
      body: '$what\n${bridge.discardQuestion(id: item.id)}',
      confirmLabel: bridge.tr(key: 'sync.discard'),
      cancelLabel: bridge.tr(key: 'common.cancel'),
    );
    if (!ok || !context.mounted) return;
    // A refused sale, refund or cash record is money the server never
    // booked: throwing it away is a manager's act (CORE-W2-3).
    final decision = bridge.decideDiscard(id: item.id);
    ApprovalView? approval;
    if (decision.outcome != 'allow') {
      approval = await askManagerWith(
        context,
        reason: decision.reason,
        approve: (pin) => bridge.approveDiscard(id: item.id, approverPin: pin),
      );
      if (approval == null) return;
    }
    await ref.read(syncProvider.notifier).discard(item.id, approval: approval);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    // A bill's payment, or the sale a refused bill became.
    final second =
        const {'settle_open_ticket', 'create_order'}.contains(item.opType)
        ? bridge.paidTwice().where((p) => p.id == item.id).firstOrNull
        : null;
    final sentence = second?.words ?? item.lastError?.trim() ?? '';
    Widget way(String key, {required bool inDrawer}) => MadarButton(
      key: ValueKey('second.$key'),
      label: bridge.tr(key: key),
      variant: MadarButtonVariant.secondary,
      onTap: () => unawaited(_closeSecond(context, ref, inDrawer: inDrawer)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MadarListRow.bill(
          title: outboxOpLabel(bridge, item.opType),
          meta: [
            MadarFormat.isolate(bridge.formatStamp(rfc3339: item.eventAt)),
            if (item.attempts > 1)
              '${MadarFormat.ltr('${item.attempts}')} ${bridge.tr(key: 'sync.tries')}',
          ].join(' · '),
          status: MadarStatus(
            bridge.tr(key: second == null ? 'sync.stuck' : 'sync.needs_you'),
            tone: MadarTone.danger,
          ),
          rail: MadarTone.danger,
          chevron: false,
          minor: item.amountMinor,
          currency: ref.watch(
            shellProvider.select((s) => s.session?.currencyCode ?? ''),
          ),
          metaLines: 2,
          detail: item.about,
          trailing: second != null
              ? null
              : MadarButton(
                  label: bridge.tr(key: 'sync.discard'),
                  variant: MadarButtonVariant.danger,
                  size: MadarButtonSize.compact,
                  glyph: MadarGlyph.trash,
                  onTap: () => unawaited(_confirmDiscard(context, ref)),
                ),
        ),
        // The server's own words — a dead item with no detail still gets a
        // sentence.
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.card,
            0,
            Space.card,
            Space.lg,
          ),
          child: MadarSaid(
            sentence.isEmpty ? bridge.tr(key: 'sync.refused') : sentence,
            style: MadarType.body.copyWith(color: colors.textPrimary),
          ),
        ),
        if (second != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              Space.card,
              0,
              Space.card,
              Space.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                if (second.who.isNotEmpty)
                  Text(
                    second.who,
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                if (!second.certain)
                  way('bill.payment_checked', inDrawer: false)
                else ...[
                  way('bill.money_returned', inDrawer: false),
                  if (second.cashMinor > 0)
                    way('bill.guest_left', inDrawer: true),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Work held behind a refused action — a sale, a void, drawer money, a
/// ticket, or the drawer's own CLOSE. What makes it held is the dependency,
/// which the rows above cannot show for themselves, so this card names the way
/// forward rather than leaving a queue that never drains. Behind a failed
/// shift opening, recovery needs an open drawer to move the work onto.
class _BlockedCard extends ConsumerWidget {
  const _BlockedCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    final hasTill = ref.watch(shellProvider.select((s) => s.tillOpen));
    final recovering = ref.watch(syncProvider.select((s) => s.recovering));
    final recovered = ref.watch(syncProvider.select((s) => s.recovered));
    final blocksClose = ref.watch(
      syncProvider.select((s) => s.heldBlocksClose),
    );
    final behindOpen = ref.watch(syncProvider.select((s) => s.heldBehindOpen));
    return MadarCard.column(
      children: [
        Text(
          bridge.tr(
            key: behindOpen ? 'sync.blocked_open_hint' : 'sync.blocked_hint',
          ),
          style: MadarType.bodySm.copyWith(color: colors.textSecondary),
        ),
        if (blocksClose)
          Text(
            bridge.tr(key: 'sync.blocked_close_warning'),
            style: MadarType.bodySm.copyWith(color: colors.warning),
          ),
        // Only a failed shift OPENING has a recovery of its own; anything else
        // held is freed by retrying or discarding the refused row above, which
        // the hint says. Offering "Recover stranded sales" there would be a
        // button that cannot help.
        if (behindOpen) ...[
          MadarButton(
            label: bridge.tr(key: 'sync.recover'),
            variant: MadarButtonVariant.secondary,
            glyph: MadarGlyph.undo,
            enabled: hasTill,
            tooltip: hasTill ? null : bridge.tr(key: 'sync.recover_need_shift'),
            loading: recovering,
            onTap: () => unawaited(ref.read(syncProvider.notifier).recover()),
          ),
          if (!hasTill)
            Text(
              bridge.tr(key: 'sync.recover_need_shift'),
              style: MadarType.bodySm.copyWith(color: colors.textSecondary),
            ),
        ],
        if (recovered != null)
          Row(
            spacing: Space.xs,
            children: [
              SyncFigure('$recovered', color: colors.success),
              Text(
                bridge.tr(key: 'sync.recovered'),
                style: MadarType.bodySm.copyWith(color: colors.success),
              ),
            ],
          ),
      ],
    );
  }
}
