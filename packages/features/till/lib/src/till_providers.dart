/// The till feature's Riverpod spine — one `Notifier` per surface, mirroring
/// the natives' per-screen state: the Till home (the drawer's figures and
/// every drawer at the branch for a manager), the open-till form (prefill +
/// connectivity heartbeat), the close-till count (expected drawer +
/// variance), the cash in/out ledger, the till-history list (+ per-row
/// report prefetch), and the Z-report preview sheet (report / orders / print
/// feedback). All bridge calls go through [bridgeProvider]; any call that can
/// move `app_route()` or the drawer hands off to [shellProvider]'s
/// `refresh()`.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart' show ChipTone;
import 'package:feature_checkout/feature_checkout.dart'
    show MoneyWaysNotifier, hubCodeOf, moneyWaysProvider, openCashDrawer;
import 'package:feature_till/src/figures_hidden.dart' show figuresHiddenKey;
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
// Family TYPE annotations moved to the misc library in Riverpod 3.
import 'package:flutter_riverpod/misc.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// ESC/POS character columns (natives: renderTillReport(..., 32u, ...)).
const int _printWidth = 32;

/// copyWith sentinel so nullable fields can be cleared explicitly.
const Object _unset = Object();

/// A bridge failure in the core's words, for a load that failed.
UiText _failure(Object e) =>
    e is MadarError ? UiText.error(e) : const UiText.key('err.generic');

// Which till is open is never loaded here: it is the shell's
// (`shellProvider.till`, fed by the core's `own_open_till()`), the one owner
// every surface reads. Each notifier below used to load its own copy with
// `currentTill()` / `refreshTill()` at its own moment, and the copies drifted
// from the route and from each other (owner report 2026-09-25). A reconcile
// goes through `ShellNotifier.reconcileTill`, which re-reads the owner.

// ─── Till home ───────────────────────────────────────────────────────────────

/// The Till tab's state: the drawer (till + till name), this till's
/// headline figures (sales from the queue-merged orders, cash in till from the
/// report), the movement ledger, and — for a manager — every drawer at the
/// branch.
@immutable
class TillState {
  /// Creates the Till state.
  const TillState({
    this.loading = true,
    this.branchTills = const [],
    this.notice,
    this.forceClosingId,
    this.report,
    this.stats,
    this.queuedOrders = 0,
    this.movements = const [],
    this.isManager = false,
    this.canForceClose = false,
    this.drawers = const [],
    this.drawerReportLoadingId,
    this.printingX = false,
  });

  /// An X report is being fetched and sent — a second tap is ignored.
  final bool printingX;

  /// The first load has not resolved the till yet.
  final bool loading;

  /// Every open till at the branch (server list merged with LAN adverts by
  /// the core), this device's first.
  final List<BranchOpenTillView> branchTills;

  /// Bills left open at the branch (null when there are none).
  final OpenBillsNoticeView? notice;

  /// The till a manager is force-closing (row spinner), or null.
  final String? forceClosingId;

  /// This till's report (expected cash, per-method lines); null while it
  /// loads or when the till is not open.
  final TillReportView? report;

  /// Sales total + order count over the queue-merged orders (voids
  /// excluded); null until loaded.
  final TillStatsView? stats;

  /// How many of this till's orders are still in the outbox.
  final int queuedOrders;

  /// The open till's cash movements, newest first.
  final List<CashMovementView> movements;

  /// The signed-in person sees every drawer at the branch
  /// (`till.read.branch`).
  final bool isManager;

  /// The signed-in person may force-close another device's till
  /// (`till.force_close`).
  final bool canForceClose;

  /// Every till at the branch (managers only): open ones first.
  final List<TillSummaryView> drawers;

  /// The drawer whose report is being fetched (row spinner), or null.
  final String? drawerReportLoadingId;

  // What this tab has to say (a refused report, a print, a pay-out notice)
  // is the app's one toast (`appToastProvider`), not kept here: a toast drawn
  // on this tab was lost whenever another tab was in front.

  /// Copies with the given overrides (nullables clear through the sentinel).
  TillState copyWith({
    bool? loading,
    List<BranchOpenTillView>? branchTills,
    Object? notice = _unset,
    Object? forceClosingId = _unset,
    Object? report = _unset,
    Object? stats = _unset,
    int? queuedOrders,
    List<CashMovementView>? movements,
    bool? isManager,
    bool? canForceClose,
    List<TillSummaryView>? drawers,
    Object? drawerReportLoadingId = _unset,
    bool? printingX,
  }) {
    return TillState(
      printingX: printingX ?? this.printingX,
      loading: loading ?? this.loading,
      branchTills: branchTills ?? this.branchTills,
      notice: notice == _unset ? this.notice : notice as OpenBillsNoticeView?,
      forceClosingId: forceClosingId == _unset
          ? this.forceClosingId
          : forceClosingId as String?,
      report: report == _unset ? this.report : report as TillReportView?,
      stats: stats == _unset ? this.stats : stats as TillStatsView?,
      queuedOrders: queuedOrders ?? this.queuedOrders,
      movements: movements ?? this.movements,
      isManager: isManager ?? this.isManager,
      canForceClose: canForceClose ?? this.canForceClose,
      drawers: drawers ?? this.drawers,
      drawerReportLoadingId: drawerReportLoadingId == _unset
          ? this.drawerReportLoadingId
          : drawerReportLoadingId as String?,
    );
  }
}

/// The Till tab's controller. Loads the drawer on entry and again whenever
/// the shell's truth moves (a till opened or closed, a re-login) or the
/// device's connectivity changes — the figures on this tab are the ones a
/// teller reconciles against, so they must never be a stale first read.
class TillNotifier extends Notifier<TillState> {
  bool _disposed = false;
  late MadarBridge _bridge;

  /// The app's one toast — held, so a print answered after this
  /// auto-disposed tab went away is still said.
  late AppToastNotifier _toasts;

  @override
  TillState build() {
    _bridge = ref.read(bridgeProvider);
    _toasts = ref.read(appToastProvider.notifier);
    ref
      ..onDispose(() => _disposed = true)
      // The shell re-reads route + session after every state-moving bridge
      // call (open, close, sign-in). Each of those changes what this tab
      // shows, so it is the one signal to reload on.
      ..listen(shellProvider, (_, _) => unawaited(refresh()))
      // The drawer moved (a pay in/out, a sale, refund, void) without the
      // route or session changing — the shell listener above never fires
      // for it, which left expected cash stale until a screen change.
      ..listen(drawerTickProvider, (_, _) => unawaited(refresh()))
      // The core words what it lists: read again in the new language.
      ..listen(localeGenerationProvider, (_, _) => unawaited(refresh()));
    unawaited(Future<void>.microtask(refresh));
    return TillState(
      isManager: _bridge.can(cap: Cap.tillReadBranch),
      canForceClose: mayForceClose(_bridge),
    );
  }

  /// Reload everything the tab shows. The figures load in parallel; each
  /// degrades on its own so one failing call cannot blank the tab.
  Future<void> refresh() async {
    final isManager = _bridge.can(cap: Cap.tillReadBranch);
    // Reconcile through the ONE owner, then read it: whatever the core
    // decides about the till reaches every screen at once, not this tab only.
    await ref.read(shellProvider.notifier).reconcileTill();
    if (_disposed) return;
    final open = ref.read(shellProvider).tillOpen;
    final (branchTills, report, orders, movements, drawers, notice) = await (
      _quiet(_bridge.branchOpenTills),
      open ? _quiet(_bridge.tillReport) : Future<TillReportView?>.value(),
      open
          ? _quiet(_bridge.listTillOrders)
          : Future<List<OrderSummaryView>?>.value(),
      open
          ? _quiet(_bridge.listCashMovements)
          : Future<List<CashMovementView>?>.value(),
      isManager
          ? _quiet(_bridge.listTills)
          : Future<List<TillSummaryView>?>.value(),
      _quiet(_bridge.openBillsNotice),
    ).wait;
    if (_disposed) return;
    // Stats are computed in the core over the orders the till just listed —
    // the same queue-merged set the Orders row counts.
    // `till.cash_spot_check` is "may see this till's money figures": the core
    // refuses `tillStatsChecked` without it, so the tab does not ask.
    TillStatsView? stats;
    if (orders != null && _bridge.tillFiguresVisible()) {
      stats = await _quiet(() => _bridge.tillStatsChecked(orders: orders));
      if (_disposed) return;
    }
    final branchDrawers = drawers ?? const <TillSummaryView>[];
    state = state.copyWith(
      loading: false,
      branchTills: branchTills ?? const [],
      notice: notice,
      report: report,
      stats: stats,
      queuedOrders: orders?.where((o) => o.queued).length ?? 0,
      movements: movements ?? const [],
      isManager: isManager,
      canForceClose: mayForceClose(_bridge),
      // Open drawers first — the manager is here to see who is on a till
      // right now; the closed ones are history.
      drawers: [
        ...branchDrawers.where((s) => s.isOpen),
        ...branchDrawers.where((s) => !s.isOpen),
      ],
    );
    _sayPayOutNotices();
  }

