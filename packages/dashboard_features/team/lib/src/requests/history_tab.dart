/// Requests > History (the web's `staff/requests-history.tsx`; TEAM-REQ
/// rows): every request in the top bar's period and what became of it.
/// Nothing is approved here; what is still live can be cancelled.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'waiting_data.dart';
import 'waiting_dialogs.dart';
import '../shared/employees_read.dart';
import '../shared/clear_filters.dart';
import '../shared/page_query.dart';
import '../shared/refresh_button.dart';
import '../shared/refresh_toast.dart';
import '../shared/staff_query.dart';
import '../shared/team_format.dart' show teamTodayIsoOf;
import '../shared/team_util.dart';
import 'history_data.dart';
import 'requests_dialogs.dart';
import 'requests_providers.dart';

/// `listEmployees({})`: names and the caller's own records.
const everyone = (status: null, departmentId: null);

/// The filters the address names; an unknown one filters nothing.
String? historyStatus(String? s) => _statuses.contains(s) ? s : null;
String? historyKind(String? k) => requestKinds.contains(k) ? k : null;

const List<String> _statuses = ['pending', 'approved', 'rejected', 'cancelled'];

class HistoryTab extends ConsumerStatefulWidget {
  const HistoryTab({required this.tabs, required this.newRequest, super.key});

  final DashTabs<String> tabs;

  /// "New request", for whoever may file one.
  final Widget? newRequest;

