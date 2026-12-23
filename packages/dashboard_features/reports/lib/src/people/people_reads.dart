/// People's Dawam reads (attendance, labour, payroll, advances), over the top
/// bar's branch and dates as branch-local days.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

import '../shared/report_dates.dart';

/// Every staff report's params.
typedef StaffKey = ({String from, String to, String? branchId});

StaffKey staffKeyOf(DashFormat f, Scope s) => (
  from: localDateParam(f, s.from),
  to: localDateParam(f, s.to),
  branchId: s.branchId,
);

FutureProviderFamily<T, StaffKey> _staff<T>(
  String path,
  Future<T> Function(StaffApi api, StaffKey k) read,
) => FutureProvider.autoDispose.family<T, StaffKey>((ref, k) {
  ref.webCache();
  ref.watch(realtimeEpochProvider(path));
  return read(ref.watch(apiProvider).staff, k);
});

/// One row a person: their days and minutes.
final attendanceTotalsProvider = _staff<List<AttendanceSummary>>(
  '/staff/attendance/summary',
  (api, k) =>
      api.attendanceSummary(from: k.from, to: k.to, branchId: k.branchId),
);

/// The ranking by department, and who covered whom.
final disciplineProvider = _staff<DisciplineReport>(
  '/staff/discipline-report',
  (api, k) =>
      api.disciplineReport(from: k.from, to: k.to, branchId: k.branchId),
);

/// Per branch and day.
final labourProvider = _staff<List<LabourDay>>(
  '/staff/reports/labour-vs-sales',
  (api, k) => api.labourVsSales(from: k.from, to: k.to, branchId: k.branchId),
);

/// One row a pay period.
final payrollProvider = _staff<List<PayrollHistoryRow>>(
  '/staff/reports/payroll-history',
  (api, k) => api.payrollHistory(from: k.from, to: k.to, branchId: k.branchId),
);

/// Salary and expense advances given.
final advancesProvider = _staff<AdvancesReport>(
  '/staff/reports/advances',
  (api, k) => api.advances(from: k.from, to: k.to, branchId: k.branchId),
);

/// The day a pay period starts on (1 until it is known).
final periodStartDayProvider = FutureProvider.autoDispose<int>((ref) async {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/staff/attendance/settings'));
  final s = await ref.watch(apiProvider).staff.getAttendanceSettings();
  return s.periodStartDay;
});

/// Asks every staff read on screen again.
void refreshStaffReads(WidgetRef ref) =>
    ref.read(realtimeBusProvider).invalidate(['/staff']);

/// One person's days: the totals, with their department, rank and covers.
typedef PersonRow = ({AttendanceSummary total, DisciplineRow? rank});

/// In the ranking's own order (by department, best first); whoever it leaves
/// out (they have left) comes last.
List<PersonRow> personRows(
  List<AttendanceSummary> totals,
  List<DisciplineRow> ranked,
) {
  final place = {for (final (i, r) in ranked.indexed) r.employeeId: i};
  final rows = <(int, int, PersonRow)>[
    for (final (i, r) in totals.indexed)
      (
        place[r.employeeId] ?? ranked.length,
        i,
        (
          total: r,
          rank: switch (place[r.employeeId]) {
            null => null,
            final at => ranked[at],
          },
        ),
      ),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final (_, _, r) in rows) r];
}
