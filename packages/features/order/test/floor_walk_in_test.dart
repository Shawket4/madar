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
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _shots = String.fromEnvironment('MADAR_SHOTS');

const Size _till = Size(1366, 768);
const Size _phone = Size(390, 844);

/// The guest's own words, as the booking form took them.
const _notes = 'Birthday, high chair 🎂 — حساسية من الفول السوداني';
const _phoneNo = '+20 100 123 4567';
const _omarNotes = 'نحتفل بعيد ميلاد، كرسي أطفال من فضلك';
const _omarPhone = '+20 122 555 0199';

String _at(int minutesFromNow) => DateTime.now()
    .toUtc()
    .add(Duration(minutes: minutesFromNow))
    .toIso8601String();

FloorTableStateView _table(
  String id,
  double x, {
  String? guest,
  int? startsIn,
  String? notes,
  String? phone,
}) => FloorTableStateView(
  id: id,
  sectionId: 's',
  label: id.toUpperCase(),
  seats: 4,
  shape: 'circle',
  status: 'free',
  posX: x,
  posY: 60,
  width: 90,
  height: 90,
  rotation: 0,
  heldLockedByOther: false,
  bookingId: guest == null ? null : 'b-$id',
  bookingGuest: guest,
  bookingParty: guest == null ? null : 4,
  bookingStatus: guest == null ? null : 'confirmed',
  bookingStartsAt: startsIn == null ? null : _at(startsIn),
  bookingHeldFrom: startsIn == null ? null : _at(startsIn - 15),
  bookingNotes: notes,
  bookingPhone: phone,
);

/// T4: Nadine at 20:00, half an hour away. T6: Omar, his hold already begun
/// (Reserved). T9: nothing booked.
FloorLayoutView _layout() => FloorLayoutView(
  sections: const [
    FloorSectionInfo(
      id: 's',
      name: 'Inside',
      ordering: 0,
      canvasW: 900,
      canvasH: 400,
    ),
  ],
  tables: [
    _table(
      't4',
      40,
      guest: 'Nadine',
      startsIn: 30,
      notes: _notes,
      phone: _phoneNo,
    ),
    _table(
      't6',
      260,
      guest: 'Omar',
      startsIn: 10,
      notes: _omarNotes,
      phone: _omarPhone,
    ),
    _table('t9', 480),
  ],
);

WalkInWarningView _warning(String table, {required bool arabic}) =>
    switch (table) {
      't4' => WalkInWarningView(
        tableId: 't4',
        bookingId: 'b-t4',
        guestName: 'Nadine',
        startsAt: _at(30),
        freeMinutes: 30,
        reserved: false,
        headline: arabic
            ? 'محجوزة الساعة 08:00 م باسم Nadine.'
            : 'Booked at 08:00 PM for Nadine.',
        detail: arabic ? 'متاحة لمدة 30 دقيقة.' : 'Free for 30 min.',
        notes: _notes,
        guestPhone: _phoneNo,
      ),
      _ => WalkInWarningView(
        tableId: table,
        bookingId: 'b-$table',
        guestName: 'Omar',
        startsAt: _at(10),
        freeMinutes: 10,
        reserved: true,
        headline: arabic
            ? 'محجوزة الساعة 07:40 م باسم Omar.'
            : 'Booked at 07:40 PM for Omar.',
        detail: arabic ? 'متاحة لمدة 10 دقائق.' : 'Free for 10 min.',
        notes: _omarNotes,
        guestPhone: _omarPhone,
      ),
    };

final _arrivals = [
  BookingView(
    id: 'b-t6',
    guestName: 'Omar',
    partySize: 4,
    startsAt: _at(10),
    endsAt: _at(100),
    heldFrom: _at(-5),
    status: 'confirmed',
    guestPhone: _omarPhone,
    notes: _omarNotes,
    tableLabels: const ['T6'],
    tableIds: const ['t6'],
    needsTable: false,
    source: 'public',
  ),
  BookingView(
    id: 'b-t4',
    guestName: 'Nadine',
    partySize: 4,
    startsAt: _at(30),
    endsAt: _at(120),
    heldFrom: _at(15),
    status: 'confirmed',
    guestPhone: _phoneNo,
    notes: _notes,
    tableLabels: const ['T4'],
    tableIds: const ['t4'],
    needsTable: false,
    source: 'public',
  ),
];

