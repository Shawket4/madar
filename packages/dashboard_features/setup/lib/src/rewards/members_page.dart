/// Rewards › Members: everyone on the card, searched, sorted and paged by the
/// server (`POST /loyalty/members/query`). A row opens the customer's one page
/// on their card. The segment builder (who a message goes to) is Rewards by
/// Madar's.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'rewards_data.dart';
import 'rewards_page.dart';

typedef MembersKey = ({
  String q,
  String sort,
  bool ascending,
  int page,
  int size,
});

/// `POST /loyalty/members/query` is a read: keyed on its body.
final membersProvider = FutureProvider.autoDispose
    .family<CrmMembersPage, MembersKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(LoyaltyPaths.members));
      return ref
          .watch(apiProvider)
          .loyalty
          .queryLoyaltyMembers(
            body: MembersQueryRequest(
              q: k.q.isEmpty ? null : k.q,
              sort: MemberSort.fromJson(k.sort),
              desc: !k.ascending,
              limit: k.size,
              offset: k.page * k.size,
            ),
          );
    });

/// The customer's page on their card: a member IS a customer.
String memberPage(String id) => '/customers/$id?tab=card';

class RewardsMembersPage extends ConsumerStatefulWidget {
  const RewardsMembersPage({super.key});

  @override
  ConsumerState<RewardsMembersPage> createState() => _RewardsMembersPageState();
}

