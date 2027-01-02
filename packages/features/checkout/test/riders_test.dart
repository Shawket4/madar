// The riders at the till: who is out (the strip), sending orders with one, and
// taking the cash. What each tap asks the server for, what a refusal and a
// lost answer leave on screen, and that every figure is the core's.

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'riders_fake.dart';

const _live = TillConnection(
  signedIn: true,
  server: ServerReach.online,
  realtime: RealtimeLink.live,
);

const _moved = MadarError.server(
  status: 409,
  code: 'RIDER_ORDER_MOVED',
  detail: 'Order D44 changed meanwhile.',
);
const _noAnswer = MadarError.transient(detail: 'timed out');

Future<void> _pump(
  WidgetTester tester,
  RidersCore core, {
  required Widget Function(BuildContext context) home,
  DateTime Function() clock = DateTime.now,
  Future<void> Function(Uri uri)? opens,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 1100);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bridgeProvider.overrideWithValue(core),
        printerServiceProvider.overrideWithValue(NotingPrinter(core)),
        tillConnectionOverride(_live),
        connectionClockProvider.overrideWithValue(clock),
        if (opens != null) externalLinkOpenerProvider.overrideWithValue(opens),
      ],
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: Material(child: Builder(builder: home)),
      ),
    ),
  );
  await _settle(tester);
}

/// Sheets run on springs and the strip on a beat: a fixed run of frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await _settle(tester);
}

Finder _key(String key) => find.byKey(ValueKey(key));

ProviderContainer _scope(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Material).first));

String? _toast(WidgetTester tester) =>
    _scope(tester).read(appToastProvider)?.text;

/// The rows of the orders moved; the list of riders did.
Future<void> _ordersMoved(WidgetTester tester) async {
  _scope(tester).read(deliveryTickProvider.notifier).bump();
  await _settle(tester);
}

Future<void> _listMoved(WidgetTester tester) async {
  _scope(tester).read(catalogTickProvider.notifier).bump();
  await _settle(tester);
}

Finder _within(String key, Finder finder) =>
    find.descendant(of: _key(key), matching: finder);

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(_within(key, find.byType(EditableText)), text);
  await _settle(tester);
}

Future<void> _openSend(WidgetTester tester, RidersCore core, String order) =>
    _pump(
      tester,
      core,
      home: (context) => TextButton(
        onPressed: () => showSendSheet(context, orderId: order),
        child: const Text('open'),
      ),
    ).then((_) => _tap(tester, find.text('open')));

/// A row's second line as the screen joins it: each part in its own direction.
String _detail(List<String> parts) =>
    parts.map(MadarFormat.isolate).join(' · ');

Future<void> _openPane(
  WidgetTester tester,
  RidersCore core,
  String rider, {
  DateTime Function() clock = DateTime.now,
  Future<void> Function(Uri uri)? opens,
}) => _pump(
  tester,
  core,
  clock: clock,
  opens: opens,
  home: (context) => TextButton(
    onPressed: () => showRiderPane(context, rider),
    child: const Text('open'),
  ),
).then((_) => _tap(tester, find.text('open')));

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      loader.addFont(
        rootBundle.load(
          'packages/${MadarType.fontPackage}/assets/fonts/$family-$cut.ttf',
        ),
      );
    }
    await loader.load();
  }
}

DeliveryOrderView _out(
  String number, {
  int total = 32000,
  String? hint = 'Cash',
  String? prepaid,
  String rider = 'a',
}) => streetOrder(
  number,
  status: 'out_for_delivery',
  total: total,
  hint: hint,
  prepaid: prepaid,
  rider: rider,
  riderName: 'Ahmed',
);

