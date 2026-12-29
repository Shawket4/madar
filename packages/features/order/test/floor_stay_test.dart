// How long a table is taken, on the floor (phase B3): the end the core worked
// out, "Over by", "Needed by", "Staying longer", the suggested table in the
// warning, and the warning in the table picker and before a booked party sits
// at another table. The core decides all of it; these pin what the till shows
// and sends.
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

String _at(int minutesFromNow) => DateTime.now()
    .toUtc()
    .add(Duration(minutes: minutesFromNow))
    .toIso8601String();

FloorTableStateView _table(
  String id,
  double x, {
  String status = 'free',
  int? until,
  String? overBy,
  int? over,
  String? neededBy,
  bool set = false,
}) => FloorTableStateView(
  id: id,
  sectionId: 's',
  label: id.toUpperCase(),
  seats: 4,
  shape: 'circle',
  status: status,
  posX: x,
  posY: 60,
  width: 120,
  height: 120,
  rotation: 0,
  heldLockedByOther: false,
  seatedAt: status == 'seated' ? _at(-100) : null,
  covers: status == 'seated' ? 2 : null,
  plannedEndAt: until == null ? null : _at(until),
  overBy: overBy,
  overByMinutes: over,
  neededBy: neededBy,
  staySetAt: set ? _at(-5) : null,
);

/// T1: over by 10. T2: till later, needed by Nadine. T4: free, booked soon.
/// T9: free, nothing booked.
FloorLayoutView _layout({
  required bool arabic,
  List<ClashAlertView>? clashes,
  int over = 10,
}) => FloorLayoutView(
  clashes: clashes,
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
      't1',
      20,
      status: 'seated',
      until: -over,
      over: over,
      overBy: arabic ? 'تجاوزوا الوقت بـ 10 دقائق' : 'Over by 10 min',
    ),
    _table(
      't2',
      220,
      status: 'seated',
      until: 60,
      set: true,
      neededBy: arabic ? 'مطلوبة الساعة 08:00 م' : 'Needed by 08:00 PM',
    ),
    _table('t4', 420),
    _table('t9', 620),
  ],
);

WalkInWarningView _warning({required bool arabic, String? suggested}) =>
    WalkInWarningView(
      tableId: 't4',
      bookingId: 'b-nadine',
      guestName: 'Nadine',
      startsAt: _at(30),
      freeMinutes: 30,
      reserved: false,
      headline: arabic
          ? 'محجوزة الساعة 08:00 م باسم Nadine.'
          : 'Booked at 08:00 PM for Nadine.',
      detail: arabic ? 'متاحة لمدة 30 دقيقة.' : 'Free for 30 min.',
      suggestedTableId: suggested,
      suggestedTableLabel: suggested?.toUpperCase(),
    );

final BookingView _omar = _booking('confirmed');

BookingView _booking(String status, {String? notes, String phone = ''}) =>
    BookingView(
      id: 'b-omar',
      guestName: 'Omar',
      partySize: 3,
      startsAt: _at(0),
      endsAt: _at(90),
      heldFrom: _at(-15),
      status: status,
      notes: notes,
      guestPhone: phone,
      tableLabels: const ['T7'],
      tableIds: const ['t7'],
      needsTable: false,
      source: 'public',
    );

