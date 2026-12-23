/// The Requests page's reads, keyed by exactly the params each request sends
/// (the web's Orval key). Waiting's lists are read only for whoever may decide
/// them; all are the top bar's branch's (`branch_id`, null = every branch).
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../payroll/payroll_data.dart' show payrollAdvancesProvider;
import '../shared/staff_query.dart';
import 'waiting_data.dart' show WaitingCan;

/// `listRequests(…)`: a branch, a status, a kind and the days (null = all).
typedef RequestsQuery = ({
  String? branchId,
  String? status,
  String? kind,
  String? from,
  String? to,
});

/// `GET /staff/requests`.
final requestsListProvider = FutureProvider.autoDispose
    .family<List<StaffRequest>, RequestsQuery>((ref, k) {
      ref.webCache();
      watchStaffPath(ref, '/staff/requests');
      return ref
          .watch(apiProvider)
          .staff
          .listRequests(
            branchId: k.branchId,
            status: k.status,
            kind: k.kind,
            from: k.from,
            to: k.to,
          );
    });

/// Waiting's requests: every pending one, whatever its date.
FutureProvider<List<StaffRequest>> waitingRequestsProvider(String? branchId) =>
    requestsListProvider((
      branchId: branchId,
      status: 'pending',
      kind: null,
      from: null,
      to: null,
    ));

/// `listAdvances({branch_id})`: every advance (Waiting keeps the pending
/// ones); one read with Payroll's list.
final waitingAdvancesProvider = payrollAdvancesProvider;

/// `listSwaps({status: "pending", branch_id})`.
final waitingSwapsProvider = FutureProvider.autoDispose
    .family<List<Swap>, String?>((ref, branchId) {
      ref.webCache();
      watchStaffPath(ref, '/staff/swaps');
      return ref
          .watch(apiProvider)
          .staff
          .listSwaps(status: 'pending', branchId: branchId);
    });

/// `listOpenShifts({from: today−366, to: today+366, branch_id})`: a claim can
/// sit on any published week, however far ahead or long undecided.
typedef ClaimsQuery = ({String from, String to, String? branchId});

final waitingClaimsProvider = FutureProvider.autoDispose
    .family<List<OpenShift>, ClaimsQuery>((ref, k) {
      ref.webCache();
      watchStaffPath(ref, '/staff/open-shifts');
      return ref
          .watch(apiProvider)
          .staff
          .listOpenShifts(from: k.from, to: k.to, branchId: k.branchId);
    });

/// `listAttendance({cover_status})` / `({overtime_status})`: every pending
/// cover and overtime, however old (no window).
typedef WaitingPunchesQuery = ({
  String? cover,
  String? overtime,
  String? branchId,
});

final waitingPunchesProvider = FutureProvider.autoDispose
    .family<List<AttendanceRecord>, WaitingPunchesQuery>((ref, k) {
      ref.webCache();
      watchStaffPath(ref, '/staff/attendance');
      return ref
          .watch(apiProvider)
          .staff
          .listAttendance(
            coverStatus: k.cover,
            overtimeStatus: k.overtime,
            branchId: k.branchId,
          );
    });

WaitingPunchesQuery pendingCovers(String? branchId) =>
    (cover: 'pending', overtime: null, branchId: branchId);
WaitingPunchesQuery pendingOvertime(String? branchId) =>
    (cover: null, overtime: 'pending', branchId: branchId);

/// `listAdjustments({status: "pending", branch_id})`: pay lines over a
/// manager's limit.
final waitingPayLinesProvider = FutureProvider.autoDispose
    .family<List<Adjustment>, String?>((ref, branchId) {
      ref.webCache();
      watchStaffPath(ref, '/staff/adjustments');
      return ref
          .watch(apiProvider)
          .staff
          .listAdjustments(status: 'pending', branchId: branchId);
    });

/// Which of Waiting's lists this person decides (`approvalsCan`); each is
/// read only for those.
WaitingCan waitingCan(Authz a) => (
  requests: a.canAny(const [Cap.hrLeaveEdit, Cap.hrAttendanceEdit]),
  advances: a.can(Cap.hrAdvancesDecide),
  roster: a.can(Cap.hrScheduleEdit),
  covers: a.can(Cap.hrShiftCoverConfirm),
  overtime: a.can(Cap.hrOvertimeApprove),
  payLines: a.can(Cap.hrPayrollRun),
);

/// The days History asks for: the top bar's period, left open at its end
/// when it runs up to today (`requestsRunOn`). Requests are filed for days to
/// come as often as for days gone, and History is where one is cancelled:
/// next week's leave is never missing. Yesterday and picked dates mean
/// exactly those days.
bool requestsRunOn(ScopePreset preset) =>
    preset != ScopePreset.yesterday && preset != ScopePreset.custom;

RequestsQuery historyQueryOf(
  Scope scope,
  DashFormat f, {
  required String? status,
  required String? kind,
}) => (
  branchId: scope.branchId,
  status: status,
  kind: kind,
  from: f.businessDate(DateTime.parse(scope.from)),
  to: requestsRunOn(scope.preset)
      ? null
      : f.businessDate(DateTime.parse(scope.to)),
);
