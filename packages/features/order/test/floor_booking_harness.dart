// A floor with two booked tables and a free one, and a bridge that records what
// it is asked: the walk-in and the bookings tests share it.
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

const shotsDir = String.fromEnvironment('MADAR_SHOTS');

const Size tillSize = Size(1366, 768);
const Size phoneSize = Size(390, 844);

/// The guest's own words, as the booking form took them.
const nadineNotes = 'Birthday, high chair 🎂 — حساسية من الفول السوداني';
const nadinePhone = '+20 100 123 4567';
const omarNotes = 'نحتفل بعيد ميلاد، كرسي أطفال من فضلك';
const omarPhone = '+20 122 555 0199';

String inMinutes(int minutesFromNow) => DateTime.now()
    .toUtc()
    .add(Duration(minutes: minutesFromNow))
    .toIso8601String();

FloorTableStateView floorTable(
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
  bookingStartsAt: startsIn == null ? null : inMinutes(startsIn),
  bookingHeldFrom: startsIn == null ? null : inMinutes(startsIn - 15),
  bookingNotes: notes,
  bookingPhone: phone,
);

/// T4: Nadine at 20:00, half an hour away. T6: Omar, his hold already begun
/// (Reserved). T9: nothing booked.
FloorLayoutView bookedFloor() => FloorLayoutView(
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
    floorTable(
      't4',
      40,
      guest: 'Nadine',
      startsIn: 30,
      notes: nadineNotes,
      phone: nadinePhone,
    ),
    floorTable(
      't6',
      260,
      guest: 'Omar',
      startsIn: 10,
      notes: omarNotes,
      phone: omarPhone,
    ),
    floorTable('t9', 480),
  ],
);

WalkInWarningView walkInWarning(String table, {required bool arabic}) =>
    switch (table) {
      't4' => WalkInWarningView(
        tableId: 't4',
        bookingId: 'b-t4',
        guestName: 'Nadine',
        startsAt: inMinutes(30),
        freeMinutes: 30,
        reserved: false,
        headline: arabic
            ? 'محجوزة الساعة 08:00 م باسم Nadine.'
            : 'Booked at 08:00 PM for Nadine.',
        detail: arabic ? 'متاحة لمدة 30 دقيقة.' : 'Free for 30 min.',
        notes: nadineNotes,
        guestPhone: nadinePhone,
      ),
      _ => WalkInWarningView(
        tableId: table,
        bookingId: 'b-$table',
        guestName: 'Omar',
        startsAt: inMinutes(10),
        freeMinutes: 10,
        reserved: true,
        headline: arabic
            ? 'محجوزة الساعة 07:40 م باسم Omar.'
            : 'Booked at 07:40 PM for Omar.',
        detail: arabic ? 'متاحة لمدة 10 دقائق.' : 'Free for 10 min.',
        notes: omarNotes,
        guestPhone: omarPhone,
      ),
    };

final bookedArrivals = [
  BookingView(
    id: 'b-t6',
    guestName: 'Omar',
    partySize: 4,
    startsAt: inMinutes(10),
    endsAt: inMinutes(100),
    heldFrom: inMinutes(-5),
    status: 'confirmed',
    guestPhone: omarPhone,
    notes: omarNotes,
    tableLabels: const ['T6'],
    tableIds: const ['t6'],
    needsTable: false,
    source: 'public',
  ),
  BookingView(
    id: 'b-t4',
    guestName: 'Nadine',
    partySize: 4,
    startsAt: inMinutes(30),
    endsAt: inMinutes(120),
    heldFrom: inMinutes(15),
    status: 'confirmed',
    guestPhone: nadinePhone,
    notes: nadineNotes,
    tableLabels: const ['T4'],
    tableIds: const ['t4'],
    needsTable: false,
    source: 'public',
  ),
];

final omarWithNoTable = BookingView(
  id: 'b-t6',
  guestName: 'Omar',
  partySize: 4,
  startsAt: inMinutes(10),
  endsAt: inMinutes(100),
  heldFrom: inMinutes(-5),
  status: 'seated',
  guestPhone: omarPhone,
  tableLabels: const [],
  tableIds: const [],
  needsTable: true,
  source: 'public',
);

