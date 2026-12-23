/// Rewards › Overview: the only loyalty figures. One strip of members and
/// rewards for the top bar's branch and dates, then how they use the card,
/// day by day, each stamp track, the top rewards, the birthday and win-back
/// results, what is owed week by week, and the latest messages.
///
/// A member belongs to the shop, not to a branch, so some figures cannot
/// narrow: with a branch picked they say "Every branch" beside them.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'overview_reads.dart';
import 'rewards_data.dart';
import 'rewards_page.dart';

const double _chart = 256;

class RewardsOverviewPage extends ConsumerWidget {
  const RewardsOverviewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final title = t('nav.rewardsOverview');
    final access = ref.watch(loyaltyAccessProvider);
    final refused = rewardsGate(
      ref,
      title: title,
      canSee: access.canListMembers,
    );
    if (refused != null) return refused;
    final books = access.canReadProgram;
    final range = ref.watch(currentScopeProvider).rewardsRange;
    final useQ = ref.watch(behaviorProvider(range));
    final statsQ = ref.watch(statsProvider(range));
    final booksQ = books ? ref.watch(analyticsProvider(range)) : null;
    final stats = statsQ.value;
    final use = useQ.value;
    // Answered for the picked branch, or (a server that can't narrow them)
    // for the shop.
    final narrowed =
        range.branchId == null || stats?.branchId == range.branchId;
    final mode = stats?.mode ?? 'visits';
    final failed =
        useQ.failedFirst ||
        statsQ.failedFirst ||
        (booksQ?.failedFirst ?? false);

    return DashPageScope(
      branch: true,
      dates: true,
      child: DashListPage(
        title: title,
        description: t('rewards.overview.subtitle'),
        more: rewardsActs(ref),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.xl,
          children: [
            if (failed)
              DashErrorState(
                key: const ValueKey('rewards-overview-failed'),
                retryLabel: t('common.retry'),
                retrying:
                    useQ.isLoading ||
                    statsQ.isLoading ||
                    (booksQ?.isLoading ?? false),
                onRetry: () {
                  if (useQ.failedFirst) ref.invalidate(behaviorProvider(range));
                  if (statsQ.failedFirst) ref.invalidate(statsProvider(range));
                  if (booksQ?.failedFirst ?? false) {
                    ref.invalidate(analyticsProvider(range));
                  }
                },
              )
            else
              DashFigures(
                items: rewardsFigures(
                  t,
                  ref.watch(formatProvider),
                  mode: mode,
                  use: use,
                  books: booksQ?.value,
                  withBooks: books,
                  joined: narrowed ? stats?.newMembers : null,
                  loading:
                      useQ.awaitingFirst ||
                      statsQ.awaitingFirst ||
                      (booksQ?.awaitingFirst ?? false),
                ),
              ),
            // The strip above says a failure, with Retry.
            if (!statsQ.failedFirst)
              _Daily(
                days: stats?.daily ?? const [],
                loading: statsQ.awaitingFirst,
                mode: mode,
                everyBranch: !narrowed,
              ),
            _Grid([
              if (use != null || stats != null || useQ.awaitingFirst)
                _HowUsed(
                  use: use,
                  stats: stats,
                  owed: booksQ?.value?.liability,
                  loading: useQ.awaitingFirst || statsQ.awaitingFirst,
                  branch: range.branchId != null,
                ),
              if (stats != null && stats.perTrack.length > 1)
                _PerTrack(rows: stats.perTrack, everyBranch: !narrowed),
              if (booksQ != null && !booksQ.failedFirst)
                _TopRewards(books: booksQ.value),
              _Campaigns(range: range),
              const _Messages(),
            ]),
            _Owed(range: range),
          ],
        ),
      ),
    );
  }
}

