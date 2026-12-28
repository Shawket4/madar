// A booked party at the door, and a booking taken over the phone.
//
// Three things live here: the ways on that every booking has wherever it is
// shown ([BookingWaysOn]), the free tables for a party whose own is taken
// ([showSeatOptions]), and the sheet that takes or moves a booking
// ([showBookingSheet]).
//
// The core decides what is free, which table fits best and what a day offers.
// These show it and send the answer back. Taking and moving a booking asks
// the server; with no answer the sheet stays open with what was typed.
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:feature_order/src/widgets.dart' show serverNow;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Dial the guest, from a phone. The number as shown, without its spaces.
void callGuest(WidgetRef ref, String phone) => unawaited(
  ref.read(externalLinkOpenerProvider)(
    Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^\d+]'), '')),
  ),
);

/// What can always be done with a booking that is still expected: another
/// table, another time, a call (on a phone).
class BookingWaysOn extends StatelessWidget {
  const BookingWaysOn({
    required this.bookingId,
    required this.word,
    required this.onSeatElsewhere,
    this.onMove,
    this.onCall,
    super.key,
  });

  final String bookingId;
  final String Function(String key) word;
  final VoidCallback onSeatElsewhere;

  /// Null without `bookings.edit`.
  final VoidCallback? onMove;

  /// Null on a till, or with no number to dial.
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    MadarButton act(String key, String label, VoidCallback onTap) =>
        MadarButton(
          key: ValueKey('arrival.$key.$bookingId'),
          label: word(label),
          variant: MadarButtonVariant.secondary,
          size: MadarButtonSize.compact,
          onTap: onTap,
        );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Wrap(
        spacing: Space.sm,
        runSpacing: Space.sm,
        children: [
          act('elsewhere', 'tables.seat_elsewhere', onSeatElsewhere),
          if (onMove case final f?) act('move', 'bookings.move', f),
          if (onCall case final f?) act('call', 'bookings.call', f),
        ],
      ),
    );
  }
}

/// The answer to [showSeatOptions].
sealed class SeatChoice {
  const SeatChoice();
}

/// Seat them at [option]; [alreadyHere]: the people sitting there are them.
class SeatAt extends SeatChoice {
  const SeatAt(this.option, {this.alreadyHere = false});
  final SeatOptionView option;
  final bool alreadyHere;
}

/// Seat them at a [table] the system still calls taken: the party there left.
class SeatWhereTheyLeft extends SeatChoice {
  const SeatWhereTheyLeft(this.table);
  final SeatTakenView table;
}

/// Move the booking instead.
class MoveInstead extends SeatChoice {
  const MoveInstead();
}

