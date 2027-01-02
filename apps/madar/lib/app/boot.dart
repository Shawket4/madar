import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart' show MadarKeyLegend;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` moved to the misc library in Riverpod 3.
import 'package:flutter_riverpod/misc.dart';
import 'package:madar/app/diagnostics.dart';
import 'package:madar/app/host_vault.dart';
import 'package:madar/app/hub_device.dart';
import 'package:madar/app/lan_bonjour.dart';
import 'package:madar/app/lan_retry.dart';
import 'package:madar/app/updates.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rust_bridge/rust_bridge.dart';
import 'package:url_launcher/url_launcher.dart';

/// Base URL override for dev builds:
/// `flutter run --dart-define=MADAR_API=http://192.168.1.10:8080`.
/// The edition has no server of its own to fall back to: its build names one.
const apiBase = String.fromEnvironment(
  'MADAR_API',
  defaultValue: kEdition ? '' : 'https://api.madar-pos.cloud',
);

/// The app's name where the system shows it.
const appTitle = String.fromEnvironment(
  'APP_NAME',
  defaultValue: 'Madar Cashier',
);
const _environment = String.fromEnvironment('MADAR_ENV', defaultValue: 'prod');

/// This build's version as the platform bundle reports it (the pubspec
/// `version`), for the core's client header. `null` when the platform cannot
/// say (a test host without the plugin) — the core then falls back.
Future<String?> appVersion() async {
  try {
    final version = (await PackageInfo.fromPlatform()).version;
    return version.isEmpty ? null : version;
  } on Object {
    return null;
  }
}

/// What a successful boot yields: the live core handle + the host vault.
class BootData {
  const BootData({required this.core, required this.vault});

  final MadarCore core;
  final HostVault vault;
}

/// A failed boot — pre-localized where the core got far enough to
/// translate, raw otherwise (the natives' exact fallback).
class BootFailure implements Exception {
  const BootFailure({required this.message, required this.retryLabel});

  final String message;
  final String retryLabel;

  @override
  String toString() => message;
}

/// "Retry" before the core can translate anything — the boot failed, so
/// the core's tables may be unreachable. Bilingual on the device locale,
/// never a raw `sync.retry` key on screen.
String bootRetryFallback([String? languageCode]) {
  final code = languageCode ?? PlatformDispatcher.instance.locale.languageCode;
  return code == 'ar' ? 'إعادة المحاولة' : 'Retry';
}

/// The core's word for [key], or [fallback] when the core has none (a
/// missing key comes back as the key itself).
String _trOr(MadarBridge? bridge, String key, String fallback) {
  final word = bridge?.tr(key: key);
  return word == null || word.isEmpty || word == key ? fallback : word;
}

/// Boot: open the store, start the core, attach the vault command stream,
/// restore the persisted session. NO business logic lives here — the core
/// decides online/offline, token custody, validation, and the route.
/// Saves the legend choice as it changes; one listener however many boots.
VoidCallback? _keyLegendPersister;

void _restoreKeyLegend(HostVault vault) {
  final always = MadarKeyLegend.always;
  if (_keyLegendPersister case final old?) always.removeListener(old);
  always.value = vault.keyLegendAlways;
  always.addListener(
    _keyLegendPersister = () => vault.keyLegendAlways = always.value,
  );
}

/// Open the vault and start the core: the first half of a boot, shared with
/// the headless update starts (`--madar-verify-boot`, the update selftest),
/// which run the same core against the same store with no window.
Future<(MadarCore, HostVault)> startCore() async {
  final vault = await HostVault.open();
  final docs = await getApplicationSupportDirectory();
  final core = await MadarCore.start(
    config: MadarConfig(
      baseUrl: apiBase,
      environment: _environment,
      dbPath:
          '${docs.path}${Platform.pathSeparator}${kEdition ? 'till' : 'madar'}.db',
      locale: vault.locale.isEmpty ? 'en' : vault.locale,
      appVersion: await appVersion(),
    ),
  );
  return (core, vault);
}

