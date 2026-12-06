import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:madar/app/boot.dart' show apiBase;
import 'package:madar/app/host_vault.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// This release build's diagnostics secret, made per build by CI
/// (`.github/scripts/diag-secret.sh`). Empty in a dev build: it can save a
/// copy to a file but never send one.
const diagReleaseSecret = String.fromEnvironment('MADAR_DIAG_SECRET');

/// The desktop launch flag (Windows' `Send diagnostics.cmd`, `open --args`).
const diagnosticsFlag = '--madar-diagnostics';

/// The phones' launch shortcut (Android dynamic shortcut, iOS quick action):
/// `take` once at launch, `open` while running.
const _launchChannel = MethodChannel('madar/diagnostics_launch');

/// The folder the store lives in (`madar.db*`), as `startCore` opens it.
Future<String> diagStoreDir() async =>
    (await getApplicationSupportDirectory()).path;

/// Before the first frame: open the diagnostic screen instead of the till when
/// a launch shortcut asked for it, or when the boots before this one kept
/// failing. Otherwise this launch's boot is counted until `startCore` finishes.
Future<void> prepareDiagnostics(List<String> args) async {
  _launchChannel.setMethodCallHandler((call) async {
    if (call.method == 'open') {
      DiagnosticsLauncher.open(const DiagRequest('shortcut'));
    }
  });
  try {
    await MadarCore.initRuntime();
  } on Object {
    return; // No library: the boot will say so, and nothing here could run.
  }
  if (args.contains(diagnosticsFlag) || await _shortcutLaunch()) {
    DiagnosticsLauncher.open(const DiagRequest('shortcut'));
    return;
  }
  final unfinished = diagBootBegin(storeDir: await diagStoreDir());
  if (unfinished >= diagCrashLoop()) {
    DiagnosticsLauncher.open(
      DiagRequest('crash_loop', unfinishedBoots: unfinished),
    );
  }
}

Future<bool> _shortcutLaunch() async {
  if (!Platform.isAndroid && !Platform.isIOS) return false;
  try {
    return await _launchChannel.invokeMethod<bool>('take') ?? false;
  } on Object {
    return false;
  }
}

/// The boot-failure screen's way in, worded; null when the library itself
/// did not load (then nothing here could run).
String? diagEntryLabel() {
  try {
    return diagTr(
      locale: PlatformDispatcher.instance.locale.languageCode,
      key: 'diag.title',
    );
  } on Object {
    return null;
  }
}

/// Who this build is, for the dump's manifest and claims.
Future<DiagMeta> diagMeta() async {
  var (version, build) = ('', '');
  try {
    final info = await PackageInfo.fromPlatform();
    (version, build) = (info.version, info.buildNumber);
  } on Object {
    // A host without the plugin: the manifest says less, the dump still goes.
  }
  return DiagMeta(
    app: 'pos',
    appVersion: version,
    build: build,
    platform: Platform.operatingSystem,
    osVersion: Platform.operatingSystemVersion,
    deviceModel: '',
    installId: '',
  );
}

/// Where "Save to file" puts the copy: somewhere a person can reach it from
/// another computer (Downloads on a desktop, the app's folder on the USB
/// storage on Android, Files › Madar on iOS).
Future<Directory> _saveDir() async {
  if (Platform.isIOS) return await getApplicationDocumentsDirectory();
  if (Platform.isAndroid) {
    return await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
  }
  return await getDownloadsDirectory() ??
      await getApplicationDocumentsDirectory();
}

/// The diagnostic screen: seal a copy of the store to the owner's key, then
/// send it into a request the owner opened, or save it to a file. Runs with
/// or without a core, so its words come from `diagTr`, not the core.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({required this.request, super.key});

  final DiagRequest request;

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

