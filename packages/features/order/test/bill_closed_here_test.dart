// A table's bill charged or voided on THIS till, from the bill's own screen:
// the real bill screen, Charge sheet and Done card in the app's tab stack, over
// a fake core that answers as the real one does. The bill is off the open bills
// from the moment the payment or the void is queued, the screens are told 50 ms
// later, and the call itself answers only when the server has, or after 2.5 s.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _session = SessionSnapshot(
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

const _till = TillView(
  id: 'sh-1',
  branchId: 'b1',
  tellerId: 'u',
  tellerName: 'Sara',
  openingCashMinor: 0,
  openedAt: '2026-12-24T09:00:00Z',
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

const _bill = TicketView(
  id: 'tk-1',
  ticketRef: 'T-0001',
  tableId: 't5',
  status: 'open',
  ready: false,
  subtotalMinor: 18000,
  openedAt: '2026-12-24T10:00:00Z',
  queuedOffline: false,
  lines: [],
  bill: TicketBillView(
    subtotalMinor: 18000,
    discountMinor: 0,
    serviceChargeMinor: 0,
    taxMinor: 0,
    totalMinor: 18000,
    taxRate: 0,
    serviceChargeRate: 0,
    taxInclusive: false,
    serviceChargeTaxable: false,
    serviceChargeWaivedMinor: 0,
  ),
);

class _Core implements MadarBridge {
  List<TicketView> open = [_bill];

  /// The table as this till marks it: `mirrorTableStatus`.
  final marked = <String>[];

  /// How long the server takes to say yes to the payment.
  Duration serverTakes = Duration.zero;

  /// How long until the screens are told that something changed.
  Duration tellsAfter = const Duration(milliseconds: 50);

  /// Tells the screens which tables of the core changed.
  void Function(List<String> tables)? changed;

  Map<Symbol, dynamic>? settled;
  bool voided = false;
  int again = 0;

  /// The till has the bill's payment.
  bool paid = false;
  bool offline = false;

  /// What the core does with a payment or a void: the bill is closed here.
  void _closeHere() {
    open = [];
    Timer(
      tellsAfter,
      () => changed?.call(['open_tickets', 'orders', 'tills', 'floor']),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => 'teller');
    if (can != null) return can;
    if (i.memberName == #billPaidKey) {
      return paid ? 'bill.already_paid_waits' : '';
    }
    final pick = fakeTellerPickInvocation(i);
    if (pick != null) return pick;
    final row = fakeCategoryRowInvocation(i, () => const []);
    if (row != null) return row;
    final a = i.namedArguments;
    switch (i.memberName) {
      case #tr || #trChecked:
        return coreWord(
          (a[#key] ?? i.positionalArguments.firstOrNull) as String,
        );
      case #isRtl || #isRealtimeSubscribed || #canWaiveServiceCharge:
        return false;
      case #locale:
        return 'en';
      case #appRoute:
        return AppRoute.order;
      case #clockSkewMinutes:
        return 0;
      case #formatTime:
        return '19:00';
      case #currentSession:
        return _session;
      case #getTicket:
        return open.isEmpty
            ? Future<TicketView>.error(const MadarError.offline(detail: 'gone'))
            : Future<TicketView>.value(open.first);
      case #sendBillAgain:
        again += 1;
        open = [_bill];
        return Future<TicketFiredView>.value(
          TicketFiredView(
            ticketId: _bill.id,
            queuedOffline: offline,
            refused: false,
          ),
        );
      case #currentTill || #refreshTill:
        return Future<TillView?>.value(_till);
      case #ownOpenTill:
        return _till;
      case #humanMessage:
        return '${a[#error]}';
      case #formatMoney:
        return MadarFormat.money(
          a[#minor] as int,
          currency: a[#currency] as String,
          signed: a[#signed] as bool,
        );
      case #currencyLabel:
        return MadarFormat.currencyLabel(a[#code] as String);

      // ── the room ──
      case #listOpenTickets:
        return Future<List<TicketView>>.value(open);
      case #floorLayout:
        return Future<FloorLayoutView>.value(
          const FloorLayoutView(
            sections: [
              FloorSectionInfo(
                id: 's',
                name: 'Inside',
                ordering: 0,
                canvasW: 900,
                canvasH: 400,
              ),
            ],
            tables: [
              FloorTableStateView(
                id: 't5',
                sectionId: 's',
                label: 'T5',
                seats: 4,
                shape: 'rect',
                status: 'seated',
                posX: 40,
                posY: 40,
                width: 90,
                height: 90,
                rotation: 0,
                heldLockedByOther: false,
              ),
            ],
          ),
        );
      case #mirrorTableStatus:
        marked.add('${a[#tableId]} ${a[#status]}');
        return Future<void>.value();
      case #decideDraftAct || #decideTicketVoid || #decideBillDiscount:
        return const ActDecisionView(outcome: 'allow', reason: '');
      case #voidTicket:
        voided = true;
        _closeHere();
        return Future<bool>.delayed(serverTakes, () => false);

      // ── Charge ──
      case #availablePaymentMethods:
        return Future<List<PaymentMethodView>>.value(const [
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
        ]);
      case #listDiscounts:
        return Future<List<DiscountView>>.value(const []);
      case #loyaltySettings:
        return Future<LoyaltyProgrammeView>.value(
          const LoyaltyProgrammeView(
            enabled: false,
            mode: 'points',
            programName: '',
            balanceLabel: '',
          ),
        );
      case #cartRewardLines || #ticketRewardLines:
        return const <RewardLineInput>[];
      case #rewardRedemptions:
        return const <CheckoutRedemption>[];
      case #cashQuickTenders:
        return const <CashQuickTenderView>[];
      case #tenderSummary:
        final due = a[#dueMinor] as int;
        return TenderSummaryView(
          chargeTotalMinor: due,
          dueCashMinor: due,
          changeMinor: 0,
          shortMinor: 0,
          splitAllocatedMinor: 0,
          splitRemainingMinor: due,
          dueLabelKey: 'order.total',
          dueIsSubtotal: false,
          showsChange: true,
        );
      case #settleTicket:
        settled = a;
        _closeHere();
        return Future<String?>.delayed(serverTakes, () => 'order-1');

      // ── the rest of the screen ──
      case #listCategories:
        return Future<List<CategoryView>>.value([]);
      case #listMenuItems:
        return Future<List<MenuItemView>>.value([]);
      case #listDrafts:
        return Future<List<DraftView>>.value([]);
      case #listTransferQueue:
        return Future<List<TransferQueueView>>.value([]);
      case #listArrivals:
        return Future<List<BookingView>>.value([]);
      case #cartLines:
        return Future<List<CartLineView>>.value([]);
      case #cartMeta:
        return Future<CartMeta>.value(const CartMeta(name: ''));
      case #cartTotals:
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
      case #cartDiscount:
        return Future<CartDiscountView>.value(
          const CartDiscountView(kind: '', offMinor: 0),
        );
      case #cartBillSoFarMinor:
        return Future<int>.value(0);
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #holdCartOnTable:
        return Future<bool>.value(false);
      case #listTillOrders:
        return Future<List<OrderSummaryView>>.value([]);
      case #tillStats || #tillStatsChecked:
        return Future<TillStatsView>.value(
          const TillStatsView(salesMinor: 0, orderCount: 0),
        );
      case #listItemModifierGroups:
        return Future<List<ModifierGroupView>>.value([]);
      case #listItemAddons:
        return Future<List<ItemAddonView>>.value([]);
      case #searchCustomers:
        return const <CustomerView>[];
      case #orderReceiptView:
        return Future<ReceiptView>.error(
          const MadarError.offline(detail: 'not here yet'),
        );
      case #syncStatus:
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
    final name = i.memberName.toString();
    if (name.contains('"refresh') || name.contains('"cart')) {
      return Future<void>.value();
    }
    return fakeConnectionInvocation(i);
  }
}

/// [ms] of a 60-frames screen.
Future<void> _wait(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms ~/ 16; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Table 5's bill, opened from the floor.
Future<ProviderContainer> _open(WidgetTester tester, _Core core) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(core)],
  );
  addTearDown(c.dispose);
  core.changed = (tables) {
    for (final tick in ticksForTables(tables)) {
      c.read(tick.notifier).bump();
    }
  };
  final tab = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: MadarTabStack(
          navigatorKey: tab,
          active: true,
          child: const Scaffold(body: Text('the floor')),
        ),
      ),
    ),
  );
  tab.currentState!.push(
    MaterialPageRoute<void>(builder: (_) => const BillScreen(ticketId: 'tk-1')),
  );
  await _wait(tester, 1200);
  expect(find.byType(BillScreen), findsOneWidget);
  return c;
}

/// Every word of the toasts raised from now on.
List<String> _toasts(ProviderContainer c) {
  final said = <String>[];
  c.listen(appToastProvider, (_, t) {
    if (t != null) said.add(t.text);
  });
  return said;
}

/// The cashier taps Charge on the bill, picks Card and charges.
/// What the till said meanwhile.
Future<List<String>> _charge(
  WidgetTester tester, {
  required int serverTakes,
  required void Function(_Core core) then,
  int tellsAfter = 50,
}) async {
  final core = _Core()
    ..serverTakes = Duration(milliseconds: serverTakes)
    ..tellsAfter = Duration(milliseconds: tellsAfter);
  final c = await _open(tester, core);
  final said = _toasts(c);
  await tester.tap(find.byType(MadarMoneyBar));
  await _wait(tester, 800);
  expect(find.byType(ChargeSheet), findsOneWidget);
  await tester.ensureVisible(find.text('Card').first);
  await tester.tap(find.text('Card').first);
  await _wait(tester, 500);
  await tester.tap(
    find.descendant(
      of: find.byType(ChargeSheet),
      matching: find.byType(MadarMoneyBar),
    ),
  );
  await _wait(tester, serverTakes + 1000);
  expect(core.settled, isNotNull);
  then(core);
  await _wait(tester, tellsAfter);
  return said;
}

/// [_bill], refused by the server, as the core lists it.
TicketView _refused({bool paid = false, bool alreadyPaid = false}) =>
    TicketView(
      id: _bill.id,
      ticketRef: _bill.ticketRef,
      tableId: _bill.tableId,
      status: _bill.status,
      ready: _bill.ready,
      subtotalMinor: _bill.subtotalMinor,
      openedAt: _bill.openedAt,
      queuedOffline: false,
      lines: _bill.lines,
      bill: _bill.bill,
      refused: RefusedBillView(
        reason: 'No such table',
        whole: true,
        paid: paid,
      ),
      alreadyPaid: alreadyPaid,
    );

void main() {
  final closedElsewhere = coreWord('bill.gone');

  testWidgets('a bill the server refused says why, and is sent again here', (
    tester,
  ) async {
    final core = _Core()..open = [_refused()];
    await _open(tester, core);
    expect(find.text(coreWord('bill.refused')), findsOneWidget);
    expect(find.textContaining('No such table'), findsOneWidget);
    expect(find.byType(MadarMoneyBar), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('refused.send')));
    await _wait(tester, 800);
    expect(core.again, 1);
    expect(find.byKey(const ValueKey('refused.bill')), findsNothing);
    expect(find.text(coreWord('bill.refused')), findsNothing);
  });

  testWidgets('one its guest has paid is not charged again', (tester) async {
    final core = _Core()
      ..open = [_refused(paid: true, alreadyPaid: true)]
      ..paid = true;
    await _open(tester, core);
    expect(find.text(coreWord('bill.paid_waiting')), findsOneWidget);
    expect(find.byType(MadarMoneyBar), findsNothing);
    expect(find.byKey(const ValueKey('refused.send')), findsOneWidget);
  });

  testWidgets('paid already: no Charge in the room or in the bill', (
    tester,
  ) async {
    for (final way in ['floor', 'bill']) {
      final core = _Core()
        ..open = [_refused(paid: true, alreadyPaid: true)]
        ..paid = true;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1194, 834);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(way),
          overrides: [bridgeProvider.overrideWithValue(core)],
          child: MaterialApp(
            theme: MadarTheme.light(),
            home: way == 'bill'
                ? const BillScreen(ticketId: 'tk-1')
                : const FloorScreen(),
          ),
        ),
      );
      await _wait(tester, 1500);
      if (way == 'floor') {
        await tester.tap(find.text('T5').first);
        await _wait(tester, 800);
      }
      expect(find.byKey(const ValueKey('floor.action.charge')), findsNothing);
      expect(find.byType(MadarMoneyBar), findsNothing);
    }
  });

  // Every way from the room to its payment: the inspector beside the floor,
  // the table's sheet on a phone, the bill that opens on Charge.
  for (final way in ['floor', 'sheet', 'bill']) {
    for (final offline in [false, true]) {
      testWidgets('refused and paid, from the $way, sent again '
          '${offline ? 'offline' : 'and accepted'}: never asked for again', (
        tester,
      ) async {
        final core = _Core()
          ..open = [_refused(paid: true)]
          ..paid = true
          ..offline = offline;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = way == 'sheet'
            ? const Size(390, 844)
            : const Size(1194, 834);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [bridgeProvider.overrideWithValue(core)],
            child: MaterialApp(
              theme: MadarTheme.light(),
              home: way == 'bill'
                  ? const BillScreen(ticketId: 'tk-1', chargeOnOpen: true)
                  : const FloorScreen(),
            ),
          ),
        );
        await _wait(tester, 1500);
        if (way != 'bill') {
          await tester.tap(find.text('T5').first);
          await _wait(tester, 800);
          final charge = find.byKey(const ValueKey('floor.action.charge'));
          await tester.ensureVisible(charge.last);
          await tester.tap(charge.last);
          await _wait(tester, 1000);
        }
        expect(find.text(coreWord('bill.already_paid_waits')), findsWidgets);
        expect(core.again, 0, reason: 'nothing is sent by itself');
        expect(find.byType(ChargeSheet), findsNothing);
        await tester.tap(find.byKey(const ValueKey('refused.send')).last);
        await _wait(tester, 1500);
        expect(core.again, 1);
        expect(find.byType(ChargeSheet), findsNothing);
        expect(find.byKey(const ValueKey('refused.bill')), findsNothing);
        expect(core.settled, isNull);
      });
    }
  }

  testWidgets('a bill read before it was paid is not charged', (tester) async {
    final core = _Core()..paid = true;
    final c = await _open(tester, core);
    final said = _toasts(c);
    await tester.tap(find.byType(MadarMoneyBar));
    await _wait(tester, 800);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(said, [coreWord('bill.already_paid_waits')]);
  });

  testWidgets('a bill closed on another till says so', (tester) async {
    final core = _Core();
    final c = await _open(tester, core);
    final said = _toasts(c);
    core._closeHere();
    await _wait(tester, 1000);
    expect(said, [closedElsewhere]);
    expect(find.byType(BillScreen), findsNothing);
  });

  testWidgets('the same when the bills are read again only afterwards', (
    tester,
  ) async {
    await _charge(
      tester,
      serverTakes: 1000,
      tellsAfter: 3000,
      then: (core) {
        expect(find.byType(DoneCard), findsOneWidget);
        expect(core.marked, ['t5 dirty']);
      },
    );
  });

  testWidgets('a bill charged here was not closed on another till', (
    tester,
  ) async {
    final said = await _charge(tester, serverTakes: 300, then: (_) {});
    expect(said, isNot(contains(closedElsewhere)));
  });

  testWidgets('a payment the server needs a second for ends on the Done card', (
    tester,
  ) async {
    await _charge(
      tester,
      serverTakes: 1000,
      then: (_) {
        expect(
          find.byType(DoneCard),
          findsOneWidget,
          reason: 'the change, the receipt, "cleared?"',
        );
      },
    );
  });

  testWidgets('the table of a bill charged here needs clearing', (
    tester,
  ) async {
    await _charge(
      tester,
      serverTakes: 300,
      then: (core) {
        expect(core.marked, ['t5 dirty']);
      },
    );
  });

  testWidgets('a bill voided here was not closed on another till', (
    tester,
  ) async {
    final core = _Core();
    final c = await _open(tester, core);
    final said = _toasts(c);
    await tester.tap(find.bySemanticsLabel(coreWord('chrome.more')).last);
    await _wait(tester, 800);
    await tester.tap(find.text(coreWord('bill.void_bill')).last);
    await _wait(tester, 800);
    await tester.tap(find.text(coreWord('void.confirm')).last);
    await _wait(tester, 1500);
    expect(core.voided, isTrue);
    expect(said, isNot(contains(closedElsewhere)));
  });
}
