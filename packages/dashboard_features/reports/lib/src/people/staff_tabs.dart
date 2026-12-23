/// People's Dawam tabs (DSH-3), over the top bar's branch and dates:
/// attendance and discipline, labour cost against sales, payroll by month with
/// overtime, and advances: salary advances with what's left, and the expense
/// log (`via` = `till` when handed out of a till's drawer). Every figure is
/// the server's.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show ExpenseAdvanceRow, LabourDay, PayrollHistoryRow, SalaryAdvanceRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/frame.dart';
import '../shared/report_rules.dart';
import 'people_reads.dart';

/// Minutes in words: "2h 05m" (Arabic "2 س 5 د"), as on the staff pages.
String fmtHours(String lang, num minutes) {
  final ar = lang == 'ar';
  final (h, m, sep) = ar ? ('س', 'د', ' ') : ('h', 'm', '');
  final total = minutes.abs().round();
  final (hours, rest) = (total ~/ 60, total % 60);
  final out = hours == 0
      ? '$rest$sep$m'
      : rest == 0
      ? '$hours$sep$h'
      : '$hours$sep$h $rest$sep$m';
  final signed = minutes < 0 ? '$minusSign$out' : out;
  // An LTR isolate would show "9 س 4 د" as "9 د 4 س" to an Arabic reader.
  return ar ? rtl(signed) : signed;
}

/// Minutes on screen as hours and minutes, in the file as hours a sheet can
/// add up.
ReportColumn<R> _hours<R>(
  Translator t,
  String id,
  String header,
  String inFile,
  int Function(R r) of,
) => ReportColumn(
  id,
  header,
  of,
  type: ExcelColumnType.number,
  total: true,
  text: (r) => fmtHours(t.lang, of(r)),
  file: ReportFileCell(
    header: inFile,
    value: (r) => (of(r) / 60 * 100).round() / 100,
    type: ExcelColumnType.quantity,
  ),
);

ReportColumn<R> _count<R>(
  String id,
  String header,
  int? Function(R r) of, {
  bool total = true,
}) => ReportColumn(id, header, of, type: ExcelColumnType.integer, total: total);

ReportColumn<R> _money<R>(
  String id,
  String header,
  int Function(R r) of, {
  bool strong = false,
}) => ReportColumn(
  id,
  header,
  of,
  type: ExcelColumnType.money,
  total: true,
  strong: strong,
);

int _sum<R>(List<R> rows, int Function(R r) of) =>
    rows.fold(0, (s, r) => s + of(r));

/// Who was in, late or away, and how reliable they are in their department.
class AttendanceTab extends ConsumerWidget {
  const AttendanceTab({required this.at, super.key});

  final StaffKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final totals = ref.watch(attendanceTotalsProvider(at));
    final ranked = ref.watch(disciplineProvider(at));
    final read = ReportRows<PersonRow>(
      rows: personRows(
        totals.value ?? const [],
        ranked.value?.rows ?? const [],
      ),
      loading: totals.awaitingFirst || ranked.awaitingFirst,
      error: totals.failed
          ? totals.error
          : ranked.failed
          ? ranked.error
          : null,
      retrying: totals.isLoading || ranked.isLoading,
      onRetry: () {
        if (totals.failed) ref.invalidate(attendanceTotalsProvider(at));
        if (ranked.failed) ref.invalidate(disciplineProvider(at));
      },
    );
    String inHours(String name) =>
        t('reports.people.inHours', args: {'name': name});
    final worked = t('dawam.rWorked');
    final lateTime = t('dawam.rLateTime');
    final overtime = t('dawam.overtime');
    final late = t('dawam.stateLate');
    final absent = t('dawam.stateAbsent');
    return ReportTableTab<PersonRow>(
      title: t.reportTab('attendance'),
      read: read,
      figures: (rows) => [
        countFigure('people', t('dawam.people'), rows.length),
        countFigure('late', late, _sum(rows, (r) => r.total.lateDays)),
        countFigure('absent', absent, _sum(rows, (r) => r.total.absentDays)),
        DashLedgerItem(
          key: 'ot',
          label: overtime,
          valueText: fmtHours(
            t.lang,
            _sum(rows, (r) => r.total.totalOvertimeMinutes),
          ),
        ),
      ],
      note: t('reports.people.rankNote'),
      cols: [
        ReportColumn(
          'name',
          t('staff.name'),
          (r) => r.total.employeeName,
          title: true,
        ),
        ReportColumn(
          'department',
          t('staff.department'),
          (r) => r.rank?.departmentName,
        ),
        ReportColumn(
          'rank',
          t('reports.people.rank'),
          (r) => r.rank?.rankInDepartment,
          type: ExcelColumnType.integer,
          cell: (_, r) => r.rank == null
              ? const Text('—')
              : DashBadge(
                  dashFigure('#${f.fmtNumber(r.rank!.rankInDepartment)}'),
                  outline: true,
                ),
        ),
        _count('present', t('dawam.rPresent'), (r) => r.total.presentDays),
        _count('late', late, (r) => r.total.lateDays),
        _count('absent', absent, (r) => r.total.absentDays),
        _count('leave', t('dawam.state_on_leave'), (r) => r.total.leaveDays),
        _hours(
          t,
          'worked',
          worked,
          inHours(worked),
          (r) => r.total.totalWorkedMinutes,
        ),
        _hours(
          t,
          'lateMin',
          lateTime,
          inHours(lateTime),
          (r) => r.total.totalLateMinutes,
        ),
        _hours(
          t,
          'ot',
          overtime,
          inHours(overtime),
          (r) => r.total.totalOvertimeMinutes,
        ),
        // A cover shows for both people (CV-7).
        _count(
          'covered',
          t('reports.people.covered'),
          (r) => r.rank?.coversGiven,
        ),
        _count(
          'coveredBy',
          t('reports.people.coveredBy'),
          (r) => r.rank?.coveredByOthers,
        ),
      ],
      rowKey: (r) => r.total.employeeId,
      emptyIcon: 'scale',
      emptyTitle: t('reports.staff.empty'),
    );
  }
}

