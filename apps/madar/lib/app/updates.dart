/// Windows over-the-air updates for the till: the core's update API
/// (`madar-core/src/updates.rs`) behind the shared package's [UpdateEngine].
/// The core decides and verifies; `app_update` only sequences and draws.
library;

import 'package:app_update/app_update.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The till's [UpdateEngine]: one-line calls into the core.
class PosUpdateEngine implements UpdateEngine {
  PosUpdateEngine(this.bridge);

  final MadarBridge bridge;

  @override
  UpdateStatus status() => _map(bridge.updateStatus());

  @override
  Future<UpdateStatus> check() async => _map(await bridge.updateCheck());

  @override
  Future<UpdateStatus> download() async => _map(await bridge.updateDownload());

  @override
  String? apply({required bool restart}) {
    try {
      bridge.updateApply(restart: restart);
      return null;
    } on MadarError catch (e) {
      return switch (e) {
        MadarError_Validation(:final detail) => detail,
        _ => bridge.humanMessage(e),
      };
    }
  }

  @override
  void ackResult() => bridge.updateAckResult();

  @override
  UpdateStatus setBeta({required bool beta}) =>
      _map(bridge.updateSetBeta(beta: beta));

  @override
  void log(String line) => bridge.updateLog(line: line);

  @override
  bool orderInProgress() => bridge.updateOrderInProgress();

  @override
  bool safeToRestart() => bridge.updateSafeToRestart();

  @override
  String t(String key) => bridge.tr(key: key);
}

/// Tell the core who this build is (a Windows release build updates
/// itself; anything else stays `off`) and that it started.
Future<PosUpdateEngine> configureUpdates(MadarBridge bridge) async {
  final (version, build) = await buildIdentity();
  bridge
    ..updateConfigure(
      app: 'pos',
      version: version,
      build: build,
      enabled: otaEnabled,
    )
    ..updateNoteBootOk();
  return PosUpdateEngine(bridge);
}

UpdateStatus _map(UpdateStatusView v) => UpdateStatus(
  state: v.state,
  currentVersion: v.currentVersion,
  currentBuild: v.currentBuild,
  version: v.version,
  build: v.build,
  notes: v.notes,
  mandatory: v.mandatory,
  serverRequires: v.serverRequires,
  downloaded: v.downloaded,
  total: v.total,
  detail: v.detail,
  lastResult: v.lastResult,
  lastResultDetail: v.lastResultDetail,
  lastCheckedAt: v.lastCheckedAt,
  beta: v.beta,
);
