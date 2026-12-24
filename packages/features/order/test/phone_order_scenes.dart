// A caller's order: the phone tile, the form, the caller's cart, and every way
// placing it can end. The bridge here is the core's contract restated: one
// caller per cart, parked, cleared and sold with it; the total is only ever
// what the "server" says.
//
// `--dart-define=MADAR_RENDER=true` writes the pictures to
// `build/render/phone/`.
part of 'sell_render_test.dart';

class _PhoneBridge extends _SizeBridge {
  _PhoneBridge({super.rtl, this.on = true, bool lines = true}) {
    if (!lines) carts[null] = [];
  }

  bool on;
  PhoneDraft? caller;

  /// Every write of the caller the core was given.
  final List<PhoneDraft?> kept = [];

  /// Who each park took along, and what the order was called.
  final List<PhoneDraft?> parkedWith = [];
  final List<String> parkedAs = [];

  /// Which order the counter's cart holds, as the core counts them.
  int epoch = 1;

  int totalMinor = 24500;
  List<String> notices = const [];
  int quotes = 0;

  /// The totals orders were placed at.
  final List<int> placedAt = [];

  /// The kitchen's paper prints on a tap only.
  bool onTap = false;

  /// What the next quote or order is refused with.
  MadarError? quoteFails;
  MadarError? placeFails;
  Completer<void>? placeGate;

  String get _maadi => _t('Maadi', 'المعادي');

  /// The note kept with Nour's home.
  String? homeNote;

  late final _nour = CustomerView(
    id: 'c-nour',
    name: _t('Nour Hassan', 'نور حسن'),
    phone: '01001234567',
    pending: false,
    isMember: false,
  );