  /// A queued pay-out whose expense-advance tag the server refused was
  /// recorded without it (D10): the core's sentence, shown once. A local
  /// read; nothing to say is the usual answer.
  void _sayPayOutNotices() {
    final List<String> said;
    try {
      said = _bridge.takePayOutNotices();
    } on Object {
      return;
    }
    if (said.isEmpty) return;
    // Drained: the core hands each sentence over once. The app's toast shows
    // it over whichever tab is in front — this runs on any drawer tick.
    _toasts.show(
      said.join('\n'),
      tone: ChipTone.warning,
      icon: 'exclamationmark.triangle',
    );
  }

  /// A manager tapped a drawer: fetch its report for the shared preview
  /// sheet (spinner on the row, toast on failure). Returns null while another
  /// row is busy or on failure; the SCREEN presents the sheet.
  Future<TillReportView?> fetchDrawerReport(String tillId) async {
    if (state.drawerReportLoadingId != null) return null;
    state = state.copyWith(drawerReportLoadingId: tillId);
    try {
      final report = await _bridge.tillReportFor(tillId: tillId);
      if (!_disposed) state = state.copyWith(drawerReportLoadingId: null);
      return report;
    } on Exception catch (e) {
      if (_disposed) return null;
      final blind = e is MadarError_Forbidden;
      state = state.copyWith(drawerReportLoadingId: null);
      _toasts.show(
        _bridge.tr(
          key: blind
              ? figuresHiddenKey(
                  closed: state.drawers.any((d) => d.id == tillId && !d.isOpen),
                )
              : 'err.generic',
        ),
        tone: blind ? ChipTone.warning : ChipTone.danger,
        icon: blind ? 'lock' : 'xmark.circle',
      );
      return null;
    }
  }

  /// A manager force-closes another person's till from the branch list
  /// (they left it open on a device nobody can reach). Returns true on
  /// success; the list re-reads either way.
  ///
  /// When a record of that till is stuck (the server refused it, or it waits
  /// behind one it refused), the core names it instead of closing on figures
  /// that miss it: those words come back for the screen to show with a way to
  /// Sync, where it is retried or discarded (P1 review S5). Otherwise null.
  ///
  /// [askManager]: this person may not do it alone, and the shop has a main
  /// device to check a manager's PIN: asked for once, on the same screen.
  Future<String?> forceClose(
    String tillId,
    String reason, {
    Future<ApprovalView?> Function(String why)? askManager,
  }) async {
    if (state.forceClosingId != null) return null;
    state = state.copyWith(forceClosingId: tillId);
    try {
      final done = await forceCloseAsking(_bridge, tillId, reason, askManager);
      if (_disposed) return null;
      state = state.copyWith(forceClosingId: null);
      if (!done) return null;
      await refresh();
      return null;
    } on MadarError_Forbidden catch (e) {
      if (_disposed) return null;
      state = state.copyWith(forceClosingId: null);
      if (e.resource == 'TILL_STUCK') return e.action;
      _toasts.show(
        _failure(e).of(_bridge),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return null;
    } on Exception catch (e) {
      if (_disposed) return null;
      state = state.copyWith(forceClosingId: null);
      _toasts.show(
        _failure(e).of(_bridge),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return null;
    }
  }

  /// Print the X report — the mid-till read — straight to the bound
  /// printer, with no screen in between.
  ///
  /// Tapping "Print X" used to open the preview sheet, so the one control
  /// literally labelled *Print* did not print: it took two more taps. The
  /// preview is still there on a long press, for the times the shape wants
  /// checking before paper is spent on it, but the tap does what it says.
  ///
  /// Summary only, never the per-order breakdown: an X mid-till is a read
  /// of the drawer, and the expanded form belongs to the Z at close.
  ///
  /// The report is read FRESH at the tap, never the one cached on the tab:
  /// a tap while the tab was still loading used to do nothing, and a tap
  /// after a sale printed the drawer as it stood at the last reload. A tap
  /// while one is already printing is ignored instead of printing twice.
  Future<void> printX() async {
    if (state.printingX) return;
    if (!_bridge.tillFiguresVisible()) {
      // The live figures are not this person's to see or to print; Cash spot
      // is where a manager's PIN unlocks one look.
      _tillToast('spot.blind', tone: ChipTone.warning, icon: 'lock');
      return;
    }
    final tx = ref.read(printerServiceProvider).activeTransport();
    if (tx == null) {
      _tillToast('receipt.no_printer', tone: ChipTone.warning, icon: 'printer');
      return;
    }
    state = state.copyWith(printingX: true);
    final config = _bridge.deviceConfig();
    try {
      final report = await _bridge.tillReport();
      final bytes = await _bridge.renderTillReport(
        report: report,
        storeName: config.branchName ?? '',
        currency: _bridge.currentSession()?.currencyCode ?? '',
        width: _printWidth,
        brand: config.printerBrand == 'star'
            ? PrinterBrand.star
            : PrinterBrand.epson,
        orders: const <OrderSummaryView>[],
      );
      await tx.send(bytes);
      if (!_disposed) {
        state = state.copyWith(report: report, printingX: false);
        _tillToast(
          'receipt.printed',
          tone: ChipTone.success,
          icon: 'checkmark.circle',
        );
      }
    } on Exception catch (_) {
      if (!_disposed) {
        state = state.copyWith(printingX: false);
        _tillToast(
          'receipt.print_failed',
          tone: ChipTone.danger,
          icon: 'xmark.circle',
        );
      }
    }
  }

  void _tillToast(String key, {required ChipTone tone, required String icon}) =>
      _toasts.show(
        _bridge.tr(key: key),
        tone: tone,
        icon: icon,
      );

  /// Run a bridge read, degrading a failure to null (the natives'
  /// `getOrNull`) — the tab shows a dash, not an error, for one figure.
  static Future<T?> _quiet<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on Object catch (_) {
      return null;
    }
  }
}

/// Till tab state (auto-disposed with the tab so a re-entry reloads).
/// Dawam is on for this org (minor #40): the till offers "Clock in/out"
/// and the pay-out's "Expense advance to" only then. A local read: OFF until
/// the server has said the module is on (the core reads the org's modules at
/// sign-in), and off on a plan without Dawam (Free). A bridge that cannot
/// answer at all keeps both offered, and the server still decides.
bool tillDawamOn(MadarBridge bridge) {
  if (kEdition) return false;
  try {
    return bridge.tillDawamOn();
  } on Object {
    return true;
  }
}

final NotifierProvider<TillNotifier, TillState> tillProvider =
    NotifierProvider.autoDispose<TillNotifier, TillState>(TillNotifier.new);

// ─── Open till ──────────────────────────────────────────────────────────────

/// Open-till form state: the count, the carried-over suggestion, the busy /
/// error pair, and the top-pinned connectivity chrome.
@immutable
class OpenTillState {
  /// Creates the open-till state.
  const OpenTillState({
    this.openingMinor = 0,
    this.suggestedMinor = 0,
    this.carryoverMinor,
    this.carryoverUnknown = false,
    this.busy = false,
    this.error,
    this.hubCode,
    this.elsewhere,
    this.notice,
    this.isManager = false,
    this.forceClosing = false,
  });

  /// The person's till is open on ANOTHER device (the server or a LAN peer
  /// said so): opening here is blocked until it is closed there — or a
  /// manager force-closes it. Null when nothing blocks.
  final TillElsewhereView? elsewhere;

  /// Bills left open at the branch since the last till closed, or null when
  /// there are none.
  final OpenBillsNoticeView? notice;

  /// The signed-in person may force-close a till from another device.
  final bool isManager;

  /// A force-close is in flight.
  final bool forceClosing;

  /// The teller's opening count, minor units.
  final int openingMinor;

  /// Suggested opening count, minor units: the drawer's last declared close,
  /// else the branch's standard float.
  final int suggestedMinor;

  /// The drawer's last DECLARED close (0 included), or null when the
  /// suggestion is only the standard float. The server compares an opening
  /// with exactly this, so it is the only figure a reason is asked against.
  final int? carryoverMinor;

  /// This device does not know the drawer's last close yet (before its first
  /// look at the branch's tills, or just after an update): a reason is asked
  /// whatever the count, rather than skipped (review round 1, N3).
  final bool carryoverUnknown;

  /// An openTill call is in flight.
  final bool busy;

  /// The last submit error (human message), or null.
  final UiText? error;

  /// The shop's main device said no (`HUB_…`): a manager may go past it.
  final String? hubCode;

  /// The count deviates from the drawer's last declared close (0 included)
  /// → a reason is required, exactly when the server records it as edited.
  /// A float-only suggestion never asks: the server has nothing to compare.
  bool get needsReason =>
      carryoverUnknown ||
      (carryoverMinor != null && openingMinor != carryoverMinor);

