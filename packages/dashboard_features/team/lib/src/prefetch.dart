/// The team pages' route prefetches ([DashRoute.prefetch]): each warms the
/// reads its page watches on mount, with the page's own keys (the scope's
/// branch, the page's default window on the active zone's calendar, the
/// person's rights), so opening the page answers from the cache.
///
/// A page's tab and filters live in the address; the warm is the page's
/// default view, the one a first visit shows.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show dashParseYmd, dashYmd;
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashQuickRange, dashQuickRange;

import 'requests/waiting_data.dart' show WaitingCanAny;
import 'employees/employees_providers.dart';
import 'payroll/payroll_data.dart';
import 'requests/requests_providers.dart';
import 'rules/rules_data.dart';
import 'schedule/schedule_data.dart' show monthOf;
import 'schedule/schedule_providers.dart';
import 'shared/setup_data.dart';
import 'shared/team_format.dart' show isoDaysFromToday;
import 'shared/week.dart';
import 'attendance/now_providers.dart';
import 'team_reports/team_reports_page.dart' show reportReadOf, reportTabs;
import 'team_reports/team_reports_providers.dart' show ReportQuery;

/// Today (plus [days]) on the active zone's calendar: `teamTodayIsoOf`.
String _today(DashPrefetcher warm, [int days = 0]) => isoDaysFromToday(
  days,
  timezone: warm.read(activeTimezoneProvider),
  now: warm.read(clockProvider)(),
);

const _everyone = (status: null, departmentId: null);

/// `/staff/setup`: the checklist's three reads.
void prefetchTeamSetup(DashPrefetcher warm, Scope s) {
  warm(setupActiveEmployeesProvider);
  warm(setupWorkShiftsProvider);
  warm(setupAttendanceSettingsProvider);
}

/// `/staff/employees`: the departments and the unfiltered list.
void prefetchEmployees(DashPrefetcher warm, Scope s) {
  warm(staffDepartmentsProvider);
  warm(employeesReadFor(_everyone));
}

/// `/staff/attendance`: Now (presence and flags at the scope's branch), then
/// today's records once presence names the business day (with the right to
/// punch for others).
void prefetchAttendance(DashPrefetcher warm, Scope s) {
  final authz = warm.read(authzProvider);
  if (!authz.can(Cap.hrAttendanceRead)) return;
  final b = s.branchId;
  final presence = teamPresenceProvider(b);
  warm(presence);
  warm(teamFlagsProvider(b));
  if (!authz.can(Cap.hrAttendancePunchOthers)) return;
  warm.read(presence.future).then((p) {
    final day = p.businessDate;
    warm(teamTodayRecordsProvider((day: day, branchId: b)));
  }, onError: (Object _) {});
}

/// `/staff/requests`: the first tab this person may open. Waiting warms every
/// pending list they may decide, History the period's list.
void prefetchRequests(DashPrefetcher warm, Scope s) {
  final authz = warm.read(authzProvider);
  final b = s.branchId;
  final can = waitingCan(authz);
  if (!can.any) {
    if (!authz.can(Cap.hrLeaveRead)) return;
    warm(
      requestsListProvider(
        historyQueryOf(s, warm.read(formatProvider), status: null, kind: null),
      ),
    );
    warm(employeesListProvider(_everyone));
    return;
  }
  if (can.requests) {
    warm(waitingRequestsProvider(b));
    if (warm.read(currentSessionProvider) != null) {
      warm(employeesListProvider(_everyone));
    }
  }
  if (can.advances) warm(waitingAdvancesProvider(b));
  if (can.roster) {
    warm(waitingSwapsProvider(b));
    warm(
      waitingClaimsProvider((
        from: _today(warm, -366),
        to: _today(warm, 366),
        branchId: b,
      )),
    );
  }
  if (can.covers) warm(waitingPunchesProvider(pendingCovers(b)));
  if (can.overtime) warm(waitingPunchesProvider(pendingOvertime(b)));
  if (can.payLines) warm(waitingPayLinesProvider(b));
}

/// `/staff/schedule`: this week's roster, the 45-day look-ahead, the
/// suggestions (with the right to edit) and the fairness cards (with the
/// roster settings right), at the scope's branch or the only one.
void prefetchSchedule(DashPrefetcher warm, Scope s) {
  final authz = warm.read(authzProvider);
  if (!authz.can(Cap.hrScheduleRead)) return;
  final branches = warm.read(branchesProvider).value;
  final branch =
      s.branchId ?? (branches?.length == 1 ? branches!.first.id : null);
  if (branch == null) return;
  final week = weekStartOf(_today(warm));
  warm(
    scheduleRosterProvider((
      branchId: branch,
      from: week,
      to: addDays(week, 6),
    )),
  );
  warm(
    scheduleRosterProvider((
      branchId: branch,
      from: _today(warm),
      to: _today(warm, 45),
    )),
  );
  if (authz.can(Cap.hrScheduleEdit)) {
    warm(scheduleSuggestionsProvider((branchId: branch, weekStart: week)));
  }
  if (authz.can(Cap.hrRosterSettings)) {
    warm(scheduleFairnessProvider(monthOf(week)));
    warm(scheduleFairnessAuditsProvider);
  }
}

/// `/staff/payroll`: the first tab this person may open.
void prefetchPayroll(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  switch (payrollTabsOf(warm.read(authzProvider)).firstOrNull) {
    case PayrollTab.payslips:
      warm(payrollCurrentProvider);
      warm(payrollPeopleProvider);
    case PayrollTab.lines:
      warm(payrollAdjustmentsProvider(b));
    case PayrollTab.advances:
      warm(payrollAdvancesProvider(b));
    case PayrollTab.expenses:
      warm(payrollExpensesProvider(b));
    case PayrollTab.history || null:
      break;
  }
}

/// `/staff/reports`: the first tab this person sees, over this pay period
/// (from the rules' period start day, read first).
void prefetchStaffReports(DashPrefetcher warm, Scope s) {
  final authz = warm.read(authzProvider);
  final tabs = reportTabs(
    attendance: authz.can(Cap.hrAttendanceRead),
    payroll: authz.can(Cap.hrPayrollRead),
    pos: warm.read(orgModulesProvider).has('pos'),
  );
  if (tabs.isEmpty) return;
  final today = dashParseYmd(_today(warm))!;
  void warmTab(int periodStartDay) {
    final r = dashQuickRange(
      DashQuickRange.thisPeriod,
      today: today,
      periodStartDay: periodStartDay,
    );
    final ReportQuery k = (
      from: dashYmd(r.from),
      to: dashYmd(r.to),
      branchId: s.branchId,
    );
    warm(reportReadOf(tabs.first, k));
  }

  warm(staffAttendanceSettingsProvider);
  warm
      .read(staffAttendanceSettingsProvider.future)
      .then(
        (a) => warmTab(a.periodStartDay),
        onError: (Object _) => warmTab(1),
      );
}

/// `/settings/attendance`: the business's rules and every branch's own (with the
/// right to view them).
void prefetchRules(DashPrefetcher warm, Scope s) {
  final authz = warm.read(authzProvider);
  if (!authz.ready) return;
  if (!authz.can(Cap.hrRulesEdit) && !authz.can(Cap.hrRulesView)) return;
  warm(rulesBranchesProvider);
  warm(rulesSettingsFor(null));
}