final omarAtHisTable = BookingView(
  id: 'b-t6',
  guestName: 'Omar',
  partySize: 4,
  startsAt: inMinutes(10),
  endsAt: inMinutes(100),
  heldFrom: inMinutes(-5),
  status: 'seated',
  guestPhone: omarPhone,
  tableLabels: const ['T6'],
  tableIds: const ['t6'],
  needsTable: false,
  source: 'public',
);

/// T6 with Omar at it.
FloorTableStateView omarsTable() => FloorTableStateView(
  id: 't6',
  sectionId: 's',
  label: 'T6',
  seats: 4,
  shape: 'circle',
  status: 'seated',
  posX: 260,
  posY: 60,
  width: 90,
  height: 90,
  rotation: 0,
  heldLockedByOther: false,
  seatedAt: inMinutes(-5),
  bookingId: 'b-t6',
  bookingGuest: 'Omar',
  bookingParty: 4,
  bookingStatus: 'seated',
  bookingStartsAt: inMinutes(10),
  bookingHeldFrom: inMinutes(-5),
  bookingNotes: omarNotes,
  bookingPhone: omarPhone,
);

class FloorFake implements MadarBridge {
  FloorFake({
    this.mayReadBookings = true,
    this.arabic = false,
    this.busy,
    this.held = const {Cap.bookingsCreate, Cap.bookingsEdit},
  });

  /// The booking rights the person holds besides reading.
  final Set<String> held;

  /// Why T6, booked for Omar, cannot be used now.
  String? busy;

  /// The next seating finds the table taken since the screen was drawn.
  bool takenMeanwhile = false;

  /// What the next ask of the server fails with.
  MadarError? refuse;

  /// The free tables besides Omar's own, best fit first.
  List<SeatOptionView> options = const [
    SeatOptionView(tableIds: ['t9'], label: 'T9', seats: 4, tooSmall: false),
    SeatOptionView(tableIds: ['t2'], label: 'T2', seats: 2, tooSmall: true),
  ];

  /// The unpaid bill on Omar's table, said before "they've left".
  String? owed;

  /// Every table is taken: T9 may be given up too.
  bool full = false;

  /// Omar was seated with no table.
  bool omarNowhere = false;

  /// Omar was seated at T6; [undoOwed] is on the table by now.
  bool omarSeated = false;
  String? undoOwed;

  /// T6 was given to somebody else while he was "seated".
  bool undoLosesTable = false;

  /// Seatings taken back: the booking, and "others sit there".
  final List<(String, bool)> undone = [];

  /// Every toast raised.
  final List<String> said = [];

  /// Tables given because the party there left.
  final List<String> left = [];

  /// What is said of the 06:00 PM pick.
  String? timeNote;

