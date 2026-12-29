part of 'shell_render_test.dart';

// ── A booking's alert opens that booking ─────────────────────────────────────
//
// "Booked party due soon" opened Queue › Online, where there is no booking
// (2026-12-29). Its View goes to the Floor: to the party's table where the
// table shows them, else to them in Arrivals, and says so when they are in
// neither.

String _in(int minutes) => _ago(-minutes);

BookingView _omar({
  String id = 'b-1',
  String name = 'Omar',
  String status = 'confirmed',
  String? table = 't9',
}) => BookingView(
  id: id,
  guestName: name,
  partySize: 4,
  startsAt: _in(10),
  endsAt: _in(100),
  heldFrom: _ago(5),
  status: status,
  guestPhone: '',
  tableLabels: [?table?.toUpperCase()],
  tableIds: [?table],
  needsTable: false,
  source: 'public',
);

/// The fixtures' room with T9 [status] and the booking's on it, on the Terrace
/// when [terrace].
FloorLayoutView _roomBooked({
  String status = 'free',
  String booking = 'confirmed',
  int heldSince = 5,
  bool terrace = false,
}) => FloorLayoutView(
  sections: _layout.sections,
  tables: [
    ..._layout.tables.where((t) => t.id != 't9'),
    FloorTableStateView(
      id: 't9',
      sectionId: terrace ? 'sec-out' : 'sec-in',
      label: 'T9',
      seats: 4,
      shape: 'rect',
      status: status,
      posX: 520,
      posY: 210,
      width: 90,
      height: 90,
      rotation: 0,
      heldLockedByOther: false,
      bookingId: 'b-1',
      bookingGuest: 'Omar',
      bookingParty: 4,
      bookingStatus: booking,
      bookingStartsAt: _in(10),
      bookingHeldFrom: _ago(heldSince),
    ),
  ],
);

void bookingAlertMain() {
  Finder onTable() => find.byKey(const ValueKey('floor.detail.t9'));
  Finder inArrivals() => find.byKey(const ValueKey('arrival.shown.b-1'));

  Future<void> rings(
    WidgetTester tester,
    ProviderContainer app, {
    String event = 'booking.arriving',
  }) async {
    app
        .read(alertProvider.notifier)
        .emit(
          AlertCommand.notify(
            title: coreWord('notif.booking_arriving'),
            body: 'Omar · 4',
            tag: '$event:b-1',
          ),
        );
    await _settle(tester);
    tester.takeException(); // the chime has no player in a test
  }

  Future<void> view(WidgetTester tester) async {
    final button = find.text(coreWord('chrome.view'));
    await tester.tap(button);
    await _settle(tester);
    await _settle(tester);
    expect(button, findsNothing, reason: 'looked at');
    expect(find.byType(FloorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  for (final (who, role, size) in [
    ('a cashier on a tablet', 'teller', _ipad),
    ('a cashier on a phone', 'teller', _phone),
    ('a waiter on a tablet', 'waiter', _ipad),
    ('a waiter on a phone', 'waiter', _phone),
  ]) {
    group('a booking is due: $who', () {
      Future<ProviderContainer> mount(
        WidgetTester tester,
        _FakeBridge bridge,
      ) async {
        final app = await _mount(tester, bridge: bridge, size: size);
        await _tab(tester, role == 'waiter' ? 'bills' : 'orders');
        return app;
      }

      testWidgets('its table, in whichever section', (tester) async {
        final app = await mount(
          tester,
          _FakeBridge(role: role)
            ..layout = _roomBooked(terrace: true)
            ..arrivals = [_omar()],
        );
        await rings(tester, app);
        await view(tester);
        expect(onTable(), findsOneWidget);
      });

      testWidgets('seated meanwhile: the table they sit at', (tester) async {
        final bridge = _FakeBridge(role: role)
          ..layout = _roomBooked()
          ..arrivals = [_omar()];
        final app = await mount(tester, bridge);
        await rings(tester, app);
        bridge
          ..layout = _roomBooked(status: 'seated', booking: 'seated')
          ..arrivals = [_omar(status: 'seated')];
        await view(tester);
        expect(onTable(), findsOneWidget);
      });

      testWidgets('no table of their own: them, in Arrivals', (tester) async {
        final app = await mount(
          tester,
          _FakeBridge(role: role)
            ..arrivals = [
              for (var i = 0; i < 12; i++)
                _omar(id: 'other-$i', name: 'Guest $i', table: null),
              _omar(table: null),
            ],
        );
        await rings(tester, app);
        await view(tester);
        expect(inArrivals(), findsOneWidget);
        expect(
          tester.getRect(inArrivals()).bottom,
          lessThanOrEqualTo(size.height),
          reason: 'scrolled to, at the end of a long list',
        );
      });

      testWidgets('somebody else is at their table: them, in Arrivals', (
        tester,
      ) async {
        final app = await mount(
          tester,
          _FakeBridge(role: role)
            ..layout = _roomBooked(status: 'seated')
            ..arrivals = [_omar()],
        );
        await rings(tester, app);
        await view(tester);
        expect(inArrivals(), findsOneWidget);
        expect(onTable(), findsNothing);
      });

      testWidgets('cancelled meanwhile: the Floor, and why', (tester) async {
        final bridge = _FakeBridge(role: role)
          ..layout = _roomBooked()
          ..arrivals = [_omar()];
        final app = await mount(tester, bridge);
        await rings(tester, app);
        bridge
          ..layout = null
          ..arrivals = const [];
        await view(tester);
        expect(_toastSaying(coreWord('bookings.not_today')), findsOneWidget);
        expect(onTable(), findsNothing);
        await _toastTimesOut(tester);
      });
    });
  }

  testWidgets('a booking rings the Floor, and an order still opens the Queue', (
    tester,
  ) async {
    final app = await _mount(
      tester,
      bridge: _FakeBridge()
        ..layout = _roomBooked()
        ..arrivals = [_omar()],
      size: _ipad,
    );
    int ring(String key) => tester
        .widget<MadarRailTab>(
          find.byWidgetPredicate((w) => w is MadarRailTab && w.tab.key == key),
        )
        .tab
        .ring;
    await rings(tester, app);
    expect((ring('floor'), ring('queue')), (1, 0));
    await _tab(tester, 'floor');
    expect(find.text(coreWord('chrome.view')), findsNothing);
    await rings(tester, app, event: 'delivery.created');
    expect(ring('queue'), 2);
    await tester.tap(find.text(coreWord('chrome.view')));
    await _settle(tester);
    expect(find.byType(QueueScreen), findsOneWidget);
  });

  testWidgets('offline, a booking not here yet: the Floor, and why', (
    tester,
  ) async {
    final app = await _mount(
      tester,
      bridge: _FakeBridge(online: false),
      size: _ipad,
    );
    await rings(tester, app);
    await view(tester);
    expect(_toastSaying(coreWord('bookings.unknown')), findsOneWidget);
    await _toastTimesOut(tester);
  });

  testWidgets('the same booking opens again, over a table left open', (
    tester,
  ) async {
    final app = await _mount(
      tester,
      bridge: _FakeBridge()
        ..layout = _roomBooked()
        ..arrivals = [_omar()],
      size: _ipad,
    );
    for (var i = 0; i < 2; i++) {
      await rings(tester, app);
      await view(tester);
      expect(onTable(), findsOneWidget);
      // The first is the device's code in the top bar.
      await tester.tap(find.text('T1').last);
      await _settle(tester);
      expect(onTable(), findsNothing);
    }
  });
}
