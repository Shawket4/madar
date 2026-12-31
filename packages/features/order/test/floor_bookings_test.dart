// Bookings from the till and the waiter's phone, and a booked table that is
// taken when the party arrives (phase B2, owner 2026-12-28).
//
// The core answers where a party can sit, what a day offers, and whether a
// booking was taken; these pin what the floor does with the answers: nobody is
// put on top of anybody, every booking always has a way on, and no connection
// takes no booking.
//
// `--dart-define=MADAR_SHOTS=<dir>` also writes each scene as a PNG there.
import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'floor_booking_harness.dart';

const _busy = 'T6 has a party at it.';

Future<void> _tap(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settle(tester);
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await tester.pump();
}

void main() {
  setUpAll(loadFloorFonts);

  group('the party arrives', () {
    testWidgets('at a free table: one tap seats them', (tester) async {
      final fake = await mountFloor(tester);
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      expect(fake.parties, [('b-t6', 't6', false)]);
    });

    testWidgets('at a taken table: never on top, the free ones instead', (
      tester,
    ) async {
      final fake = await mountFloor(tester, fake: FloorFake(busy: _busy));
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      expect(fake.parties, isEmpty);
      expect(find.text(_busy), findsOneWidget, reason: 'and why');
      final t9 = find.byKey(const ValueKey('seat.option.t9'));
      final t2 = find.byKey(const ValueKey('seat.option.t2'));
      expect(tester.getTopLeft(t9).dy, lessThan(tester.getTopLeft(t2).dy));
      expect(
        find.descendant(of: t9, matching: find.byType(MadarTag)),
        findsOneWidget,
        reason: 'marked as the best fit',
      );
      await shot(tester, 'till-en-seat-elsewhere');
      await tester.tap(t9);
      await settle(tester);
      expect(fake.parties, [('b-t6', 't9', false)]);
    });

    testWidgets('a reserved table whose party cannot sit offers the same', (
      tester,
    ) async {
      final fake = await mountFloor(tester, fake: FloorFake(busy: _busy));
      await tester.tap(find.text('T6').first);
      await settle(tester);
      await _tap(tester, 'floor.action.seatBooking');
      expect(fake.parties, isEmpty);
      expect(find.text(_busy), findsOneWidget);
    });

    testWidgets('taken since the screen was drawn: the refusal opens the '
        'free tables', (tester) async {
      final fake = await mountFloor(tester, fake: FloorFake());
      fake.takenMeanwhile = true;
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      expect(fake.parties, isEmpty);
      await _tap(tester, 'seat.option.t9');
      expect(fake.parties.single.$2, 't9');
    });

    testWidgets("they're already sitting there: joined, not refused", (
      tester,
    ) async {
      final fake = await mountFloor(tester, fake: FloorFake(busy: _busy));
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      await _tap(tester, 'seat.here.t6');
      expect(fake.parties, [('b-t6', 't6', true)]);
    });

    testWidgets("nobody is really there: they've left, seat here", (
      tester,
    ) async {
      final owed = floorWord('tables.they_left_owed');
      final fake = await mountFloor(
        tester,
        fake: FloorFake(busy: _busy)..owed = owed,
      );
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      expect(find.text(owed), findsOneWidget, reason: 'said before the tap');
      await shot(tester, 'till-en-they-left');
      await _tap(tester, 'seat.left.t6');
      expect(fake.left, ['t6']);
      expect(fake.parties, isEmpty);
      expect(find.byKey(const ValueKey('seat.sheet')), findsNothing);
    });

    testWidgets('a full room offers every table a party may have left', (
      tester,
    ) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake(busy: _busy)..full = true,
      );
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      await _tap(tester, 'seat.left.t9');
      expect(fake.left, ['t9']);
    });

    testWidgets('seated with no table: flagged on the floor, and given one', (
      tester,
    ) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()..omarNowhere = true,
      );
      await _tap(tester, 'floor.no_table');
      expect(find.text(floorWord('tables.no_table_hint')), findsOneWidget);
      expect(find.byKey(const ValueKey('arrival.move.b-t6')), findsNothing);
      await shot(tester, 'till-en-no-table');
      await _tap(tester, 'arrival.pick_table.b-t6');
      expect(find.byKey(const ValueKey('seat.move_booking')), findsNothing);
      await _tap(tester, 'seat.option.t9');
      expect(fake.parties, [('b-t6', 't9', false)]);
    });

    testWidgets('a full room still has a way on', (tester) async {
      final fake = FloorFake(busy: _busy)..options = const [];
      await mountFloor(tester, fake: fake);
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      expect(find.text(floorWord('tables.nothing_free')), findsOneWidget);
      expect(find.byKey(const ValueKey('seat.here.t6')), findsOneWidget);
      expect(find.byKey(const ValueKey('seat.move_booking')), findsOneWidget);
    });

    testWidgets('a pair is taken as a pair', (tester) async {
      final fake = FloorFake(busy: _busy)
        ..options = const [
          SeatOptionView(
            tableIds: ['t2', 't9'],
            label: 'T2 + T9',
            seats: 6,
            tooSmall: false,
          ),
        ];
      await mountFloor(tester, fake: fake);
      await openArrivals(tester);
      await tester.tap(find.text('Omar').last);
      await settle(tester);
      await tester.tap(find.text('T2 + T9'));
      await settle(tester);
      expect(fake.parties.single.$2, 't2+t9');
    });
  });

  group('always a way to correct it', () {
    testWidgets('every row of Arrivals has another table and a move', (
      tester,
    ) async {
      final fake = await mountFloor(tester);
      await openArrivals(tester);
      for (final id in ['b-t6', 'b-t4']) {
        expect(find.byKey(ValueKey('arrival.elsewhere.$id')), findsOneWidget);
        expect(find.byKey(ValueKey('arrival.move.$id')), findsOneWidget);
      }
      await shot(tester, 'till-en-arrivals-actions');
      // Their own table is free, and staff still put them elsewhere.
      await _tap(tester, 'arrival.elsewhere.b-t6');
      expect(find.byKey(const ValueKey('seat.option.t6')), findsOneWidget);
      await _tap(tester, 'seat.option.t9');
      expect(fake.parties.single.$2, 't9');
    });

    testWidgets("so does a reserved table's card", (tester) async {
      await mountFloor(tester);
      await tester.tap(find.text('T6').first);
      await settle(tester);
      expect(
        find.byKey(const ValueKey('floor.action.seatElsewhere')),
        findsOneWidget,
      );
      await shot(tester, 'till-en-reserved-actions');
      await _tap(tester, 'floor.action.moveBooking');
      expect(find.byKey(const ValueKey('bookings.sheet')), findsOneWidget);
    });

    testWidgets('moving needs bookings.edit', (tester) async {
      await mountFloor(tester, fake: FloorFake(held: const {}));
      await openArrivals(tester);
      expect(find.byKey(const ValueKey('arrival.move.b-t6')), findsNothing);
      expect(
        find.byKey(const ValueKey('arrival.elsewhere.b-t6')),
        findsOneWidget,
      );
    });
  });

  group('calling the guest', () {
    testWidgets('a phone dials', (tester) async {
      final fake = await mountFloor(tester, size: phoneSize);
      await openArrivals(tester);
      await _tap(tester, 'arrival.call.b-t6');
      expect(fake.dialled, [Uri.parse('tel:+201225550199')]);
      expect(fake.parties, isEmpty, reason: 'calling seats nobody');
    });

    testWidgets('a till shows the number and has no Call button', (
      tester,
    ) async {
      await mountFloor(tester);
      await openArrivals(tester);
      expect(find.text(omarPhone), findsOneWidget);
      expect(find.byKey(const ValueKey('arrival.call.b-t6')), findsNothing);
    });

    testWidgets('without bookings.read there is nobody to call', (
      tester,
    ) async {
      await mountFloor(
        tester,
        size: phoneSize,
        fake: FloorFake(mayReadBookings: false),
      );
      await openArrivals(tester);
      expect(find.byKey(const ValueKey('arrival.call.b-t6')), findsNothing);
    });
  });

  group('taking a booking', () {
    testWidgets('a time, a name and a number; the best table by itself', (
      tester,
    ) async {
      final fake = await mountFloor(tester);
      await _tap(tester, 'floor.new_booking');
      await _tap(tester, 'bookings.time.2099-12-28T19:00:00Z');
      await _type(tester, 'bookings.name', 'Laila');
      await _type(tester, 'bookings.phone', '01001234567');
      await shot(tester, 'till-en-new-booking');
      await _tap(tester, 'bookings.save');
      final b = fake.booked.single;
      expect(b.startsAt, '2099-12-28T19:00:00Z');
      expect((b.guestName, b.guestPhone), ('Laila', '01001234567'));
      expect(b.tableIds, isEmpty, reason: 'the server picks the best fit');
      expect(b.force, isFalse);
      expect(find.byKey(const ValueKey('bookings.sheet')), findsNothing);
    });

    testWidgets('a table of their choosing', (tester) async {
      final fake = await mountFloor(tester);
      await _tap(tester, 'floor.new_booking');
      await _tap(tester, 'bookings.time.2099-12-28T18:00:00Z');
      await _tap(tester, 'bookings.table.t4');
      await _type(tester, 'bookings.name', 'Laila');
      await _type(tester, 'bookings.phone', '01001234567');
      await _tap(tester, 'bookings.save');
      expect(fake.booked.single.tableIds, ['t4']);
    });

    testWidgets('a pair nobody confirmed is said before it is promised', (
      tester,
    ) async {
      final note = floorWord('tables.check_pair');
      await mountFloor(tester, fake: FloorFake()..timeNote = note);
      await _tap(tester, 'floor.new_booking');
      await _tap(tester, 'bookings.time.2099-12-28T18:00:00Z');
      expect(find.text(note), findsOneWidget);
      await _tap(tester, 'bookings.table.t4');
      expect(find.text(note), findsNothing, reason: 'one table is no pair');
    });

    testWidgets('no connection: said, nothing taken, and saving again is the '
        'same booking', (tester) async {
      final fake = await mountFloor(tester);
      await _tap(tester, 'floor.new_booking');
      await _tap(tester, 'bookings.time.2099-12-28T18:00:00Z');
      await _type(tester, 'bookings.name', 'Laila');
      await _type(tester, 'bookings.phone', '01001234567');
      fake.refuse = MadarError.validation(
        field: '',
        detail: floorWord('bookings.not_taken'),
      );
      await _tap(tester, 'bookings.save');
      expect(find.text(floorWord('bookings.not_taken')), findsOneWidget);
      expect(find.text('Laila'), findsOneWidget, reason: 'nothing retyped');
      expect(fake.booked, isEmpty);
      fake.refuse = null;
      await _tap(tester, 'bookings.save');
      expect(fake.booked, hasLength(1));
    });

    testWidgets('no connection for the times: said, with a way to try again', (
      tester,
    ) async {
      final fake = await mountFloor(tester);
      fake.refuse = MadarError.validation(
        field: '',
        detail: floorWord('bookings.no_times'),
      );
      await _tap(tester, 'floor.new_booking');
      expect(find.text(floorWord('bookings.no_times')), findsOneWidget);
      fake.refuse = null;
      await _tap(tester, 'bookings.retry');
      expect(
        find.byKey(const ValueKey('bookings.time.2099-12-28T18:00:00Z')),
        findsOneWidget,
      );
    });

    testWidgets('a full time is only for bookings.force, and says so', (
      tester,
    ) async {
      final fake = await mountFloor(tester);
      await _tap(tester, 'floor.new_booking');
      const full = 'bookings.time.2099-12-28T20:00:00Z';
      await _tap(tester, full);
      expect(
        tester.widget<MadarChip>(find.byKey(const ValueKey(full))).selected,
        isFalse,
      );
      expect(fake.booked, isEmpty);
    });

    testWidgets('Book anyway, for a manager', (tester) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake(held: const {Cap.bookingsCreate, Cap.bookingsForce}),
      );
      await _tap(tester, 'floor.new_booking');
      await _tap(tester, 'bookings.time.2099-12-28T20:00:00Z');
      expect(find.text(floorWord('bookings.anyway_hint')), findsOneWidget);
      await _type(tester, 'bookings.name', 'Laila');
      await _type(tester, 'bookings.phone', '01001234567');
      expect(find.text(floorWord('bookings.anyway')), findsOneWidget);
      await _tap(tester, 'bookings.save');
      expect(fake.booked.single.force, isTrue);
    });

    testWidgets('only for who may: no New booking without the right', (
      tester,
    ) async {
      await mountFloor(tester, fake: FloorFake(held: const {}));
      expect(find.byKey(const ValueKey('floor.new_booking')), findsNothing);
      await mountFloor(tester, fake: FloorFake(mayReadBookings: false));
      expect(find.byKey(const ValueKey('floor.new_booking')), findsNothing);
    });
  });

  group('seated by mistake: not here yet', () {
    testWidgets("one tap on the table's card", (tester) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()..omarSeated = true,
      );
      await tester.tap(find.text('T6').first);
      await settle(tester);
      expect(find.text(floorWord('tables.not_here')), findsOneWidget);
      await shot(tester, 'till-en-not-here-card');
      await _tap(tester, 'floor.action.notHereYet');
      expect(fake.undone, [('b-t6', false)]);
      expect(fake.said, [floorWord('tables.not_here_done')]);
    });

    testWidgets('one tap in Arrivals', (tester) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()..omarSeated = true,
      );
      expect(
        tester
            .widget<MadarChip>(find.byKey(const ValueKey('floor.arrivals')))
            .count,
        1,
        reason: 'only Nadine is still to come',
      );
      await openArrivals(tester);
      expect(
        find.byKey(const ValueKey('arrival.not_here.b-t4')),
        findsNothing,
        reason: 'she is still waited for',
      );
      await shot(tester, 'till-en-not-here-arrivals');
      await _tap(tester, 'arrival.not_here.b-t6');
      expect(fake.undone, [('b-t6', false)]);
    });

    for (final keep in [false, true]) {
      testWidgets('a bill or a cart is said first, and somebody chooses '
          '(${keep ? 'others sit there' : 'nobody is there'})', (tester) async {
        final owed = floorWord(
          'tables.not_here_owed',
        ).replaceAll('{table}', 'T6');
        final fake = await mountFloor(
          tester,
          fake: FloorFake()
            ..omarSeated = true
            ..undoOwed = owed,
        );
        await openArrivals(tester);
        await _tap(tester, 'arrival.not_here.b-t6');
        expect(find.text(owed), findsOneWidget);
        if (!keep) await shot(tester, 'till-en-not-here-owed');
        // Closed without an answer: nothing changed.
        await tester.tapAt(const Offset(5, 5));
        await settle(tester);
        expect(find.text(owed), findsNothing);
        expect(fake.undone, isEmpty);
        await openArrivals(tester);
        await _tap(tester, 'arrival.not_here.b-t6');
        await _tap(tester, keep ? 'not_here.keep' : 'not_here.free');
        expect(fake.undone, [('b-t6', keep)]);
      });
    }

    testWidgets('its table was taken: Arrivals opens with another table', (
      tester,
    ) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()
          ..omarSeated = true
          ..undoLosesTable = true,
      );
      await tester.tap(find.text('T6').first);
      await settle(tester);
      await _tap(tester, 'floor.action.notHereYet');
      expect(fake.said, [floorWord('tables.not_here_no_table')]);
      expect(
        find.byKey(const ValueKey('arrival.elsewhere.b-t6')),
        findsOneWidget,
      );
    });

    testWidgets('also for a party that sits at no table', (tester) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()..omarNowhere = true,
      );
      await openArrivals(tester);
      await _tap(tester, 'arrival.not_here.b-t6');
      expect(fake.undone, [('b-t6', false)]);
    });

    testWidgets('a refusal is said and changes nothing', (tester) async {
      final fake = await mountFloor(
        tester,
        fake: FloorFake()
          ..omarSeated = true
          ..refuse = MadarError.validation(
            field: '',
            detail: floorWord('bookings.unknown'),
          ),
      );
      await openArrivals(tester);
      await _tap(tester, 'arrival.not_here.b-t6');
      expect(fake.said, [floorWord('bookings.unknown')]);
      expect(fake.undone, isEmpty);
    });

    testWidgets('on a phone, in Arabic', (tester) async {
      await mountFloor(
        tester,
        size: phoneSize,
        fake: FloorFake(arabic: true)
          ..omarSeated = true
          ..undoOwed = floorWord(
            'tables.not_here_owed',
            arabic: true,
          ).replaceAll('{table}', 'T6'),
      );
      await openArrivals(tester);
      await shot(tester, 'phone-ar-not-here-arrivals');
      await _tap(tester, 'arrival.not_here.b-t6');
      expect(
        find.text(floorWord('tables.not_here_keep', arabic: true)),
        findsOneWidget,
      );
      await shot(tester, 'phone-ar-not-here-owed');
    });
  });

  group('moving a booking', () {
    testWidgets('sends only what changed', (tester) async {
      final fake = await mountFloor(tester);
      await openArrivals(tester);
      await _tap(tester, 'arrival.move.b-t6');
      expect(find.byKey(const ValueKey('bookings.name')), findsNothing);
      await _tap(tester, 'bookings.time.2099-12-28T19:00:00Z');
      await shot(tester, 'till-en-move-booking');
      await _tap(tester, 'bookings.save');
      final m = fake.moved.single;
      expect(m[#bookingId], 'b-t6');
      expect(m[#startsAt], '2099-12-28T19:00:00Z');
      expect(m[#partySize], isNull);
      expect(m[#tableIds], isEmpty);
      expect(m[#force], isFalse);
    });

    testWidgets('no connection keeps the booking and the sheet', (
      tester,
    ) async {
      final fake = await mountFloor(tester);
      await openArrivals(tester);
      await _tap(tester, 'arrival.move.b-t6');
      await _tap(tester, 'bookings.time.2099-12-28T19:00:00Z');
      fake.refuse = MadarError.validation(
        field: '',
        detail: floorWord('bookings.not_moved'),
      );
      await _tap(tester, 'bookings.save');
      expect(find.text(floorWord('bookings.not_moved')), findsOneWidget);
      expect(fake.moved, isEmpty);
    });
  });

  testWidgets('phone-sized and in Arabic, everything fits', (tester) async {
    await mountFloor(
      tester,
      size: phoneSize,
      fake: FloorFake(arabic: true, busy: 'يجلس أحد على T6.')
        ..owed = floorWord('tables.they_left_owed', arabic: true)
        ..full = true,
    );
    await openArrivals(tester);
    await shot(tester, 'phone-ar-arrivals-actions');
    await tester.tap(find.text('Omar').last);
    await settle(tester);
    expect(
      find.text(floorWord('tables.seat_elsewhere', arabic: true)),
      findsWidgets,
    );
    await shot(tester, 'phone-ar-seat-elsewhere');
    await _tap(tester, 'seat.move_booking');
    await shot(tester, 'phone-ar-move-booking');
  });

  // "Fl..." beside "New booking" and "Arrivals".
  for (final arabic in [false, true]) {
    testWidgets('the title is whole on a phone (${arabic ? 'ar' : 'en'})', (
      tester,
    ) async {
      await mountFloor(
        tester,
        size: phoneSize,
        fake: FloorFake(arabic: arabic),
      );
      final title = find.text(floorWord('floor.title', arabic: arabic));
      final drawn = tester.renderObject<RenderParagraph>(
        find.descendant(of: title.first, matching: find.byType(RichText)),
      );
      expect(drawn.didExceedMaxLines, isFalse);
      expect(find.byKey(const ValueKey('floor.arrivals')), findsOneWidget);
      expect(find.byKey(const ValueKey('floor.new_booking')), findsOneWidget);
      await shot(tester, 'floor-phone-${arabic ? 'ar' : 'en'}');
    });
  }
}