void main() {
  setUpAll(_loadFonts);

  group('the strip', () {
    testWidgets('takes no room while nobody is out or was', (tester) async {
      final core = RidersCore(
        orders: [streetOrder('D42')],
        people: {'a': 'Ahmed'},
        today: 0,
      );
      await _pump(
        tester,
        core,
        home: (_) => const Center(child: RidersStrip()),
      );
      expect(tester.getSize(find.byType(RidersStrip)), Size.zero);
    });

    testWidgets('says who is out, with how many, the cash and how long; a '
        'count nobody answered is said instead; then who is back, and what '
        'they are paid by', (tester) async {
      final core = RidersCore(
        orders: [
          _out('D42'),
          _out('D43', hint: 'InstaPay'),
        ],
        people: {'a': 'Ahmed', 'o': 'Omar'},
      );
      await _pump(
        tester,
        core,
        home: (_) =>
            const Align(alignment: Alignment.topLeft, child: RidersStrip()),
      );
      expect(find.text('Ahmed · 2'), findsOneWidget);
      expect(find.text('EGP 320.00 · 42m'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Omar')).dx,
        greaterThan(tester.getTopLeft(find.text('Ahmed · 2')).dx),
      );
      expect(find.text('14 orders · EGP 280.00'), findsOneWidget);

      core.unsaved = 'a';
      ProviderScope.containerOf(
        tester.element(find.byType(RidersStrip)),
      ).read(deliveryTickProvider.notifier).bump();
      await _settle(tester);
      expect(find.text(coreWord('riders.not_saved')), findsOneWidget);

      // As they say how it goes: how far they are, and what comes back.
      core
        ..unsaved = null
        ..doors['D42'] = const DoorWord.delivered(method: 'Cash');
      await _ordersMoved(tester);
      expect(find.text('Ahmed · 1 of 2 done'), findsOneWidget);
      expect(find.textContaining('coming back'), findsNothing);
      core.doors['D42'] = const DoorWord.notDelivered('no_answer');
      await _ordersMoved(tester);
      expect(find.text('1 coming back · EGP 0.00 · 42m'), findsOneWidget);

      // Nothing of Omar's to count: the day's figures, in full.
      await _tap(tester, _key('rider-chip:o'));
      expect(
        find.text('Today: 14 orders · delivery fees EGP 280.00'),
        findsOneWidget,
      );
      expect(_key('rider-form'), findsOneWidget);
    });
  });

  group('send', () {
    testWidgets('the only rider is already picked: one tap sends the tapped '
        'order, and the toast says who took it', (tester) async {
      final core = RidersCore(
        orders: [
          streetOrder('D42'),
          streetOrder('D43', status: 'preparing'),
          _out('D40', rider: 'gone'),
        ],
        people: {'a': 'Ahmed'},
      );
      await _openSend(tester, core, 'D42');
      // One that is out with another rider is not offered.
      expect(_key('send-order:D40'), findsNothing);
      expect(find.text('Send 1 order with Ahmed'), findsOneWidget);
      await _tap(tester, _key('send-order:D43'));
      expect(find.text('Send 2 orders with Ahmed'), findsOneWidget);
      await _tap(tester, _key('send-bar'));
      expect(core.sent, ['send:a:D42+D43:null']);
      expect(_toast(tester), 'On the way with Ahmed');
      expect(_key('send-sheet'), findsNothing);
    });

    testWidgets('a refusal keeps the sheet, says it, and unticks only what '
        'can no longer go', (tester) async {
      final core = RidersCore(
        orders: [streetOrder('D42'), streetOrder('D44')],
        people: {'a': 'Ahmed'},
      );
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('send-order:D44'));
      core
        ..refuse = _moved
        ..meanwhile = () =>
            core.orders = [streetOrder('D42'), _out('D44', rider: 'o')];
      await _tap(tester, _key('send-bar'));
      expect(find.text('Order D44 changed meanwhile.'), findsOneWidget);
      expect(find.text('Send 1 order with Ahmed'), findsOneWidget);
      await _tap(tester, _key('send-bar'));
      expect(core.sent.last, 'send:a:D42:null');
    });

    testWidgets('no answer keeps it all: the same tap sends the same thing', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [streetOrder('D42'), streetOrder('D44')],
        people: {'a': 'Ahmed'},
      )..refuse = _noAnswer;
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('send-order:D44'));
      await _tap(tester, _key('send-bar'));
      expect(find.text(coreWord('err.network')), findsOneWidget);
      await _tap(tester, _key('send-bar'));
      expect(core.sent, ['send:a:D42+D44:null', 'send:a:D42+D44:null']);
    });

    testWidgets('no answer, and they had left after all: it says so and goes', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [streetOrder('D42'), streetOrder('D44')],
        people: {'a': 'Ahmed'},
      )..refuse = _noAnswer;
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('send-bar'));
      expect(find.text(coreWord('err.network')), findsOneWidget);
      core.orders = [_out('D42'), streetOrder('D44')];
      ProviderScope.containerOf(
        tester.element(_key('send-sheet')),
      ).read(deliveryTickProvider.notifier).bump();
      await _settle(tester);
      expect(_key('send-sheet'), findsNothing);
      expect(_toast(tester), 'On the way with Ahmed');
      expect(core.sent, hasLength(1));
    });

    testWidgets('they left, the rows say so first, and then no answer comes: '
        'it says so and goes', (tester) async {
      final core =
          RidersCore(
              orders: [streetOrder('D42'), streetOrder('D44')],
              people: {'a': 'Ahmed'},
            )
            ..refuse = _noAnswer
            ..hold = Completer<void>();
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('send-bar'));
      core.orders = [_out('D42'), streetOrder('D44')];
      ProviderScope.containerOf(
        tester.element(_key('send-sheet')),
      ).read(deliveryTickProvider.notifier).bump();
      await _settle(tester);
      core.hold!.complete();
      await _settle(tester);
      expect(_key('send-sheet'), findsNothing);
      expect(_toast(tester), 'On the way with Ahmed');
    });

    testWidgets('two riders: nobody is picked, even with one of them out, and '
        'the bar says so', (tester) async {
      final core = RidersCore(
        orders: [streetOrder('D42'), _out('D40')],
        people: {'a': 'Ahmed', 'o': 'Omar'},
      );
      await _openSend(tester, core, 'D42');
      expect(find.text(coreWord('riders.pick_first')), findsOneWidget);
      await _tap(tester, _key('rider-tile:o'));
      await _tap(tester, _key('send-bar'));
      expect(core.sent, ['send:o:D42:null']);
    });

    testWidgets('New rider is added, picked, and stays on the list', (
      tester,
    ) async {
      final core = RidersCore(orders: [streetOrder('D42')]);
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('rider-tile:new'));
      await tester.enterText(_key('rider-name'), 'Karim');
      await tester.pump();
      await _tap(tester, find.text(coreWord('common.save')));
      expect(core.sent, ['add:Karim:null']);
      expect(_key('rider-tile:k'), findsOneWidget);
      expect(find.text('Send 1 order with Karim'), findsOneWidget);
    });

    testWidgets('a long press on a tile edits the rider; Stop asks first', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [streetOrder('D42')],
        people: {'a': 'Ahmed'},
      );
      await _openSend(tester, core, 'D42');
      await tester.longPress(_key('rider-tile:a'));
      await _settle(tester);
      await _tap(tester, find.text('Stop Ahmed'));
      expect(core.sent, isEmpty);
      await _tap(tester, find.text('Stop Ahmed').last);
      expect(core.sent, ['stop:a']);
      expect(_key('rider-tile:a'), findsNothing);
      expect(find.text(coreWord('riders.pick_first')), findsOneWidget);
    });

    testWidgets('without a rider: the tapped order alone takes the old step', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [streetOrder('D42'), streetOrder('D43')],
        people: {'a': 'Ahmed'},
      );
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('send-order:D43'));
      await _tap(tester, _key('send-without'));
      expect(core.sent, ['status:D42:out_for_delivery:ready']);
    });
  });

  group('take cash', () {
    testWidgets('everything is filled in as said: one tap takes what is due, '
        'opens the drawer and closes', (tester) async {
      final core = RidersCore(
        orders: [
          _out('D42'),
          _out('D43', total: 20000, hint: 'InstaPay'),
        ],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      expect(
        find.textContaining(coreWord('riders.check_arrived')),
        findsOneWidget,
      );
      await _tap(tester, _key('take-cash'));
      expect(core.sent, [
        'take:a:32000/32000:null:D42/delivered/Cash,D43/delivered/InstaPay',
        'drawer',
      ]);
      expect(_toast(tester), 'EGP 320.00 from Ahmed');
      expect(_key('rider-pane:a'), findsNothing);
    });

    testWidgets('a row says how it was paid, a part in cash, or that it came '
        'back; the bar follows', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43'), _out('D44')],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      // Half by InstaPay.
      await _tap(tester, _key('count-row:D42'));
      await _tap(tester, _key('count-method:InstaPay'));
      await tester.enterText(
        find.descendant(
          of: _key('part-cash'),
          matching: find.byType(EditableText),
        ),
        '160',
      );
      await _tap(tester, find.text(coreWord('common.done')));
      await _tap(tester, _key('count-row:D43'));
      await _tap(tester, _key('count-outcome:back'));
      await _tap(tester, _key('count-row:D44'));
      await _tap(tester, _key('count-outcome:still_out'));
      await _tap(tester, _key('take-cash'));
      expect(
        core.sent.first,
        'take:a:16000/16000:null:'
        'D42/delivered/InstaPay/16000,D43/back,D44/still_out',
      );
    });

    testWidgets('what was marked waits for the teller who had to leave, a few '
        'minutes', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43')],
        people: {'a': 'Ahmed'},
      );
      var now = DateTime(2026, 12, 24, 20);
      await _openPane(tester, core, 'a', clock: () => now);
      Finder cameBack() => find.descendant(
        of: _key('count-row:D43'),
        matching: find.text(coreWord('riders.back')),
      );
      Future<void> comeBackIn(Duration later) async {
        MadarSheet.close<void>(tester.element(find.byType(RiderPane)));
        await _settle(tester);
        expect(find.byType(RiderPane), findsNothing);
        now = now.add(later);
        await _tap(tester, find.text('open'));
      }

      await _tap(tester, _key('count-row:D43'));
      await _tap(tester, _key('count-outcome:back'));
      await comeBackIn(const Duration(minutes: 4));
      expect(cameBack(), findsOneWidget);
      await comeBackIn(const Duration(minutes: 11));
      expect(cameBack(), findsNothing, reason: 'the next time they come in');

      // Once taken it is over: the next count starts from what is said.
      await _tap(tester, _key('count-row:D43'));
      await _tap(tester, _key('count-outcome:back'));
      await _tap(tester, _key('take-cash'));
      core.orders = [_out('D43')];
      await _tap(tester, find.text('open'));
      expect(cameBack(), findsNothing);
    });

    testWidgets('less than due asks whose it is before it takes it', (
      tester,
    ) async {
      final core = RidersCore(orders: [_out('D42')], people: {'a': 'Ahmed'});
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('different-amount'));
      await tester.enterText(
        find.descendant(
          of: _key('count-amount'),
          matching: find.byType(EditableText),
        ),
        '300',
      );
      await _settle(tester);
      // Over the two reasons, and on the bar that waits for one.
      expect(find.text('Short by EGP 20.00'), findsNWidgets(2));
      await _tap(tester, _key('take-cash'));
      expect(core.sent, isEmpty);
      await _tap(tester, find.text(coreWord('riders.pay')));
      await _tap(tester, _key('take-cash'));
      expect(core.sent.first, 'take:a:30000/32000:pay:D42/delivered/Cash');
    });

    testWidgets('more than due is never taken: it asks if one paid cash, else '
        'says what to give back', (tester) async {
      final core = RidersCore(
        orders: [
          _out('D42'),
          _out('D43', total: 20000, hint: 'InstaPay'),
        ],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('different-amount'));
      Future<void> type(String s) async {
        await tester.enterText(
          find.descendant(
            of: _key('count-amount'),
            matching: find.byType(EditableText),
          ),
          s,
        );
        await _settle(tester);
      }

      await type('520');
      expect(find.textContaining('Did one of these pay cash?'), findsOneWidget);
      await _tap(tester, _key('paid-cash:D43'));
      await type('530');
      expect(find.text('Give back EGP 10.00'), findsOneWidget);
      await _tap(tester, _key('take-cash'));
      expect(
        core.sent.first,
        'take:a:52000/52000:null:D42/delivered/Cash,D43/delivered/Cash',
      );
    });

    testWidgets('it opens as they said at the doors: both words where they '
        'differ, why one comes back, and when', (tester) async {
      final core =
          RidersCore(
              orders: [_out('D42'), _out('D43'), _out('D44')],
              people: {'a': 'Ahmed'},
            )
            ..doors.addAll(const {
              'D42': DoorWord.delivered(method: 'InstaPay', cash: 16000),
              'D43': DoorWord.notDelivered('no_answer'),
              'D44': DoorWord.delivered(method: 'Cash'),
            });
      await _openPane(tester, core, 'a');
      Finder row(String id, String words) =>
          _within('count-row:$id', find.text(words));
      expect(
        row(
          'D42',
          _detail([
            'Part in cash EGP 160.00',
            'Customer said Cash',
            'Ahmed said InstaPay',
            '07:25\u00A0PM',
          ]),
        ),
        findsOneWidget,
      );
      // On their word alone: the bag may still be on the road.
      expect(row('D43', coreWord('riders.not_delivered')), findsOneWidget);
      expect(
        row('D43', _detail(['Ahmed said nobody answered', '07:25\u00A0PM'])),
        findsOne,
      );
      expect(row('D44', _detail(['Delivered 07:25\u00A0PM'])), findsOneWidget);
      await _tap(tester, _key('take-cash'));
      expect(
        core.sent.first,
        'take:a:48000/48000:null:'
        'D42/delivered/InstaPay/16000,D43/back,D44/delivered/Cash',
      );
    });

    testWidgets('what is said while the pane is open draws the rows nobody '
        'tapped, and the teller keeps theirs', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43'), _out('D44')],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('count-row:D42'));
      await _tap(tester, _key('count-outcome:back'));
      core.doors.addAll(const {
        'D42': DoorWord.delivered(method: 'Cash'),
        'D43': DoorWord.delivered(method: 'InstaPay'),
      });
      await _ordersMoved(tester);
      expect(
        _within(
          'count-row:D42',
          find.text(_detail(['Ahmed said Cash', '07:25\u00A0PM'])),
        ),
        findsOneWidget,
      );
      expect(
        _within('count-row:D42', find.text(coreWord('riders.back'))),
        findsOneWidget,
      );
      await _tap(tester, _key('close-orders'));
      expect(
        core.sent.single,
        'take:a:0/0:null:D42/back,D43/delivered/InstaPay,D44/still_out',
      );
    });

    testWidgets("the order's sheet has both words, and the customer's number "
        'to ring', (tester) async {
      final core = RidersCore(orders: [_out('D42')], people: {'a': 'Ahmed'})
        ..doors['D42'] = const DoorWord.notDelivered('wrong_address');
      final rung = <Uri>[];
      await _openPane(tester, core, 'a', opens: (uri) async => rung.add(uri));
      await _tap(tester, _key('count-row:D42'));
      expect(find.text('Customer said Cash'), findsOneWidget);
      expect(find.text('Ahmed said the address is wrong'), findsOneWidget);
      await _tap(tester, _key('customer-call'));
      expect(rung.single, Uri(scheme: 'tel', path: '0100 123 4567'));
    });

    testWidgets('more cash than is due may be of an order taken to be on the '
        'road: it is asked about, not given back', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43')],
        people: {'a': 'Ahmed'},
      )..doors['D42'] = const DoorWord.delivered(method: 'Cash');
      await _openPane(tester, core, 'a');
      expect(
        _within('count-row:D43', find.text(coreWord('riders.still_out'))),
        findsOneWidget,
      );
      await _tap(tester, _key('different-amount'));
      await _type(tester, 'count-amount', '640');
      expect(find.textContaining('Give back'), findsNothing);
      await _tap(tester, _key('paid-cash:D43'));
      await _tap(tester, _key('take-cash'));
      expect(
        core.sent.first,
        'take:a:64000/64000:null:D42/delivered/Cash,D43/delivered/Cash',
      );
    });

    testWidgets('no cash due closes the orders; only returns are put back, '
        'and no drawer opens', (tester) async {
      final core = RidersCore(
        orders: [_out('D42', prepaid: 'InstaPay')],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      expect(find.text(coreWord('riders.close_orders')), findsOneWidget);
      final paid = find.text(coreWord('phone_order.already_paid'));
      expect(paid, findsOneWidget);
      // The transfer never came, and the rider collected it.
      await _tap(tester, _key('count-row:D42'));
      await _tap(tester, _key('count-method:Cash'));
      expect(paid, findsNothing);
      expect(_key('take-cash'), findsOneWidget);
      await _tap(tester, _key('count-row:D42'));
      await _tap(tester, _key('count-outcome:back'));
      await _tap(tester, find.text('Put back 1 order'));
      expect(core.sent, ['take:a:0/0:null:D42/back']);
    });

    testWidgets('no cash was due and they brought some: the same question', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [_out('D42', hint: 'InstaPay')],
        people: {'a': 'Ahmed'},
      );
      await _openPane(tester, core, 'a');
      expect(_key('take-cash'), findsNothing);
      await _tap(tester, _key('different-amount'));
      await tester.enterText(
        find.descendant(
          of: _key('count-amount'),
          matching: find.byType(EditableText),
        ),
        '320',
      );
      await _settle(tester);
      await _tap(tester, _key('paid-cash:D42'));
      await _tap(tester, _key('take-cash'));
      expect(core.sent.first, 'take:a:32000/32000:null:D42/delivered/Cash');
    });

    testWidgets('booked after all: what was typed is let go, and nothing is '
        'given back', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43')],
        people: {'a': 'Ahmed'},
      )..refuse = _noAnswer;
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('count-row:D43'));
      await _tap(tester, _key('count-outcome:still_out'));
      await _tap(tester, _key('different-amount'));
      await tester.enterText(
        find.descendant(
          of: _key('count-amount'),
          matching: find.byType(EditableText),
        ),
        '300',
      );
      await _settle(tester);
      await _tap(tester, find.text(coreWord('riders.pay')));
      await _tap(tester, _key('take-cash'));
      expect(find.text(coreWord('err.money_unsure')), findsOneWidget);

      core
        ..orders = [_out('D43')]
        ..unsaved = null
        ..booked = const RiderTakenView(
          riderName: 'Ahmed',
          takenMinor: 30000,
          shortMinor: 2000,
          warnings: [],
        );
      ProviderScope.containerOf(
        tester.element(find.byType(RiderPane)),
      ).read(deliveryTickProvider.notifier).bump();
      await _settle(tester);
      // What the lost answer would have said, and the drawer for the cash.
      expect(_toast(tester), 'EGP 300.00 from Ahmed');
      expect(core.sent.last, 'drawer');
      expect(find.textContaining('Give back'), findsNothing);
      expect(find.text(coreWord('err.money_unsure')), findsNothing);
      expect(find.textContaining('EGP 320.00'), findsWidgets);
    });

    testWidgets('a count kept since the last time opens ready: short by what, '
        'and one tap on whose it is', (tester) async {
      final core = RidersCore(orders: [_out('D42')], people: {'a': 'Ahmed'})
        ..unsaved = 'a'
        ..kept = (
          lines: const [
            CountLine(orderId: 'D42', outcome: 'delivered', method: 'Cash'),
          ],
          counted: 30000,
        );
      await _openPane(tester, core, 'a');
      expect(find.text('Short by EGP 20.00'), findsNWidgets(2));
      expect(find.text('300'), findsOneWidget);
      await _tap(tester, find.text(coreWord('riders.owes')));
      await _tap(tester, _key('take-cash'));
      expect(core.sent.first, 'take:a:30000/32000:owes:D42/delivered/Cash');
    });

    testWidgets('a kept count that is refused keeps what the teller said', (
      tester,
    ) async {
      final core =
          RidersCore(
              orders: [_out('D42'), _out('D43'), _out('D44')],
              people: {'a': 'Ahmed'},
            )
            ..unsaved = 'a'
            ..kept = (
              lines: const [
                CountLine(
                  orderId: 'D42',
                  outcome: 'delivered',
                  method: 'InstaPay',
                  cashMinor: 16000,
                ),
                CountLine(orderId: 'D43', outcome: 'back'),
                CountLine(orderId: 'D44', outcome: 'delivered', method: 'Cash'),
              ],
              counted: 48000,
            );
      await _openPane(tester, core, 'a');
      core
        ..refuse = _moved
        ..meanwhile = () => core.orders = [_out('D42'), _out('D43')];
      await _tap(tester, _key('take-cash'));
      expect(find.text('Order D44 changed meanwhile.'), findsOneWidget);
      await _tap(tester, _key('take-cash'));
      expect(
        core.sent[1],
        'take:a:16000/16000:null:D42/delivered/InstaPay/16000,D43/back',
      );
    });

    testWidgets('refused with nothing left to count: the pane goes, and the '
        'toast says nothing was taken', (tester) async {
      final core = RidersCore(orders: [_out('D44')], people: {'a': 'Ahmed'});
      await _openPane(tester, core, 'a');
      core
        ..refuse = _moved
        ..meanwhile = () {
          core.orders = [streetOrder('D44')];
          ProviderScope.containerOf(
            tester.element(find.byType(RiderPane)),
          ).read(deliveryTickProvider.notifier).bump();
        };
      await _tap(tester, _key('take-cash'));
      expect(_key('rider-pane:a'), findsNothing);
      expect(_toast(tester), 'Order D44 changed meanwhile.');
      expect(core.sent, hasLength(1), reason: 'the drawer stayed shut');
    });

    testWidgets('booked, the rows close the pane, and then no answer comes: '
        'it says what was taken, and the drawer opens', (tester) async {
      final core = RidersCore(orders: [_out('D42')], people: {'a': 'Ahmed'})
        ..refuse = _noAnswer
        ..hold = Completer<void>();
      await _openPane(tester, core, 'a');
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(RiderPane)),
      );
      await _tap(tester, _key('take-cash'));
      core
        ..orders = []
        ..unsaved = null
        ..booked = const RiderTakenView(
          riderName: 'Ahmed',
          takenMinor: 32000,
          shortMinor: 0,
          warnings: [],
        );
      scope.read(deliveryTickProvider.notifier).bump();
      await _settle(tester);
      expect(_key('rider-pane:a'), findsNothing);
      core.hold!.complete();
      await _settle(tester);
      expect(_toast(tester), 'EGP 320.00 from Ahmed');
      expect(core.sent.last, 'drawer');
    });

    testWidgets(
      'booked without an answer, with another bag still out: it ends as '
      'an answered one does',
      (tester) async {
        final core =
            RidersCore(
                orders: [_out('D42'), _out('D43')],
                people: {'a': 'Ahmed'},
              )
              ..refuse = _noAnswer
              ..hold = Completer<void>();
        await _openPane(tester, core, 'a');
        await _tap(tester, _key('count-row:D43'));
        await _tap(tester, _key('count-outcome:still_out'));
        await _tap(tester, _key('take-cash'));
        core
          ..orders = [_out('D43')]
          ..unsaved = null
          ..booked = const RiderTakenView(
            riderName: 'Ahmed',
            takenMinor: 32000,
            shortMinor: 0,
            warnings: [],
          );
        ProviderScope.containerOf(
          tester.element(find.byType(RiderPane)),
        ).read(deliveryTickProvider.notifier).bump();
        await _settle(tester);
        core.hold!.complete();
        await _settle(tester);
        expect(_key('rider-pane:a'), findsNothing);
        expect(_toast(tester), 'EGP 320.00 from Ahmed');
        expect(core.sent.last, 'drawer');
      },
    );

    testWidgets('no answer keeps every line for the same tap', (tester) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43')],
        people: {'a': 'Ahmed'},
      )..refuse = _noAnswer;
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('count-row:D43'));
      await _tap(tester, _key('count-outcome:back'));
      await _tap(tester, _key('take-cash'));
      expect(find.text(coreWord('err.money_unsure')), findsOneWidget);
      await _tap(tester, _key('take-cash'));
      final takes = core.sent.where((s) => s.startsWith('take')).toList();
      expect(takes, hasLength(2));
      expect(takes.first, takes.last);
    });

    testWidgets('no till open: the bar is off and says why', (tester) async {
      final core = RidersCore(
        orders: [_out('D42')],
        people: {'a': 'Ahmed'},
        tillOpen: false,
      );
      await _openPane(tester, core, 'a');
      expect(find.text(coreWord('queue.need_shift')), findsOneWidget);
      await _tap(tester, _key('take-cash'));
      expect(core.sent, isEmpty);
    });

    testWidgets('change rider names whom the bags are taken from', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [_out('D42'), _out('D43'), streetOrder('D50')],
        people: {'a': 'Ahmed', 'o': 'Omar'},
      );
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:change'));
      // Theirs, not the ones in the shop; and not a tile of their own.
      expect(_key('send-order:D50'), findsNothing);
      expect(_key('rider-tile:a'), findsNothing);
      await _tap(tester, _key('send-order:D43'));
      await _tap(tester, _key('send-bar'));
      expect(core.sent, ['send:o:D42:a']);
    });

    testWidgets("what they said they handed over is in nobody's bag: another "
        'rider is not sent with it', (tester) async {
      final core =
          RidersCore(
              orders: [_out('D42'), _out('D43'), _out('D44')],
              people: {'a': 'Ahmed', 'o': 'Omar'},
            )
            ..doors.addAll(const {
              'D42': DoorWord.delivered(method: 'Cash'),
              'D43': DoorWord.notDelivered('no_answer'),
            });
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:change'));
      expect(_key('send-order:D42'), findsNothing);
      await _tap(tester, _key('send-bar'));
      expect(core.sent, ['send:o:D43+D44:a']);

      // The bag is empty now, though its order still waits for the count.
      await _ordersMoved(tester);
      await _tap(tester, _key('rider-more'));
      expect(_key('rider-act:code'), findsOneWidget);
      expect(_key('rider-act:change'), findsNothing);
    });

    testWidgets('the code for their phone, and why there is none', (
      tester,
    ) async {
      final core = RidersCore(orders: [_out('D42')], people: {'a': 'Ahmed'});
      await _openPane(tester, core, 'a');
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:code'));
      expect(_key('rider-code'), findsOneWidget);
      await _tap(tester, find.text(coreWord('common.close')));

      core.refuse = MadarError.server(
        status: 409,
        code: 'RIDER_PAGE_OFF',
        detail: coreWord('err.rider_page_off'),
      );
      await _tap(tester, _key('rider-more'));
      await _tap(tester, _key('rider-act:code'));
      expect(_key('rider-code'), findsNothing);
      expect(find.text(coreWord('err.rider_page_off')), findsOneWidget);
    });
  });

  group('their phone', () {
    /// The strip alone: a rider's chip opens their form when nothing is out.
    Future<void> openForm(WidgetTester tester, RidersCore core) async {
      await _pump(
        tester,
        core,
        home: (_) =>
            const Align(alignment: Alignment.topLeft, child: RidersStrip()),
      );
      await _tap(tester, _key('rider-chip:a'));
      expect(_key('rider-form'), findsOneWidget);
    }

    testWidgets('one with nothing out is connected from their form; the code '
        'goes by itself, and Disconnect asks first', (tester) async {
      final core = RidersCore(orders: [], people: {'a': 'Ahmed'})
        ..phones = {'a': false};
      await openForm(tester, core);
      expect(_key('rider-disconnect'), findsNothing);
      await _tap(tester, _key('rider-connect'));
      expect(_key('rider-code'), findsOneWidget);
      expect(find.textContaining('Tayar'), findsOneWidget);
      // Something else on the list moved: the code stays for the phone.
      await _listMoved(tester);
      expect(_key('rider-code'), findsOneWidget);

      core.phones = {'a': true};
      await _listMoved(tester);
      expect(_key('rider-code'), findsNothing);
      expect(_toast(tester), "Ahmed's phone is connected");
      expect(_key('rider-connect'), findsNothing);

      await _tap(tester, _key('rider-disconnect'));
      expect(core.sent, ['link:a']);
      await _tap(tester, find.text(coreWord('riders.disconnect')).last);
      expect(core.sent, ['link:a', 'disconnect:a']);
      expect(_key('rider-connect'), findsOneWidget);
    });

    testWidgets('a refusal is said on the form, and the phone is still there', (
      tester,
    ) async {
      final core = RidersCore(orders: [], people: {'a': 'Ahmed'})
        ..phones = {'a': true}
        ..refuse = _noAnswer;
      await openForm(tester, core);
      await _tap(tester, _key('rider-disconnect'));
      await _tap(tester, find.text(coreWord('riders.disconnect')).last);
      expect(find.text(coreWord('err.network')), findsOneWidget);
      expect(_key('rider-disconnect'), findsOneWidget);
    });

    testWidgets('sent with one whose phone is not connected: the toast has '
        'the code, after the sheet is gone', (tester) async {
      final core = RidersCore(
        orders: [streetOrder('D42')],
        people: {'a': 'Ahmed'},
      )..phones = {'a': false};
      await _openSend(tester, core, 'D42');
      expect(_key('rider-connect'), findsNothing, reason: 'not on every send');
      await _tap(tester, _key('send-bar'));
      expect(_key('send-sheet'), findsNothing);
      final toast = _scope(tester).read(appToastProvider)!;
      expect(toast.text, 'On the way with Ahmed');
      expect(toast.actionLabel, 'Connect their phone');
      _scope(tester).read(appToastProvider.notifier).runAction();
      await _settle(tester);
      expect(_key('rider-code'), findsOneWidget);
    });

    testWidgets('no offer to one who is connected, nor from a server that '
        'connects none', (tester) async {
      for (final phones in [
        {'a': true},
        <String, bool>{},
      ]) {
        final core = RidersCore(
          orders: [streetOrder('D42')],
          people: {'a': 'Ahmed'},
        )..phones = phones;
        await _openSend(tester, core, 'D42');
        await _tap(tester, _key('send-bar'));
        expect(_toast(tester), 'On the way with Ahmed');
        expect(_scope(tester).read(appToastProvider)!.actionLabel, isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a new rider is connected from the sheet they were added in', (
      tester,
    ) async {
      final core = RidersCore(
        orders: [streetOrder('D42')],
        people: {'a': 'Ahmed'},
      )..phones = {'a': false};
      await _openSend(tester, core, 'D42');
      await _tap(tester, _key('rider-tile:new'));
      await tester.enterText(_key('rider-name'), 'Karim');
      await tester.pump();
      await _tap(tester, find.text(coreWord('common.save')));
      await _tap(tester, _key('rider-connect'));
      expect(core.sent.last, 'link:k');
      await _tap(tester, find.text(coreWord('common.close')));
      // Another rider is picked: nothing about phones.
      await _tap(tester, _key('rider-tile:a'));
      expect(_key('rider-connect'), findsNothing);
    });
  });
}
