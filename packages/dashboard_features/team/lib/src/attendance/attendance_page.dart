/// `/staff/attendance`: Now (who is in right now, and what the location
/// pings noticed) and Records (every day in the top bar's period); the port
/// of the web's `staff/attendance-page.tsx`. Where `/` sends a Dawam-only
/// org.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/page_gate.dart';
import '../shared/page_query.dart';
import 'attendance_providers.dart';
import 'now_providers.dart';
import 'now_tab.dart';
import 'records_tab.dart';

/// The filters Records keeps in the address.
const attendanceQuery = ['tab', 'status', 'person', 'q'];

class AttendancePage extends ConsumerWidget {
  const AttendancePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final records = context.pageQuery['tab'] == 'records';
    // `now` is written out, so a link to it is never read as "the tab last
    // open".
    final tabs = DashTabs(
      value: records ? 'records' : 'now',
      onChange: (tab) => context.setPageQuery({'tab': tab}),
      onIntent: (tab) {
        final scope = ref.read(currentScopeProvider);
        if (tab == 'now') {
          ref
            ..warm(teamPresenceProvider(scope.branchId))
            ..warm(teamFlagsProvider(scope.branchId));
          return;
        }
        final k = attendanceQueryOf(
          scope,
          ref.read(formatProvider),
          context.pageQuery,
        );
        ref
          ..warm(attendanceListProvider(k))
          ..warm(attendanceSummaryProvider(k));
      },
      items: [
        DashTab(value: 'now', label: t('staff.tabNow')),
        DashTab(value: 'records', label: t('staff.tabRecords')),
      ],
    );
    return TeamPageGate(
      allowed: (a) => a.can(Cap.hrAttendanceRead),
      titleKey: 'staff.attendance',
      whoKey: 'staff.attendanceNoAccess',
      // Now is today; the records are the top bar's period.
      child: DashPageScope(
        branch: true,
        dates: records,
        child: records ? RecordsTab(tabs: tabs) : NowTab(tabs: tabs),
      ),
    );
  }
}