  /// Copies with the given overrides ([error] clears through the sentinel).
  OpenTillState copyWith({
    int? openingMinor,
    int? suggestedMinor,
    Object? carryoverMinor = _unset,
    bool? carryoverUnknown,
    bool? busy,
    Object? error = _unset,
    Object? hubCode = _unset,
    Object? elsewhere = _unset,
    Object? notice = _unset,
    bool? isManager,
    bool? forceClosing,
  }) {
    return OpenTillState(
      elsewhere: elsewhere == _unset
          ? this.elsewhere
          : elsewhere as TillElsewhereView?,
      notice: notice == _unset ? this.notice : notice as OpenBillsNoticeView?,
      isManager: isManager ?? this.isManager,
      forceClosing: forceClosing ?? this.forceClosing,
      openingMinor: openingMinor ?? this.openingMinor,
      suggestedMinor: suggestedMinor ?? this.suggestedMinor,
      carryoverMinor: carryoverMinor == _unset
          ? this.carryoverMinor
          : carryoverMinor as int?,
      carryoverUnknown: carryoverUnknown ?? this.carryoverUnknown,
      busy: busy ?? this.busy,
      error: error == _unset ? this.error : error as UiText?,
      hubCode: hubCode == _unset ? this.hubCode : hubCode as String?,
    );
  }
}

/// The open-till surface controller. On entry it reconciles the device's
/// till (adopting an already-open one — hand-off to the shell) and primes the
/// carried-over prefill. Connectivity comes from the one connection state — no
/// screen-local copy or polling.
class OpenTillNotifier extends Notifier<OpenTillState> {
  bool _disposed = false;
  Future<void>? _learning;
  late MadarBridge _bridge;

  @override
  OpenTillState build() {
    _bridge = ref.read(bridgeProvider);
    ref
      ..onDispose(() => _disposed = true)
      // A teller who landed here offline re-adopts their active till on the
      // offline→online edge (the connection state counts every one).
      ..listen(tillConnectionProvider.select((c) => c.reconnects), (_, _) {
        unawaited(_onReconnect());
      })
      // A new till is on this form before the branch's tills have landed.
      ..listen(syncTickProvider, (_, _) => unawaited(_learnLastClose()));
    // Prime the prefill on entry (reconcile FIRST — it adopts an already-open
    // till so a teller who lands here never opens a SECOND till on top of a
    // live one), plus one forced reachability check (the old code pinged on
    // entry). Kicked off a microtask late so build() finishes first.
    unawaited(
      Future<void>.microtask(() {
        if (_disposed) return;
        unawaited(_prime());
        ref.read(tillConnectionProvider.notifier).requestCheck(force: true);
      }),
    );
    return OpenTillState(
      // Offered only to someone who may force-close a till elsewhere.
      isManager: _bridge.can(cap: Cap.tillForceClose),
    );
  }

  /// Back online: re-adopt the server's till, then look for one elsewhere.
  Future<void> _onReconnect() async {
    if (_bridge.currentSession() == null) return;
    await _reconcileTill();
    if (_disposed) return;
    await _checkElsewhere();
  }

  /// The teller edited the count.
  void setAmount(int minor) => state = state.copyWith(openingMinor: minor);

  Future<void> _prime() async {
    await _reconcileTill();
    if (_disposed) return;
    await (_loadPrefill(), _checkElsewhere(), _loadNotice()).wait;
  }

  /// Ask the core whether this person's till is already open on another
  /// device — the server when online, LAN peers otherwise. Answering "no"
  /// when neither can say is the core's call (opening is then allowed and
  /// marked unverified); the screen only shows what it is told.
  Future<void> _checkElsewhere() async {
    TillElsewhereView? elsewhere;
    try {
      elsewhere = await _bridge.checkTillElsewhere();
    } on Object catch (_) {
      return;
    }
    if (_disposed) return;
    state = state.copyWith(elsewhere: elsewhere);
  }

  /// "N bills left open since …" — bills belong to the branch and outlive a
  /// till, so the next person to open one is told. Null when none.
  Future<void> _loadNotice() async {
    OpenBillsNoticeView? notice;
    try {
      notice = await _bridge.openBillsNotice();
    } on Object catch (_) {
      return;
    }
    if (_disposed) return;
    state = state.copyWith(notice: notice);
  }

  /// A manager closes the till left open on the other device, from here, so
  /// this person can open one on this device. [reason] goes on the record.
  Future<void> forceCloseElsewhere(
    String reason, {
    Future<ApprovalView?> Function(String why)? askManager,
  }) async {
    final other = state.elsewhere;
    if (other == null || state.forceClosing) return;
    state = state.copyWith(forceClosing: true, error: null);
    try {
      final done = await forceCloseAsking(
        _bridge,
        other.tillId,
        reason,
        askManager,
      );
      if (_disposed) return;
      if (!done) {
        state = state.copyWith(forceClosing: false);
        return;
      }
      state = state.copyWith(forceClosing: false, elsewhere: null);
      await _checkElsewhere();
    } on MadarError catch (e) {
      if (_disposed) return;
      state = state.copyWith(forceClosing: false, error: UiText.error(e));
    } on Exception catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        forceClosing: false,
        error: const UiText.key('err.generic'),
      );
    }
  }

  /// Reconcile the device's till (an already-open one is adopted — the
  /// server's till for this device, a dashboard force-close dropped) through
  /// the ONE owner, which re-reads the shell: a till that turns out to be
  /// open takes this form off screen everywhere at once.
  Future<void> _reconcileTill() =>
      ref.read(shellProvider.notifier).reconcileTill();

  /// Prime the open-till form: show the locally-cached carried-over
  /// suggestion instantly, then refresh it from the server (last synced
  /// declared closing) when online. Seed the count once while still
  /// untouched.
  Future<void> _loadPrefill() async {
    var suggested = await _readSuggested();
    var carryover = await _readCarryover();
    if (_disposed) return;
    _applySuggested(suggested, carryover);
    if (ref.read(tillConnectionProvider).isOnline) {
      // The reconcile also refreshes the carried-over figure in the core.
      await _reconcileTill();
      if (_disposed) return;
      suggested = await _readSuggested();
      carryover = await _readCarryover();
      if (_disposed) return;
      _applySuggested(suggested, carryover);
    }
  }

  /// The last close was not known when the form came up: read it again. Known
  /// once, it is left alone.
  Future<void> _learnLastClose() async {
    if (!state.carryoverUnknown) return;
    await (_learning ??= _readLastClose().whenComplete(() => _learning = null));
  }

  Future<void> _readLastClose() async {
    await _reconcileTill();
    if (_disposed) return;
    final suggested = await _readSuggested();
    final carryover = await _readCarryover();
    if (!_disposed) _applySuggested(suggested, carryover);
  }

  Future<int> _readSuggested() async {
    try {
      return await _bridge.suggestedOpeningCashMinor();
    } on Exception catch (_) {
      return 0;
    }
  }

  /// The drawer's last declared close; `known` false when this device cannot
  /// say yet (the core answers an error), which asks for a reason.
  Future<({bool known, int? minor})> _readCarryover() async {
    try {
      return (known: true, minor: await _bridge.openingCashCarryoverMinor());
    } on Exception catch (_) {
      return (known: false, minor: null);
    }
  }

  void _applySuggested(int suggested, ({bool known, int? minor}) carryover) {
    state = state.copyWith(
      suggestedMinor: suggested,
      carryoverMinor: carryover.minor,
      carryoverUnknown: !carryover.known,
      openingMinor: state.openingMinor == 0 && suggested > 0
          ? suggested
          : state.openingMinor,
    );
  }

  /// Open the till with the current count (+ [reason] when the count
  /// deviates from the carry-over). A successful open moves `app_route()` —
  /// the shell hand-off happens here.
  Future<void> submit({required String reason}) async {
    if (state.carryoverUnknown) {
      if (state.busy) return;
      state = state.copyWith(busy: true);
      await _learnLastClose();
      if (_disposed) return;
      state = state.copyWith(busy: false);
    }
    if (state.needsReason && reason.trim().isEmpty) {
      // Guidance next to the action that triggers it — the natives' flagError.
      state = state.copyWith(
        error: const UiText.key('till.opening_reason_required'),
      );
      return;
    }
    // Captured up front: a successful open takes this form (and its ref)
    // away while the call is still answering.
    final shell = ref.read(shellProvider.notifier);
    final alreadyOpen = ref.read(tillAlreadyOpenProvider.notifier);
    // A till is already open here (the one owner says so): there is nothing
    // to open. Never ask the core for a second till; say so, and let the
    // shell take this form away.
    if (ref.read(shellProvider).tillOpen) {
      alreadyOpen.bump();
      shell.refresh();
      return;
    }
    state = state.copyWith(busy: true, error: null, hubCode: null);
    try {
      final outcome = await _bridge.openTill(
        openingCashMinor: state.openingMinor,
        openingReason: state.needsReason ? reason : null,
      );
      // Still open on another device: nothing was opened here. Say where,
      // and stay on this screen.
      if (outcome.openElsewhere case final other?) {
        if (!_disposed) {
          state = state.copyWith(busy: false, elsewhere: other);
        }
        return;
      }
      if (!_disposed) state = state.copyWith(busy: false, elsewhere: null);
      // The core minted nothing: this person's till here was already open.
      // Say so over wherever the teller lands.
      if (outcome.alreadyOpen) alreadyOpen.bump();
      shell.refresh();
    } on MadarError catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        busy: false,
        error: UiText.error(e),
        hubCode: hubCodeOf(e),
      );
    } on Exception catch (_) {
      if (_disposed) return;
      state = state.copyWith(
        busy: false,
        error: const UiText.key('err.generic'),
      );
    }
  }

  /// The recessive exit — the natives' signOut: realtime + LAN teardown, then
  /// the best-effort core logout. The shell re-reads `app_route()` after.
  Future<void> signOut() async {
    final shell = ref.read(shellProvider.notifier);
    _bridge.unsubscribeRealtime();
    try {
      await _bridge.lanStop();
    } on Exception catch (_) {}
    try {
      await _bridge.logout(wipeOutbox: false);
    } on Exception catch (_) {}
    shell.refresh();
  }
}

