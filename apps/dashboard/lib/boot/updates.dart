/// Windows over-the-air updates for the dashboard app: the core's update API
/// (`madar-core/src/updates.rs`) behind the shared package's [UpdateEngine].
library;

import 'package:app_update/app_update.dart';
import 'package:rust_bridge_dashboard/rust_bridge_dashboard.dart';

/// The dashboard's [UpdateEngine]: one-line calls into the core. It holds
/// no sale and no till, so a restart is always safe.
class DashUpdateEngine implements UpdateEngine {
  DashUpdateEngine(this.bridge);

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
        _ => '$e',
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
Future<DashUpdateEngine> configureDashUpdates(MadarBridge bridge) async {
  final (version, build) = await buildIdentity();
  bridge
    ..updateConfigure(
      app: 'dashboard',
      version: version,
      build: build,
      enabled: otaEnabled,
    )
    ..updateNoteBootOk();
  return DashUpdateEngine(bridge);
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
