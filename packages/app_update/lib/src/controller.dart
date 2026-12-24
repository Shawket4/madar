import 'dart:async';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:app_update/src/engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Closes the app for good (the helper waits for this process to end).
typedef AppExit = Future<void> Function();

Future<void> _exitApp() async {
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}

/// The update flow over one [UpdateEngine]: a check soon after launch and
/// every [checkEvery] after (silent when offline), a background download
/// once something newer is found, "Restart now" when it is safe, and the
/// install when the app closes otherwise. Never restarts on its own.
class UpdateController extends ChangeNotifier {
  /// A controller; call [start] once the core is configured.
  UpdateController({
    required this.engine,
    this.firstCheckAfter = const Duration(seconds: 20),
    this.checkEvery = const Duration(hours: 6),
    this.pollEvery = const Duration(seconds: 1),
    AppExit? exitApp,
  }) : _exit = exitApp ?? _exitApp;

  /// The core, through the app's bridge.
  final UpdateEngine engine;

  /// The first check waits this long, so launch stays quick.
  final Duration firstCheckAfter;

  /// Then one check every this long (the network rule: 6 h).
  final Duration checkEvery;

  /// The download's progress is re-read this often (a local read).
  final Duration pollEvery;

  final AppExit _exit;
  UpdateStatus _status = UpdateStatus.off;
  Timer? _first;
  Timer? _periodic;
  Timer? _poll;
  Timer? _watch;
  AppLifecycleListener? _lifecycle;
  bool _busy = false;
  bool _applying = false;
  bool _later = false;
  String? _applyError;
  bool _failed = false;
  (bool, bool)? _moment;

  /// What the core said last.
  UpdateStatus get status => _status;

  /// "Later" was pressed for the ready build (until the next one).
  bool get later => _later;

  /// Why the last Restart now / install did not start (a core code).
  String? get applyError => _applyError;

  /// The core's word for an `update.*` key.
  String t(String key) => engine.t(key);

  /// Begin: read the status, arm the timers and the close hook. An `off`
  /// build arms nothing.
  void start() {
    _set(engine.status());
    if (_status.isOff) return;
    _failed = !const {null, 'updated'}.contains(_status.lastResult);
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
    _first = Timer(firstCheckAfter, () => unawaited(checkNow()));
    _periodic = Timer.periodic(checkEvery, (_) => unawaited(checkNow()));
  }

  /// Ask the downloads host now, and download what it offers.
  Future<void> checkNow() async {
    if (_busy || _status.isOff || _applying) return;
    _busy = true;
    try {
      _set(engine.status().copyState('checking', keepReady: true));
      final s = await engine.check();
      _set(s);
      if (s.state == 'available') await _download();
    } on Object catch (e) {
      engine.log('check failed in the app: $e');
      _set(engine.status());
    } finally {
      _busy = false;
    }
  }

  Future<void> _download() async {
    _poll?.cancel();
    _poll = Timer.periodic(pollEvery, (_) {
      final s = engine.status();
      if (s.state == 'downloading') _set(s);
    });
    try {
      _set(await engine.download());
      if (_status.isReady) {
        _later = false;
        engine.log('ready ${_status.version}+${_status.build}');
      }
    } finally {
      _poll?.cancel();
      _poll = null;
    }
  }

  /// A sale is being rung up.
  bool get orderInProgress => engine.orderInProgress();

  /// Restart now may be offered (POS: no order, no till open).
  bool get safeToRestart => engine.safeToRestart();

  /// The blocking screen: a mandatory build is staged and no order is in
  /// progress. A build that cannot be installed never blocks: once a try
  /// failed the shop goes on selling, and it is tried again at close.
  bool get shouldBlock =>
      _status.isReady &&
      _status.mandatory &&
      !_failed &&
      !engine.orderInProgress();

  /// Install now: hand off to the helper (which restarts the app) and exit.
  /// Returns why it could not start, else does not come back. Pressed at the
  /// wrong moment it does nothing (a required build waits for the order only).
  Future<String?> restartNow() async {
    if (_applying || !_status.isReady) return null;
    if (_status.mandatory ? orderInProgress : !safeToRestart) {
      notifyListeners();
      return null;
    }
    _applying = true;
    _applyError = null;
    engine.log('restart now pressed');
    final error = engine.apply(restart: true);
    if (error != null) {
      _applying = false;
      _applyError = error;
      _failed = true;
      engine.log('restart now refused: $error');
      notifyListeners();
      return error;
    }
    await _exit();
    return null;
  }

  /// Not now: the prompt hides; the build still installs at close.
  void dismissPrompt() {
    _later = true;
    engine.log('later pressed');
    notifyListeners();
  }

  /// The last attempt's result has been seen.
  void ackResult() {
    engine.ackResult();
    _set(engine.status());
  }

  /// This device's channel. Checks at once on a change.
  Future<void> setBeta({required bool beta}) async {
    _set(engine.setBeta(beta: beta));
    await checkNow();
  }

  /// Re-read the status (cheap, local), e.g. when a screen opens.
  void refresh() => _set(engine.status());

  Future<AppExitResponse> _onExitRequested() async {
    if (!_applying && _status.isReady) {
      _applying = true;
      final error = engine.apply(restart: false);
      engine.log(
        error == null ? 'installing at close' : 'install at close: $error',
      );
    }
    return AppExitResponse.exit;
  }

  void _set(UpdateStatus s) {
    if (s == _status) return;
    _status = s;
    if (s.isReady) {
      _watch ??= Timer.periodic(const Duration(seconds: 2), (_) => _look());
    } else {
      _watch?.cancel();
      _watch = null;
    }
    notifyListeners();
  }

  /// While a build waits: a till opened or closed, an order begun or done,
  /// another language for the notes (local reads, never the network).
  void _look() {
    final moment = (safeToRestart, orderInProgress);
    if (moment != _moment) {
      _moment = moment;
      notifyListeners();
    }
    if (!_busy) refresh();
  }

  @override
  void dispose() {
    _first?.cancel();
    _periodic?.cancel();
    _poll?.cancel();
    _watch?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}

extension on UpdateStatus {
  /// This status with another state (a ready build stays ready).
  UpdateStatus copyState(String to, {bool keepReady = false}) => UpdateStatus(
    state: keepReady && isReady ? state : to,
    currentVersion: currentVersion,
    currentBuild: currentBuild,
    version: version,
    build: build,
    notes: notes,
    mandatory: mandatory,
    serverRequires: serverRequires,
    downloaded: downloaded,
    total: total,
    lastResult: lastResult,
    lastResultDetail: lastResultDetail,
    lastCheckedAt: lastCheckedAt,
    beta: beta,
  );
}
