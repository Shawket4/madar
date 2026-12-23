/// Attendance > Records: every day in the top bar's period, corrected or
/// added by hand here (the web's `staff/attendance-records.tsx`): the
/// window's headline from the per-employee summary; what the words mean; the
/// records with each punch on its own branch's clock; the Excel export of
/// the window.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show AttendanceRecord, AttendanceSummary, Branch, Employee;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show publicBrandProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../employees/employees_providers.dart' show employeesListProvider;
import '../shared/attendance_errors.dart';
import '../shared/refresh_button.dart';
import '../shared/clear_filters.dart';
import '../shared/page_query.dart';
import '../shared/refresh_toast.dart';
import '../shared/team_format.dart';
import '../shared/team_util.dart';
import '../shared/week.dart' show addDays;
import 'records_data.dart';
import 'records_dialogs.dart';
import 'attendance_providers.dart';

/// `listEmployees()` with no filter: everyone, every status (the picker).
const _everyone = (status: null, departmentId: null);

/// The picker's "Everyone" (`ALL`).
const String _all = '__all__';

abstract final class AttendanceMetrics {
  /// The employee picker (`w-52`).
  static const double picker = 208;

  /// The status select (`w-40`).
  static const double status = 160;
}

/// The records and their figures read the same window: the top bar's branch
/// and period, as calendar days, and the page's own filters
/// (`attendanceParams`).
AttendanceQuery attendanceQueryOf(
  Scope scope,
  DashFormat f,
  Map<String, String> query,
) => (
  from: f.businessDate(DateTime.parse(scope.from)),
  to: f.businessDate(DateTime.parse(scope.to)),
  branchId: scope.branchId,
  status: attendanceStatuses.contains(query['status']) ? query['status'] : null,
  employeeId: query['person'],
);

class RecordsTab extends ConsumerStatefulWidget {
  const RecordsTab({required this.tabs, super.key});

  final DashTabs<String> tabs;

  @override
  ConsumerState<RecordsTab> createState() => _RecordsTabState();
}