/// What the staff cost against what was sold, a branch and a day at a time.
class LabourTab extends ConsumerWidget {
  const LabourTab({required this.at, super.key});

  final StaffKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final names = {
      for (final b in ref.watch(branchesProvider).value ?? const [])
        b.id: b.name,
    };
    final cost = t('dawam.rLabourCost');
    final share = t('dawam.rShare');
    return ReportTableTab<LabourDay>(
      title: t.reportTab('labour'),
      read: ReportRows.of(
        ref.watch(labourProvider(at)),
        (List<LabourDay> rows) => rows,
        onRetry: () => ref.invalidate(labourProvider(at)),
      ),
      figures: (rows) {
        final sales = _sum(rows, (r) => r.salesPiastres);
        final labour = _sum(rows, (r) => r.labourPiastres);
        return [
          moneyFigure('sales', t.nSales, sales),
          moneyFigure('labour', cost, labour),
          DashLedgerItem(
            key: 'share',
            label: share,
            valueText: sales > 0 ? f.fmtPercent(labour / sales) : '—',
          ),
        ];
      },
      cols: [
        ReportColumn(
          'date',
          t('dawam.rDate'),
          (r) => r.date,
          type: ExcelColumnType.date,
          title: true,
        ),
        ReportColumn('branch', t.nBranch, (r) => names[r.branchId]),
        _money('sales', t.nSales, (r) => r.salesPiastres),
        _money('labour', cost, (r) => r.labourPiastres),
        ReportColumn(
          'share',
          share,
          (r) => r.labourShareBp == null ? null : r.labourShareBp! / 10000,
          type: ExcelColumnType.percent,
        ),
      ],
      rowKey: (r) => '${r.date}|${r.branchId}',
      emptyIcon: 'scale',
      emptyTitle: t('dawam.rEmpty'),
    );
  }
}

/// open, approved or paid, from a period's server status (as on the Payroll
/// page).
String payrollPhase(String status) => switch (status) {
  'generated' => 'approved',
  'paid' || 'closed' => 'paid',
  _ => 'open',
};

/// One row a pay month; a row opens that month in Payroll, where it is acted
/// on.
class PayrollTab extends ConsumerWidget {
  const PayrollTab({required this.at, super.key});

  final StaffKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final overtime = t('dawam.overtime');
    final otHours = t('dawam.rOtTime');
    final deductions = t('dawam.deductions');
    return ReportTableTab<PayrollHistoryRow>(
      title: t.reportTab('payroll'),
      read: ReportRows.of(
        ref.watch(payrollProvider(at)),
        (List<PayrollHistoryRow> rows) => rows,
        onRetry: () => ref.invalidate(payrollProvider(at)),
      ),
      figures: (rows) => [
        moneyFigure(
          'net',
          t('dawam.totalNet'),
          _sum(rows, (r) => r.netPiastres),
        ),
        moneyFigure('ot', overtime, _sum(rows, (r) => r.overtimePiastres)),
        moneyFigure(
          'deductions',
          deductions,
          _sum(rows, (r) => r.deductionsPiastres),
        ),
      ],
      cols: [
        ReportColumn(
          'period',
          t('dawam.period'),
          (r) => r.startDate,
          title: true,
          minWidth: 216,
          text: (r) =>
              '${fmtBusinessDay(f, r.startDate)} – '
              '${fmtBusinessDay(f, r.endDate)}',
          file: ReportFileCell(value: (r) => '${r.startDate} – ${r.endDate}'),
        ),
        _count('people', t('dawam.people'), (r) => r.people, total: false),
        _money('base', t('dawam.salary'), (r) => r.basePiastres),
        _hours(t, 'otMin', otHours, otHours, (r) => r.overtimeMinutes),
        _money('ot', overtime, (r) => r.overtimePiastres),
        _money('bonuses', t('dawam.bonuses'), (r) => r.bonusesPiastres),
        _money('deductions', deductions, (r) => r.deductionsPiastres),
        _money(
          'advances',
          t('dawam.advancesCollected'),
          (r) => r.advancesPiastres,
        ),
        _money('net', t('dawam.net'), (r) => r.netPiastres, strong: true),
        // The reader's words for the phase, never the server's raw status.
        ReportColumn(
          'status',
          t('common.status'),
          (r) => t('dawam.phase_${payrollPhase(r.status)}'),
        ),
      ],
      rowKey: (r) => r.periodId,
      onRowTap: (r) => context.go(
        Uri(
          path: '/staff/payroll',
          queryParameters: {'month': r.periodId},
        ).toString(),
      ),
      emptyIcon: 'scale',
      emptyTitle: t('dawam.rEmpty'),
    );
  }
}

