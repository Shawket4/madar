// A booked guest's own notes and phone, and the warning before a walk-in takes
// a table that is booked soon.
//
// The core decides both: which booking stands in the way and how long the
// table is free (`seatingCheck`, on the corrected clock), and whether this
// person may read a guest's notes and number at all (`bookings.read`). This
// file only shows the answers: the notes exactly as the guest typed them, in
// their own direction, and the two answers a teller can give.
import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The direction a guest's words read in: that of their first letter, as a
/// paragraph's own direction is found. Null when there is no letter at all
/// (digits, an emoji), so the screen's own direction stands.
TextDirection? textDirectionOf(String text) {
  for (final c in text.runes) {
    // Hebrew, Arabic, Syriac, Thaana, N'Ko and the Arabic presentation forms.
    if ((c >= 0x0590 && c <= 0x08FF) ||
        (c >= 0xFB1D && c <= 0xFDFF) ||
        (c >= 0xFE70 && c <= 0xFEFF)) {
      return TextDirection.rtl;
    }
    if ((c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0xC0 && c <= 0x24F)) {
      return TextDirection.ltr;
    }
  }
  return null;
}

/// A booked guest's phone and notes, as they typed them. Nothing when both
/// are empty. A phone number always reads left to right.
class GuestNote extends StatelessWidget {
  const GuestNote({
    required this.phoneLabel,
    this.notes,
    this.phone,
    super.key,
  });

  final String? notes;
  final String? phone;

  /// What a screen reader says before the number.
  final String phoneLabel;

  static bool hasAny(String? notes, String? phone) =>
      (notes?.trim().isNotEmpty ?? false) ||
      (phone?.trim().isNotEmpty ?? false);

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final n = notes?.trim().isNotEmpty ?? false ? notes : null;
    final p = phone?.trim().isNotEmpty ?? false ? phone : null;
    if (n == null && p == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.xs,
      children: [
        if (p != null)
          Semantics(
            label: '$phoneLabel $p',
            excludeSemantics: true,
            child: Row(
              spacing: Space.sm,
              children: [
                MadarGlyphIcon(
                  MadarGlyph.phone,
                  size: IconSize.xs,
                  color: colors.textMuted,
                ),
                Flexible(
                  child: Text(
                    p,
                    textDirection: TextDirection.ltr,
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (n != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 2),
                child: MadarGlyphIcon(
                  MadarGlyph.note,
                  size: IconSize.xs,
                  color: colors.textMuted,
                ),
              ),
              Expanded(
                child: Text(
                  n,
                  textDirection: textDirectionOf(n),
                  style: MadarType.bodySm.copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The guest's notes on a booked table, under their own heading.
class GuestNoteCard extends StatelessWidget {
  const GuestNoteCard({
    required this.title,
    required this.phoneLabel,
    this.notes,
    this.phone,
    super.key,
  });

  final String title;
  final String phoneLabel;
  final String? notes;
  final String? phone;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return MadarCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.sm,
        children: [
          Text(
            title,
            style: MadarType.bodySm.copyWith(
              color: colors.textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
          GuestNote(notes: notes, phone: phone, phoneLabel: phoneLabel),
        ],
      ),
    );
  }
}

/// On a table booked soon, before anyone taps Seat: whose it is, and for how
/// long it is free.
class WalkInNotice extends StatelessWidget {
  const WalkInNotice({required this.warning, super.key});

  final WalkInWarningView warning;

  @override
  Widget build(BuildContext context) => NoticeBanner(
    key: const ValueKey('floor.walk_in_notice'),
    text: '${warning.headline} ${warning.detail}',
    icon: 'calendar',
  );
}

/// What a teller answers to the warning.
enum WalkInAnswer { seatAnyway, pickAnother, seatSuggested }

/// Asks before a walk-in sits at a table booked soon: "Booked at 08:00 PM for
/// Nadine. Free for 30 min." with Seat anyway and Pick another table, and the
/// table the core would take instead when there is one. A table
/// already Reserved for them must be answered: the dialog cannot be tapped
/// away and Seat anyway is drawn as the confirm it is. Null means no answer
/// (only possible when the table is not yet Reserved): nothing is seated.
Future<WalkInAnswer?> showWalkInWarning(
  BuildContext context, {
  required WalkInWarningView warning,
  required String Function(String key) word,
  required bool showGuest,
}) => showMadarModal<WalkInAnswer>(
  context,
  dismissible: !warning.reserved,
  builder: (sheet) => MadarModalBody(
    title: warning.headline,
    body: warning.detail,
    content: _warningContent(sheet, warning, word, showGuest: showGuest),
    secondary: MadarModalAction(
      word('tables.pick_another'),
      () => Navigator.of(sheet).maybePop(WalkInAnswer.pickAnother),
    ),
    primary: MadarModalAction(
      word('tables.seat_anyway'),
      () => Navigator.of(sheet).maybePop(WalkInAnswer.seatAnyway),
      danger: warning.reserved,
    ),
  ),
);

Widget? _warningContent(
  BuildContext sheet,
  WalkInWarningView warning,
  String Function(String key) word, {
  required bool showGuest,
}) {
  final guest =
      showGuest && GuestNote.hasAny(warning.notes, warning.guestPhone);
  final instead = warning.suggestedTableLabel;
  if (!guest && instead == null) return null;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.lg,
    children: [
      if (guest)
        GuestNote(
          notes: warning.notes,
          phone: warning.guestPhone,
          phoneLabel: word('tables.guest_phone'),
        ),
      if (instead != null)
        MadarButton(
          key: const ValueKey('walk_in.suggested'),
          label: word('tables.seat_at').replaceAll('{table}', instead),
          glyph: MadarGlyph.check,
          variant: MadarButtonVariant.secondary,
          onTap: () => Navigator.of(sheet).maybePop(WalkInAnswer.seatSuggested),
        ),
    ],
  );
}

/// Before anyone sits at [tableId]: ask when it is booked soon. The table to
/// seat them at (this one, or the one suggested), or null when nobody is to be
/// seated; [onPickAnother] when they want to point at another themselves.
/// [bookingId]: the booked party being seated, whose own booking is no reason
/// to ask. Answering "Seat anyway" is kept by the server with the seating.
Future<String?> askBeforeSeating(
  BuildContext context,
  WidgetRef ref, {
  required String tableId,
  int? covers,
  String? bookingId,
  VoidCallback? onPickAnother,
}) async {
  final bridge = ref.read(bridgeProvider);
  final warning = bridge.seatingCheck(
    tableId: tableId,
    covers: covers,
    bookingId: bookingId,
  );
  if (warning == null) return tableId;
  final answer = await showWalkInWarning(
    context,
    warning: warning,
    word: (key) => bridge.tr(key: key),
    showGuest: bridge.can(cap: Cap.bookingsRead),
  );
  switch (answer) {
    case WalkInAnswer.seatAnyway:
      return tableId;
    case WalkInAnswer.seatSuggested:
      return warning.suggestedTableId;
    case WalkInAnswer.pickAnother:
      onPickAnother?.call();
      return null;
    case null:
      return null;
  }
}
