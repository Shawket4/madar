/// A customer's loyalty card inside the customer sheet (the web's
/// `features/loyalty/admin/members/member-section.tsx`, SELL-CUS-041 …
/// 043): what they hold, the actions (adjust, wallet, leave) and the ledger —
/// every movement with its branch, its order and its reason, a row a later
/// reversal undoes struck through.
library;

import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/sheets.dart' show warmOrderSheet;
import 'adjust_dialog.dart';
import 'customers_data.dart';
import 'google_object_dialog.dart';
import 'leave_dialog.dart';
import 'member_card.dart';
import 'people_widgets.dart';

class MemberSection extends ConsumerWidget {
  const MemberSection({
    required this.detail,
    required this.onOpenOrder,
    required this.onForgotten,
    this.branchId,
    super.key,
  });

  final MemberDetail detail;

  /// The branch an adjustment defaults to (the top bar's).
  final String? branchId;
  final ValueChanged<String> onOpenOrder;

  /// They left the programme. The customer stays; whoever shows only the
  /// card has nothing left to show.
  final VoidCallback onForgotten;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final access = ref.watch(peopleAccessProvider);
    final member = detail.member;
    final canAdjust = access.canAdjust;
    final canForget = access.canForget;
    final canInspect = access.canInspectWallet;
    final branches = canAdjust
        ? ref.watch(branchesProvider).value ?? const <Branch>[]
        : const <Branch>[];
    final active = [
      for (final b in branches)
        if (b.isActive && isSelling(b)) b,
    ];
    // What track 1 counts: the word under each balance.
    final unit = watchStampUnit(ref);
    final tracks = tracksOf(member);
    final multi = tracks.length > 1;
    String name(int position) => trackName(
      t,
      tracks.where((x) => x.position == position).firstOrNull,
      position,
    );
    final mainUnit = unit ?? (member.mode == 'points' ? 'points' : 'order');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (canAdjust || canForget || canInspect)
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              if (canAdjust)
                DashButton(
                  label: t('loyalty.adjustTitle'),
                  icon: 'sliders-horizontal',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => showAdjustDialog(
                    context,
                    member: member,
                    branches: active,
                    defaultBranchId: branchId,
                    unit: unit,
                    tracks: multi
                        ? [
                            for (final x in tracks)
                              (
                                position: x.position,
                                name: name(x.position),
                                balance: x.balance,
                              ),
                          ]
                        : const [],
                  ),
                ),
              if (canInspect)
                DashButton(
                  label: t('loyalty.googleObject'),
                  icon: 'wallet',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () => showGoogleObjectDialog(
                    context,
                    memberId: member.id,
                    memberName: member.name,
                  ),
                ),
              if (canForget)
                DashButton(
                  label: t('loyalty.leave.action'),
                  icon: 'user-minus',
                  variant: DashButtonVariant.outline,
                  size: DashButtonSize.compact,
                  onPressed: () async {
                    final left = await showLeaveProgrammeDialog(
                      context,
                      member: member,
                    );
                    if (left) onForgotten();
                  },
                ),
            ],
          ),
        Semantics(
          container: true,
          label: t('rewards.member.cardSection'),
          child: LayoutBuilder(
            builder: (context, box) {
              final two = multi && box.maxWidth >= DashBreakpoints.sm;
              final w = two ? (box.maxWidth - Space.md) / 2 : box.maxWidth;
              return Wrap(
                spacing: Space.md,
                runSpacing: Space.md,
                children: [
                  for (final x in tracks)
                    SizedBox(
                      width: w,
                      child: TrackStand(
                        key: ValueKey('member-track-${x.position}'),
                        track: x,
                        name: name(x.position),
                        mode: x.position == 1 ? member.mode : 'visits',
                        unit: x.position == 1 ? mainUnit : 'stamp',
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        MemberSince(member: member, unit: unit),
        MemberWalletCard(memberId: member.id),
        DashSectionHeader(title: t('rewards.member.ledger')),
        LedgerTable(
          entries: detail.ledger,
          onOpenOrder: onOpenOrder,
          unit: unit,
          trackName: multi ? name : null,
        ),
        if (detail.ledger.length >= ledgerShownMax)
          Text(
            t('loyalty.ledgerTruncated'),
            style: DashType.small.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
      ],
    );
  }
}

DashTone _toneOf(LedgerTone t) => switch (t) {
  LedgerTone.earn => DashTone.success,
  LedgerTone.spend => DashTone.accent,
  LedgerTone.reversal => DashTone.danger,
  LedgerTone.gift => DashTone.warning,
  LedgerTone.manual => DashTone.neutral,
};

/// The card's history, newest first as the server sends it.
class LedgerTable extends ConsumerWidget {
  const LedgerTable({
    required this.entries,
    required this.onOpenOrder,
    this.unit,
    this.trackName,
    super.key,
  });

  final List<LedgerEntry> entries;
  final ValueChanged<String> onOpenOrder;

  /// The card's unit word (`stamp_unit`) for track-1 rows; tracks 2–4 count
  /// stamps. Absent: by currency.
  final String? unit;

  /// Several stamp tracks: the name of the track a row moved.
  final String Function(int position)? trackName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final fmt = ref.watch(formatProvider);
    final c = context.madarColors;
    final undone = reversedIds(entries);
    final muted = DashType.small.copyWith(color: c.textSecondary);

    Widget what(LedgerEntry e) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        Wrap(
          spacing: Space.xs + DashMetrics.hair,
          runSpacing: Space.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DashStatusPill(
              label: ledgerLabel(e, t),
              tone: _toneOf(ledgerTone(e)),
              small: true,
            ),
            if (trackName != null && e.track != null)
              DashStatusPill(
                label: trackName!(e.track!),
                tone: DashTone.info,
                small: true,
              ),
            if (undone.contains(e.id))
              Text(t('loyalty.ledgerUndone'), style: muted),
          ],
        ),
        Text(ledgerActor(e, t), style: muted),
        if (e.rewardName case final r? when r.isNotEmpty)
          Text(r, style: DashType.small.copyWith(color: c.textPrimary)),
        if (e.note case final n? when n.isNotEmpty)
          Text('“$n”', textDirection: dashTextDirectionOf(n), style: muted),
      ],
    );

    Widget amount(LedgerEntry e) {
      final isUndone = undone.contains(e.id);
      return Text.rich(
        TextSpan(
          children: [
            // Only the signed number is isolated left-to-right
            // (`<span dir="ltr">`); the unit follows in the reader's
            // direction, so "+1 طلب" reads right in Arabic.
            TextSpan(
              text: MadarFormat.ltr(signedAmount(e.points)),
              style: DashType.mono.copyWith(
                fontSize: 14,
                color: isUndone ? c.textSecondary : c.textPrimary,
                decoration: isUndone ? TextDecoration.lineThrough : null,
              ),
            ),
            const TextSpan(text: ' '),
            TextSpan(
              text: e.track != null
                  ? heldUnit(t, 'stamp', e.points.abs())
                  : unit != null && e.currency == 'visits'
                  ? heldUnit(t, unit!, e.points.abs())
                  : loyaltyUnit(t, e.currency, e.points.abs()),
              style: muted.copyWith(
                decoration: isUndone ? TextDecoration.lineThrough : null,
              ),
            ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
      );
    }

    Widget where(LedgerEntry e) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          e.branchName ?? '—',
          style: DashType.small.copyWith(color: c.textPrimary),
        ),
        if (e.orderId case final id?)
          LinkText(
            label: t('loyalty.viewOrder'),
            icon: 'receipt',
            small: true,
            onTap: () => onOpenOrder(id),
            onIntent: () => warmOrderSheet(ref, id),
          ),
      ],
    );

    return DashDataTable<LedgerEntry>(
      key: const ValueKey('member-ledger'),
      rows: entries,
      rowKey: (e) => e.id,
      hideViewOptions: true,
      empty: DashEmptyState(
        title: t('loyalty.noLedger'),
        description: t('loyalty.noLedgerHint'),
      ),
      columns: [
        DashColumn(
          id: 'when',
          label: t('loyalty.ledgerWhen'),
          sortable: false,
          minWidth: 150,
          text: (e) => fmt.fmtDateTime(e.createdAt),
          cell: (context, e) =>
              Text(dashFigure(fmt.fmtDateTime(e.createdAt)), style: muted),
        ),
        DashColumn(
          id: 'what',
          label: t('loyalty.ledgerWhat'),
          sortable: false,
          phone: DashPhoneRole.title,
          flex: 3,
          minWidth: 220,
          text: (e) => ledgerLabel(e, t),
          cell: (context, e) => what(e),
        ),
        DashColumn(
          id: 'amount',
          label: t('loyalty.ledgerAmount'),
          sortable: false,
          numeric: true,
          minWidth: 120,
          text: (e) => signedAmount(e.points),
          cell: (context, e) => amount(e),
        ),
        DashColumn(
          id: 'where',
          label: t('loyalty.ledgerWhere'),
          sortable: false,
          minWidth: 150,
          text: (e) => e.branchName ?? '—',
          cell: (context, e) => where(e),
        ),
      ],
    );
  }
}
