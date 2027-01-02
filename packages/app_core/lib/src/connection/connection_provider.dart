import 'dart:async';

import 'package:app_core/src/connection/till_connection.dart';
import 'package:app_core/src/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The clock the connection state reads; a test replaces it.
final connectionClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// A connection check run by the app (`ConnectivityService`): one `/health`
/// probe, then the core's full check (drain + pull on a good link). [force]
/// skips the debounce. The future completes when the check is done, joining
/// one already running.
typedef ConnectionCheck = Future<void> Function({required bool force});

/// True only for TRANSPORT-class failures (the device or the link is down,
/// or the server is unreachable): the errors worth a connection re-check.
/// Business errors (`Unauthenticated`, `Forbidden`, `Validation`, `Server`
/// 5xx, `Internal`) say nothing about reachability, so they must NOT.
bool isTransportError(MadarError error) =>
    error is MadarError_Offline || error is MadarError_Transient;

/// THE till's connection state: the single source every screen reads.
///
/// **What it mirrors.** The core decides reachability (two failed requests
/// to go offline, one success to come back) and keeps the outbox; this only
/// reads what the core already knows, with local reads that never touch the
/// network (`syncStatus`, `lanStatus`, `currentSession`, `clockSkewMinutes`).
///
/// **When it re-reads.** The core's change feed (`sync`/`outbox` tables: the
/// core now announces every flip of `online`), the drawer/ticket/kitchen
/// ticks, every connection check the app runs ([checkStarted] /
/// [checkFinished]), realtime edges, a shell refresh, and one local beat
/// ([startBeat], 10 s) that also notices the device waking from sleep.
///
/// **What it adds.** Three things the core cannot know:
/// * `unknown`: no evidence yet. The app marks the boot check before the
///   first frame, and a wake or a long background stay clears the evidence
///   ([markStale]); until a check answers, the till says "checking" rather
///   than repeating a stale answer.
/// * a debounce: online and offline swap at most once per [dwell], so a
///   flaky link does not flap the pill. Out of or into unknown is immediate.
/// * edges: [TillConnection.reconnects] counts each return from offline,
///   and the auth-park edge raises the re-auth sheet ([reauthRequestProvider]).
class TillConnectionNotifier extends Notifier<TillConnection> {
  /// The shortest time a displayed online/offline answer stays up.
  static const dwell = Duration(seconds: 4);

  /// The local re-read beat.
  static const beatEvery = Duration(seconds: 10);

  /// A beat this late, or a background stay this long, means the device
  /// slept: what it knew about the server is stale.
  static const staleAfter = Duration(seconds: 60);

  late DateTime Function() _now;
  ConnectionCheck? _checker;
  void Function({required bool signedIn, required bool online})? _onCore;
  Timer? _beat;
  Timer? _dwellTimer;
  DateTime? _lastBeat;

  /// A check (or a sign-in, or a core flip) has answered since start/wake.
  bool _evidence = false;
  int _checksRunning = 0;
  bool? _coreOnline;
  bool? _hadSession;

  /// The app will run a check (the boot check, started after the first
  /// frame): unknown until one answers.
  bool _expected = false;

  /// The last displayed answer that was not unknown: offline → (unknown) →
  /// online is still a reconnect.
  ServerReach? _lastKnown;
  DateTime? _lastServerChange;

  /// Realtime: armed by the app, edges from its stream.
  bool _realtimeArmed = false;
  bool? _realtimeConnected;

  @override
  TillConnection build() {
    _now = ref.read(connectionClockProvider);
    ref
      ..onDispose(() {
        _beat?.cancel();
        _dwellTimer?.cancel();
      })
      ..listen(syncTickProvider, (_, _) => sample())
      ..listen(drawerTickProvider, (_, _) => sample())
      ..listen(ticketTickProvider, (_, _) => sample())
      ..listen(kitchenTickProvider, (_, _) => sample());
    final first = _compose(const TillConnection(), atBuild: true);
    if (first.authPaused) {
      // Raising another provider while this one builds is not allowed; the
      // park was there before anyone looked, so say it on the next turn.
      scheduleMicrotask(() {
        if (ref.mounted) ref.read(reauthRequestProvider.notifier).request();
      });
    }
    return first;
  }

  // ── inputs ────────────────────────────────────────────────────────────

  /// Re-read the core (local reads only) and recompute.
  void sample() {
    final next = _compose(state);
    _publish(next);
  }

