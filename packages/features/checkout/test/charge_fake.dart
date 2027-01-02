// The Charge sheet over a fake core: the sheet's own tests share it.

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const chargeKick = [27, 112, 0];

const chargeMethods = [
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

const chargeSession = SessionSnapshot(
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

const chargeTill = TillView(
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

const chargeTicket = TicketView(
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

ReceiptView chargeReceipt({bool isCash = true}) => ReceiptView(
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

class ChargeFake implements MadarBridge {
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
    if (name == #currentSession) return chargeSession;
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        branchName: 'Main',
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
      return Future<List<PaymentMethodView>>.value(chargeMethods);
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
          programName: 'Main Rewards',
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
    if (name == #ownOpenTill) return tillOpen ? chargeTill : null;
    if (name == #currentTill) {
      return Future<TillView?>.value(tillOpen ? chargeTill : null);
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
      return Future<Uint8List>.value(Uint8List.fromList(chargeKick));
    }
    if (name == #orderReceiptView) {
      return Future<ReceiptView>.value(chargeReceipt());
    }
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
class HangingPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  HangingPrinter(super.bridge);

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

class ChargeHost extends StatelessWidget {
  const ChargeHost({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}

Future<ProviderContainer> mountCharge(
  WidgetTester tester,
  ChargeFake bridge, {
  PrinterService Function(MadarBridge)? printer,
  Widget Function(Widget child)? wrap,
  TextDirection direction = TextDirection.ltr,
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
      child: MaterialApp(
        theme: MadarTheme.light(),
        debugShowCheckedModeBanner: false,
        builder: (_, app) =>
            Directionality(textDirection: direction, child: app!),
        home: wrap?.call(const ChargeHost()) ?? const ChargeHost(),
      ),
    ),
  );
  return container;
}

Future<void> settleCharge(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}
