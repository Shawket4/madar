// "Who's serving?" — the gate at the top of the Charge sheet, on a branch that
// asks (`pick_teller_at_checkout`). The core decides who is listed and how
// (Focused / All) and refuses a sale without the person; the sheet's job is
// the lock: no tender until someone is picked, every caller, every
// container. A branch that does not ask sees the sheet exactly as before.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  userId: 'u-sara',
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
  tellerId: 'u-sara',
  tellerName: 'Sara',
  openingCashMinor: 0,
  openedAt: '2026-10-30T09:00:00Z',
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
  openedAt: '2026-10-30T10:00:00Z',
  queuedOffline: false,
  lines: [],
);

const _online = DeliveryOrderView(
  byPhone: false,
  id: 'd-118',
  orderRef: '#D-118',
  channel: 'outside',
  status: 'ready',
  customerName: 'Nour Hassan',
  customerPhone: '0122 333 4455',
  subtotalMinor: 10000,
  discountMinor: 0,
  deliveryFeeMinor: 0,
  taxMinor: 0,
  taxInclusive: false,
  totalMinor: 10000,
  itemCount: 1,
  lines: [],
  createdAt: '2026-10-30T09:40:00Z',
  extraPrepMinutes: 0,
  isTerminal: false,
  contactOverride: false,
);

const _mona = PickPerson(
  userId: 'u-mona',
  name: 'Mona',
  onShiftSince: '2026-10-30T07:58:00Z',
);
const _karim = PickPerson(
  userId: 'u-karim',
  name: 'Karim',
  onShiftSince: '2026-10-30T08:02:00Z',
);
const _aya = PickPerson(userId: 'u-aya', name: 'Aya');
const _sara = PickPerson(userId: 'u-sara', name: 'Sara');

/// Karim and Mona clocked in; Aya and Sara behind More.
const _focused = TellerPick(
  required_: true,
  requiredOnline: true,
  atHandover: false,
  mode: PickMode.focused,
  primary: [_karim, _mona],
  more: [_aya, _sara],
);

/// No good Dawam data: everyone at once.
const _all = TellerPick(
  required_: true,
  requiredOnline: true,
  atHandover: false,
  mode: PickMode.all,
  primary: [_aya, _karim, _mona, _sara],
  more: [],
);

ReceiptView _receipt() => const ReceiptView(
  deals: [],
  localOrderId: 'order-1',
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 10000,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 10000,
  tipMinor: 0,
  amountTenderedMinor: 10000,
  changeMinor: 0,
  isCash: true,
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-10-30T10:05:00Z',
  payments: [],
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0,
);

class _Fake implements MadarBridge {
  _Fake(this.pick);

  final TellerPick pick;

  /// The core's till: open unless a test closes it.
  bool tillOpen = true;