class _RewardsMembersPageState extends ConsumerState<RewardsMembersPage>
    with DashRememberedState {
  static const _sorts = ['joined', 'last_visit', 'balance', 'name'];

  String _q = '';
  String _sort = 'joined';
  bool _ascending = false;
  int _page = 0;

  /// The last page that arrived, shown while the next one loads.
  CrmMembersPage? _previous;

  @override
  String get memoryKey => 'rewards.members';

  @override
  Map<String, Object?> get rememberedValues => {
    'q': _q,
    'sort': _sort,
    'ascending': _ascending,
    'page': _page,
  };

  @override
  void restoreRemembered(DashMemo m) {
    _q = m.getOr('q', '');
    final sort = m.string('sort');
    _sort = _sorts.contains(sort) ? sort! : 'joined';
    _ascending = m.getOr('ascending', false);
    _page = m.getOr('page', 0);
  }

  /// A new search or order starts at page 1.
  void _reset(VoidCallback change) => setState(() {
    change();
    _page = 0;
  });

  MembersKey _key({int? page}) => (
    q: _q.trim(),
    sort: _sort,
    ascending: _ascending,
    page: page ?? _page,
    size: ref.watch(pageSizeProvider),
  );

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final title = t('nav.rewardsMembers');
    final access = ref.watch(loyaltyAccessProvider);
    final refused = rewardsGate(
      ref,
      title: title,
      canSee: access.canListMembers,
      refusal: 'rewards.members.restricted',
    );
    if (refused != null) return refused;
    final f = ref.watch(formatProvider);
    final key = _key();
    final q = ref.watch(membersProvider(key));
    if (q.value case final page?) _previous = page;
    final page = q.failedFirst ? null : (q.value ?? _previous);
    final tracks = access.canReadProgram
        ? ref.watch(loyaltyTracksProvider).value
        : null;

    return DashPageScope(
      // A member belongs to the shop: no branch, no dates.
      branch: false,
      dates: false,
      child: DashListPage(
        title: title,
        description: t('rewards.members.subtitle'),
        more: rewardsActs(ref),
        search: DashSearch(
          value: _q,
          onChange: (v) => _reset(() => _q = v),
          placeholder: t('rewards.members.search'),
        ),
        filters: [
          DashSelect<String>(
            key: const ValueKey('members-sort'),
            expand: false,
            minWidth: 144,
            semanticLabel: t('rewards.members.sortBy'),
            value: _sort,
            onChanged: (v) => _reset(() => _sort = v),
            options: [
              for (final s in _sorts)
                DashOption(
                  value: s,
                  label: t(switch (s) {
                    'last_visit' => 'rewards.members.sortLastVisit',
                    'balance' => 'rewards.members.sortBalance',
                    'name' => 'rewards.members.sortName',
                    _ => 'rewards.members.sortJoined',
                  }),
                ),
            ],
          ),
          DashIconButton(
            key: const ValueKey('members-direction'),
            icon: _ascending
                ? 'arrow-up-narrow-wide'
                : 'arrow-down-wide-narrow',
            variant: DashButtonVariant.outline,
            semanticLabel: t(
              _ascending
                  ? 'rewards.members.ascending'
                  : 'rewards.members.descending',
            ),
            onPressed: () => _reset(() => _ascending = !_ascending),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.md,
          children: [
            if (page != null)
              Text(
                t(
                  'rewards.members.count',
                  args: {'n': f.fmtNumber(page.total)},
                ),
                style: DashType.body.copyWith(
                  color: context.madarColors.textSecondary,
                ),
              ),
            DashDataTable<CrmMember>(
              key: const ValueKey('rewards-members'),
              hideViewOptions: true,
              rows: page?.rows ?? const [],
              rowKey: (r) => r.id,
              loading: page == null && !q.failedFirst,
              errorMessage: q.failedFirst ? errorMessage(q.error, t) : null,
              retrying: q.isLoading,
              onRetry: () => ref.invalidate(membersProvider(key)),
              onRowTap: (r) {
                ref.dashOpenedFrom(context, memberPage(r.id));
                context.go(memberPage(r.id));
              },
              rowTo: (r) => memberPage(r.id),
              rowSemanticLabel: (r) => r.name,
              pageIndex: _page,
              total: page?.total,
              onPageChanged: (p) => setState(() => _page = p),
              onPageIntent: (p) => ref.warm(membersProvider(_key(page: p))),
              empty: _q.isEmpty
                  ? DashEmptyState(
                      icon: 'users',
                      title: t('rewards.members.none'),
                      description: t('rewards.members.noneHint'),
                    )
                  : DashEmptyState(
                      icon: 'users',
                      title: t('rewards.members.noMatch'),
                      description: t('rewards.members.noMatchHint'),
                    ),
              columns: _columns(t, f, tracks),
            ),
          ],
        ),
      ),
    );
  }

  List<DashColumn<CrmMember>> _columns(
    Translator t,
    DashFormat f,
    TracksView? tracks,
  ) {
    final c = context.madarColors;
    final mode = tracks?.mode ?? 'visits';
    int ready(CrmMember r) =>
        r.tracks?.fold<int>(0, (s, x) => s + x.rewardsReady) ?? r.rewardsReady;
    bool many(CrmMember r) => (r.tracks?.length ?? 0) > 1;
    String balance(CrmMember r) =>
        '${f.fmtNumber(r.balance)} '
        '${heldUnit(t, mode, tracks?.stampUnit, r.balance)}';
    return [
      DashColumn(
        id: 'name',
        label: t('rewards.members.colName'),
        phone: DashPhoneRole.title,
        flex: 2,
        minWidth: 180,
        text: (r) => r.name,
        cell: (context, r) => Wrap(
          spacing: Space.sm,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              r.name,
              textDirection: dashTextDirectionOf(r.name),
              style: DashType.bodyMedium.copyWith(color: c.textPrimary),
            ),
            if (r.marketingOptOut)
              DashStatusPill(
                small: true,
                icon: 'bell-off',
                label: t('rewards.members.optedOut'),
              ),
          ],
        ),
      ),
      DashColumn(
        id: 'phone',
        label: t('rewards.members.colPhone'),
        minWidth: 164,
        text: (r) => formatPhoneDisplay(r.phone),
        cell: (context, r) => Text(
          formatPhoneDisplay(r.phone),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          softWrap: false,
          style: DashType.mono.copyWith(color: c.textPrimary),
        ),
      ),
      DashColumn(
        id: 'balance',
        label: t('rewards.members.colBalance'),
        minWidth: 160,
        flex: 2,
        text: balance,
        cell: (context, r) => many(r)
            ? Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final tr in r.tracks!)
                    DashStatusPill(
                      small: true,
                      tone: tr.rewardsReady > 0
                          ? DashTone.success
                          : DashTone.neutral,
                      label:
                          '${trackName(t, tracks, tr.position)} '
                          '${ltr('${tr.progressToNext}/${tr.size}')}',
                    ),
                ],
              )
            : Text(
                balance(r),
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
      ),
      DashColumn(
        id: 'rewards',
        label: t('rewards.members.colRewards'),
        numeric: true,
        minWidth: 112,
        text: (r) => ready(r) > 0 ? f.fmtNumber(ready(r)) : '—',
        cell: (context, r) => ready(r) > 0
            ? DashStatusPill(
                small: true,
                tone: DashTone.success,
                label: f.fmtNumber(ready(r)),
              )
            : Text('—', style: DashType.body.copyWith(color: c.textSecondary)),
      ),
      DashColumn(
        id: 'last_visit',
        label: t('rewards.members.colLastVisit'),
        minWidth: 120,
        text: (r) => f.fmtDate(r.lastVisitAt),
      ),
      DashColumn(
        id: 'joined',
        label: t('rewards.members.colJoined'),
        minWidth: 120,
        text: (r) => f.fmtDate(r.enrolledAt),
      ),
      DashColumn(
        id: 'wallet',
        label: t('rewards.members.colWallet'),
        minWidth: 136,
        text: (r) => [
          if (r.appleDevices > 0)
            t('rewards.members.apple', args: {'n': r.appleDevices}),
          if (r.googleCard) t('rewards.members.google'),
          if (r.appleDevices == 0 && !r.googleCard) t('rewards.members.noCard'),
        ].join(' · '),
      ),
    ];
  }
}
