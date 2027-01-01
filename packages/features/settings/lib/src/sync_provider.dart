/// Sync state — the Riverpod spine behind the Sync section (the full Sync
/// screen, the section inside Settings, and the waiter's Me tab all render
/// the same [SyncState]): the durable outbox rows and the busy flags of the
/// two manual pushes. Health (online, auth parked, counts) is the till's one
/// connection state; the rows reload whenever its counts move. Every drain /
/// retry / discard / recover refreshes the shell so its chrome re-reads.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart' show ChipTone;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Immutable sync state.
class SyncState {
  const SyncState({
    this.outbox = const [],
    this.pushing = false,
    this.recovering = false,
    this.recovered,
    this.connectionBlocked = 0,
  });

  /// The core's own count of held ops, from the connection state (the rows
  /// above can lag a beat behind it).
  final int connectionBlocked;

  /// The durable outbox: queued / in-flight / failed commands, oldest first.
  final List<OutboxItemView> outbox;

  // Whether a drawer is open (recovery re-points stranded sales onto the
  // CURRENT till, so without one it has nowhere to put them) is the
  // shell's — `shellProvider.till`, the one owner — never loaded here.

  /// A manual force-push is in flight (spins + disables Sync now).
  final bool pushing;

  /// A stranded-sales recovery is in flight.
  final bool recovering;

  /// How many rows the last recovery re-pointed; null until one has run.
  /// Shown once so the teller sees the tap did something.
  final int? recovered;

  /// Rows the server has refused — dead until someone retries or discards.
  List<OutboxItemView> get stuck =>
      outbox.where((item) => item.status == 'dead').toList(growable: false);

  /// Rows still on their way: queued or mid-send, and actually moving. A HELD
  /// row is queued too but nothing will send it, so it must not sit here
  /// looking like ordinary traffic — it gets its own section.
  List<OutboxItemView> get waiting => outbox
      .where((item) => item.status != 'dead' && !item.blocked)
      .toList(growable: false);

  /// Rows held behind a refused action: any op type, not just sales.
  List<OutboxItemView> get held =>
      outbox.where((item) => item.blocked).toList(growable: false);

  /// One of the held rows is the drawer's own close — the till cannot finish.
  bool get heldBlocksClose =>
      held.any((i) => i.opType == 'close_till' || i.opType == 'close_shift');

  /// The refused root is a shift opening, so recovery needs a fresh drawer.
  bool get heldBehindOpen =>
      stuck.any((i) => i.opType == 'open_till' || i.opType == 'open_shift');

  /// Whether any command is dead (shows Retry all).
  bool get hasFailed => stuck.isNotEmpty;

  /// Ops of any type held behind a refused action.
  int get blocked => held.isNotEmpty ? held.length : connectionBlocked;

  /// Nothing queued, nothing stuck, nothing stranded.
  bool get isClear => outbox.isEmpty && blocked == 0;

  /// Copy with the given fields replaced. `null` keeps the current value;
  /// [recovered] is replaced whole so a fresh load can clear it.
  SyncState copyWith({
    List<OutboxItemView>? outbox,
    int? connectionBlocked,
    bool? pushing,
    bool? recovering,
    int? recovered,
    bool clearRecovered = false,
  }) {
    return SyncState(
      outbox: outbox ?? this.outbox,
      connectionBlocked: connectionBlocked ?? this.connectionBlocked,
      pushing: pushing ?? this.pushing,
      recovering: recovering ?? this.recovering,
      recovered: clearRecovered ? null : (recovered ?? this.recovered),
    );
  }
}