/// Money handed out before payday, and what is still owed.
class AdvancesTab extends ConsumerWidget {
  const AdvancesTab({required this.at, super.key});

  final StaffKey at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final q = ref.watch(advancesProvider(at));
    final d = q.value;
    void retry() => ref.invalidate(advancesProvider(at));
    String wordOf(String prefix, String code) {
      final key = '$prefix$code';
      return t.exists(key) ? t(key) : code;
    }

    final name = t('staff.name');
    final given = t('dawam.rGiven');
    final salary = ReportRows.of(
      q,
      (_) => d?.salary ?? const <SalaryAdvanceRow>[],
      onRetry: retry,
    );
    final expense = ReportRows.of(
      q,
      (_) => d?.expense ?? const <ExpenseAdvanceRow>[],
      onRetry: retry,
    );
    final salaryCols = <ReportColumn<SalaryAdvanceRow>>[
      ReportColumn('name', name, (r) => r.employeeName, title: true),
      ReportColumn(
        'given',
        given,
        (r) => r.givenOn,
        type: ExcelColumnType.date,
      ),
      _money('amount', t.nAmount, (r) => r.amountPiastres),
      _count(
        'inst',
        t('dawam.installments'),
        (r) => r.installments,
        total: false,
      ),
      _money(
        'left',
        t('dawam.rLeft'),
        (r) => r.remainingPiastres,
        strong: true,
      ),
      ReportColumn(
        'status',
        t('common.status'),
        (r) => wordOf('staff.req_', r.status),
      ),
    ];
    final expenseCols = <ReportColumn<ExpenseAdvanceRow>>[
      ReportColumn('name', name, (r) => r.employeeName, title: true),
      ReportColumn(
        'given',
        given,
        (r) => r.givenOn,
        type: ExcelColumnType.date,
      ),
      ReportColumn('purpose', t('dawam.purpose'), (r) => r.purpose),
      ReportColumn('via', t('dawam.rVia'), (r) => wordOf('dawam.via_', r.via)),
      _money('amount', t.nAmount, (r) => r.amountPiastres, strong: true),
    ];
    final names = [t('dawam.salaryAdvances'), t('dawam.expenseAdvances')];
    return ReportStack(
      children: [
        ReportExport(
          title: t.reportTab('advances'),
          sheets: (_) => [
            sheetOf(names[0], salaryCols, salary.rows),
            sheetOf(names[1], expenseCols, expense.rows),
          ],
          sheetNames: names,
          enabled: salary.rows.isNotEmpty || expense.rows.isNotEmpty,
        ),
        DashFigures(
          items: figuresOf(
            [
              moneyFigure(
                'given',
                t('dawam.rSalaryGiven'),
                d?.salaryGivenPiastres ?? 0,
              ),
              moneyFigure(
                'owed',
                t('dawam.rOutstanding'),
                d?.salaryOutstandingPiastres ?? 0,
              ),
              moneyFigure(
                'expense',
                t('dawam.rExpenseGiven'),
                d?.expenseGivenPiastres ?? 0,
              ),
            ],
            loading: salary.loading,
            failed: salary.failed,
          ),
        ),
        ReportTableCard<SalaryAdvanceRow>(
          title: names[0],
          read: salary,
          cols: salaryCols,
          rowKey: (r) => r.id,
          emptyTitle: t('dawam.noAdvances'),
        ),
        ReportTableCard<ExpenseAdvanceRow>(
          title: names[1],
          read: expense,
          cols: expenseCols,
          rowKey: (r) => r.id,
          emptyTitle: t('dawam.noExpenses'),
        ),
      ],
    );
  }
}