  /// The app installs its connection check here at boot.
  /// [onCore] hears of what no check has to be running for: the core going
  /// offline by itself, on a send that got no answer, and a person signing in
  /// (offline too) or out.
  void registerChecker(
    ConnectionCheck check, {
    void Function({required bool signedIn, required bool online})? onCore,
  }) {
    _checker = check;
    _onCore = onCore;
  }

  /// Ask the app for a check, without waiting. Debounced unless [force].
  void requestCheck({bool force = false}) {
    final check = _checker;
    if (check != null) unawaited(check(force: force));
  }

  /// A failed bridge call: a transport-class failure asks for ONE debounced
  /// check. The single call every provider's `catch` uses.
  void reportError(Object error) {
    if (error is MadarError && isTransportError(error)) requestCheck();
  }

  /// A person asked (pull to refresh, Sync now): check now and wait for the
  /// answer. Without the app's checker (a test) it asks the core itself.
  Future<void> checkNow() async {
    final check = _checker;
    if (check != null) {
      await check(force: true);
      return;
    }
    checkStarted();
    try {
      await ref.read(bridgeProvider).refreshConnectivity();
    } on Object {
      // The core keeps its own answer; the read below reports it.
    } finally {
      if (ref.mounted) checkFinished();
    }
  }

  /// The app is about to run its first check (it marks this before the
  /// first frame, so the first frame already says "checking").
  void expectCheck() {
    _expected = true;
    sample();
  }

  /// A connection check began.
  void checkStarted() {
    _expected = false;
    _checksRunning++;
    sample();
  }

  /// A connection check reached the server (the fast probe answered): that
  /// is evidence before the full check ends.
  void noteEvidence() {
    _evidence = true;
    sample();
  }

  /// A connection check ended, whatever it found: its answer is evidence.
  void checkFinished() {
    if (_checksRunning > 0) _checksRunning--;
    _evidence = true;
    _publish(_compose(state).copyWith(checkedAt: _now()));
  }

  /// What the till knew about the server is stale (it slept, or sat in the
  /// background): say "checking" until a fresh check answers.
  void markStale() {
    _evidence = false;
    // Unknown only while a check will answer: without the app's checker (a
    // test) the core's last answer stands rather than "checking" for ever.
    _expected = _checker != null;
    sample();
    requestCheck(force: true);
  }

  /// The app opened (or reopened) the live stream. Said again of a stream that
  /// is open, it changes nothing: no second "connected" would ever come.
  void realtimeArmed() {
    if (_realtimeArmed) return;
    _realtimeArmed = true;
    _realtimeConnected = null;
    sample();
  }

  /// The app closed the live stream (background, sign-out).
  void realtimeDisarmed() {
    _realtimeArmed = false;
    _realtimeConnected = null;
    sample();
  }

  /// The live stream connected or dropped. A drop while online is a failed
  /// request: worth one debounced check.
  void realtimeEdge({required bool connected}) {
    _realtimeConnected = connected;
    sample();
    if (!connected && state.isOnline) requestCheck();
  }

  /// Start the local beat (the app does, once). Each beat re-reads the core;
  /// a beat that arrives [staleAfter] late means the device slept.
  void startBeat() {
    _beat?.cancel();
    _lastBeat = _now();
    _beat = Timer.periodic(beatEvery, (_) => beat());
  }

  /// One beat (public for tests).
  @visibleForTesting
  void beat() {
    final now = _now();
    final last = _lastBeat;
    _lastBeat = now;
    if (last != null && now.difference(last) >= staleAfter) {
      markStale();
      return;
    }
    sample();
  }

  // ── the reducer ───────────────────────────────────────────────────────