/// Open-till surface state (auto-disposed with the screen so the heartbeat
/// stops and the form resets between visits).
final NotifierProvider<OpenTillNotifier, OpenTillState> openTillProvider =
    NotifierProvider.autoDispose<OpenTillNotifier, OpenTillState>(
      OpenTillNotifier.new,
    );

// ─── Close till ─────────────────────────────────────────────────────────────

/// One payment method's check at close: ticked Checked (the system total is
/// right), or Doesn't match with the amount the teller sees and a note.
@immutable
class MethodCheck {
  /// Creates a method check; no [status] means not answered yet.
  const MethodCheck({this.status, this.amountMinor, this.note = ''});

  /// `checked` | `disagreed`, or null while unanswered.
  final String? status;

  /// The amount the teller sees, when [status] is `disagreed`.
  final int? amountMinor;

  /// What happened, when [status] is `disagreed` (required then).
  final String note;

  /// The teller said it does not match.
  bool get disagrees => status == 'disagreed';

  /// A blind count: the amount the teller sees, compared by the core.
  bool get counted => status == 'counted';

  /// A disagreement still missing its amount.
  bool get missingAmount => disagrees && amountMinor == null;

  /// A disagreement still missing its note.
  bool get missingNote => disagrees && note.trim().isEmpty;

  /// Answered completely: Checked, or a disagreement with amount and note.
  bool get complete =>
      status == 'checked' ||
      counted ||
      (disagrees && !missingAmount && !missingNote);

  /// Copies with the given overrides ([amountMinor] clears via the sentinel).
  MethodCheck copyWith({
    String? status,
    Object? amountMinor = _unset,
    String? note,
  }) => MethodCheck(
    status: status ?? this.status,
    amountMinor: amountMinor == _unset ? this.amountMinor : amountMinor as int?,
    note: note ?? this.note,
  );
}

/// Close-till state: the open till, its report (the expected drawer and its
/// arithmetic), the close preview (every payment method used on the till,
/// and whether this is the branch's last open till), the teller's cash
/// count, one check per non-cash method, and the busy / error pair.
@immutable
class CloseTillState {
  /// Creates the close-till state.
  const CloseTillState({
    this.countedMinor,
    this.busy = false,
    this.error,
    this.report,
    this.preview,
    this.checks = const {},
    this.attempted = false,
    this.orderCount,
    this.loadError,
    this.closedTillId,
    this.blind = false,
    this.figures,
  });

  // The till being closed is the shell's (`shellProvider.till`), read where
  // it is needed — the header, the id the close captures — never a copy.

  /// The person counts blind (no `till.cash_spot_check`): no expected
  /// figures before the close; the report comes after it.
  final bool blind;

  /// The expected figures a one-time PIN unlocked on a blind close.
  final CloseTillPreviewView? figures;

  /// The teller's counted drawer, minor units — null until they enter one.
  /// It used to start at 0, so the screen said "Short by" the whole float
  /// before anybody had counted anything, and 0 plus a reason could close.
  final int? countedMinor;

  /// Why the report could not be read, or null. Without it the expected
  /// figure never arrives, so the close stays disabled — say why, and retry.
  final UiText? loadError;

  /// The till that was just closed — set on success so the screen can offer
  /// its Z report before leaving.
  final String? closedTillId;

  /// A closeTill call is in flight.
  final bool busy;

  /// The last close error (human message), or null.
  final UiText? error;

  /// The report carrying the expected drawer (null while loading).
  final TillReportView? report;

  /// Every method used on this till + the last-till warning (null while it
  /// loads; the core computes it locally when offline).
  final CloseTillPreviewView? preview;

  /// The teller's answer per non-cash method, keyed by method.
  final Map<String, MethodCheck> checks;

  /// Close was tapped once: unanswered rows now say what they need.
  final bool attempted;

  /// How many sales this till rang (voids excluded), or null until known.
  final int? orderCount;

  /// The non-cash methods to check, in the core's order.
  List<CloseTillMethodView> get methodsToCheck => [
    for (final m in preview?.methods ?? const <CloseTillMethodView>[])
      if (!m.isCash) m,
  ];

  /// The answer for [method] (unanswered when none yet).
  MethodCheck checkFor(String method) => checks[method] ?? const MethodCheck();

  /// The count deviates from the system's expected drawer → a closing reason
  /// is required (the open screen's discrepancy pattern).
  bool get needsReason =>
      !blind &&
      report != null &&
      countedMinor != null &&
      countedMinor != report!.expectedCashMinor;

  /// A count has been entered and the expected drawer is known.
  bool get canClose =>
      (blind || report != null) && countedMinor != null && !busy;

  /// Copies with the given overrides (nullables clear through the sentinel).
  CloseTillState copyWith({
    Object? countedMinor = _unset,
    bool? busy,
    Object? error = _unset,
    Object? report = _unset,
    Object? preview = _unset,
    Map<String, MethodCheck>? checks,
    bool? attempted,
    Object? orderCount = _unset,
    Object? loadError = _unset,
    Object? closedTillId = _unset,
    bool? blind,
    Object? figures = _unset,
  }) {
    return CloseTillState(
      blind: blind ?? this.blind,
      figures: figures == _unset
          ? this.figures
          : figures as CloseTillPreviewView?,
      countedMinor: countedMinor == _unset
          ? this.countedMinor
          : countedMinor as int?,
      loadError: loadError == _unset ? this.loadError : loadError as UiText?,
      closedTillId: closedTillId == _unset
          ? this.closedTillId
          : closedTillId as String?,
      busy: busy ?? this.busy,
      error: error == _unset ? this.error : error as UiText?,
      report: report == _unset ? this.report : report as TillReportView?,
      preview: preview == _unset
          ? this.preview
          : preview as CloseTillPreviewView?,
      checks: checks ?? this.checks,
      attempted: attempted ?? this.attempted,
      orderCount: orderCount == _unset ? this.orderCount : orderCount as int?,
    );
  }
}

/// The close-till surface controller — primes the till, its report and the
/// close preview on entry, holds the per-method checks, and performs the
/// close. Closing is never blocked by a disagreement: a difference is
/// recorded with its note, not refused.
class CloseTillNotifier extends Notifier<CloseTillState> {
  bool _disposed = false;
  late MadarBridge _bridge;

  @override
  CloseTillState build() {
    _bridge = ref.read(bridgeProvider);
    ref
      ..onDispose(() => _disposed = true)
      // Same drawer signal as the Till, so both read one expected figure.
      ..listen(drawerTickProvider, (_, _) => unawaited(_load()))
      // The core words what it lists: read again in the new language.
      ..listen(localeGenerationProvider, (_, _) => unawaited(_load()));
    unawaited(Future<void>.microtask(_load));
    return const CloseTillState();
  }

  /// The teller edited the count — null when they cleared it.
  void setCounted(int? minor) =>
      state = state.copyWith(countedMinor: minor, error: null);

  /// What was said of the last press is about what was asked then.
  void changed() {
    if (state.error != null) state = state.copyWith(error: null);
  }

  /// The teller ticked Checked on [method].
  void markChecked(String method) => _setCheck(
    method,
    state.checkFor(method).copyWith(status: 'checked', amountMinor: null),
  );

  /// The teller said [method] does not match.
  void markDisagreed(String method) =>
      _setCheck(method, state.checkFor(method).copyWith(status: 'disagreed'));

  /// The amount the teller sees for [method].
  void setDeclared(String method, int? minor) => _setCheck(
    method,
    state.checkFor(method).copyWith(status: 'disagreed', amountMinor: minor),
  );

  /// A blind count of [method]: the amount the teller sees. Cleared, the
  /// method is unanswered again (not reviewed, never Checked).
  void countMethod(String method, int? minor) => _setCheck(
    method,
    minor == null
        ? const MethodCheck()
        : state
              .checkFor(method)
              .copyWith(status: 'counted', amountMinor: minor),
  );

  /// The expected figures a one-time PIN unlocked.
  void showFigures(CloseTillPreviewView figures) =>
      state = state.copyWith(figures: figures);

  /// What happened with [method].
  void setMethodNote(String method, String note) =>
      _setCheck(method, state.checkFor(method).copyWith(note: note));

  void _setCheck(String method, MethodCheck check) => state = state.copyWith(
    checks: {...state.checks, method: check},
    error: null,
  );

  /// Load the report again after a failure.
  Future<void> retry() => _load();

  /// Prime the screen: the report for the expected drawer figures, the
  /// close preview for the methods to check, and the sales count. The till
  /// itself is the shell's.
  Future<void> _load() async {
    final blind = !_bridge.tillFiguresVisible();
    state = state.copyWith(blind: blind);
    if (!blind) {
      try {
        final report = await _bridge.tillReport();
        if (!_disposed) {
          state = state.copyWith(report: report, loadError: null);
        }
      } on Exception catch (e) {
        if (!_disposed) state = state.copyWith(loadError: _failure(e));
      }
    }
    try {
      final preview = await _bridge.closeTillPreview();
      if (!_disposed) state = state.copyWith(preview: preview);
    } on Object catch (_) {
      // No preview: the count still closes; there is nothing to check.
    }
    if (!blind) {
      try {
        final orders = await _bridge.listTillOrders();
        final stats = await _bridge.tillStatsChecked(orders: orders);
        if (!_disposed) state = state.copyWith(orderCount: stats.orderCount);
      } on Exception catch (_) {}
    }
  }

