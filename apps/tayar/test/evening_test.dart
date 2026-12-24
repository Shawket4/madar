// What must hold on a rider's evening: a wrong tap undone, a part in cash, no
// signal, the shop changing the bag under an open order, the phone
// disconnected while something is being asked.
import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tayar/app.dart';
import 'package:tayar/core/tayar_core.dart';
import 'package:tayar/screens/door.dart';
import 'package:tayar/screens/order.dart';
import 'package:tayar/screens/orders.dart';
import 'package:tayar/widgets/widgets.dart';

import 'fake/fake_tayar.dart';
import 'support.dart';

/// The stops still to do, top to bottom.
List<String> toDo(WidgetTester t) => [
  for (final e in find.byType(StopCard, skipOffstage: false).evaluate())
    (e.widget as StopCard).stop.number,
];

/// What a tapped push does.
Future<void> push(Walk a, String to) async {
  ProviderScope.containerOf(
    a.t.element(find.byType(TayarApp)),
  ).read(routerProvider).go(to);
  await a.frames();
}

/// The bag's number in the title of the sheet that is open.
Finder titled(String number) => find.descendant(
  of: find.byType(SheetFrame),
  matching: find.widgetWithText(BagNumber, MadarFormat.ltr(number)),
);

void main() {
  setUpAll(loadFonts);

  testWidgets('delivered as the customer said is two taps, and the next stop '
      'is on top', (t) async {
    final a = Walk(t);
    await a.start(size: const Size(360, 640));
    // The rider scrolled down to it: the list comes back to its head.
    await t.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await a.frames();
    await a.open('D44');
    await a.tapKey('delivered');
    await a.tapKey('say');

    expect(find.byType(HowPaidSheet), findsNothing);
    expect(toDo(t).first, 'D42');
    expect(t.getTopLeft(a.card('D42')).dy, greaterThan(0));
    final (number, word) = a.core.sent.single;
    expect(number, 'D44');
    expect(word!.delivered, isTrue);
    expect(word.method, 'instapay', reason: 'the way the customer said');
    expect(word.cashMinor, isNull);
    await a.finish();
  });

  testWidgets('a wrong tap is undone from the list, at once', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('not-delivered');
    await a.tapKey('reason-refused');
    expect(toDo(t), ['D43', 'D44']);

    await a.tapKey('undo');
    expect(toDo(t), ['D42', 'D43', 'D44']);
    expect(a.core.sent.map((s) => s.$2?.reason), ['refused', null]);
    await a.finish();
  });

  testWidgets('undoing a change brings back the word said before it', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('say');
    await a.quiet();
    await a.fix('D42');
    await a.tapKey('fix-delivered');
    await a.tapKey('method-card');
    await a.tapKey('say');
    expect(a.core.bag('D42').word!.method, 'card');

    await a.tapKey('undo');
    expect(a.core.bag('D42').word!.method, 'cash');
    await a.finish();
  });

  testWidgets('a word is taken back later too, until the cashier counted', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.open('D43');
    await a.tapKey('delivered');
    await a.tapKey('say');
    await a.quiet();
    await a.fix('D43');
    expect(
      find.byKey(const ValueKey('fix-delivered')),
      findsNothing,
      reason: 'it was paid before it left: there is no other way to say',
    );
    await a.tapKey('fix-still');
    expect(toDo(t), contains('D43'));

    a.core.count();
    await a.frames();
    expect(find.byType(StopCard), findsNothing);
    expect(a.say('tayar.orders.none'), findsOneWidget);
    expect(find.byType(Receipt), findsOneWidget, reason: 'their proof');
    await a.finish();
  });

  testWidgets('a part in cash: the rest is named, and not more than the bill', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('method-instapay');
    await a.tapKey('in-part');
    MadarButton say() => t.widget(find.byKey(const ValueKey('say')));
    String rest(String amount) => a.w('tayar.door.part_rest', {
      'method': MadarFormat.isolate('InstaPay'),
      'amount': tight(amount),
    });
    expect(find.text(rest('EGP 285.00')), findsOneWidget, reason: 'no cash');
    expect(say().enabled, isFalse, reason: 'a part of nothing is not a part');
    await a.tapKey('say');
    expect(a.core.sent, isEmpty);

    await a.type('285');
    expect(say().enabled, isFalse, reason: 'all of it is not a part');
    expect(
      find.textContaining('less than'),
      findsOneWidget,
      reason: 'and it says so',
    );
    await a.type('140');
    expect(say().enabled, isTrue);
    expect(find.text(rest('EGP 145.00')), findsOneWidget);
    await a.tapKey('say');
    final word = a.core.sent.single.$2!;
    expect((word.method, word.cashMinor), ('instapay', 14000));

    await a.tapOn(a.say('tayar.cash.title').last);
    // 140 of D42, nothing of the paid one, nothing of the InstaPay one.
    expect(find.textContaining('140.00'), findsWidgets);
    expect(a.core.picture().bringMinor, 14000);
    await a.finish();
  });

  testWidgets('another way picked after a part forgets the part', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('method-instapay');
    await a.tapKey('in-part');
    await a.type('100');
    await a.tapKey('step-back');
    await a.tapKey('method-cash');
    await a.tapKey('say');
    final word = a.core.sent.single.$2!;
    expect((word.method, word.cashMinor), ('cash', null));
    await a.finish();
  });

  testWidgets('paid already: it looks different, says no figure, and asks '
      'for one tap', (t) async {
    final a = Walk(t);
    await a.start();
    final card = a.card('D43');
    Finder inCard(Finder f) => find.descendant(of: card, matching: f);
    expect(inCard(a.say('tayar.order.nothing')), findsOneWidget);
    expect(inCard(find.textContaining('410')), findsNothing);

    await a.open('D43');
    expect(find.textContaining('410'), findsNothing);
    await a.tapKey('delivered');
    expect(find.byKey(const ValueKey('method-cash')), findsNothing);
    await a.tapKey('say');
    final word = a.core.sent.single.$2!;
    expect((word.delivered, word.method), (true, null));
    await a.finish();
  });

  testWidgets('no signal: the list stays, a word is there at once, and it '
      'goes once when the signal is back', (t) async {
    final a = Walk(t);
    await a.start();
    a.core
      ..now += 9
      ..lose();
    await a.frames();
    expect(find.textContaining('08:41'), findsOneWidget);
    expect(toDo(t), ['D42', 'D43', 'D44']);

    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('say');
    expect(toDo(t), ['D43', 'D44']);
    await a.reach(a.say('tayar.order.not_sent'));
    expect(a.say('tayar.order.not_sent'), findsOneWidget);
    expect(a.core.sent, isEmpty);

    a.core.online = true;
    await t.pump(const Duration(seconds: 15));
    await a.frames();
    expect(a.say('tayar.order.not_sent'), findsNothing);
    expect(find.byType(ListNote), findsNothing);
    await t.pump(const Duration(seconds: 15));
    expect(a.core.sent, hasLength(1));
    await a.finish();
  });

  testWidgets('opened for the first time with no signal: that is not "no '
      'orders"', (t) async {
    final a = Walk(t);
    a.core
      ..silent = true
      ..online = false;
    await a.start();
    expect(a.say('tayar.orders.no_signal_yet'), findsOneWidget);
    expect(a.say('tayar.orders.none'), findsNothing);

    a.core.silence = 'tayar.err.shop_off';
    a.core.changed();
    await a.frames();
    expect(a.say('tayar.err.shop_off'), findsOneWidget);
    expect(a.say('tayar.orders.no_signal_yet'), findsNothing);
    await a.tapOn(a.say('tayar.cash.title').last);
    expect(a.say('tayar.err.shop_off'), findsOneWidget);
    await a.tapOn(a.say('tayar.orders.title').last);

    a.core.online = true;
    await t.pump(const Duration(seconds: 15));
    await a.frames();
    expect(toDo(t), isNotEmpty);
    await a.finish();
  });

  testWidgets('the line over the list is the core’s, whole, on both tabs', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    expect(find.byType(ListNote), findsNothing);
    Future<void> onBothTabs(String part) async {
      final words = a.core.picture().note!;
      expect(words, contains(part));
      for (final tab in ['tayar.cash.title', 'tayar.orders.title']) {
        await a.tapOn(a.say(tab).last);
        expect(find.widgetWithText(ListNote, together(words)), findsOneWidget);
      }
    }

    a.core
      ..silence = 'tayar.err.shop_off'
      ..lose();
    await a.frames();
    await onBothTabs('off for this shop');
    // Signal, and no room on the phone: nothing is lost by the signal then.
    a.core
      ..online = true
      ..full = true
      ..bag('D42').word = const DoorWord(
        delivered: true,
        method: 'cash',
        sent: false,
      )
      ..changed();
    await a.frames();
    await onBothTabs('This phone is full');
    await a.finish();
  });

  testWidgets('cash that no list asks for any more is said on both tabs, each '
      'on its own card, until the cashier counted', (t) async {
    final a = Walk(t);
    await a.start();
    for (final number in ['D42', 'D44']) {
      await a.core.say(
        a.core.bag(number).id,
        const DoorWord(delivered: true, method: 'cash'),
      );
    }
    await a.frames();
    await a.open('D43');
    a.core.cancel('D42');
    await a.frames();
    // Heard and read on any page, and it is the money that is said.
    expect(a.asked, ['ring']);
    expect(find.textContaining('EGP\u00A0285.00'), findsOneWidget);
    await a.back();
    a.core.takeAway('D44');
    await a.frames();
    await a.quiet();

    final words = a.core.picture().notices;
    expect(words, hasLength(2));
    for (final tab in ['tayar.cash.title', 'tayar.orders.title']) {
      await a.tapOn(a.say(tab).last);
      for (final w in words) {
        final card = find.widgetWithText(PocketCard, together(w));
        await a.tapOn(card);
        expect(card, findsOneWidget, reason: 'no tap takes it away');
      }
    }
    expect(
      t.getTopLeft(find.byType(PocketCard).last).dy,
      lessThan(t.getTopLeft(a.card('D43')).dy),
      reason: 'over everything',
    );
    expect(a.card('D42'), findsNothing, reason: 'the customer has the bag');
    // Another language says the same two again: that is no news.
    await a.tapOn(find.byType(MadarAvatar).first);
    await a.tapOn(find.text('العربية'));
    expect(a.asked.where((s) => s == 'ring'), hasLength(2));

    a.core.count();
    await a.frames();
    expect(find.byType(PocketCard), findsNothing);
    await a.finish();
  });

  testWidgets('the cash: what was taken is the figure, what is still at the '
      'doors stands apart from it', (t) async {
    final a = Walk(t);
    await a.start();
    a.core.give(
      Bag('D45', name: ('Nour', 'نور'), total: 9000, address: ('5 A', '5 أ')),
    );
    await a.frames();
    await a.quiet();
    await a.tapOn(a.say('tayar.cash.title').last);
    final figure = find.descendant(
      of: find.byType(InkHead),
      matching: find.byType(Amount),
    );
    String big() => t.widget<Amount>(figure).label;
    Finder line(String amount) =>
        a.say('tayar.cash.still_line', {'amount': tight(amount)});

    expect(big(), 'EGP 375.00', reason: 'nothing taken yet');
    expect(a.say('tayar.cash.still'), findsOneWidget);
    expect(a.say('tayar.cash.bring'), findsNothing);

    await a.core.say(
      a.core.bag('D42').id,
      const DoorWord(delivered: true, method: 'cash'),
    );
    await a.frames();
    expect(big(), 'EGP 285.00');
    expect(a.say('tayar.cash.bring'), findsOneWidget);
    expect(line('EGP 90.00'), findsOneWidget);
    // What nothing was said about has a place of its own, with its amount.
    final still = find.text(a.w('tayar.order.still').toUpperCase());
    double top(String number) => t
        .getTopLeft(find.widgetWithText(BagNumber, MadarFormat.ltr(number)))
        .dy;
    expect(top('D42'), lessThan(t.getTopLeft(still).dy));
    for (final number in ['D43', 'D44', 'D45']) {
      expect(top(number), greaterThan(t.getTopLeft(still).dy));
    }
    expect(find.text('EGP 1,655.00'), findsOneWidget);

    await a.core.say(
      a.core.bag('D45').id,
      const DoorWord(delivered: true, method: 'cash'),
    );
    await a.frames();
    expect(big(), 'EGP 375.00');
    expect(find.textContaining('still to collect'), findsNothing);
    await a.finish();
  });

  testWidgets('the customer said a way this shop does not take: nothing is '
      'picked for the rider', (t) async {
    final a = Walk(
      t,
      core: FakeTayar(
        bags: [
          Bag(
            'D51',
            name: ('Nour', 'نور'),
            total: 9000,
            address: ('5 A', '5 أ'),
            said: 'points',
          ),
        ],
      ),
    );
    await a.start();
    await a.open('D51');
    await a.tapKey('delivered');
    MadarButton say() => t.widget(find.byKey(const ValueKey('say')));
    expect(say().enabled, isFalse);
    await a.tapKey('method-cash');
    expect(say().enabled, isTrue);
    await a.tapKey('say');
    expect(a.core.sent.single.$2!.method, 'cash');
    await a.finish();
  });

  testWidgets('cancelled while the order is open: nothing to take, nothing to '
      'say, bring it back', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    a.core.cancel('D42');
    await a.frames();
    expect(a.say('tayar.order.cancelled'), findsOneWidget);
    expect(a.say('tayar.order.bring_back'), findsOneWidget);
    expect(find.textContaining('285.00'), findsNothing);
    expect(find.byKey(const ValueKey('delivered')), findsNothing);
    expect(find.byKey(const ValueKey('call')), findsNothing);
    // On the list it is on top.
    await a.back();
    expect(
      t.getTopLeft(a.card('D42')).dy,
      lessThan(t.getTopLeft(a.card('D43')).dy),
    );
    await a.finish();
  });

  testWidgets('cancelled under the sheet: the tap that was coming says '
      'nothing', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    final thumb = t.getCenter(find.byKey(const ValueKey('say')));
    a.core.cancel('D42');
    await t.pump();
    await t.pump();
    await t.tapAt(thumb);
    await a.frames();
    expect(a.core.sent, isEmpty);
    expect(a.say('tayar.order.cancelled'), findsOneWidget);
    await a.finish();
  });

  testWidgets('a bag that goes back needs no way to that door', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    final way = find.byKey(const ValueKey('directions'));
    expect(way, findsOneWidget);
    await a.core.say(
      a.core.bag('D42').id,
      const DoorWord(delivered: false, reason: 'refused'),
    );
    await a.frames();
    expect(way, findsNothing);
    expect(find.byKey(const ValueKey('call')), findsOneWidget);
    expect(find.byKey(const ValueKey('whatsapp')), findsOneWidget);
    await a.finish();
  });

  testWidgets('given to another rider while it was open', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D44');
    a.core.takeAway('D44');
    await a.frames();
    expect(a.say('tayar.map.gone'), findsOneWidget);
    await a.tap('tayar.back');
    expect(toDo(t), ['D42', 'D43']);
    await a.finish();
  });

  testWidgets('disconnected while a sheet asks: the scan screen, with the '
      'reason and nothing over it', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    a.core.disconnect();
    await a.frames();
    expect(find.byType(HowPaidSheet), findsNothing);
    expect(find.byKey(Walk.camera), findsOneWidget);
    expect(a.say('tayar.ended'), findsOneWidget);
    expect(find.textContaining('285.00'), findsNothing);
    // The dim of the sheet went with it: the screen answers, and the next
    // shop's orders can be asked about.
    a.core.bags = threeBags();
    a.show(goodCode);
    await a.frames();
    await a.open('D42');
    await a.tapKey('delivered');
    expect(find.byType(HowPaidSheet), findsOneWidget);
    await a.finish();
  });

  testWidgets('two quick taps open one page and one sheet', (t) async {
    final a = Walk(t);
    await a.start();
    final number = find.descendant(
      of: a.card('D42'),
      matching: find.text(MadarFormat.ltr('D42')),
    );
    await t.tap(number);
    await t.tap(number);
    await a.frames();
    final delivered = find.byKey(const ValueKey('delivered'));
    await t.tap(delivered);
    await t.tap(delivered, warnIfMissed: false);
    await a.frames();
    await a.tapOn(find.bySemanticsLabel(a.w('tayar.close')));
    expect(find.byType(HowPaidSheet), findsNothing);
    await a.back();
    expect(delivered, findsNothing, reason: 'back on the list in one step');
    await a.finish();
  });

  testWidgets('another order opened under a question takes the question away', (
    t,
  ) async {
    final a = Walk(t);
    await a.start(size: const Size(360, 640));
    await a.open('D42');
    await t.drag(find.byType(PageList).last, const Offset(0, -200));
    await a.frames();
    await a.tapKey('delivered');
    expect(titled('D42'), findsOneWidget);

    await push(a, '/orders/order-D44');
    expect(find.byType(SheetFrame), findsNothing);
    expect(find.textContaining('1,655.00'), findsWidgets);
    final page = find.descendant(
      of: find.byType(OrderScreen),
      matching: find.byType(Scrollable),
    );
    expect(
      t.state<ScrollableState>(page).position.pixels,
      0,
      reason: 'a page of its own, read from its top',
    );
    // The page answers, for the order it shows.
    await a.tapKey('not-delivered');
    expect(titled('D44'), findsOneWidget);
    await a.tapKey('reason-no_answer');
    expect(a.core.sent.single.$1, 'D44');
    await a.finish();
  });

  testWidgets('what was asked on the list is not there on coming back from a '
      'push', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('say');
    await a.quiet();
    await a.fix('D42');
    expect(titled('D42'), findsOneWidget);
    await push(a, '/orders/order-D44');
    await a.back();
    expect(find.byType(OrdersTab), findsOneWidget);
    expect(find.byType(SheetFrame), findsNothing);
    // The same order again is no reason to stop asking.
    await a.open('D44');
    await a.tapKey('delivered');
    await push(a, '/orders/order-D44');
    expect(titled('D44'), findsOneWidget);
    await a.finish();
  });

  testWidgets('a word is put right though the list moves under the question', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('say');
    await a.quiet();
    a.core.lose();
    await a.frames();
    await a.fix('D42');
    // The signal is back, the line over the list goes, and every row is built
    // anew one place up.
    a.core
      ..online = true
      ..changed();
    await a.frames();
    await a.tapKey('fix-notDelivered');
    expect(find.byType(WhatHappenedSheet), findsOneWidget);
    await a.tapKey('reason-refused');
    expect(a.core.bag('D42').word?.delivered, isFalse);
    await a.finish();
  });

  testWidgets('every sheet about an order says which', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('not-delivered');
    expect(titled('D42'), findsOneWidget);
    await a.tapOn(find.bySemanticsLabel(a.w('tayar.close')));
    await a.tapKey('delivered');
    expect(titled('D42'), findsOneWidget);
    await a.tapKey('method-instapay');
    await a.tapKey('in-part');
    expect(titled('D42'), findsOneWidget);
    a.core.cancel('D42');
    await a.frames();
    expect(titled('D42'), findsOneWidget);
    a.core.takeAway('D42');
    await a.frames();
    expect(titled('D42'), findsOneWidget);
    await a.tap('tayar.close');
    await a.back();
    await a.open('D43');
    await a.tapKey('delivered');
    expect(titled('D43'), findsOneWidget);
    await a.tapKey('say');
    await a.fix('D43');
    expect(titled('D43'), findsOneWidget);
    await a.finish();
  });

  testWidgets('a push opens its order before the list has it', (t) async {
    final a = Walk(t);
    await a.start();
    final held = Completer<void>();
    a.core.holds = held.future;
    await push(a, '/orders/order-D45');
    expect(
      a.say('tayar.map.gone'),
      findsNothing,
      reason: 'not known yet is not gone',
    );
    a.core.bags = [
      ...a.core.bags,
      Bag('D45', name: ('Nour', 'نور'), total: 9000, address: ('5 A', '5 أ')),
    ];
    held.complete();
    await a.frames();
    expect(find.textContaining('90.00'), findsWidgets);
    // Back goes to the list, not out of the app.
    await a.back();
    expect(find.byType(StopCard), findsWidgets);
    await a.finish();
  });

  testWidgets('a push opened with no signal says so, and never that the order '
      'is gone', (t) async {
    final a = Walk(t);
    await a.start();
    a.core.lose();
    await a.frames();
    await push(a, '/orders/order-D45');
    expect(a.say('tayar.map.gone'), findsNothing);
    expect(a.say('tayar.orders.no_signal_yet'), findsOneWidget);
    // The signal is back: the page draws itself.
    a.core
      ..bags = [
        ...a.core.bags,
        Bag('D45', name: ('Nour', 'نور'), total: 9000, address: ('5 A', '5 أ')),
      ]
      ..online = true
      ..changed();
    await a.frames();
    expect(find.textContaining('90.00'), findsWidgets);
    await a.finish();
  });

  testWidgets('a push about an order that was taken away meanwhile', (t) async {
    final a = Walk(t);
    await a.start();
    await push(a, '/orders/order-D99');
    expect(a.say('tayar.map.gone'), findsOneWidget);
    await a.finish();
  });

  testWidgets('refused: said on the sheet, which stays, and the next tap may '
      'do', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('delivered');
    a.core.refuse = const TayarError('The cashier counted it already.');
    await a.tapKey('say');
    expect(find.text('The cashier counted it already.'), findsOneWidget);
    expect(find.byType(HowPaidSheet), findsOneWidget);
    expect(a.core.sent, isEmpty);
    a.core.refuse = null;
    await a.tapKey('say');
    expect(a.core.sent, hasLength(1));
    await a.finish();
  });

  testWidgets('one tap on the list calls, and opens nothing', (t) async {
    final a = Walk(t);
    await a.start();
    await a.tapKey('call-D42');
    expect(a.links.single.toString(), 'tel:01001234567');
    expect(find.byKey(const ValueKey('delivered')), findsNothing);

    a.opens = false;
    await a.tapKey('call-D42');
    expect(a.say('tayar.err.cannot_open'), findsOneWidget);
    await a.finish();
  });

  testWidgets('the ways to a door with a place on the map, and to one '
      'without', (t) async {
    final a = Walk(t);
    await a.start();
    await a.open('D42');
    await a.tapKey('whatsapp');
    expect(a.links.last.host, 'wa.me');
    expect(a.links.last.path, '/201001234567');
    expect(a.links.last.queryParameters['text'], contains('D42'));
    // No map on this phone: Google's, to the point, as a motorcycle goes.
    await a.tapKey('directions');
    expect(a.links.last.queryParameters['destination'], '29.9665,30.9402');
    expect(a.links.last.queryParameters['travelmode'], 'two-wheeler');
    await a.back();

    await a.open('D43');
    await a.tapKey('ask_location');
    expect(
      a.links.last.queryParameters['text'],
      endsWith(a.w('tayar.msg.location')),
    );
    await a.tapKey('google');
    expect(a.links.last.queryParameters['query'], startsWith('Building 45'));
    await a.finish();
  });

  testWidgets('once they said how it went, WhatsApp greets and promises '
      'nothing', (t) async {
    final a = Walk(t);
    await a.start();
    for (final (number, word) in [
      ('D42', const DoorWord(delivered: false, reason: 'no_answer')),
      ('D44', const DoorWord(delivered: true, method: 'cash')),
      // No place on the map: nobody asks for one any more either.
      ('D43', const DoorWord(delivered: true)),
    ]) {
      await push(a, '/orders/order-$number');
      await a.core.say('order-$number', word);
      await a.frames();
      expect(find.byKey(const ValueKey('ask_location')), findsNothing);
      await a.tapKey('whatsapp');
      final text = a.links.last.queryParameters['text']!;
      expect(text, contains(number));
      expect(text, isNot(contains(a.w('tayar.msg.hello'))));
      expect(text, isNot(contains(a.w('tayar.msg.location'))));
    }
    await a.finish();
  });

  testWidgets('told what the shop changed, not what they said themselves', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    Finder toast(String words) => find.descendant(
      of: find.byKey(const ValueKey('toast')),
      matching: find.textContaining(words),
    );
    a.core.give(
      Bag('D45', name: ('Nour', 'نور'), total: 9000, address: ('5 A', '5 أ')),
    );
    await a.frames();
    expect(
      a.say('tayar.news.new', {'number': MadarFormat.ltr('D45')}),
      findsOneWidget,
    );
    expect(a.asked, ['ring'], reason: 'heard too, in a pocket');
    await a.quiet();

    a.core.markPaid('D42');
    await a.frames();
    expect(toast(a.w('tayar.order.take_nothing')), findsOneWidget);
    await a.quiet();

    a.core.cancel('D44');
    await a.frames();
    expect(toast(a.w('tayar.err.cancelled')), findsOneWidget);
    await a.quiet();

    await a.open('D43');
    await a.tapKey('delivered');
    await a.tapKey('say');
    expect(toast(a.w('tayar.map.gone')), findsNothing);
    expect(toast(a.w('tayar.door.undo')), findsOneWidget);
    expect(a.asked, ['ring', 'ring', 'ring'], reason: 'not for their own');
    await a.quiet();

    a.core.count();
    await a.frames();
    expect(toast('Mona took'), findsOneWidget);
    await a.finish();
  });

  testWidgets('on the map the news stands clear of the distance and the '
      'amount', (t) async {
    final a = Walk(t, map: true);
    await a.start(size: const Size(360, 640));
    await push(a, '/orders/order-D42/map');
    a.core.cancel('D44');
    await a.frames();
    final news = find.textContaining(a.w('tayar.err.cancelled'));
    expect(news, findsOneWidget);
    final back = find.bySemanticsLabel(a.w('tayar.map.back'));
    expect(t.getRect(news).top, greaterThan(t.getRect(back.first).bottom));
    expect(
      t.getRect(news).bottom,
      lessThan(t.getRect(find.textContaining('285.00')).top),
    );
    await a.finish();
  });

  testWidgets('it asks on opening, every 15 seconds in front, never in a '
      'pocket, and at once on coming back', (t) async {
    final a = Walk(t);
    await a.start();
    expect(a.core.asked, 1);
    await t.pump(const Duration(seconds: 30));
    expect(a.core.asked, 3);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(t.binding.handleAppLifecycleStateChanged);
    await t.pump(const Duration(minutes: 5));
    expect(a.core.asked, 3);
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(t.binding.handleAppLifecycleStateChanged);
    await t.pump();
    expect(a.core.asked, 4);
    a.core.disconnect();
    await t.pump(const Duration(minutes: 1));
    expect(a.core.asked, 4, reason: 'a phone with no shop asks nobody');
    await a.finish();
  });

  testWidgets('the phone’s clock and buttons can be read on every page', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    (Brightness?, Brightness?) marks() => (
      SystemChrome.latestStyle?.statusBarIconBrightness,
      SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
    );
    expect(marks(), (Brightness.light, Brightness.light), reason: 'ink, ink');
    await a.open('D42');
    expect(marks(), (Brightness.light, Brightness.dark), reason: 'ink, paper');
    a.core.disconnect();
    await a.frames();
    expect(marks(), (Brightness.dark, Brightness.dark), reason: 'paper');
    await a.finish();
  });

  testWidgets('another language redraws every word and the direction', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    await a.tapOn(find.byType(MadarAvatar).first);
    await a.tapOn(find.text('العربية'));
    expect(a.core.lang, 'ar');
    await a.tapOn(find.bySemanticsLabel(a.w('tayar.close')));
    expect(find.textContaining('سلمى هاني'), findsOneWidget);
    expect(a.say('tayar.order.nothing'), findsOneWidget);
    expect(
      Directionality.of(t.element(find.byType(OrdersTab))),
      TextDirection.rtl,
    );
    await a.finish();
  });

  testWidgets('disconnecting asks first, and says what would be lost', (
    t,
  ) async {
    final a = Walk(t);
    await a.start();
    a.core.lose();
    await a.open('D42');
    await a.tapKey('delivered');
    await a.tapKey('say');
    await a.tapOn(find.byType(MadarAvatar).first);
    await a.tapKey('leave');
    expect(
      find.textContaining(a.w('tayar.settings.leave_unsent', {'count': '1'})),
      findsOneWidget,
    );
    await a.tap('tayar.cancel');
    expect(a.core.connected, isTrue);

    await a.tapKey('leave');
    await a.tap('tayar.settings.leave_yes');
    expect(a.core.connected, isFalse);
    expect(find.byKey(Walk.camera), findsOneWidget);
    // The till still says it is connected: somebody has to tell the cashier.
    expect(a.say('tayar.untold'), findsOneWidget);

    a.core.online = true;
    a.show(goodCode);
    await a.frames();
    await a.tapOn(find.byType(MadarAvatar).first);
    await a.tapKey('leave');
    await a.tap('tayar.settings.leave_yes');
    expect(find.byKey(Walk.camera), findsOneWidget);
    expect(find.byType(NoticeBanner), findsNothing, reason: 'their own wish');
    await a.finish();
  });

  testWidgets('a newer Tayar is told at the foot of the list and beside the '
      'version, and a tap gets it', (t) async {
    const url = 'https://downloads.madar-pos.cloud/tayar/latest.apk';
    final a = Walk(t);
    await a.start();
    final row = a.say('tayar.newer');
    expect(row, findsNothing);
    a.core
      ..newerUrl = url
      ..changed();
    await a.frames();
    await a.reach(row);
    await a.tapOn(row);
    expect(a.links.map((l) => '$l'), [url]);

    // With nothing in hand too.
    a.core
      ..bags = []
      ..changed();
    await a.frames();
    expect(row, findsOneWidget);

    await a.tapOn(find.byType(MadarAvatar).first);
    final inSettings = find.descendant(
      of: find.byType(SheetFrame),
      matching: row,
    );
    await a.tapOn(inSettings);
    expect(a.links, hasLength(2));
    await a.finish();
  });

  testWidgets('a phone that may not ring says so, and is asked', (t) async {
    final a = Walk(t, ringer: FakeRinger(on: false));
    await a.start();
    await a.tapOn(find.byType(MadarAvatar).first);
    expect(a.say('tayar.settings.rings_off'), findsOneWidget);
    await a.tapKey('ring');
    expect(a.ringer.asked, 1);
    expect(a.say('tayar.settings.rings_on'), findsOneWidget);
    expect(
      a.say('tayar.settings.version', {'version': MadarFormat.ltr('1.0.0')}),
      findsOneWidget,
    );
    await a.finish();
  });
}