/// "Seat at another table": why their own cannot be used, "they've left" when
/// nobody is really there, the free tables best fit first, the tables with people at them for a party that already sat
/// down, and moving the booking. Null when nothing was chosen.
Future<SeatChoice?> showSeatOptions(
  BuildContext context, {
  required SeatOptionsView options,
  required String Function(String key) word,
  required bool canMove,
}) => showMadarSheet<SeatChoice>(
  context,
  size: SheetSize.hug,
  builder: (sheet) {
    final o = options;
    final colors = sheet.madarColors;
    final own = o.busy == null && o.tableIds.isNotEmpty
        ? SeatOptionView(
            tableIds: o.tableIds,
            label: o.tableLabel,
            seats: 0,
            tooSmall: false,
          )
        : null;
    // Theirs is a button under the reason; the rest of a full room is a list.
    final theirs = o.busy != null && o.tableIds.isNotEmpty
        ? o.taken.firstOrNull
        : null;
    final others = o.taken.where((t) => t != theirs).toList();
    void left(SeatTakenView t) =>
        MadarSheet.close<SeatChoice>(sheet, SeatWhereTheyLeft(t));
    Widget row(
      SeatOptionView t, {
      bool best = false,
      bool here = false,
      bool theirs = false,
    }) => MadarRow(
      key: ValueKey('seat.${here ? 'here' : 'option'}.${t.tableIds.join('+')}'),
      title: t.label,
      subtitle: [
        if (theirs)
          word('tables.own_table')
        else
          '${t.seats} ${word('tables.seats')}',
        if (t.tooSmall) word('tables.too_small'),
        ?t.note,
      ].join(' · '),
      subtitleLines: 2,
      glyph: here ? MadarGlyph.users : null,
      trailing: best ? MadarTag(label: word('tables.best_fit')) : null,
      onTap: () => MadarSheet.close(sheet, SeatAt(t, alreadyHere: here)),
    );
    Widget list(List<Widget> rows) => MadarCard(
      flush: true,
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) const MadarHairline(light: true),
            r,
          ],
        ],
      ),
    );
    return SingleChildScrollView(
      key: const ValueKey('seat.sheet'),
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs,
            children: [
              Text(
                word('tables.seat_elsewhere'),
                style: MadarType.h2.copyWith(color: colors.textPrimary),
              ),
              Text(
                '${o.guestName} · ${o.partySize} ${word('tables.guests')}',
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
          if (o.busy case final why?)
            NoticeBanner(
              key: const ValueKey('seat.busy'),
              text: why,
              icon: 'calendar',
            ),
          if (theirs != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.xs,
              children: [
                MadarButton(
                  key: ValueKey('seat.left.${theirs.tableIds.join('+')}'),
                  label: theirs.action,
                  onTap: () => left(theirs),
                ),
                if (theirs.note case final n?)
                  Text(
                    n,
                    style: MadarType.bodySm.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
              ],
            ),
          if (own == null && o.options.isEmpty)
            Text(
              word('tables.nothing_free'),
              style: MadarType.body.copyWith(color: colors.textMuted),
            )
          else
            list([
              if (own != null) row(own, theirs: true),
              for (final (i, t) in o.options.indexed)
                row(t, best: i == 0 && !t.tooSmall && t.note == null),
            ]),
          if (others.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                MadarSectionHeader(text: word('tables.any_left')),
                list([
                  for (final t in others)
                    MadarRow(
                      key: ValueKey('seat.left.${t.tableIds.join('+')}'),
                      title: t.label,
                      subtitle: [t.action, ?t.note].join(' · '),
                      subtitleLines: 3,
                      onTap: () => left(t),
                    ),
                ]),
              ],
            ),
          if (o.sitting.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.sm,
              children: [
                MadarSectionHeader(text: word('tables.already_here')),
                Text(
                  word('tables.already_here_hint'),
                  style: MadarType.bodySm.copyWith(color: colors.textMuted),
                ),
                list([for (final t in o.sitting) row(t, here: true)]),
              ],
            ),
          if (canMove)
            MadarButton(
              key: const ValueKey('seat.move_booking'),
              label: word('bookings.move'),
              glyph: MadarGlyph.calendar,
              variant: MadarButtonVariant.secondary,
              onTap: () =>
                  MadarSheet.close<SeatChoice>(sheet, const MoveInstead()),
            ),
        ],
      ),
    );
  },
);

/// "Not here yet" at a table with a bill or an order on it: whose is it? True
/// when others sit there and keep the table, false when nobody does, null when
/// nothing was chosen.
Future<bool?> showNotHereYet(
  BuildContext context, {
  required UnseatView at,
  required String Function(String key) word,
}) => showMadarSheet<bool>(
  context,
  size: SheetSize.hug,
  builder: (sheet) => SingleChildScrollView(
    key: const ValueKey('not_here.sheet'),
    padding: const EdgeInsetsDirectional.all(Space.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Space.xs,
          children: [
            Text(
              word('tables.not_here'),
              style: MadarType.h2.copyWith(
                color: sheet.madarColors.textPrimary,
              ),
            ),
            Text(
              [at.guestName, at.tableLabel].join(' · '),
              style: MadarType.body.copyWith(
                color: sheet.madarColors.textSecondary,
              ),
            ),
          ],
        ),
        NoticeBanner(text: at.owed ?? '', icon: 'calendar'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            MadarButton(
              key: const ValueKey('not_here.free'),
              label: word('tables.not_here_free'),
              onTap: () => MadarSheet.close<bool>(sheet, false),
            ),
            MadarButton(
              key: const ValueKey('not_here.keep'),
              label: word('tables.not_here_keep'),
              variant: MadarButtonVariant.secondary,
              onTap: () => MadarSheet.close<bool>(sheet, true),
            ),
          ],
        ),
      ],
    ),
  ),
);

/// Take a booking, or with [moving] move one. True once the server has it.
Future<bool> showBookingSheet(
  BuildContext context, {
  BookingView? moving,
}) async =>
    await showMadarSheet<bool>(
      context,
      size: SheetSize.large,
      builder: (_) => BookingSheet(moving: moving),
    ) ??
    false;

/// A uuid v4: one booking, however often it is saved.
String _newRef() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// The sheet: guests, day, time, table, and for a new booking who it is.
class BookingSheet extends ConsumerStatefulWidget {
  const BookingSheet({this.moving, super.key});

  final BookingView? moving;

  @override
  ConsumerState<BookingSheet> createState() => _BookingSheetState();
}

