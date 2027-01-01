// The card of a bill's payment that waits to be sent says "booked" only once
// THIS payment is: a bill's sale may be one that another payment made, and
// then this money is to be given back.

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _bill = 'b7';

class _Bridge implements MadarBridge {
  /// This payment's row in the queue: its status, or null once it is booked.
  String? own = 'pending';
  bool second = false;

  /// What the core says of a bill that was paid twice.
  String? tooMuch;

  /// The bill's sale as this till has it; null: not here.
  ReceiptView? sale = _sale;

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => 'teller');
    if (can != null) return can;
    return switch (i.memberName) {
      #tr => coreWord(i.namedArguments[#key] as String),
      #isRtl => false,
      #hubSaleWarning => tooMuch,
      #locale => 'en',
      #orderReceiptView => switch (sale) {
        final sale? => Future.value(sale),
        _ => Future<ReceiptView>.error(
          const MadarError.offline(detail: 'not here'),
        ),
      },
      #listOutbox => Future.value([
        if (own != null)
          OutboxItemView(
            blocked: false,
            id: '$_bill:settle',
            opType: 'settle_open_ticket',
            status: own!,
            attempts: 1,
            eventAt: '2026-12-30T01:00:00Z',
          ),
      ]),
      #paidTwice => [
        if (second)
          const PaidTwiceView(
            id: '$_bill:settle',
            tillId: 't',
            certain: true,
            amountMinor: 15000,
            cashMinor: 0,
            words: 'Give it back',
            short: '',
            who: '',
          ),
      ],
      _ => null,
    };
  }
}

const _sale = ReceiptView(
  deals: [],
  payments: [],
  localOrderId: 'o-3',
  orderNumber: 3,
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 15000,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 15000,
  tipMinor: 0,
  amountTenderedMinor: 15000,
  changeMinor: 0,
  isCash: true,
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-12-30T01:00:00Z',
  displayNumber: '3',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0,
);

Future<(_Bridge, ProviderContainer)> _card(
  WidgetTester tester,
  _Bridge bridge,
) async {
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: const Scaffold(body: SizedBox.expand(key: Key('home'))),
      ),
    ),
  );
  unawaited(
    showDoneCard(
      tester.element(find.byKey(const Key('home'))),
      const ChargeOutcome(
        target: ChargeTarget.cart(),
        queued: true,
        amountMinor: 15000,
        methodLabel: 'Card',
        isCash: false,
        currency: 'EGP',
        createdAt: '2026-12-30T01:00:00Z',
        orderKey: _bill,
        tableId: 't9',
        tableLabel: 'T9',
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return (bridge, c);
}

void main() {
  testWidgets('a bill that was paid twice says so, and the card waits', (
    tester,
  ) async {
    await _card(tester, _Bridge()..tooMuch = 'The guest paid too much');
    expect(find.text('The guest paid too much'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(DoneCard), findsOneWidget);
  });

  testWidgets('answered before the card was up: no card, and no "will send"', (
    tester,
  ) async {
    await _card(
      tester,
      _Bridge()
        ..own = 'dead'
        ..second = true,
    );
    expect(find.byType(DoneCard), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the other sale is not on this till: the card goes too', (
    tester,
  ) async {
    final (bridge, c) = await _card(tester, _Bridge()..sale = null);
    expect(find.byType(DoneCard), findsOneWidget);
    bridge
      ..own = 'dead'
      ..second = true;
    c.read(syncTickProvider.notifier).bump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(DoneCard), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  for (final second in [false, true]) {
    testWidgets(
      second
          ? 'the sale is another payment: the card goes, with no tick'
          : 'its own answer is still out: queued until it is booked',
      (tester) async {
        final (bridge, c) = await _card(tester, _Bridge());
        Future<void> tick() async {
          c.read(syncTickProvider.notifier).bump();
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }

        final booked = find.textContaining('#3', findRichText: true);
        final queued = find.textContaining(
          coreWord('charge.will_send'),
          findRichText: true,
        );
        // The other payment's sale is on this till already.
        await tick();
        expect(queued, findsOneWidget);
        expect(booked, findsNothing);

        bridge
          ..own = second ? 'dead' : null
          ..second = second;
        await tick();
        expect(queued, findsNothing);
        expect(booked, second ? findsNothing : findsOneWidget);
        expect(find.byType(DoneCard), second ? findsNothing : findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      },
    );
  }
}
