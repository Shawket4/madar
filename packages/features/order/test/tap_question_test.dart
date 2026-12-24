// Tap to identify at the till: the question a waiting tap raises over
// everything, and what its two answers do.
//
// The owner's rule (2026-12-01): after a tap the teller must accept or ignore
// before anything is added or rung up, and a tap that lands while a payment
// is being taken waits until that sale finishes. The core refuses the adds
// and ring-ups; this is the question that tells the teller why.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Bridge methods that may reach the server (the same list as
/// `apps/madar/test/network_budget_test.dart`, as far as this screen goes).
const _networkCapable = <Symbol>{
  #acceptTap,
  #ignoreTap,
  #loyaltyLookup,
  #loyaltyLookupPhone,
  #loyaltyRefresh,
  #loyaltyAward,
  #syncNow,
  #syncFull,
  #refreshConnectivity,
  #probeConnectivity,
};

const _mona = CustomerView(
  id: 'c-mona',
  name: 'Mona Adel',
  phoneHint: '•••• 4567',
  loyaltyCustomerId: 'c-mona',
  pending: false,
  isMember: true,
);

const _omar = CustomerView(
  id: 'c-omar',
  name: 'Omar Said',
  phoneHint: '•••• 1122',
  loyaltyCustomerId: 'c-omar',
  pending: false,
  isMember: true,
);

const _line = CartLineView(
  dealCutMinor: 0,
  kind: 'item',
  parts: [],
  key: 'k-espresso',
  itemId: 'espresso',
  name: 'Espresso',
  addons: [],
  optionals: [],
  unitPriceMinor: 3500,
  qty: 1,
  lineTotalMinor: 3500,
);

TapView _tap(
  String id, {
  String name = 'Mona Adel',
  String customerId = 'c-mona',
  int secondsLeft = 84,
  int? waitedMs,
  int rewardsReady = 0,
  String stand = 'Counter',
}) => TapView(
  tapId: id,
  standName: stand,
  customerId: customerId,
  name: name,
  phoneHint: '•••• 4567',
  mode: 'visits',
  balance: 3,
  nextRewardCost: 5,
  rewardsReady: rewardsReady,
  secondsLeft: secondsLeft,
  // A tap lives ninety seconds: one with `secondsLeft` left was made that
  // long before now.
  waitedMs: waitedMs ?? (90 - secondsLeft) * 1000,
);

const _espresso = MenuItemView(
  kind: 'item',
  id: 'espresso',
  name: 'Espresso',
  categoryId: 'hot',
  basePriceMinor: 3500,
  isActive: true,
  allowedAddonIds: [],
  sizes: [],
  addonSlots: [],
  optionalFields: [],
  recipes: [],
  recipeSteps: [],
);

const _bill = TicketView(
  id: 'tk-1',
  tableId: 't1',
  status: 'open',
  ready: false,
  subtotalMinor: 800,
  openedAt: '2026-12-01T09:00:00Z',
  queuedOffline: false,
  lines: [],
);

/// [_bill], for [customerId].
TicketView _billFor(String? customerId) => TicketView(
  id: _bill.id,
  tableId: _bill.tableId,
  status: _bill.status,
  ready: _bill.ready,
  customerId: customerId,
  subtotalMinor: _bill.subtotalMinor,
  openedAt: _bill.openedAt,
  queuedOffline: _bill.queuedOffline,
  lines: const [],
);

const _usual = ProfileLineView(
  itemId: 'latte',
  name: 'Iced Latte',
  sizeLabel: 'Large',
  addons: [AddonSelection(addonItemId: 'oat', qty: 1)],
  doses: [],
  optionalFieldIds: [],
  qty: 1,
  words: 'Large · Oat milk',
  available: true,
);

/// Mona's profile as the core reads it: a regular with a usual.
CustomerProfileView _monaProfile() => const CustomerProfileView(
  row: CustomerRowView(
    customer: _mona,
    visits: 9,
    spentMinor: 180000,
    lastVisitLabel: 'Yesterday',
    tier: 'regular',
    tierLabel: 'Regular',
    visitsLabel: '9',
    historyPending: false,
  ),
  hasHistory: true,
  avgTicketMinor: 20000,
  sinceLabel: 'Customer since Mar 3, 2025',
  historyPending: false,
  historyNote: '',
  spendVisible: true,
  lastVisitValue: 'Yesterday',
  lastVisitCaption: 'Fri 11 Dec',
  lastVisitDue: false,
  usual: _usual,
  usualDetail: '6 of 9 visits',
  usualSharePct: 67,
  lastOrder: [_usual],
  lastOrderLabel: 'Ordered yesterday',
  topItems: [],
  topAddons: [],
  insights: [],
  mayEdit: false,
  includesLocal: false,
);

class _Fake implements MadarBridge {
  /// The core's waiting list, oldest first.
  final taps = <TapView>[];

  /// What an Accept answers with; null row = a member this till lacks.
  CustomerView? acceptedRow = _mona;

  /// Thrown by the next Accept instead of an answer.
  MadarError? acceptError;

