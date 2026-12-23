// The rebuilt dashboard is whole when no address is a placeholder and no old
// page is left.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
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
    expect(pending, isEmpty, reason: 'nobody answers these');
    expect(kept, isEmpty, reason: 'their pages moved: take the old routes out');
  });
}
