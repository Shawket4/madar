/// The one line that says how the sync started by opening a till is going:
/// "Syncing…", "Up to date", or why the data may be stale with a Retry.
///
/// Opening a till drains the outbox and pulls what changed (the core does
/// it, in the background). The teller sells straight away — so this line
/// never disables anything; it only tells.
///
/// The core owns the state (`syncOnTillOpenStatus`) and judges it against the
/// one sync state: a run that failed at open reads `done` once a later pull
/// answered it, and while it is stale its reason is what is wrong now. The
/// strip only words that answer. It re-reads when the core says it moved (the
/// `sync.status` tick), and never polls.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// How long after a finished sync the sell header keeps saying so.
const Duration tillSyncHeaderLinger = Duration(minutes: 1);

/// The strip's state: the core's last word, and a retry in flight.
@immutable
class TillSyncState {
  /// Creates the strip state.
  const TillSyncState({this.view, this.retrying = false, this.noMenu = false});

  /// The core's view; null until first read (or when it could not be read).
  final TillOpenSyncView? view;

  /// A manual Retry is running.
  final bool retrying;

  /// The menu is not on this device: nothing to call up to date.
  final bool noMenu;
}

/// Reads the sync-on-open status from the core and retries on request.
class TillSyncNotifier extends Notifier<TillSyncState> {
  bool _disposed = false;
  bool _menuSeen = false;
  late MadarBridge _bridge;

  @override
  TillSyncState build() {
    _bridge = ref.read(bridgeProvider);
    ref
      ..onDispose(() => _disposed = true)
      ..listen(syncTickProvider, (_, _) => unawaited(read()))
      // The menu landing is what ends "no menu yet".
      ..listen(catalogTickProvider, (_, _) => unawaited(read()))
      // Opening or closing a till moves the route; the sync it started is
      // then the one to show.
      ..listen(shellProvider, (_, _) => unawaited(read()))
      ..listen(
        tillConnectionProvider.select((c) => c.isOnline),
        (_, _) => unawaited(read()),
      );
    unawaited(Future<void>.microtask(read));
    return const TillSyncState();
  }

  /// Re-read the core's status.
  Future<void> read() async {
    TillOpenSyncView? view;
    try {
      view = await Future<TillOpenSyncView>.sync(
        () => _bridge.syncOnTillOpenStatus(),
      );
    } on Object catch (_) {
      return;
    }
    final noMenu = await _noMenu();
    if (_disposed) return;
    state = TillSyncState(view: view, retrying: state.retrying, noMenu: noMenu);
  }

  /// Whether this device holds no menu. Asked only until one is here; when the
  /// core cannot say, it is not claimed.
  Future<bool> _noMenu() async {
    if (_menuSeen) return false;
    try {
      final items = await _bridge.listMenuItems();
      _menuSeen = items.isNotEmpty;
      return items.isEmpty;
    } on Object catch (_) {
      return false;
    }
  }

  /// Retry an incremental sync (the stale line's action).
  Future<void> retry() async {
    if (state.retrying) return;
    state = TillSyncState(
      view: state.view,
      retrying: true,
      noMenu: state.noMenu,
    );
    try {
      await _bridge.syncNow();
    } on Object catch (_) {
      // The status the core reports next says what went wrong.
    }
    if (_disposed) return;
    state = TillSyncState(view: state.view, noMenu: state.noMenu);
    await read();
  }
}

/// The sync-on-open strip's state, shared by every strip on screen.
final NotifierProvider<TillSyncNotifier, TillSyncState> tillSyncProvider =
    NotifierProvider.autoDispose<TillSyncNotifier, TillSyncState>(
      TillSyncNotifier.new,
    );

/// Whether the sell header should still show the strip at [now]: while
/// running or stale, and for [tillSyncHeaderLinger] after it finished.
bool tillSyncShowsInHeader(TillOpenSyncView? view, DateTime now) {
  if (view == null || view.tillId == null) return false;
  if (view.state != 'done') return true;
  final finished = DateTime.tryParse(view.finishedAt ?? '');
  if (finished == null) return false;
  return now.difference(finished) < tillSyncHeaderLinger;
}

/// The one-line sync strip. [headerOnly] hides it once the sync after
/// opening has been done for a minute (the sell header); the Open till
/// screen shows it whenever the core has something to say.
class TillSyncStrip extends ConsumerWidget {
  /// Creates the strip.
  const TillSyncStrip({
    super.key,
    this.headerOnly = false,
    this.asCard = false,
    this.now,
  });

  /// A card of its own beside the opening form, instead of a line in a
  /// header. It always has something to say there: before the core reports a
  /// sync, whether this till reaches the server.
  final bool asCard;

  /// Hide once finished for [tillSyncHeaderLinger].
  final bool headerOnly;

  /// The clock, for tests; null reads the wall clock.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    final bridge = ref.bridge;
    String t(String key) => bridge.tr(key: key);
    final view = ref.watch(tillSyncProvider.select((s) => s.view));
    final retrying = ref.watch(tillSyncProvider.select((s) => s.retrying));
    final noMenu = ref.watch(tillSyncProvider.select((s) => s.noMenu));
    final pending = ref.watch(tillConnectionProvider.select((c) => c.pending));
    final refused = ref.watch(tillConnectionProvider.select((c) => c.dead));
    if (view == null) {
      return asCard ? const _ReachCard() : const SizedBox.shrink();
    }
    if (headerOnly &&
        !tillSyncShowsInHeader(view, (now ?? DateTime.now).call())) {
      return const SizedBox.shrink();
    }

