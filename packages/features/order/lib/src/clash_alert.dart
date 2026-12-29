// A booked table that is not free for its guest.
//
// The core says which bookings and what can be done, best first
// (`madar_stay::alert` and `choices`, on the floor view): a quarter hour
// before the booking, and louder once the guest is here. This file says it on
// whatever screen is in front and sends what staff pick. It moves nobody by
// itself, and "Wait" is always an answer.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/tables_screen.dart';
import 'package:feature_order/src/walk_in_warning.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Around the shell's screens: looks at the room once a minute and says a new
/// clash over whichever screen is in front, once, once more when the guest is
/// here, and again for another table.
class ClashWatch extends ConsumerStatefulWidget {
  const ClashWatch({required this.child, this.on = true, super.key});

  /// Whether this person has a floor to watch.
  final bool on;

  final Widget child;

  @override
  ConsumerState<ClashWatch> createState() => _ClashWatchState();
}

class _ClashWatchState extends ConsumerState<ClashWatch> {
  Timer? _clock;
  final Set<String> _said = {};

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(ClashWatch old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _watch();
  }

  void _watch() {
    _clock?.cancel();
    if (!widget.on) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    _clock = Timer.periodic(const Duration(seconds: 60), (_) => _look());
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  /// A read of what this till holds: no network.
  void _look() {
    if (!mounted) return;
    unawaited(ref.read(orderProvider.notifier).loadFloor());
  }

  void _say(List<ClashAlertView>? clashes) {
    if (!widget.on) return;
    for (final a in clashes ?? const <ClashAlertView>[]) {
      if (a.waiting || !_said.add('${a.bookingId}:${a.tableId}:${a.urgent}')) {
        continue;
      }
      ref
          .read(orderProvider.notifier)
          .showToast(
            a.headline,
            tone: a.urgent ? ChipTone.danger : ChipTone.warning,
            icon: 'calendar',
            actionLabel: ref
                .read(bridgeProvider)
                .tr(key: 'tables.clash_choose'),
            action: () {
              if (mounted) unawaited(answerClash(context, ref, a.bookingId));
            },
            seconds: 12,
          );
      // The loudest is first; the floor lists the rest.
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      orderProvider.select((s) => s.floorLayout?.clashes),
      (_, clashes) => _say(clashes),
    );
    return widget.child;
  }
}

/// The alerts at the top of the floor, for as long as they stand.
class ClashBanners extends ConsumerWidget {
  const ClashBanners({required this.clashes, super.key});

  final List<ClashAlertView> clashes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choose = ref.watch(bridgeProvider).tr(key: 'tables.clash_choose');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.sm,
      children: [
        for (final a in clashes)
          NoticeBanner(
            key: ValueKey('clash.${a.bookingId}'),
            text: '${a.headline} ${a.detail}',
            tone: a.waiting
                ? ChipTone.neutral
                : a.urgent
                ? ChipTone.danger
                : ChipTone.warning,
            icon: 'calendar',
            trailing: BannerActionPill(label: choose),
            onTap: () => unawaited(answerClash(context, ref, a.bookingId)),
          ),
      ],
    );
  }
}

/// Offers the ways out of [bookingId]'s clash, as it stands now, and does what
/// is picked. Nothing when it is over already or the sheet is closed.
Future<void> answerClash(
  BuildContext context,
  WidgetRef ref,
  String bookingId,
) async {
  final bridge = ref.read(bridgeProvider);
  final notifier = ref.read(orderProvider.notifier);
  final s = ref.read(orderProvider);
  final a = s.floorLayout?.clashes
      ?.where((x) => x.bookingId == bookingId)
      .firstOrNull;
  if (a == null) return;
  final booking = s.arrivals.where((b) => b.id == bookingId).firstOrNull;
  final pick = await showMadarSheet<ClashChoiceView>(
    context,
    size: SheetSize.hug,
    maxWidth: Responsive.sheetCompactMaxWidth,
    builder: (sheet) => _ClashBody(
      clash: a,
      booking: booking,
      phoneLabel: bridge.tr(key: 'tables.guest_phone'),
      showGuest: bridge.can(cap: Cap.bookingsRead),
      onPick: (c) => Navigator.of(sheet).maybePop(c),
    ),
  );
  if (pick == null || !context.mounted) return;
  final to = pick.tableId;
  switch (pick.kind) {
    case 'move_party' when to != null:
      await moveParty(context, ref, from: a.tableId, to: to);
    case 'move_booking' when to != null:
      await notifier.giveBookingTable(a, booking, to, pick.tableLabel);
    case 'ask_then_move_booking' when to != null:
      final yes = await showMadarConfirm(
        context,
        title: bridge
            .tr(key: 'tables.clash_asked')
            .replaceAll('{name}', a.guestName)
            .replaceAll('{table}', pick.tableLabel ?? ''),
        confirmLabel: bridge
            .tr(key: 'tables.clash_give')
            .replaceAll('{table}', pick.tableLabel ?? ''),
        cancelLabel: bridge.tr(key: 'common.cancel'),
      );
      if (yes) await notifier.giveBookingTable(a, booking, to, pick.tableLabel);
    default:
      await notifier.waitForTable(bookingId);
  }
}

class _ClashBody extends StatelessWidget {
  const _ClashBody({
    required this.clash,
    required this.booking,
    required this.phoneLabel,
    required this.showGuest,
    required this.onPick,
  });

  final ClashAlertView clash;
  final BookingView? booking;
  final String phoneLabel;
  final bool showGuest;
  final ValueChanged<ClashChoiceView> onPick;

  static MadarGlyph _glyph(String kind) => switch (kind) {
    'move_party' => MadarGlyph.move,
    'ask_then_move_booking' => MadarGlyph.phone,
    'wait' => MadarGlyph.clock,
    _ => MadarGlyph.calendar,
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final a = clash;
    final guest =
        showGuest && GuestNote.hasAny(booking?.notes, booking?.guestPhone);
    return SingleChildScrollView(
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            a.headline,
            style: MadarType.title.copyWith(color: colors.textPrimary),
          ),
          Text(
            a.detail,
            style: MadarType.body.copyWith(color: colors.textSecondary),
          ),
          if (a.chosen case final s?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MadarTag(label: s, tone: MadarTone.accent),
            ),
          // The number to ask them on.
          if (guest)
            GuestNote(
              notes: booking?.notes,
              phone: booking?.guestPhone,
              phoneLabel: phoneLabel,
            ),
          for (final (i, c) in a.choices.indexed)
            MadarButton(
              key: ValueKey('clash.${c.kind}'),
              label: c.label,
              glyph: _glyph(c.kind),
              variant: i == 0
                  ? MadarButtonVariant.primary
                  : MadarButtonVariant.secondary,
              onTap: () => onPick(c),
            ),
        ],
      ),
    );
  }
}
