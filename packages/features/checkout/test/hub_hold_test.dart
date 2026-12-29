// The bill on the Charge sheet in a shop with a main device: held while the
// sheet is up, let go when it closes, and never charged while another till is
// being paid for it. And in every other shop: not one word asked of it.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_checkout/src/hub_hold_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'charge_fake.dart';

class _Hub extends ChargeFake {
  _Hub({this.on = true});

  final bool on;
  final List<String> asked = [];

  /// What the main device answers next, in turn; allowed after that.
  final List<MadarError> no = [];
  List<HubBillView> bills = const [];
  MadarError? letGoSays;
  int? seconds;
  ApprovalView? approval;
  String? reference;

  /// What it says beside a yes: who may have more for the bill.
  String? missing;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #hubStatus:
        return HubStatusView(on: on, here: false, ready: on);
      case #hubBills:
        return bills;
      case #hubStartingSeconds:
        return seconds;
      case #hubCharge:
        asked.add('charge${a[#checked] == true ? ' checked' : ''}');
        return no.isEmpty
            ? Future<String?>.value(missing)
            : Future<String?>.error(no.removeAt(0));
      case #hubCardStarted:
        asked.add('card');
        return null;
      case #hubLetGo:
        asked.add(a[#declined] == true ? 'declined' : 'let go');
        final says = letGoSays;
        if (says != null && a[#declined] != true) throw says;
        return null;
      case #hubReleaseBill:
      case #hubResolvePayment:
        approval = a[#approval] as ApprovalView?;
        if (approval == null) {
          return Future<void>.error(
            const MadarError.forbidden(resource: 'approval', action: 'Ask'),
          );
        }
        reference = a[#reference] as String?;
        asked.add(invocation.memberName == #hubReleaseBill ? 'free' : 'took');
        bills = const [];
        return Future<void>.value();
      case #approveAct:
        return Future<ApprovalView>.value(
          const ApprovalView(
            id: 'ap-1',
            approverId: 'm1',
            approverName: 'Mona',
            capability: 'till.force_close',
          ),
        );
    }
    return super.noSuchMethod(invocation);
  }
}

MadarError _no(String code, String words) =>
    MadarError.forbidden(resource: code, action: words);

HubBillView _bill(String state, {String? wayOut}) => HubBillView(
  billKey: 'b-1',
  ticketId: 'tk-1',
  state: state,
  here: false,
  card: false,
  wayOut: wayOut,
  words: 'Being paid on Till 2',
);

bool _barOn(WidgetTester tester) =>
    tester.widget<MadarMoneyBar>(find.byType(MadarMoneyBar)).enabled;

Future<(Future<ChargeOutcome?>, ProviderContainer)> _open(
  WidgetTester tester,
  _Hub hub, {
  ChargeTarget target = const ChargeTarget.bill(chargeTicket),
}) async {
  final container = await mountCharge(tester, hub);
  final pending = showCharge(
    tester.element(find.byType(ChargeHost)),
    target,
    presentDoneCard: false,
  );
  await settleCharge(tester);
  container.read(checkoutProvider.notifier)
    ..selectMethod('cash')
    ..setTendered(10000);
  await settleCharge(tester);
  return (pending, container);
}

void main() {
  testWidgets('with no main device nothing is asked and nothing is shown', (
    tester,
  ) async {
    final hub = _Hub(on: false);
    final (pending, container) = await _open(tester, hub);
    expect(find.byType(HubHoldPanel), findsNothing);
    expect(_barOn(tester), isTrue);
    await tester.tap(find.text('Card'));
    await settleCharge(tester);
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(await pending, isNull);
    expect(hub.asked, isEmpty);
    expect(container.read(hubBillsProvider), isEmpty);
  });

  testWidgets('a counter cart is never asked for', (tester) async {
    final hub = _Hub();
    await _open(tester, hub, target: const ChargeTarget.cart());
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(hub.asked, isEmpty);
  });

  testWidgets('the bill is held while the sheet is up and let go after', (
    tester,
  ) async {
    final hub = _Hub();
    final (pending, _) = await _open(tester, hub);
    expect(hub.asked, ['charge']);
    expect(_barOn(tester), isTrue);
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(await pending, isNull);
    expect(hub.asked, ['charge', 'let go']);
  });

  testWidgets('a phone out of reach may have more: said, and Charge works', (
    tester,
  ) async {
    const words = "Offline, and may have more for this bill: Ahmed's phone";
    final hub = _Hub()..missing = words;
    await _open(tester, hub);
    expect(find.text(words), findsOneWidget);
    expect(_barOn(tester), isTrue);
    expect(find.byKey(const ValueKey('charge.hub.act')), findsNothing);
  });

  testWidgets('being paid on another till: said, Charge waits, and it is '
      'asked again once that till lets go', (tester) async {
    final hub = _Hub()
      ..bills = [_bill('being_paid')]
      ..no.add(_no('HUB_BEING_PAID', 'Being paid on Till 2'));
    final (_, container) = await _open(tester, hub);
    expect(find.text('Being paid on Till 2'), findsOneWidget);
    expect(_barOn(tester), isFalse);
    expect(find.byKey(const ValueKey('charge.hub.act')), findsNothing);

    // A round of it still on its way keeps nobody from charging it.
    hub.bills = [_bill('not_sent')];
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge']);
    expect(find.byType(HubHoldPanel), findsNothing);
    expect(_barOn(tester), isTrue);
  });

  testWidgets('a till that is gone: a manager frees the bill with a PIN', (
    tester,
  ) async {
    final hub = _Hub()
      ..bills = [_bill('being_paid', wayOut: 'release')]
      ..no.add(_no('HUB_BEING_PAID', 'Being paid on Till 2'));
    await _open(tester, hub);
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    await tester.tap(find.text(coreWord('hub.free_it')).last);
    await settleCharge(tester);
    await tester.enterText(find.byType(EditableText).last, '1234');
    await tester.tap(find.text(coreWord('approval.approve')));
    await settleCharge(tester);
    expect(hub.approval?.approverName, 'Mona');
    expect(hub.asked, ['charge', 'free', 'charge']);
    expect(_barOn(tester), isTrue);
  });

  testWidgets('a card payment nobody saw the end of needs the number the '
      'machine printed', (tester) async {
    final hub = _Hub()
      ..bills = [_bill('payment_unknown', wayOut: 'check_machine')]
      ..no.add(_no('HUB_PAYMENT_UNKNOWN', 'May have been paid'));
    await _open(tester, hub);
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    final took = find.byKey(const ValueKey('hub.machine_took'));
    expect(tester.widget<MadarButton>(took).enabled, isFalse);
    await tester.enterText(find.byType(EditableText).last, '778812');
    await settleCharge(tester);
    await tester.tap(took);
    await settleCharge(tester);
    await tester.enterText(find.byType(EditableText).last, '1234');
    await tester.tap(find.text(coreWord('approval.approve')));
    await settleCharge(tester);
    expect(hub.reference, '778812');
    expect(hub.asked, ['charge', 'took', 'charge']);
  });

  testWidgets('"check first" is a warning the cashier can overrule', (
    tester,
  ) async {
    final hub = _Hub()..no.add(_no('HUB_CHECK_FIRST', 'May have been paid'));
    await _open(tester, hub);
    expect(_barOn(tester), isFalse);
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge checked']);
    expect(_barOn(tester), isTrue);
  });

  testWidgets('no main device yet: the seconds, then Charge by itself', (
    tester,
  ) async {
    final hub = _Hub()
      ..seconds = 12
      ..no.add(_no('HUB_NOT_READY', 'Not yet'));
    await _open(tester, hub);
    expect(find.textContaining('12'), findsOneWidget);
    expect(_barOn(tester), isFalse);
    hub.seconds = null;
    await tester.pump(const Duration(seconds: 1));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge']);
    expect(_barOn(tester), isTrue);
  });

  testWidgets('a card was in the machine: closing asks what it did', (
    tester,
  ) async {
    final hub = _Hub()..letGoSays = _no('HUB_CARD_STARTED', 'Finish it');
    final (pending, _) = await _open(tester, hub);
    await tester.tap(find.text('Card'));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'card']);
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(find.text(coreWord('hub.check_machine')), findsOneWidget);
    // It took the money: the sheet comes back, the bill stays held.
    await tester.tap(find.text(coreWord('hub.machine_took')));
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(hub.asked, isNot(contains('declined')));
    // It took nothing: the bill is free.
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    await tester.tap(find.text(coreWord('hub.machine_did_not')));
    await settleCharge(tester);
    expect(await pending, isNull);
    expect(hub.asked.last, 'declined');
  });
}