class _BookingSheetState extends ConsumerState<BookingSheet> {
  /// How far ahead the day strip goes; the server refuses what the shop does
  /// not offer.
  static const int _daysAhead = 60;

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _notes = TextEditingController();
  final String _ref = _newRef();

  late int _party = widget.moving?.partySize ?? 2;

  /// The branch's today, as the first answer named it, and the day shown.
  String? _today;
  String? _date;
  List<BookingTimeView>? _times;
  String? _timesError;
  int _asked = 0;

  BookingTimeView? _time;
  String? _tableId;
  bool _saving = false;
  String? _error;

  MadarBridge get _bridge => ref.read(bridgeProvider);
  String _tr(String key) => _bridge.tr(key: key);
  bool get _mayForce => _bridge.can(cap: Cap.bookingsForce);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  bool _isTheirs(BookingTimeView t) {
    final at = DateTime.tryParse(widget.moving?.startsAt ?? '');
    return at != null &&
        (DateTime.tryParse(t.startsAt)?.isAtSameMomentAs(at) ?? false);
  }

  Future<void> _load() async {
    final ask = ++_asked;
    setState(() {
      _times = null;
      _timesError = null;
    });
    try {
      final day = await _bridge.bookingTimes(
        date: _date,
        partySize: _party,
        moving: widget.moving?.id,
      );
      if (!mounted || ask != _asked) return;
      setState(() {
        _today ??= day.date;
        _date = day.date;
        _times = day.times;
        // The time picked stays picked while it is still offered; a move
        // starts from the booking's own time.
        final kept = _time?.startsAt;
        _time = day.times
            .where((t) => kept == null ? _isTheirs(t) : t.startsAt == kept)
            .where((t) => t.available || _mayForce)
            .firstOrNull;
      });
    } on MadarError catch (e) {
      if (!mounted || ask != _asked) return;
      setState(() => _timesError = _bridge.humanMessage(e));
    }
  }

  bool get _forced => _time != null && !_time!.available;

  bool get _changed {
    final m = widget.moving;
    if (m == null) return true;
    return _tableId != null ||
        _party != m.partySize ||
        (_time != null && !_isTheirs(_time!));
  }