/// The one strip: three figures about members, three about rewards (the
/// books, for whoever may read them).
List<DashLedgerItem> rewardsFigures(
  Translator t,
  DashFormat f, {
  required String mode,
  required LoyaltyBehavior? use,
  required LoyaltyAnalytics? books,
  required bool withBooks,
  required int? joined,
  required bool loading,
}) {
  DashLedgerItem count(
    String key,
    String label,
    String icon,
    int value,
    String hint,
  ) => DashLedgerItem(
    key: key,
    label: label,
    icon: icon,
    value: value,
    format: DashStatFormat.number,
    loading: loading,
    hint: hint,
  );
  final repeat = use?.repeatMembers ?? 0;
  final owed = books?.liability.valuedMinor;
  return [
    count(
      'members',
      t('rewards.overview.members'),
      'users',
      use?.totalMembers ?? 0,
      // Absent when they can't be told for the picked branch.
      joined == null
          ? t('rewards.overview.everyBranch')
          : t('rewards.overview.membersHint', args: {'n': f.fmtNumber(joined)}),
    ),
    count(
      'active',
      t('rewards.overview.active'),
      'user-plus',
      use?.activeMembers ?? 0,
      t(
        'rewards.overview.activeHint',
        args: {'share': f.fmtPercent(use?.activeMemberRate ?? 0)},
      ),
    ),
    DashLedgerItem(
      key: 'repeat',
      label: t('rewards.overview.cameBack'),
      icon: 'rotate-ccw',
      valueText: f.fmtPercent(use?.repeatVisitRate ?? 0),
      loading: loading,
      hint: t(
        'rewards.overview.cameBackHint',
        args: {
          'n': f.fmtNumber(repeat),
          'total': f.fmtNumber(repeat + (use?.oneTimeMembers ?? 0)),
        },
      ),
    ),
    if (withBooks) ...[
      count(
        'earned',
        _earnedLabel(t, mode),
        'stamp',
        books?.earnedPoints ?? 0,
        t('rewards.overview.earnedHint'),
      ),
      count(
        'taken',
        t('rewards.overview.redemptions'),
        'gift',
        books?.redemptions ?? 0,
        t(
          'rewards.overview.takenHint',
          args: {'value': f.fmtMoney(books?.redeemedValueMinor ?? 0)},
        ),
      ),
      DashLedgerItem(
        key: 'owed',
        label: t('rewards.overview.owed'),
        icon: 'hand-coins',
        value: owed,
        valueText: owed == null ? '—' : null,
        format: owed == null ? null : DashStatFormat.money,
        loading: loading,
        hint: t('rewards.overview.owedHint'),
      ),
    ],
  ];
}

String _earnedLabel(Translator t, String mode) => t(
  mode == 'points'
      ? 'rewards.overview.earnedPoints'
      : 'rewards.overview.earnedStamps',
);

/// Two up from 1024; a last one alone takes the row.
class _Grid extends StatelessWidget {
  const _Grid(this.cards);

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    final two = MediaQuery.sizeOf(context).width >= DashBreakpoints.lg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        for (var i = 0; i < cards.length; i += two ? 2 : 1)
          if (two && i + 1 < cards.length)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.xl,
              children: [
                Expanded(child: cards[i]),
                Expanded(child: cards[i + 1]),
              ],
            )
          else
            cards[i],
      ],
    );
  }
}

/// A titled card; [everyBranch] says it cannot narrow to the picked one.
class _Block extends ConsumerWidget {
  const _Block({
    required this.title,
    required this.child,
    this.everyBranch = false,
    this.link,
    super.key,
  });

  final String title;
  final Widget child;
  final bool everyBranch;

  /// Its page: words, and what opening it does.
  final (String, VoidCallback)? link;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DashChartCard(
    title: title,
    actions: [
      if (everyBranch)
        DashStatusPill(
          small: true,
          label: ref.watch(tProvider)('rewards.overview.everyBranch'),
        ),
      if (link case (final words, final open)?)
        DashButton(
          label: words,
          variant: DashButtonVariant.link,
          size: DashButtonSize.compact,
          onPressed: open,
        ),
    ],
    child: child,
  );
}

TextStyle _quiet(BuildContext context) =>
    DashType.small.copyWith(color: context.madarColors.textSecondary);

/// [rows] with hairlines between them.
Widget _ruled(BuildContext context, List<Widget> rows) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    for (final (i, r) in rows.indexed) ...[
      if (i > 0)
        Divider(height: 1, thickness: 1, color: context.madarColors.hairline),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: r,
      ),
    ],
  ],
);

/// A name over its words, and a figure at the end.
class _Line extends StatelessWidget {
  const _Line(this.name, this.hint, this.figure, {super.key});

  final String name;
  final String hint;
  final String figure;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Row(
      spacing: Space.lg,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(hint, style: _quiet(context)),
            ],
          ),
        ),
        Text(
          dashFigure(figure),
          style: DashType.mono.copyWith(color: c.textPrimary),
        ),
      ],
    );
  }
}