  TillConnection _compose(TillConnection prev, {bool atBuild = false}) {
    final bridge = ref.read(bridgeProvider);

    bool? signedIn;
    try {
      signedIn = bridge.currentSession() != null;
    } on Object {
      signedIn = null;
    }
    final session = signedIn ?? prev.signedIn;
    final had = _hadSession;
    final signed = !atBuild && had != null && had != session;
    if (signed) {
      // A sign-in answered the question itself (online, or the offline PIN
      // fallback); a sign-out leaves nothing to know.
      _evidence = session;
    }
    _hadSession = session;

    SyncStatusView? sync;
    try {
      sync = bridge.syncStatus();
    } on Object {
      sync = null;
    }

    var lan = prev.lan;
    try {
      final view = bridge.lanStatus();
      lan = LanLink(
        running: view.running,
        peers: view.running ? view.peerCount : 0,
        lastError: view.lastError,
        peerSkewMinutes: view.peerSkewMinutes.abs(),
        status: view,
      );
    } on Object {
      // The relay is optional; the last reading stands.
    }

    var subscribed = false;
    try {
      subscribed = bridge.isRealtimeSubscribed();
    } on Object {
      subscribed = _realtimeArmed;
    }
    final realtime = !session || !(subscribed || _realtimeArmed)
        ? RealtimeLink.off
        : switch (_realtimeConnected) {
            null => RealtimeLink.connecting,
            true => RealtimeLink.live,
            false => RealtimeLink.down,
          };

    var skew = prev.clockSkewMinutes;
    try {
      skew = bridge.clockSkewMinutes();
    } on Object {
      // Keep the last reading.
    }

    if (sync == null) {
      if (signed) _onCore?.call(signedIn: session, online: prev.isOnline);
      // The core could not answer: the last honest reading stands.
      return prev.copyWith(
        signedIn: session,
        lan: lan,
        realtime: realtime,
        clockSkewMinutes: skew,
      );
    }

    // A flip of the core's own flag is evidence: the core flips only on a
    // real request's outcome.
    if (_coreOnline != null && _coreOnline != sync.online) _evidence = true;
    final wentOffline = (_coreOnline ?? false) && !sync.online;
    _coreOnline = sync.online;
    if (signed || (wentOffline && session)) {
      _onCore?.call(signedIn: session, online: sync.online);
    }

    final target = !session
        ? ServerReach.unknown
        : (!_evidence && (_checksRunning > 0 || _expected))
        ? ServerReach.unknown
        : (sync.online ? ServerReach.online : ServerReach.offline);
    final server = atBuild ? target : _debounced(prev.server, target);

    final authPaused = sync.authPaused;
    final reason = sync.freshness.reason;
    final ConnectionProblem problem;
    if (authPaused) {
      problem = ConnectionProblem.auth;
    } else if (server == ServerReach.offline) {
      problem = ConnectionProblem.network;
    } else if (server == ServerReach.online &&
        (reason == 'server_error' || sync.staleReason == 'http_error')) {
      problem = ConnectionProblem.server;
    } else {
      problem = ConnectionProblem.none;
    }

    // Only an answer backed by evidence is "known": the core's cold
    // offline-until-proven flag at boot is not news, and coming online from
    // it is no reconnect.
    var reconnects = prev.reconnects;
    if (server != ServerReach.unknown && _evidence) {
      if (server == ServerReach.online &&
          _lastKnown == ServerReach.offline &&
          !atBuild) {
        reconnects++;
      }
      _lastKnown = server;
    }

    return TillConnection(
      signedIn: session,
      server: server,
      realtime: realtime,
      lan: lan,
      pending: sync.pendingOutbox,
      dead: sync.deadOutbox,
      blocked: sync.blocked,
      blockedClose: sync.blockedClose,
      authPaused: authPaused,
      lastSyncAt: DateTime.tryParse(sync.lastOkAt ?? ''),
      checkedAt: prev.checkedAt,
      clockSkewMinutes: skew,
      freshnessBanner: sync.freshness.banner,
      problem: problem,
      reconnects: reconnects,
      sync: sync,
    );
  }

  /// Online and offline swap at most once per [dwell]; a change asked for
  /// inside the window is applied when it ends, from the latest reading.
  ServerReach _debounced(ServerReach shown, ServerReach target) {
    if (target == shown) return shown;
    final now = _now();
    final last = _lastServerChange;
    final immediate =
        shown == ServerReach.unknown ||
        target == ServerReach.unknown ||
        last == null ||
        now.difference(last) >= dwell;
    if (immediate) {
      _lastServerChange = now;
      _dwellTimer?.cancel();
      _dwellTimer = null;
      return target;
    }
    _dwellTimer ??= Timer(dwell - now.difference(last), () {
      _dwellTimer = null;
      if (ref.mounted) sample();
    });
    return shown;
  }

  void _publish(TillConnection next) {
    final prev = state;
    if (next == prev) return;
    state = next;
    // The PARK edge, not a connectivity edge: a token refused mid-till, with
    // the till online all along, crosses no reconnect. Asked only once the
    // till shows online, because the shell drops the request before that: a
    // park told while it still says "checking" surfaces when it is back.
    if (next.authPaused &&
        next.isOnline &&
        !(prev.authPaused && prev.isOnline)) {
      ref.read(reauthRequestProvider.notifier).request();
    }
  }
}

/// THE till's connection state. Every surface reads this and nothing else:
/// no screen calls `syncStatus()`, `lanStatus()` or `connectivity_plus` for
/// connection facts (the guard test in `app_core/test` fails if one does).
final tillConnectionProvider =
    NotifierProvider<TillConnectionNotifier, TillConnection>(
      TillConnectionNotifier.new,
    );