class BootNotifier extends AsyncNotifier<BootData> {
  @override
  Future<BootData> build() async {
    MadarCore? core;
    try {
      final (started, vault) = await startCore();
      core = started;
      // Who this build is, for the updater; on Windows its start is also
      // the sign the update helper waits for (`boot-ok`).
      if (!kEdition) await configureUpdates(core.bridge);
      // The launch's boot finished: nothing to count, no snapshot to keep.
      // And the core may now answer a request the owner opens for this till.
      if (!kEdition) {
        diagBootFinished(storeDir: await diagStoreDir());
        core.bridge.diagConfigure(
          releaseSecret: diagReleaseSecret,
          meta: await diagMeta(),
        );
      }

      // Session durability is core-owned now: one sync local read re-hydrates
      // the persisted session from the core's own store. No host vault, no
      // write-ordering queue — that whole class of race is gone.
      core.bridge.restoreSessionCached();
      // Persisted landscape flip — seed + wire the persister. The controller
      // is an app-global singleton (it spans both provider containers), so
      // it's wired directly rather than through an override.
      OrientationController.instance.persister = ({required landscapeRight}) {
        vault.landscapeRight = landscapeRight;
      };
      OrientationController.instance.restoreFlip(
        landscapeRight: vault.landscapeRight,
      );
      // Persisted tablet-cutoff override — same wiring shape as the flip.
      OrientationController.instance.thresholdPersister =
          ({required tabletThresholdInches}) {
            vault.tabletThresholdInches = tabletThresholdInches;
          };
      OrientationController.instance.restoreTabletThresholdInches(
        vault.tabletThresholdInches,
      );
      // Persisted orientation-mode override (follow-device / portrait /
      // landscape) — same wiring shape as the flip. The Android activity
      // already applied this same persisted value natively before Flutter
      // started (see MainActivity.kt); this just keeps the controller (and
      // SystemChrome) in sync for the rest of the session.
      OrientationController.instance.modePersister = ({required mode}) {
        vault.orientationMode = mode.name;
      };
      OrientationController.instance.restoreMode(
        OrientationMode.parse(vault.orientationMode),
      );
      // The keyboard keys always shown, or only while Alt is held: an
      // app-global switch like the flip, seeded and persisted the same way.
      _restoreKeyLegend(vault);
      return BootData(core: core, vault: vault);
    } on Object catch (e) {
      final bridge = core?.bridge;
      throw BootFailure(
        message: e is MadarError && bridge != null
            ? bridge.humanMessage(e)
            : '$e',
        retryLabel: _trOr(bridge, 'sync.retry', bootRetryFallback()),
      );
    }
  }
}

/// Never tried again by itself: Riverpod would do it ten times behind the
/// splash, a minute and more, before the page with "Retry" showed.
final bootProvider = AsyncNotifierProvider<BootNotifier, BootData>(
  BootNotifier.new,
  retry: (_, _) => null,
);

