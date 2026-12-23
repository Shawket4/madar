/// Schedule > Shifts (the web's `staff/schedule-shifts.tsx`; TEAM-SHF rows):
/// the blocks of time people are rostered on, not the tills' cash sessions.
///
/// Offers only what the server allows: a branch manager edits their branch's
/// blocks but cannot add or remove blocks, and a business-wide block needs
/// the roster right at every branch.
library;

import 'package:collection/collection.dart';
import 'package:dashboard_api/dashboard_api.dart' show Branch, WorkShift;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/attendance_errors.dart';
import '../shared/page_query.dart';
import '../shared/refresh_button.dart';
import '../shared/refresh_toast.dart';
import '../shared/staff_query.dart';
import '../shared/team_format.dart';
import '../shared/week.dart';
import 'shift_dialog.dart';
import 'shift_form.dart';

/// First-strong isolate (the web's `<bdi>`).
String _bdi(String s) => '\u2068$s\u2069';

class ShiftsTab extends ConsumerStatefulWidget {
  const ShiftsTab({required this.tabs, super.key});

  final DashTabs<String> tabs;

  @override
  ConsumerState<ShiftsTab> createState() => _ShiftsTabState();
}

class _ShiftsTabState extends ConsumerState<ShiftsTab>
    with StaffRefetchOnFocus {
  @override
  void refetchStale() => ref.invalidate(staffWorkShiftsProvider);

  void _open({WorkShift? shift}) {
    final authz = ref.read(authzProvider);
    showShiftDialog(
      context,
      shift: shift,
      // A closed branch is not offered, unless the shift is already its.
      branches: [
        for (final b in ref.read(branchesProvider).value ?? const <Branch>[])
          if (b.isActive || b.id == shift?.branchId) b,
      ],
      wholeBusiness: authz.canEverywhere(
        shift != null ? Cap.hrScheduleEdit : Cap.hrScheduleCreate,
      ),
    );
  }

  Future<void> _remove(WorkShift shift) async {
    final t = ref.read(tProvider);
    final ok = await dashConfirm(
      context,
      title: t('staff.deleteShiftTitle', args: {'name': shift.name}),
      text: t('staff.deleteShiftHint'),
      verb: t('common.delete'),
      cancelLabel: t('common.cancel'),
      danger: true,
    );
    if (!ok || !mounted) return;
    final api = ref.read(apiProvider);
    final staff = ref.read(staffRevisionsProvider.notifier);
    final f = ref.read(formatProvider);
    try {
      await api.staff.deleteWorkShift(id: shift.id);
      // The Dawam roster lists the blocks too: all of /staff.
      staff.invalidateStaff();
      if (mounted) DashToast.success(context, t('staff.shiftDeleted'));
    } on Object catch (e) {
      if (mounted) DashToast.error(context, attendanceErrorText(e, t, f));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final canCreate = authz.can(Cap.hrScheduleCreate);
    final canDelete = authz.can(Cap.hrScheduleDelete);
    final canEdit = authz.can(Cap.hrScheduleEdit);
    bool canEditShift(WorkShift s) =>
        canEdit &&
        (s.branchId != null ||
            (authz.canEverywhere(Cap.hrScheduleEdit) &&
                (authz.owner || canCreate)));
    bool canDeleteShift(WorkShift s) =>
        canDelete &&
        (s.branchId != null || authz.canEverywhere(Cap.hrScheduleDelete));

    final q = ref.watch(staffWorkShiftsProvider);
    final branches = ref.watch(branchesProvider).value ?? const <Branch>[];
    listenStaffRefreshFailure(ref, context, staffWorkShiftsProvider);
    loadedBy(q);

    // The top bar's branch: its own blocks and the business-wide ones it
    // uses too.
    final here = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final shifts = [
      for (final s in q.value ?? const <WorkShift>[])
        if (here == null || s.branchId == null || s.branchId == here) s,
    ];
    final firstLoad = q.awaitingFirst;
    final newButton = DashButton(
      key: const ValueKey('shifts-new'),
      label: t('staff.newShift'),
      icon: 'plus',
      onPressed: _open,
    );

    final Widget list;
    if (firstLoad) {
      list = const DashListCard(
        key: ValueKey('shifts-loading'),
        children: [_SkeletonRow(), _SkeletonRow(), _SkeletonRow()],
      );
    } else if (q.failedFirst) {
      list = DashErrorState(
        key: const ValueKey('shifts-error'),
        title: t('staff.shiftsLoadError'),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(staffWorkShiftsProvider),
      );
    } else if (shifts.isEmpty) {
      list = DashEmptyState(
        key: const ValueKey('shifts-empty'),
        icon: 'clock',
        title: t('staff.noShifts'),
        description: canCreate
            ? t('staff.noShiftsHintV2')
            : t('staff.noShiftsNoAccess'),
      );
    } else {
      list = DashListCard(
        key: const ValueKey('shifts-list'),
        children: [
          for (final s in shifts)
            _ShiftRow(
              key: ValueKey('shift-${s.id}'),
              shift: s,
              branchName: s.branchId == null
                  ? t('staff.wholeBusiness')
                  : branches
                            .firstWhereOrNull((b) => b.id == s.branchId)
                            ?.name ??
                        '',
              onEdit: canEditShift(s) ? () => _open(shift: s) : null,
              onDelete: canDeleteShift(s) ? () => _remove(s) : null,
            ),
        ],
      );
    }

    return DashListPage(
      title: t('dawam.schedule'),
      description: t('staff.shiftsSubtitle'),
      tabs: widget.tabs,
      onRefresh: staffRefresh(ref),
      refreshing: anyFetching([q]),
      primary: canCreate ? newButton : null,
      child: list,
    );
  }
}

/// What overtime on this shift pays (`overtimeText`): its own day and night
/// rates, else the branch's rules, as payroll reads them.
String overtimeText(Translator t, WorkShift s) {
  final day = s.otDayMultiplier;
  final night = s.otNightMultiplier;
  if (day == null && night == null) return t('staff.otByRules');
  return [
    if (day != null) t('staff.otDayBadge', args: {'rate': '×${jsFigure(day)}'}),
    if (night != null)
      t('staff.otNightBadge', args: {'rate': '×${jsFigure(night)}'}),
  ].join(' · ');
}

/// One block (TEAM-SHF-006/007): Moon for a night, else Clock; its times,
/// length, next day, grace, overtime, branch, days and own-time days; an
/// over-cap warning and an Inactive pill; Edit and Delete as allowed.
class _ShiftRow extends ConsumerWidget {
  const _ShiftRow({
    required this.shift,
    required this.branchName,
    required this.onEdit,
    required this.onDelete,
    super.key,
  });

  final WorkShift shift;
  final String branchName;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final lang = ref.watch(localeProvider);
    final s = shift;
    final span = spanMinutes(s.startTime, s.endTime);
    final ownTimes = s.dayTimes?.length ?? 0;
    final meta = [
      '${_bdi('${f.fmtWireTime(s.startTime)} – ${f.fmtWireTime(s.endTime)}')}'
          '${span == null || span == 0 ? '' : ' (${formatSpan(span, lang)})'}',
      if (s.crossesMidnight || endsNextDay(s.startTime, s.endTime))
        t('inputs.endsNextDay'),
      t('staff.graceBadge', args: {'n': s.graceMinutes}),
      overtimeText(t, s),
      branchName,
      summarizeDays(s.validDays, lang, t('staff.everyDay'), t('inputs.noDays')),
      if (ownTimes > 0) t('staff.ownTimesOn', args: {'n': ownTimes}),
    ].join(' · ');
    final pills = [
      if (s.overPresenceCap ?? false)
        DashStatusPill(
          label: t('staff.overCapShort'),
          tone: DashTone.warning,
          icon: 'triangle-alert',
        ),
      if (!s.isActive) DashStatusPill(label: t('staff.inactive')),
    ];
    final menu = DashRowMenu(
      key: ValueKey('shift-menu-${s.id}'),
      name: s.name,
      acts: [
        if (onEdit != null)
          DashAct(label: t('common.edit'), icon: 'pencil', run: onEdit),
        if (onDelete != null)
          DashAct(
            label: t('staff.deleteShift'),
            icon: 'trash-2',
            danger: true,
            run: onDelete,
          ),
      ],
    );
    // A phone has no room for the pills beside the actions: they sit on
    // their own line under the title.
    final phone = DashBreakpoints.isPhone(context);
    final row = DashListRow(
      title: s.name,
      icon: s.crossesMidnight ? 'moon' : 'clock',
      meta: meta,
      // Cut on a phone, the grace, the branch and the days would be lost.
      wrapMeta: phone,
      onTap: onEdit,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [if (!phone) ...pills, menu],
      ),
    );
    if (!phone || pills.isEmpty) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsetsDirectional.only(
            start: Space.lg + Space.xxl + Space.xs + Space.md,
            end: Space.lg,
            bottom: Space.sm + DashMetrics.hair,
          ),
          child: Wrap(spacing: Space.xs, runSpacing: Space.xs, children: pills),
        ),
      ],
    );
  }
}

/// A loading row: a glyph tile and two lines.
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: DashMetrics.listRow),
    padding: const EdgeInsets.symmetric(
      horizontal: Space.card,
      vertical: Space.sm + DashMetrics.hair,
    ),
    child: Row(
      spacing: Space.md,
      children: [
        const DashSkeleton(
          width: Space.xxl + Space.xs,
          height: Space.xxl + Space.xs,
          radius: Radii.sm,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xs + DashMetrics.hair,
              children: [
                DashSkeleton(width: box.maxWidth / 4, height: Space.md + 2),
                DashSkeleton(width: box.maxWidth / 3, height: Space.md),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