class _RecordsTabState extends ConsumerState<RecordsTab>
    with StaffRefetchOnFocus {
  bool _exporting = false;

  /// Warms the rows and the figures a filter option would show.
  void _warm(AttendanceQuery k) => ref
    ..warm(attendanceListProvider(k))
    ..warm(attendanceSummaryProvider(k));

  AttendanceQuery get _key => attendanceQueryOf(
    ref.read(currentScopeProvider),
    ref.read(formatProvider),
    context.pageQuery,
  );

  @override
  void refetchStale() => ref
    ..invalidate(attendanceListProvider(_key))
    ..invalidate(attendanceSummaryProvider(_key))
    ..invalidate(employeesListProvider(_everyone));

  String _err(Object? e) =>
      attendanceErrorText(e, ref.read(tProvider), ref.read(formatProvider));

  /// TEAM-ATT-021 / TEAM-ALL-024: the page's query again, as an export.
  Future<void> _export() async {
    final t = ref.read(tProvider);
    final exporter = ref.read(exporterProvider);
    final transport = ref.read(transportProvider);
    final key = _key;
    setState(() => _exporting = true);
    try {
      final rows = await exportAttendance(transport, key);
      if (!mounted) return;
      if (rows.isEmpty) {
        DashToast.error(context, const ExportNothing().message(t));
        return;
      }
      final toast = DashToast.loading(context, t('excel.generating'));
      final outcome = await exporter.exportFile(
        attendanceExcel(
          t,
          rows: rows,
          from: key.from,
          to: key.to,
          status: key.status,
          logoUrl: exportLogoUrl(ref.read(publicBrandProvider).value),
        ),
      );
      toast.update(
        outcome is ExportDone ? DashToastKind.success : DashToastKind.error,
        outcome.message(t),
      );
      Future<void>.delayed(DashToast.duration, toast.dismiss);
    } on Object catch (e) {
      if (mounted) DashToast.error(context, _err(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    // The server checks each at the record's branch; a person without them
    // is never offered the button (TEAM-ATT-022).
    final canAdd = authz.can(Cap.hrAttendanceCreate);
    final canCorrect = authz.can(Cap.hrAttendanceEdit);
    final query = context.pageQuery;
    final key = attendanceQueryOf(
      ref.watch(currentScopeProvider),
      ref.watch(formatProvider),
      query,
    );
    final typed = query['q'] ?? '';
    final employeesQ = ref.watch(employeesListProvider(_everyone));
    // Someone no longer on the books: back to everyone.
    if (dashStale(
      key.employeeId,
      employeesQ.hasValue ? employeesQ.value!.map((e) => e.id) : null,
    )) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.setPageQuery({'person': null});
      });
    }
    final recordsQ = ref.watch(attendanceListProvider(key));
    final summaryQ = ref.watch(attendanceSummaryProvider(key));
    final branches = ref.watch(branchesProvider).value ?? const <Branch>[];
    listenStaffRefreshFailure(ref, context, attendanceListProvider(key));
    listenStaffRefreshFailure(ref, context, attendanceSummaryProvider(key));
    listenStaffRefreshFailure(ref, context, employeesListProvider(_everyone));
    loadedBy(recordsQ);

    final records = recordsQ.value ?? const <AttendanceRecord>[];
    final shown = [
      for (final r in records)
        if (saysTyped(typed, [r.employeeName, r.businessDate, r.status])) r,
    ];
    // Each punch reads on its own branch's clock, also under All branches.
    final zones = {
      for (final b in branches) b.id: b.timezone.isEmpty ? null : b.timezone,
    };

    return DashListPage(
      title: t('staff.attendance'),
      description: t('staff.recordsSubtitle'),
      tabs: widget.tabs,
      more: [staffRefreshAct(ref, t)],
      exportButton: DashExportButton(
        onExport: (_) => _export(),
        loading: _exporting,
        enabled: records.isNotEmpty,
        rowCount: records.length,
      ),
      primary: canAdd
          ? DashButton(
              label: t('staff.addRecord'),
              icon: 'plus',
              // The add dialog's reads: who, their shifts, and the 40 days
              // ahead of today (its first date).
              onIntent: () {
                final d = teamTodayIsoOf(ref);
                ref
                  ..warm(staffActiveEmployeesProvider)
                  ..warm(staffWorkShiftsProvider)
                  ..warm(
                    attendanceListProvider(attendanceWindow(d, addDays(d, 40))),
                  );
              },
              onPressed: () => showAttendanceAddDialog(context, key.branchId),
            )
          : null,
      figures: _Figures(summary: summaryQ),
      search: DashSearch(
        value: typed,
        onChange: (q) => context.setPageQuery({'q': q}),
        placeholder: t('staff.searchEmployees'),
      ),
      filters: _filters(t, key, employeesQ.value ?? const <Employee>[]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          const _AttendanceWords(),
          DashDataTable<AttendanceRecord>(
            columns: _columns(context, records, zones),
            rows: shown,
            rowKey: (r) => r.id,
            loading: recordsQ.awaitingFirst,
            // A failed refresh replaces the rows (the web's table takes the
            // raw query error, TEAM-ALL-010); the figures stay. An attempt
            // Riverpod will retry is still loading.
            errorMessage: recordsQ.hasError && !recordsQ.retrying
                ? _err(recordsQ.error)
                : null,
            onRetry: () => ref.invalidate(attendanceListProvider(key)),
            retrying: recordsQ.isLoading,
            onRowTap: canCorrect
                ? (r) => showAttendanceCorrectDialog(context, r, key)
                : null,
            // Its month is approved or paid: the server refuses a correction.
            rowTappable: (r) => r.monthClosed != true,
            rowActions: canCorrect
                ? (context, r) => DashRowMenu(
                    name: r.employeeName ?? '—',
                    acts: [
                      if (r.monthClosed != true)
                        DashAct(
                          label: t('staff.correct'),
                          icon: 'pencil-line',
                          run: () =>
                              showAttendanceCorrectDialog(context, r, key),
                        ),
                    ],
                  )
                : null,
            empty: DashEmptyState(
              icon: 'calendar-clock',
              title: t('staff.noAttendance'),
              description: t('staff.noAttendanceHint'),
            ),
          ),
        ],
      ),
    );
  }

  /// One person or everyone, and a status.
  List<Widget> _filters(
    Translator t,
    AttendanceQuery key,
    List<Employee> employees,
  ) {
    AttendanceQuery at({String? status, String? person}) => (
      from: key.from,
      to: key.to,
      branchId: key.branchId,
      status: status,
      employeeId: person,
    );
    return [
      DashSelect<String>(
        semanticLabel: t('staff.employee'),
        width: AttendanceMetrics.picker,
        expand: false,
        searchable: true,
        searchPlaceholder: t('inputs.searchName'),
        emptyText: t('inputs.noOneMatches'),
        placeholder: t('inputs.pickEmployee'),
        active: key.employeeId != null,
        value: key.employeeId ?? _all,
        options: [
          DashOption(value: _all, label: t('dawamOps.everyone')),
          for (final e in employees) DashOption(value: e.id, label: e.name),
        ],
        onChanged: (v) =>
            context.setPageQuery({'person': v == _all ? null : v}),
        onOptionIntent: (v) =>
            _warm(at(status: key.status, person: v == _all ? null : v)),
      ),
      DashFilterSelect<String>(
        label: t('staff.attendanceStatus'),
        allLabel: t('staff.allStatuses'),
        minWidth: AttendanceMetrics.status,
        value: key.status,
        options: [
          for (final s in attendanceStatuses)
            DashOption(value: s, label: attendanceStatusText(t, s)),
        ],
        onChanged: (v) => context.setPageQuery({'status': v}),
        onOptionIntent: (v) => _warm(at(status: v, person: key.employeeId)),
      ),
      if (key.status != null || key.employeeId != null)
        ClearFilters(
          onClear: () => context.setPageQuery({
            'status': null,
            'person': null,
            'q': null,
          }),
        ),
    ];
  }

  List<DashColumn<AttendanceRecord>> _columns(
    BuildContext context,
    List<AttendanceRecord> records,
    Map<String, String?> zones,
  ) {
    final t = ref.read(tProvider);
    final f = ref.read(formatProvider);
    final c = context.madarColors;
    final muted = DashType.small.copyWith(color: c.textSecondary);
    final warn = DashType.mono.copyWith(color: DashTone.warning.foreground(c));
    String? zoneOf(AttendanceRecord r) => zones[r.branchId];

    Widget punch(
      DateTime? at,
      AttendanceRecord r,
      List<Widget> badges,
      String? reason,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: DashMetrics.hair,
      children: [
        Wrap(
          spacing: Space.xs + DashMetrics.hair,
          runSpacing: DashMetrics.hair,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(at == null ? '—' : f.fmtDateTime(at, zoneOf(r))),
            ...badges,
          ],
        ),
        // Its own line under the punch, wrapping whole on a narrow card.
        if (reason != null && reason.isNotEmpty)
          Tooltip(
            message: reason,
            child: Text(reason, style: muted),
          ),
      ],
    );

    Widget method(String? m) {
      final text = punchMethodText(t, m);
      return text.isEmpty
          ? const SizedBox.shrink()
          : DashBadge(text, outline: true);
    }

    // `text` is what the web's search reads (the accessor: the name, the ISO
    // date and the status KEY); `cell` is what shows (TEAM-ATT-039).
    return [
      DashColumn(
        id: 'name',
        label: t('staff.name'),
        phone: DashPhoneRole.title,
        flex: 2,
        minWidth: 120,
        text: (r) => r.employeeName ?? '',
        cell: (context, r) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Free text reads in its own direction (`dir="auto"`).
            MadarClippedText(
              r.employeeName ?? '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              textDirection: dashTextDirectionOf(r.employeeName ?? ''),
              textAlign: startEdge(context),
            ),
            MadarClippedText(
              r.workShiftName ?? t('staff.unscheduled'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
              textDirection: dashTextDirectionOf(r.workShiftName ?? ''),
              textAlign: startEdge(context),
            ),
          ],
        ),
      ),
      DashColumn(
        id: 'date',
        label: t('staff.date'),
        numeric: true,
        align: DashAlign.start,
        minWidth: 120,
        text: (r) => r.businessDate,
        cell: (context, r) => MadarClippedText(
          f.fmtDate(r.businessDate),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      DashColumn(
        id: 'status',
        label: t('staff.attendanceStatus'),
        minWidth: 136,
        text: (r) => r.status,
        cell: (context, r) {
          final coverer = recordCoverer(records, r);
          return Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DashStatusPill(
                tone: attendanceStatusTone[r.status] ?? DashTone.neutral,
                label: attendanceStatusText(t, r.status),
              ),
              // Its month is approved or paid: the server refuses a
              // correction (PERIOD_CLOSED).
              if (r.monthClosed == true)
                DashStatusPill(label: t('staff.monthClosed'), small: true),
              // A colleague covers this shift: no punch goes on it (D1).
              if (coverer != null)
                DashBadge(
                  t('dawam.coveredBy', args: {'name': coverer}),
                  outline: true,
                ),
            ],
          );
        },
      ),
      DashColumn(
        id: 'in',
        label: t('staff.checkIn'),
        numeric: true,
        align: DashAlign.start,
        flex: 2,
        minWidth: 160,
        searchable: false,
        cell: (context, r) => punch(r.checkInAt, r, [
          method(r.checkInMethod),
          if (r.checkInDistanceMeters != null)
            Tooltip(
              message: t('staff.distanceFromBranch'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: DashMetrics.hair,
                children: [
                  DashIcon(
                    'map-pin',
                    size: IconSize.xs - DashMetrics.hair,
                    color: c.textSecondary,
                  ),
                  Text(
                    t(
                      'staff.metres',
                      args: {
                        'n': f.fmtNumber(r.checkInDistanceMeters!.round()),
                      },
                    ),
                    style: muted,
                  ),
                ],
              ),
            ),
        ], r.punchReason),
      ),
      DashColumn(
        id: 'out',
        label: t('staff.checkOut'),
        numeric: true,
        align: DashAlign.start,
        flex: 2,
        minWidth: 160,
        searchable: false,
        cell: (context, r) => punch(r.checkOutAt, r, [
          if (r.checkOutMethod == 'auto')
            DashBadge(t('staff.autoClosed'))
          else
            method(r.checkOutMethod),
        ], r.checkOutReason),
      ),
      DashColumn(
        id: 'worked',
        label: t('staff.worked'),
        numeric: true,
        minWidth: 96,
        searchable: false,
        text: (r) => fmtMinutes(f, r.workedMinutes),
      ),
      DashColumn(
        // Late and left early in one column: both are time charged against
        // the shift, each with what it is measured from (the branch clock).
        id: 'late',
        label: t('dawamOps.lateEarly'),
        numeric: true,
        minWidth: 168,
        searchable: false,
        cell: (context, r) {
          if (r.lateMinutes <= 0 && r.earlyLeaveMinutes <= 0) {
            return const Text('—');
          }
          Widget line(int minutes, DateTime? at, String key) => Wrap(
            spacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(fmtMinutes(f, minutes), style: warn),
              if (at != null)
                Text(
                  t(key, args: {'time': f.fmtTime(at, zoneOf(r))}),
                  style: muted,
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            spacing: DashMetrics.hair,
            children: [
              if (r.lateMinutes > 0)
                line(r.lateMinutes, r.scheduledStartAt, 'dawamOps.lateAfter'),
              if (r.earlyLeaveMinutes > 0)
                line(
                  r.earlyLeaveMinutes,
                  r.scheduledEndAt,
                  'dawamOps.earlyBefore',
                ),
            ],
          );
        },
      ),
      DashColumn(
        id: 'overtime',
        label: t('staff.overtime'),
        numeric: true,
        minWidth: 88,
        searchable: false,
        cell: (context, r) => r.overtimeMinutes > 0
            ? Text(
                fmtMinutes(f, r.overtimeMinutes),
                style: DashType.mono.copyWith(
                  color: DashTone.success.foreground(c),
                ),
              )
            : const Text('—'),
      ),
    ];
  }
}