/// The READY-subtree overrides: the booted core + the host hooks (locale
/// and theme persistence into the vault, the session-gated realtime
/// armer). Installed on the fresh container that scopes `MadarShell`.
List<Override> readyScopeOverrides(BootData boot) {
  return [
    coreProvider.overrideWithValue(boot.core),
    // Boot-time theme seed as an OVERRIDE — never a mutation during build.
    // The vault keeps the choice by name (light · dark · system).
    themeChoiceProvider.overrideWith(
      () =>
          ThemeChoiceNotifier(initial: ThemeChoice.parse(boot.vault.themeMode)),
    ),
    motionChoiceProvider.overrideWith(
      () =>
          MotionChoiceNotifier(initial: MotionChoice.parse(boot.vault.motion)),
    ),
    motionChoicePersisterProvider.overrideWithValue((choice) {
      boot.vault.motion = choice.name;
    }),
    sellLayoutProvider.overrideWith(
      () =>
          SellLayoutNotifier(initial: SellLayout.parse(boot.vault.sellLayout)),
    ),
    sellLayoutPersisterProvider.overrideWithValue((layout) {
      boot.vault.sellLayout = layout.name;
    }),
    localePersisterProvider.overrideWithValue((locale) {
      boot.vault.locale = locale;
    }),
    themeChoicePersisterProvider.overrideWithValue((choice) {
      boot.vault.themeMode = choice.name;
    }),
    // "Sign up free" on the first-run screen opens the web sign-up in the
    // browser, on every platform url_launcher covers.
    externalLinkOpenerProvider.overrideWithValue(
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
    ),
    realtimeArmerProvider.overrideWith((ref) {
      final armer = RealtimeArmer(core: boot.core, ref: ref);
      ref.onDispose(armer.dispose);
      return armer.call;
    }),
  ];
}

/// Opens the device's ONE session-level realtime subscription + the LAN
/// relay — the natives' post-login lifecycle. Idempotent: the core no-ops
/// while a subscription is alive; we only re-attach after sign-out tore
/// ours down. Realtime events fan out through the app_core providers:
/// ticks bump the per-board counters, connection changes feed the till's one
/// connection state ([tillConnectionProvider]), and core-raised alerts land
/// in [alertProvider] for the chrome's toast + chime.
class RealtimeArmer {
  RealtimeArmer({required MadarCore core, required Ref ref})
    : _core = core,
      _ref = ref {
    _gate.attach();
  }

  /// Closes the live stream while the app is in the background and reopens
  /// it on resume. The server pushes a new order over FCM only to a till with
  /// no live stream (SSE first, push as the fallback), and a suspended iOS
  /// app can keep a socket that still looks open, so the till must close it.
  late final BackgroundRealtimeGate _gate = BackgroundRealtimeGate(
    suspend: _suspend,
    resume: resumeWith(
      reopen: () {
        unawaited(_core.bridge.hubInFront(front: true));
        call();
      },
      reread: _reread,
    ),
  );

  /// Coming back re-reads every board from the local rows, at most once per
  /// 15 s (the server's changes arrive by the reconnect's catch-up pull).
  late final ResumeReread _reread = ResumeReread(
    reread: () => applyTableChanges(_ref, boardTables),
  );

  TillConnectionNotifier get _connection =>
      _ref.read(tillConnectionProvider.notifier);

  void _suspend() {
    unawaited(_core.bridge.hubInFront(front: false));
    final rt = _realtime;
    _realtime = null;
    rt?.stop();
    if (rt != null) _connection.realtimeDisarmed();
    unawaited(_events?.cancel());
    unawaited(_alerts?.cancel());
    _events = null;
    _alerts = null;
  }

  final MadarCore _core;
  final Ref _ref;

  RealtimeSession? _realtime;
  bool _starting = false;
  StreamSubscription<RealtimeMessage>? _events;
  StreamSubscription<AlertCommand>? _alerts;

  /// Keeps the LAN relay started while signed in (backoff 5s → 60s); a
  /// failed start used to be swallowed once and never retried.
  late final LanRetrier _lan = LanRetrier(
    start: _core.bridge.lanStart,
    isRunning: _core.bridge.lanActive,
    // Where the branch has a hub, a device is on the shop's network with nobody
    // signed in on it: the others may be working through it.
    signedIn: () => _core.bridge.currentSession() != null || _hubOn,
    // Native Bonjour advertises + browses once the relay runs (the iPad's
    // only discovery path; a second one everywhere else).
    onStarted: () => unawaited(_bonjour.ensure()),
  );
  late final LanBonjour _bonjour = LanBonjour(bridge: _core.bridge);

