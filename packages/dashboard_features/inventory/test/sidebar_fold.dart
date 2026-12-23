// The sidebar folds a group's less used pages behind "N more".
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens every fold until [row] is in the sidebar.
Future<void> unfoldSidebar(DashHarness h, Finder row) async {
  while (row.evaluate().isEmpty) {
    final more = find.descendant(
      of: find.byType(DashSidebar),
      matching: find.textContaining(RegExp(r'^\d+ more$')),
    );
    expect(more, findsWidgets, reason: 'no fold left to open');
    await h.tap(more.first);
  }
}