  /// The words for what still stops [close], or null when it may go. A
  /// method left unanswered never stops it (the core records it as not
  /// reviewed — decision 11: closing is never blocked); a difference the
  /// teller started needs its amount and a note.
  UiText? _missing(String note) {
    if (state.countedMinor == null) {
      return const UiText.key('till.count_required');
    }
    if (state.needsReason && note.trim().isEmpty) {
      return const UiText.key('till.closing_reason_required');
    }
    for (final m in state.methodsToCheck) {
      final check = state.checkFor(m.method);
      if (check.missingAmount || check.missingNote) {
        return const UiText.key('till.reconcile_note_required');
      }
    }
    return null;
  }

  /// Close the till with the counted drawer (+ [note], REQUIRED when the
  /// count deviates) and each method's check. Returns true on success — the
  /// SCREEN then offers the Z report and hands off to the shell.
  ///
  /// [leaveHeldOpen]: the held-orders warning was answered "close anyway" (or
  /// there was nothing held); the core refuses otherwise while any are open.
  Future<bool> close({required String note, bool leaveHeldOpen = false}) async {
    if (state.busy) return false;
    final missing = _missing(note);
    if (missing != null) {
      state = state.copyWith(error: missing, attempted: true);
      return false;
    }
    final counted = state.countedMinor!;
    // THE till being closed, from its one owner, captured before the close
    // clears it — the Z report after the close is this till's.
    final tillId = ref.read(shellProvider).till?.id;
    // Taken now: the shell can hear the till is gone before the core answers,
    // and leave this page. A close that went through is still one.
    final carts = ref.read(cartsClearedTickProvider.notifier);
    state = state.copyWith(busy: true, error: null, attempted: true);
    try {
      final trimmed = note.trim();
      await _bridge.closeTill(
        closingCashMinor: counted,
        cashNote: trimmed.isEmpty ? null : trimmed,
        reconciliation: [
          for (final m in state.methodsToCheck)
            if (state.checkFor(m.method) case final check
                when check.status != null)
              ReconciliationInput(
                method: m.method,
                status: check.status!,
                declaredAmountMinor: check.disagrees || check.counted
                    ? check.amountMinor
                    : null,
                note: check.disagrees ? check.note.trim() : null,
              ),
        ],
        leaveHeldOpen: leaveHeldOpen,
      );
      // The core emptied this person's carts with the till; screens re-read.
      carts.bump();
      if (!_disposed) {
        state = state.copyWith(busy: false, closedTillId: tillId);
      }
      return true;
    } on MadarError catch (e) {
      if (_disposed) return false;
      state = state.copyWith(busy: false, error: UiText.error(e));
      return false;
    } on Exception catch (_) {
      if (_disposed) return false;
      state = state.copyWith(
        busy: false,
        error: const UiText.key('err.generic'),
      );
      return false;
    }
  }
}

/// Close-till surface state (auto-disposed with the screen).
final NotifierProvider<CloseTillNotifier, CloseTillState> closeTillProvider =
    NotifierProvider.autoDispose<CloseTillNotifier, CloseTillState>(
      CloseTillNotifier.new,
    );

// ─── Cash movements ──────────────────────────────────────────────────────────

/// Asks the server what the person signed in may fix on a till's pay-outs
/// (the open till's when [tillId] is null). True when the list should be read
/// again. The core decides whether there is anything to ask, and a failure
/// changes nothing: no list waits on this.
Future<bool> askPayoutFixes(
  MadarBridge bridge,
  String? tillId, {
  required bool opened,
}) async {
  try {
    final id = tillId ?? (await bridge.currentTill())?.id;
    if (id == null) return false;
    return await bridge.refreshPayoutFixes(tillId: id, opened: opened);
  } on Exception catch (_) {
    return false;
  }
}

/// Cash in/out ledger state: the open till's movements, the record form's
/// kind + amount + note, and the busy / error pair.
///
/// Four kinds now that the bridge carries one: pay in, pay out, safe drop and
/// correction. The sign alone could not tell them apart — a safe drop and a
/// pay-out are both money leaving the drawer, and only one of them is money
/// leaving the business, so the Z-report counted the night's takings going to
/// the safe as spend. A correction names the movement it reverses, so a
/// mis-keyed 500 and its fix net to nothing instead of reading as 1,000 of
/// drawer activity.
@immutable
class CashMovementsState {
  /// Creates the cash-movements state.
  const CashMovementsState({
    this.movements = const [],
    this.loading = false,
    this.isIn = false,
    this.kind = 'pay_out',
    this.corrects,
    this.amountMinor = 0,
    this.note = '',
    this.busy = false,
    this.error,
    this.loadError,
    this.advanceTo,
    this.advanceToName,
    this.payoutType,
    this.payoutItem,
    this.payoutItemName,
  });

  /// What a pay-out was for (`payoutTypes()` key; owner, 2026-12-12). A
  /// label for the pay-outs analytics only. Asked of every pay-out, never
  /// pre-selected: null keeps Record off.
  final String? payoutType;

  /// A stock purchase's inventory item (`payoutItems()` id), optional.
  final String? payoutItem;

  /// [payoutItem]'s name, for the form.
  final String? payoutItemName;

  /// The form asks what the pay-out was for: an ordinary pay-out (not a pay-
  /// in, a safe drop or a correction).
  bool get asksPayoutType => !isIn && kind == 'pay_out';

  /// A pay-out handed to this person for shop purchases: their expense
  /// advance in Dawam (AV-8). Null = an ordinary pay-out.
  final String? advanceTo;

  /// [advanceTo]'s name, for the form.
  final String? advanceToName;

  /// Why the ledger could not be read, or null — never shown as "no
  /// movements".
  final UiText? loadError;

  /// The open till's movements (server rows merged with queued ones).
  final List<CashMovementView> movements;

  /// The ledger list is loading.
  final bool loading;

  /// Record form: pay-in (true) or pay-out. Pay-out is the default — it is
  /// the movement a till actually makes (milk, change, a courier), and the
  /// one the design leads with.
  final bool isIn;

  /// `pay_in` | `pay_out` | `safe_drop` | `correction`.
  final String kind;

  /// The movement this one reverses, when [kind] is `correction`.
  final String? corrects;

  /// Record form: the amount, minor units.
  final int amountMinor;

  /// Record form: what the money was for. Required — a movement with no
  /// note is the phantom cash the report used to show.
  final String note;

  /// A recordCashMovement call is in flight.
  final bool busy;

  /// The last record error (human message), or null.
  final UiText? error;

  /// The Record CTA is enabled: an amount, a note, nothing in flight.
  bool get canRecord =>
      amountMinor > 0 &&
      note.trim().isNotEmpty &&
      !busy &&
      (!asksPayoutType || payoutType != null);

  /// Copies with the given overrides ([error] clears through the sentinel).
  CashMovementsState copyWith({
    List<CashMovementView>? movements,
    bool? loading,
    bool? isIn,
    String? kind,
    String? corrects,
    int? amountMinor,
    String? note,
    bool? busy,
    Object? error = _unset,
    Object? loadError = _unset,
    Object? advanceTo = _unset,
    Object? advanceToName = _unset,
    Object? payoutType = _unset,
    Object? payoutItem = _unset,
    Object? payoutItemName = _unset,
  }) {
    return CashMovementsState(
      payoutType: payoutType == _unset
          ? this.payoutType
          : payoutType as String?,
      payoutItem: payoutItem == _unset
          ? this.payoutItem
          : payoutItem as String?,
      payoutItemName: payoutItemName == _unset
          ? this.payoutItemName
          : payoutItemName as String?,
      advanceTo: advanceTo == _unset ? this.advanceTo : advanceTo as String?,
      advanceToName: advanceToName == _unset
          ? this.advanceToName
          : advanceToName as String?,
      loadError: loadError == _unset ? this.loadError : loadError as UiText?,
      movements: movements ?? this.movements,
      loading: loading ?? this.loading,
      isIn: isIn ?? this.isIn,
      kind: kind ?? this.kind,
      corrects: corrects ?? this.corrects,
      amountMinor: amountMinor ?? this.amountMinor,
      note: note ?? this.note,
      busy: busy ?? this.busy,
      error: error == _unset ? this.error : error as UiText?,
    );
  }
}

/// The cash in/out surface controller — loads the ledger on entry and
/// records signed movements against the open till (OFFLINE-FIRST, queued
/// through the durable outbox).
class CashMovementsNotifier extends Notifier<CashMovementsState> {
  bool _disposed = false;
  late MadarBridge _bridge;

  @override
  CashMovementsState build() {
    _bridge = ref.read(bridgeProvider);
    ref
      ..onDispose(() => _disposed = true)
      // A movement sent, corrected or fixed elsewhere: read again.
      ..listen(drawerTickProvider, (_, _) => unawaited(_reread()))
      // The core words what it lists: read again in the new language.
      ..listen(localeGenerationProvider, (_, _) => unawaited(load()))
      ..listen(
        tillConnectionProvider.select((c) => c.isOnline),
        (_, _) => unawaited(_reread()),
      )
      // How the pay-out is paid lives as long as its form.
      ..listen(moneyWaysProvider(kPayOutWays), (_, _) {});
    unawaited(Future<void>.microtask(_reread));
    // It opens on cash: a normal pay-out picks nothing.
    unawaited(
      Future<void>.microtask(() {
        if (!_disposed) _paidBy.startWithCash(state.amountMinor);
      }),
    );
    return const CashMovementsState();
  }