/// TEAM-ATT-007/008: the window's headline, summed over the summary; a
/// failed summary has no counts: a dash, never a reassuring 0.
class _Figures extends ConsumerWidget {
  const _Figures({required this.summary});

  final AsyncValue<List<AttendanceSummary>> summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final lang = ref.watch(localeProvider);
    final loading = summary.awaitingFirst;
    final failed = summary.failedFirst;
    final totals = attendanceTotals(summary.value ?? const []);
    return DashFigures(
      items: [
        for (final (icon, label, n) in [
          ('calendar-check', 'staff.presentDays', totals.present),
          ('alarm-clock', 'staff.lateDays', totals.late),
          ('calendar-x', 'staff.absentDays', totals.absent),
        ])
          DashLedgerItem(
            key: label,
            icon: icon,
            label: t(label),
            format: DashStatFormat.number,
            loading: loading,
            value: failed ? null : n,
            valueText: failed ? '—' : null,
          ),
        DashLedgerItem(
          key: 'overtime',
          icon: 'timer',
          label: t('staff.overtime'),
          loading: loading,
          valueText: failed ? '—' : fmtHours(lang, totals.overtime),
        ),
      ],
    );
  }
}

/// TEAM-ATT-009: what late, left early and absent mean, said once above the
/// rows that use them; closed until tapped (`<details>`).
class _AttendanceWords extends ConsumerStatefulWidget {
  const _AttendanceWords();

