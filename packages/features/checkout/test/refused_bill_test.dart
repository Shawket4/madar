// A bill the server refused, on the way to Charge: sent again first, the reason
// said before any money, and always a way on. And every other bill: not one
// word asked about it.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'charge_fake.dart';

const _why = 'This table has a bill already';

TicketView _bill({
  bool whole = true,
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
  refused: RefusedBillView(reason: _why, whole: whole, paid: paid),
);

/// `--dart-define=MADAR_SHOTS=<dir>` writes each scene there.
const _shots = String.fromEnvironment('MADAR_SHOTS');

class _Server extends ChargeFake {
  _Server(this.bill, {this.arabic = false});

  final bool arabic;

  TicketView bill;

  /// It still says no.
  bool no = true;

  /// No answer: the send waits.
  bool offline = false;

  /// The till has the bill's payment.
  bool paid = false;
  final List<String> asked = [];

  /// "Take the payment anyway": said, and over.
  final List<String> words = [];

  TicketFiredView _answer(String what) {
    asked.add(what);
    if (!no) bill = chargeTicket;
    return TicketFiredView(
      ticketId: bill.id,
      queuedOffline: offline,
      refused: no,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr:
        return coreWord(a[#key] as String, arabic: arabic);
      case #isRtl:
        return arabic;
      case #locale:
        return arabic ? 'ar' : 'en';
      case #billPaidKey:
        return paid ? 'bill.already_paid_waits' : '';
      case #getTicket:
        return Future<TicketView>.value(bill);
      case #takeRefusedAnyway:
        words.add('take');
        return null;
      case #chargeOver:
        words.add('over');
        return null;
      case #recordRefusedPayment:
        asked.add('record');
        return Future<String?>.value('ord-1');
      case #sendBillAgain:
        return Future<TicketFiredView>.value(_answer('again'));
      case #refusedBillTable:
        no = false;
        return Future<TicketFiredView>.value(_answer('table ${a[#tableId]}'));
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

    expect(find.text(coreWord('bill.take_anyway_way')), findsOneWidget);

    // Sent by a press in here: the cashier taps Charge again.
    bridge.no = false;
    await _tap(tester, 'refused.send');
    expect(_key('refused.bill'), findsNothing);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  testWidgets('another table, or none', (tester) async {
    for (final to in ['t2', null]) {
      final bridge = _Server(_bill());
      await _charge(tester, bridge, pickTable: (_) async => 't2');
      await _tap(tester, to == null ? 'refused.noTable' : 'refused.table');
      expect(bridge.asked, ['again', 'table $to']);
      expect(_key('refused.bill'), findsNothing);
      expect(find.byType(ChargeSheet), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('paid already: it waits for the bill and is not taken again', (
    tester,
  ) async {
    final bridge = _Server(_bill(paid: true))..paid = true;
    await _charge(tester, bridge);
    expect(find.text(coreWord('bill.already_paid_waits')), findsOneWidget);
    expect(find.text(coreWord('bill.record_payment_way')), findsOneWidget);
    expect(bridge.asked, isEmpty);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  for (final (name, press, asked, offline) in [
    ('sent again and accepted', 'refused.send', 'again', false),
    ('sent again offline', 'refused.send', 'again', true),
    ('another table', 'refused.table', 'table t2', false),
    ('without a table', 'refused.noTable', 'table null', false),
  ]) {
    testWidgets('paid already, $name: not asked for again', (tester) async {
      final bridge = _Server(_bill(paid: true))..paid = true;
      await _charge(tester, bridge, pickTable: (_) async => 't2');
      bridge
        ..no = false
        ..offline = offline;
      await _tap(tester, press);
      expect(bridge.asked, [asked]);
      expect(_key('refused.bill'), findsNothing);
      expect(find.byType(ChargeSheet), findsNothing);
      expect(bridge.settleCalls, 0);
    });
  }

  testWidgets('paid while it was being sent: not asked for', (tester) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge, bill: _bill());
    bridge
      ..no = false
      ..paid = true;
    await _tap(tester, 'refused.send');
    expect(_key('refused.bill'), findsNothing);
    expect(find.byType(ChargeSheet), findsNothing);
  });

  testWidgets('not paid, sent again offline: on to Charge', (tester) async {
    final bridge = _Server(_bill())
      ..no = false
      ..offline = true;
    await _charge(tester, bridge);
    expect(bridge.asked, ['again']);
    expect(find.byType(ChargeSheet), findsOneWidget);
  });

  testWidgets('a round of it: no table is asked for', (tester) async {
    await _charge(tester, _Server(_bill(whole: false)));
    expect(_key('refused.noTable'), findsNothing);
    expect(find.text(coreWord('bill.take_round_way')), findsOneWidget);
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
    bridge.no = false;
    await tester.ensureVisible(_key('refused.send'));
    await _tap(tester, 'refused.send');
    expect(bridge.asked, ['again']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(_key('refused.bill'), findsNothing);
  });

  testWidgets('the guest pays all the same: the word, then Charge, then it is '
      'over', (tester) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge);
    expect(bridge.words, isEmpty);
    await _tap(tester, 'refused.take');
    expect(bridge.words, ['take']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    await tester.tap(find.text('Card').first);
    await settleCharge(tester);
    await tester.tap(find.byType(MadarMoneyBar));
    await settleCharge(tester);
    expect(bridge.settleCalls, 1);
    expect(bridge.words, ['take'], reason: 'it counts while Charge is up');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Charge closed without paying: the word is over', (tester) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge);
    await _tap(tester, 'refused.take');
    Navigator.of(tester.element(find.byType(ChargeSheet))).pop();
    await settleCharge(tester);
    expect(bridge.words, ['take', 'over']);
  });

  testWidgets('refused while Charge is up: taken anyway, in the same sheet', (
    tester,
  ) async {
    final bridge = _Server(_bill());
    await _charge(tester, bridge, bill: chargeTicket);
    await tester.tap(find.text('Card').first);
    await settleCharge(tester);
    await tester.tap(find.byType(MadarMoneyBar));
    await settleCharge(tester);
    bridge.settleGate.completeError(
      const MadarError.validation(field: 'bill_refused', detail: _why),
    );
    await settleCharge(tester);
    await tester.ensureVisible(_key('refused.take'));
    await _tap(tester, 'refused.take');
    expect(bridge.words, ['take']);
    expect(find.byType(ChargeSheet), findsOneWidget);
    expect(_key('refused.bill'), findsNothing);
  });

  testWidgets('paid already: its payment is recorded, nothing is taken', (
    tester,
  ) async {
    final bridge = _Server(_bill(paid: true))..paid = true;
    await _charge(tester, bridge);
    expect(_key('refused.take'), findsNothing);
    await _tap(tester, 'refused.record');
    expect(bridge.asked, ['record']);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(bridge.settleCalls, 0);
  });

  // T2: a second charge that slipped past the question.
  testWidgets('paid when the payment is written: Charge goes, and it says to '
      'give the money back', (tester) async {
    final bridge = _Server(chargeTicket);
    await _charge(tester, bridge);
    await tester.tap(find.text('Card').first);
    await settleCharge(tester);
    await tester.tap(find.byType(MadarMoneyBar));
    await settleCharge(tester);
    bridge.settleGate.completeError(
      const MadarError.validation(field: 'bill_paid', detail: 'Already paid'),
    );
    await settleCharge(tester);
    expect(find.byType(ChargeSheet), findsNothing);
    expect(find.text(coreWord('bill.paid_give_back')), findsOneWidget);
    await _tap(tester, 'paid.already.ok');
    expect(_key('paid.already'), findsNothing);
  });

  // Every sheet of a refused bill, read on a phone and a tablet both ways.
  group('pictures', () {
    setUpAll(_loadFonts);
    for (final (device, size) in const [
      ('phone', Size(390, 844)),
      ('small-phone', Size(360, 640)),
      ('tablet', Size(1194, 834)),
      ('small-tablet', Size(1024, 768)),
    ]) {
      for (final arabic in [false, true]) {
        for (final scene in ['asked', 'paid', 'in-charge', 'give-back']) {
          final tag = 'refused-$scene-$device-${arabic ? 'ar' : 'en'}';
          testWidgets(tag, (tester) async {
            final bridge = _Server(
              _bill(paid: scene == 'paid'),
              arabic: arabic,
            )..paid = scene == 'paid';
            await mountCharge(
              tester,
              bridge,
              direction: arabic ? TextDirection.rtl : TextDirection.ltr,
            );
            tester.view.physicalSize = size;
            await tester.pump();
            final fresh = scene == 'in-charge' || scene == 'give-back';
            unawaited(
              showCharge(
                tester.element(find.byType(ChargeHost)),
                ChargeTarget.bill(
                  fresh ? chargeTicket : bridge.bill,
                  tableLabel: 'T5',
                ),
                pickTable: (_) async => null,
              ),
            );
            await settleCharge(tester);
            if (fresh) {
              await tester.tap(find.text('Card').first);
              await settleCharge(tester);
              await tester.tap(find.byType(MadarMoneyBar));
              await settleCharge(tester);
              bridge.settleGate.completeError(
                MadarError.validation(
                  field: scene == 'in-charge' ? 'bill_refused' : 'bill_paid',
                  detail: _why,
                ),
              );
              await settleCharge(tester);
            }
            await settleCharge(tester);
            expect(tester.takeException(), isNull);
            await _save(tester, tag);
            await tester.pumpWidget(const SizedBox());
          });
        }
      }
    }
  });
}

Future<void> _loadFonts() async {
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  if (_shots.isEmpty) return;
  // The whole window: the sheets sit above every page.
  final window = tester.binding.renderViews.first;
  // Pictures only.
  // ignore: invalid_use_of_protected_member
  final layer = window.layer! as OffsetLayer;
  await tester.runAsync(() async {
    final image = await layer.toImage(
      Offset.zero & tester.view.physicalSize,
      pixelRatio: 2,
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
