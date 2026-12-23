/// Attendance > Now (the web's `dawam/now-board.tsx`, TEAM-TEM rows): who is
/// in, late, absent or on leave right now at my branches, the flags the
/// location pings raised with what a manager can do about each, and punching
/// for someone whose phone died.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/employees_read.dart';
import '../shared/attendance_errors.dart';
import '../shared/decide_in_requests.dart';
import '../shared/page_query.dart';
import '../shared/refresh_button.dart';
import '../shared/refresh_toast.dart';
import '../shared/rules_banner.dart';
import '../shared/staff_query.dart';
import '../shared/team_format.dart';
import '../shared/team_util.dart';
import 'now_data.dart';
import 'now_dialogs.dart';
import 'now_providers.dart';

abstract final class TeamBoardMetrics {
  /// The flags' loading block (`h-24`).
  static const double flagsSkeleton = Space.xxl * 3;

  /// The team's loading block (`h-48`).
  static const double teamSkeleton = Space.xxl * 6;

  /// How often the presence is asked again while the page is open.
  static const Duration poll = Duration(seconds: 60);
}

class NowTab extends ConsumerStatefulWidget {
  const NowTab({required this.tabs, super.key});

  final DashTabs<String> tabs;

  @override
  ConsumerState<NowTab> createState() => _NowTabState();
}

class _NowTabState extends ConsumerState<NowTab> with StaffRefetchOnFocus {
  late final Timer _poll = Timer.periodic(
    TeamBoardMetrics.poll,
    (_) => _onPoll(),
  );

  @override
  void initState() {
    super.initState();
    _poll;
  }

  @override
  void dispose() {
    _poll.cancel();
    super.dispose();
  }

  String? get _branch => ref.read(currentScopeProvider).branchId;

  bool get _canRead => ref.read(authzProvider).can(Cap.hrAttendanceRead);