  PhoneDraft get nourDraft => PhoneDraft(
    phone: '01001234567',
    name: _nour.name,
    address: _t(
      '12 Road 9, Maadi, floor 3, flat 8',
      '12 شارع 9، المعادي، الدور 3، شقة 8',
    ),
    addressId: 'a1',
    note: '',
    zoneId: 'z1',
    feeMinor: 2500,
    method: 'cash',
    prepaid: false,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #phoneOrdersOn) return on;
    if (name == #deliveryZones) {
      return [
        DeliveryZoneView(id: 'z1', name: _maadi, feeMinor: 2500),
        DeliveryZoneView(
          id: 'z2',
          name: _t('Zamalek', 'الزمالك'),
          feeMinor: 4000,
        ),
      ];
    }
    if (name == #phoneDraft) return caller;
    if (name == #setPhoneDraft) {
      caller = a[#draft] as PhoneDraft?;
      kept.add(caller);
      metas[null] = CartMeta(name: caller?.name ?? '');
      return Future<void>.value();
    }
    if (name == #customerWithPhone) {
      return (a[#phone] as String).replaceAll(' ', '') == _nour.phone
          ? _nour
          : null;
    }
    if (name == #customerById) return a[#id] == _nour.id ? _nour : null;
    if (name == #customerAddresses) {
      return Future<List<CustomerAddressView>>.value([
        CustomerAddressView(
          id: 'a1',
          label: _t('Home', 'المنزل'),
          line: nourDraft.address,
          notes: homeNote,
          useCount: 6,
          zoneId: 'z1',
        ),
        CustomerAddressView(
          id: 'a2',
          label: _t('Work', 'العمل'),
          line: _t('Smart Village, B115', 'القرية الذكية، مبنى B115'),
          useCount: 1,
        ),
      ]);
    }
    if (name == #deliveryMethods) {
      return [
        CountMethod(
          name: 'cash',
          label: _t('Cash', 'نقدًا'),
          isCash: true,
          icon: 'cash',
          color: '#178A4C',
        ),
        CountMethod(
          name: 'instapay',
          label: _t('InstaPay', 'إنستاباي'),
          isCash: false,
          icon: 'instapay',
          color: '#5B2D8E',
        ),
      ];
    }
    if (name == #phoneOrderQuote) {
      quotes += 1;
      final fails = quoteFails;
      if (fails != null) return Future<PhoneQuoteView>.error(fails);
      return Future<PhoneQuoteView>.value(
        PhoneQuoteView(
          subtotalMinor: totalMinor - 2500,
          discountMinor: 0,
          taxMinor: 0,
          taxInclusive: true,
          deliveryFeeMinor: 2500,
          totalMinor: totalMinor,
          notices: notices,
        ),
      );
    }
    if (name == #cartSetCustomer) {
      final meta = cartMetaWith(
        metas[null] ?? const CartMeta(name: ''),
        customerId: a[#customerId] as String?,
      );
      metas[null] = meta;
      return Future<CartMeta>.value(meta);
    }
    if (name == #placePhoneOrder) return _place(a[#quotedTotalMinor] as int);
    if (name == #holdCartOnTable) {
      parkedWith.add(caller);
      parkedAs.add(a[#name] as String);
      caller = null;
      epoch += 1;
    }
    if (name == #cartMeta) {
      final m = metas[null] ?? const CartMeta(name: '');
      return Future<CartMeta>.value(
        CartMeta(
          name: m.name,
          customerId: m.customerId,
          customerName: m.customerName,
          orderEpoch: epoch,
        ),
      );
    }
    return super.noSuchMethod(invocation);
  }

  Future<PhonePlacedView> _place(int quoted) async {
    await placeGate?.future;
    final fails = placeFails;
    placeFails = null;
    if (fails != null) throw fails;
    placedAt.add(quoted);
    carts[null] = [];
    epoch += 1;
    final c = caller!;
    caller = null;
    return PhonePlacedView(
      inKitchen: !onTap,
      slip: const _BagSlip(),
      order: DeliveryOrderView(
        id: 'o42',
        number: 'D42',
        channel: 'outside',
        status: 'confirmed',
        customerName: c.name,
        customerPhone: c.phone,
        subtotalMinor: quoted - 2500,
        discountMinor: 0,
        deliveryFeeMinor: 2500,
        taxMinor: 0,
        taxInclusive: true,
        totalMinor: quoted,
        itemCount: 3,
        lines: const [],
        createdAt: '2026-12-24T10:00:00Z',
        extraPrepMinutes: 0,
        isTerminal: false,
        contactOverride: false,
      ),
      chits: [
        CartLineChit(
          chit: const KitchenSlip(at: '12:00', topNotes: [], items: []),
          preview: const [],
          bytes: Uint8List.fromList(const [0x1b, 0x40]),
          target: const ChitPrinterTarget(
            stationName: 'Grill',
            host: '10.0.0.5',
            port: 9100,
          ),
        ),
      ],
    );
  }
}

class _BagSlip implements ReceiptView {
  const _BagSlip();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A caller typed by hand, whom this till does not know.
const _omar = PhoneDraft(
  phone: '01119998888',
  name: 'Omar',
  address: '4 Tahrir Square',
  note: '',
  feeMinor: 3000,
  method: 'cash',
  prepaid: false,
);

Finder _byKey(String key) => find.byKey(ValueKey(key));
final Finder _tile = _byKey('phone-order-tile');
final Finder _form = _byKey('phone-order-phone');
final Finder _placeBar = _byKey('phone-order-place');
final Finder _pickItems = _byKey('phone-order-pick-items');

Future<void> _type(WidgetTester tester, String key, String text) async {
  final field = find.descendant(
    of: _byKey(key),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.enterText(field, text);
  await tester.pump();
}

Future<void> _pressIt(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

String _shown(WidgetTester tester, String key) => tester
    .widget<EditableText>(
      find.descendant(of: _byKey(key), matching: find.byType(EditableText)),
    )
    .controller
    .text;

Future<ProviderContainer> _sell(
  WidgetTester tester,
  _PhoneBridge bridge, {
  Size size = _ipad,
  double textScale = 1,
  bool shell = true,
  TillConnection connection = kOnlineConnection,
}) async {
  final c = await _mount(
    tester,
    screen: const TakeawaySellScreen(),
    size: size,
    bridge: bridge,
    shell: shell,
    textScale: textScale,
    connection: connection,
  );
  await _settle(tester);
  return c;
}

void _connect(ProviderContainer c, TillConnection connection) =>
    (c.read(tillConnectionProvider.notifier) as FixedTillConnection).set(
      connection,
    );

void phoneOrderMain() {
  setUpAll(_loadFonts);

  testWidgets('phone orders off: no tile, and the cart charges', (
    tester,
  ) async {
    for (final size in [_ipad, _phone]) {
      await _sell(tester, _PhoneBridge(on: false), size: size);
      expect(_tile, findsNothing);
      expect(_byKey('cart-caller'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a known caller on an empty cart: the number fills the name and '
      'lists the addresses, a pick fills the fee, and it is all kept', (
    tester,
  ) async {
    final bridge = _PhoneBridge(lines: false);
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _tile);
    expect(
      _byKey('phone-order-which'),
      findsNothing,
      reason: 'nothing to park',
    );
    await _type(tester, 'phone-order-phone', '01001234567');
    await _settle(tester);
    expect(_shown(tester, 'phone-order-name'), 'Nour Hassan');
    expect(_byKey('phone-order-address'), findsNothing);
    await _pressIt(tester, _byKey('phone-order-address-a1'));
    expect(_shown(tester, 'phone-order-fee'), '25');
    // Typing over the zone's fee keeps the zone.
    await _type(tester, 'phone-order-fee', '30');
    expect(
      tester.widget<MadarChip>(_byKey('phone-order-zone-z1')).selected,
      isTrue,
    );
    expect(bridge.quotes, 0, reason: 'nothing to price yet');
    await _pressIt(tester, _pickItems);
    expect(_form, findsNothing);
    expect(bridge.caller?.name, 'Nour Hassan');
    expect(bridge.caller?.addressId, 'a1');
    expect(bridge.caller?.zoneId, 'z1');
    expect(bridge.caller?.feeMinor, 3000);
    // The empty cart already says whose it is.
    expect(_byKey('cart-caller'), findsOneWidget);
    expect(_byKey('cart-service-mode'), findsNothing);
    expect(tester.takeException(), isNull);
    c.read(appToastProvider);
  });

  testWidgets('another number or another address takes with it all the last '
      'one brought, and nothing that was typed', (tester) async {
    final bridge = _PhoneBridge(lines: false)..homeNote = 'Door code 1234';
    await _sell(tester, bridge);
    await _pressIt(tester, _tile);
    await _type(tester, 'phone-order-phone', '01001234567');
    await _settle(tester);
    bool zone() =>
        tester.widget<MadarChip>(_byKey('phone-order-zone-z1')).selected;

    await _pressIt(tester, _byKey('phone-order-address-a1'));
    expect(_shown(tester, 'phone-order-note'), 'Door code 1234');
    expect(zone(), isTrue);
    // "No, to work": it has no zone of its own.
    await _pressIt(tester, _byKey('phone-order-address-a2'));
    expect(_shown(tester, 'phone-order-note'), isEmpty);
    expect(_shown(tester, 'phone-order-fee'), isEmpty);
    expect(zone(), isFalse);

    await _pressIt(tester, _byKey('phone-order-address-a1'));
    await _type(tester, 'phone-order-note', 'Call first');
    await _type(tester, 'phone-order-fee', '30');
    await _pressIt(tester, _byKey('phone-order-address-other'));
    expect(_shown(tester, 'phone-order-address'), isEmpty);
    expect(_shown(tester, 'phone-order-note'), 'Call first');
    expect(_shown(tester, 'phone-order-fee'), '30');
    expect(zone(), isFalse);

    await _pressIt(tester, _byKey('phone-order-address-a1'));
    await _type(tester, 'phone-order-phone', '01001234568');
    await _settle(tester);
    expect(_shown(tester, 'phone-order-name'), isEmpty);
    expect(_shown(tester, 'phone-order-address'), isEmpty);
    expect(_shown(tester, 'phone-order-fee'), isEmpty);
  });

  testWidgets("a caller's cart: their line, Place order, no discount row, "
      'nothing sent to the kitchen early', (tester) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..totals = const CartTotals(
        itemCount: 3,
        subtotalMinor: 13500,
        discountMinor: 1350,
        taxMinor: 0,
        serviceChargeMinor: 0,
        totalMinor: 12150,
      );
    await _sell(tester, bridge);
    expect(find.text('Omar'), findsOneWidget);
    expect(_byKey('cart-place'), findsOneWidget);
    expect(_byKey('cart-charge'), findsNothing);
    expect(_byKey('cart-service-mode'), findsNothing);
    expect(_byKey('cart-discount'), findsNothing);
    expect(_byKey('print-cart-kitchen'), findsNothing);
    await _pressIt(tester, _byKey('line-tap-k-espresso'));
    expect(_byKey('kitchen-k-espresso'), findsNothing);
    expect(_byKey('remove-k-espresso'), findsOneWidget);
    // The × makes it a counter sale again, and Undo gives the caller back.
    await _pressIt(tester, _byKey('cart-caller-remove'));
    expect(bridge.caller, isNull);
    expect(_byKey('cart-charge'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SellCart)),
    );
    container.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.caller, _omar);
    expect(_byKey('cart-place'), findsOneWidget);
  });

  testWidgets('Place order, at the total the server said: the paper goes, '
      'the cart is empty, and nothing closed till stands in the way', (
    tester,
  ) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..notices = const ["The cart's discount isn't used on a phone order."];
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _byKey('cart-place'));
    expect(_byKey('phone-order-which'), findsNothing);
    expect(bridge.quotes, 1);
    expect(find.text(bridge.notices.single), findsOneWidget);
    expect(tester.widget<MadarMoneyBar>(_placeBar).amountMinor, 24500);
    // A double tap is one order.
    bridge.placeGate = Completer<void>();
    await tester.tap(_placeBar);
    await tester.pump();
    await tester.tap(_placeBar, warnIfMissed: false);
    await tester.pump();
    bridge.placeGate!.complete();
    await _settle(tester);
    expect(bridge.placedAt, [24500]);
    expect(bridge.chitsSent, hasLength(1));
    // With no printer on this till the bag's slip is not missed out loud.
    expect(c.read(appToastProvider)?.text, contains('is in the kitchen'));
    expect(_form, findsNothing);
    expect(c.read(cartProvider(null)).lines, isEmpty);
    expect(_byKey('cart-caller'), findsNothing);
  });

  testWidgets('kitchen paper prints on a tap only: the order is saved, not in '
      'the kitchen, and the tap is on the toast', (tester) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..onTap = true;
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _byKey('cart-place'));
    await _pressIt(tester, _placeBar);
    expect(bridge.chitsSent, isEmpty);
    final toast = c.read(appToastProvider)!;
    expect(toast.text, contains('is saved'));
    expect(toast.actionLabel, coreWord('slip.kitchen'));
    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.chitsSent, hasLength(1));
  });

  testWidgets('the form closed while the order is on its way: the paper still '
      'prints and the cart still empties', (tester) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..placeGate = Completer<void>();
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _byKey('cart-place'));
    await tester.tap(_placeBar);
    await tester.pump();
    MadarSheet.close<void>(tester.element(_form));
    await _settle(tester);
    expect(_form, findsNothing);
    // The cart is that order's until the answer: nothing goes on it, and
    // another order waits for it.
    final had = bridge.carts[null]!.length;
    await tester.tap(find.text('Mocha').first, warnIfMissed: false);
    await _settle(tester);
    expect(bridge.carts[null], hasLength(had));
    final next = c.read(phoneDraftProvider.notifier).startNew(_omar);
    await _settle(tester);
    expect(bridge.parkedWith, isEmpty);
    bridge.placeGate!.complete();
    await _settle(tester);
    expect(await next, isTrue);
    expect(bridge.parkedWith, isEmpty, reason: 'the cart was sold, not parked');
    expect(bridge.chitsSent, hasLength(1));
    expect(c.read(cartProvider(null)).lines, isEmpty);
    expect(c.read(appToastProvider)?.text, contains('D42'));
  });

  testWidgets('another order comes to the counter under an open form: the form '
      'goes, and its caller stays with their own', (tester) async {
    for (final lines in [true, false]) {
      final bridge = _PhoneBridge(lines: lines)..caller = _omar;
      final c = await _sell(tester, bridge);
      await _pressIt(tester, lines ? _byKey('cart-place') : _tile);
      expect(_form, findsOneWidget);
      // What starting an order from Customers does first.
      if (lines) {
        await c.read(cartProvider(null).notifier).parkForNext();
      } else {
        await c.read(phoneDraftProvider.notifier).remove();
      }
      await _settle(tester);
      expect(_form, findsNothing);
      expect(bridge.caller, isNull);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the total changed: it says so, and the next tap places it', (
    tester,
  ) async {
    const words = 'The total is now EGP 260.00.';
    final bridge = _PhoneBridge()..caller = _omar;
    await _sell(tester, bridge);
    await _pressIt(tester, _byKey('cart-place'));
    bridge
      ..totalMinor = 26000
      ..placeFails = const MadarError.server(
        status: 409,
        code: 'DELIVERY_TOTAL_CHANGED',
        detail: words,
      );
    await _pressIt(tester, _placeBar);
    expect(bridge.placedAt, isEmpty);
    expect(find.text(words), findsOneWidget);
    expect(tester.widget<MadarMoneyBar>(_placeBar).amountMinor, 26000);
    expect(bridge.caller, _omar);
    await _pressIt(tester, _placeBar);
    expect(bridge.placedAt, [26000]);
  });

  testWidgets('no answer: it says so, keeps the cart and the caller, and the '
      'next tap asks again', (tester) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..quoteFails = const MadarError.offline(detail: 'no route');
    final noAnswer = find.text(coreWord('err.network'));
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _byKey('cart-place'));
    expect(noAnswer, findsOneWidget);
    expect(find.byType(MadarMoneyBar), findsNothing, reason: 'no total to say');
    bridge.quoteFails = null;
    await _pressIt(tester, _placeBar);
    expect(bridge.placedAt, isEmpty, reason: 'nobody was told a total yet');
    expect(tester.widget<MadarMoneyBar>(_placeBar).amountMinor, 24500);
    // The answer to the order itself lost: everything stays, to be sent again.
    bridge.placeFails = const MadarError.transient(detail: 'timeout');
    await _pressIt(tester, _placeBar);
    expect(noAnswer, findsOneWidget);
    expect(c.read(cartProvider(null)).lines, isNotEmpty);
    expect(bridge.caller, _omar);
    await _pressIt(tester, _placeBar);
    expect(bridge.placedAt, [24500]);
  });

  testWidgets('no connection: said once, for as long as it lasts, and back in '
      'reach the total is on the bar', (tester) async {
    final bridge = _PhoneBridge()
      ..caller = _omar
      ..quoteFails = MadarError.server(
        status: 0,
        code: 'OFFLINE',
        detail: coreWord('phone_order.offline'),
      );
    final said = find.text(coreWord('phone_order.offline'));
    final lost = find.text(coreWord('err.network'));
    final c = await _sell(tester, bridge, connection: kOfflineConnection);
    await _pressIt(tester, _byKey('cart-place'));
    expect(said, findsOneWidget);
    bridge.quoteFails = null;
    _connect(c, kOnlineConnection);
    await _settle(tester);
    expect(said, findsNothing);
    expect(tester.widget<MadarMoneyBar>(_placeBar).amountMinor, 24500);

    // The order's answer goes with the connection: the total they were told
    // still stands, and the notice does not outlast its reason.
    bridge.placeFails = const MadarError.transient(detail: 'timeout');
    await _pressIt(tester, _placeBar);
    expect(lost, findsOneWidget);
    _connect(c, kOfflineConnection);
    await _settle(tester);
    expect(said, findsOneWidget);
    expect(lost, findsNothing);
    final asked = bridge.quotes;
    _connect(c, kOnlineConnection);
    await _settle(tester);
    expect(said, findsNothing);
    expect(lost, findsNothing);
    expect(bridge.quotes, asked);
    await _pressIt(tester, _placeBar);
    expect(bridge.placedAt, [24500]);
  });

  testWidgets('a call while a walk-in is being rung up: New order parks the '
      'cart, This order keeps it', (tester) async {
    final bridge = _PhoneBridge();
    await _sell(tester, bridge);
    await _pressIt(tester, _tile);
    expect(_byKey('phone-order-which'), findsOneWidget);
    final parks = find.text(coreWord('phone_order.parks'));
    expect(parks, findsOneWidget);
    await _type(tester, 'phone-order-phone', _omar.phone);
    await _type(tester, 'phone-order-name', _omar.name);
    await tester.pump(const Duration(seconds: 1));
    expect(bridge.caller, isNull, reason: "not the walk-in's cart");
    // The caller wants what is already in the cart: the words stay.
    await _pressIt(tester, _byKey('phone-order-this'));
    expect(parks, findsNothing);
    expect(_shown(tester, 'phone-order-name'), _omar.name);
    expect(
      tester.widget<MadarMoneyBar>(_placeBar).reason,
      coreWord('phone_order.need_address'),
    );
    await _pressIt(tester, _byKey('phone-order-new'));
    await _pressIt(tester, _pickItems);
    expect(bridge.parked, [null]);
    expect(bridge.parkedWith, [null], reason: 'the walk-in has no caller');
    expect(bridge.caller?.name, _omar.name);
    expect(bridge.carts[null], isEmpty);
  });

  testWidgets("the tile over a caller's cart opens that caller; a second call "
      'parks the first with them', (tester) async {
    final bridge = _PhoneBridge()..caller = _omar;
    await _sell(tester, bridge);
    await _pressIt(tester, _tile);
    expect(_shown(tester, 'phone-order-phone'), _omar.phone);
    await _pressIt(tester, _byKey('phone-order-new'));
    expect(_shown(tester, 'phone-order-phone'), isEmpty);
    expect(bridge.caller, _omar, reason: 'the first call keeps its cart');
    await _type(tester, 'phone-order-phone', '01001234567');
    await _pressIt(tester, _pickItems);
    expect(bridge.parkedWith, [_omar]);
    expect(bridge.caller?.phone, '01001234567');
  });

  testWidgets('an order parked for a caller is called by the name typed last', (
    tester,
  ) async {
    final bridge = _PhoneBridge();
    final c = await _sell(tester, bridge);
    await _pressIt(tester, _tile);
    await _pressIt(tester, _byKey('phone-order-this'));
    await _type(tester, 'phone-order-phone', _omar.phone);
    await tester.pump(const Duration(seconds: 1));
    await _type(tester, 'phone-order-name', _omar.name);
    await tester.pump(const Duration(seconds: 1));
    await c.read(cartProvider(null).notifier).parkForNext();
    await _settle(tester);
    expect(bridge.parkedAs, [_omar.name]);
  });

  testWidgets("an order started from Customers never lands on a caller's "
      'cart', (tester) async {
    final bridge = _PhoneBridge()..caller = _omar;
    await _sell(tester, bridge);
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderScope.containerOf(
          tester.element(find.byType(SellCart)),
        ),
        child: Consumer(
          builder: (context, r, _) {
            ref = r;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await startOrderFor(ref, bridge._nour);
    await _settle(tester);
    expect(bridge.parkedWith, [_omar]);
    expect(bridge.caller, isNull);
    await tester.pump(const Duration(seconds: 7));
  });

  // Every shape of window, both languages: the tile, the caller's cart and the
  // form are whole, and the bar can always be reached.
  for (final (name, size, scale) in const [
    ('phone320', Size(320, 640), 1.0),
    ('phone320', Size(320, 640), 1.3),
    ('phone320', Size(320, 640), 1.6),
    ('phone', Size(390, 844), 1.0),
    ('portrait', Size(810, 1080), 1.0),
    ('split709', Size(709, 1100), 1.6),
    ('landscape', Size(1194, 834), 1.0),
    ('landscape', Size(1194, 834), 1.3),
    ('windows', Size(1366, 697), 1.0),
    ('windows125', Size(1093, 557), 1.3),
  ]) {
    for (final ar in [false, true]) {
      final id = '$name-${ar ? 'ar' : 'en'}-x${(scale * 10).round()}';
      testWidgets('phone order $id', (tester) async {
        Future<void> shoot(String step) => _phoneShot(tester, '$id-$step');
        void whole(Finder f) {
          final r = tester.getRect(f);
          expect(r.height, greaterThanOrEqualTo(44));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(size.width));
          expect(f.hitTestable(), findsOneWidget);
        }

        final bridge = _PhoneBridge(rtl: ar, lines: false);
        // Not this feature's: a 320 phone at this scale has no room for the
        // shell's tab bar or the parked chip in the cart's header.
        final huge = size.width <= 320 && scale >= 1.6;
        if (huge) bridge.drafts.clear();
        await _sell(tester, bridge, size: size, textScale: scale, shell: !huge);
        whole(_tile);
        await shoot('1-tile');
        await _pressIt(tester, _tile);
        await tester.ensureVisible(_pickItems);
        await _settle(tester);
        whole(_pickItems);
        await shoot('2-form-empty');
        await _type(tester, 'phone-order-phone', '01001234567');
        await _settle(tester);
        await tester.ensureVisible(_form);
        await _settle(tester);
        await shoot('3-form-known');
        await _pressIt(tester, _byKey('phone-order-address-a1'));
        await _pressIt(tester, _byKey('phone-order-method-instapay'));
        expect(_byKey('phone-order-prepaid'), findsOneWidget);
        await _pressIt(tester, _pickItems);

        bridge.carts[null] = bridge._restCart;
        final c = ProviderScope.containerOf(
          tester.element(find.byType(MenuGrid)),
        );
        await c.read(cartProvider(null).notifier).load();
        await _settle(tester);
        await shoot('4-cart');
        final bar = find.byType(SellBar);
        if (bar.evaluate().isNotEmpty) {
          await tester.tap(
            find.descendant(
              of: bar,
              matching: find.textContaining(
                coreWord('waiter.items', arabic: ar),
              ),
            ),
          );
          await _settle(tester);
          await shoot('5-cart-sheet');
        }
        await tester.ensureVisible(_byKey('cart-caller'));
        await _settle(tester);
        whole(_byKey('cart-caller'));
        whole(_byKey('cart-place'));
        await _pressIt(tester, _byKey('cart-place'));
        await tester.ensureVisible(_placeBar);
        await _settle(tester);
        whole(_placeBar);
        await shoot('6-place');
        bridge
          ..totalMinor = 26000
          ..placeFails = MadarError.server(
            status: 409,
            code: 'DELIVERY_TOTAL_CHANGED',
            detail: coreWord('err.delivery_total_changed', arabic: ar)
                .replaceAll(
                  '{total}',
                  Money.format(
                    26000,
                    currency: 'EGP',
                    locale: ar ? 'ar' : 'en',
                  ),
                ),
          );
        await _pressIt(tester, _placeBar);
        await tester.ensureVisible(_placeBar);
        await _settle(tester);
        await shoot('7-total-changed');
        bridge.placeFails = const MadarError.offline(detail: 'no route');
        await _pressIt(tester, _placeBar);
        _connect(c, kOfflineConnection);
        await _settle(tester);
        await tester.ensureVisible(_placeBar);
        await _settle(tester);
        whole(_placeBar);
        await shoot('8-offline');
        // The keyboard up: the field being typed in and the bar both in reach.
        tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.45);
        addTearDown(tester.view.resetViewInsets);
        await _settle(tester);
        await tester.ensureVisible(_form);
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: 'keyboard up');
        await tester.ensureVisible(_placeBar);
        await _settle(tester);
        whole(_placeBar);
        await shoot('9-keyboard');
        await tester.pump(const Duration(seconds: 7));
      });
    }
  }
}

Future<void> _phoneShot(WidgetTester tester, String name) async {
  final error = tester.takeException();
  if (_render) await _writeFrame(tester, name, dir: 'build/render/phone');
  expect(error, isNull, reason: '$name laid out cleanly');
}