  /// Whether a refused Accept also cleared the tap (expired / answered).
  bool refusalClears = false;

  bool mayUseLoyalty = true;

  final calls = <Symbol, int>{};

  /// `(orderId, orderKey, customerId)` for every award asked.
  final awards = <(String?, String?, String?)>[];

  /// The cart of the counter, as the core holds it.
  CartMeta meta = const CartMeta(name: '');

  /// Thrown by the next customer change instead of an answer.
  MadarError? setCustomerError;
  final lines = <CartLineView>[];
  final accepted = <String>[];
  final ignored = <String>[];

  /// `(tableId, customerId)` for every cart meta written.
  final cartCustomers = <(String?, String?)>[];

  /// `(ticketId, customerId)` for every bill customer set.
  final billCustomers = <(String, String?)>[];

  final tickets = <TicketView>[];

  /// The core's profile of whoever is asked about (null: none held).
  CustomerProfileView? profile;

  /// `(itemId, size, add-on ids, qty)` for every configured line added.
  final configured = <(String, String?, String, int)>[];

  int networkCalls() => calls.entries
      .where((e) => _networkCapable.contains(e.key))
      .fold(0, (a, e) => a + e.value);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    calls[name] = (calls[name] ?? 0) + 1;
    if (name == #tr) return coreWord(a[#key] as String);
    if (name == #can) return a[#cap] != Cap.loyaltyUse || mayUseLoyalty;
    if (name == #currentSession) return null;
    if (name == #pendingTaps) return List<TapView>.of(taps);
    if (name == #customerProfile) {
      return Future<CustomerProfileView?>.value(profile);
    }
    if (name == #cartAddConfigured) {
      configured.add((
        a[#itemId] as String,
        a[#sizeLabel] as String?,
        [
          for (final x in a[#addons] as List<AddonSelection>) x.addonItemId,
        ].join(','),
        a[#qty] as int,
      ));
      return Future.value(const <CartLineView>[]);
    }
    if (name == #acceptTap) {
      final id = a[#tapId] as String;
      accepted.add(id);
      if (acceptError case final e?) {
        if (refusalClears) taps.removeWhere((t) => t.tapId == id);
        return Future<TapAccepted>.error(e);
      }
      final tap = taps.firstWhere((t) => t.tapId == id);
      taps.remove(tap);
      return Future.value(
        TapAccepted(customerId: tap.customerId, customer: acceptedRow),
      );
    }
    if (name == #ignoreTap) {
      final id = a[#tapId] as String;
      ignored.add(id);
      taps.removeWhere((t) => t.tapId == id);
      return Future<void>.value();
    }
    if (name == #loyaltyAward) {
      awards.add((
        a[#orderId] as String?,
        a[#orderKey] as String?,
        a[#customerId] as String?,
      ));
      return Future.value(
        const LoyaltyAwardOutcome(
          queued: false,
          alreadyCollected: false,
          pointsAwarded: 1,
          tracks: [],
          headline: '+1 visit',
          detail: '',
        ),
      );
    }
    if (name == #cartMeta) return Future.value(meta);
    if (name == #cartSetMeta) {
      meta = a[#meta] as CartMeta;
      cartCustomers.add((a[#tableId] as String?, meta.customerId));
      return Future<void>.value();
    }
    if (name == #cartSetCustomer) {
      if (setCustomerError case final e?) {
        return Future<CartMeta>.error(e);
      }
      meta = fakeCartWithCustomer(
        meta,
        a[#customerId] as String?,
        a[#customerName] as String?,
      );
      cartCustomers.add((a[#tableId] as String?, meta.customerId));
      return Future.value(meta);
    }
    if (name == #cartLines) return Future.value(List.of(lines));
    // The core's gate: nothing is added while a tap waits (`tap::tap_gate`).
    if (name == #cartAdd) {
      if (taps.isNotEmpty) {
        return Future<List<CartLineView>>.error(
          const MadarError.validation(
            field: 'tap',
            detail: "answer the customer's tap first",
          ),
        );
      }
      return Future.value(const <CartLineView>[]);
    }
    if (name == #setTicketCustomer) {
      if (setCustomerError case final e?) throw e;
      final id = a[#customerId] as String?;
      billCustomers.add((a[#ticketId] as String, id));
      if (tickets.isNotEmpty) tickets[0] = _billFor(id);
      return null;
    }
    if (name == #listOpenTickets) return Future.value(List.of(tickets));
    // What the customer's profile reads to show itself.
    if (name == #customerForMember) return null;
    if (name == #formatMoney) return 'EGP ${a[#minor]}';
    if (name == #locale) return 'en';
    if (name == #isRtl) return false;
    if (name == #appRoute) return AppRoute.order;
    // Anything else: a read this device cannot answer here.
    throw const MadarError.offline(detail: 'fake');
  }
}

/// The charge-open signal, switched by the test.
class _Charge extends ChargeOpenNotifier {
  // A test switch over the notifier's own state.
  // ignore: use_setters_to_change_properties
  void set({required bool open}) => state = open;
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Fake bridge, {
  Widget screen = const Scaffold(body: Center(child: Text('the till'))),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bridgeProvider.overrideWithValue(bridge),
        chargeOpenProvider.overrideWith(_Charge.new),
      ],
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: TapQuestionHost(child: screen),
      ),
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(
    tester.element(find.byType(TapQuestionHost)),
  );
}

/// Let a modal open or close, without running a whole second off the clock.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// A tap arrived, was answered elsewhere, or ran out: the core says so.
Future<void> _tick(WidgetTester tester, ProviderContainer c) async {
  c.read(tapTickProvider.notifier).bump();
  await _settle(tester);
}

final Finder _question = find.byType(TapQuestion);

/// The glyph tile a screen reader reads as [label].
Finder _tileSaying(String label) => find.byWidgetPredicate(
  (w) => w is MadarGlyphTile && w.semanticLabel == label,
);

void main() {
  testWidgets('with no taps nothing is mounted and no timer runs', (
    tester,
  ) async {
    final bridge = _Fake();
    await _mount(tester, bridge);
    expect(_question, findsNothing);
    expect(find.text('the till'), findsOneWidget);
    final reads = bridge.calls[#pendingTaps];
    await tester.pump(const Duration(seconds: 10));
    expect(bridge.calls[#pendingTaps], reads, reason: 'no once-a-second read');
    expect(bridge.networkCalls(), 0);
  });

  testWidgets('a waiting tap raises the question and names the customer', (
    tester,
  ) async {
    final bridge = _Fake();
    final c = await _mount(tester, bridge);
    bridge.taps.add(_tap('t-1'));
    await _tick(tester, c);

    expect(_question, findsOneWidget);
    expect(find.text('A customer tapped'), findsOneWidget);
    expect(find.text('Mona Adel'), findsOneWidget);
    expect(find.textContaining('•••• 4567'), findsOneWidget);
    expect(find.textContaining('3 orders'), findsOneWidget);
    expect(find.textContaining('3 / 5'), findsOneWidget);
    expect(find.textContaining('Counter'), findsOneWidget);
    expect(find.textContaining('84'), findsOneWidget);
    expect(find.text('Attach to this order'), findsOneWidget);
    expect(find.text('Ignore'), findsOneWidget);
    expect(find.textContaining('more waiting'), findsNothing);
    expect(
      bridge.networkCalls(),
      0,
      reason: 'a tap arriving asks the server nothing',
    );
  });

  testWidgets('a reward already earned is said, and the others waiting '
      'are counted', (tester) async {
    final bridge = _Fake()
      ..taps.addAll([
        _tap('t-1', rewardsReady: 1),
        _tap('t-2', name: 'Omar'),
        _tap('t-3', name: 'Laila'),
      ]);
    await _mount(tester, bridge);
    expect(find.text('Mona Adel'), findsOneWidget);
    expect(find.text('Omar'), findsNothing, reason: 'one at a time');
    expect(find.text('REWARD READY'), findsOneWidget);
    expect(find.text('2 more waiting'), findsOneWidget);
  });

  testWidgets('the seconds left move by themselves, and the question goes '
      'when the tap runs out', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1', secondsLeft: 2));
    await _mount(tester, bridge);
    expect(find.textContaining('2s left'), findsOneWidget);

    bridge.taps[0] = _tap('t-1', secondsLeft: 1);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('1s left'), findsOneWidget);

    // The core drops it on the read after its time is up.
    bridge.taps.clear();
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
    expect(_question, findsNothing);
    expect(bridge.networkCalls(), 0);

    // And with nothing waiting the once-a-second read stops.
    final reads = bridge.calls[#pendingTaps];
    await tester.pump(const Duration(seconds: 10));
    expect(bridge.calls[#pendingTaps], reads);
  });

  testWidgets('it cannot be put away without an answer', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    await _mount(tester, bridge);
    expect(_question, findsOneWidget);

    // Outside the card.
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester);
    expect(_question, findsOneWidget);
    // The system back.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(_question, findsOneWidget);
    // Escape.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(_question, findsOneWidget);

    expect(bridge.accepted, isEmpty);
    expect(bridge.ignored, isEmpty);
  });

  // Owner, 2026-12-04: a tapped and accepted customer earns without a
  // second press. Mid-order the sale is marked and its points are added when
  // it is paid (the Done card); tapped while paying, the points go to the
  // sale just paid, not to the next customer's.
  testWidgets('Accept marks the member so the sale earns when it is paid', (
    tester,
  ) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(c.read(tapQueueProvider).map(tapMemberId), ['c-mona']);
    expect(bridge.awards, isEmpty);
  });

  testWidgets('a tap answered right after a payment earns on that sale', (
    tester,
  ) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    c
        .read(lastSaleProvider.notifier)
        .set(
          LastSale(
            orderKey: 'k-1',
            createdAt: '2026-12-04T10:00:00Z',
            paidAt: DateTime.now(),
            hasMember: false,
          ),
        );
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.awards, [(null, 'k-1', 'c-mona')]);
    expect(bridge.cartCustomers, isEmpty, reason: 'not the next sale');
    expect(c.read(tapQueueProvider), isEmpty);
    expect(c.read(lastSaleProvider), isNull, reason: 'one tap per sale');
    expect(c.read(appToastProvider)?.text, contains('+1 visit'));
  });

  // TILL-2: the next customer taps on arrival, a minute after the last
  // (anonymous) sale was paid, and the teller accepts. The tap was MADE after
  // that payment, so it is not that sale's: it goes on the cart.
  testWidgets('a tap made after the last payment is the next customer, not '
      'that sale', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1', waitedMs: 20 * 1000));
    final c = await _mount(tester, bridge);
    c
        .read(lastSaleProvider.notifier)
        .set(
          LastSale(
            orderKey: 'k-1',
            createdAt: '2026-12-04T10:00:00Z',
            paidAt: DateTime.now().subtract(const Duration(seconds: 60)),
            hasMember: false,
          ),
        );
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.awards, isEmpty, reason: 'not credited with the last sale');
    expect(bridge.cartCustomers, [(null, 'c-mona')]);
  });

  testWidgets('a sale paid long ago, or one that names a member, takes no '
      'tap: the customer goes on the cart', (tester) async {
    for (final sale in [
      LastSale(
        orderKey: 'k-1',
        createdAt: '2026-12-04T10:00:00Z',
        paidAt: DateTime.now().subtract(const Duration(minutes: 5)),
        hasMember: false,
      ),
      LastSale(
        orderKey: 'k-2',
        createdAt: '2026-12-04T10:00:00Z',
        paidAt: DateTime.now(),
        hasMember: true,
      ),
    ]) {
      final bridge = _Fake()..taps.add(_tap('t-1'));
      final c = await _mount(tester, bridge);
      c.read(lastSaleProvider.notifier).set(sale);
      await tester.tap(find.text('Attach to this order'));
      await _settle(tester);
      expect(bridge.awards, isEmpty);
      expect(bridge.cartCustomers, [(null, 'c-mona')]);
      await tester.pumpWidget(const SizedBox());
    }
  });

  // Owner, 2026-12-04: several customers tap while one is served. They
  // queue; the bar in the cart switches between them, never emptying it.
  testWidgets('a second accepted tap waits in the queue: nobody is replaced', (
    tester,
  ) async {
    final bridge = _Fake()
      ..taps.addAll([
        _tap('t-1'),
        _tap('t-2', name: 'Omar Said', customerId: 'c-omar'),
      ])
      ..acceptedRow = _mona;
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.cartCustomers, [(null, 'c-mona')]);
    await c.read(cartProvider(null).notifier).load();
    bridge.acceptedRow = _omar;
    await _tick(tester, c);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.cartCustomers, [(null, 'c-mona')], reason: 'Mona stays');
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-mona', 'c-omar']);
    expect(c.read(appToastProvider)?.text, contains('Omar Said'));
    expect(c.read(appToastProvider)?.text, contains('waiting in the queue'));
  });

  testWidgets('the queue bar: Next switches the customer and keeps the cart; '
      'with lines it warns, and Undo puts the first one back', (tester) async {
    final bridge = _Fake()
      ..meta = const CartMeta(name: 'Mona Adel', customerId: 'c-mona')
      ..lines.add(_line);
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    expect(find.byKey(const ValueKey('tap-queue-bar')), findsNothing);
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    expect(find.text('Mona Adel'), findsOneWidget);
    expect(find.text('1 waiting'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tap-queue-next')));
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-omar');
    expect(bridge.lines, hasLength(1), reason: 'the cart is never emptied');
    expect(bridge.calls.keys, isNot(contains(#cartClear)));
    final toast = c.read(appToastProvider);
    expect(toast?.text, contains('Now serving Omar Said'));
    expect(toast?.text, contains('The order was kept.'));
    expect(toast?.actionLabel, 'Undo');
    expect(find.text('Omar Said'), findsOneWidget);

    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-mona');
    expect(bridge.meta.name, 'Mona Adel');
  });

  group("the queue bar on a table's next round", () {
    Future<(_Fake, ProviderContainer)> open(WidgetTester tester) async {
      final bridge = _Fake()
        ..tickets.add(_billFor('c-omar'))
        ..lines.add(_line);
      final c = await _mount(
        tester,
        bridge,
        screen: const Scaffold(body: TapQueueBar(tableId: 't1')),
      );
      c.read(tapQueueProvider.notifier)
        ..add(_omar)
        ..add(_mona);
      await c.read(cartProvider('t1').notifier).load();
      await c.read(orderProvider.notifier).loadOpenTickets();
      await _settle(tester);
      expect(find.text('Omar Said'), findsOneWidget, reason: "the bill's");
      return (bridge, c);
    }

    testWidgets('Next puts the customer on the bill, and Undo puts the first '
        'one back', (tester) async {
      final (bridge, c) = await open(tester);
      await tester.tap(find.byKey(const ValueKey('tap-queue-next')));
      await _settle(tester);
      expect(bridge.tickets.single.customerId, 'c-mona');
      expect(bridge.cartCustomers, isEmpty, reason: 'a round names nobody');
      expect(find.text('Mona Adel'), findsOneWidget);
      expect(c.read(appToastProvider)?.text, contains('Now serving Mona Adel'));

      c.read(appToastProvider.notifier).runAction();
      await _settle(tester);
      expect(bridge.tickets.single.customerId, 'c-omar');
    });

    testWidgets('a refused Next is never said to be serving', (tester) async {
      final (bridge, c) = await open(tester);
      bridge.setCustomerError = const MadarError.validation(
        field: 'customer',
        detail: 'refused',
      );
      await tester.tap(find.byKey(const ValueKey('tap-queue-next')));
      await _settle(tester);
      expect(bridge.tickets.single.customerId, 'c-omar');
      expect(
        c.read(appToastProvider)?.text ?? '',
        isNot(contains('Now serving')),
      );
    });

    testWidgets('× takes the customer off the bill and the queue, with Undo', (
      tester,
    ) async {
      final (bridge, c) = await open(tester);
      await tester.tap(find.byKey(const ValueKey('cart.customer-remove')));
      await _settle(tester);
      expect(bridge.tickets.single.customerId, isNull);
      expect(c.read(tapQueueProvider).map((x) => x.id), ['c-mona']);

      c.read(appToastProvider.notifier).runAction();
      await _settle(tester);
      expect(bridge.tickets.single.customerId, 'c-omar');
      expect(c.read(tapQueueProvider).map((x) => x.id), ['c-omar', 'c-mona']);
    });
  });

  testWidgets('switching with an empty cart says who, with nothing to undo', (
    tester,
  ) async {
    final bridge = _Fake();
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await _settle(tester);
    expect(find.text('No customer on this order'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tap-queue-next')));
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-mona', reason: 'the first in line');
    expect(c.read(appToastProvider)?.actionLabel, isNull);
  });

  testWidgets('Accept asks the core, then puts the customer on the cart', (
    tester,
  ) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(bridge.accepted, ['t-1']);
    expect(bridge.cartCustomers, [(null, 'c-mona')]);
    expect(bridge.billCustomers, isEmpty);
    expect(_question, findsNothing);
    final toast = c.read(appToastProvider);
    expect(toast?.text, contains('Mona Adel'));
    expect(toast?.text, contains('Attached to this order'));
    expect(toast?.tone, ChipTone.success);
    // With no sale just paid, accepting awards nothing yet and looks nothing
    // up: the points are added when this sale is paid.
    expect(bridge.calls.keys, isNot(contains(#loyaltyAward)));
    expect(bridge.calls.keys, isNot(contains(#loyaltyRefresh)));
    expect(bridge.calls.keys, isNot(contains(#loyaltyLookup)));
  });

  testWidgets("with a bill on screen Accept sets the bill's customer", (
    tester,
  ) async {
    final bridge = _Fake()
      ..taps.add(_tap('t-1'))
      ..tickets.add(_bill);
    await _mount(
      tester,
      bridge,
      screen: const SaleOnScreenMarker(
        sale: SaleOnScreen.bill('tk-1'),
        child: Scaffold(body: Text('the bill')),
      ),
    );
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(bridge.accepted, ['t-1']);
    expect(bridge.billCustomers, [('tk-1', 'c-mona')]);
    expect(bridge.cartCustomers, isEmpty);
    expect(_question, findsNothing);
  });

  testWidgets("a table's order screen: the cart when the table has no bill, "
      'the bill when it has one', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(
      tester,
      bridge,
      screen: const SaleOnScreenMarker(
        sale: SaleOnScreen.cart('t1'),
        child: Scaffold(body: Text('table 1')),
      ),
    );
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.cartCustomers, [('t1', 'c-mona')]);
    expect(bridge.billCustomers, isEmpty);

    // The table's bill is open now: the next tap goes on the bill.
    bridge.tickets.add(_bill);
    await c.read(orderProvider.notifier).loadOpenTickets();
    bridge.taps.add(_tap('t-2'));
    await _tick(tester, c);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.billCustomers, [('tk-1', 'c-mona')]);
    expect(bridge.cartCustomers, hasLength(1));
  });

  testWidgets('a screen that left is no longer the sale on screen', (
    tester,
  ) async {
    final bridge = _Fake();
    final c = await _mount(tester, bridge);
    final nav = tester.state<NavigatorState>(find.byType(Navigator))
      ..push(
        MaterialPageRoute<void>(
          builder: (_) => const SaleOnScreenMarker(
            sale: SaleOnScreen.bill('tk-1'),
            child: Scaffold(body: Text('the bill')),
          ),
        ),
      );
    await tester.pumpAndSettle();
    expect(c.read(saleOnScreenProvider), const SaleOnScreen.bill('tk-1'));
    nav.pop();
    await tester.pumpAndSettle();
    expect(c.read(saleOnScreenProvider), const SaleOnScreen.cart(null));
  });

  testWidgets('a sale kept on a hidden tab is not the sale on screen', (
    tester,
  ) async {
    final tab = ValueNotifier(0);
    addTearDown(tab.dispose);
    final c = await _mount(
      tester,
      _Fake(),
      screen: ValueListenableBuilder(
        valueListenable: tab,
        builder: (_, index, _) => IndexedStack(
          index: index,
          children: const [
            Scaffold(body: Text('sell')),
            SaleOnScreenMarker(
              sale: SaleOnScreen.bill('tk-1'),
              child: Scaffold(body: Text('the bill, on the floor tab')),
            ),
          ],
        ),
      ),
    );
    expect(c.read(saleOnScreenProvider), const SaleOnScreen.cart(null));
    tab.value = 1;
    await _settle(tester);
    expect(c.read(saleOnScreenProvider), const SaleOnScreen.bill('tk-1'));
    tab.value = 0;
    await _settle(tester);
    expect(c.read(saleOnScreenProvider), const SaleOnScreen.cart(null));
  });

  testWidgets('a member this till does not hold yet is attached all the '
      'same, as the core made them from the tap', (tester) async {
    final bridge = _Fake()
      ..taps.add(_tap('t-1', name: 'Nour', customerId: 'c-new'))
      // What the core answers for someone its list lacks.
      ..acceptedRow = const CustomerView(
        id: 'c-new',
        name: 'Nour',
        phoneHint: '•••• 4567',
        loyaltyCustomerId: 'c-new',
        pending: false,
        isMember: true,
      );
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(bridge.accepted, ['t-1']);
    expect(bridge.cartCustomers, [(null, 'c-new')]);
    expect(_question, findsNothing);
    final toast = c.read(appToastProvider);
    expect(toast?.text, contains('Nour'));
    expect(toast?.text, contains('Attached to this order'));
  });

  testWidgets('an older core that hands back nobody: nothing is attached, '
      'nothing is said to be, and the question still closes', (tester) async {
    final bridge = _Fake()
      ..taps.add(_tap('t-1', name: 'Nour', customerId: 'c-new'))
      ..acceptedRow = null;
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(bridge.accepted, ['t-1']);
    expect(bridge.cartCustomers, isEmpty);
    expect(bridge.billCustomers, isEmpty);
    expect(_question, findsNothing);
    expect(c.read(appToastProvider), isNull);
  });

  testWidgets('an add the core refuses while a tap waits (a barcode scan '
      'behind the question) says to answer the tap first', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    expect(_question, findsOneWidget);

    await c.read(cartProvider(null).notifier).add(_espresso);
    await _settle(tester);
    expect(bridge.calls[#cartAdd], 1);
    final toast = c.read(appToastProvider);
    expect(toast?.text, "Answer the customer's tap first.");
    expect(toast?.text, coreWord('tap.answer_first'));
    expect(toast?.tone, ChipTone.danger);
    expect(_question, findsOneWidget, reason: 'still waiting for its answer');
  });

  testWidgets('Accept with no connection says so and the question stays; '
      'Ignore is the way out', (tester) async {
    final bridge = _Fake()
      ..taps.add(_tap('t-1'))
      ..acceptError = const MadarError.validation(
        field: 'tap',
        detail: 'accepting a tap needs a connection',
      );
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(_question, findsOneWidget);
    final toast = c.read(appToastProvider);
    expect(toast?.text, coreWord('tap.accept_offline'));
    expect(toast?.tone, ChipTone.danger);
    expect(bridge.cartCustomers, isEmpty);

    await tester.tap(find.text('Ignore'));
    await _settle(tester);
    expect(bridge.ignored, ['t-1']);
    expect(_question, findsNothing);
  });

  testWidgets('a tap another till answered first: the core cleared it, the '
      'reason is said and the next one is asked', (tester) async {
    final bridge = _Fake()
      ..taps.addAll([_tap('t-1'), _tap('t-2', name: 'Omar')])
      ..refusalClears = true
      ..acceptError = MadarError.server(
        status: 409,
        code: 'LOYALTY_TAP_ANSWERED',
        detail: coreWord('tap.answered'),
      );
    final c = await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);

    expect(c.read(appToastProvider)?.text, coreWord('tap.answered'));
    expect(bridge.cartCustomers, isEmpty);
    expect(_question, findsOneWidget);
    expect(find.text('Omar'), findsOneWidget);
    expect(find.text('Mona Adel'), findsNothing);
  });

  testWidgets('Ignore tells the core and the question goes', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    await _mount(tester, bridge);
    await tester.tap(find.text('Ignore'));
    await _settle(tester);

    expect(bridge.ignored, ['t-1']);
    expect(bridge.accepted, isEmpty);
    expect(bridge.cartCustomers, isEmpty);
    expect(_question, findsNothing);
    expect(find.text('the till'), findsOneWidget);
  });

  testWidgets('it closes by itself when another till answers', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    expect(_question, findsOneWidget);

    bridge.taps.clear();
    await _tick(tester, c);
    expect(_question, findsNothing);
    expect(bridge.accepted, isEmpty);
    expect(bridge.ignored, isEmpty);

    // And it comes back for the next tap.
    bridge.taps.add(_tap('t-2', name: 'Omar'));
    await _tick(tester, c);
    expect(_question, findsOneWidget);
    expect(find.text('Omar'), findsOneWidget);
  });

  testWidgets('a tap that lands during a payment waits for the sale to '
      'finish', (tester) async {
    final bridge = _Fake();
    final c = await _mount(tester, bridge);
    final charge = c.read(chargeOpenProvider.notifier) as _Charge
      ..set(open: true);
    bridge.taps.add(_tap('t-1'));
    await _tick(tester, c);
    expect(_question, findsNothing, reason: 'a payment is never interrupted');
    expect(bridge.networkCalls(), 0);

    charge.set(open: false);
    await _settle(tester);
    expect(_question, findsOneWidget);
    expect(find.text('Mona Adel'), findsOneWidget);
  });

  testWidgets('a charge opened over the question puts the question away '
      'until it closes', (tester) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    final c = await _mount(tester, bridge);
    expect(_question, findsOneWidget);
    final charge = c.read(chargeOpenProvider.notifier) as _Charge
      ..set(open: true);
    await _settle(tester);
    expect(_question, findsNothing);
    charge.set(open: false);
    await _settle(tester);
    expect(_question, findsOneWidget);
  });

  testWidgets('someone who may not use loyalty is offered Ignore only', (
    tester,
  ) async {
    final bridge = _Fake()
      ..mayUseLoyalty = false
      ..taps.add(_tap('t-1'));
    await _mount(tester, bridge);
    expect(_question, findsOneWidget);
    expect(find.text('Attach to this order'), findsNothing);
    await tester.tap(find.text('Ignore'));
    await _settle(tester);
    expect(bridge.ignored, ['t-1']);
    expect(_question, findsNothing);
  });

  testWidgets('a regular who taps is named with their standing and usual, '
      'from the till list itself', (tester) async {
    final bridge = _Fake()..profile = _monaProfile();
    final c = await _mount(tester, bridge);
    bridge.taps.add(_tap('t-1'));
    await _tick(tester, c);
    expect(find.text('REGULAR'), findsOneWidget);
    expect(find.text('Usually: Iced Latte · Large · Oat milk'), findsOneWidget);
    expect(bridge.networkCalls(), 0, reason: 'the profile is a local read');
  });

  testWidgets('their whole profile is one tap away from the question', (
    tester,
  ) async {
    final bridge = _Fake()..profile = _monaProfile();
    final c = await _mount(tester, bridge);
    bridge.taps.add(_tap('t-1'));
    await _tick(tester, c);
    await tester.tap(find.byKey(const ValueKey('tap.view-profile')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
  });

  testWidgets('an accepted tap opens their profile over the sale: the usual '
      'and the favourites, one tap onto the cart', (tester) async {
    final bridge = _Fake()
      ..profile = _monaProfile()
      ..taps.add(_tap('t-1'));
    await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.cartCustomers, [(null, 'c-mona')]);
    expect(_question, findsNothing);
    expect(find.byKey(const ValueKey('profile.usual')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile.add_usual')));
    await _settle(tester);
    expect(bridge.configured, [('latte', 'Large', 'oat', 1)]);
  });

  testWidgets('an accepted tap of someone with no history opens nothing', (
    tester,
  ) async {
    final bridge = _Fake()..taps.add(_tap('t-1'));
    await _mount(tester, bridge);
    await tester.tap(find.text('Attach to this order'));
    await _settle(tester);
    expect(bridge.cartCustomers, [(null, 'c-mona')]);
    expect(find.byKey(const ValueKey('profile.usual')), findsNothing);
  });

  testWidgets('the cart names its customer and adds their usual in one tap', (
    tester,
  ) async {
    final bridge = _Fake()
      ..profile = _monaProfile()
      ..meta = const CartMeta(name: 'Mona Adel', customerId: 'c-mona');
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: CustomerPicksBar(tableId: null)),
    );
    expect(find.text('Mona Adel'), findsOneWidget);
    expect(find.text('REGULAR'), findsOneWidget);
    expect(find.text('Usually: Iced Latte · Large · Oat milk'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cart.add-usual')));
    await _settle(tester);
    expect(bridge.configured, [('latte', 'Large', 'oat', 1)]);
    expect(c.read(appToastProvider)?.text, 'Added to the order');
  });

  testWidgets('a cart for nobody shows no customer bar', (tester) async {
    final bridge = _Fake()..meta = const CartMeta(name: 'Mona Adel');
    await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: CustomerPicksBar(tableId: null)),
    );
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsNothing);
  });

  // ── Taking the customer off (2026-12-13) ──────────────────────────────────

  testWidgets('a cart for someone the till has no profile of still names '
      'them, and one tap on × takes them off with nothing left; Undo puts '
      'them back', (tester) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      )
      ..lines.add(_line);
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: CustomerPicksBar(tableId: null)),
    );
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsOneWidget);
    expect(find.text('Mona Adel'), findsOneWidget);
    final remove = find.byKey(const ValueKey('cart.customer-remove'));
    expect(remove, findsOneWidget);
    expect(
      tester.widget<MadarGlyphTile>(remove).semanticLabel,
      'Remove the customer from this order',
    );

    await tester.tap(remove);
    await _settle(tester);
    expect(bridge.meta.customerId, isNull, reason: 'off the sale');
    expect(bridge.meta.customerName, isNull);
    expect(bridge.meta.name, '', reason: 'their name is not left behind');
    expect(bridge.lines, hasLength(1), reason: 'the order itself stays');
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsNothing);
    final toast = c.read(appToastProvider);
    expect(toast?.text, 'Mona Adel taken off the order');
    expect(toast?.actionLabel, 'Undo');

    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-mona');
    expect(bridge.meta.name, 'Mona Adel');
    expect(find.byKey(const ValueKey('cart.customer-picks')), findsOneWidget);
  });

  testWidgets('a name typed after the pick stays when they come off', (
    tester,
  ) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Window table',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      );
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: CustomerPicksBar(tableId: null)),
    );
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('cart.customer-remove')));
    await _settle(tester);
    expect(bridge.meta.customerId, isNull);
    expect(bridge.meta.name, 'Window table');
  });

  testWidgets('a tapped customer comes off the order AND the queue in one '
      'tap on the queue bar; Undo puts both back where they were', (
    tester,
  ) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      );
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(
        body: Column(
          children: [
            TapQueueBar(tableId: null),
            CustomerPicksBar(tableId: null),
          ],
        ),
      ),
    );
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    // One × only: the queue bar names her, the picks bar steps aside.
    expect(find.byKey(const ValueKey('cart.customer-remove')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cart.customer-remove')));
    await _settle(tester);
    expect(bridge.meta.customerId, isNull);
    expect(bridge.meta.name, '');
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-omar']);
    expect(find.text('No customer on this order'), findsOneWidget);

    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-mona');
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-mona', 'c-omar']);
  });

  testWidgets('Undo of a removal never reaches the next order: the sale was '
      'charged within the toast, and Undo does nothing', (tester) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
        orderEpoch: 1,
      )
      ..lines.add(_line);
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    c.read(tapQueueProvider.notifier).add(_mona);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('cart.customer-remove')));
    await _settle(tester);
    expect(bridge.meta.customerId, isNull);
    expect(c.read(tapQueueProvider), isEmpty);
    // Charged: the core holds the next (empty) order in this cart.
    bridge.meta = const CartMeta(name: '', orderEpoch: 2);
    bridge.lines.clear();
    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.meta.customerId, isNull, reason: 'never on the next order');
    expect(c.read(tapQueueProvider), isEmpty, reason: 'nor back in the queue');
  });

  testWidgets('Undo of a switch never reaches the next order either', (
    tester,
  ) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
        orderEpoch: 1,
      )
      ..lines.add(_line);
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('tap-queue-next')));
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-omar');
    // Parked: the cart holds the next order.
    bridge.meta = const CartMeta(name: '', orderEpoch: 2);
    c.read(appToastProvider.notifier).runAction();
    await _settle(tester);
    expect(bridge.meta.customerId, isNull);
  });

  testWidgets('every removal takes a tapped customer out of the queue: the '
      'rename sheet goes through the same one (setCustomer(null))', (
    tester,
  ) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      );
    final c = await _mount(tester, bridge);
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await c.read(cartProvider(null).notifier).load();
    await c.read(cartProvider(null).notifier).setCustomer(null);
    expect(bridge.meta.customerId, isNull);
    expect(bridge.meta.name, '');
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-omar']);
  });

  testWidgets('a removal the core refuses says why, never "taken off", and '
      'keeps them in the queue', (tester) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      )
      ..setCustomerError = const MadarError.validation(
        field: 'cart',
        detail: 'the cart is busy',
      );
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    c.read(tapQueueProvider.notifier).add(_mona);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('cart.customer-remove')));
    await _settle(tester);
    expect(bridge.meta.customerId, 'c-mona');
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-mona']);
    final toast = c.read(appToastProvider);
    expect(toast?.text, isNot(contains('taken off')));
    expect(toast?.actionLabel, isNull);
  });

  testWidgets('the queue list: × on the one being served takes them off the '
      'order too; × on someone waiting only takes them out of the queue', (
    tester,
  ) async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona Adel',
        customerId: 'c-mona',
        customerName: 'Mona Adel',
      );
    final c = await _mount(
      tester,
      bridge,
      screen: const Scaffold(body: TapQueueBar(tableId: null)),
    );
    c.read(tapQueueProvider.notifier)
      ..add(_mona)
      ..add(_omar);
    await c.read(cartProvider(null).notifier).load();
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('tap-queue-bar')));
    await _settle(tester);
    await tester.tap(_tileSaying('Remove from the queue'));
    await _settle(tester);
    expect(c.read(tapQueueProvider).map((x) => x.id), ['c-mona']);
    expect(bridge.meta.customerId, 'c-mona', reason: 'Omar only waited');
    // The list's own ×, over the bar's.
    await tester.tap(_tileSaying('Remove the customer from this order').last);
    await _settle(tester);
    expect(bridge.meta.customerId, isNull);
    expect(c.read(tapQueueProvider), isEmpty);
  });
}