/// Omar's T1 has a party past its time; T9 is free.
ClashAlertView _clash({
  bool arabic = false,
  bool urgent = false,
  bool chosen = false,
  bool waiting = false,
}) {
  ClashChoiceView way(String kind, String key, [String? to]) => ClashChoiceView(
    kind: kind,
    label: coreWord(key, arabic: arabic).replaceAll('{table}', 'T9'),
    tableId: to,
    tableLabel: to?.toUpperCase(),
  );
  final give = chosen
      ? way('ask_then_move_booking', 'tables.clash_ask', 't9')
      : way('move_booking', 'tables.clash_give', 't9');
  final move = way('move_party', 'tables.clash_move_party', 't9');
  return ClashAlertView(
    bookingId: 'b-omar',
    guestName: 'Omar',
    partySize: 3,
    tableId: 't1',
    tableLabel: 'T1',
    urgent: urgent,
    headline:
        coreWord(
              urgent ? 'tables.clash_here' : 'tables.clash_soon',
              arabic: arabic,
            )
            .replaceAll('{table}', 'T1')
            .replaceAll('{name}', 'Omar')
            .replaceAll('{time}', arabic ? '08:00 م' : '08:00 PM'),
    detail: coreWord(
      'tables.free_about',
      arabic: arabic,
    ).replaceAll('{time}', arabic ? '08:25 م' : '08:25 PM'),
    chosen: chosen ? coreWord('bookings.chose_table', arabic: arabic) : null,
    waiting: waiting,
    choices: [
      if (chosen) ...[move, give] else ...[give, move],
      way('wait', 'tables.clash_wait'),
    ],
  );
}

class _Fake implements MadarBridge {
  _Fake({this.arabic = false, this.suggested = 't9'});

  /// What the core says stands in a booking's way; null: nothing.
  List<ClashAlertView>? clashes;
  BookingView omar = _omar;

  /// How long T1 is past its time.
  int over = 10;

  /// What the core does with "They're here".
  VoidCallback? onHere;

  final String? suggested;
  final bool arabic;
  final List<String> seated = [];
  final List<(String, int?, String?)> asked = [];
  final List<String> sent = [];