/// The sync controller: load / retry / force-push / discard / recover.
class SyncNotifier extends Notifier<SyncState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  @override
  SyncState build() {
    // The rows follow the connection's counts: a drain moves `pending`, a
    // refusal moves `dead`, a held op moves `blocked`. Reload when any moves
    // so the lists and the Sync now count never go stale after a drain.
    ref.listen(
      tillConnectionProvider.select((c) => (c.pending, c.dead, c.blocked)),
      (_, next) {
        state = state.copyWith(connectionBlocked: next.$3);
        unawaited(load());
      },
    );
    // The core words a row, and why it was refused, as it reads it out.
    ref.listen(localeGenerationProvider, (_, _) => unawaited(load()));
    return SyncState(
      connectionBlocked: ref.read(tillConnectionProvider).blocked,
    );
  }

  /// Swallow bridge failures on best-effort calls (the natives'
  /// `runCatching`) — the inspector must render offline. A transport-class
  /// failure nudges the connectivity service (one debounced probe).
  Future<T?> _quiet<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on Exception catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
      return null;
    }
  }

  /// Re-read the outbox rows (health lives in the connection state).
  Future<void> load() async {
    final outbox = await _quiet(_bridge.listOutbox) ?? const <OutboxItemView>[];
    state = state.copyWith(outbox: outbox);
  }

  /// Requeue every FAILED (dead) command and try to send now. The core's
  /// retry is all-or-nothing — there is no per-row retry on the bridge — so
  /// the section offers one "Retry all".
  Future<void> retryAll() async {
    await _quiet(_bridge.retryOutbox);
    await load();
    ref.read(shellProvider.notifier).refresh();
  }

  /// Manual PUSH of the durable outbox — force-drains every QUEUED (not
  /// just failed) command, then pulls the catalogue. Pings first so a queue
  /// parked offline re-probes connectivity + the auth-park, then drains (the
  /// natives' `syncNow`). "Sync now" is also the catalogue refresh: the
  /// separate sync-menu button is gone. Concurrent taps ignored.
  Future<void> syncNow() async {
    if (state.pushing) return;
    state = state.copyWith(pushing: true, clearRecovered: true);
    try {
      await ref.read(tillConnectionProvider.notifier).checkNow();
      await _quiet(_bridge.syncNow);
      await _quiet(_bridge.refreshCatalog);
    } finally {
      state = state.copyWith(pushing: false);
    }
    await load();
    ref.read(tillConnectionProvider.notifier).sample();
    ref.read(shellProvider.notifier).refresh();
    ref.read(catalogTickProvider.notifier).bump();
  }

  /// Download everything again (long-press on Sync, a manager's act after a
  /// confirm). The core replaces what the server holds and keeps every row
  /// with an unsent change, so nothing waiting to send is lost.
  Future<void> syncFull() async {
    if (state.pushing) return;
    state = state.copyWith(pushing: true, clearRecovered: true);
    try {
      await ref.read(tillConnectionProvider.notifier).checkNow();
      await _quiet(_bridge.syncFull);
    } finally {
      state = state.copyWith(pushing: false);
    }
    await load();
    ref.read(tillConnectionProvider.notifier).sample();
    ref.read(shellProvider.notifier).refresh();
    ref.read(catalogTickProvider.notifier).bump();
  }

  /// Discard a single DEAD command (the teller gives up on it). The
  /// section confirms first — a discarded row is work that never reaches
  /// the server. A refused sale, refund or cash record carries the
  /// manager's [approval] when the person may not throw it away themselves
  /// (CORE-W2-3); the core reports it to the owner either way.
  Future<void> discard(String id, {ApprovalView? approval}) async {
    try {
      await _bridge.discardOutboxItem(id: id, approval: approval);
    } on MadarError catch (e) {
      // A refusal is said, not swallowed: the row stays, and the person
      // learns why (a stale decision, an approval for something else)
      // (review round 1, N1).
      ref
          .read(appToastProvider.notifier)
          .show(
            _bridge.humanMessage(e),
            tone: ChipTone.danger,
            icon: 'xmark.circle',
          );
    } on Exception catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
    }
    await load();
    ref.read(shellProvider.notifier).refresh();
  }

  /// Say what became of money taken for a bill that was paid already: given
  /// back, or ([inDrawer]) the guest has left and it stays in the drawer.
  Future<void> closeSecondPayment(
    String id, {
    required bool inDrawer,
    ApprovalView? approval,
  }) async {
    try {
      final done = await _bridge.closeSecondPayment(
        id: id,
        inDrawer: inDrawer,
        approval: approval,
      );
      // Cleared meanwhile, or on its way again: never a tap without a word.
      if (!done) {
        ref
            .read(appToastProvider.notifier)
            .show(
              _bridge.tr(key: 'bill.second_gone'),
              tone: ChipTone.warning,
              icon: 'exclamationmark.circle',
            );
      }
    } on MadarError catch (e) {
      ref
          .read(appToastProvider.notifier)
          .show(
            _bridge.humanMessage(e),
            tone: ChipTone.danger,
            icon: 'xmark.circle',
          );
    }
    await load();
    ref.read(shellProvider.notifier).refresh();
  }

  /// Retry the sales held behind a dead `open_till`. Tills are named by
  /// the id this device minted, so nothing needs re-pointing: the till's
  /// dead commands are sent again, in order. Needs this person's till.
  Future<void> recover() async {
    if (state.recovering) return;
    state = state.copyWith(recovering: true, clearRecovered: true);
    int? count;
    try {
      // THE till, from its one owner.
      final till = ref.read(shellProvider).till;
      if (till != null) {
        count = await _quiet(() => _bridge.retryTillOutbox(tillId: till.id));
      }
    } finally {
      state = state.copyWith(recovering: false, recovered: count ?? 0);
    }
    await load();
    ref.read(shellProvider.notifier).refresh();
  }
}

/// The sync section's state provider.
final syncProvider = NotifierProvider<SyncNotifier, SyncState>(
  SyncNotifier.new,
);