/// A name, its words at the end, and a bar under them.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.name,
    required this.end,
    required this.value,
    required this.max,
    this.foot,
  });

  final String name;
  final String end;
  final double value;
  final double max;
  final String? foot;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.xs,
    children: [
      Row(
        spacing: Space.lg,
        children: [
          Expanded(
            child: Text(
              name,
              style: DashType.bodyMedium.copyWith(
                color: context.madarColors.textPrimary,
              ),
            ),
          ),
          Text(end, style: _quiet(context)),
        ],
      ),
      DashProgressBar(value: value, max: max, semanticLabel: name),
      if (foot case final words?) Text(words, style: _quiet(context)),
    ],
  );
}

class _Daily extends ConsumerStatefulWidget {
  const _Daily({
    required this.days,
    required this.loading,
    required this.mode,
    required this.everyBranch,
  });

  final List<StatsDay> days;
  final bool loading;
  final String mode;
  final bool everyBranch;

  @override
  ConsumerState<_Daily> createState() => _DailyState();
}

enum _Metric { newMembers, active, earned, redemptions }

class _DailyState extends ConsumerState<_Daily> {
  _Metric _metric = _Metric.newMembers;

  int _of(StatsDay d) => switch (_metric) {
    _Metric.newMembers => d.newMembers,
    _Metric.active => d.active,
    _Metric.earned => d.earned,
    _Metric.redemptions => d.redemptions,
  };

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final days = widget.days;
    String label(_Metric m) => switch (m) {
      _Metric.newMembers => t('rewards.overview.dailyNew'),
      _Metric.active => t('rewards.overview.dailyActive'),
      _Metric.earned => _earnedLabel(t, widget.mode),
      _Metric.redemptions => t('rewards.overview.redemptions'),
    };
    final empty = days.every(
      (d) => d.newMembers + d.earned + d.redemptions + d.active == 0,
    );
    return DashChartCard(
      key: const ValueKey('rewards-daily'),
      title: t('rewards.overview.daily'),
      description: widget.everyBranch
          ? '${label(_metric)} · ${t('rewards.overview.everyBranch')}'
          : label(_metric),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DashSegmentedControl<_Metric>(
              key: const ValueKey('rewards-daily-metric'),
              semanticLabel: t('rewards.overview.daily'),
              value: _metric,
              onChanged: (m) => setState(() => _metric = m),
              options: [
                for (final m in _Metric.values)
                  DashOption(value: m, label: label(m)),
              ],
            ),
          ),
          if (widget.loading)
            const DashSkeleton(height: _chart)
          else if (empty)
            DashEmptyState(
              framed: false,
              title: t('rewards.overview.noActivity'),
            )
          else
            DashBarChart(
              ltr: true,
              height: _chart,
              allowDecimals: false,
              labels: [for (final d in days) f.fmtDate(d.date)],
              series: [
                DashSeries(
                  label: label(_metric),
                  values: [for (final d in days) _of(d).toDouble()],
                ),
              ],
              formatY: f.fmtNumberCompact,
              formatValue: f.fmtNumber,
            ),
        ],
      ),
    );
  }
}

/// The rates of who uses the card, and the two about the card itself.
class _HowUsed extends ConsumerWidget {
  const _HowUsed({
    required this.use,
    required this.stats,
    required this.owed,
    required this.loading,
    required this.branch,
  });