  /// Every money call, with the person it named.
  final List<(Symbol, String?)> charged = [];
  CheckoutInput? lastInput;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final picked = fakeTellerPickInvocation(invocation, pick);
    if (picked != null) return picked;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String);
    if (name == #canWaiveServiceCharge) return false;
    if (name == #cartRewardLines || name == #ticketRewardLines) {
      return const <RewardLineInput>[];
    }
    if (name == #isRtl) return false;
    if (name == #locale) return 'en';
    if (name == #currentSession) return _session;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        branchName: 'Rue',
        reconfiguring: false,
        configured: true,
      );
    }
    if (name == #orgLogoLocalPath) return null;
    if (name == #receiptFooter) return 'Thank you!';
    if (name == #availablePaymentMethods) {
      return Future<List<PaymentMethodView>>.value(_methods);
    }
    if (name == #listDiscounts) {
      return Future<List<DiscountView>>.value(const []);
    }
    if (name == #loyaltySettings) {
      return Future<LoyaltyProgrammeView>.value(
        const LoyaltyProgrammeView(
          enabled: false,
          mode: 'points',
          programName: '',
          balanceLabel: '',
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
        const CartTotals(
          itemCount: 1,
          subtotalMinor: 10000,
          discountMinor: 0,
          taxMinor: 0,
          serviceChargeMinor: 0,
          totalMinor: 10000,
        ),
      );
    }
    if (name == #cartLines) return Future<List<CartLineView>>.value(const []);
    if (name == #ownOpenTill) return tillOpen ? _openTill : null;
    if (name == #currentTill) {
      return Future<TillView?>.value(tillOpen ? _openTill : null);
    }
    if (name == #checkout) {
      lastInput = a[#input] as CheckoutInput;
      charged.add((name, lastInput!.soldBy));
      return Future<ReceiptView>.value(_receipt());
    }
    if (name == #settleTicket) {
      charged.add((name, a[#soldBy] as String?));
      return Future<String?>.value('order-9');
    }
    if (name == #deliveryFinalize) {
      charged.add((name, a[#soldBy] as String?));
      return Future<DeliveryFinalizeView>.value(
        const DeliveryFinalizeView(orderId: 'order-7', warnings: []),
      );
    }
    if (name == #orderReceiptView) return Future<ReceiptView>.value(_receipt());
    if (name == #splitRestHere) {
      final legs = a[#legs] as List<CheckoutSplit>;
      final sum = legs.fold(0, (x, l) => x + l.amountMinor);
      final own = legs
          .where((l) => l.paymentMethodId == a[#target])
          .fold(0, (x, l) => x + l.amountMinor);
      final rest = own + (a[#dueMinor] as int) - sum;
      return rest < 0 ? 0 : rest;
    }
    if (name == #splitAutoFill) return null;
    if (name == #tenderSummary) {
      final due = a[#dueMinor] as int;
      final tip = a[#tipMinor] as int;
      final tendered = a[#tenderedMinor] as int;
      final allocated = (a[#splits] as List<CheckoutSplit>).fold(
        0,
        (sum, l) => sum + l.amountMinor,
      );
      return TenderSummaryView(
        chargeTotalMinor: due + tip,
        dueCashMinor: due,
        changeMinor: tendered > due ? tendered - due : 0,
        shortMinor: due > tendered ? due - tendered : 0,
        splitAllocatedMinor: allocated,
        splitRemainingMinor: due - allocated,
        dueLabelKey: 'order.total',
        dueIsSubtotal: false,
        showsChange: true,
      );
    }
    if (name == #cashQuickTenders) return const <CashQuickTenderView>[];
    if (name == #formatMoney) return '${a[#minor]}';
    if (name == #decideBillDiscount) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    return null;
  }
}

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}

Future<ProviderContainer> _mount(WidgetTester tester, _Fake bridge) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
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

/// Open Charge for [target] and let its session load; the record holds
/// what `showCharge` will resolve with.
Future<(Future<ChargeOutcome?>,)> _open(
  WidgetTester tester,
  ChargeTarget target,
) async {
  final host = tester.element(find.byType(_Host));
  final pending = showCharge(host, target, presentDoneCard: false);
  await _settle(tester);
  return (pending,);
}

Finder _tile(PickPerson p) => find.byKey(ValueKey('teller-pick-${p.userId}'));

bool _selected(WidgetTester tester, PickPerson p) =>
    tester.widget<Semantics>(_tile(p)).properties.selected ?? false;

/// Tap [f] where it is — scrolled into view first. A locked control is
/// still on the screen, and the tap must not reach it: no hit-test warning.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f, warnIfMissed: false);
  await _settle(tester);
}

final Finder _bar = find.byType(MadarMoneyBar);

/// The focus on what holds the sheet rather than in it, as the app leaves it
/// on a computer (the panel's page took it first): the keys must still reach
/// the sheet (they listen to the keyboard itself).
Future<void> _focusElsewhere(WidgetTester tester) async {
  // The default disposition: the enclosing scope itself takes the focus.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
}

/// One key press, as a hardware keyboard sends it.
Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  String? character,
}) async {
  await tester.sendKeyEvent(key, character: character);
  await _settle(tester);
}

final Finder _hint = find.text(coreWord('charge.pick_hint'));
final Finder _title = find.text(coreWord('charge.who_serving'));

void main() {
  testWidgets('a branch that does not ask sees the sheet exactly as before', (
    tester,
  ) async {
    final bridge = _Fake(kTellerPickOff);
    final container = await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    expect(_title, findsNothing);
    expect(_hint, findsNothing);
    expect(find.text(coreWord('charge.on_shift_now')), findsNothing);
    // Exact charges at once, naming nobody.
    await _tap(tester, find.text('Cash'));
    expect(container.read(checkoutProvider).selectedMethodId, 'cash');
    await _tap(tester, find.text(coreWord('order.exact')));
    expect(bridge.charged, [(#checkout, null)]);
  });

  group('the tender stays locked until someone is picked', () {
    testWidgets('cart: methods, Exact and the bar', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      expect(_title, findsOneWidget);
      expect(_hint, findsOneWidget);
      // The total is still on the screen while the tender is locked: the
      // hero, and the bar shows its figure rather than a reason.
      expect(find.byType(AnimatedMoneyText), findsWidgets);
      final bar = tester.widget<MadarMoneyBar>(_bar);
      expect((bar.enabled, bar.reason, bar.amountMinor), (false, null, 10000));

      await _tap(tester, find.text('Cash'));
      expect(container.read(checkoutProvider).selectedMethodId, isNull);
      // Even with cash in hand (a tender the sheet already held), neither
      // Exact nor the bar takes the money.
      container.read(checkoutProvider.notifier)
        ..selectMethod('cash')
        ..setTendered(10000);
      await _settle(tester);
      expect(container.read(checkoutProvider).block, ChargeBlock.none);
      expect(find.text(coreWord('order.exact')), findsOneWidget);
      await _tap(tester, find.text(coreWord('order.exact')));
      await _tap(tester, _bar);
      expect(bridge.charged, isEmpty, reason: 'no tender before a person');
      expect(tester.widget<MadarMoneyBar>(_bar).enabled, isFalse);

      // Nothing is preselected; one tap picks.
      for (final p in _all.primary) {
        expect(_selected(tester, p), isFalse);
      }
      await _tap(tester, _tile(_mona));
      expect(_selected(tester, _mona), isTrue);
      expect(_hint, findsNothing);
      // Tapping someone else changes the pick.
      await _tap(tester, _tile(_karim));
      expect(_selected(tester, _karim), isTrue);
      expect(_selected(tester, _mona), isFalse);

      await _tap(tester, find.text(coreWord('order.exact')));
      expect(bridge.charged, [(#checkout, 'u-karim')]);
    });

    testWidgets('cart: split', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _tap(tester, find.text(coreWord('order.split_payment')));
      expect(container.read(checkoutProvider).splitMode, isFalse);

      await _tap(tester, _tile(_aya));
      await _tap(tester, find.text(coreWord('order.split_payment')));
      expect(container.read(checkoutProvider).splitMode, isTrue);
      container.read(checkoutProvider.notifier)
        ..setSplitAmount('cash', 4000)
        ..setSplitAmount('card', 6000);
      await _settle(tester);
      await _tap(tester, _bar);
      expect(bridge.charged, [(#checkout, 'u-aya')]);
      expect(bridge.lastInput!.splits, hasLength(2));
    });

    testWidgets('bill settle', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.bill(_ticket, tableLabel: 'T1'));
      expect(_title, findsOneWidget);
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, isEmpty);
      expect(container.read(checkoutProvider).selectedMethodId, isNull);

      await _tap(tester, _tile(_sara));
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, [(#settleTicket, 'u-sara')]);
    });

    testWidgets('an online order charged at the till', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.online(_online));
      expect(_title, findsOneWidget);
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, isEmpty);
      expect(container.read(checkoutProvider).selectedMethodId, isNull);

      await _tap(tester, _tile(_mona));
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, [(#deliveryFinalize, 'u-mona')]);
    });
  });

  group('a branch that asks at the handover', () {
    final atHandover = TellerPick(
      required_: false,
      requiredOnline: true,
      atHandover: true,
      mode: _all.mode,
      primary: _all.primary,
      more: _all.more,
    );

    testWidgets('a counter sale and a bill are not asked at Charge', (
      tester,
    ) async {
      for (final target in const [
        ChargeTarget.cart(),
        ChargeTarget.bill(_ticket, tableLabel: 'T1'),
      ]) {
        final bridge = _Fake(atHandover);
        await _mount(tester, bridge);
        await _open(tester, target);
        expect(_title, findsNothing);
        expect(_hint, findsNothing);
        await _tap(tester, find.text('Cash'));
        await _tap(tester, find.text(coreWord('order.exact')));
        expect(bridge.charged, hasLength(1), reason: '$target');
        expect(bridge.charged.single.$2, isNull, reason: 'nobody named');
      }
    });

    testWidgets('an online order is still asked at Charge', (tester) async {
      final bridge = _Fake(atHandover);
      await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.online(_online));
      expect(_title, findsOneWidget);
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, isEmpty);
      await _tap(tester, _tile(_mona));
      await _tap(tester, find.text('Card'));
      await _tap(tester, _bar);
      expect(bridge.charged, [(#deliveryFinalize, 'u-mona')]);
    });
  });

  testWidgets('with no till open the bar still says so, person or not', (
    tester,
  ) async {
    final bridge = _Fake(_all)..tillOpen = false;
    await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    expect(_hint, findsOneWidget);
    expect(
      tester.widget<MadarMoneyBar>(_bar).reason,
      coreWord('waiter.need_shift'),
    );
  });

  testWidgets('Focused: the people on shift, and More reveals the rest', (
    tester,
  ) async {
    final bridge = _Fake(_focused);
    await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    expect(find.text(coreWord('charge.on_shift_now')), findsOneWidget);
    expect(_tile(_karim), findsOneWidget);
    expect(_tile(_mona), findsOneWidget);
    expect(_tile(_aya), findsNothing);
    expect(_tile(_sara), findsNothing);
    final more = find.text(
      coreWord('charge.pick_more').replaceAll('{count}', '2'),
    );
    expect(more, findsOneWidget);

    await _tap(tester, more);
    expect(_tile(_aya), findsOneWidget);
    expect(_tile(_sara), findsOneWidget);
    expect(find.text(coreWord('charge.pick_fewer')), findsOneWidget);
    // Someone from the rest can be picked like anyone else.
    await _tap(tester, _tile(_sara));
    expect(_selected(tester, _sara), isTrue);

    await _tap(tester, find.text(coreWord('charge.pick_fewer')));
    expect(_tile(_aya), findsNothing);
    expect(more, findsOneWidget);
  });

  testWidgets('All: everyone at once, no More', (tester) async {
    final bridge = _Fake(_all);
    await _mount(tester, bridge);
    await _open(tester, const ChargeTarget.cart());
    for (final p in _all.primary) {
      expect(_tile(p), findsOneWidget);
    }
    expect(find.text(coreWord('charge.on_shift_now')), findsNothing);
    expect(find.text(coreWord('charge.pick_fewer')), findsNothing);
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('the pick is never carried into the next opening', (
    tester,
  ) async {
    final bridge = _Fake(_all);
    await _mount(tester, bridge);
    final (first,) = await _open(tester, const ChargeTarget.cart());
    await _tap(tester, _tile(_mona));
    expect(_selected(tester, _mona), isTrue);
    await Navigator.of(tester.element(find.byType(ChargeSheet))).maybePop();
    await _settle(tester);
    expect(await first, isNull, reason: 'closed without charging');

    await _open(tester, const ChargeTarget.cart());
    expect(_selected(tester, _mona), isFalse);
    expect(_hint, findsOneWidget);
  });

  // Owner, 2026-12-05: the till on a computer. A whole sale without the
  // mouse; with no keyboard attached nothing here shows or changes.
  group('a hardware keyboard', () {
    testWidgets('1–9 pick the person, F1 the method, the keypad types the '
        'cash, Enter charges', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      // Nobody picked yet: a digit is a person, never money.
      await _key(tester, LogicalKeyboardKey.digit2, character: '2');
      expect(_selected(tester, _karim), isTrue, reason: 'the second tile');
      expect(container.read(checkoutProvider).tenderedMinor, 0);

      // F1: the first method, cash. Nothing is preselected.
      expect(container.read(checkoutProvider).selectedMethodId, isNull);
      await _key(tester, LogicalKeyboardKey.f1);
      expect(container.read(checkoutProvider).selectedMethodId, 'cash');

      // A keypad digit starts the cash received and lands in its field,
      // which takes the rest of the figure and the Enter.
      await _key(tester, LogicalKeyboardKey.numpad1, character: '1');
      expect(container.read(checkoutProvider).tenderedMinor, 100);
      final amount = find.byType(MadarAmountField);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: amount, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      await tester.enterText(amount, '150');
      await _settle(tester);
      expect(container.read(checkoutProvider).tenderedMinor, 15000);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester);
      expect(bridge.charged, [(#checkout, 'u-karim')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('Space is Exact; Alt+digit changes the person afterwards', (
      tester,
    ) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      // Locked for a person: neither Space nor Enter takes money.
      container.read(checkoutProvider.notifier).selectMethod('cash');
      await _settle(tester);
      await _key(tester, LogicalKeyboardKey.space, character: ' ');
      await _key(tester, LogicalKeyboardKey.enter);
      expect(bridge.charged, isEmpty);

      await _key(tester, LogicalKeyboardKey.digit1, character: '1');
      expect(_selected(tester, _aya), isTrue);
      // Someone is picked: Alt+3 changes who too (a bare 3 would as well).
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await _key(tester, LogicalKeyboardKey.digit3, character: '3');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);
      expect(_selected(tester, _mona), isTrue);
      expect(container.read(checkoutProvider).tenderedMinor, 0);

      await _key(tester, LogicalKeyboardKey.space, character: ' ');
      expect(bridge.charged, [(#checkout, 'u-mona')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    // Owner, 2026-12-05: "the numbers work once": a second digit has to
    // pick another person, as many times as it takes.
    testWidgets('the number row picks the person again and again; it is '
        'never money', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      container.read(checkoutProvider.notifier).selectMethod('cash');
      await _settle(tester);

      for (final (key, char, who) in [
        (LogicalKeyboardKey.digit2, '2', _karim),
        (LogicalKeyboardKey.digit3, '3', _mona),
        (LogicalKeyboardKey.digit1, '1', _aya),
        (LogicalKeyboardKey.digit2, '2', _karim),
      ]) {
        await _key(tester, key, character: char);
        expect(_selected(tester, who), isTrue, reason: 'digit $char');
      }
      expect(container.read(checkoutProvider).tenderedMinor, 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    // The keypad is for money, before a person is picked too, and every
    // digit stays: the field it lands in must not select the first one as
    // it takes the focus, or the next digit (typed into the field by the
    // system) replaces it. Num Lock off, its keys still type digits.
    testWidgets('the keypad types the cash and every digit stays', (
      tester,
    ) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      container.read(checkoutProvider.notifier).selectMethod('cash');
      await _settle(tester);

      await _key(tester, LogicalKeyboardKey.numpad5, character: '5');
      expect(container.read(checkoutProvider).tenderedMinor, 500);
      expect(_hint, findsOneWidget, reason: 'nobody picked: still asked');
      final editable = tester.widget<EditableText>(
        find.descendant(
          of: find.byType(MadarAmountField),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.focusNode.hasFocus, isTrue);
      final value = editable.controller.value;
      expect(
        value.selection,
        TextSelection.collapsed(offset: value.text.length),
      );
      // The next digit, as the system types it: into the selection.
      tester.testTextInput.updateEditingValue(
        value.replaced(value.selection, '0'),
      );
      await _settle(tester);
      expect(container.read(checkoutProvider).tenderedMinor, 5000);

      // Num Lock off: the keypad's 7 arrives as Home, and is still a 7.
      container.read(checkoutProvider.notifier).setTendered(0);
      await _focusElsewhere(tester);
      await tester.sendKeyEvent(
        LogicalKeyboardKey.home,
        physicalKey: PhysicalKeyboardKey.numpad7,
      );
      await _settle(tester);
      expect(container.read(checkoutProvider).tenderedMinor, 700);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    // Settings › Keyboard keys: Always shown is the default.
    testWidgets('by default each control shows its key, Alt or not', (
      tester,
    ) async {
      await _mount(tester, _Fake(_all));
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      expect(MadarKeyLegend.always.value, isTrue);
      expect(find.text('F1'), findsOneWidget, reason: 'cash');
      expect(find.text('Enter'), findsOneWidget, reason: 'the Charge bar');
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets("set to Hold Alt: holding Alt shows each control's key; "
        'letting go hides them', (tester) async {
      MadarKeyLegend.always.value = false;
      addTearDown(() => MadarKeyLegend.always.value = true);
      await _mount(tester, _Fake(_all));
      await _open(tester, const ChargeTarget.cart());
      await _focusElsewhere(tester);
      expect(find.text('F1'), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      // Not at once: Alt on its way to another key never flashes it.
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('F1'), findsNothing);
      await tester.pump(MadarKeyLegend.holdFor);
      expect(find.text('F1'), findsOneWidget, reason: 'cash');
      expect(find.text('F2'), findsOneWidget, reason: 'card');
      expect(find.text('Enter'), findsOneWidget, reason: 'the Charge bar');
      // The people answer to their place among the tiles.
      for (final n in ['1', '2', '3', '4']) {
        expect(find.text(n), findsOneWidget);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      expect(find.text('F1'), findsNothing);
      expect(find.text('Enter'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    // Gated by OS (owner, 2026-12-05): off a computer (the test default is
    // Android) a digit picks nobody, Enter takes no money, Alt shows nothing.
    testWidgets('off a computer the keys do nothing', (tester) async {
      final bridge = _Fake(_all);
      final container = await _mount(tester, bridge);
      await _open(tester, const ChargeTarget.cart());
      await _key(tester, LogicalKeyboardKey.digit2, character: '2');
      expect(_selected(tester, _karim), isFalse);
      await _key(tester, LogicalKeyboardKey.f1);
      expect(container.read(checkoutProvider).selectedMethodId, isNull);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('F1'), findsNothing);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await _settle(tester);
      expect(bridge.charged, isEmpty);
    });
  });
}