  @override
  ConsumerState<_AttendanceWords> createState() => _AttendanceWordsState();
}

class _AttendanceWordsState extends ConsumerState<_AttendanceWords> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final wide = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    final words = [
      (t('staff.late'), t('dawamOps.wordLate')),
      (t('dawamOps.leftEarly'), t('dawamOps.wordEarly')),
      (t('staff.att_absent'), t('dawamOps.wordAbsent')),
      (t('staff.att_half_day'), t('dawamOps.wordHalf')),
    ];
    final term = DashType.bodyMedium.copyWith(color: c.textPrimary);
    final def = DashType.body.copyWith(color: c.textSecondary);
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.hairline),
      ),
      padding: const EdgeInsets.symmetric(horizontal: Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DashPressable(
            onTap: () => setState(() => _open = !_open),
            semanticLabel: t('dawamOps.wordsTitle'),
            expanded: _open,
            excludeChildSemantics: true,
            pressScale: false,
            builder: (context, s) => SizedBox(
              height: DashMetrics.target,
              child: Row(
                spacing: Space.sm,
                children: [
                  DashIcon('info', size: IconSize.sm, color: c.textSecondary),
                  Flexible(child: Text(t('dawamOps.wordsTitle'), style: term)),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.md),
              child: wide
                  ? Table(
                      columnWidths: const {
                        0: IntrinsicColumnWidth(),
                        1: FlexColumnWidth(),
                      },
                      children: [
                        for (final (word, meaning) in words)
                          TableRow(
                            children: [
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  end: Space.lg,
                                  bottom: Space.xs + DashMetrics.hair,
                                ),
                                child: Text(word, style: term),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: Space.xs + DashMetrics.hair,
                                ),
                                child: Text(meaning, style: def),
                              ),
                            ],
                          ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Space.xs + DashMetrics.hair,
                      children: [
                        for (final (word, meaning) in words) ...[
                          Text(word, style: term),
                          Text(meaning, style: def),
                        ],
                      ],
                    ),
            ),
        ],
      ),
    );
  }
}