  final LoyaltyBehavior? use;
  final RewardsStats? stats;
  final PointsLiability? owed;
  final bool loading;
  final bool branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (loading) return const DashSkeleton(height: _chart);
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final all = branch ? ' · ${t('rewards.overview.everyBranch')}' : '';
    final (u, s, o) = (use, stats, owed);
    return _Block(
      key: const ValueKey('rewards-how-used'),
      title: t('rewards.overview.howUsed'),
      child: _ruled(context, [
        if (u != null) ...[
          _Line(
            t('rewards.overview.newShare'),
            t(
              'rewards.overview.newShareHint',
              args: {
                'new': f.fmtNumber(u.newMembersActive),
                'active': f.fmtNumber(u.activeMembers),
              },
            ),
            f.fmtPercent(u.newMemberShare),
          ),
          _Line(
            t('rewards.overview.spentShare'),
            t('rewards.overview.spentShareHint'),
            f.fmtPercent(u.redemptionRatio),
          ),
          _Line(
            t('rewards.overview.everTook'),
            t(
                  'rewards.overview.everTookHint',
                  args: {'n': f.fmtNumber(u.membersEverRedeemed)},
                ) +
                all,
            f.fmtPercent(u.redemptionRate),
          ),
        ],
        if (o != null)
          _Line(
            t(
              o.currency == 'points'
                  ? 'rewards.overview.heldPoints'
                  : 'rewards.overview.heldStamps',
            ),
            t(
                  'rewards.overview.heldHint',
                  args: {'n': f.fmtNumber(o.membersWithBalance)},
                ) +
                all,
            f.fmtNumber(
              o.currency == 'points'
                  ? o.outstandingPoints
                  : o.outstandingVisits,
            ),
          ),
        if (s != null) ...[
          _Line(
            t('rewards.overview.inWallet'),
            t(
                  'rewards.overview.inWalletHint',
                  args: {'n': f.fmtNumber(s.membersWithCard)},
                ) +
                all,
            f.fmtPercent(
              s.membersTotal > 0 ? s.membersWithCard / s.membersTotal : 0,
            ),
          ),
          _Line(
            t('rewards.overview.messages'),
            t(
                  'rewards.overview.messagesHint',
                  args: {'n': f.fmtNumber(s.messagesSeen)},
                ) +
                all,
            f.fmtNumber(s.messagesSent),
          ),
        ],
      ]),
    );
  }
}

class _PerTrack extends ConsumerWidget {
  const _PerTrack({required this.rows, required this.everyBranch});

  final List<StatsTrack> rows;
  final bool everyBranch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    // The names need the programme; "Track 2" without it.
    final names =
        ref.watch(loyaltyAccessProvider.select((a) => a.canReadProgram))
        ? ref.watch(loyaltyTracksProvider).value
        : null;
    final most = rows.fold<int>(1, (m, r) => r.earned > m ? r.earned : m);
    return _Block(
      key: const ValueKey('rewards-per-track'),
      title: t('rewards.overview.perTrack'),
      everyBranch: everyBranch,
      child: Column(
        spacing: Space.md,
        children: [
          for (final r in rows)
            _Bar(
              name: trackName(t, names, r.position),
              end: t(
                'rewards.overview.trackFigures',
                args: {
                  'earned':
                      '${f.fmtNumber(r.earned)} '
                      '${loyaltyUnit(t, 'visits', r.earned)}',
                  'taken': f.fmtNumber(r.redemptions),
                },
              ),
              value: r.earned.toDouble(),
              max: most.toDouble(),
            ),
        ],
      ),
    );
  }
}

class _TopRewards extends ConsumerWidget {
  const _TopRewards({required this.books});

  /// Null while it loads.
  final LoyaltyAnalytics? books;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = books;
    if (b == null) return const DashSkeleton(height: _chart);
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    return _Block(
      key: const ValueKey('rewards-top'),
      title: t('rewards.overview.topRewards'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          if (b.topRewards.isEmpty)
            Text(t('rewards.overview.noRewards'), style: _quiet(context))
          else
            _ruled(context, [
              for (final r in b.topRewards)
                _Line(
                  key: ValueKey('top-reward-${r.menuItemId}'),
                  r.name,
                  t(
                    'rewards.overview.topRewardsTimes',
                    args: {
                      'taken': f.fmtNumber(r.redemptions),
                      'units': f.fmtNumber(r.units),
                    },
                  ),
                  f.fmtMoney(r.valueMinor),
                ),
            ]),
          if (b.refusedRedemptions > 0)
            Text(
              t(
                'rewards.overview.refused',
                args: {'n': f.fmtNumber(b.refusedRedemptions)},
              ),
              style: _quiet(context),
            ),
        ],
      ),
    );
  }
}

/// A card's body through its read: loading, failed with Retry, then [child].
Widget _through<T>(
  WidgetRef ref,
  AsyncValue<T> q,
  VoidCallback retry,
  double height,
  Widget Function(T data) child,
) => q.failedFirst
    ? DashErrorState(
        framed: false,
        retryLabel: ref.watch(tProvider)('common.retry'),
        retrying: q.isLoading,
        onRetry: retry,
      )
    : q.value == null
    ? DashSkeleton(height: height)
    : child(q.value as T);

class _Campaigns extends ConsumerWidget {
  const _Campaigns({required this.range});