  MoneyWaysNotifier get _paidBy =>
      ref.read(moneyWaysProvider(kPayOutWays).notifier);

  /// The person opened the list and the server has not been asked yet what
  /// they may fix on it.
  bool _justOpened = true;

  /// The person recorded a pay-out here: asked about once, when it is sent.
  /// An answer from before it was sent knows nothing of it and is not that one.
  bool _justPaidOut = false;

  /// The list from this device, then what the person signed in may fix on it.
  /// That is asked because of something the PERSON did (opened the list, paid
  /// out), never because a tick came: an idle till asks nothing.
  Future<void> _reread() async {
    await load();
    if (_disposed || !(_justOpened || _justPaidOut)) return;
    if (!ref.read(tillConnectionProvider).isOnline) return;
    final opened = _justOpened;
    _justOpened = false;
    // Unsent, or sent and its id not known here yet.
    final waits = state.movements.any((m) => m.payout?.movementId == '');
    final again = await askPayoutFixes(_bridge, null, opened: opened);
    if (!again || _disposed) return;
    if (!opened && !waits) _justPaidOut = false;
    await load();
  }

  /// Pay-in / pay-out direction toggle.
  void setDirection({required bool isIn}) => state = state.copyWith(
    isIn: isIn,
    kind: isIn ? 'pay_in' : 'pay_out',
    advanceTo: isIn ? null : state.advanceTo,
    advanceToName: isIn ? null : state.advanceToName,
    payoutType: isIn ? null : state.payoutType,
    payoutItem: isIn ? null : state.payoutItem,
    payoutItemName: isIn ? null : state.payoutItemName,
    error: null,
  );

  /// What the pay-out was for. Only a stock purchase keeps an item.
  void setPayoutType(String? type) => state = state.copyWith(
    payoutType: type,
    payoutItem: !kEdition && type == 'stock_purchase' ? state.payoutItem : null,
    payoutItemName: !kEdition && type == 'stock_purchase'
        ? state.payoutItemName
        : null,
    error: null,
  );

  /// The stock purchase's inventory item, or none (null).
  void setPayoutItem(String? id, String? name) =>
      state = state.copyWith(payoutItem: id, payoutItemName: name, error: null);

  /// What was said of the last press is about what was asked then.
  void changed() {
    if (state.error != null) state = state.copyWith(error: null);
  }

  /// Show an error on the form (a picker that could not load).
  void fail(UiText error) => state = state.copyWith(error: error);

  /// Tag the pay-out as someone's expense advance, or untag it (null).
  void setAdvanceTo(String? employeeId, String? name) => state = state.copyWith(
    advanceTo: employeeId,
    advanceToName: name,
    error: null,
  );

  /// Pick what the movement IS. A safe drop and a correction both take money
  /// out; `corrects` is cleared when the kind is no longer a correction, so a
  /// stale id cannot ride along on an ordinary pay-out.
  void setKind(String kind, {String? corrects}) => state = state.copyWith(
    kind: kind,
    isIn: kind == 'pay_in',
    corrects: kind == 'correction' ? corrects : null,
    error: null,
  );

  /// The teller edited the amount.
  void setAmount(int minor) {
    state = state.copyWith(amountMinor: minor, error: null);
    if (ref.read(moneyWaysProvider(kPayOutWays)).methods.isEmpty) {
      return _paidBy.startWithCash(minor);
    }
    _paidBy.setAmount(minor);
  }

  /// The teller edited the note.
  void setNote(String note) => state = state.copyWith(note: note, error: null);

  /// The open till's cash movements — server rows merged with still-queued
  /// ones in the core. A failure keeps what was on screen and says so with a
  /// retry; an empty ledger and an unreadable one are not the same thing.
  Future<void> load() async {
    state = state.copyWith(loading: true);
    try {
      final movements = await _bridge.listCashMovements();
      if (_disposed) return;
      state = state.copyWith(
        movements: movements,
        loading: false,
        loadError: null,
      );
    } on Exception catch (e) {
      if (_disposed) return;
      state = state.copyWith(loading: false, loadError: _failure(e));
    }
  }

  /// Record a pay-in (`> 0`) or pay-out (`< 0`), reload the list, and reset
  /// the form only on success — the natives' `recordCashMovement`. Returns
  /// true on success so the screen can clear its note field; the drawer's
  /// expected cash moved, so the shell refreshes here.
  Future<bool> record() async {
    if (!state.canRecord) return false;
    final shell = ref.read(shellProvider.notifier);
    final ways = ref.read(moneyWaysProvider(kPayOutWays));
    final legs = ways.legs;
    // The shop's ways cannot be read here: it is cash, as it always was.
    final justCash = ways.methods.isEmpty;
    if (state.asksPayoutType && legs == null && !justCash) return false;
    // Only cash leaves the drawer: it opens for cash.
    final opens =
        !state.asksPayoutType ||
        justCash ||
        ways.methods.any((m) => m.isCash && legs!.any((l) => l.method == m.id));
    state = state.copyWith(busy: true, error: null);
    try {
      // A safe drop and a correction-of-a-pay-in both leave the drawer; the
      // sign follows the money, the kind says what it means.
      final signed = state.isIn ? state.amountMinor : -state.amountMinor;
      final advanceTo = state.advanceTo;
      final payoutType = state.payoutType;
      if (state.asksPayoutType && payoutType != null) {
        _justPaidOut = true;
        // What it was for rides the queued pay-out (a label only), with the
        // expense-advance tag when there is one.
        if (justCash) {
          await _bridge.recordPayOut(
            amountMinor: state.amountMinor,
            note: state.note.trim(),
            payoutType: payoutType,
            item: state.payoutItem,
            advanceTo: advanceTo,
          );
        } else {
          await _bridge.recordPayOutBy(
            act: _paidBy.act(
              '$payoutType|${state.payoutItem}|$advanceTo|${state.note}',
            ),
            legs: legs!,
            note: state.note.trim(),
            payoutType: payoutType,
            item: state.payoutItem,
            advanceTo: advanceTo,
          );
        }
        // An answer that came while it was being recorded is not about it.
        _justPaidOut = true;
      } else {
        // A pay-in, a safe drop, a correction: never asked what it was for.
        // (Every recordable pay-out takes the branch above: `canRecord`
        // needs its type, so an advance always rides `recordPayOut`.)
        await _bridge.recordCashMovement(
          amountMinor: signed,
          note: state.note.trim(),
          kind: state.kind,
          corrects: state.corrects,
        );
      }
      await load();
      if (_disposed) return false;
      // The next one starts from cash again, as an act of its own.
      _paidBy.startWithCash(0);
      state = state.copyWith(
        busy: false,
        amountMinor: 0,
        note: '',
        advanceTo: null,
        advanceToName: null,
        payoutType: null,
        payoutItem: null,
        payoutItemName: null,
      );
      shell.refresh();
      // The cash moved through the drawer (TILL-4): it opens, as it does for
      // a cash sale. Best-effort and in the background.
      if (opens) {
        unawaited(openCashDrawer(_bridge, ref.read(printerServiceProvider)));
      }
      // The core's report already counts the movement (acked, or still
      // queued in the outbox) — tell every drawer surface to re-read it.
      ref.read(drawerTickProvider.notifier).bump();
      return true;
    } on MadarError catch (e) {
      if (_disposed) return false;
      state = state.copyWith(busy: false, error: UiText.error(e));
      return false;
    } on Exception catch (_) {
      if (_disposed) return false;
      state = state.copyWith(
        busy: false,
        error: const UiText.key('err.generic'),
      );
      return false;
    }
  }
}

/// The ways the pay-out form pays by (`moneyWaysProvider`).
const String kPayOutWays = 'pay-out';

/// Cash in/out surface state (auto-disposed with the screen).
final NotifierProvider<CashMovementsNotifier, CashMovementsState>
cashMovementsProvider =
    NotifierProvider.autoDispose<CashMovementsNotifier, CashMovementsState>(
      CashMovementsNotifier.new,
    );

// ─── Till history ───────────────────────────────────────────────────────────

/// Till-history state: the closed tills, the live till for pinning, the
/// per-row report-prefetch spinner, and the failure toast.
@immutable
class TillHistoryState {
  /// Creates the till-history state.
  const TillHistoryState({
    this.tills = const [],
    this.loading = false,
    this.reportLoadingId,
    this.expanded = const {},
    this.ordersByTill = const {},
    this.ordersLoadingId,
    this.loadError,
    this.ordersErrors = const {},
  });

  /// Why the list could not be read, or null.
  final UiText? loadError;

  /// Per-till failures of the expanded orders panel (keyed by till id).
  final Map<String, UiText> ordersErrors;

  /// Past tills, newest first.
  final List<TillSummaryView> tills;

  // The live till pinned on top is the shell's (`shellProvider.till`).

  /// The list is loading.
  final bool loading;

  /// The till id whose Z-report is being prefetched (row spinner), or null.
  final String? reportLoadingId;

  /// Till ids whose inline orders panel is expanded.
  final Set<String> expanded;

