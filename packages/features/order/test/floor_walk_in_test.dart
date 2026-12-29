// A booked guest's own notes and phone on the floor, and the warning before a
// walk-in takes a table that is booked soon (phase B1).
//
// The core answers both from what the till holds (`walkInCheck`, the floor's
// `bookingNotes` / `bookingPhone`); these tests pin what the floor does with
// the answers: where the guest's words show, who sees them, and that seating
// a walk-in at a booked table asks first.
//
// `--dart-define=MADAR_SHOTS=<dir>` also writes each scene as a PNG there,
// English and Arabic, till-sized and phone-sized.
import 'package:design_system/design_system.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'floor_booking_harness.dart';

void main() {
  setUpAll(loadFloorFonts);

  testWidgets("Arrivals shows each guest's phone and notes, as typed", (
    tester,
  ) async {
    await mountFloor(tester);
    await openArrivals(tester);
    expect(find.text(nadineNotes), findsOneWidget);
    expect(find.text(nadinePhone), findsOneWidget);
    expect(find.text(omarNotes), findsOneWidget);
    expect(find.text(omarPhone), findsOneWidget);
    // Each in its own direction: the English-first note left to right, the
    // Arabic one right to left; a phone number always left to right.
    Text text(String s) => tester.widget<Text>(find.text(s));
    expect(text(nadineNotes).textDirection, TextDirection.ltr);
    expect(text(omarNotes).textDirection, TextDirection.rtl);
    expect(text(nadinePhone).textDirection, TextDirection.ltr);
    await shot(tester, 'till-en-arrivals');
  });

  testWidgets("a reserved table shows the guest's notes before Seat this "
      'party', (tester) async {
    await mountFloor(tester);
    await tester.tap(find.text('T6').first);
    await settle(tester);
    final notes = find.descendant(
      of: find.byKey(const ValueKey('floor.inspector')),
      matching: find.text(omarNotes),
    );
    expect(notes, findsOneWidget);
    expect(find.text(omarPhone), findsOneWidget);
    final seat = find.byKey(const ValueKey('floor.action.seatBooking'));
    expect(
      tester.getTopLeft(notes).dy,
      lessThan(tester.getTopLeft(seat).dy),
      reason: 'read before seating them',
    );
    await shot(tester, 'till-en-reserved-notes');
  });

  testWidgets('a walk-in at a table booked in 30 minutes is warned; Seat '
      'anyway seats', (tester) async {
    final fake = await mountFloor(tester);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    // Said on the table before anyone taps Seat.
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(fake.seated, isEmpty, reason: 'nothing happens before the answer');
    final modal = find.byType(MadarModalBody);
    expect(modal, findsOneWidget);
    expect(
      find.descendant(
        of: modal,
        matching: find.text('Booked at 08:00 PM for Nadine.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: modal, matching: find.text('Free for 30 min.')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: modal, matching: find.text(nadineNotes)),
      findsOneWidget,
    );
    expect(find.text(floorWord('tables.pick_another')), findsOneWidget);
    await shot(tester, 'till-en-walk-in-warning');
    await tester.tap(find.text(floorWord('tables.seat_anyway')));
    await settle(tester);
    expect(fake.seated, ['t4']);
    expect(find.byType(MadarModalBody), findsNothing);
  });

  testWidgets('Pick another table seats nobody and lets go of the table', (
    tester,
  ) async {
    final fake = await mountFloor(tester);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.seat_and_order')));
    await settle(tester);
    await tester.tap(find.text(floorWord('tables.pick_another')));
    await settle(tester);
    expect(fake.seated, isEmpty);
    expect(find.byType(OrderScreen), findsNothing, reason: 'no order taken');
    expect(find.byKey(const ValueKey('floor.detail.t4')), findsNothing);
    expect(find.byKey(const ValueKey('floor.worklist')), findsOneWidget);
  });

  testWidgets('a walk-in at a Reserved table needs the confirm', (
    tester,
  ) async {
    final fake = await mountFloor(tester);
    await tester.tap(find.text('T6').first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.walkIn')));
    await settle(tester);
    // The table is seated like a free one, and says whose it is.
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    // A tap past it does not answer it.
    await tester.tapAt(const Offset(8, 8));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    expect(fake.seated, isEmpty);
    // "Seat anyway" is the confirm: drawn as one.
    final anyway = tester.widget<MadarButton>(
      find.ancestor(
        of: find.text(floorWord('tables.seat_anyway')),
        matching: find.byType(MadarButton),
      ),
    );
    expect(anyway.variant, MadarButtonVariant.danger);
    await shot(tester, 'till-en-reserved-confirm');
    await tester.tap(find.text(floorWord('tables.seat_anyway')));
    await settle(tester);
    expect(fake.seated, ['t6']);
  });

  testWidgets('a table with nothing booked soon seats as it always did', (
    tester,
  ) async {
    final fake = await mountFloor(tester);
    await tester.tap(find.text('T9').first);
    await settle(tester);
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsNothing);
    expect(fake.seated, ['t9']);
    expect(fake.asked, contains('t9'), reason: 'the core was asked');
  });

  testWidgets('without bookings.read: no phone and no notes, the warning '
      'still shows', (tester) async {
    final fake = await mountFloor(
      tester,
      fake: FloorFake(mayReadBookings: false),
    );
    await openArrivals(tester);
    for (final s in [nadineNotes, nadinePhone, omarNotes, omarPhone]) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('Omar'), findsWidgets, reason: 'the booking is listed');
    await tester.tapAt(const Offset(8, 8));
    await settle(tester);
    await tester.tap(find.text('T6').first);
    await settle(tester);
    expect(find.text(omarNotes), findsNothing);
    expect(find.text(omarPhone), findsNothing);
    await tester.tap(find.byKey(const ValueKey('floor.inspector.close')));
    await settle(tester);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    expect(find.text('Booked at 08:00 PM for Nadine.'), findsWidgets);
    expect(find.text(nadineNotes), findsNothing);
    expect(find.text(nadinePhone), findsNothing);
    await tester.tap(find.text(floorWord('tables.seat_anyway')));
    await settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets('on a phone, the sheet closes and the warning asks', (
    tester,
  ) async {
    final fake = await mountFloor(tester, size: phoneSize);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await shot(tester, 'phone-en-table-sheet');
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    await shot(tester, 'phone-en-walk-in-warning');
    await tester.tap(find.text(floorWord('tables.seat_anyway')));
    await settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets("in Arabic: the words are the floor's, the notes stay as "
      'typed', (tester) async {
    final fake = await mountFloor(tester, fake: FloorFake(arabic: true));
    await openArrivals(tester);
    expect(find.text(nadineNotes), findsOneWidget, reason: 'never translated');
    await shot(tester, 'till-ar-arrivals');
    await tester.tapAt(const Offset(1350, 8));
    await settle(tester);
    await tester.tap(find.text('T6').first);
    await settle(tester);
    await shot(tester, 'till-ar-reserved-notes');
    await tester.tap(find.byKey(const ValueKey('floor.inspector.close')));
    await settle(tester);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(
      find.text(floorWord('tables.seat_anyway', arabic: true)),
      findsOneWidget,
    );
    expect(
      find.text(floorWord('tables.pick_another', arabic: true)),
      findsOneWidget,
    );
    expect(find.text('متاحة لمدة 30 دقيقة.'), findsOneWidget);
    await shot(tester, 'till-ar-walk-in-warning');
    await tester.tap(find.text(floorWord('tables.seat_anyway', arabic: true)));
    await settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets('phone-sized, in Arabic', (tester) async {
    await mountFloor(tester, size: phoneSize, fake: FloorFake(arabic: true));
    await openArrivals(tester);
    await shot(tester, 'phone-ar-arrivals');
    await tester.tapAt(const Offset(195, 8));
    await settle(tester);
    await tester.tap(find.text('T4').first);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    await shot(tester, 'phone-ar-walk-in-warning');
  });
}