  /// This device's part in the branch hub: nothing where there is none.
  late final HubDevice _hub = HubDevice(
    setup: _core.bridge.hubSetup,
    newSecret: _core.bridge.hubNewSecret,
    unlock: (secret) => _core.bridge.hubUnlock(secret: secret),
    unlockDesktop: _core.bridge.hubUnlockDesktop,
  );
  bool get _hubOn => _core.bridge.hubSetup().isOn;
  late final TableChangeWatcher _tables = TableChangeWatcher(
    subscribe: _core.bridge.watchTables,
    apply: (tables) => applyTableChanges(_ref, tables),
  );

  /// The `realtimeArmerProvider` hook — `ShellNotifier.refresh` calls it
  /// after every state-moving bridge call; the subscription is
  /// session-gated so it arms on login and disarms after sign-out.
  void call() => unawaited(_ensure());

  Future<void> _ensure() async {
    // The core's table-change stream drives every board re-read: a pull that
    // landed, a sale rung here, a peer's mirrored op, a realtime event. One
    // subscription for the app's life; it outlives sign-outs.
    // Resubscribes with backoff if the stream drops, and keeps the boards
    // re-reading while it is down (see TableChangeWatcher).
    _tables.start();
    unawaited(_hub.ensure());
    if (_core.bridge.currentSession() == null) {
      if (_realtime != null) _connection.realtimeDisarmed();
      _realtime = null;
      if (_hubOn) {
        _lan.kick();
        return;
      }
      _lan.stop();
      unawaited(_bonjour.stop());
      return;
    }
    // Every arm (sign-in, shell refresh, network reconnect, app resume)
    // retries the LAN at once if it is not running yet.
    _lan.kick();
    // One start at a time: a second one, asked for while the first was on its
    // way, got a stream that never hears anything.
    if (_realtime != null || _starting) return;
    _starting = true;
    try {
      final rt = _realtime = await _core.startRealtime();
      _connection.realtimeArmed();
      _events = rt.events.listen(_onEvent);
      _alerts = rt.alerts.listen(
        (cmd) => _ref.read(alertProvider.notifier).emit(cmd),
      );
    } on Object {
      // Offline or already-subscribed — the connectivity heartbeat and the
      // next shell refresh retry naturally.
      _realtime = null;
    } finally {
      _starting = false;
    }
  }

  void _onEvent(RealtimeMessage message) {
    switch (message) {
      // Board re-reads ride the core's table-change stream: the core turns
      // every event (and the pull it nudges) into the tables it moves.
      case RealtimeMessage_Event():
        break;
      case RealtimeMessage_ConnectionChanged(:final connected):
        _connection.realtimeEdge(connected: connected);
    }
  }

  void dispose() {
    _gate.detach();
    _lan.dispose();
    unawaited(_bonjour.stop());
    _tables.dispose();
    unawaited(_events?.cancel());
    unawaited(_alerts?.cancel());
  }
}

/// What coming back to the front does: reopen the live stream — its connect
/// runs the core's catch-up pull, so what the server changed meanwhile lands
/// in the local rows — and re-read every board from those rows ([reread]:
/// at most once per 15 s, so switching apps is not a re-read storm).
void Function() resumeWith({
  required void Function() reopen,
  required ResumeReread reread,
}) => () {
  reopen();
  reread.resumed();
};

/// Tells the realtime owner when the app goes to the background (`paused`)
/// and comes back (`resumed`). Transient states (`inactive`: a call banner,
/// Control Center) and `hidden` on their own change nothing, so a till in
/// front keeps its stream.
class BackgroundRealtimeGate with WidgetsBindingObserver {
  BackgroundRealtimeGate({required this.suspend, required this.resume});

  final void Function() suspend;
  final void Function() resume;
  bool _suspended = false;

  void attach() => WidgetsBinding.instance.addObserver(this);

  void detach() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_suspended) {
      _suspended = true;
      suspend();
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      resume();
    }
  }
}
