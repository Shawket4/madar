import 'dart:async';
import 'dart:io' show exit;

import 'package:app_core/app_core.dart';
import 'package:app_update/app_update.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:madar/app/boot.dart';
import 'package:madar/app/connectivity.dart';
import 'package:madar/app/diagnostics.dart';
import 'package:madar/app/observability.dart';
import 'package:madar/app/shell.dart';
import 'package:madar/app/splash_mark.dart';
import 'package:madar/app/updates.dart';
import 'package:rust_bridge/rust_bridge.dart' show kEdition;

void main(List<String> args) {
  // The update helper (`--madar-verify-boot`) and the release gate
  // (`--madar-update-selftest`) start the till with no window: the core
  // only, then exit (windows/runner keeps the window hidden for these).
  if (!kEdition && isHeadlessUpdateStart(args)) {
    unawaited(_headless(args));
    return;
  }
  // Crash reporting wraps the WHOLE bootstrap so errors thrown while the
  // core is starting are reported too. When no SENTRY_DSN was baked in,
  // this is a straight pass-through — an unreported build is a supported
  // configuration, and an unreachable Sentry never blocks the till.
  unawaited(initObservability(() => _bootstrap(args)));
}

Future<void> _headless(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final code = await runHeadlessUpdate(args, () async {
    final (core, _) = await startCore();
    final engine = await configureUpdates(core.bridge);
    return engine;
  });
  exit(code);
}

Future<void> _bootstrap(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // A POS shows a BOUNDED menu, not an endless feed — Flutter's default
  // 100 MB decoded-image cache is sized for the latter. 32 MB comfortably
  // holds every cell-sized menu photo on screen plus scroll headroom
  // (decodes are already bounded to cell size via ResizeImage) and returns
  // ~70 MB of headroom to low-RAM tablets.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 32 << 20;
  // Lock orientation by device class: tablets/desktop → one landscape (with
  // a user flip, no auto-rotate), phones → portrait. Seed from the platform
  // view now; the MaterialApp builder confirms it from MediaQuery on the
  // first frame (physicalSize can be 0 pre-frame → default to tablet).
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  final size = view == null
      ? Size.zero
      : view.physicalSize / view.devicePixelRatio;
  OrientationController.instance.setDeviceClass(size: size);
  // A launch shortcut or a run of failed boots opens diagnostics first.
  if (!kEdition) await prepareDiagnostics(args);
  runApp(
    const ProviderScope(
      child: kEdition ? MadarApp() : _DiagnosticsGate(child: MadarApp()),
    ),
  );
}

/// While [DiagnosticsLauncher] holds a request, the diagnostic screen stands
/// in for the whole app (and the boot waits); closing it brings the app back.
class _DiagnosticsGate extends StatelessWidget {
  const _DiagnosticsGate({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DiagRequest?>(
      valueListenable: DiagnosticsLauncher.request,
      builder: (context, request, app) => request == null
          ? app!
          : _BootApp(
              key: const ValueKey('diagnostics'),
              home: DiagnosticsScreen(request: request),
            ),
      child: child,
    );
  }
}

/// Root widget: splash while the core boots, an ErrorState on failure, the
/// core-scoped shell once ready — cross-faded like the natives.
class MadarApp extends ConsumerWidget {
  const MadarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(bootProvider);
    return AnimatedSwitcher(
      duration: MotionSpec.gentleDuration,
      switchInCurve: MotionSpec.gentleCurve,
      switchOutCurve: MotionSpec.gentleCurve,
      child: boot.when(
        // "Retry" shows the splash again: the tap did something.
        skipLoadingOnRefresh: false,
        loading: () => const _BootApp(key: ValueKey('splash'), home: _Splash()),
        error: (error, _) => _BootApp(
          key: const ValueKey('boot-failed'),
          home: MadarPageScaffold(
            body: ErrorState(
              message: error is BootFailure ? error.message : '$error',
              retryLabel: error is BootFailure
                  ? error.retryLabel
                  : bootRetryFallback(),
              onRetry: () => ref.invalidate(bootProvider),
              secondaryLabel: kEdition ? null : diagEntryLabel(),
              onSecondary: kEdition || diagEntryLabel() == null
                  ? null
                  : () => DiagnosticsLauncher.open(
                      const DiagRequest('boot_failure'),
                    ),
            ),
          ),
        ),
        data: (data) => _ReadyScope(key: const ValueKey('ready'), boot: data),
      ),
    );
  }
}

/// The pre-core MaterialApp (splash / boot failure). Light theme — the
/// vault preference is seeded onto the READY subtree once boot completes,
/// matching the old shell's pre-boot default.
class _BootApp extends StatelessWidget {
  const _BootApp({required this.home, super.key});

  final Widget home;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appTitle,
      debugShowCheckedModeBanner: false,
      // A mouse wheel scrolls a sideways strip too (Windows tills).
      scrollBehavior: const MadarScrollBehavior(),
      theme: MadarTheme.light(),
      darkTheme: MadarTheme.dark(),
      themeMode: ThemeMode.light,
      builder: orientationProbe,
      home: home,
    );
  }
}

