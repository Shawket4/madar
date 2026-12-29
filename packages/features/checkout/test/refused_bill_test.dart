// A bill the server refused, on the way to Charge: sent again first, the reason
// said before any money, and always a way on. And every other bill: not one
// word asked about it.

import 'dart:async';

import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'charge_fake.dart';

const _why = 'This table has a bill already';

TicketView _bill({
  bool whole = true,
  bool sure = true,
  bool paid = false,
  String? table = 't1',
}) => TicketView(
  id: 'tk-1',
  ticketRef: 'T-0001',
  tableId: table,
  status: 'queued',
  ready: false,
  subtotalMinor: 10000,
  openedAt: '2026-09-13T10:00:00Z',
  queuedOffline: false,
  lines: const [],
  refused: RefusedBillView(reason: _why, whole: whole, sure: sure, paid: paid),
);

class _Server extends ChargeFake {
  _Server(this.bill);

  TicketView bill;

  /// It still says no.
  bool no = true;
  final List<String> asked = [];

  TicketFiredView _answer(String what) {
    asked.add(what);
    if (!no) bill = chargeTicket;
    return TicketFiredView(
      ticketId: bill.id,
      queuedOffline: false,
      refused: no,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #getTicket:
        return Future<TicketView?>.value(bill);
      case #sendBillAgain:
        return Future<TicketFiredView>.value(_answer('again'));
      case #refusedBillTable:
        no = false;
        return Future<TicketFiredView>.value(_answer('table ${a[#tableId]}'));
      case #takeRefusedBillAnyway:
        asked.add('anyway');
        return null;
      case #recordRefusedPayment:
        asked.add('record');
        return Future<String?>.value('order-1');
    }
    return super.noSuchMethod(invocation);
  }
}

Future<void> _charge(
  WidgetTester tester,
  _Server bridge, {
  TicketView? bill,
  PickBillTable? pickTable,
}) async {
  await mountCharge(tester, bridge);
  unawaited(
    showCharge(
      tester.element(find.byType(ChargeHost)),
      ChargeTarget.bill(bill ?? bridge.bill, tableLabel: 'T5'),
      pickTable: pickTable,
    ),
  );
  await settleCharge(tester);
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _tap(WidgetTester tester, String k) async {
  await tester.tap(_key(k));
  await settleCharge(tester);
}

void main() {
  testWidgets('any other bill opens Charge with nothing asked', (tester) async {
    final bridge = _Server(chargeTicket);
    await _charge(tester, bridge);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(bridge.asked, isEmpty);
  });

  testWidgets('accepted this time: straight on to Charge', (tester) async {
    final bridge = _Server(_bill())..no = false;
    await _charge(tester, bridge);
    expect(bridge.asked, ['again']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(_key('refused.bill'), findsNothing);
  });

  testWidgets('refused again: the reason, before any money', (tester) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge);
    expect(find.textContaining(_why), findsOneWidget);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(bridge.settleCalls, 0);

    await _tap(tester, 'refused.send');
    expect(bridge.asked, ['again', 'again']);
    expect(find.textContaining(_why), findsOneWidget);

    await _tap(tester, 'refused.take');
    expect(bridge.asked.last, 'anyway');
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(_key('refused.bill'), findsNothing, reason: 'asked once');
  });

  testWidgets('another table, or none', (tester) async {
    for (final to in ['t2', null]) {
      final bridge = _Server(_bill());
      await _charge(tester, bridge, pickTable: (_) async => 't2');
      await _tap(tester, to == null ? 'refused.noTable' : 'refused.table');
      expect(bridge.asked, ['again', 'table $to']);
      expect(find.byType(ChargeSheet), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('it may have the bill: the payment waits, no sale beside it', (
    tester,
  ) async {
    final bridge = _Server(_bill(sure: false));
    await _charge(tester, bridge);
    expect(find.text(coreWord('bill.take_and_wait')), findsOneWidget);
    expect(find.text(coreWord('bill.take_anyway')), findsNothing);
    await _tap(tester, 'refused.take');
    expect(bridge.asked, ['again']);
    expect(find.byType(ChargeSheet), findsOneWidget);
  });

  testWidgets('paid already: its payment is recorded, not taken again', (
    tester,
  ) async {
    final bridge = _Server(_bill(paid: true));
    await _charge(tester, bridge);
    expect(_key('refused.take'), findsNothing);
    await _tap(tester, 'refused.record');
    expect(bridge.asked, ['record']);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(_key('refused.bill'), findsNothing);
  });

  testWidgets('a round of it: no table is asked for', (tester) async {
    await _charge(tester, _Server(_bill(whole: false)));
    expect(_key('refused.noTable'), findsNothing);
    expect(_key('refused.take'), findsOneWidget);
  });

  testWidgets('refused while Charge is up: the ways on are in it', (
    tester,
  ) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge, bill: chargeTicket);
    await tester.tap(find.text('Card').first);
    await settleCharge(tester);
    await tester.tap(find.byType(MadarMoneyBar));
    await settleCharge(tester);
    expect(bridge.settleCalls, 1);
    bridge.settleGate.completeError(
      const MadarError.validation(field: 'bill_refused', detail: _why),
    );
    await settleCharge(tester);
    expect(_key('refused.bill'), findsOneWidget);
    await tester.ensureVisible(_key('refused.take'));
    await _tap(tester, 'refused.take');
    expect(bridge.asked, ['anyway']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(_key('refused.bill'), findsNothing);
  });
}