  Future<void> _save() async {
    final time = _time;
    if (time == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final tables = [?_tableId];
    final m = widget.moving;
    try {
      if (m == null) {
        await _bridge.createBooking(
          input: NewBookingInput(
            clientRef: _ref,
            guestName: _name.text,
            guestPhone: _phone.text,
            partySize: _party,
            startsAt: time.startsAt,
            tableIds: tables,
            notes: _notes.text.trim().isEmpty ? null : _notes.text,
            force: _forced,
          ),
        );
      } else {
        await _bridge.moveBooking(
          bookingId: m.id,
          startsAt: _isTheirs(time) ? null : time.startsAt,
          partySize: _party == m.partySize ? null : _party,
          tableIds: tables,
          force: _forced,
        );
      }
    } on MadarError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _bridge.humanMessage(e);
      });
      // Taken in the meantime: show what is still free.
      if (e is MadarError_Server) unawaited(_load());
      return;
    }
    final order = ref.read(orderProvider.notifier)
      ..showToast(
        _tr(m == null ? 'bookings.saved' : 'bookings.moved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    unawaited(order.loadFloor());
    if (mounted) MadarSheet.close<bool>(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final m = widget.moving;
    Widget part(String title, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        MadarSectionHeader(text: _tr(title)),
        child,
      ],
    );
    return Column(
      key: const ValueKey('bookings.sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsetsDirectional.all(Space.xl),
            children: [
              Text(
                _tr(m == null ? 'bookings.new' : 'bookings.move'),
                style: MadarType.h2.copyWith(color: colors.textPrimary),
              ),
              if (m != null)
                Text(
                  [
                    m.guestName,
                    MadarFormat.ltr(
                      _bridge.formatTime(
                        rfc3339: m.startsAt,
                        style: TimeStyle.time,
                      ),
                    ),
                    ...m.tableLabels,
                  ].join(' · '),
                  style: MadarType.body.copyWith(color: colors.textSecondary),
                ),
              const SizedBox(height: Space.lg),
              Row(
                spacing: Space.md,
                children: [
                  MadarStepper(
                    key: const ValueKey('bookings.party'),
                    value: _party,
                    min: 1,
                    max: 99,
                    onChanged: (n) {
                      _party = n;
                      unawaited(_load());
                    },
                  ),
                  Text(
                    _tr('tables.guests'),
                    style: MadarType.body.copyWith(color: colors.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: Space.lg),
              if (_today != null) part('bookings.day', _days()),
              const SizedBox(height: Space.lg),
              part('bookings.time', _timeChips()),
              if (_time != null) ...[
                const SizedBox(height: Space.lg),
                part('bookings.table', _tableChips()),
              ],
              if (m == null) ...[
                const SizedBox(height: Space.lg),
                MadarField(
                  key: const ValueKey('bookings.name'),
                  controller: _name,
                  placeholder: _tr('bookings.guest_name'),
                  kind: MadarFieldKind.name,
                ),
                const SizedBox(height: Space.sm),
                MadarField(
                  key: const ValueKey('bookings.phone'),
                  controller: _phone,
                  placeholder: _tr('tables.guest_phone'),
                  kind: MadarFieldKind.phone,
                ),
                const SizedBox(height: Space.sm),
                MadarField(
                  key: const ValueKey('bookings.notes'),
                  controller: _notes,
                  placeholder: _tr('bookings.notes'),
                  kind: MadarFieldKind.note,
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.xl,
            Space.sm,
            Space.xl,
            Space.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              if (_error case final e?)
                NoticeBanner(
                  key: const ValueKey('bookings.error'),
                  text: e,
                  tone: ChipTone.danger,
                  icon: 'xmark.circle',
                ),
              if (_forced) NoticeBanner(text: _tr('bookings.anyway_hint')),
              MadarButton(
                key: const ValueKey('bookings.save'),
                label: _tr(switch ((_forced, m)) {
                  (true, _) => 'bookings.anyway',
                  (_, null) => 'bookings.save',
                  _ => 'bookings.move',
                }),
                loading: _saving,
                enabled: _time != null && _changed,
                onTap: () => unawaited(_save()),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _days() {
    final first = DateTime.parse('${_today!}T12:00:00Z');
    return SizedBox(
      height: Metrics.chipHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _daysAhead,
        separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
        itemBuilder: (_, i) {
          final noon = first.add(Duration(days: i)).toIso8601String();
          final day = noon.substring(0, 10);
          return MadarChip(
            key: ValueKey('bookings.day.$day'),
            label: i == 0
                ? _tr('customers.day_today')
                : _bridge.formatTime(rfc3339: noon, style: TimeStyle.dateShort),
            selected: day == _date,
            onTap: () {
              _date = day;
              _time = null;
              unawaited(_load());
            },
          );
        },
      ),
    );
  }

  Widget _timeChips() {
    if (_timesError case final e?) {
      return NoticeBanner(
        text: e,
        tone: ChipTone.danger,
        icon: 'xmark.circle',
        trailing: MadarButton(
          key: const ValueKey('bookings.retry'),
          label: _tr('sync.retry'),
          variant: MadarButtonVariant.ghost,
          size: MadarButtonSize.compact,
          onTap: () => unawaited(_load()),
        ),
      );
    }
    final times = _times;
    if (times == null) return const SkeletonBlock(height: Metrics.chipHeight);
    final now = serverNow(ref.read(tillConnectionProvider));
    // A time that is over is nobody's to pick, however full the room is.
    final ahead = times
        .where(
          (t) =>
              t.available ||
              (DateTime.tryParse(t.startsAt)?.isAfter(now) ?? false),
        )
        .toList();
    final full = !ahead.any((t) => t.available);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        if (full)
          Text(
            _tr('bookings.day_full'),
            style: MadarType.body.copyWith(
              color: context.madarColors.textMuted,
            ),
          ),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final t in ahead)
              MadarChip(
                key: ValueKey('bookings.time.${t.startsAt}'),
                label: MadarFormat.ltr(t.label),
                selected: t.startsAt == _time?.startsAt,
                enabled: t.available || _mayForce,
                onTap: () => setState(() {
                  _time = t;
                  _error = null;
                }),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tableChips() {
    final tables = ref.watch(
      orderProvider.select((s) => s.floorLayout?.tables ?? const []),
    );
    final best = _time?.tableLabel ?? '';
    final chips = Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      children: [
        MadarChip(
          key: const ValueKey('bookings.table.best'),
          label: best.isEmpty
              ? _tr('tables.best_fit')
              : '${_tr('tables.best_fit')} · $best',
          selected: _tableId == null,
          onTap: () => setState(() => _tableId = null),
        ),
        for (final t in tables)
          MadarChip(
            key: ValueKey('bookings.table.${t.id}'),
            label: t.label,
            selected: t.id == _tableId,
            enabled: t.seats >= _party || _mayForce,
            onTap: () => setState(() => _tableId = t.id),
          ),
      ],
    );
    final note = _tableId == null ? _time?.note : null;
    if (note == null) return chips;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        chips,
        NoticeBanner(key: const ValueKey('bookings.table.note'), text: note),
      ],
    );
  }
}
