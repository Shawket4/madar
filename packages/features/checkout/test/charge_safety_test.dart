// The Charge session's safety rails — the P0s of the selling-flow audit.
//
// Money must never be lost or taken twice because of how a sheet was put
// away, how slow a printer is, what a previous sale left behind, or how fast
// a teller taps. Each test drives the real notifier and the real sheet over a
// fake bridge whose slow calls are completers the test releases by hand.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _methods = [
  PaymentMethodView(
    id: 'cash',
    name: 'Cash',
    isCash: true,
    icon: 'cash',
    color: '#178A4C',
  ),
  PaymentMethodView(
    id: 'card',
    name: 'Card',
    isCash: false,
    icon: 'card',
    color: '#0F7A8A',
  ),
];

const _session = SessionSnapshot(
  userId: 'u1',
  displayName: 'Sara',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: true,
  permissionsLoaded: true,
);

const _openTill = TillView(
  id: 'sh-1',
  branchId: 'b1',
  tellerId: 'u1',
  tellerName: 'Sara',
  openingCashMinor: 0,
  openedAt: '2026-09-13T09:00:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

const _ticket = TicketView(
  id: 'tk-1',
  ticketRef: 'T-0001',
  tableId: 't1',
  status: 'ready',
  ready: true,
  subtotalMinor: 10000,
  openedAt: '2026-09-13T10:00:00Z',
  queuedOffline: false,
  lines: [],
);

ReceiptView _receipt({bool isCash = true}) => ReceiptView(
  deals: const [],
  localOrderId: 'order-1',
  isVoided: false,
  lines: const [],
  paymentLabel: isCash ? 'Cash' : 'Card',
  subtotalMinor: 10000,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 10000,
  tipMinor: 0,
  amountTenderedMinor: 10000,
  changeMinor: 0,
  isCash: isCash,
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-09-13T10:05:00Z',
  payments: const [],
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0,
);

class _Fake implements MadarBridge {
  /// Released by the test: the money call.
  Completer<ReceiptView> checkoutGate = Completer<ReceiptView>();
  Completer<String?> settleGate = Completer<String?>();

  /// The core's till: open unless a test closes it.
  bool tillOpen = true;

  /// What the cart costs now.
  int cartMinor = 10000;

  /// Who the core says the cart is for.
  CartMeta meta = const CartMeta(name: '');

  /// The sale as the core was handed it.
  CheckoutInput? input;

  int checkoutCalls = 0;
  int settleCalls = 0;
  List<CheckoutSplit>? settledSplits;
  Object? settledExpectedTotal;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    // A branch that does not ask who's serving: the sheet as it always was.
    final pick = fakeTellerPickInvocation(invocation);
    if (pick != null) return pick;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String);
    // The PIN user holds no `orders:waive_service` here.
    if (name == #canWaiveServiceCharge) return false;
    if (name == #decideBillDiscount) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    if (name == #cartRewardLines || name == #ticketRewardLines) {
      return const <RewardLineInput>[];
    }
    if (name == #isRtl) return false;
    if (name == #locale) return 'en';
    if (name == #currentSession) return _session;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        branchName: 'Corner',
        reconfiguring: false,
        configured: true,
      );
    }
    if (name == #orgLogoLocalPath) return null;
    if (name == #receiptFooter) return 'Thank you!';
    if (name == #humanMessage) return 'refused';
    // The core's effective set (branch ∩ teller ∩ device); the full org
    // list is never what Charge shows.
    if (name == #availablePaymentMethods) {
      return Future<List<PaymentMethodView>>.value(_methods);
    }
    if (name == #listPaymentMethods) {
      throw StateError('Charge must list only available methods');
    }
    if (name == #listDiscounts) {
      return Future<List<DiscountView>>.value(const []);
    }
    if (name == #loyaltySettings) {
      return Future<LoyaltyProgrammeView>.value(
        const LoyaltyProgrammeView(
          enabled: true,
          mode: 'points',
          programName: 'Corner Rewards',
          balanceLabel: 'points',
        ),
      );
    }
    if (name == #cartDiscount) {
      return Future<CartDiscountView>.value(
        const CartDiscountView(kind: '', offMinor: 0),
      );
    }
    if (name == #cartDiscountId) return Future<String?>.value();
    if (name == #cartTotals) {
      return Future<CartTotals>.value(
        CartTotals(
          itemCount: 1,
          subtotalMinor: cartMinor,
          discountMinor: 0,
          taxMinor: 0,
          serviceChargeMinor: 0,
          totalMinor: cartMinor,
        ),
      );
    }
    if (name == #cartMeta) return Future<CartMeta>.value(meta);
    if (name == #cartLines) return Future<List<CartLineView>>.value(const []);
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) return tillOpen ? _openTill : null;
    if (name == #currentTill) {
      return Future<TillView?>.value(tillOpen ? _openTill : null);
    }
    if (name == #checkout) {
      checkoutCalls += 1;
      input = a[#input] as CheckoutInput;
      return checkoutGate.future;
    }
    if (name == #settleTicket) {
      settleCalls += 1;
      settledSplits = a[#splits] as List<CheckoutSplit>;
      settledExpectedTotal = a[#expectedTotalMinor];
      return settleGate.future;
    }
    if (name == #cashDrawerKick) {
      return Future<Uint8List>.value(Uint8List.fromList(_kick));
    }
    if (name == #orderReceiptView) return Future<ReceiptView>.value(_receipt());
    if (name == #renderReceipt) {
      return Future<Uint8List>.value(Uint8List.fromList([1, 2, 3]));
    }
    if (name == #splitRestHere) {
      final legs = a[#legs] as List<CheckoutSplit>;
      final sum = legs.fold(0, (x, l) => x + l.amountMinor);
      final own = legs
          .where((l) => l.paymentMethodId == a[#target])
          .fold(0, (x, l) => x + l.amountMinor);
      final rest = own + (a[#dueMinor] as int) - sum;
      return rest < 0 ? 0 : rest;
    }
    if (name == #splitAutoFill) {
      final legs = a[#legs] as List<CheckoutSplit>;
      final typed = a[#typed] as List<String>;
      final open = legs
          .where(
            (l) =>
                l.paymentMethodId != a[#typedId] &&
                !typed.contains(l.paymentMethodId),
          )
          .toList();
      if (open.length != 1) return null;
      final sum = legs.fold(0, (x, l) => x + l.amountMinor);
      final rest = open.single.amountMinor + (a[#dueMinor] as int) - sum;
      return CheckoutSplit(
        paymentMethodId: open.single.paymentMethodId,
        amountMinor: rest < 0 ? 0 : rest,
      );
    }
    if (name == #tenderSummary) {
      final due = a[#dueMinor] as int;
      final tip = a[#tipMinor] as int;
      final tendered = a[#tenderedMinor] as int;
      final dueCash = due + ((a[#tipIsCash] as bool) ? tip : 0);
      final allocated = (a[#splits] as List<CheckoutSplit>).fold(
        0,
        (sum, l) => sum + l.amountMinor,
      );
      return TenderSummaryView(
        chargeTotalMinor: due + tip,
        dueCashMinor: dueCash,
        changeMinor: tendered > dueCash ? tendered - dueCash : 0,
        shortMinor: dueCash > tendered ? dueCash - tendered : 0,
        splitAllocatedMinor: allocated,
        splitRemainingMinor: due - allocated,
        dueLabelKey: (a[#duePriced] as bool) ? 'order.total' : 'order.subtotal',
        dueIsSubtotal: !(a[#duePriced] as bool),
        showsChange: (a[#duePriced] as bool) || !(a[#addsOnTop] as bool),
      );
    }
    if (name == #cashQuickTenders) return const <CashQuickTenderView>[];
    return null;
  }
}

/// A printer bound to a transport that never answers.
class _HangingPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _HangingPrinter(super.bridge);

  @override
  PrinterTransport? activeTransport() => _Hang();
}

class _Hang implements PrinterTransport {
  @override
  Future<void> send(Uint8List bytes) => Completer<void>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}

Future<ProviderContainer> _mount(
  WidgetTester tester,
  _Fake bridge, {
  PrinterService Function(MadarBridge)? printer,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      if (printer != null)
        printerServiceProvider.overrideWithValue(printer(bridge)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: MadarTheme.light(), home: const _Host()),
    ),
  );
  return container;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  testWidgets('closing Charge mid-payment is blocked, and the sale still '
      'reaches the Done flow', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final host = tester.element(find.byType(_Host));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await _settle(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    unawaited(session.charge());
    await tester.pump();
    expect(container.read(checkoutProvider).block, ChargeBlock.charging);

    // System back / the tablet scrim go through maybePop: refused.
    final sheet = tester.element(find.byType(ChargeSheet));
    await Navigator.of(sheet).maybePop();
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);

    // Even a hard pop that bypasses the lock cannot lose the sale.
    Navigator.of(sheet).pop();
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsNothing);

    bridge.checkoutGate.complete(_receipt());
    await _settle(tester);
    final outcome = await pending;
    expect(outcome, isNotNull, reason: 'the money was taken');
    expect(outcome!.orderKey, 'order-1');
    expect(bridge.checkoutCalls, 1);
  });

  testWidgets('nothing opens over a payment on its way, and Charge goes once '
      'it lands', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final pending = showCharge(
      tester.element(find.byType(_Host)),
      const ChargeTarget.bill(_ticket),
      presentDoneCard: false,
    );
    await _settle(tester);
    container.read(checkoutProvider.notifier).selectMethod('card');
    await _settle(tester);
    final customer = find.text(coreWord('customers.search_hint'));
    expect(customer, findsOneWidget);
    await tester.tap(find.byType(MadarMoneyBar));
    await tester.pump();
    expect(bridge.settleCalls, 1);
    await tester.tap(customer, warnIfMissed: false);
    await _settle(tester);
    expect(find.byType(CustomerSheet), findsNothing);
    bridge.settleGate.complete(null);
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(await pending, isNotNull);
  });

  testWidgets('a double tap on Charge opens one Charge on the bill', (
    tester,
  ) async {
    await _mount(tester, _Fake());
    final host = tester.element(find.byType(_Host));
    Future<ChargeOutcome?> tap() => showCharge(
      host,
      const ChargeTarget.bill(_ticket),
      presentDoneCard: false,
    );
    final first = tap();
    expect(await tap(), isNull);
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await _settle(tester);
    expect(await first, isNull);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  testWidgets('a charge says it is open from the moment it is presented '
      'until it is put away', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    expect(container.read(chargeOpenProvider), isFalse);
    final host = tester.element(find.byType(_Host));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await _settle(tester);
    expect(container.read(chargeOpenProvider), isTrue);

    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await _settle(tester);
    expect(await pending, isNull);
    expect(container.read(chargeOpenProvider), isFalse);
  });

  testWidgets('on a split the method lit under the tip is the one it is '
      'booked on', (tester) async {
    final container = await _mount(tester, _Fake());
    unawaited(
      showCharge(
        tester.element(find.byType(_Host)),
        const ChargeTarget.cart(),
        presentDoneCard: false,
      ),
    );
    await _settle(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..openTip()
      ..setTip(500);
    Iterable<String> lit() => tester
        .widgetList<MadarChip>(find.byType(MadarChip))
        .where((c) => c.selected)
        .map((c) => c.label);
    await _settle(tester);
    expect(lit(), ['Cash']);
    session
      ..toggleSplit()
      ..setSplitAmount('card', 8000);
    await _settle(tester);
    expect(container.read(checkoutProvider).effectiveTipMethodId, 'card');
    expect(lit(), ['Card']);
  });

  testWidgets('a charge whose screen is taken away under it is put away', (
    tester,
  ) async {
    final container = await _mount(tester, _Fake());
    tester.view.physicalSize = const Size(500, 834);
    await _settle(tester);
    final pending = showCharge(
      tester.element(find.byType(_Host)),
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await _settle(tester);
    // A window made wide builds the sheet again: Charge is still up.
    tester.view.physicalSize = const Size(1194, 834);
    await _settle(tester);
    expect(container.read(chargeOpenProvider), isTrue);
    // The till closed, or a sign-out: the navigator goes, nothing is popped.
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    await _settle(tester);
    expect(container.read(chargeOpenProvider), isFalse);
    expect(await pending, isNull);
  });

  testWidgets('a charge put away while the money is landing stays open '
      'until the sale is done', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final host = tester.element(find.byType(_Host));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await _settle(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    unawaited(session.charge());
    await tester.pump();
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await _settle(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(
      container.read(chargeOpenProvider),
      isTrue,
      reason: 'the payment is still being taken',
    );

    bridge.checkoutGate.complete(_receipt());
    await _settle(tester);
    expect(await pending, isNotNull);
    expect(container.read(chargeOpenProvider), isFalse);
  });

  testWidgets('a printer that never answers does not hold the sale', (
    tester,
  ) async {
    final bridge = _Fake()..checkoutGate.complete(_receipt());
    final container = await _mount(
      tester,
      bridge,
      printer: _HangingPrinter.new,
    );
    final host = tester.element(find.byType(_Host));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await _settle(tester);
    container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    await container.read(checkoutProvider.notifier).charge();
    await _settle(tester);
    final outcome = await pending;
    expect(outcome, isNotNull);
    expect(outcome!.printState, PrintState.printing);
    // The job still resolves — as a failure once the timeout passes.
    var printed = PrintState.idle;
    unawaited(outcome.printJob!.then((s) => printed = s));
    await tester.pump(kPrintTimeout + const Duration(seconds: 1));
    expect(printed, PrintState.failed);
  });

  test(
    'a print that throws an Error (not an Exception) still answers',
    () async {
      final bridge = _Fake();
      final result = await printReceiptView(
        bridge,
        _ThrowingPrinter(bridge),
        _receipt(),
        kickDrawer: false,
      );
      expect(result, PrintState.failed);
    },
  );

  testWidgets('split amounts typed and then switched off are not sent', (
    tester,
  ) async {
    final bridge = _Fake()..settleGate.complete('order-9');
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.bill(_ticket, tableLabel: 'T1'));
    session
      ..toggleSplit()
      ..setSplitAmount('cash', 4000)
      ..setSplitAmount('card', 6000)
      ..toggleSplit()
      ..selectMethod('cash')
      ..setTendered(10000);
    expect(container.read(checkoutProvider).splitAmounts, isEmpty);
    await session.charge();
    expect(bridge.settleCalls, 1);
    expect(bridge.settledSplits, isEmpty);
  });

  testWidgets('a bill cannot charge without a till, and the bar follows the '
      'one owner the moment a till opens', (tester) async {
    final bridge = _Fake()..tillOpen = false;
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.bill(_ticket, tableLabel: 'T1'));
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    expect(container.read(checkoutProvider).block, ChargeBlock.noTill);
    expect(container.read(checkoutProvider).canChargeExact, isFalse);
    await session.charge();
    expect(bridge.settleCalls, 0, reason: 'no till id to settle against');

    // The till opens (here, on the Till tab, by a pull): the shell re-reads,
    // and the drawer that is already up follows — no new session, no lookup.
    bridge.tillOpen = true;
    container.read(shellProvider.notifier).refresh();
    expect(container.read(checkoutProvider).tillId, _openTill.id);
    expect(container.read(checkoutProvider).block, ChargeBlock.none);
  });

  test('no method is preselected; a shop with one has nothing to pick', () {
    // Owner, 2026-10-11: like a required option or a size, the teller picks.
    expect(
      const CheckoutState(paymentMethods: _methods).effectiveMethodId,
      isNull,
    );
    expect(
      const CheckoutState(
        paymentMethods: _methods,
        selectedMethodId: 'card',
      ).effectiveMethodId,
      'card',
    );
    expect(
      CheckoutState(paymentMethods: [_methods.first]).effectiveMethodId,
      'cash',
    );
  });

  test('a customer this till does not hold yet is still named after the app '
      'was closed and opened', () async {
    final bridge = _Fake()
      ..meta = const CartMeta(
        name: 'Mona',
        customerId: 'c-mona',
        customerName: 'Mona',
      );
    bridge.checkoutGate.complete(_receipt());
    final c = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    addTearDown(c.dispose);
    addTearDown(c.listen(checkoutProvider, (_, _) {}).close);
    final charge = c.read(checkoutProvider.notifier);
    await charge.start(const ChargeTarget.cart(customerId: 'c-mona'));
    expect(c.read(checkoutProvider).customer?.name, 'Mona');
    charge
      ..selectMethod('cash')
      ..setTendered(10000);
    await charge.charge();
    expect(bridge.input?.customerId, 'c-mona');
  });

  testWidgets('the next sale inherits nothing from the last one', (
    tester,
  ) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.cart());
    session
      ..selectMethod('card')
      ..openTip()
      ..setTip(500)
      ..toggleSplit()
      ..setSplitAmount('card', 100);
    await session.start(const ChargeTarget.cart());
    final s = container.read(checkoutProvider);
    expect(s.selectedMethodId, isNull);
    expect(s.tipMinor, 0);
    expect(s.tipOpen, isFalse);
    expect(s.splitMode, isFalse);
    expect(s.splitAmounts, isEmpty);
    // Nothing is preselected: the teller picks the method every sale.
    expect(s.effectiveMethodId, isNull);
    expect(s.block, ChargeBlock.needTender);
  });

  testWidgets('the Done card offers Add points from the outcome alone', (
    tester,
  ) async {
    final bridge = _Fake();
    await _mount(tester, bridge);
    final host = tester.element(find.byType(_Host));
    unawaited(
      showDoneCard(
        host,
        const ChargeOutcome(
          target: ChargeTarget.cart(),
          queued: false,
          amountMinor: 10000,
          methodLabel: 'Cash',
          isCash: true,
          currency: 'EGP',
          createdAt: '2026-09-13T10:05:00Z',
          orderKey: 'order-1',
          loyaltyOffered: true,
        ),
      ),
    );
    await _settle(tester);
    expect(find.text(coreWord('loyalty.add_points')), findsOneWidget);
  });

  testWidgets('in split mode the bar still carries the tip', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.cart());
    session
      ..openTip()
      ..setTip(1500)
      ..toggleSplit();
    expect(container.read(checkoutProvider).chargeTotalMinor, 11500);
  });

  // TILL-4: the drawer opened only as a side effect of the first receipt's
  // print, and only for a sale BOOKED under cash.
  testWidgets('a bill settled in cash while offline opens the drawer with '
      'nothing to print', (tester) async {
    // `null`: the settle is queued; no order, no receipt, no print.
    final bridge = _Fake()..settleGate.complete(null);
    late _RecordingPrinter printer;
    final container = await _mount(
      tester,
      bridge,
      printer: (b) => printer = _RecordingPrinter(b),
    );
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.bill(_ticket, tableLabel: 'T1'));
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    await session.charge();
    await _settle(tester);
    final outcome = container.read(checkoutProvider).outcome!;
    expect(outcome.queued, isTrue);
    // What Add points, and the card's turn from "Queued", find the sale by.
    expect(outcome.orderKey, _ticket.id);
    expect(outcome.canAwardPoints, isTrue);
    expect(printer.kicked, isTrue, reason: 'cash went in; the drawer opens');
  });

  testWidgets('a split with a cash leg under a card primary opens the drawer', (
    tester,
  ) async {
    final bridge = _Fake()
      // Booked under the larger card leg: the receipt says "not cash".
      ..checkoutGate.complete(_receipt(isCash: false));
    late _RecordingPrinter printer;
    final container = await _mount(
      tester,
      bridge,
      printer: (b) => printer = _RecordingPrinter(b),
    );
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.cart());
    session
      ..toggleSplit()
      ..setSplitAmount('card', 7000)
      ..setSplitAmount('cash', 3000);
    await session.charge();
    await _settle(tester);
    expect(bridge.checkoutCalls, 1);
    expect(printer.kicked, isTrue, reason: '30.00 in notes went in');
  });

  testWidgets('a cart refused because its price moved shows the new price, '
      'and the old cash no longer pays it', (tester) async {
    final bridge = _Fake();
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.cart());
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    final charging = session.charge();
    bridge
      ..cartMinor = 12500
      ..checkoutGate.completeError(
        const MadarError.validation(field: 'staff_drink', detail: 'charged'),
      );
    await charging;
    final s = container.read(checkoutProvider);
    expect(s.error, isNotNull);
    expect(s.dueMinor, 12500);
    expect(s.block, ChargeBlock.needTender);
  });

  // TILL-1: the settle carries the total the sheet showed, so a bill that
  // moved under the sheet is refused instead of booked at the new figure.
  testWidgets('a bill is settled at the total the sheet showed', (
    tester,
  ) async {
    final bridge = _Fake()..settleGate.complete('order-9');
    final container = await _mount(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(const ChargeTarget.bill(_ticket, tableLabel: 'T1'));
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    await session.charge();
    expect(bridge.settledExpectedTotal, 10000);
  });
}

/// The drawer-kick bytes this fake core renders.
const _kick = [27, 112, 0];

/// A printer that keeps every byte sent to it.
class _RecordingPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _RecordingPrinter(super.bridge);

  final List<List<int>> sent = [];

  @override
  PrinterTransport? activeTransport() => _Record(sent);

  bool get kicked => sent.any((b) => b.join(',') == _kick.join(','));
}

class _Record implements PrinterTransport {
  _Record(this.sent);

  final List<List<int>> sent;

  @override
  Future<void> send(Uint8List bytes) async => sent.add(bytes.toList());

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fakeCanInvocation(invocation, () => null);
}

class _ThrowingPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _ThrowingPrinter(super.bridge);

  @override
  PrinterTransport? activeTransport() => throw StateError('platform channel');
}
