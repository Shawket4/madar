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
import 'package:feature_order/src/tables_screen.dart'
    show TablePick, showTablePickerSheet;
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
FloorLayoutView _layout({required bool arabic}) => FloorLayoutView(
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
      until: -10,
      over: 10,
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

final _omar = BookingView(
  id: 'b-omar',
  guestName: 'Omar',
  partySize: 3,
  startsAt: _at(0),
  endsAt: _at(90),
  heldFrom: _at(-15),
  status: 'confirmed',
  guestPhone: null,
  tableLabels: const ['T7'],
  tableIds: const ['t7'],
  needsTable: false,
  source: 'public',
);

class _Fake implements MadarBridge {
  _Fake({this.arabic = false, this.suggested = 't9'});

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
    if (n == #seatBooking) {
      sent.add('${a[#bookingId]} at ${a[#tableId]}');
      return Future<void>.value();
    }
    if (n == #ownOpenTill) return null;
    if (n == #currentTill || n == #refreshTill) {
      return Future<TillView?>.value();
    }
    if (n == #floorLayout)
      return Future<FloorLayoutView>.value(_layout(arabic: arabic));
    if (n == #listOpenTickets) return Future<List<TicketView>>.value([]);
    if (n == #listArrivals) return Future<List<BookingView>>.value([_omar]);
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
    expect(find.text('Over by 10 min'), findsOneWidget);
    await _tap(tester, find.text('T1').first);
    final said = find.descendant(
      of: _key('floor.stay'),
      matching: find.text('Over by 10 min'),
    );
    expect(said, findsOneWidget);
    await _shot(tester, 'till-en-over-by');
  });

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

  testWidgets('the Sell screen\'s table picker warns the same way', (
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
}
