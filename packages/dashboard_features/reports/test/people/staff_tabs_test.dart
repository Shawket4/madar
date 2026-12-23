// People's Dawam tabs (the web's `people-report-page.test.tsx`).
import 'package:dashboard_api/dashboard_api.dart'
    show AttendanceSummary, DisciplineRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/people/people_reads.dart';
import 'package:dashboard_reports/src/people/staff_tabs.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reports.dart';

AttendanceSummary _total(String id) => AttendanceSummary.fromJson({
  ...attendanceTotals.single,
  'employee_id': id,
  'employee_name': id,
});

DisciplineRow _rank(String id, int rank) => DisciplineRow.fromJson({
  'employee_id': id,
  'employee_name': id,
  'department_id': null,
  'department_name': 'Bar',
  'present_days': 1,
  'late_days': 0,
  'absent_days': 0,
  'total_late_minutes': 0,
  'rank_in_department': rank,
  'covers_given': 0,
  'covered_by_others': 0,
  'covers_pending': 0,
});

void main() {
  test('people stand in the ranking\'s own order; whoever has left comes '
      'last', () {
    final rows = personRows(
      [_total('gone'), _total('b'), _total('a')],
      [_rank('a', 1), _rank('b', 2)],
    );
    expect([for (final r in rows) r.total.employeeId], ['a', 'b', 'gone']);
    expect(rows.last.rank, isNull);
  });

  test('minutes in words, in both languages', () {
    expect(fmtHours('en', 125), '2h 5m');
    expect(fmtHours('en', 60), '1h');
    expect(fmtHours('en', -45), '−45m');
    expect(fmtHours('ar', 125), contains('2 س 5 د'));
  });

  testWidgets('time in the file is hours a sheet can add up', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=attendance');
    expect(find.text('2h 5m'), findsWidgets);
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    final sheet = h.exports.built.single.sheets.single;
    expect(sheet.rows.single, contains(2.08));
    await h.flushTimers();
  });

  testWidgets('labour: a day with no sales has no share', (tester) async {
    await pumpReport(tester, '/reports/people?tab=labour');
    expect(inReport(find.textContaining('33.3%')), findsOneWidget);
    expect(inReport(find.textContaining('25%')), findsOneWidget);
  });

  testWidgets('"This pay period" sets the top bar\'s dates, and says which is '
      'on', (tester) async {
    final h = await pumpReport(
      tester,
      '/reports/people?tab=payroll',
      overrides: [
        payPeriodsProvider.overrideWithValue([
          PayPeriodPreset(
            'this_period',
            'scope.thisPayPeriod',
            DateTime(2026, 9, 26),
            DateTime(2026, 10, 25),
          ),
        ]),
      ],
    );
    const key = ValueKey('pay-this_period');
    expect(tester.widget<DashChoiceChip>(find.byKey(key)).selected, isFalse);
    await h.tap(find.byKey(key));
    expect(tester.widget<DashChoiceChip>(find.byKey(key)).selected, isTrue);
    expect(h.container.read(scopeProvider).preset, ScopePreset.custom);
  });

  testWidgets('a pay month opens in Payroll', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=payroll');
    h.allowUnmatched = true;
    final table = tester.widget<DashDataTable<dynamic>>(
      inReport(find.byWidgetPredicate((w) => w is DashDataTable)),
    );
    expect(table.rows, hasLength(1));
    expect(find.text(h.t('dawam.phase_approved')), findsOneWidget);
  });

  testWidgets('advances: two sheets, one file', (tester) async {
    final h = await pumpReport(tester, '/reports/people?tab=advances');
    await h.exportVia('Excel', find.byKey(const ValueKey('report-export')));
    expect(
      [for (final s in h.exports.built.single.sheets) s.name],
      [h.t('dawam.salaryAdvances'), h.t('dawam.expenseAdvances')],
    );
    await h.flushTimers();
  });

  testWidgets('a branch manager with attendance alone sees that tab', (
    tester,
  ) async {
    await pumpReport(
      tester,
      '/reports/people',
      on: reportsServer(modules: const ['dawam']),
    );
    expect(tabLabels(), isNot(contains('Tellers')));
    expect(tabLabels(), containsAll(['Attendance', 'Payroll', 'Advances']));
  });
}