    final running = view.state == 'running' || retrying;
    final stale = !running && view.state == 'stale';
    final String text;
    final MadarTone tone;
    if (running) {
      text = t('sync.running');
      tone = MadarTone.accent;
    } else if (stale) {
      final at = view.finishedAt ?? view.startedAt;
      text = switch (view.staleReason) {
        'offline' => t('sync.stale_offline').replaceAll(
          '{time}',
          at == null
              ? '—'
              : MadarFormat.isolate(bridge.formatStamp(rfc3339: at)),
        ),
        'checksum_mismatch' => t('sync.stale_checksum'),
        // What failed, in plain words, where the core knows it.
        'server_error' ||
        'http_error' ||
        'resync_failed' => t('sync.stale_server'),
        'auth_expired' => t('sync.stale_auth'),
        'forbidden' => t('sync.stale_forbidden'),
        'throttled' => t('sync.stale_throttled'),
        'decode' => t('sync.stale_decode'),
        'never_synced' => t('sync.freshness_never_synced'),
        'newer_build' => t('sync.store_newer_build'),
        'refused' => t(
          'sync.stale_refused',
        ).replaceAll('{count}', MadarFormat.ltr('$refused')),
        _ => t('sync.stale_error'),
      };
      tone = MadarTone.warning;
    } else if (noMenu) {
      text = t('order.empty_desc');
      tone = MadarTone.warning;
    } else {
      text = t('sync.done');
      tone = MadarTone.success;
    }

    // Retry runs the outbox pump and a pull (`syncNow`). It cannot bring back
    // what the server refused: that line points to Sync.
    final retry = stale && view.staleReason != 'refused'
        ? MadarButton(
            label: t('sync.retry'),
            variant: asCard
                ? MadarButtonVariant.secondary
                : MadarButtonVariant.ghost,
            size: MadarButtonSize.compact,
            onTap: () => unawaited(ref.read(tillSyncProvider.notifier).retry()),
          )
        : null;
    if (asCard) {
      return Semantics(
        liveRegion: true,
        label: text,
        child: _SyncCard(
          glyph: running ? null : MadarStatus.glyphFor(tone),
          tone: tone,
          text: text,
          pending: pending,
          trailing: retry,
        ),
      );
    }

    return Semantics(
      liveRegion: true,
      label: text,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Space.xxl + Space.lg),
        child: Row(
          spacing: Space.sm,
          children: [
            if (running)
              MadarSpinner(size: IconSize.sm, color: tone.color(colors))
            else
              MadarGlyphIcon(
                MadarStatus.glyphFor(tone),
                size: IconSize.sm,
                color: tone.color(colors),
              ),
            Flexible(
              child: MadarClippedText(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MadarType.bodySm.copyWith(color: colors.textSecondary),
              ),
            ),
            if (pending > 0)
              Text(
                t(
                  'sync.pending_count',
                ).replaceAll('{count}', MadarFormat.ltr('$pending')),
                maxLines: 1,
                style: MadarType.bodySm.copyWith(color: colors.textMuted),
              ),
            ?retry,
          ],
        ),
      ),
    );
  }
}

/// Whether this till reaches the server, before any sync has been reported.
class _ReachCard extends ConsumerWidget {
  const _ReachCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final server = ref.watch(tillConnectionProvider.select((c) => c.server));
    final pending = ref.watch(tillConnectionProvider.select((c) => c.pending));
    if (server == ServerReach.unknown) return const SizedBox.shrink();
    final online = server == ServerReach.online;
    return _SyncCard(
      glyph: online ? MadarGlyph.wifi : MadarGlyph.wifiOff,
      tone: online ? MadarTone.success : MadarTone.warning,
      text: bridge.tr(key: online ? 'chrome.online' : 'chrome.offline'),
      pending: pending,
    );
  }
}

/// The strip's words as a card: a toned tile, what the sync did, and what is
/// still waiting to go.
class _SyncCard extends ConsumerWidget {
  const _SyncCard({
    required this.glyph,
    required this.tone,
    required this.text,
    required this.pending,
    this.trailing,
  });

  /// Null while it is working: a spinner takes the tile's place.
  final MadarGlyph? glyph;
  final MadarTone tone;
  final String text;
  final int pending;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.madarColors;
    return MadarCard(
      child: Row(
        spacing: Space.md,
        children: [
          if (glyph case final glyph?)
            MadarIconTile(glyph, tone: tone)
          else
            SizedBox.square(
              dimension: MadarIconTile.side,
              child: Center(child: MadarSpinner(color: tone.color(colors))),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Two lines: what went wrong is worth reading whole.
                MadarClippedText(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.title.copyWith(color: colors.textPrimary),
                ),
                if (pending > 0)
                  Text(
                    ref.bridge
                        .tr(key: 'sync.pending_count')
                        .replaceAll('{count}', MadarFormat.ltr('$pending')),
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
