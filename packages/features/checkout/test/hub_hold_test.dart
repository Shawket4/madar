// The bill on the Charge sheet in a shop with a main device: held while the
// sheet is up, let go when it closes, and never charged while another till is
// being paid for it. And in every other shop: not one word asked of it.

import 'dart:async';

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

  /// What a manager let this till do, with the reason given.
  final List<String> wentOn = [];

  /// Whether a main device is ready to answer.
  bool? ready;

  /// The claim of the sheet still stands.
  bool mine = true;

  /// What it says beside a yes: who may have more for the bill.
  String? missing;

  /// Seconds left of a yes that came through the internet.
  int? left;

  /// It was this sheet's, and nobody vouches for it now.
  String? ranOut;

  /// The answer comes when this does, and what is said meanwhile.
  Completer<String?>? answer;
  String? asking;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #hubStatus:
        return HubStatusView(
          isOn: on,
          here: false,
          ready: ready ?? on,
          problem: '',
        );
      case #hubChargeAlone:
        wentOn.add('alone ${a[#ticketId]}: ${a[#reason]}');
        approval = a[#approval] as ApprovalView?;
        return null;
      case #hubLetMeIn:
        wentOn.add('let in: ${a[#reason]}');
        approval = a[#approval] as ApprovalView?;
        return Future<void>.value();
      case #hubMyOpenTill:
        return 'till-9';
      case #forceCloseTillApproved:
        wentOn.add('close ${a[#tillId]}: ${a[#reason]}');
        return Future<void>.value();
      case #hubStillMine:
        return mine;
      case #hubRanOut:
        return ranOut;
      case #hubAsking:
        return asking;
      case #hubYesSeconds:
        return left;
      case #hubTookIt:
        asked.add('took it too');
        ranOut = null;
        mine = true;
        return null;
      case #hubBills:
        return bills;
      case #hubStartingSeconds:
        return seconds;
      case #hubCharge:
        asked.add('charge${a[#checked] == true ? ' checked' : ''}');
        if (answer case final answer?) return answer.future;
        return no.isEmpty
            ? Future<String?>.value(missing)
            : Future<String?>.error(no.removeAt(0));
      case #hubCardStarted:
        asked.add('card');
        if (ranOut != null) throw _no('HUB_UNREACHABLE', 'Not reached');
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
  final container = _up = await mountCharge(tester, hub);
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

/// With the bill held the sheet looks every second: gone with the sheet.
ProviderContainer? _up;

void _test(String what, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(what, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      _up?.dispose();
      _up = null;
    });

void main() {
  _test('with no main device nothing is asked and nothing is shown', (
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

  _test('a counter cart is never asked for', (tester) async {
    final hub = _Hub();
    await _open(tester, hub, target: const ChargeTarget.cart());
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(hub.asked, isEmpty);
  });

  _test('the bill is held while the sheet is up and let go after', (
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

  _test('a phone out of reach may have more: said, and Charge works', (
    tester,
  ) async {
    const words = "Offline, and may have more for this bill: Ahmed's phone";
    final hub = _Hub()..missing = words;
    await _open(tester, hub);
    expect(find.text(words), findsOneWidget);
    expect(_barOn(tester), isTrue);
    expect(find.byKey(const ValueKey('charge.hub.act')), findsNothing);
  });

  _test('being paid on another till: said, Charge waits, and it is '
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
    // Nor one left with the server, nor how old this copy of the bill is.
    for (final state in ['mail_waiting', 'mail_refused', 'from_server']) {
      hub.bills = [_bill(state)];
      container.read(ticketTickProvider.notifier).bump();
      await settleCharge(tester);
      expect(find.byType(HubHoldPanel), findsNothing, reason: state);
      expect(_barOn(tester), isTrue, reason: state);
    }
  });

  _test('a till that is gone: a manager frees the bill with a PIN', (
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

  _test('a card payment nobody saw the end of needs the number the '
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

  _test('"check first" is a warning the cashier can overrule', (tester) async {
    final hub = _Hub()..no.add(_no('HUB_CHECK_FIRST', 'May have been paid'));
    await _open(tester, hub);
    expect(_barOn(tester), isFalse);
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge checked']);
    expect(_barOn(tester), isTrue);
  });

  _test('"check first" goes by itself once the other device answered', (
    tester,
  ) async {
    final hub = _Hub()
      ..bills = [_bill('check_first')]
      ..no.add(_no('HUB_CHECK_FIRST', 'EGP 200 was allowed to go back'));
    final (_, container) = await _open(tester, hub);
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(hub.asked, ['charge']);
    expect(_barOn(tester), isFalse);
    hub.bills = const [];
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge']);
    expect(_barOn(tester), isTrue);
  });

  _test('no main device yet: the seconds, then Charge by itself', (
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

  _test('a card was in the machine: closing asks what it did', (tester) async {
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

  _test('a card picked before the yes is told once the yes comes', (
    tester,
  ) async {
    final hub = _Hub()..answer = Completer();
    final (_, container) = await _open(tester, hub);
    container.read(checkoutProvider.notifier).selectMethod('card');
    await settleCharge(tester);
    expect(hub.asked, ['charge'], reason: "not this one's yet");
    hub.answer!.complete(null);
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'card']);
    // Once is enough.
    await tester.pump(const Duration(seconds: 3));
    expect(hub.asked, ['charge', 'card']);
  });

  _test('a card part of a split counts, as soon as it is there', (
    tester,
  ) async {
    final hub = _Hub();
    final (_, container) = await _open(tester, hub);
    final sheet = container.read(checkoutProvider.notifier)..toggleSplit();
    await settleCharge(tester);
    expect(hub.asked, ['charge'], reason: 'no part of it is a card yet');
    sheet.setSplitAmount('card', 4000);
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'card']);
  });

  /// Why, then the manager's PIN.
  Future<void> goOn(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    final go = find.byKey(const ValueKey('hub.why.go'));
    expect(tester.widget<MadarButton>(go).enabled, isFalse);
    await tester.enterText(find.byType(EditableText).last, 'guest is leaving');
    await settleCharge(tester);
    await tester.tap(go);
    await settleCharge(tester);
    final pin = find.text(coreWord('approval.approve'));
    if (pin.evaluate().isEmpty) return;
    await tester.enterText(find.byType(EditableText).last, '1234');
    await tester.tap(pin);
    await settleCharge(tester);
  }

  _test('no main device will come: a manager lets this till charge it', (
    tester,
  ) async {
    final hub = _Hub()
      ..ready = false
      ..no.add(_no('HUB_NOT_READY', 'Not yet'));
    await _open(tester, hub);
    // Not asked over and over while nothing can answer.
    await tester.pump(const Duration(seconds: 3));
    expect(hub.asked, ['charge']);
    expect(find.text(coreWord('hub.charge_here')), findsOneWidget);
    await goOn(tester);
    expect(hub.wentOn, ['alone tk-1: guest is leaving']);
    expect(hub.asked, ['charge', 'charge']);
    expect(_barOn(tester), isTrue);
  });

  _test('a phone is told where to charge it, and is offered nothing', (
    tester,
  ) async {
    final words = coreWord('hub.charge_on_a_till');
    final hub = _Hub()..no.add(_no('HUB_PHONE', words));
    await _open(tester, hub);
    expect(find.text(words), findsOneWidget);
    expect(find.text(coreWord('hub.charge_here')), findsNothing);
  });

  _test('someone the list lacks is let in by a manager', (tester) async {
    final hub = _Hub()..no.add(_no('HUB_PERSON', 'Not known'));
    await _open(tester, hub);
    await goOn(tester);
    expect(hub.wentOn, ['let in: guest is leaving']);
    expect(hub.approval?.approverName, 'Mona');
    expect(_barOn(tester), isTrue);
  });

  _test('a till open elsewhere is closed and the cashier goes on', (
    tester,
  ) async {
    final hub = _Hub()..no.add(_no('HUB_TILL_OPEN', 'You have a till open'));
    await _open(tester, hub);
    await goOn(tester);
    expect(hub.wentOn, ['close till-9: guest is leaving']);
    expect(_barOn(tester), isTrue);
  });

  _test('what was put right meanwhile is tried again by a tap', (tester) async {
    for (final code in ['HUB_NEEDS_TILL', 'HUB_NOT_SAVED']) {
      final hub = _Hub()..no.add(_no(code, 'No'));
      await _open(tester, hub);
      expect(_barOn(tester), isFalse);
      expect(find.text(coreWord('metrics.retry')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
      await settleCharge(tester);
      expect(hub.asked, ['charge', 'charge']);
      expect(_barOn(tester), isTrue);
      Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
      await settleCharge(tester);
    }
  });

  _test('a claim that ends while the sheet is up is said, and asked for '
      'again before anything is taken', (tester) async {
    final hub = _Hub();
    final (_, container) = await _open(tester, hub);
    expect(_barOn(tester), isTrue);
    hub.mine = false;
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(find.text(coreWord('hub.claim_ended')), findsOneWidget);
    expect(_barOn(tester), isFalse);
    expect(hub.asked, ['charge'], reason: 'nobody takes it back unasked');
    hub.mine = true;
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge']);
    expect(_barOn(tester), isTrue);
  });

  _test('closed on another till meanwhile: only the cashier knows if the '
      'money was taken here too', (tester) async {
    final hub = _Hub();
    final (_, container) = await _open(tester, hub);
    hub
      ..mine = false
      ..no.add(_no('HUB_PAID_ELSEWHERE', 'Closed on Till 2. Yours too?'));
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
    await settleCharge(tester);
    expect(find.text('Closed on Till 2. Yours too?'), findsOneWidget);
    expect(_barOn(tester), isFalse);
    hub.mine = true;
    await tester.tap(find.text(coreWord('hub.took_it_too')));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge', 'took it too']);
    expect(_barOn(tester), isTrue);
  });

  _test('the main device went out of reach while the sheet was up: it is '
      'asked again, and another till may have the money', (tester) async {
    const words = 'Another till may have taken the money';
    final hub = _Hub();
    await _open(tester, hub);
    expect(_barOn(tester), isTrue);
    // Back at once: nobody notices.
    hub
      ..mine = false
      ..ranOut = words
      ..answer = Completer();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(hub.asked, ['charge', 'charge']);
    expect(_barOn(tester), isFalse, reason: 'nothing before the answer');
    hub
      ..mine = true
      ..ranOut = null;
    hub.answer!.complete(null);
    hub.answer = null;
    await settleCharge(tester);
    expect(_barOn(tester), isTrue);

    // Nobody answers.
    hub
      ..mine = false
      ..ranOut = words
      ..no.add(_no('HUB_PHONE', 'Charge it on: Till 1'));
    await tester.pump(const Duration(seconds: 1));
    await settleCharge(tester);
    expect(_barOn(tester), isFalse);
    expect(find.text(words), findsOneWidget);
    expect(find.text('Charge it on: Till 1'), findsOneWidget);
    await tester.tap(find.text(coreWord('hub.have_it')));
    await settleCharge(tester);
    expect(hub.asked.last, 'took it too');
    expect(find.text(words), findsNothing);
    expect(_barOn(tester), isTrue);
  });

  _test('a card tapped the moment the yes ran out: asked again first', (
    tester,
  ) async {
    final hub = _Hub();
    await _open(tester, hub);
    hub
      ..mine = false
      ..ranOut = 'Another till may have taken the money'
      ..no.add(_no('HUB_PHONE', 'Charge it on: Till 1'));
    await tester.tap(find.text('Card'));
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'card', 'charge']);
    expect(_barOn(tester), isFalse);
    expect(find.text('Another till may have taken the money'), findsOneWidget);
  });

  group('a phone out of the shop asks through the internet', () {
    const words = 'Asking through the internet';
    Future<(_Hub, Future<ChargeOutcome?>, ProviderContainer)> ask(
      WidgetTester tester,
    ) async {
      final hub = _Hub()..answer = Completer();
      final (pending, container) = await _open(tester, hub);
      expect(find.text(words), findsNothing);
      hub.asking = words;
      container.read(ticketTickProvider.notifier).bump();
      await settleCharge(tester);
      expect(find.text(words), findsOneWidget);
      expect(_barOn(tester), isFalse);
      expect(find.byKey(const ValueKey('charge.hub.act')), findsNothing);
      return (hub, pending, container);
    }

    _test('and says so until the answer is here', (tester) async {
      final (hub, _, _) = await ask(tester);
      hub.answer!.complete(null);
      await settleCharge(tester);
      expect(find.text(words), findsNothing);
      expect(_barOn(tester), isTrue);
    });

    _test('and can be left at any moment', (tester) async {
      final (hub, pending, _) = await ask(tester);
      Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
      await settleCharge(tester);
      expect(await pending, isNull);
      expect(hub.asked, ['charge', 'let go']);
      // The yes that comes after all is let go too.
      hub.answer!.complete(null);
      await settleCharge(tester);
      expect(hub.asked, ['charge', 'let go', 'let go']);
    });

    _test('and with no answer hears which till to use', (tester) async {
      final (hub, _, _) = await ask(tester);
      hub.answer!.completeError(_no('HUB_PHONE', 'Charge it on Till 1'));
      hub.answer = null;
      await settleCharge(tester);
      expect(find.text('Charge it on Till 1'), findsOneWidget);
      expect(_barOn(tester), isFalse);
      await tester.tap(find.byKey(const ValueKey('charge.hub.act')));
      await settleCharge(tester);
      expect(_barOn(tester), isTrue);
    });
  });

  group('a bill held through the internet', () {
    final notice = find.byKey(const ValueKey('charge.hub.left'));
    Future<void> second(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    /// With the sheet gone no clock is left running.
    Future<void> close(WidgetTester tester) async {
      Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
      await settleCharge(tester);
    }

    _test('shows its last 30 seconds, and not once it is given anew', (
      tester,
    ) async {
      final hub = _Hub()..left = 31;
      await _open(tester, hub);
      expect(notice, findsNothing);
      hub.left = 30;
      await second(tester);
      expect(notice, findsOneWidget);
      expect(find.textContaining('30'), findsWidgets);
      expect(_barOn(tester), isTrue, reason: 'the yes still stands');
      hub.left = 12;
      await second(tester);
      expect(find.textContaining('12'), findsWidgets);
      hub.left = 165;
      await second(tester);
      expect(notice, findsNothing);
      expect(hub.asked, ['charge'], reason: 'the core asks again, not this');
      await close(tester);
    });

    _test('that runs out is asked for before any money', (tester) async {
      final hub = _Hub()..left = 1;
      await _open(tester, hub);
      hub
        ..left = 0
        ..answer = Completer();
      await second(tester);
      expect(_barOn(tester), isFalse);
      expect(hub.asked, ['charge', 'charge']);
      hub.left = 160;
      hub.answer!.complete(null);
      await settleCharge(tester);
      expect(_barOn(tester), isTrue);
      await second(tester);
      expect(hub.asked, ['charge', 'charge']);
      await close(tester);
    });

    _test('that runs out with nobody there says where to charge it', (
      tester,
    ) async {
      final hub = _Hub()..left = 1;
      await _open(tester, hub);
      hub
        ..left = 0
        ..no.add(_no('HUB_PHONE', 'Charge it on Till 1'));
      await second(tester);
      await settleCharge(tester);
      expect(find.text('Charge it on Till 1'), findsOneWidget);
      expect(_barOn(tester), isFalse);
    });
  });

  _test('the countdown is over and nobody is there: it is asked once '
      'more, to hear what now', (tester) async {
    final hub = _Hub()
      ..ready = false
      ..seconds = 2
      ..no.addAll([
        _no('HUB_NOT_READY', 'Looking'),
        _no('HUB_PHONE', 'Charge it on Till 1'),
      ]);
    final (_, container) = await _open(tester, hub);
    hub.seconds = null;
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(find.text('Charge it on Till 1'), findsOneWidget);
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(hub.asked, ['charge', 'charge']);
  });
}
