// Shared set-up for the report tests: the real app shell with the reports
// area, on the seeded mock server.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/dashboard_reports.dart';
import 'package:dashboard_reports/src/frame/report_page.dart';
import 'package:dashboard_reports/src/mock/order_flow_speed_mock.dart'
    show flowSpeedTable;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// Every module the reports read.
const allModules = ['pos', 'dawam', 'payables'];

/// A seeded server with the core's and the area's handlers, the team's staff
/// reports standing in, and [modules] on.
({MockServer server, MockDb db}) reportsServer({
  Persona persona = Persona.owner,
  List<String> modules = allModules,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerReportsMocks(server, db);
  db['orgs'].find(SeedIds.sabahOrg)!['modules'] = modules;
  server
    ..on('GET', '/orgs/{org_id}/modules', (req) {
      return MockResponse.ok({'modules': modules});
    })
    ..on('GET', '/staff/attendance/settings', (_) {
      return MockResponse.json(404, {'error': 'none'});
    })
    ..on('GET', '/staff/attendance/summary', (_) {
      return MockResponse.ok(attendanceTotals);
    })
    ..on('GET', '/staff/reports/labour-vs-sales', (_) {
      return MockResponse.ok(labourDays);
    })
    ..on('GET', '/staff/reports/payroll-history', (_) {
      return MockResponse.ok(payrollMonths);
    })
    ..on('GET', '/staff/reports/advances', (_) {
      return MockResponse.ok(advances);
    });
  db[flowSpeedTable].rows.add({'id': 'only', 'report': speedReport});
  return (server: server, db: db);
}

Map<String, Object?> _speed({int handed = 3, int avg = 360}) => {
  'handed_over': handed,
  'avg_seconds': avg,
  'median_seconds': 240,
  'p90_seconds': 720,
  'avg_ready_seconds': null,
  'late': 1,
  'closed_at_till_close': 1,
  'open': 0,
};

final speedReport = {
  'total': _speed(),
  'by_branch': [
    {'key': 'b1', 'name': 'Zamalek', 'figures': _speed()},
  ],
  'by_hour': [
    {'hour': 9, 'figures': _speed()},
  ],
  'by_person': [
    {'key': 'u1', 'name': 'Badr', 'figures': _speed(handed: 2, avg: 180)},
  ],
  'by_kind': [
    {'kind': 'counter', 'figures': _speed()},
  ],
};

const attendanceTotals = [
  {
    'employee_id': 'emp-1',
    'employee_name': 'Sara Helmy',
    'present_days': 22,
    'late_days': 2,
    'absent_days': 1,
    'half_days': 0,
    'leave_days': 1,
    'total_worked_minutes': 10570,
    'total_late_minutes': 35,
    'total_overtime_minutes': 125,
  },
];
final labourDays = [
  {
    'date': '2026-09-18',
    'branch_id': SeedIds.zamalek,
    'labour_piastres': 120000,
    'sales_piastres': 480000,
    'labour_share_bp': 2500,
  },
  {
    'date': '2026-09-18',
    'branch_id': SeedIds.maadi,
    'labour_piastres': 40000,
    'sales_piastres': 0,
    'labour_share_bp': null,
  },
];
const payrollMonths = [
  {
    'period_id': 'per-9',
    'name': 'September',
    'start_date': '2026-08-26',
    'end_date': '2026-09-25',
    'people': 14,
    'base_piastres': 9800000,
    'overtime_minutes': 540,
    'overtime_piastres': 210000,
    'bonuses_piastres': 50000,
    'deductions_piastres': 80000,
    'advances_piastres': 120000,
    'net_piastres': 9860000,
    'status': 'generated',
  },
];
const advances = {
  'salary': [
    {
      'id': 'adv-1',
      'employee_id': 'emp-1',
      'employee_name': 'Sara Helmy',
      'amount_piastres': 200000,
      'remaining_piastres': 100000,
      'installments': 2,
      'status': 'approved',
      'given_on': '2026-09-04',
    },
  ],
  'expense': [
    {
      'id': 'exp-1',
      'employee_id': 'emp-1',
      'employee_name': 'Sara Helmy',
      'amount_piastres': 45000,
      'purpose': 'Ice',
      'via': 'till',
      'given_on': '2026-09-06',
    },
  ],
  'salary_given_piastres': 200000,
  'salary_outstanding_piastres': 100000,
  'expense_given_piastres': 45000,
};

/// Opens [path] on the whole reports area.
Future<DashHarness> pumpReport(
  WidgetTester tester,
  String path, {
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  ({MockServer server, MockDb db})? on,
  String? branchId,
  bool reducedMotion = true,
  Map<String, String>? prefs,
  List<Override> overrides = const [],
}) {
  final s = on ?? reportsServer(persona: persona ?? Persona.owner);
  return DashHarness.pump(
    tester,
    areas: const [reportsArea],
    path: path,
    persona: persona,
    size: size,
    locale: locale,
    dark: dark,
    server: s.server,
    db: s.db,
    reducedMotion: reducedMotion,
    overrides: overrides,
    prefs: {
      if (branchId != null)
        ScopePrefKeys.branch:
            '{"org":"${SeedIds.sabahOrg}","branch":"$branchId"}',
      ...?prefs,
    },
  );
}

/// The report on screen.
Finder get reportPage => find.byType(ReportPage);

Finder inReport(Finder f) => find.descendant(of: reportPage, matching: f);

/// The tab strip's labels, in reading order.
List<String> tabLabels() => [
  for (final e
      in inReport(
        find.descendant(
          of: find.byType(DashPageTabs<Object?>),
          matching: find.byType(Text),
        ),
      ).evaluate())
    (e.widget as Text).data ?? '',
];

/// Opens the tab labelled [label].
Future<void> openTab(DashHarness h, String label) => h.tap(
  find
      .descendant(
        of: find.byType(DashPageTabs<Object?>),
        matching: find.text(label),
      )
      .first,
);
