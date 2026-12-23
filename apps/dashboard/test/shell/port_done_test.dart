// The rebuilt dashboard is whole when no address is a placeholder and no old
// page is left. Until every area has landed this only reports (set
// MADAR_PORT_DONE=1 to make it fail); then the condition goes and it stays.
import 'dart:io';

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:madar_dashboard/areas.dart';

void main() {
  test('every address has its page and no old one still has', () {
    final pending = [for (final r in pendingRoutes(dashboardAreas)) r.path];
    final old = {for (final r in legacyRedirects) r.from};
    final kept = [
      for (final (path, r) in flattenRoutes(dashboardAreas))
        if (old.contains(path) && r.builder != null) path,
    ];
    if (Platform.environment['MADAR_PORT_DONE'] != '1') {
      debugPrint('placeholders: $pending\nold pages left: $kept');
      return;
    }
    expect(pending, isEmpty, reason: 'nobody answers these');
    expect(kept, isEmpty, reason: 'their pages moved: take the old routes out');
  });
}
