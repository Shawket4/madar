import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/data/mock_backend.dart';
import 'package:tayar/data/models.dart';

import 'support.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('signs in with a number and a code, refusing bad ones', (
    t,
  ) async {
    final a = Walk(t);
    await a.start(signedIn: false);
    await t.enterText(find.byType(EditableText), '123');
    await a.tap('sign_in.send');
    expect(a.say('error.badPhone'), findsOneWidget);

    await t.enterText(find.byType(EditableText), '01012345678');
    await a.tap('sign_in.send');
    await t.enterText(find.byType(EditableText), '12');
    await a.tapOn(find.widgetWithText(MadarButton, a.w('sign_in.verify')));
    expect(a.say('error.badCode'), findsOneWidget);

    await t.enterText(find.byType(EditableText), '123456');
    await a.tapOn(find.widgetWithText(MadarButton, a.w('sign_in.verify')));
    expect(a.say('orders.none'), findsOneWidget);
    await a.finish();
  });

  testWidgets('a cash order, from offer to the cash taken in', (t) async {
    final a = Walk(t);
    await a.start();
    final heldBefore = a.backend.snapshot.cashHeld;
    await a.goOnline();

    // Before accepting: the area, never the customer.
    expect(a.say('offer.title'), findsOneWidget);
    expect(find.text('Agouza'), findsOneWidget);
    expect(find.textContaining('Salma'), findsNothing);
    expect(find.textContaining('01000000011'), findsNothing);

    await a.tap('offer.accept');
    await a.openOrder('1042');
    expect(find.text('Salma Hany'), findsOneWidget);
    expect(find.text(MadarFormat.ltr('01000000011')), findsOneWidget);

    // The shop has not said it is ready: the app asks first.
    await a.tap('act.pick_up');
    expect(a.say('act.early_title'), findsOneWidget);
    await a.tap('act.not_yet');
    expect(a.backend.snapshot.order('1042')!.stage, RideStage.accepted);

    // Once it is ready, no question.
    await t.pump(MockRiderBackend.shopTakes);
    await a.frames();
    await a.tap('act.pick_up');
    expect(a.backend.snapshot.order('1042')!.stage, RideStage.pickedUp);

    await a.tapOn(find.byKey(const ValueKey('next')));
    expect(find.text('Collect EGP 285.00 in cash'), findsOneWidget);
    await a.tap('act.collected');
    expect(a.backend.snapshot.order('1042')!.stage, RideStage.delivered);
    expect(a.backend.snapshot.cashHeld, heldBefore + 28500);

    // Two branches hold cash; handing in one leaves the other.
    await a.tap('tab.cash');
    expect(a.backend.snapshot.cashByBranch, hasLength(2));
    a.backend.settle('b1');
    await a.frames();
    expect(a.backend.snapshot.cashByBranch.single.branch.id, 'b2');

    // Afterwards the customer's details are gone from the app.
    await a.tap('tab.history');
    await a.tapOn(find.textContaining('Agouza').first);
    expect(find.textContaining('Salma'), findsNothing);
    expect(find.textContaining('01000000011'), findsNothing);
    await a.finish();
  });

  testWidgets('a failed delivery goes back to the branch, with no cash', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await a.tap('offer.accept');
    final held = a.backend.snapshot.cashHeld;
    await a.backend.pickUpNow(t, '1042');
    await a.frames();
    await a.openOrder('1042');
    await a.tap('act.fail');
    await a.tap('fail.noAnswer');
    expect(a.backend.snapshot.order('1042')!.stage, RideStage.returning);
    await a.tap('act.returned');
    final order = a.backend.snapshot.order('1042')!;
    expect(order.stage, RideStage.returned);
    expect(order.failReason, FailReason.noAnswer);
    expect(a.backend.snapshot.cashHeld, held);
    await a.finish();
  });

  testWidgets('an offer left alone runs out, and the next one comes', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await t.pump(MockRiderBackend.offers);
    await a.frames();
    expect(a.say('offer.title'), findsNothing);
    expect(a.say('orders.waiting'), findsOneWidget);
    await t.pump(MockRiderBackend.nextOfferAfter);
    await a.frames();
    // From another shop this time.
    expect(find.textContaining('Zaytoun Kitchen'), findsOneWidget);
    await a.finish();
  });

  testWidgets('declining, giving back and going offline all let go', (t) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await a.tap('offer.decline');
    expect(a.backend.snapshot.offers, isEmpty);

    await t.pump(MockRiderBackend.nextOfferAfter);
    await a.frames();
    await a.tap('offer.accept');
    await a.openOrder('1043');
    await a.tap('act.give_back');
    await a.tap('act.give_back_yes');
    expect(a.backend.snapshot.active, isEmpty);

    await t.pump(MockRiderBackend.nextOfferAfter);
    await a.frames();
    expect(a.backend.snapshot.offers, hasLength(1));
    await a.tap('online.stop');
    expect(a.backend.snapshot.offers, isEmpty);
    await t.pump(const Duration(minutes: 5));
    expect(a.backend.snapshot.offers, isEmpty);
    await a.finish();
  });

  testWidgets('a new order is announced on another tab', (t) async {
    final a = Walk(t);
    await a.start();
    await a.tap('online.start');
    await a.tap('tab.history');
    await t.pump(MockRiderBackend.firstOfferAfter);
    await a.frames();
    expect(a.say('offer.arrived', {'shop': 'Nile Roastery'}), findsOneWidget);
    await a.tap('offer.view');
    expect(a.say('offer.title'), findsOneWidget);
    await a.finish();
  });

  testWidgets('never more than three orders in hand', (t) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    for (var i = 0; i < 3; i++) {
      if (i > 0) {
        await t.pump(MockRiderBackend.nextOfferAfter);
        await a.frames();
      }
      await a.tap('offer.accept');
    }
    expect(a.backend.snapshot.active, hasLength(3));
    await t.pump(const Duration(minutes: 5));
    expect(a.backend.snapshot.offers, isEmpty);
    await a.finish();
  });

  testWidgets('calls, WhatsApp and directions open the right links', (t) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await a.tap('offer.accept');
    await a.openOrder('1042');
    await a.tap('order.whatsapp');
    await a.tapOn(a.say('order.directions').last);
    await a.tapOn(a.say('order.call').last);
    expect('${a.links[0]}', 'https://wa.me/201000000011');
    expect(a.links[1].queryParameters['destination'], '30.0561,31.2112');
    expect('${a.links[2]}', 'tel:01000000011');
    // This test phone cannot call, and the app says so.
    expect(a.say('error.link'), findsOneWidget);
    await a.finish();
  });

  testWidgets('an order taken by phone: an address and a call, no map', (
    t,
  ) async {
    final a = Walk(t, map: true);
    await a.start();
    await a.goOnline();
    await a.tap('offer.decline');
    await t.pump(MockRiderBackend.nextOfferAfter);
    await a.frames();
    await a.tap('offer.accept');
    await a.backend.pickUpNow(t, '1043');
    await a.frames();
    await a.openOrder('1043');
    expect(find.byKey(Walk.mapKey), findsNothing);
    expect(find.textContaining('5 Murad St'), findsOneWidget);
    expect(a.say('order.no_place'), findsOneWidget);
    await a.tapOn(a.say('order.call').first);
    expect('${a.links.single}', 'tel:01000000012');
    await a.finish();
  });

  testWidgets('signing out waits until the orders in hand are finished', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.goOnline();
    await a.tap('offer.accept');
    await a.tapOn(find.textContaining('Karim').first);
    await a.tap('settings.sign_out');
    expect(a.say('settings.busy'), findsOneWidget);
    expect(a.backend.snapshot.me, isNotNull);
    await a.finish();
  });
}

extension on MockRiderBackend {
  Future<void> pickUpNow(WidgetTester t, String id) async {
    final done = pickUp(id);
    await t.pump(MockRiderBackend.latency);
    await done;
  }
}