  final RewardsRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final q = ref.watch(campaignsProvider(range));
    return _Block(
      key: const ValueKey('rewards-campaigns'),
      title: t('rewards.overview.campaigns'),
      everyBranch: range.branchId != null,
      link: (
        t('rewards.overview.campaignsEdit'),
        () => context.go('/rewards/automations'),
      ),
      child: _through(
        ref,
        q,
        () => ref.invalidate(campaignsProvider(range)),
        96,
        (data) => data.campaigns.every((r) => r.sent == 0)
            ? Text(t('rewards.overview.noCampaigns'), style: _quiet(context))
            : Column(
                spacing: Space.md,
                children: [
                  for (final r in data.campaigns)
                    _Bar(
                      name: t(
                        r.campaign == 'birthday'
                            ? 'rewards.overview.birthday'
                            : 'rewards.overview.winback',
                      ),
                      end: dashFigure(f.fmtPercent(r.returnRate)),
                      value: r.returnRate,
                      max: 1,
                      foot: t(
                        'rewards.overview.campaignHint',
                        args: {
                          'returned': f.fmtNumber(r.returnedWithin30d),
                          'sent': f.fmtNumber(r.sent),
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _Messages extends ConsumerWidget {
  const _Messages();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final q = ref.watch(recentMessagesProvider);
    return _Block(
      key: const ValueKey('rewards-messages'),
      title: t('rewards.overview.recentMessages'),
      // Messages are written in Rewards by Madar.
      link: (
        t('rewards.overview.allMessages'),
        () => openRewardsApp(ref, '/notifications'),
      ),
      child: _through(
        ref,
        q,
        () => ref.invalidate(recentMessagesProvider),
        96,
        (data) => data.items.isEmpty
            ? Text(t('rewards.overview.noMessages'), style: _quiet(context))
            : _ruled(context, [
                for (final b in data.items)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.xs,
                    children: [
                      Row(
                        spacing: Space.md,
                        children: [
                          Expanded(
                            child: MadarClippedText(
                              b.lineEn.isEmpty ? b.lineAr : b.lineEn,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textDirection: dashTextDirectionOf(
                                b.lineEn.isEmpty ? b.lineAr : b.lineEn,
                              ),
                              style: DashType.body.copyWith(
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          DashStatusPill(
                            small: true,
                            label: _statusWord(t, b.status),
                            tone: switch (b.status) {
                              'sent' => DashTone.success,
                              'cancelled' => DashTone.neutral,
                              _ => DashTone.info,
                            },
                          ),
                        ],
                      ),
                      Text(
                        '${f.fmtDateTime(b.startedAt ?? b.scheduledFor)} · '
                        '${t('rewards.overview.messageFigures', args: {'sent': f.fmtNumber(b.sent), 'seen': f.fmtNumber(b.seen)})}',
                        style: _quiet(context),
                      ),
                    ],
                  ),
              ]),
      ),
    );
  }

  static String _statusWord(Translator t, String status) {
    final key = 'rewards.overview.status.$status';
    return t.exists(key) ? t(key) : status;
  }
}

/// Week by week, what members were given and didn't spend: whether what is
/// owed grows.
class _Owed extends ConsumerWidget {
  const _Owed({required this.range});

  final RewardsRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final q = ref.watch(owedProvider(range));
    final currency = q.value?.currency ?? 'points';
    return DashChartCard(
      key: const ValueKey('rewards-owed'),
      title: t('rewards.overview.owedTrend'),
      description: t(
        'rewards.overview.owedTrendHint',
        args: {'unit': loyaltyUnit(t, currency)},
      ),
      child: _through(
        ref,
        q,
        () => ref.invalidate(owedProvider(range)),
        _chart,
        (data) => data.points.isEmpty
            ? DashEmptyState(
                framed: false,
                title: t('rewards.overview.noActivity'),
              )
            : DashBarChart(
                ltr: true,
                height: _chart,
                allowDecimals: false,
                labels: [for (final p in data.points) f.fmtDate(p.week)],
                series: [
                  DashSeries(
                    label: t('rewards.overview.owedWeekly'),
                    values: [
                      for (final p in data.points) p.outstanding.toDouble(),
                    ],
                  ),
                ],
                formatY: f.fmtNumberCompact,
                formatValue: f.fmtNumber,
              ),
      ),
    );
  }
}