  /// Lazily loaded per-till orders (keyed by till id); a present-but-empty
  /// list means "loaded, none".
  final Map<String, List<OrderSummaryView>> ordersByTill;

  /// The till id whose orders are being fetched (panel spinner), or null.
  final String? ordersLoadingId;

  // Print and report feedback is the app's one toast (`appToastProvider`).

  /// Copies with the given overrides (nullables clear through the sentinel).
  TillHistoryState copyWith({
    List<TillSummaryView>? tills,
    bool? loading,
    Object? reportLoadingId = _unset,
    Set<String>? expanded,
    Map<String, List<OrderSummaryView>>? ordersByTill,
    Object? ordersLoadingId = _unset,
    Object? loadError = _unset,
    Map<String, UiText>? ordersErrors,
  }) {
    return TillHistoryState(
      loadError: loadError == _unset ? this.loadError : loadError as UiText?,
      ordersErrors: ordersErrors ?? this.ordersErrors,
      tills: tills ?? this.tills,
      loading: loading ?? this.loading,
      reportLoadingId: reportLoadingId == _unset
          ? this.reportLoadingId
          : reportLoadingId as String?,
      expanded: expanded ?? this.expanded,
      ordersByTill: ordersByTill ?? this.ordersByTill,
      ordersLoadingId: ordersLoadingId == _unset
          ? this.ordersLoadingId
          : ordersLoadingId as String?,
    );
  }
}

/// The till-history surface controller — loads the page on entry and
/// prefetches a tapped row's Z-report for the shared preview sheet.
class TillHistoryNotifier extends Notifier<TillHistoryState> {
  bool _disposed = false;
  late MadarBridge _bridge;
  late AppToastNotifier _toasts;

  @override
  TillHistoryState build() {
    _bridge = ref.read(bridgeProvider);
    // Held, not re-read: a print answered after the screen closed is still
    // said (the app's toast outlives this auto-disposed screen).
    _toasts = ref.read(appToastProvider.notifier);
    ref
      ..onDispose(() => _disposed = true)
      // A past till's sales arrive after its row was opened: read again.
      ..listen(drawerTickProvider, (_, _) => unawaited(_rereadOrders()));
    unawaited(Future<void>.microtask(load));
    return const TillHistoryState();
  }

  /// The orders of every till opened so far, read again behind what is shown.
  /// One that failed keeps its Retry.
  Future<void> _rereadOrders() async {
    for (final id in state.ordersByTill.keys.toList()) {
      try {
        final orders = await _bridge.listOrdersForTill(tillId: id);
        if (_disposed) return;
        state = state.copyWith(
          ordersByTill: {...state.ordersByTill, id: orders},
        );
      } on Exception catch (_) {
        // What is shown stays.
      }
      if (_disposed) return;
    }
  }

  /// Past tills (newest first). A failed list is an error with a retry, not
  /// "No tills yet". The live till pinned on top is the shell's.
  Future<void> load() async {
    state = state.copyWith(loading: true, loadError: null);
    List<TillSummaryView>? tills;
    UiText? failure;
    try {
      tills = await _bridge.listTills();
    } on Exception catch (e) {
      failure = _failure(e);
    }
    if (_disposed) return;
    state = state.copyWith(
      tills: tills ?? state.tills,
      loading: false,
      loadError: failure,
    );
  }

  /// Prefetch a past till's Z-report via `tillReportFor` (spinner in the
  /// row's chevron slot, danger toast on failure — the natives'
  /// `openTillReportPreviewFor`). Returns null while another row is busy or
  /// on failure; the SCREEN presents the sheet with the result.
  Future<TillReportView?> fetchReport(String tillId) async {
    if (state.reportLoadingId != null) return null;
    state = state.copyWith(reportLoadingId: tillId);
    try {
      final report = await _bridge.tillReportFor(tillId: tillId);
      if (!_disposed) state = state.copyWith(reportLoadingId: null);
      return report;
    } on Exception catch (e) {
      if (_disposed) return null;
      // A report kept from this person is not a failure: say it is hidden, in
      // the core's words.
      final blind = e is MadarError_Forbidden;
      state = state.copyWith(reportLoadingId: null);
      _toasts.show(
        _bridge.tr(
          key: blind
              ? figuresHiddenKey(
                  closed: state.tills.any((s) => s.id == tillId && !s.isOpen),
                )
              : 'till.report_load_failed',
        ),
        tone: blind ? ChipTone.warning : ChipTone.danger,
        icon: blind ? 'lock' : 'xmark.circle',
      );
      return null;
    }
  }

  void _showToast(String key, {required ChipTone tone, required String icon}) =>
      _toasts.show(
        _bridge.tr(key: key),
        tone: tone,
        icon: icon,
      );

  /// Expand/collapse a past till's inline orders panel; the first expand
  /// lazy-loads that till's orders (row by row, printable).
  Future<void> toggleTillOrders(String tillId) async {
    final expanded = {...state.expanded};
    if (!expanded.add(tillId)) expanded.remove(tillId);
    state = state.copyWith(expanded: expanded);
    if (!expanded.contains(tillId) || state.ordersByTill.containsKey(tillId)) {
      return;
    }
    await loadTillOrders(tillId);
  }

