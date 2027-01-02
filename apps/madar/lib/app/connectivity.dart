import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// App-wide connectivity awareness — the "actual device state" layer, with NO
/// blanket polling.
///
/// The core owns the online/offline decision (a confirmed `/health` probe or a
/// real outbox ack) and self-marks offline the instant an outbox send fails.
/// This service asks the core to re-evaluate only on genuine signals — never on
/// a fixed timer that would hammer the server across a large fleet:
///   1. the OS network state changing (connectivity_plus) — instant,
///   2. the app resuming to the foreground,
///   3. a FAILED transport request (a provider caught `Offline`/`Transient`
///      and reported it to the connection state, or the live stream dropped)
///      — debounced so a burst becomes one probe,
///   4. a person's pull to refresh or Sync now (forced, joins a running one).
///
/// The ONLY timer runs while the outbox has queued/failed work (a check every
/// minute) or while the device is OFFLINE (a re-check every 20s, queue or no
/// queue), also when the core went offline by itself or somebody signed in
/// offline. Both catch a SILENT recovery — the server returns with the link
/// never dropping, so no OS event fires. An online, idle fleet makes zero
/// polling traffic, and neither does a device with nobody signed in.
///
/// Sending the outbox is NOT this timer's job: the core's outbox pump sends
/// every op the moment it is queued and retries each at its own time, from
/// any thread (rust-core `pump.rs`, 2026-12-19). The minute check stays only
/// as a safety net for the connection state.
///
/// A reconnect shows at once: the fast `/health` probe flips the pill before
/// the drain and pull that follow, which can take minutes on a big backlog.
///
/// This is the OS adapter of the till's ONE connection state
/// ([TillConnectionNotifier]): it registers itself as the state's checker
/// and reports every check it runs ([TillConnectionNotifier.checkStarted],
/// [TillConnectionNotifier.noteEvidence], [TillConnectionNotifier.checkFinished]),
/// so every screen reads the answer from the state, never from here. A
/// return from a long background stay marks the state stale (the till says
/// "checking" until this check answers). An offline→online transition calls
/// [onReconnect] so the app re-arms realtime + LAN (a subscription that
/// failed to start while offline retries there — the job the removed 15s
/// heartbeat used to do).
class ConnectivityService with WidgetsBindingObserver {
  ConnectivityService({
    required this.core,
    required this.connection,
    required this.onReconnect,
    this.onNetworkSignal,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final MadarCore core;

  /// The till's one connection state, fed by every check run here.
  final TillConnectionNotifier connection;
  final VoidCallback onReconnect;
  final DateTime Function() _clock;

  /// Any OS network change or app resume, online or not — the LAN relay
  /// needs no internet, so it retries on these rather than on [onReconnect].
  final VoidCallback? onNetworkSignal;

  /// Safety-net check cadence — active ONLY while the outbox has
  /// pending/failed rows. The core's pump does the sending; this only
  /// re-checks the connection.
  static const _drainPeriod = Duration(seconds: 60);

  /// Recovery re-check while offline — one `/health` per offline device.
  static const _offlinePeriod = Duration(seconds: 20);

  /// A check already running — a second trigger joins it instead of racing
  /// it (two interleaved checks could each read the other's half-set state).
  Future<void>? _running;

  /// When the app went to the background, for the stale-on-return rule.
  DateTime? _backgroundSince;

  /// Coalesce a burst of failed requests into a single `/health` probe.
  static const _debounce = Duration(seconds: 3);

  final _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _drainTimer;
  bool _online = true;
  bool _stopped = false;
  DateTime? _lastProbe;

  /// Begin observing. Fires an immediate probe so the state is fresh at boot.
  void start() {
    connection.registerChecker(check, onCore: _coreSaid);
    WidgetsBinding.instance.addObserver(this);
    _sub = _connectivity.onConnectivityChanged.listen(
      (_) {
        onNetworkSignal?.call();
        // Whether the OS reports a network or none, confirm with a real probe
        // — "connected" can still be a captive portal or an unreachable server.
        unawaited(_probe(force: true));
      },
      // No OS signal at all (a Linux box without NetworkManager, which
      // connectivity_plus reads there): the probes below and the offline
      // re-check still run. Never an uncaught error.
      onError: (Object _) {},
    );
    unawaited(_probe(force: true));
  }

  void dispose() {
    _stopped = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sub?.cancel());
    _drainTimer?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _backgroundSince ??= _clock();
      case AppLifecycleState.resumed:
        final since = _backgroundSince;
        _backgroundSince = null;
        onNetworkSignal?.call();
        // A long stay away (a till left overnight, a phone in a pocket):
        // the last answer is stale. Say "checking" until the probe answers.
        if (since != null &&
            _clock().difference(since) >= TillConnectionNotifier.staleAfter) {
          connection.markStale();
        }
        unawaited(_probe(force: true));
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// The connection state's checker: [force] skips the debounce; the future
  /// completes when the check (this one, or the one it joined) is done.
  Future<void> check({required bool force}) => _probe(force: force);

  /// The core went offline by itself (a send got no answer), or a person
  /// signed in or out. Reads and the live stream may go on working offline, so
  /// nothing else would start a check, and the queue waits for one. Arms the
  /// one timer; a check that is due sooner already is left alone, so a core
  /// that keeps changing cannot put it off. Signed out, there is nothing to
  /// ask for: the queue goes with whoever signs in next.
  void _coreSaid({required bool signedIn, required bool online}) {
    if (_stopped) return;
    if (!signedIn) return _drainTimer?.cancel();
    final armed = !_online && (_drainTimer?.isActive ?? false);
    if (!online) _online = false;
    if (!armed) _schedule();
  }

  Future<void> _probe({required bool force}) async {
    if (_stopped) return;
    // A check already running answers this trigger too.
    final running = _running;
    if (running != null) {
      await running;
      return;
    }
    // Debounce failed-request probes so a storm of failures = one /health.
    final now = _clock();
    if (!force &&
        _lastProbe != null &&
        now.difference(_lastProbe!) < _debounce) {
      return;
    }
    _lastProbe = now;
    final run = _running = _check();
    try {
      await run;
    } finally {
      _running = null;
    }
  }

  Future<void> _check() async {
    connection.checkStarted();
    try {
      final wasOnline = _online;
      // 1. The fast probe. A reachable server flips the pill to online NOW —
      //    the drain and pull that follow a reconnect can take minutes on a
      //    big backlog, and the pill used to wait for all of it.
      var reachable = false;
      try {
        reachable = await core.bridge.probeConnectivity();
      } on Object {
        reachable = false;
      }
      if (_stopped) return;
      if (reachable) {
        _online = true;
        connection.noteEvidence();
        if (!wasOnline) onReconnect();
      }
      // 2. The full check: drains the backlog and pulls on a good link, and
      //    CONFIRMS offline (two unconfirmed failures) on a bad one.
      try {
        _online = await core.bridge.refreshConnectivity();
      } on Object {
        _online = false;
      }
      if (_stopped) return;
      if (!wasOnline && _online && !reachable) onReconnect();
      _schedule();
    } finally {
      if (!_stopped) connection.checkFinished();
    }
  }

  /// The one timer. While there is queued work it re-checks every minute; while
  /// OFFLINE it re-checks every [_offlinePeriod] even with nothing queued —
  /// otherwise a server that comes back without the OS reporting a network
  /// change (Wi-Fi never dropped) leaves the pill reading offline until the
  /// app is resumed. Online with an empty queue, or signed out: no timer, no
  /// traffic.
  void _schedule() {
    _drainTimer?.cancel();
    try {
      if (core.bridge.currentSession() == null) return;
    } on Object {
      // Not known: it goes on asking.
    }
    var pending = 0;
    var failed = 0;
    try {
      final status = core.bridge.syncStatus();
      pending = status.pendingOutbox;
      failed = status.deadOutbox;
    } on Object {
      // Leave the counts at zero; the offline branch still re-checks.
    }
    final next = !_online
        ? _offlinePeriod
        : (pending > 0 || failed > 0)
        ? _drainPeriod
        : null;
    if (next != null) {
      _drainTimer = Timer(next, () => unawaited(_probe(force: true)));
    }
  }
}
