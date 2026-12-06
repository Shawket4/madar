import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Whether this build updates itself: a Windows release build.
bool get otaEnabled => !kIsWeb && Platform.isWindows && kReleaseMode;

/// This build's version and build number, as the exe's version resource
/// says (`flutter build --build-number`, the CI run number). The core
/// compares a release against both.
Future<(String, int)> buildIdentity() async {
  try {
    final info = await PackageInfo.fromPlatform();
    var version = info.version;
    var build = int.tryParse(info.buildNumber);
    // Some platform readers hand the whole `0.22.0+40` back as the version.
    final plus = version.indexOf('+');
    if (plus >= 0) {
      build ??= int.tryParse(version.substring(plus + 1));
      version = version.substring(0, plus);
    }
    return (version, build ?? 0);
  } on Object {
    return ('0.0.0', 0);
  }
}
