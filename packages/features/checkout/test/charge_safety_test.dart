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

import 'charge_fake.dart';

void main() {
  testWidgets('closing Charge mid-payment is blocked, and the sale still '
      'reaches the Done flow', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
    final host = tester.element(find.byType(ChargeHost));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    unawaited(session.charge());
    await tester.pump();
    expect(container.read(checkoutProvider).block, ChargeBlock.charging);

    // System back / the tablet scrim go through maybePop: refused.
    final sheet = tester.element(find.byType(ChargeSheet));
    await Navigator.of(sheet).maybePop();
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);

    // Even a hard pop that bypasses the lock cannot lose the sale.
    Navigator.of(sheet).pop();
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsNothing);

    bridge.checkoutGate.complete(chargeReceipt());
    await settleCharge(tester);
    final outcome = await pending;
    expect(outcome, isNotNull, reason: 'the money was taken');
    expect(outcome!.orderKey, 'order-1');
    expect(bridge.checkoutCalls, 1);
  });

  testWidgets('nothing opens over a payment on its way, and Charge goes once '
      'it lands', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
    final pending = showCharge(
      tester.element(find.byType(ChargeHost)),
      const ChargeTarget.bill(chargeTicket),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    container.read(checkoutProvider.notifier).selectMethod('card');
    await settleCharge(tester);
    final customer = find.text(coreWord('customers.search_hint'));
    expect(customer, findsOneWidget);
    await tester.tap(find.byType(MadarMoneyBar));
    await tester.pump();
    expect(bridge.settleCalls, 1);
    await tester.tap(customer, warnIfMissed: false);
    await settleCharge(tester);
    expect(find.byType(CustomerSheet), findsNothing);
    bridge.settleGate.complete(null);
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(await pending, isNotNull);
  });

  testWidgets('a double tap on Charge opens one Charge on the bill', (
    tester,
  ) async {
    await mountCharge(tester, ChargeFake());
    final host = tester.element(find.byType(ChargeHost));
    Future<ChargeOutcome?> tap() => showCharge(
      host,
      const ChargeTarget.bill(chargeTicket),
      presentDoneCard: false,
    );
    final first = tap();
    expect(await tap(), isNull);
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(await first, isNull);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  testWidgets('a charge says it is open from the moment it is presented '
      'until it is put away', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
    expect(container.read(chargeOpenProvider), isFalse);
    final host = tester.element(find.byType(ChargeHost));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    expect(container.read(chargeOpenProvider), isTrue);

    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(await pending, isNull);
    expect(container.read(chargeOpenProvider), isFalse);
  });

  testWidgets('on a split the method lit under the tip is the one it is '
      'booked on', (tester) async {
    final container = await mountCharge(tester, ChargeFake());
    unawaited(
      showCharge(
        tester.element(find.byType(ChargeHost)),
        const ChargeTarget.cart(),
        presentDoneCard: false,
      ),
    );
    await settleCharge(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..openTip()
      ..setTip(500);
    Iterable<String> lit() => tester
        .widgetList<MadarChip>(find.byType(MadarChip))
        .where((c) => c.selected)
        .map((c) => c.label);
    await settleCharge(tester);
    expect(lit(), ['Cash']);
    session
      ..toggleSplit()
      ..setSplitAmount('card', 8000);
    await settleCharge(tester);
    expect(container.read(checkoutProvider).effectiveTipMethodId, 'card');
    expect(lit(), ['Card']);
  });

  testWidgets('a charge whose screen is taken away under it is put away', (
    tester,
  ) async {
    final container = await mountCharge(tester, ChargeFake());
    tester.view.physicalSize = const Size(500, 834);
    await settleCharge(tester);
    final pending = showCharge(
      tester.element(find.byType(ChargeHost)),
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    // A window made wide builds the sheet again: Charge is still up.
    tester.view.physicalSize = const Size(1194, 834);
    await settleCharge(tester);
    expect(container.read(chargeOpenProvider), isTrue);
    // The till closed, or a sign-out: the navigator goes, nothing is popped.
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    await settleCharge(tester);
    expect(container.read(chargeOpenProvider), isFalse);
    expect(await pending, isNull);
  });

  testWidgets('a charge put away while the money is landing stays open '
      'until the sale is done', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
    final host = tester.element(find.byType(ChargeHost));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    final session = container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    unawaited(session.charge());
    await tester.pump();
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(
      container.read(chargeOpenProvider),
      isTrue,
      reason: 'the payment is still being taken',
    );

    bridge.checkoutGate.complete(chargeReceipt());
    await settleCharge(tester);
    expect(await pending, isNotNull);
    expect(container.read(chargeOpenProvider), isFalse);
  });

  testWidgets('a printer that never answers does not hold the sale', (
    tester,
  ) async {
    final bridge = ChargeFake()..checkoutGate.complete(chargeReceipt());
    final container = await mountCharge(
      tester,
      bridge,
      printer: HangingPrinter.new,
    );
    final host = tester.element(find.byType(ChargeHost));
    final pending = showCharge(
      host,
      const ChargeTarget.cart(),
      presentDoneCard: false,
    );
    await settleCharge(tester);
    container.read(checkoutProvider.notifier)
      ..selectMethod('cash')
      ..setTendered(10000);
    await container.read(checkoutProvider.notifier).charge();
    await settleCharge(tester);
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
      final bridge = ChargeFake();
      final result = await printReceiptView(
        bridge,
        _ThrowingPrinter(bridge),
        chargeReceipt(),
        kickDrawer: false,
      );
      expect(result, PrintState.failed);
    },
  );

  testWidgets('split amounts typed and then switched off are not sent', (
    tester,
  ) async {
    final bridge = ChargeFake()..settleGate.complete('order-9');
    final container = await mountCharge(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(
      const ChargeTarget.bill(chargeTicket, tableLabel: 'T1'),
    );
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
    final bridge = ChargeFake()..tillOpen = false;
    final container = await mountCharge(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(
      const ChargeTarget.bill(chargeTicket, tableLabel: 'T1'),
    );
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
    expect(container.read(checkoutProvider).tillId, chargeTill.id);
    expect(container.read(checkoutProvider).block, ChargeBlock.none);
  });

  test('no method is preselected; a shop with one has nothing to pick', () {
    // Owner, 2026-10-11: like a required option or a size, the teller picks.
    expect(
      const CheckoutState(paymentMethods: chargeMethods).effectiveMethodId,
      isNull,
    );
    expect(
      const CheckoutState(
        paymentMethods: chargeMethods,
        selectedMethodId: 'card',
      ).effectiveMethodId,
      'card',
    );
    expect(
      CheckoutState(paymentMethods: [chargeMethods.first]).effectiveMethodId,
      'cash',
    );
  });

  test('a customer this till does not hold yet is still named after the app '
      'was closed and opened', () async {
    final bridge = ChargeFake()
      ..meta = const CartMeta(
        name: 'Mona',
        customerId: 'c-mona',
        customerName: 'Mona',
      );
    bridge.checkoutGate.complete(chargeReceipt());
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
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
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
    final bridge = ChargeFake();
    await mountCharge(tester, bridge);
    final host = tester.element(find.byType(ChargeHost));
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
    await settleCharge(tester);
    expect(find.text(coreWord('loyalty.add_points')), findsOneWidget);
  });

  testWidgets('in split mode the bar still carries the tip', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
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
    final bridge = ChargeFake()..settleGate.complete(null);
    late _RecordingPrinter printer;
    final container = await mountCharge(
      tester,
      bridge,
      printer: (b) => printer = _RecordingPrinter(b),
    );
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(
      const ChargeTarget.bill(chargeTicket, tableLabel: 'T1'),
    );
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    await session.charge();
    await settleCharge(tester);
    final outcome = container.read(checkoutProvider).outcome!;
    expect(outcome.queued, isTrue);
    // What Add points, and the card's turn from "Queued", find the sale by.
    expect(outcome.orderKey, chargeTicket.id);
    expect(outcome.canAwardPoints, isTrue);
    expect(printer.kicked, isTrue, reason: 'cash went in; the drawer opens');
  });

  testWidgets('a split with a cash leg under a card primary opens the drawer', (
    tester,
  ) async {
    final bridge = ChargeFake()
      // Booked under the larger card leg: the receipt says "not cash".
      ..checkoutGate.complete(chargeReceipt(isCash: false));
    late _RecordingPrinter printer;
    final container = await mountCharge(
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
    await settleCharge(tester);
    expect(bridge.checkoutCalls, 1);
    expect(printer.kicked, isTrue, reason: '30.00 in notes went in');
  });

  testWidgets('a cart refused because its price moved shows the new price, '
      'and the old cash no longer pays it', (tester) async {
    final bridge = ChargeFake();
    final container = await mountCharge(tester, bridge);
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
    final bridge = ChargeFake()..settleGate.complete('order-9');
    final container = await mountCharge(tester, bridge);
    final session = container.read(checkoutProvider.notifier);
    final keep = container.listen(checkoutProvider, (_, _) {});
    addTearDown(keep.close);
    await session.start(
      const ChargeTarget.bill(chargeTicket, tableLabel: 'T1'),
    );
    session
      ..selectMethod('cash')
      ..setTendered(10000);
    await session.charge();
    expect(bridge.settledExpectedTotal, 10000);
  });
}

/// The drawer-kick bytes this fake core renders.

/// A printer that keeps every byte sent to it.
class _RecordingPrinter extends PrinterService {
  // The service's own parameter is private; a super parameter cannot match.
  // ignore: matching_super_parameters
  _RecordingPrinter(super.bridge);

  final List<List<int>> sent = [];

  @override
  PrinterTransport? activeTransport() => _Record(sent);

  bool get kicked => sent.any((b) => b.join(',') == chargeKick.join(','));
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