  /// Bookings seated: the tables, and "they're already here".
  final List<(String, String, bool)> parties = [];
  final List<NewBookingInput> booked = [];
  final List<Map<Symbol, dynamic>> moved = [];
  final List<Uri> dialled = [];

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
    if (n == #can && (a[#cap] as String).startsWith('bookings.')) {
      return held.contains(a[#cap]);
    }
    if (n == #seatOptions) {
      final id = a[#bookingId]! as String;
      final own = id.substring(2);
      return Future<SeatOptionsView>.value(
        SeatOptionsView(
          bookingId: id,
          guestName: own == 't6' ? 'Omar' : 'Nadine',
          partySize: 4,
          tableIds: [own],
          tableLabel: own.toUpperCase(),
          busy: busy,
          options: full ? const [] : options,
          taken: [
            if (busy != null)
              SeatTakenView(
                tableIds: [own],
                label: own.toUpperCase(),
                action: floorWord('tables.they_left', arabic: arabic),
                note: owed,
              ),
            if (full)
              SeatTakenView(
                tableIds: const ['t9'],
                label: 'T9',
                action: floorWord('tables.cleared_seat', arabic: arabic),
              ),
          ],
          sitting: busy == null
              ? const []
              : const [
                  SeatOptionView(
                    tableIds: ['t6'],
                    label: 'T6',
                    seats: 4,
                    tooSmall: false,
                  ),
                ],
        ),
      );
    }
    if (n == #unseatCheck) {
      if (refuse case final e?) return Future<UnseatView>.error(e);
      return Future<UnseatView>.value(
        UnseatView(
          bookingId: a[#bookingId]! as String,
          guestName: 'Omar',
          tableLabel: 'T6',
          owed: undoOwed,
        ),
      );
    }
    if (n == #unseatBooking) {
      undone.add((a[#bookingId]! as String, a[#keepTable]! as bool));
      omarSeated = false;
      return Future<bool>.value(!undoLosesTable);
    }
    if (n == #seatBookingAt) {
      if (takenMeanwhile) {
        takenMeanwhile = false;
        return Future<void>.error(
          MadarError.server(
            status: 409,
            code: 'BOOKED_TABLE_BUSY',
            detail: busy ?? 'T6 has a party at it.',
          ),
        );
      }
      if (a[#theyLeft]! as bool) {
        left.add((a[#tableIds]! as List<String>).join('+'));
        return Future<void>.value();
      }
      parties.add((
        a[#bookingId]! as String,
        (a[#tableIds]! as List<String>).join('+'),
        a[#alreadyHere]! as bool,
      ));
      return Future<void>.value();
    }
    if (n == #bookingTimes || n == #createBooking || n == #moveBooking) {
      if (refuse case final e?) {
        if (n == #bookingTimes) {
          return Future<BookingDayView>.error(e);
        }
        return Future<BookingView>.error(e);
      }
    }
    if (n == #bookingTimes) {
      final date = a[#date] as String? ?? '2026-12-28';
      return Future<BookingDayView>.value(
        BookingDayView(
          date: date,
          times: [
            for (final (h, open) in [(18, true), (19, true), (20, false)])
              BookingTimeView(
                startsAt: '2099-12-28T$h:00:00Z',
                label: '0${h - 12}:00 PM',
                available: open,
                tableIds: open ? const ['t9'] : const [],
                tableLabel: open ? 'T9' : '',
                note: h == 18 ? timeNote : null,
              ),
          ],
        ),
      );
    }
    if (n == #createBooking) {
      booked.add(a[#input]! as NewBookingInput);
      return Future<BookingView>.value(bookedArrivals.first);
    }
    if (n == #moveBooking) {
      moved.add(a);
      return Future<BookingView>.value(bookedArrivals.first);
    }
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
      return id == 't9' ? null : walkInWarning(id, arabic: arabic);
    }
    if (n == #ownOpenTill) return null;
    if (n == #currentTill || n == #refreshTill) {
      return Future<TillView?>.value();
    }
    if (n == #floorLayout) {
      final f = bookedFloor();
      return Future<FloorLayoutView>.value(
        FloorLayoutView(
          sections: f.sections,
          tables: [
            for (final t in f.tables)
              if (omarSeated && t.id == 't6') omarsTable() else t,
          ],
        ),
      );
    }
    if (n == #listOpenTickets) return Future<List<TicketView>>.value([]);
    if (n == #listArrivals) {
      return Future<List<BookingView>>.value([
        if (omarNowhere) omarWithNoTable,
        if (omarSeated) omarAtHisTable,
        ...bookedArrivals.skip(omarNowhere || omarSeated ? 1 : 0),
      ]);
    }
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

Future<void> loadFloorFonts() async {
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

Future<FloorFake> mountFloor(
  WidgetTester tester, {
  Size size = tillSize,
  FloorFake? fake,
}) async {
  final f = fake ?? FloorFake();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(f),
      externalLinkOpenerProvider.overrideWithValue(
        (uri) async => f.dialled.add(uri),
      ),
    ],
  );
  addTearDown(c.dispose);
  c.listen(appToastProvider, (_, t) {
    if (t != null) f.said.add(t.text);
  });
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
  await settle(tester);
  return f;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Writes the scene to MADAR_SHOTS when it is set.
Future<void> shot(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  if (shotsDir.isEmpty) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    return await image.toByteData(format: ui.ImageByteFormat.png);
  });
  final dir = Directory(shotsDir)..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

String floorWord(String key, {bool arabic = false}) =>
    coreWord(key, arabic: arabic);

Future<void> openArrivals(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('floor.arrivals')));
  await settle(tester);
}
