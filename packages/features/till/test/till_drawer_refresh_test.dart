// Recording a pay in / pay out on the Till must move the Till's expected
// cash at once — not only after a trip to the close-till screen.
//
// The bug: the Till reloaded on `shellProvider`, and `record()` "refreshed"
// the shell — but the shell only emits when the route or session changes,
// which a cash movement never does. The fake core here recomputes expected
// cash from the movements it holds (queued or acked alike, as madar-core's
// `till_report` does), so the test pins the signal, not a fixture number.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart' show ChipTone;
import 'package:feature_checkout/feature_checkout.dart' show moneyWaysProvider;
import 'package:feature_till/feature_till.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _opening = 85000;

const _till = TillView(
  id: 'sh-1',
  branchId: 'br-1',
  tellerId: 'u-1',
  tellerName: 'Sara',
  openingCashMinor: _opening,
  openedAt: '2026-09-12T15:02:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

class _CoreBridge implements MadarBridge {
  final List<CashMovementView> movements = [];
  final List<String> advances = [];

  /// The ways of paying, and every pay-out by them.
  final money = FakeMoneyBack();

  /// Every pay-out: `type|item|advanceTo|amount`.
  final List<String> payOuts = [];
  int reportReads = 0;

  /// What the core has to tell the teller about queued pay-outs (D10).
  final List<String> payOutNotices = [];

  TillReportView _report() {
    final net = movements.fold<int>(0, (a, m) => a + m.cashMinor);
    return TillReportView(
      tellerName: 'Sara',
      openedAt: _till.openedAt,
      printedAt: _till.openedAt,
      isOpen: true,
      expectedCashMinor: _opening + net,
      openingCashMinor: _opening,
      openingCashWasEdited: false,
      totalPaymentsMinor: 0,
      netPaymentsMinor: 0,
      voidedAmountMinor: 0,
      refundsIssuedMinor: 0,
      refundsIssuedCashMinor: 0,
      refundsIssuedCount: 0,
      cashInRefundedSalesMinor: 0,
      cashTipsMinor: 0,
      cashMovementsNetMinor: net,
      cashInMinor: movements
          .where((m) => m.amountMinor > 0)
          .fold(0, (a, m) => a + m.amountMinor),
      cashOutMinor: movements
          .where((m) => m.amountMinor < 0)
          .fold(0, (a, m) => a - m.amountMinor),
      paymentLines: const [],
      cashMovements: const [],
      fromServer: false,
      reconciliation: const [],
      verification: 'server',
      spotViews: const [],
      byPerson: const [],
      openedWhileAnotherOpen: false,
      serviceChargeWaivedCount: 0,
      serviceChargeWaivedMinor: 0,
      totalServiceChargeMinor: 0,
      totalTaxMinor: 0,
      voidsIssuedMinor: 0,
      voidsIssuedCashMinor: 0,
      voidsIssuedCount: 0,
      payoutsOther: const [],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #moneyWays ||
        name == #newAct ||
        name == #splitAutoFill ||
        name == #splitRestHere) {
      return money.answer(invocation);
    }
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    // The core's drawer and Orders decisions (till_views), in miniature.
    if (name == #paymentMethodLabel) {
      final code = invocation.namedArguments[#code] as String;
      return code.isEmpty ? code : code[0].toUpperCase() + code.substring(1);
    }
    if (name == #tillCashSalesMinor) {
      final r = invocation.namedArguments[#report] as TillReportView;
      return r.expectedCashMinor -
          r.openingCashMinor -
          r.cashInMinor +
          r.cashOutMinor;
    }
    if (name == #closeCountCheck) {
      final expected = invocation.namedArguments[#expectedMinor] as int;
      final counted = invocation.namedArguments[#countedMinor] as int?;
      final v = counted == null ? 0 : counted - expected;
      return CloseCountCheck(
        entered: counted != null,
        varianceMinor: v,
        verdict: counted == null
            ? 'pending'
            : v == 0
            ? 'matches'
            : v > 0
            ? 'over'
            : 'short',
        needsReason: counted != null && v != 0,
      );
    }
    if (name == #saleTaxInclusive) {
      final a = invocation.namedArguments;
      final before =
          (a[#subtotalMinor] as int) -
          (a[#discountMinor] as int) +
          (a[#serviceMinor] as int) +
          (a[#deliveryMinor] as int);
      return (a[#taxMinor] as int) > 0 && a[#totalMinor] == before;
    }
    if (name == #refundMethodPlan) {
      final method = invocation.namedArguments[#orderPaymentMethod] as String;
      const options = [
        PaymentMethodChoice(code: 'cash', label: 'Cash', isCash: true),
        PaymentMethodChoice(code: 'card', label: 'Card', isCash: false),
      ];
      return RefundMethodPlan(
        options: options,
        defaultCode: options
            .where((o) => o.code == method.toLowerCase())
            .firstOrNull
            ?.code,
        crossesTill: false,
      );
    }
    final args = invocation.namedArguments;
    // Nobody here may fix a pay-out (an older server says nothing).
    if (name == #refreshPayoutFixes) return Future<bool>.value(false);
    if (name == #tr) return args[#key];
    if (name == #appRoute) return AppRoute.order;
    if (name == #currentSession) {
      return const SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: true,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: true,
        online: false,
        permissionsLoaded: true,
      );
    }
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) return _till;
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value(_till);
    }
    if (name == #tillReport) {
      reportReads++;
      return Future<TillReportView>.value(_report());
    }
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(const []);
    }
    if (name == #tillStats || name == #tillStatsChecked) {
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 0, orderCount: 0),
      );
    }
    if (name == #listCashMovements) {
      return Future<List<CashMovementView>>.value(List.of(movements));
    }
    if (name == #recordCashMovement) {
      // Queued in the outbox (offline): the core's report counts it anyway.
      final m = CashMovementView(
        id: 'cm-${movements.length}',
        kind: (args[#amountMinor] as int) < 0 ? 'pay_out' : 'pay_in',
        amountMinor: args[#amountMinor] as int,
        note: args[#note] as String,
        movedByName: 'Sara',
        createdAt: _till.openedAt,
        cashMinor: args[#amountMinor] as int,
        legs: const [],
      );
      movements.insert(0, m);
      return Future<CashMovementView>.value(m);
    }
    if (name == #recordPayOutBy) {
      money.answer(invocation);
      final legs = args[#legs] as List<MoneyLeg>;
      final all = legs.fold<int>(0, (sum, l) => sum + l.amountMinor);
      final cash = legs
          .where((l) => l.method == 'cash')
          .fold<int>(0, (sum, l) => sum + l.amountMinor);
      // What it was for rides the pay-out; an advance tag too (AV-8).
      final advanceTo = args[#advanceTo] as String?;
      payOuts.add('${args[#payoutType]}|${args[#item]}|$advanceTo|$all');
      if (advanceTo != null) {
        advances.add('$advanceTo:$all');
      }
      final m = CashMovementView(
        id: 'cm-${movements.length}',
        kind: 'pay_out',
        amountMinor: -all,
        note: args[#note] as String,
        movedByName: 'Sara',
        createdAt: _till.openedAt,
        payoutType: args[#payoutType] as String,
        payoutItemName: args[#item] == null ? null : 'Milk',
        cashMinor: -cash,
        legs: cash == all ? const [] : legs,
      );
      movements.insert(0, m);
      return Future<void>.value();
    }
    if (name == #recordExpenseAdvance) {
      advances.add('${args[#person]}:${args[#amountMinor]}');
      final m = CashMovementView(
        id: 'cm-${movements.length}',
        kind: 'pay_out',
        amountMinor: -(args[#amountMinor] as int),
        note: args[#note] as String,
        movedByName: 'Sara',
        createdAt: _till.openedAt,
        cashMinor: -(args[#amountMinor] as int),
        legs: const [],
      );
      movements.insert(0, m);
      return Future<CashMovementView>.value(m);
    }
    if (name == #takePayOutNotices) {
      final said = List.of(payOutNotices);
      payOutNotices.clear();
      return said;
    }
    if (name == #listTills) return Future<List<TillView>>.value(const []);
    if (name == #syncStatus) {
      return SyncStatusView(
        repairedTypes: const [],
        catalogFreshness: const FreshnessView(state: 'fresh'),
        blockedClose: false,
        pendingOutbox: 1,
        deadOutbox: 0,
        blocked: 0,
        freshness: const FreshnessView(state: 'fresh'),
        online: false,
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
    return null;
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _CoreBridge bridge;
  late ProviderContainer container;

  setUp(() {
    bridge = _CoreBridge();
    container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
  });
  tearDown(() => container.dispose());

  Future<void> record({required bool isIn, required int minor}) async {
    final cash = container.read(cashMovementsProvider.notifier)
      ..setDirection(isIn: isIn)
      ..setAmount(minor)
      ..setNote('milk');
    // A pay-out says what it was for (owner, 2026-12-12).
    if (!isIn) cash.setPayoutType('expense');
    expect(await cash.record(), isTrue);
    await _settle();
  }

  test('a pay out moves the Till expected cash immediately', () async {
    final sub = container.listen(tillProvider, (_, _) {});
    container.listen(cashMovementsProvider, (_, _) {});
    await _settle();
    expect(container.read(tillProvider).report?.expectedCashMinor, _opening);

    await record(isIn: false, minor: 9000);

    final till = container.read(tillProvider);
    expect(till.report?.expectedCashMinor, _opening - 9000);
    expect(till.movements, hasLength(1));
    sub.close();
  });

  test('a pay in moves the Till expected cash immediately', () async {
    container
      ..listen(tillProvider, (_, _) {})
      ..listen(cashMovementsProvider, (_, _) {});
    await _settle();

    await record(isIn: true, minor: 20000);

    expect(
      container.read(tillProvider).report?.expectedCashMinor,
      _opening + 20000,
    );
  });

  test('Till and close shift show the same expected cash', () async {
    container
      ..listen(tillProvider, (_, _) {})
      ..listen(closeTillProvider, (_, _) {})
      ..listen(cashMovementsProvider, (_, _) {});
    await _settle();

    await record(isIn: false, minor: 4500);

    final till = container.read(tillProvider).report?.expectedCashMinor;
    final close = container.read(closeTillProvider).report?.expectedCashMinor;
    expect(till, _opening - 4500);
    expect(close, till);
  });

  test('a sale elsewhere (drawer tick) reloads the Till', () async {
    container.listen(tillProvider, (_, _) {});
    await _settle();
    final before = bridge.reportReads;

    container.read(drawerTickProvider.notifier).bump();
    await _settle();

    expect(bridge.reportReads, greaterThan(before));
  });

  test('a pay-out tagged to someone is their expense advance (AV-8)', () async {
    container
      ..listen(tillProvider, (_, _) {})
      ..listen(cashMovementsProvider, (_, _) {});
    await _settle();
    final cash = container.read(cashMovementsProvider.notifier)
      ..setDirection(isIn: false)
      ..setAmount(15000)
      ..setNote('cups')
      ..setPayoutType('stock_purchase')
      ..setAdvanceTo('u-amal', 'Amal');
    expect(await cash.record(), isTrue);
    await _settle();
    expect(bridge.advances, ['u-amal:15000']);
    expect(bridge.payOuts, ['stock_purchase|null|u-amal|15000']);
    expect(container.read(cashMovementsProvider).advanceTo, isNull);
    expect(
      container.read(tillProvider).report?.expectedCashMinor,
      _opening - 15000,
    );

    // Switching to a pay-in drops the tag: only a pay-out is an advance.
    cash
      ..setAdvanceTo('u-amal', 'Amal')
      ..setDirection(isIn: true);
    expect(container.read(cashMovementsProvider).advanceTo, isNull);
  });

  // Owner, 2026-12-12: a pay-out says what it was for. Nothing is
  // pre-selected (Record stays off until the teller picks), a stock purchase
  // may name its item, and the label never changes the drawer figure.
  test('a pay-out asks what it was for, and the figure is unchanged', () async {
    container
      ..listen(tillProvider, (_, _) {})
      ..listen(cashMovementsProvider, (_, _) {});
    await _settle();
    final cash = container.read(cashMovementsProvider.notifier)
      ..setDirection(isIn: false)
      ..setAmount(3000)
      ..setNote('weekly');
    expect(container.read(cashMovementsProvider).payoutType, isNull);
    expect(container.read(cashMovementsProvider).canRecord, isFalse);
    expect(await cash.record(), isFalse, reason: 'no type, no pay-out');
    expect(bridge.payOuts, isEmpty);

    cash
      ..setPayoutType('stock_purchase')
      ..setPayoutItem('ing-milk', 'Milk');
    expect(container.read(cashMovementsProvider).canRecord, isTrue);
    // Another type drops the item: only a stock purchase names one.
    cash.setPayoutType('expense');
    expect(container.read(cashMovementsProvider).payoutItem, isNull);
    cash
      ..setPayoutType('stock_purchase')
      ..setPayoutItem('ing-milk', 'Milk');
    expect(await cash.record(), isTrue);
    await _settle();
    expect(bridge.payOuts, ['stock_purchase|ing-milk|null|3000']);
    final after = container.read(cashMovementsProvider);
    expect(after.payoutType, isNull, reason: 'the next pay-out asks again');
    expect(after.payoutItem, isNull);
    expect(
      container.read(tillProvider).report?.expectedCashMinor,
      _opening - 3000,
    );

    // A pay-in is not asked.
    cash
      ..setDirection(isIn: true)
      ..setAmount(500)
      ..setNote('float');
    expect(container.read(cashMovementsProvider).canRecord, isTrue);
    expect(await cash.record(), isTrue);
    expect(bridge.payOuts, hasLength(1), reason: 'a pay-in is no pay-out');
  });

  // Any ways of paying: cash unless the person says otherwise, and only the
  // cash of it leaves the drawer. The next one is cash again, and its own act.
  test('a pay-out by two ways takes only its cash from the drawer', () async {
    container
      ..listen(tillProvider, (_, _) {})
      ..listen(cashMovementsProvider, (_, _) {});
    await _settle();
    final ways = container.read(moneyWaysProvider(kPayOutWays).notifier);
    final cash = container.read(cashMovementsProvider.notifier)
      ..setAmount(5000)
      ..setNote('milk')
      ..setPayoutType('expense');
    expect(container.read(moneyWaysProvider(kPayOutWays)).legs, const [
      MoneyLeg(method: 'cash', amountMinor: 5000),
    ]);
    ways.toggleSplit();
    expect(await cash.record(), isFalse, reason: 'no way has it yet');
    ways.type('cash', 2000);
    expect(await cash.record(), isTrue);
    await _settle();
    expect(bridge.money.payOuts.single[#legs], const [
      MoneyLeg(method: 'cash', amountMinor: 2000),
      MoneyLeg(method: 'card', amountMinor: 3000),
    ]);
    expect(
      container.read(tillProvider).report?.expectedCashMinor,
      _opening - 2000,
    );
    await record(isIn: false, minor: 700);
    await record(isIn: false, minor: 700);
    expect(bridge.money.payOuts, hasLength(3));
    expect(bridge.money.payOuts.last[#legs], const [
      MoneyLeg(method: 'cash', amountMinor: 700),
    ]);
    expect({for (final p in bridge.money.payOuts) p[#act]}, hasLength(3));
  });

  // Decision #10: a queued pay-out whose expense-advance tag the server
  // refused is recorded without it; the core says so once, and the Till
  // shows it when the drawer moves.
  test('a refused advance tag is told once on the Till (D10)', () async {
    container.listen(tillProvider, (_, _) {});
    await _settle();
    expect(container.read(appToastProvider), isNull);
    const said =
        "Pay-out recorded; the advance tag was refused (Amal isn't an active "
        'employee). Log the advance from the dashboard.';
    bridge.payOutNotices.add(said);
    container.read(drawerTickProvider.notifier).bump();
    await _settle();
    final toast = container.read(appToastProvider);
    expect(toast?.text, said);
    expect(toast?.tone, ChipTone.warning);
    container.read(drawerTickProvider.notifier).bump();
    await _settle();
    expect(container.read(appToastProvider)?.id, toast?.id, reason: 'once');
  });
}