  /// Fetch (or re-fetch after a failure) one past till's orders. A failure
  /// is kept per till so the panel says so and offers a retry, instead of
  /// "No orders in this till".
  Future<void> loadTillOrders(String tillId) async {
    state = state.copyWith(
      ordersLoadingId: tillId,
      ordersErrors: {...state.ordersErrors}..remove(tillId),
    );
    try {
      final orders = await _bridge.listOrdersForTill(tillId: tillId);
      if (_disposed) return;
      state = state.copyWith(
        ordersByTill: {...state.ordersByTill, tillId: orders},
        ordersLoadingId: null,
      );
    } on Exception catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        ordersErrors: {...state.ordersErrors, tillId: _failure(e)},
        ordersLoadingId: null,
      );
    }
  }

  /// Print a single order's receipt from an expanded till row — renders in
  /// the core and streams to the configured printer, with toast feedback.
  Future<void> printOrder(OrderSummaryView order) async {
    final config = _bridge.deviceConfig();
    final tx = ref.read(printerServiceProvider).activeTransport();
    if (tx == null) {
      _showToast('receipt.no_printer', tone: ChipTone.warning, icon: 'printer');
      return;
    }
    try {
      final bytes = await _bridge.renderOrderReceipt(
        orderId: order.id,
        storeName: config.branchName ?? '',
        currency: _bridge.currentSession()?.currencyCode ?? '',
        width: _printWidth,
        brand: config.printerBrand == 'star'
            ? PrinterBrand.star
            : PrinterBrand.epson,
      );
      await tx.send(bytes);
      _showToast(
        'receipt.printed',
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } on Exception catch (_) {
      _showToast(
        'receipt.print_failed',
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
  }
}

/// Till-history surface state (auto-disposed with the screen).
final NotifierProvider<TillHistoryNotifier, TillHistoryState>
tillHistoryProvider =
    NotifierProvider.autoDispose<TillHistoryNotifier, TillHistoryState>(
      TillHistoryNotifier.new,
    );

// ─── Z-report preview sheet ──────────────────────────────────────────────────

/// The natives' `PrintState` — the terminal print feedback the teller needs
/// (sent / no printer bound / unreachable).
enum TillPrintState {
  /// Nothing sent yet.
  idle,

  /// Render + send in flight.
  printing,

  /// Bytes reached the printer.
  printed,

  /// No printer configured on this device (distinct state, not a failure).
  noPrinter,

  /// Render or send failed.
  failed,
}

/// The preview sheet's DATA identity: a pre-fetched [report] (close-till /
/// past tills) or null to load the current till's, plus the past-till
/// [tillId] for the lazy Orders section. Equality is identity on [report]
/// (one sheet presentation carries one report instance) + value on
/// [tillId], so the family key is stable across sheet rebuilds.
@immutable
class TillReportRequest {
  /// Creates the request.
  const TillReportRequest({this.report, this.tillId});

  /// A pre-fetched report, or null to load the current till's on entry.
  final TillReportView? report;

  /// Past-till id for the lazy Orders section (null → current till).
  final String? tillId;

  @override
  bool operator ==(Object other) =>
      other is TillReportRequest &&
      identical(other.report, report) &&
      other.tillId == tillId;

  @override
  int get hashCode => Object.hash(identityHashCode(report), tillId);
}

/// Z-report preview state: the report, the lazy-loaded orders, and the
/// terminal print feedback.
@immutable
class TillReportSheetState {
  /// Creates the preview state.
  const TillReportSheetState({
    this.report,
    this.orders,
    this.expanded = false,
    this.print = TillPrintState.idle,
    this.loadError,
    this.ordersError,
    this.figuresHidden = false,
  });

  /// Why the report could not be read, or null (the sheet used to spin
  /// forever).
  final UiText? loadError;

  /// Why the orders section could not be read, or null.
  final UiText? ordersError;

  /// The rendered report (null while the current till's loads → skeleton).
  final TillReportView? report;

  /// The till's orders for the Orders section — null until first expanded
  /// (then null again = loading → skeleton rows); load failures degrade to
  /// the empty line.
  final List<OrderSummaryView>? orders;

  /// Whether the orders breakdown is expanded — OFF by default. Drives BOTH
  /// the on-screen preview and whether print includes the per-order section.
  final bool expanded;

  /// Print feedback.
  final TillPrintState print;

  /// The till is still OPEN and its money figures are not this person's to
  /// see (`till.cash_spot_check`): the sheet shows the hidden panel. A
  /// CLOSED till's finished report is never hidden.
  final bool figuresHidden;

  /// Copies with the given overrides (nullables clear through the sentinel).
  TillReportSheetState copyWith({
    Object? report = _unset,
    Object? orders = _unset,
    bool? expanded,
    TillPrintState? print,
    Object? loadError = _unset,
    Object? ordersError = _unset,
    bool? figuresHidden,
  }) {
    return TillReportSheetState(
      loadError: loadError == _unset ? this.loadError : loadError as UiText?,
      ordersError: ordersError == _unset
          ? this.ordersError
          : ordersError as UiText?,
      report: report == _unset ? this.report : report as TillReportView?,
      orders: orders == _unset
          ? this.orders
          : orders as List<OrderSummaryView>?,
      expanded: expanded ?? this.expanded,
      print: print ?? this.print,
      figuresHidden: figuresHidden ?? this.figuresHidden,
    );
  }
}

/// The preview sheet's controller — seeds the pre-fetched report (or loads
/// the current till's), lazy-loads the till's orders, and streams the
/// rendered Z-report to the configured network printer.
class TillReportNotifier extends Notifier<TillReportSheetState> {
  /// Creates the notifier for one family [arg].
  TillReportNotifier(this.arg);

  /// The presented request (a pre-fetched report, or the till to load).
  final TillReportRequest arg;

  bool _disposed = false;
  late MadarBridge _bridge;

  @override
  TillReportSheetState build() {
    _bridge = ref.read(bridgeProvider);
    ref
      ..onDispose(() => _disposed = true)
      // A past till's sales and figures arrive after its report was opened.
      ..listen(drawerTickProvider, (_, _) => unawaited(_reread()))
      // The core words what it lists: read again in the new language.
      ..listen(localeGenerationProvider, (_, _) => unawaited(_reread()));
    // Orders are NOT loaded until the teller expands the section (they add a
    // round trip + a lot of rows). Only the summary loads eagerly.
    unawaited(
      Future<void>.microtask(() async {
        if (arg.report == null) await _load();
        // What this person may fix on its pay-outs, asked beside the report.
        if (_disposed || state.report == null) return;
        final again = await askPayoutFixes(_bridge, arg.tillId, opened: true);
        if (again && !_disposed) await _load();
      }),
    );
    return TillReportSheetState(report: arg.report);
  }

  /// The current till's report — or, when the request names a till (a
  /// just-closed one), that till's.
  Future<void> _load() async {
    state = state.copyWith(loadError: null);
    try {
      final id = arg.tillId;
      final report = id == null
          ? await _bridge.tillReport()
          : await _bridge.tillReportFor(tillId: id);
      if (_disposed) return;
      state = state.copyWith(report: report);
    } on MadarError_Forbidden catch (_) {
      // An OPEN till's figures without `till.cash_spot_check`: the sheet says
      // so in the one hidden panel, rather than reading as a failure.
      if (!_disposed) state = state.copyWith(figuresHidden: true);
    } on Exception catch (e) {
      if (!_disposed) state = state.copyWith(loadError: _failure(e));
    }
  }

  /// A named till's report and orders, read again behind what is shown. Not
  /// one handed over without a till (Cash spot: one look, recorded as such).
  Future<void> _reread() async {
    final id = arg.tillId;
    if (id == null || state.report == null) return;
    try {
      final report = await _bridge.tillReportFor(tillId: id);
      if (_disposed) return;
      state = state.copyWith(report: report);
      if (state.orders == null) return;
      final orders = await _bridge.listOrdersForTill(tillId: id);
      if (!_disposed) state = state.copyWith(orders: orders);
    } on Exception catch (_) {
      // What is shown stays.
    }
  }

  /// A pull to refresh, after the manual sync: the report (and the orders,
  /// when open) re-read from the local rows, awaited.
  Future<void> reload() async {
    await Future.wait([_load(), if (state.expanded) _loadOrders()]);
  }

  /// Retry a failed report or orders load.
  void retry() {
    if (state.report == null) unawaited(_load());
    if (state.expanded && state.orders == null) unawaited(_loadOrders());
  }

  /// Expand/collapse the orders breakdown. On first expand, lazy-load the
  /// till's orders — a past till via `listOrdersForTill`, the current
  /// till via the queue-merged `listTillOrders`.
  void toggleExpanded() {
    final next = !state.expanded;
    state = state.copyWith(expanded: next);
    if (next && state.orders == null) unawaited(_loadOrders());
  }

  Future<void> _loadOrders() async {
    state = state.copyWith(ordersError: null);
    try {
      final id = arg.tillId;
      final orders = id == null
          ? await _bridge.listTillOrders()
          : await _bridge.listOrdersForTill(tillId: id);
      if (!_disposed) state = state.copyWith(orders: orders);
    } on Exception catch (e) {
      if (!_disposed) state = state.copyWith(ordersError: _failure(e));
    }
  }

  /// Render the Z-report in the core and stream the bytes to the device's
  /// configured network printer — the natives' printReportView: no printer
  /// bound is a distinct state (not a failure), and the send is best-effort.
  Future<void> printReport() async {
    final report = state.report;
    if (report == null || state.print == TillPrintState.printing) return;
    final config = _bridge.deviceConfig();
    final tx = ref.read(printerServiceProvider).activeTransport();
    if (tx == null) {
      state = state.copyWith(print: TillPrintState.noPrinter);
      return;
    }
    state = state.copyWith(print: TillPrintState.printing);
    // Expanded means "print it with its orders": if they are still on their
    // way, wait for them rather than printing a Z without the section the
    // teller is looking at.
    if (state.expanded && state.orders == null) {
      await _loadOrders();
      if (_disposed) return;
      if (state.orders == null) {
        state = state.copyWith(print: TillPrintState.failed);
        return;
      }
    }
    try {
      final bytes = await _bridge.renderTillReport(
        report: report,
        storeName: config.branchName ?? '',
        currency: _bridge.currentSession()?.currencyCode ?? '',
        width: _printWidth,
        brand: config.printerBrand == 'star'
            ? PrinterBrand.star
            : PrinterBrand.epson,
        // Expanded → append the per-order breakdown to the printed report,
        // matching the on-screen preview. Collapsed → summary only.
        orders: state.expanded
            ? (state.orders ?? const <OrderSummaryView>[])
            : const <OrderSummaryView>[],
      );
      await tx.send(bytes);
      if (!_disposed) state = state.copyWith(print: TillPrintState.printed);
    } on Exception catch (_) {
      if (!_disposed) state = state.copyWith(print: TillPrintState.failed);
    }
  }

  /// Print a SINGLE order's receipt from the till's orders list (per-order
  /// print in past tills). Reuses the footer print-feedback state so the
  /// teller sees sent / no-printer / failed just like the report print.
  Future<void> printOrder(OrderSummaryView order) async {
    if (state.print == TillPrintState.printing) return;
    final config = _bridge.deviceConfig();
    final tx = ref.read(printerServiceProvider).activeTransport();
    if (tx == null) {
      state = state.copyWith(print: TillPrintState.noPrinter);
      return;
    }
    state = state.copyWith(print: TillPrintState.printing);
    try {
      final bytes = await _bridge.renderOrderReceipt(
        orderId: order.id,
        storeName: config.branchName ?? '',
        currency: _bridge.currentSession()?.currencyCode ?? '',
        width: _printWidth,
        brand: config.printerBrand == 'star'
            ? PrinterBrand.star
            : PrinterBrand.epson,
      );
      await tx.send(bytes);
      if (!_disposed) state = state.copyWith(print: TillPrintState.printed);
    } on Exception catch (_) {
      if (!_disposed) state = state.copyWith(print: TillPrintState.failed);
    }
  }
}

/// Z-report preview state, keyed per presentation (auto-disposed with the
/// sheet so print feedback resets between opens).
final NotifierProviderFamily<
  TillReportNotifier,
  TillReportSheetState,
  TillReportRequest
>
tillReportProvider = NotifierProvider.autoDispose
    .family<TillReportNotifier, TillReportSheetState, TillReportRequest>(
      TillReportNotifier.new,
    );

/// Closing somebody else's till: the person's own right, or — where the shop
/// has a main device, which checks a manager's PIN itself — a manager beside
/// them.
bool mayForceClose(MadarBridge bridge) =>
    bridge.can(cap: Cap.tillForceClose) ||
    (bridge.hubStatus().isOn && bridge.canAskManager(cap: Cap.tillForceClose));

/// Close it; refused for want of a right, ask a manager's PIN and close it
/// again with that. `false`: nobody gave one.
Future<bool> forceCloseAsking(
  MadarBridge bridge,
  String tillId,
  String reason,
  Future<ApprovalView?> Function(String why)? askManager,
) async {
  try {
    await bridge.forceCloseTill(tillId: tillId, reason: reason);
    return true;
  } on MadarError_Forbidden catch (e) {
    if (e.resource != 'approval' || askManager == null) rethrow;
    final approval = await askManager(e.action);
    if (approval == null) return false;
    await bridge.forceCloseTillApproved(
      tillId: tillId,
      reason: reason,
      approval: approval,
    );
    return true;
  }
}