enum _Busy { none, send, save }

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  String _locale = PlatformDispatcher.instance.locale.languageCode;
  final bool _available = diagAvailable();
  DiagDump? _dump;
  _Busy _busy = _Busy.none;
  String? _status;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    // The till's own language when it has one (kept by the host, not the core).
    unawaited(_useTillLanguage());
  }

  Future<void> _useTillLanguage() async {
    try {
      final vault = await HostVault.open();
      if (mounted && vault.locale.isNotEmpty) {
        setState(() => _locale = vault.locale);
      }
    } on Object {
      // Unreadable preferences: the device language stands.
    }
  }

  String _t(String key, [Map<String, String> args = const {}]) {
    var text = diagTr(locale: _locale, key: key);
    args.forEach((name, value) => text = text.replaceAll('{$name}', value));
    return text;
  }

  void _say(String text, {bool failed = false}) {
    if (!mounted) return;
    setState(() {
      _status = text;
      _failed = failed;
    });
  }

  /// The sealed copy, made once per visit.
  Future<DiagDump?> _sealed() async {
    if (_dump case final dump?) return dump;
    _say(_t('diag.preparing'));
    try {
      final work = Directory(
        '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}madar-diag',
      );
      return _dump = await diagSeal(
        storeDir: await diagStoreDir(),
        workDir: work.path,
        capture: widget.request.capture,
        meta: await diagMeta(),
      );
    } on Object catch (e) {
      _say(_t('diag.err_failed', {'detail': '$e'}), failed: true);
      return null;
    }
  }

  Future<void> _run(_Busy which, Future<void> Function(DiagDump) act) async {
    if (_busy != _Busy.none) return;
    setState(() => _busy = which);
    try {
      final dump = await _sealed();
      if (dump != null) await act(dump);
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  Future<void> _send(DiagDump dump) async {
    if (!dump.sendable) {
      return _say(_t('diag.err_too_large'), failed: true);
    }
    _say(_t('diag.sending'));
    final result = await diagSend(
      dump: dump,
      baseUrl: apiBase,
      releaseSecret: diagReleaseSecret,
      capture: widget.request.capture,
      meta: await diagMeta(),
    );
    if (result.dumpId case final id?) return _say(_t('diag.sent', {'id': id}));
    _say(
      _t('diag.err_${result.error}', {'detail': result.detail ?? ''}),
      failed: true,
    );
  }

  Future<void> _save(DiagDump dump) async {
    try {
      final dir = await _saveDir();
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp('[^0-9T]'), '')
          .substring(0, 15);
      final path =
          '${dir.path}${Platform.pathSeparator}madar-diagnostics-$stamp.age';
      await File(dump.path).copy(path);
      _say(_t('diag.saved', {'path': path}));
    } on Object catch (e) {
      _say(_t('diag.err_failed', {'detail': '$e'}), failed: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final request = widget.request;
    // Back to where it was opened from; a launch that skipped the till starts it.
    final leave = switch (request.capture) {
      'gesture' || 'boot_failure' => _t('diag.back'),
      _ => _t('diag.start_normally'),
    };
    final rtl = _locale.startsWith('ar');
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: MadarPageScaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.xxl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _t('diag.title'),
                    style: MadarType.h2.copyWith(color: colors.textPrimary),
                  ),
                  const SizedBox(height: Space.md),
                  if (request.unfinishedBoots > 0) ...[
                    Text(
                      _t('diag.crash_loop', {
                        'n': '${request.unfinishedBoots}',
                      }),
                      style: MadarType.body.copyWith(color: colors.danger),
                    ),
                    const SizedBox(height: Space.sm),
                  ],
                  Text(
                    _available ? _t('diag.explain') : _t('diag.unavailable'),
                    style: MadarType.body.copyWith(color: colors.textSecondary),
                  ),
                  if (_dump case final dump?) ...[
                    const SizedBox(height: Space.sm),
                    Text(
                      _t('diag.store_check', {'result': dump.quickCheck}),
                      style: MadarType.bodySm.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                  if (_status case final status?) ...[
                    const SizedBox(height: Space.lg),
                    Text(
                      status,
                      style: MadarType.body.copyWith(
                        color: _failed ? colors.danger : colors.textPrimary,
                      ),
                    ),
                  ],
                  const SizedBox(height: Space.xl),
                  if (_available) ...[
                    MadarButton(
                      label: _t('diag.send'),
                      loading: _busy == _Busy.send,
                      enabled: _busy == _Busy.none,
                      onTap: () => _run(_Busy.send, _send),
                    ),
                    const SizedBox(height: Space.md),
                    MadarButton(
                      label: _t('diag.save'),
                      variant: MadarButtonVariant.secondary,
                      loading: _busy == _Busy.save,
                      enabled: _busy == _Busy.none,
                      onTap: () => _run(_Busy.save, _save),
                    ),
                    const SizedBox(height: Space.md),
                  ],
                  MadarButton(
                    label: leave,
                    variant: MadarButtonVariant.ghost,
                    enabled: _busy == _Busy.none,
                    onTap: DiagnosticsLauncher.close,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
