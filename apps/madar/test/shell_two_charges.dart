part of 'shell_render_test.dart';

// ── Two Charges at once, over the real shell ─────────────────────────────────
//
// On a wide till the counter's Charge is a page of Sell, beside a rail that
// still works: a teller waiting for the counter customer can charge a table's
// bill, or look a customer up, on another tab. Each Charge takes the money of
// the sale it was opened for, and the cart being charged does not change.

/// The counter's cart, a regular's usual, and T5's bill.
const int _counterMinor = 17500;
const int _usualMinor = 8000;
const int _t5Minor = 64000;

class _TwoChargesBridge extends _CustomersShellBridge {
  _TwoChargesBridge({this.billTable = 't5', super.rtl});

  /// Every sale taken: `cart` or the bill's id, and the cash each cart took.
  final List<String> taken = [];
  final List<int> tendered = [];

  /// The parked orders closed as sold.
  final List<String> completed = [];

  /// Where the bill sits; null for one opened with no table.
  final String? billTable;

  /// Set to hold the counter's payment on its way.
  Completer<void>? landing;

  List<CartLineView> _lines = [_cartLine('latte', 'Latte', _counterMinor, 1)];

  int get cartMinor => _sum(_lines);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final pick = fakeTellerPickInvocation(invocation);
    if (pick != null) return pick;
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #cartLines:
        return Future.value(a[#tableId] == null ? _lines : <CartLineView>[]);
      case #cartTotals:
        return Future.value(
          CartTotals(
            itemCount: _lines.length,
            subtotalMinor: cartMinor,
            discountMinor: 0,
            taxMinor: 0,
            serviceChargeMinor: 0,
            totalMinor: cartMinor,
          ),
        );
      case #cartMeta:
        return Future.value(const CartMeta(name: '', draftId: 'parked-9'));
      case #cartAddConfigured:
        _lines = [..._lines, _cartLine('usual', 'Usual', _usualMinor, 1)];
        return Future.value(_lines);
      case #cartRewardLines || #ticketRewardLines:
        return const <RewardLineInput>[];
      case #cartDiscountId:
        return Future<String?>.value();
      case #cartDiscount:
        return Future.value(const CartDiscountView(kind: '', offMinor: 0));
      case #completeDraft:
        completed.add(a[#id] as String);
        return Future<void>.value();
      case #listOpenTickets:
        return Future.value([
          if (!taken.contains('tk-5'))
            TicketView(
              ready: true,
              id: 'tk-5',
              ticketRef: 'T-0413',
              tableId: billTable,
              status: 'ready',
              guestCount: 2,
              subtotalMinor: _t5Minor,
              openedAt: '2026-12-24T10:00:00Z',
              queuedOffline: false,
              lines: const [],
              bill: const TicketBillView(
                subtotalMinor: _t5Minor,
                discountMinor: 0,
                serviceChargeMinor: 0,
                taxMinor: 0,
                totalMinor: _t5Minor,
                taxRate: 0,
                serviceChargeRate: 0,
                taxInclusive: true,
                serviceChargeTaxable: false,
                serviceChargeWaivedMinor: 0,
              ),
            ),
        ]);
      case #availablePaymentMethods:
        return Future.value(const [
          PaymentMethodView(
            id: 'cash',
            name: 'Cash',
            isCash: true,
            icon: 'cash',
            color: '#178A4C',
          ),
        ]);
      case #canWaiveServiceCharge:
        return false;
      case #decideBillDiscount:
        return const ActDecisionView(outcome: 'allow', reason: '');
      case #cashQuickTenders:
        return const <CashQuickTenderView>[];
      case #tenderSummary:
        final due = a[#dueMinor] as int;
        final given = a[#tenderedMinor] as int;
        return TenderSummaryView(
          chargeTotalMinor: due,
          dueCashMinor: due,
          changeMinor: math.max(0, given - due),
          shortMinor: math.max(0, due - given),
          splitAllocatedMinor: 0,
          splitRemainingMinor: due,
          dueLabelKey: 'order.total',
          dueIsSubtotal: false,
          showsChange: true,
        );
      case #checkout:
        return _checkout(a[#input] as CheckoutInput);
      case #settleTicket:
        taken.add(a[#ticketId] as String);
        return Future<String?>.value('o-bill');
      case #orderReceiptView:
        return Future.value(_paid(_t5Minor));
    }
    return super.noSuchMethod(invocation);
  }

  Future<ReceiptView> _checkout(CheckoutInput input) async {
    await landing?.future;
    final receipt = _paid(cartMinor);
    taken.add('cart');
    tendered.add(input.amountTenderedMinor);
    _lines = const [];
    return receipt;
  }

  ReceiptView _paid(int minor) => ReceiptView(
    deals: const [],
    payments: const [],
    localOrderId: 'order-$minor',
    orderNumber: 1042,
    isVoided: false,
    lines: const [],
    paymentLabel: 'Cash',
    subtotalMinor: minor,
    discountMinor: 0,
    taxMinor: 0,
    serviceChargeMinor: 0,
    deliveryFeeMinor: 0,
    totalMinor: minor,
    tipMinor: 0,
    amountTenderedMinor: minor,
    changeMinor: 0,
    isCash: true,
    isDelivery: false,
    queuedOffline: false,
    createdAt: '2026-12-24T10:05:00Z',
    displayNumber: '',
    serviceChargeWaivedMinor: 0,
    taxInclusive: true,
    taxRate: 0,
  );
}

/// Charge pressed on the counter's cart, 200.00 typed as handed over.
Future<(_TwoChargesBridge, ProviderContainer)> _counterCharging(
  WidgetTester tester, {
  String? billTable = 't5',
}) async {
  final bridge = _TwoChargesBridge(billTable: billTable);
  final container = await _mount(tester, bridge: bridge, size: _ipad);
  await tester.tap(find.byType(MadarMoneyBar).hitTestable().first);
  await _settle(tester);
  container.read(checkoutProvider.notifier).setTendered(20000);
  await _settle(tester);
  return (bridge, container);
}

Future<void> _chargeT5(WidgetTester tester) async {
  await _tab(tester, 'queue');
  await tester.tap(find.text('Charge').hitTestable().first);
  await _settle(tester);
}

Future<void> _exact(WidgetTester tester) async {
  await tester.tap(find.text(coreWord('order.exact')).hitTestable().first);
  await _settle(tester);
}

void twoChargesMain() {
  testWidgets("a bill's Charge opened and closed over the counter's leaves "
      'the counter as it was', (tester) async {
    final (bridge, container) = await _counterCharging(tester);
    await _chargeT5(tester);
    expect(container.read(checkoutProvider).dueMinor, _t5Minor);
    await tester.tap(
      find
          .byWidgetPredicate(
            (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.close,
          )
          .hitTestable()
          .first,
    );
    await _settle(tester);
    await _tab(tester, 'sell');
    final s = container.read(checkoutProvider);
    expect((s.dueMinor, s.tenderedMinor), (_counterMinor, 20000));
    await _exact(tester);
    expect(bridge.taken, ['cart']);
    expect(bridge.tendered, [_counterMinor]);
  });

  testWidgets("a bill paid over the counter's Charge sells nothing at the "
      'counter', (tester) async {
    final (bridge, container) = await _counterCharging(tester);
    await _chargeT5(tester);
    await _exact(tester);
    expect(bridge.taken, ['tk-5']);
    expect(bridge.completed, isEmpty);
    await _tab(tester, 'sell');
    expect(find.byType(ChargeSheet).hitTestable(), findsOneWidget);
    expect(container.read(checkoutProvider).dueMinor, _counterMinor);
    await _exact(tester);
    expect(bridge.taken, ['tk-5', 'cart']);
    expect(bridge.completed, ['parked-9']);
  });

  testWidgets("the counter's payment landing under a bill's Charge finishes "
      'the counter only', (tester) async {
    final (bridge, container) = await _counterCharging(tester);
    bridge.landing = Completer<void>();
    await _exact(tester);
    await _chargeT5(tester);
    bridge.landing!.complete();
    await _settle(tester);
    expect(bridge.taken, ['cart']);
    final s = container.read(checkoutProvider);
    expect((s.dueMinor, s.outcome), (_t5Minor, null));
    await _exact(tester);
    expect(bridge.taken, ['cart', 'tk-5']);
    await _tab(tester, 'sell');
    expect(find.byType(ChargeSheet), findsNothing);
    expect(bridge.completed, ['parked-9']);
  });

  testWidgets('a round for a bill with no table, which is built on the '
      "counter's cart, waits while that cart is being charged", (tester) async {
    final (_, container) = await _counterCharging(tester, billTable: null);
    await _tab(tester, 'queue');
    await tester.tap(
      find.text(coreWord('queue.open_bill')).hitTestable().first,
    );
    await _settle(tester);
    await tester.tap(
      find.text(coreWord('tables.add_round')).hitTestable().first,
    );
    await _settle(tester);
    expect(container.read(cartProvider(null)).activeTicketId, isNull);
    expect(find.text(coreWord('sell.cart_locked')), findsWidgets);
  });

  testWidgets("a regular's usual is not added to the cart being charged, and "
      'the teller is told why', (tester) async {
    final (bridge, _) = await _counterCharging(tester);
    await _tab(tester, 'customers');
    await tester.tap(find.text('Mona Adel').hitTestable().first);
    await _settle(tester);
    await tester.tap(
      find.text(coreWord('customers.add_usual')).hitTestable().first,
    );
    await _settle(tester);
    expect(bridge.cartMinor, _counterMinor);
    expect(find.text(coreWord('sell.cart_locked')), findsWidgets);
    await _tab(tester, 'sell');
    await _exact(tester);
    expect(bridge.tendered, [_counterMinor]);
  });
}