/// The READY subtree: a FRESH root container (not parent-linked — the
/// app_core providers declare no `dependencies:`, so a child-scope
/// override of [coreProvider] would not be visible to the providers
/// derived from it) carrying the booted core + the host hooks. Everything
/// under [MadarShell] resolves against this container.
class _ReadyScope extends StatefulWidget {
  const _ReadyScope({required this.boot, super.key});

  final BootData boot;

  @override
  State<_ReadyScope> createState() => _ReadyScopeState();
}

class _ReadyScopeState extends State<_ReadyScope> {
  late ProviderContainer _container;
  ConnectivityService? _connectivity;

  /// Windows over-the-air updates: checks, prompts, the install at close.
  /// An `off` build (every other platform, a debug build) arms nothing.
  UpdateController? _updates;

  /// Bumped by a reconfigure wipe: keys the shell so every screen, navigator
  /// and provider starts over exactly like a first launch.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _container = _createContainer();
    _updates = _createUpdates();
  }

  UpdateController? _createUpdates() => kEdition
      ? null
      : (UpdateController(engine: PosUpdateEngine(widget.boot.core.bridge))
          ..start());

  @override
  void didUpdateWidget(_ReadyScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A re-boot (retry after a transient failure) yields a new core — the
    // old container's state is all derived from the dead handle.
    if (!identical(oldWidget.boot, widget.boot)) {
      _connectivity?.dispose();
      _container.dispose();
      _container = _createContainer();
      _updates?.dispose();
      _updates = _createUpdates();
    }
  }

  ProviderContainer _createContainer() {
    final container = ProviderContainer(
      overrides: readyScopeOverrides(widget.boot),
    );
    // The boot check starts after the first frame; until it answers, the
    // till does not know whether the server is there, and must not repeat
    // the core's cold "offline until proven" as if it were news.
    container.read(tillConnectionProvider.notifier).expectCheck();
    // Arm the session-gated realtime subscription for a restored session —
    // the natives' post-boot lifecycle; `refresh()` re-arms after login.
    // Deferred past the frame: this state mounts DURING a build, where
    // provider mutations (tick bumps, connection flips) are forbidden.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_container, container)) {
        container.read(realtimeArmerProvider)();
        // App-wide connectivity awareness — OS network state + app resume +
        // failed-request triggers drive the core's online decision. No polling:
        // idle devices make zero connectivity traffic. Every check it runs
        // feeds the till's ONE connection state, which every screen reads;
        // the providers deep in the feature packages report transport-class
        // failures to that state, which asks this service for one debounced
        // /health confirm.
        _connectivity?.dispose();
        final connection = container.read(tillConnectionProvider.notifier);
        _connectivity = ConnectivityService(
          core: widget.boot.core,
          connection: connection,
          onReconnect: () => container.read(realtimeArmerProvider)(),
          onNetworkSignal: () => container.read(realtimeArmerProvider)(),
        )..start();
        connection.startBeat();
        container.read(deviceResetProvider.notifier).register(_resetDevice);
        // A diagnostics request the core answered in the background: say so.
        if (kEdition) return;
        container.listen(syncTickProvider, (_, _) {
          final notice = widget.boot.core.bridge.diagTakeNotice();
          if (notice != null) {
            container
                .read(appToastProvider.notifier)
                .show(notice, sticky: true);
          }
        });
      }
    });
    return container;
  }

  /// The core wiped the device: drop the whole container (every provider,
  /// cache and timer derived from the old data) and mount a fresh one.
  void _resetDevice() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final old = _container;
      _connectivity?.dispose();
      _connectivity = null;
      setState(() {
        _generation++;
        _container = _createContainer();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    });
  }

  @override
  void dispose() {
    _connectivity?.dispose();
    _container.dispose();
    _updates?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = UncontrolledProviderScope(
      container: _container,
      child: MadarShell(key: ValueKey(_generation)),
    );
    final updates = _updates;
    return updates == null
        ? shell
        : UpdateScope(controller: updates, child: shell);
  }
}

/// The boot splash, after the OS one: the same orbit at the same size (see
/// [SplashOrbit]), with a progress bar under it while the core starts. The
/// top spacer balances the bar so the orbit stays centred, where the native
/// splash left it.
class _Splash extends StatelessWidget {
  const _Splash();

  static const double _barHeight = 3;

  @override
  Widget build(BuildContext context) {
    return MadarPageScaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: Space.lg + _barHeight),
            if (kEdition)
              const MadarSymbol(size: 120)
            else
              SplashOrbit(
                dark: Theme.of(context).brightness == Brightness.dark,
              ),
            const SizedBox(height: Space.lg),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                minHeight: _barHeight,
                borderRadius: BorderRadius.circular(Radii.pill),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
