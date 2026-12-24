/// The parts of a member's card (the web's `member-section.tsx`): where each
/// stamp track stands, since when they are a member, and their card in the
/// wallets.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show MemberTrack, MemberView, MemberWallet;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/error_text.dart';
import 'customers_data.dart';

/// Past this a bar says it better than a row of dots.
const int _maxDots = 20;

/// Every track (the server sends them only when there are several); else
/// track 1 from the member's own fields.
List<MemberTrack> tracksOf(MemberView m) {
  final sent = m.tracks;
  if (sent != null && sent.isNotEmpty) return sent;
  return [
    MemberTrack(
      position: 1,
      nameEn: '',
      nameAr: '',
      size: m.nextRewardCost,
      balance: m.balance,
      rewardsReady: m.rewardsReady,
      progressToNext: m.progressToNext,
      pointsToNextReward: m.pointsToNextReward,
      canRedeem: m.canRedeem,
    ),
  ];
}

/// A track's name in the reader's language, else the other one, else "Main
/// card" / "Track 2".
String trackName(Translator t, MemberTrack? track, int position) {
  final ar = track?.nameAr.trim() ?? '';
  final en = track?.nameEn.trim() ?? '';
  final name = t.isRtl ? (ar.isEmpty ? en : ar) : (en.isEmpty ? ar : en);
  if (name.isNotEmpty) return name;
  return position == 1
      ? t('rewards.common.trackOne')
      : t('rewards.common.trackN', args: {'n': position});
}

/// `#RRGGBB`, the shop's own colour; null when it is not one.
Color? _trackColour(String? hex) {
  final h = hex?.replaceFirst('#', '') ?? '';
  final v = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return v == null ? null : Color(0xFF000000 | v);
}

/// Where one track stands: its stamps, what is ready, what is held.
class TrackStand extends ConsumerWidget {
  const TrackStand({
    required this.track,
    required this.name,
    required this.mode,
    required this.unit,
    super.key,
  });

  final MemberTrack track;
  final String name;
  final String mode;
  final String unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final size = track.size < 1 ? 1 : track.size;
    final dots = mode == 'visits' && size <= _maxDots;
    final colour = _trackColour(track.colour) ?? c.accent;
    return DashCard(
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Expanded(
                child: MadarClippedText(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                ),
              ),
              if (track.rewardsReady > 0)
                DashStatusPill(
                  label: t(
                    'rewards.member.rewardsReady',
                    args: {'n': fmt.fmtNumber(track.rewardsReady)},
                  ),
                  tone: DashTone.success,
                  small: true,
                ),
            ],
          ),
          if (dots)
            ExcludeSemantics(
              child: Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (var i = 0; i < size; i++)
                    Container(
                      width: Space.lg,
                      height: Space.lg,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < track.progressToNext ? colour : null,
                        border: i < track.progressToNext
                            ? null
                            : Border.all(color: c.border, width: 2),
                      ),
                    ),
                ],
              ),
            )
          else
            DashProgressBar(
              value: track.progressToNext.toDouble(),
              max: size.toDouble(),
              semanticLabel: name,
            ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: t(
                    'rewards.member.progress',
                    args: {'n': track.progressToNext, 'size': size},
                  ),
                  style: DashType.mono.copyWith(
                    fontSize: 14,
                    color: c.textPrimary,
                  ),
                ),
                TextSpan(
                  text:
                      '  ${t('rewards.member.balanceIs', args: {'balance': fmt.fmtNumber(track.balance), 'unit': heldUnit(t, unit, track.balance)})}',
                  style: DashType.small.copyWith(color: c.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Since when, how much in all, and what is left from the other kind of
/// programme.
class MemberSince extends ConsumerWidget {
  const MemberSince({required this.member, this.unit, super.key});

  final MemberView member;
  final String? unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final m = member;
    final visits = m.mode == 'visits';
    final other = visits ? 'points' : 'visits';
    final otherBalance = visits ? m.pointsBalance : m.visitsBalance;
    final lifetime = visits ? m.lifetimeVisits : m.lifetimePoints;
    return Text(
      [
        t('loyalty.joinedOn', args: {'date': fmt.fmtDate(m.enrolledAt)}),
        t(
          'loyalty.lifetimeOf',
          args: {
            'amount':
                '${fmt.fmtNumber(lifetime)} '
                '${heldLabel(t, m.mode, unit, lifetime)}',
          },
        ),
        if (otherBalance != 0)
          t(
            'loyalty.otherBalance',
            args: {
              'amount':
                  '$otherBalance ${heldLabel(t, other, unit, otherBalance)}',
            },
          ),
      ].join(' · '),
      style: DashType.small.copyWith(color: context.madarColors.textSecondary),
    );
  }
}

/// Their card in Apple and Google Wallet, the birthday gift and the messages
/// they got; for who may list members.
class MemberWalletCard extends ConsumerWidget {
  const MemberWalletCard({required this.memberId, super.key});

  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final may = ref.watch(
      authzStateProvider.select((a) => a.can(Cap.loyaltyMembersList)),
    );
    if (!may) return const SizedBox.shrink();
    final t = ref.watch(tProvider);
    final key = memberWalletProvider(memberId);
    final q = ref.watch(key);
    final w = q.value;
    if (q.failedFirst) {
      return DashErrorState(
        key: const ValueKey('member-wallet-error'),
        title: t('rewards.member.walletFailed'),
        message: sellErrorText(q.error, t),
        onRetry: () => ref.invalidate(key),
        retrying: q.isLoading,
      );
    }
    if (w == null) {
      return const DashSkeleton(
        height: DashMetrics.listRow * 2,
        radius: Radii.card,
      );
    }
    return _Wallet(wallet: w);
  }
}

