/// The team area's pages: `/staff/attendance`, `/staff/requests`,
/// `/staff/schedule`, `/staff/payroll`, `/staff/setup` (until it is finished)
/// and the attendance and pay rules (`/settings/attendance`), every one in
/// module `dawam`; and the addresses that were pages of their own before.
///
/// No capability is set here: each page asks for its own rights and says who
/// may open it (`TeamPageGate`), and shows only the tabs the person may use.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'attendance/attendance_page.dart';
import 'employees/employees_page.dart';
import 'moved.dart';
import 'payroll/payroll_page.dart';
import 'prefetch.dart';
import 'requests/requests_page.dart';
import 'rules/rules_pane.dart';
import 'schedule/schedule_page.dart';
import 'team_reports/team_reports_page.dart';
import 'team_setup/team_setup_page.dart';

const List<DashRoute> teamRoutes = [
  DashRoute(
    path: '/staff/setup',
    titleKey: 'nav.staffSetup',
    titleFallback: 'Set-up',
    module: OrgModule.dawam,
    // The nav shows it only while the checklist is incomplete; the page
    // itself opens for whoever holds `hr.rules.edit`.
    setupOnly: true,
    builder: _teamSetupPage,
    prefetch: prefetchTeamSetup,
  ),
  DashRoute(
    path: '/staff/attendance',
    titleKey: 'staff.attendance',
    titleFallback: 'Attendance',
    module: OrgModule.dawam,
    builder: _attendancePage,
    prefetch: prefetchAttendance,
    rememberQuery: attendanceQuery,
    redirect: attendanceMoved,
  ),
  DashRoute(
    path: '/staff/requests',
    titleKey: 'staff.requests',
    titleFallback: 'Requests',
    module: OrgModule.dawam,
    builder: _requestsPage,
    prefetch: prefetchRequests,
    rememberQuery: requestsQuery,
    redirect: requestsMoved,
  ),
  DashRoute(
    path: '/staff/schedule',
    titleKey: 'dawam.schedule',
    titleFallback: 'Schedule',
    module: OrgModule.dawam,
    builder: _schedulePage,
    prefetch: prefetchSchedule,
    rememberQuery: scheduleQuery,
  ),
  DashRoute(
    path: '/staff/payroll',
    titleKey: 'dawam.payroll',
    titleFallback: 'Payroll',
    module: OrgModule.dawam,
    builder: _payrollPage,
    prefetch: prefetchPayroll,
    rememberQuery: payrollQuery,
  ),
  // Its own route until the settings frame mounts [StaffRulesPane].
  DashRoute(
    path: '/settings/attendance',
    titleKey: 'settings.attendance',
    titleFallback: 'Attendance and pay',
    module: OrgModule.dawam,
    builder: _staffRulesPane,
    prefetch: prefetchRules,
  ),
  // Pages of People and Reports until those areas serve them.
  DashRoute(
    path: '/staff/employees',
    titleKey: 'nav.employees',
    titleFallback: 'Employees',
    module: OrgModule.dawam,
    builder: _employeesPage,
    prefetch: prefetchEmployees,
  ),
  DashRoute(
    path: '/staff/reports',
    titleKey: 'nav.staffReports',
    titleFallback: 'Reports',
    module: OrgModule.dawam,
    builder: _staffReportsPage,
    prefetch: prefetchStaffReports,
  ),
  // Old addresses.
  DashRoute(path: '/staff/team', redirect: teamBoardMoved),
  DashRoute(path: '/staff/approvals', redirect: approvalsMoved),
  DashRoute(path: '/staff/shifts', redirect: shiftsMoved),
  DashRoute(path: '/staff/rules', redirect: rulesMoved),
];

// Top-level builders: a tear-off is a constant, so the routes (and the
// area) stay `const`.
Widget _teamSetupPage(BuildContext context, GoRouterState state) =>
    const TeamSetupPage();
Widget _attendancePage(BuildContext context, GoRouterState state) =>
    const AttendancePage();
Widget _requestsPage(BuildContext context, GoRouterState state) =>
    const RequestsPage();
Widget _schedulePage(BuildContext context, GoRouterState state) =>
    const SchedulePage();
Widget _payrollPage(BuildContext context, GoRouterState state) =>
    const PayrollPage();
Widget _staffRulesPane(BuildContext context, GoRouterState state) =>
    StaffRulesPane(branchId: state.uri.queryParameters['for']);
Widget _employeesPage(BuildContext context, GoRouterState state) =>
    const EmployeesPage();
Widget _staffReportsPage(BuildContext context, GoRouterState state) =>
    const StaffReportsPage();