  @override
  ConsumerState<HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends ConsumerState<HistoryTab>
    with StaffRefetchOnFocus {
  RequestsQuery? _shown;

  @override
  void refetchStale() {
    if (_shown case final k?) ref.invalidate(requestsListProvider(k));
    ref.invalidate(employeesListProvider(everyone));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final userId = ref.watch(currentSessionProvider.select((s) => s?.user.id));
    final f = ref.watch(formatProvider);
    final scope = ref.watch(currentScopeProvider);
    final at = context.pageQuery;
    final status = historyStatus(at['status']);
    final kind = historyKind(at['kind']);
    RequestsQuery key({String? status, String? kind}) =>
        historyQueryOf(scope, f, status: status, kind: kind);
    final k = _shown = key(status: status, kind: kind);
    final read = requestsListProvider(k);
    final q = ref.watch(read);
    listenStaffRefreshFailure(ref, context, read);
    loadedBy(q);
    final people = employeesListProvider(everyone);
    final peopleQ = ref.watch(people);
    listenStaffRefreshFailure(ref, context, people);
    final staff = peopleQ.value ?? const <Employee>[];
    final own = {
      for (final e in staff)
        if (userId != null && e.userId == userId) e.id,
    };
    final names = {
      for (final e in staff)
        if (e.userId != null) e.userId!: e.name,
    };

    final Widget body;
    if (q.failedFirst) {
      body = DashErrorState(
        title: t('staff.requestsLoadError'),
        message: approvalsErrorText(q.error, t, f),
        retryLabel: t('common.retry'),
        retrying: q.isLoading,
        onRetry: () => ref.invalidate(read),
      );
    } else if (!q.hasValue) {
      body = const RequestsSkeleton();
    } else if (q.value!.isEmpty) {
      body = DashEmptyState(
        icon: 'calendar-off',
        title: status != null || kind != null
            ? t('staff.noRequestsTitle')
            : t('staff.noRequestsPeriod'),
        description: t('staff.noRequestsPeriodHint'),
      );
    } else {
      body = DashListCard(
        children: [
          for (final r in q.value!)
            RequestRow(
              request: r,
              mine: isMine(r, own),
              names: names,
              onCancel: () =>
                  showCancelRequestDialog(context, r, mine: isMine(r, own)),
            ),
        ],
      );
    }

    return DashListPage(
      title: t('staff.requests'),
      description: t('staff.historySubtitle'),
      tabs: widget.tabs,
      primary: widget.newRequest,
      onRefresh: staffRefresh(ref),
      refreshing: anyFetching([q, peopleQ]),
      filters: [
        DashFilterSelect<String>(
          label: t('common.status'),
          allLabel: t('staff.allStatuses'),
          minWidth: RequestsRowMetrics.statusFilter,
          options: [
            for (final s in _statuses)
              DashOption(value: s, label: t('staff.req_$s')),
          ],
          value: status,
          onOptionIntent: (s) =>
              ref.warm(requestsListProvider(key(status: s, kind: kind))),
          onChanged: (s) => context.setPageQuery({'status': s}),
        ),
        DashFilterSelect<String>(
          label: t('staff.kind'),
          allLabel: t('staff.allKinds'),
          minWidth: RequestsRowMetrics.kindFilter,
          options: [
            for (final k in requestKinds)
              DashOption(value: k, label: t(requestKindMeta(k).labelKey)),
          ],
          value: kind,
          onOptionIntent: (v) =>
              ref.warm(requestsListProvider(key(status: status, kind: v))),
          onChanged: (v) => context.setPageQuery({'kind': v}),
        ),
        if (status != null || kind != null)
          ClearFilters(
            onClear: () => context.setPageQuery({'status': null, 'kind': null}),
          ),
        if (requestsRunOn(scope.preset))
          Text(
            t('staff.historyFrom', args: {'date': f.fmtDate(k.from)}),
            style: DashType.body.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
      ],
      child: body,
    );
  }
}

abstract final class RequestsRowMetrics {
  /// The kind filter (`w-44`).
  static const double kindFilter = 176;

  /// The status filter (`w-40`).
  static const double statusFilter = 160;

  /// The skeleton's tile (`size-9`).
  static const double tile = Space.xxl + Space.xs;
}

/// Loading: four skeleton rows (TEAM-REQ-004).
class RequestsSkeleton extends StatelessWidget {
  const RequestsSkeleton({super.key});

  @override
  Widget build(BuildContext context) => DashListCard(
    children: [
      for (var i = 0; i < 4; i++)
        Container(
          constraints: const BoxConstraints(minHeight: DashMetrics.listRow),
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.lg,
            vertical: Space.sm + DashMetrics.hair,
          ),
          child: Row(
            spacing: Space.md,
            children: [
              const DashSkeleton(
                width: RequestsRowMetrics.tile,
                height: RequestsRowMetrics.tile,
                radius: Radii.sm,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Space.xs + DashMetrics.hair,
                  children: const [
                    FractionallySizedBox(
                      widthFactor: 1 / 3,
                      child: DashSkeleton(height: Space.md + DashMetrics.hair),
                    ),
                    FractionallySizedBox(
                      widthFactor: 1 / 2,
                      child: DashSkeleton(height: Space.md),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// One request (the web's `ListRow`): kind glyph; name, kind and badges;
/// the window, title, reason, who decided or cancelled; then the status and
/// the ⋮ (under the words on a phone).
class RequestRow extends ConsumerWidget {
  const RequestRow({
    required this.request,
    required this.mine,
    required this.names,
    required this.onCancel,
    super.key,
  });

  final StaffRequest request;

  /// The caller's own (`isMine`).
  final bool mine;

  /// Employees' names by their account (who cancelled).
  final Map<String, String> names;

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final width = MediaQuery.sizeOf(context).width;
    final phone = DashBreakpoints.isPhoneWidth(width);
    final r = request;
    final closed = r.monthClosed == true;
    // An approved correction already rewrote the punch (the server refuses
    // to cancel it), and approved time in a closed month can't be cancelled.
    final live =
        r.status == 'pending' ||
        (r.status == 'approved' && r.kind != 'correction' && !closed);
    final badges = [
      if (r.isPaid == false) t('staff.unpaidBadge'),
      if (r.kind == 'leave' && r.isHalfDay)
        switch (r.leaveHalf) {
          'second' => t('staff.halfSecond'),
          'first' => t('staff.halfFirst'),
          _ => t('staff.halfDayUnsaid'),
        },
      if (mine) t('staff.yourRequest'),
      if (r.toOwner == true) t('staff.toOwner'),
      if (closed && r.status == 'pending') t('staff.monthClosedRejectOnly'),
    ];
    final meta = joinSaid([
      describeWindow(r, t, f),
      // A mission's title says what it is (M43).
      isolate(r.title),
      isolate(r.reason),
      if (r.decidedByName != null && r.status != 'pending')
        t('staff.decidedBy', args: {'name': isolate(r.decidedByName)}),
      isolate(r.decisionNote),
      cancelWords(r, names, t),
    ], ' · ');
    final statusKey = 'staff.req_${r.status}';
    final actions = Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashStatusPill(
          label: t.exists(statusKey) ? t(statusKey) : r.status,
          tone: requestStatusTone[r.status] ?? DashTone.neutral,
        ),
        // Reading requests is not deciding them: someone else's needs the
        // right.
        // An unpaid day off that has begun is a manager's to cancel.
        if (live &&
            (mine
                ? !(r.kind == 'leave' &&
                      r.status == 'approved' &&
                      r.isPaid == false &&
                      r.onDate.compareTo(teamTodayIsoOf(ref)) <= 0)
                : ref.watch(
                    authzProvider.select((a) => a.can(Cap.hrLeaveEdit)),
                  )))
          DashRowMenu(
            name: r.employeeName ?? '—',
            acts: [
              DashAct(
                label: t('staff.cancelRequest'),
                icon: 'ban',
                danger: true,
                run: onCancel,
              ),
            ],
          ),
      ],
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MadarClippedText(
              r.employeeName ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashType.bodyStrong.copyWith(color: c.textPrimary),
            ),
            DashBadge(t(requestKindMeta(r.kind).labelKey)),
            for (final b in badges)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.sm,
                  vertical: DashMetrics.hair,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  border: Border.all(color: c.hairline),
                ),
                child: Text(
                  b,
                  style: DashType.smallMedium.copyWith(color: c.textPrimary),
                ),
              ),
          ],
        ),
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: DashMetrics.hair),
            // Who decided and who cancelled must stay readable on a phone.
            child: Text(
              meta,
              style: DashType.meta.copyWith(color: c.textSecondary),
            ),
          ),
        if (phone)
          Padding(
            padding: const EdgeInsets.only(top: Space.xs),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: actions,
            ),
          ),
      ],
    );
    final glyph = Container(
      width: RequestsRowMetrics.tile,
      height: RequestsRowMetrics.tile,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      child: DashIcon(
        requestKindMeta(r.kind).icon,
        size: IconSize.sm,
        color: c.textSecondary,
      ),
    );
    return Container(
      constraints: const BoxConstraints(minHeight: DashMetrics.listRow),
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: width >= DashBreakpoints.sm ? Space.card : Space.lg,
        vertical: Space.sm + DashMetrics.hair,
      ),
      child: Row(
        crossAxisAlignment: phone
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        spacing: Space.md,
        children: [
          glyph,
          Expanded(child: text),
          if (!phone) actions,
        ],
      ),
    );
  }
}
