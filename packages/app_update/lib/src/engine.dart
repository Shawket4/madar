import 'package:flutter/foundation.dart';

/// What the core says about updates (`madar-core` `UpdateStatusView`),
/// copied out of either app's generated bridge type.
@immutable
class UpdateStatus {
  /// A status as the core reported it.
  const UpdateStatus({
    required this.state,
    this.currentVersion = '',
    this.currentBuild = 0,
    this.version,
    this.build,
    this.notes = '',
    this.mandatory = false,
    this.serverRequires = false,
    this.downloaded = 0,
    this.total = 0,
    this.detail,
    this.lastResult,
    this.lastResultDetail,
    this.lastCheckedAt,
    this.beta = false,
  });

  /// A build that never updates itself (not a Windows release build).
  static const off = UpdateStatus(state: 'off');

  /// `off`, `idle`, `checking`, `up_to_date`, `available`, `downloading`,
  /// `ready`, `error`.
  final String state;
  final String currentVersion;
  final int currentBuild;
  final String? version;
  final int? build;

  /// The release notes in the active language.
  final String notes;

  /// The release must be installed (blocking once no order is in progress).
  final bool mandatory;

  /// The server refused this build as too old.
  final bool serverRequires;
  final int downloaded;
  final int total;

  /// Why the last step failed (a core code: `offline`, `bad_signature`, …).
  final String? detail;

  /// The last install attempt's result, shown once: `updated`, `reverted`,
  /// `blocked`, `busy`, `failed`, `app_still_running`, `broken`.
  final String? lastResult;
  final String? lastResultDetail;
  final String? lastCheckedAt;
  final bool beta;

  /// Not an OTA build: nothing is shown.
  bool get isOff => state == 'off';

  /// Staged and checked: installs on Restart now or at close.
  bool get isReady => state == 'ready';

  /// A check or a download is running.
  bool get isBusy => state == 'checking' || state == 'downloading';

  /// The download's share done, 0..1.
  double get progress => total <= 0 ? 0 : (downloaded / total).clamp(0, 1);

  @override
  bool operator ==(Object other) =>
      other is UpdateStatus &&
      other.state == state &&
      other.currentVersion == currentVersion &&
      other.currentBuild == currentBuild &&
      other.version == version &&
      other.build == build &&
      other.notes == notes &&
      other.mandatory == mandatory &&
      other.serverRequires == serverRequires &&
      other.downloaded == downloaded &&
      other.total == total &&
      other.detail == detail &&
      other.lastResult == lastResult &&
      other.lastResultDetail == lastResultDetail &&
      other.lastCheckedAt == lastCheckedAt &&
      other.beta == beta;

  @override
  int get hashCode => Object.hash(
    state,
    currentVersion,
    currentBuild,
    version,
    build,
    notes,
    mandatory,
    serverRequires,
    downloaded,
    total,
    detail,
    lastResult,
    lastResultDetail,
    lastCheckedAt,
    beta,
  );
}

/// The core's update surface, as each app's bridge offers it. Every method
/// is the core's: this package decides nothing.
abstract class UpdateEngine {
  /// The current status (local).
  UpdateStatus status();

  /// Ask the downloads host (the network rule's timed exception).
  Future<UpdateStatus> check();

  /// Download, check and stage the available release.
  Future<UpdateStatus> download();

  /// Start the staged build's helper: `null` once started (the app must
  /// exit now), else why not (a core code).
  String? apply({required bool restart});

  /// The last attempt's result has been shown.
  void ackResult();

  /// This device's channel: beta (pre-release tags) or stable.
  UpdateStatus setBeta({required bool beta});

  /// A line in the update log (`%LOCALAPPDATA%\Madar\<app>\update.log`).
  void log(String line);

  /// A sale is being rung up (POS: a cart holds lines). Local.
  bool orderInProgress();

  /// Restart now may be offered (POS: no order and no till open). Local.
  bool safeToRestart();

  /// The core's word for an `update.*` key, in the active language.
  String t(String key);
}
