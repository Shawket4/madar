// A bill that may be on the list already, on the way to Charge: the wait says
// what it waits for, Back always works, and nobody is asked for money before
// a person has looked.

import 'dart:async';

import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'charge_fake.dart';

const _bill = TicketView(
  id: 'tk-1',
  ticketRef: 'T-0001',
  tableId: 't1',
  status: 'queued',
  ready: false,
  subtotalMinor: 10000,
  openedAt: '2026-09-13T10:00:00Z',
  queuedOffline: true,
  lines: [],
  maybeThere: true,
);

class _Till extends ChargeFake {
  final answer = Completer<String>();
  final List<String> anyway = [];
  final List<String> over = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #beforeChargeKey:
        return answer.future;
      case #chargeAnyway:
        anyway.add(invocation.namedArguments[#ticketId] as String);
        return null;
      case #chargeOver:
        over.add(invocation.namedArguments[#ticketId] as String);
        return null;
      case #getTicket:
        return Future<TicketView>.value(chargeTicket);
    }
    return super.noSuchMethod(invocation);
  }
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<_Till> _charge(WidgetTester tester) async {
  final till = _Till();
  await mountCharge(tester, till);
  unawaited(
    showCharge(
      tester.element(find.byType(ChargeHost)),
      const ChargeTarget.bill(_bill, tableLabel: 'T5'),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return till;
}

void main() {
  testWidgets('the wait says what for, and Back works during it', (t) async {
    final till = await _charge(t);
    expect(find.text(coreWord('bill.asking')), findsOneWidget);
    expect(_key('unsure.anyway'), findsNothing);
    await t.tap(_key('unsure.back'));
    await settleCharge(t);
    expect(_key('unsure.bill'), findsNothing);
    till.answer.complete('');
    await settleCharge(t);
    expect(find.byType(ChargeSheet), findsNothing, reason: 'they went back');
  });

  testWidgets('answered: straight on to Charge', (t) async {
    final till = await _charge(t);
    till.answer.complete('');
    await settleCharge(t);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(till.anyway, isEmpty);
  });

  testWidgets('nobody can say: the question, and Back', (t) async {
    final till = await _charge(t);
    till.answer.complete('bill.unsure');
    await settleCharge(t);
    expect(find.text(coreWord('bill.unsure')), findsOneWidget);
    expect(find.byType(ChargeSheet), findsNothing);
    await t.tap(_key('unsure.back'));
    await settleCharge(t);
    expect(till.anyway, isEmpty);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  testWidgets('nobody can say: charged anyway, this once', (t) async {
    final till = await _charge(t);
    till.answer.complete('bill.unsure');
    await settleCharge(t);
    await t.tap(_key('unsure.anyway'));
    await settleCharge(t);
    expect(till.anyway, ['tk-1']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(till.over, isEmpty, reason: 'it counts while Charge is open');
    Navigator.of(t.element(find.byType(ChargeSheet))).pop();
    await settleCharge(t);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(till.over, ['tk-1'], reason: 'put away: the next one asks again');
  });

  testWidgets('paid already: said, and only Back', (t) async {
    final till = await _charge(t);
    till.answer.complete('bill.closed_elsewhere');
    await settleCharge(t);
    expect(find.text(coreWord('bill.closed_elsewhere')), findsOneWidget);
    expect(_key('unsure.anyway'), findsNothing);
    expect(_key('unsure.back'), findsOneWidget);
  });
}