  /// The 60 s poll (`refetchInterval`), never while the app is hidden.
  void _onPoll() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (!mounted || !_canRead) return;
    if (life != null && life != AppLifecycleState.resumed) return;
    ref.invalidate(teamPresenceProvider(_branch));
  }

  @override
  void refetchStale() {
    if (!_canRead) return;
    ref
      ..invalidate(teamPresenceProvider(_branch))
      ..invalidate(teamFlagsProvider(_branch))
      ..invalidate(staffActiveEmployeesProvider)
      ..invalidate(staffWorkShiftsProvider)
      ..invalidate(staffAttendanceSettingsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final branch = ref.watch(currentScopeProvider.select((s) => s.branchId));
    final canRead = authz.can(Cap.hrAttendanceRead);
    final canPunch = authz.can(Cap.hrAttendancePunchOthers);
    final canResolve = authz.can(Cap.hrAttendanceEdit);
    // Until the person's rights are known nothing is asked (`enabled`).
    final presenceQ = canRead
        ? ref.watch(teamPresenceProvider(branch))
        : const AsyncLoading<TeamPresence>();
    final flagsQ = canRead
        ? ref.watch(teamFlagsProvider(branch))
        : const AsyncLoading<List<AttendanceFlag>>();
    if (canRead) {
      listenStaffRefreshFailure(ref, context, teamPresenceProvider(branch));
      listenStaffRefreshFailure(ref, context, teamFlagsProvider(branch));
    }
    loadedBy(presenceQ);
    final p = presenceQ.value;
    final today = p?.businessDate;
    // Today's records say whose shift a colleague is covering.
    final todayQ = canPunch && today != null
        ? ref.watch(teamTodayRecordsProvider((day: today, branchId: branch)))
        : null;
    final todayRecords = todayQ?.value ?? const <AttendanceRecord>[];
    // Today is in an approved or paid month: no punch is offered.
    final monthClosed = todayRecords.any((r) => r.monthClosed ?? false);
    final flags = [
      for (final f in flagsQ.value ?? const <AttendanceFlag>[])
        if (f.resolution == null) f,
    ];

    return DashListPage(
      title: t('staff.attendance'),
      description: t('staff.nowSubtitle'),
      tabs: widget.tabs,
      onRefresh: staffRefresh(ref),
      refreshing: anyFetching([
        if (canRead) ...[presenceQ, flagsQ],
        ?todayQ,
      ]),
      figures: _Figures(
        presence: presenceQ,
        flags: flagsQ,
        openFlags: flags.length,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          if (ref.watch(rulesFirstProvider)) const RulesFirstBanner(),
          _Section(
            title: t('dawam.flags'),
            children: [
              _FlagsList(
                read: flagsQ,
                flags: flags,
                canResolve: canResolve,
                canConfirmCover: authz.can(Cap.hrShiftCoverConfirm),
                onRetry: () => ref.invalidate(teamFlagsProvider(branch)),
              ),
            ],
          ),
          _Section(
            title: today == null
                ? t('dawam.rightNow')
                : '${t('dawam.rightNow')} · ${ref.watch(formatProvider).fmtDate(today)}',
            children: [
              if (canPunch && monthClosed)
                Text(
                  t('dawam.todayMonthClosed'),
                  style: DashType.body.copyWith(
                    color: context.madarColors.textSecondary,
                  ),
                ),
              _PresenceList(
                read: presenceQ,
                today: today,
                todayRecords: todayRecords,
                canPunch: canPunch && !monthClosed,
                onRetry: () => ref.invalidate(teamPresenceProvider(branch)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A titled section (`<h2 class="text-sm font-semibold text-muted-…">`).
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.md,
    children: [
      DashSectionHeader(title: title),
      ...children,
    ],
  );
}

/// TEAM-TEM-008: In / Late / Absent / Open flags, 2×2 on a phone and 4 in a
/// row from `lg`. A failed load has no counts: a dash, never a reassuring 0.
class _Figures extends ConsumerWidget {
  const _Figures({
    required this.presence,
    required this.flags,
    required this.openFlags,
  });

  final AsyncValue<TeamPresence> presence;
  final AsyncValue<List<AttendanceFlag>> flags;
  final int openFlags;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final p = presence.value;
    DashLedgerItem item(
      String key,
      int? n,
      String icon,
      DashTone tone,
      AsyncValue<Object?> read,
    ) => DashLedgerItem(
      key: key,
      label: t(key),
      icon: icon,
      tone: tone,
      format: DashStatFormat.number,
      loading: read.awaitingFirst,
      value: n,
      valueText: n == null ? '—' : null,
    );
    return DashFigures(
      items: [
        item(
          'dawam.stateIn',
          p?.present,
          'users-round',
          DashTone.success,
          presence,
        ),
        item(
          'dawam.stateLate',
          p?.late_,
          'clock-3',
          DashTone.warning,
          presence,
        ),
        item(
          'dawam.stateAbsent',
          p?.absent,
          'circle-alert',
          DashTone.danger,
          presence,
        ),
        item(
          'dawam.openFlags',
          flags.failedFirst ? null : openFlags,
          'shield-alert',
          DashTone.neutral,
          flags,
        ),
      ],
    );
  }
}

/// TEAM-TEM-009…011: the open flags, each a row a manager opens to act on.
class _FlagsList extends ConsumerWidget {
  const _FlagsList({
    required this.read,
    required this.flags,
    required this.canResolve,
    required this.canConfirmCover,
    required this.onRetry,
  });

  final AsyncValue<List<AttendanceFlag>> read;
  final List<AttendanceFlag> flags;
  final bool canResolve;
  final bool canConfirmCover;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    if (read.failedFirst) {
      return DashErrorState(
        title: t('dawam.flagsLoadError'),
        message: attendanceErrorText(read.error, t, f),
        retryLabel: t('common.retry'),
        retrying: read.isLoading,
        onRetry: onRetry,
      );
    }
    if (read.awaitingFirst || !read.hasValue) {
      return const DashSkeleton(
        height: TeamBoardMetrics.flagsSkeleton,
        radius: Radii.card,
      );
    }
    if (flags.isEmpty) {
      return DashEmptyState(
        icon: 'shield-alert',
        title: t('dawam.noFlags'),
        description: t('dawam.noFlagsHint'),
      );
    }
    final hasUser = ref.watch(
      currentSessionProvider.select((s) => s?.user.id != null),
    );
    return DashListCard(
      children: [
        for (final flag in flags)
          _row(context, ref, flag, t, f, hasUser: hasUser),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    WidgetRef ref,
    AttendanceFlag flag,
    Translator t,
    DashFormat f, {
    required bool hasUser,
  }) {
    // One place decides a cover: Requests, with everything else that waits.
    final cover = flag.kind == 'cover';
    final opens = canResolve && !cover;
    return DashListRow(
      key: ValueKey(flag.id),
      icon: flagMeta(flag.kind).icon,
      variant: opens ? DashListRowVariant.nav : DashListRowVariant.item,
      title: '${flag.employeeName} · ${t(flagMeta(flag.kind).key)}',
      meta: [
        f.fmtDateTime(flag.detectedAt),
        if (flag.minutesAway != 0)
          t('dawam.minutesAway', args: {'m': flag.minutesAway}),
      ].join(' · '),
      trailing: !cover
          ? null
          : canConfirmCover
          ? const DecideInRequests(section: 'shifts')
          : DashStatusPill(
              label: t('staff.req_pending'),
              tone: DashTone.warning,
            ),
      onTap: opens ? () => showFlagDialog(context, flag) : null,
      // The dialog reads everyone to tell the person's own flags.
      onIntent: opens && hasUser
          ? () => ref.warm(employeesListProvider(teamEveryone))
          : null,
    );
  }
}

/// TEAM-TEM-023…028: today's people, with a punch for whoever needs one.
class _PresenceList extends ConsumerWidget {
  const _PresenceList({
    required this.read,
    required this.today,
    required this.todayRecords,
    required this.canPunch,
    required this.onRetry,
  });

  final AsyncValue<TeamPresence> read;
  final String? today;
  final List<AttendanceRecord> todayRecords;

  /// The right to punch, and today in an open month.
  final bool canPunch;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    if (read.failedFirst) {
      return DashErrorState(
        title: t('dawam.teamLoadError'),
        message: attendanceErrorText(read.error, t, f),
        retryLabel: t('common.retry'),
        retrying: read.isLoading,
        onRetry: onRetry,
      );
    }
    final rows = read.value?.rows;
    if (read.awaitingFirst || rows == null) {
      return const DashSkeleton(
        height: TeamBoardMetrics.teamSkeleton,
        radius: Radii.card,
      );
    }
    if (!anyoneRostered(rows)) {
      return DashEmptyState(
        icon: 'users-round',
        title: t('dawam.nobodyRostered'),
        description: t('dawam.nobodyRosteredHint'),
      );
    }
    final now = ref.watch(clockProvider)();
    final c = context.madarColors;
    return DashListCard(
      children: [
        for (final r in rows)
          Builder(
            key: ValueKey(r.employeeId),
            builder: (context) {
              final out = punchesOut(r);
              final coverer = !out && today != null
                  ? coveredBy(todayRecords, r.employeeId, today!)
                  : null;
              final trailing = Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Space.sm,
                runSpacing: Space.xs,
                children: [
                  DashStatusPill(
                    label: t.exists('dawam.state_${shownState(r)}')
                        ? t('dawam.state_${shownState(r)}')
                        : r.state,
                    tone: presenceTone[r.state] ?? DashTone.neutral,
                  ),
                  if (coverer != null)
                    Text(
                      t('dawam.coveredBy', args: {'name': coverer}),
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                  if (canPunch && punchOffered(r, now))
                    DashButton(
                      label: out ? t('dawam.punchOut') : t('dawam.punchIn'),
                      icon: 'log-in',
                      size: DashButtonSize.compact,
                      variant: DashButtonVariant.outline,
                      tooltip: coverer == null
                          ? null
                          : t('dawam.punchCoveredWhy', args: {'name': coverer}),
                      onPressed: coverer != null
                          ? null
                          : () => showPunchDialog(context, r),
                    ),
                ],
              );
              return DashListRow(
                title: r.employeeName,
                meta: [
                  ?r.branchName,
                  if (r.checkInAt != null)
                    t('dawam.inAt', args: {'time': f.fmtTime(r.checkInAt)}),
                  if (r.lateMinutes > 0)
                    t(
                      'dawam.lateBy',
                      args: {'m': fmtMinutes(f, r.lateMinutes)},
                    ),
                ].join(' · '),
                // The pill and the punch wrap under each other on a narrow
                // row instead of squeezing the name out.
                trailing: Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: trailing,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