class _Fake implements MadarBridge {
  _Fake({this.mayReadBookings = true, this.arabic = false});

  /// The signed-in person holds `bookings.read`.
  final bool mayReadBookings;
  final bool arabic;
  final List<String> seated = [];
  final List<String> asked = [];

  @override
  dynamic noSuchMethod(Invocation i) {
    final n = i.memberName;
    final a = i.namedArguments;
    if (n == #can && a[#cap] == Cap.bookingsRead) return mayReadBookings;
    final can = fakeCanInvocation(i, () => currentSession()?.role);
    if (can != null) return can;
    if (n == #tr || n == #trChecked) {
      final key = (a[#key] ?? i.positionalArguments.firstOrNull) as String;
      return coreWord(key, arabic: arabic);
    }
    if (n == #isRtl) return arabic;
    if (n == #locale) return arabic ? 'ar' : 'en';
    if (n == #currentSession) {
      return const SessionSnapshot(
        userId: 'u',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0,
        taxInclusive: false,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: false,
        online: true,
        permissionsLoaded: true,
      );
    }
    if (n == #walkInCheck || n == #seatingCheck) {
      final id = a[#tableId]! as String;
      asked.add(id);
      return id == 't9' ? null : _warning(id, arabic: arabic);
    }
    if (n == #ownOpenTill) return null;
    if (n == #currentTill || n == #refreshTill) {
      return Future<TillView?>.value();
    }
    if (n == #floorLayout) return Future<FloorLayoutView>.value(_layout());
    if (n == #listOpenTickets) return Future<List<TicketView>>.value([]);
    if (n == #listArrivals) return Future<List<BookingView>>.value(_arrivals);
    if (n == #listTransferQueue) {
      return Future<List<TransferQueueView>>.value([]);
    }
    if (n == #seatTable) {
      seated.add(a[#tableId]! as String);
      return Future<void>.value();
    }
    if (n == #mirrorTableStatus) return Future<void>.value();
    final categoryRow = fakeCategoryRowInvocation(i, () => const []);
    if (categoryRow != null) return categoryRow;
    if (n == #listCategories) return Future<List<CategoryView>>.value([]);
    if (n == #listMenuItems) return Future<List<MenuItemView>>.value([]);
    if (n == #decideDraftAct || n == #decideTicketVoid) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    if (n == #listDrafts) return Future<List<DraftView>>.value([]);
    if (n == #cartSetContext || n == #cartLines) {
      return Future<List<CartLineView>>.value([]);
    }
    if (n == #cartContext) return Future<String?>.value();
    if (n == #cartMeta) {
      return Future<CartMeta>.value(const CartMeta(name: ''));
    }
    if (n == #cartTotals) {
      return Future<CartTotals>.value(
        const CartTotals(
          itemCount: 0,
          subtotalMinor: 0,
          discountMinor: 0,
          taxMinor: 0,
          serviceChargeMinor: 0,
          totalMinor: 0,
        ),
      );
    }
    if (n == #cartBillSoFarMinor) return Future<int>.value(0);
    if (n == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (n == #refreshConnectivity) return Future<bool>.value(true);
    if (n == #syncStatus) {
      return SyncStatusView(
        repairedTypes: const [],
        catalogFreshness: const FreshnessView(state: 'fresh'),
        blockedClose: false,
        pendingOutbox: 0,
        deadOutbox: 0,
        blocked: 0,
        freshness: const FreshnessView(state: 'fresh'),
        online: true,
        authPaused: false,
        phase: 'idle',
        assets: AssetSyncView(
          needed: 0,
          missing: 0,
          downloading: false,
          bytesDone: BigInt.zero,
          bytesTotal: BigInt.zero,
        ),
      );
    }
    if (n == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value([]);
    }
    if (n == #tillStats || n == #tillStatsChecked) {
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 0, orderCount: 0),
      );
    }
    if (n == #listItemModifierGroups) {
      return Future<List<ModifierGroupView>>.value([]);
    }
    if (n == #listItemAddons) return Future<List<ItemAddonView>>.value([]);
    if (n == #formatTime) return arabic ? '07:40 م' : '07:40 PM';
    if (n == #clockSkewMinutes) return 0;
    if (n == #appRoute) return AppRoute.order;
    if (n == #isRealtimeSubscribed) return false;
    if (n.toString().contains('"refresh') || n.toString().contains('"cart')) {
      return Future<void>.value();
    }
    return null;
  }
}

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  const dir = '../../design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('$dir/$family-$cut.ttf');
      if (!file.existsSync()) return;
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Future<_Fake> _mount(
  WidgetTester tester, {
  Size size = _till,
  _Fake? fake,
}) async {
  final f = fake ?? _Fake();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final c = ProviderContainer(overrides: [bridgeProvider.overrideWithValue(f)]);
  addTearDown(c.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: MadarTheme.light(),
          locale: Locale(f.arabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Directionality(
            textDirection: f.arabic ? TextDirection.rtl : TextDirection.ltr,
            child: const FloorScreen(),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return f;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Writes the scene to MADAR_SHOTS when it is set.
Future<void> _shot(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  if (_shots.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    return await image.toByteData(format: ui.ImageByteFormat.png);
  });
  final dir = Directory(_shots)..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

String _w(String key, {bool arabic = false}) => coreWord(key, arabic: arabic);

Future<void> _openArrivals(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('floor.arrivals')));
  await _settle(tester);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets("Arrivals shows each guest's phone and notes, as typed", (
    tester,
  ) async {
    await _mount(tester);
    await _openArrivals(tester);
    expect(find.text(_notes), findsOneWidget);
    expect(find.text(_phoneNo), findsOneWidget);
    expect(find.text(_omarNotes), findsOneWidget);
    expect(find.text(_omarPhone), findsOneWidget);
    // Each in its own direction: the English-first note left to right, the
    // Arabic one right to left; a phone number always left to right.
    Text text(String s) => tester.widget<Text>(find.text(s));
    expect(text(_notes).textDirection, TextDirection.ltr);
    expect(text(_omarNotes).textDirection, TextDirection.rtl);
    expect(text(_phoneNo).textDirection, TextDirection.ltr);
    await _shot(tester, 'till-en-arrivals');
  });

  testWidgets("a reserved table shows the guest's notes before Seat this "
      'party', (tester) async {
    await _mount(tester);
    await tester.tap(find.text('T6').first);
    await _settle(tester);
    final notes = find.descendant(
      of: find.byKey(const ValueKey('floor.inspector')),
      matching: find.text(_omarNotes),
    );
    expect(notes, findsOneWidget);
    expect(find.text(_omarPhone), findsOneWidget);
    final seat = find.byKey(const ValueKey('floor.action.seatBooking'));
    expect(
      tester.getTopLeft(notes).dy,
      lessThan(tester.getTopLeft(seat).dy),
      reason: 'read before seating them',
    );
    await _shot(tester, 'till-en-reserved-notes');
  });

  testWidgets('a walk-in at a table booked in 30 minutes is warned; Seat '
      'anyway seats', (tester) async {
    final fake = await _mount(tester);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    // Said on the table before anyone taps Seat.
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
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
      find.descendant(of: modal, matching: find.text(_notes)),
      findsOneWidget,
    );
    expect(find.text(_w('tables.pick_another')), findsOneWidget);
    await _shot(tester, 'till-en-walk-in-warning');
    await tester.tap(find.text(_w('tables.seat_anyway')));
    await _settle(tester);
    expect(fake.seated, ['t4']);
    expect(find.byType(MadarModalBody), findsNothing);
  });

  testWidgets('Pick another table seats nobody and lets go of the table', (
    tester,
  ) async {
    final fake = await _mount(tester);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.seat_and_order')));
    await _settle(tester);
    await tester.tap(find.text(_w('tables.pick_another')));
    await _settle(tester);
    expect(fake.seated, isEmpty);
    expect(find.byType(OrderScreen), findsNothing, reason: 'no order taken');
    expect(find.byKey(const ValueKey('floor.detail.t4')), findsNothing);
    expect(find.byKey(const ValueKey('floor.worklist')), findsOneWidget);
  });

  testWidgets('a walk-in at a Reserved table needs the confirm', (
    tester,
  ) async {
    final fake = await _mount(tester);
    await tester.tap(find.text('T6').first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.walkIn')));
    await _settle(tester);
    // The table is seated like a free one, and says whose it is.
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    // A tap past it does not answer it.
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    expect(fake.seated, isEmpty);
    // "Seat anyway" is the confirm: drawn as one.
    final anyway = tester.widget<MadarButton>(
      find.ancestor(
        of: find.text(_w('tables.seat_anyway')),
        matching: find.byType(MadarButton),
      ),
    );
    expect(anyway.variant, MadarButtonVariant.danger);
    await _shot(tester, 'till-en-reserved-confirm');
    await tester.tap(find.text(_w('tables.seat_anyway')));
    await _settle(tester);
    expect(fake.seated, ['t6']);
  });

  testWidgets('a table with nothing booked soon seats as it always did', (
    tester,
  ) async {
    final fake = await _mount(tester);
    await tester.tap(find.text('T9').first);
    await _settle(tester);
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsNothing);
    expect(fake.seated, ['t9']);
    expect(fake.asked, contains('t9'), reason: 'the core was asked');
  });

  testWidgets('without bookings.read: no phone and no notes, the warning '
      'still shows', (tester) async {
    final fake = await _mount(tester, fake: _Fake(mayReadBookings: false));
    await _openArrivals(tester);
    for (final s in [_notes, _phoneNo, _omarNotes, _omarPhone]) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('Omar'), findsWidgets, reason: 'the booking is listed');
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester);
    await tester.tap(find.text('T6').first);
    await _settle(tester);
    expect(find.text(_omarNotes), findsNothing);
    expect(find.text(_omarPhone), findsNothing);
    await tester.tap(find.byKey(const ValueKey('floor.inspector.close')));
    await _settle(tester);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    expect(find.text('Booked at 08:00 PM for Nadine.'), findsWidgets);
    expect(find.text(_notes), findsNothing);
    expect(find.text(_phoneNo), findsNothing);
    await tester.tap(find.text(_w('tables.seat_anyway')));
    await _settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets('on a phone, the sheet closes and the warning asks', (
    tester,
  ) async {
    final fake = await _mount(tester, size: _phone);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    expect(find.byKey(const ValueKey('floor.walk_in_notice')), findsOneWidget);
    await _shot(tester, 'phone-en-table-sheet');
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    await _shot(tester, 'phone-en-walk-in-warning');
    await tester.tap(find.text(_w('tables.seat_anyway')));
    await _settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets("in Arabic: the words are the floor's, the notes stay as "
      'typed', (tester) async {
    final fake = await _mount(tester, fake: _Fake(arabic: true));
    await _openArrivals(tester);
    expect(find.text(_notes), findsOneWidget, reason: 'never translated');
    await _shot(tester, 'till-ar-arrivals');
    await tester.tapAt(const Offset(1350, 8));
    await _settle(tester);
    await tester.tap(find.text('T6').first);
    await _settle(tester);
    await _shot(tester, 'till-ar-reserved-notes');
    await tester.tap(find.byKey(const ValueKey('floor.inspector.close')));
    await _settle(tester);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.text(_w('tables.seat_anyway', arabic: true)), findsOneWidget);
    expect(find.text(_w('tables.pick_another', arabic: true)), findsOneWidget);
    expect(find.text('متاحة لمدة 30 دقيقة.'), findsOneWidget);
    await _shot(tester, 'till-ar-walk-in-warning');
    await tester.tap(find.text(_w('tables.seat_anyway', arabic: true)));
    await _settle(tester);
    expect(fake.seated, ['t4']);
  });

  testWidgets('phone-sized, in Arabic', (tester) async {
    await _mount(tester, size: _phone, fake: _Fake(arabic: true));
    await _openArrivals(tester);
    await _shot(tester, 'phone-ar-arrivals');
    await tester.tapAt(const Offset(195, 8));
    await _settle(tester);
    await tester.tap(find.text('T4').first);
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('floor.action.seat')));
    await _settle(tester);
    expect(find.byType(MadarModalBody), findsOneWidget);
    await _shot(tester, 'phone-ar-walk-in-warning');
  });
}