  @override
  dynamic noSuchMethod(Invocation i) {
    final n = i.memberName;
    final a = i.namedArguments;
    if (n == #can && a[#cap] == Cap.bookingsRead) return true;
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
    WalkInWarningView? soon() => a[#tableId] == 't4'
        ? _warning(arabic: arabic, suggested: suggested)
        : null;
    if (n == #walkInCheck) return soon();
    if (n == #seatingCheck) {
      asked.add((
        a[#tableId]! as String,
        a[#covers] as int?,
        a[#bookingId] as String?,
      ));
      return soon();
    }
    if (n == #stayTimes) {
      return [
        for (final m in const [15, 30])
          StayTimeView(at: 'at+$m', label: '08:$m PM'),
      ];
    }
    if (n == #stayLonger) {
      sent.add('${a[#tableId]} +${a[#minutes]}');
      return Future<void>.value();
    }
    if (n == #stayUntil) {
      sent.add('${a[#tableId]} ${a[#at]}');
      return Future<void>.value();
    }
    if (n == #stayUsual) {
      sent.add('${a[#tableId]} usual');
      return Future<void>.value();
    }
    if (n == #bookingArrived) {
      sent.add('${a[#bookingId]} here');
      onHere?.call();
      return Future<void>.value();
    }
    if (n == #clashWait) {
      sent.add('${a[#bookingId]} waits');
      return null;
    }
    if (n == #giveBookingTable) {
      sent.add('${a[#bookingId]} gets ${a[#tableId]}');
      return Future<void>.value();
    }
    if (n == #swapFloorTables) {
      sent.add('${a[#tableA]} to ${a[#tableB]}');
      return Future<void>.value();
    }
    if (n == #seatOptions) {
      return Future<SeatOptionsView>.value(
        SeatOptionsView(
          bookingId: omar.id,
          guestName: omar.guestName,
          partySize: omar.partySize,
          tableIds: omar.tableIds,
          tableLabel: omar.tableLabels.first,
          options: const [],
          taken: const [],
          sitting: const [],
        ),
      );
    }
    if (n == #seatBookingAt) {
      final at = (a[#tableIds]! as List<String>).join('+');
      sent.add('${a[#bookingId]} at $at');
      return Future<void>.value();
    }
    if (n == #ownOpenTill) return null;
    if (n == #currentTill || n == #refreshTill) {
      return Future<TillView?>.value();
    }
    if (n == #floorLayout) {
      return Future<FloorLayoutView>.value(
        _layout(arabic: arabic, clashes: clashes, over: over),
      );
    }
    if (n == #listOpenTickets) return Future<List<TicketView>>.value([]);
    if (n == #listArrivals) return Future<List<BookingView>>.value([omar]);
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
  Widget home = const FloorScreen(),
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
            child: home,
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

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await _settle(tester);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('a party past its time reads Over by, on the plan and in the '
      'inspector, and nothing pops up', (tester) async {
    await _mount(tester);
    expect(find.byType(MadarModalBody), findsNothing);
    expect(find.text('+10m'), findsOneWidget, reason: 'on the plan');
    await _tap(tester, find.text('T1').first);
    final said = find.descendant(
      of: _key('floor.stay'),
      matching: find.text('Over by 10 min'),
    );
    expect(said, findsOneWidget);
    await _shot(tester, 'till-en-over-by');
  });

  for (final arabic in [false, true]) {
    testWidgets('however long past its time, the table says so on the plan: '
        '${arabic ? 'ar' : 'en'}', (tester) async {
      for (final (over, width) in [
        for (final o in [9, 59, 60, 86, 659, 1500])
          for (final w in [1000.0, 1100.0, 1280.0]) (o, w),
      ]) {
        final fake = _Fake(arabic: arabic)..over = over;
        await _mount(tester, fake: fake, size: Size(width, 720));
        expect(
          find.textContaining(RegExp(r'^\+\d')),
          findsOneWidget,
          reason: '$over minutes, $width wide',
        );
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('a table the next party needs says by when', (tester) async {
    await _mount(tester);
    await _tap(tester, find.text('T2').first);
    expect(find.text('Needed by 08:00 PM'), findsWidgets);
    expect(find.text('Until 07:40 PM'), findsOneWidget);
    await _shot(tester, 'till-en-needed-by');
  });

  testWidgets('Staying longer: half an hour, an hour, a set time, and back', (
    tester,
  ) async {
    final fake = await _mount(tester);
    await _tap(tester, find.text('T1').first);
    await _tap(tester, _key('floor.action.stay'));
    // Nothing was set yet, so there is nothing to go back from.
    expect(_key('stay.usual'), findsNothing);
    await _shot(tester, 'till-en-staying-longer');
    await _tap(tester, _key('stay.30'));
    expect(fake.sent, ['t1 +30']);
    await _tap(tester, _key('floor.action.stay'));
    await _tap(tester, _key('stay.60'));
    await _tap(tester, _key('floor.action.stay'));
    await _tap(tester, find.text('08:30 PM'));
    await _tap(tester, _key('floor.inspector.close'));
    await _tap(tester, find.text('T2').first);
    await _tap(tester, _key('floor.action.stay'));
    await _tap(tester, _key('stay.usual'));
    expect(fake.sent, ['t1 +30', 't1 +60', 't1 at+30', 't2 usual']);
  });

  testWidgets('closing Staying longer sends nothing', (tester) async {
    final fake = await _mount(tester);
    await _tap(tester, find.text('T1').first);
    await _tap(tester, _key('floor.action.stay'));
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester);
    expect(_key('stay.30'), findsNothing);
    expect(fake.sent, isEmpty);
  });

  testWidgets(
    'the warning offers a table that would do, and seats them there',
    (tester) async {
      final fake = await _mount(tester);
      await _tap(tester, find.text('T4').first);
      await _tap(tester, _key('floor.action.seat'));
      expect(fake.asked.last, ('t4', 4, null));
      expect(fake.seated, isEmpty);
      await _shot(tester, 'till-en-suggested-table');
      await _tap(tester, _key('walk_in.suggested'));
      expect(fake.seated, ['t9']);
    },
  );

  testWidgets('with no table to suggest, Seat anyway and Pick another stay', (
    tester,
  ) async {
    final fake = _Fake(suggested: null);
    await _mount(tester, fake: fake);
    await _tap(tester, find.text('T4').first);
    await _tap(tester, _key('floor.action.seat'));
    expect(_key('walk_in.suggested'), findsNothing);
    await _tap(tester, find.text(_w('tables.seat_anyway')));
    expect(fake.seated, ['t4']);
  });

  testWidgets('a booked party sat at another table booked soon is asked about; '
      'one with nothing soon is not', (tester) async {
    final fake = await _mount(tester);
    await _tap(tester, find.text('T4').first);
    await _tap(tester, _key('floor.action.seatBooking'));
    await _tap(tester, find.text('Omar').last);
    expect(fake.asked.last, ('t4', 3, 'b-omar'));
    expect(fake.sent, isEmpty, reason: 'nothing happens before the answer');
    await _tap(tester, find.text(_w('tables.pick_another')));
    expect(fake.sent, isEmpty);
    await _tap(tester, find.text('T9').first);
    await _tap(tester, _key('floor.action.seatBooking'));
    await _tap(tester, find.text('Omar').last);
    expect(find.byType(MadarModalBody), findsNothing);
    expect(fake.sent, ['b-omar at t9']);
  });

  testWidgets("the Sell screen's table picker warns the same way", (
    tester,
  ) async {
    TablePick? picked;
    var closed = 0;
    final opener = Consumer(
      builder: (context, ref, _) => Center(
        child: TextButton(
          onPressed: () async {
            await ref.read(orderProvider.notifier).loadFloor();
            if (!context.mounted) return;
            picked = await showTablePickerSheet(context, ref);
            closed++;
          },
          child: const Text('open'),
        ),
      ),
    );
    await _mount(tester, home: Material(child: opener));
    await _tap(tester, find.text('open'));
    await _tap(tester, find.text('T4').first);
    expect(find.text('Booked at 08:00 PM for Nadine.'), findsOneWidget);
    // Another one: the room is still there to point at.
    await _tap(tester, find.text(_w('tables.pick_another')));
    expect((picked, closed), (null, 0));
    await _tap(tester, find.text('T4').first);
    await _tap(tester, _key('walk_in.suggested'));
    expect((picked?.tableId, picked?.label, closed), ('t9', 'T9', 1));
    await _tap(tester, find.text('open'));
    await _tap(tester, find.text('T4').first);
    await _tap(tester, find.text(_w('tables.seat_anyway')));
    expect((picked?.tableId, closed), ('t4', 2));
    await _tap(tester, find.text('open'));
    await _tap(tester, find.text('T9').first);
    expect((picked?.tableId, closed), ('t9', 3), reason: 'nothing booked');
  });

  testWidgets('in Arabic, till and phone', (tester) async {
    final fake = await _mount(tester, fake: _Fake(arabic: true));
    await _tap(tester, find.text('T1').first);
    expect(find.text('تجاوزوا الوقت بـ 10 دقائق'), findsWidgets);
    await _tap(tester, _key('floor.action.stay'));
    await _shot(tester, 'till-ar-staying-longer');
    await _tap(tester, _key('stay.30'));
    expect(fake.sent, ['t1 +30']);
  });

  testWidgets('phone-sized, in Arabic', (tester) async {
    final fake = _Fake(arabic: true);
    await _mount(tester, size: _phone, fake: fake);
    await _tap(tester, find.text('T1').first);
    await _tap(tester, _key('floor.action.stay'));
    await _shot(tester, 'phone-ar-staying-longer');
    await _tap(tester, _key('stay.60'));
    expect(fake.sent, ['t1 +60']);
  });

  // ── A booked table that is not free ────────────────────────────────────────

  _Fake clashing(ClashAlertView a, {bool arabic = false}) =>
      _Fake(arabic: arabic)..clashes = [a];

  testWidgets(
    'a clash is said over any screen, once, and leads to the choices',
    (tester) async {
      final fake = await _mount(
        tester,
        fake: clashing(_clash()),
        home: const ClashWatch(child: Text('selling')),
      );
      final c = ProviderScope.containerOf(tester.element(find.text('selling')));
      final toast = c.read(appToastProvider);
      expect(toast?.text, 'T1 will not be free for Omar at 08:00 PM.');
      expect(
        find.byType(MadarModalBody),
        findsNothing,
        reason: 'not in the way',
      );
      c.read(appToastProvider.notifier).runAction();
      await _settle(tester);
      await _tap(tester, _key('clash.move_booking'));
      expect(fake.sent, ['b-omar gets t9']);

      // A minute later the same alert is not said again; a worse one is.
      c
          .read(appToastProvider.notifier)
          .dismiss(c.read(appToastProvider)?.id ?? 0);
      await tester.pump(const Duration(seconds: 61));
      await _settle(tester);
      expect(c.read(appToastProvider), isNull);
      fake.clashes = [_clash(urgent: true)];
      await tester.pump(const Duration(seconds: 61));
      await _settle(tester);
      expect(
        c.read(appToastProvider)?.text,
        'Omar is here. T1 is still taken.',
      );
    },
  );

  testWidgets('no floor, no alert; and the screens inside keep their state', (
    tester,
  ) async {
    final inside = GlobalKey();
    Widget watch({required bool on}) => ClashWatch(
      on: on,
      child: SizedBox(
        key: const ValueKey('in'),
        child: Text('x', key: inside),
      ),
    );
    late StateSetter turn;
    var on = false;
    await _mount(
      tester,
      fake: clashing(_clash()),
      home: StatefulBuilder(
        builder: (_, set) {
          turn = set;
          return watch(on: on);
        },
      ),
    );
    final c = ProviderScope.containerOf(tester.element(find.text('x')));
    expect(c.read(appToastProvider), isNull);
    final before = tester.element(_key('in'));
    turn(() => on = true);
    await _settle(tester);
    expect(c.read(appToastProvider), isNotNull);
    expect(tester.element(_key('in')), same(before));
  });

  testWidgets('the floor keeps the alert in sight, with every way out', (
    tester,
  ) async {
    final fake = await _mount(tester, fake: clashing(_clash()));
    await _shot(tester, 'till-en-clash-banner');
    await _tap(tester, _key('clash.b-omar'));
    await _shot(tester, 'till-en-clash-sheet');
    await _tap(tester, _key('clash.move_party'));
    expect(fake.sent, ['t1 to t9']);
    await _tap(tester, _key('clash.b-omar'));
    await _tap(tester, _key('clash.wait'));
    expect(fake.sent.last, 'b-omar waits');
    // Closed without an answer: nothing is sent.
    final before = fake.sent.length;
    await _tap(tester, _key('clash.b-omar'));
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);
    expect(fake.sent, hasLength(before));
  });

  testWidgets('a guest who chose the table is asked before they are moved', (
    tester,
  ) async {
    final fake = await _mount(tester, fake: clashing(_clash(chosen: true)));
    await _tap(tester, _key('clash.b-omar'));
    expect(find.text('CHOSE THIS TABLE'), findsOneWidget);
    await _tap(tester, _key('clash.ask_then_move_booking'));
    expect(fake.sent, isEmpty);
    expect(find.text('Did Omar say yes to T9?'), findsOneWidget);
    await _tap(tester, find.text(_w('common.cancel')));
    expect(fake.sent, isEmpty, reason: 'they said no');
    await _tap(tester, _key('clash.b-omar'));
    await _tap(tester, _key('clash.ask_then_move_booking'));
    await _tap(tester, find.text('Give them T9'));
    expect(fake.sent, ['b-omar gets t9']);
  });

  testWidgets("They're here: from the bookings list, and then it says so", (
    tester,
  ) async {
    final fake = await _mount(tester);
    await _tap(tester, _key('floor.arrivals'));
    await _tap(tester, _key('arrival.here.b-omar'));
    expect(fake.sent, ['b-omar here']);
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);

    await tester.pumpWidget(const SizedBox());
    final late = await _mount(
      tester,
      fake: _Fake()
        ..omar = BookingView(
          id: 'b-omar',
          guestName: 'Omar',
          partySize: 3,
          startsAt: _at(0),
          endsAt: _at(90),
          heldFrom: _at(-15),
          status: 'confirmed',
          guestPhone: '01001234567',
          tableLabels: const ['T7'],
          tableIds: const ['t7'],
          needsTable: false,
          source: 'public',
          chosen: 'Chose this table',
          arrivedAt: _at(-2),
          onTheWay: 'On the way, about 08:10 PM',
        ),
    );
    await _tap(tester, _key('floor.arrivals'));
    expect(_key('arrival.here.b-omar'), findsNothing);
    expect(find.text('HERE, WAITING'), findsOneWidget);
    expect(find.text('CHOSE THIS TABLE'), findsOneWidget);
    expect(find.textContaining('ON THE WAY'), findsNothing);
    await _shot(tester, 'till-en-arrivals');
    expect(late.sent, isEmpty);
  });

  _Fake noShow({bool arabic = false, bool taken = false}) {
    final f = _Fake(
      arabic: arabic,
    )..omar = _booking('no_show', notes: 'By the window', phone: '01001234567');
    return f
      ..onHere = () {
        f.omar = _booking(
          'confirmed',
          notes: 'By the window',
          phone: '01001234567',
        );
        if (taken) f.clashes = [_clash(arabic: arabic, urgent: true)];
      };
  }

  testWidgets('a no-show who walks in is seated from the same list', (
    tester,
  ) async {
    final fake = await _mount(tester, fake: noShow());
    await _tap(tester, _key('floor.arrivals'));
    expect(find.text(_w('tables.no_show').toUpperCase()), findsOneWidget);
    expect(
      find.widgetWithText(MadarButton, _w('tables.no_show')),
      findsNothing,
      reason: 'they are one already',
    );
    expect(find.textContaining('By the window'), findsOneWidget);
    await _shot(tester, 'till-en-no-show');
    // One tap on the row: back, and at their own table.
    await _tap(tester, find.text('Omar'));
    expect(fake.sent, ['b-omar here', 'b-omar at t7']);
  });

  testWidgets('a no-show brought back keeps waiting on the list', (
    tester,
  ) async {
    final fake = await _mount(tester, fake: noShow());
    await _tap(tester, _key('floor.arrivals'));
    await _tap(tester, _key('arrival.here.b-omar'));
    expect(fake.sent, ['b-omar here']);
    expect(
      find.widgetWithText(MadarButton, _w('tables.no_show')),
      findsOneWidget,
      reason: 'still on the list, expected again',
    );
    expect(find.textContaining('By the window'), findsOneWidget);
  });

  for (final arabic in [false, true]) {
    testWidgets('a no-show whose table has gone is offered another at once'
        '${arabic ? ', in Arabic' : ''}', (tester) async {
      final fake = await _mount(
        tester,
        size: arabic ? _phone : _till,
        fake: noShow(arabic: arabic, taken: true),
      );
      await _tap(tester, _key('floor.arrivals'));
      await _shot(tester, 'no-show-${arabic ? 'ar' : 'en'}');
      await _tap(tester, _key('arrival.here.b-omar'));
      await _shot(tester, 'no-show-taken-${arabic ? 'ar' : 'en'}');
      await _tap(tester, _key('clash.move_booking'));
      expect(fake.sent, ['b-omar here', 'b-omar gets t9']);
    });
  }

  testWidgets('Arabic and a phone', (tester) async {
    await _mount(
      tester,
      size: _phone,
      fake: clashing(
        _clash(arabic: true, urgent: true, chosen: true),
        arabic: true,
      ),
    );
    await _shot(tester, 'phone-ar-clash-banner');
    await _tap(tester, _key('clash.b-omar'));
    await _shot(tester, 'phone-ar-clash-sheet');
    await tester.tapAt(const Offset(5, 5));
    await _settle(tester);
    await _tap(tester, _key('floor.arrivals'));
    await _shot(tester, 'phone-ar-arrivals');
  });
}