class _Wallet extends ConsumerWidget {
  const _Wallet({required this.wallet});

  final MemberWallet wallet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final w = wallet;
    final gift = w.birthdayGift;
    final muted = DashType.body.copyWith(color: c.textSecondary);
    final small = DashType.small.copyWith(color: c.textSecondary);
    final facts = [
      (
        t('rewards.member.apple'),
        w.appleDevices > 0
            ? t(
                'rewards.member.appleDevices',
                args: {
                  'n': w.appleDevices,
                  'date': fmt.fmtDate(w.appleRegisteredAt),
                },
              )
            : t('rewards.member.notAdded'),
      ),
      (
        t('rewards.member.google'),
        t(w.googleCard ? 'rewards.member.added' : 'rewards.member.notAdded'),
      ),
      (
        t('rewards.member.passUpdated'),
        w.passUpdatedAt == null
            ? t('rewards.member.never')
            : fmt.fmtDateTime(w.passUpdatedAt),
      ),
      (t('rewards.member.messages'), fmt.fmtNumber(w.messagesReceived)),
      (
        t('rewards.member.birthdayGift'),
        switch (gift?.status) {
          'open' => t(
            'rewards.member.giftOpen',
            // It ends at the midnight after its last day.
            args: {
              'date': fmt.fmtDate(
                gift!.validUntil.subtract(const Duration(milliseconds: 1)),
              ),
            },
          ),
          'claimed' => t('rewards.member.giftClaimed'),
          _ => t('rewards.member.giftNone'),
        },
      ),
    ];
    Widget fact((String, String) f) => Container(
      padding: const EdgeInsets.symmetric(vertical: Space.sm),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Space.md,
        children: [
          Text(f.$1, style: muted),
          Expanded(
            child: Text(
              f.$2,
              textAlign: TextAlign.end,
              style: DashType.body.copyWith(color: c.textPrimary),
            ),
          ),
        ],
      ),
    );
    return DashCard(
      key: const ValueKey('member-wallet'),
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          DashSectionHeader(title: t('rewards.member.wallet')),
          if (w.marketingOptOut)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashStatusPill(
                label: t('rewards.member.optedOut'),
                icon: 'bell-off',
                small: true,
              ),
            ),
          LayoutBuilder(
            builder: (context, box) {
              final two = box.maxWidth >= DashBreakpoints.sm;
              return Wrap(
                spacing: Space.xl,
                children: [
                  for (final f in facts)
                    SizedBox(
                      width: two ? (box.maxWidth - Space.xl) / 2 : box.maxWidth,
                      child: fact(f),
                    ),
                ],
              );
            },
          ),
          if (w.notice case final notice? when notice.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                color: c.muted,
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.xs,
                children: [
                  Text(
                    [
                      t(
                        'rewards.member.notice',
                        args: {'at': fmt.fmtDateTime(w.noticeAt)},
                      ),
                      w.noticeSeenAt == null
                          ? t('rewards.member.noticeUnseen')
                          : t(
                              'rewards.member.noticeSeen',
                              args: {'at': fmt.fmtDateTime(w.noticeSeenAt)},
                            ),
                    ].join(' · '),
                    style: small,
                  ),
                  Text(
                    notice,
                    textDirection: dashTextDirectionOf(notice),
                    style: DashType.body.copyWith(color: c.textPrimary),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
