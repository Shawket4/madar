// A reward that covers one of two drinks with a paid extra: the line shows its
// total only, and says what was free (as render.rs prints it).
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/src/receipt_paper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

class _Bridge implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #tr => coreWord(i.namedArguments[#key] as String),
    #formatTime => '10 Sep 2026 · 19:45',
    #receiptFooter => '',
    #isRtl => false,
    #locale => 'en',
    #deviceConfig => const DeviceConfigView(
      reconfiguring: false,
      configured: true,
      receiptStub: false,
      receiptGetMadar: false,
    ),
    #entitlements => const EntitlementsView(
      plan: 'paid',
      features: [],
      realtime: true,
      tillInactive: false,
    ),
    _ => null,
  };
}

/// Two lattes at 60.00, each with oat milk at 15.00: 150.00 for the line, as the
/// core hands it over (checkout.rs: a reward takes `covered_minor` off the line).
ReceiptView _receipt({required int covered}) => ReceiptView(
  deals: const [],
  localOrderId: 'o-1',
  orderNumber: 7,
  isVoided: false,
  lines: [
    ReceiptLineView(
      dealMinor: 0,
      kind: 'item',
      parts: const [],
      unitPriceMinor: 0,
      name: 'Latte',
      qty: 2,
      lineTotalMinor: 15000 - covered,
      staffCompMinor: 0,
      rewardLabel: covered > 0 ? '1 free' : null,
      addons: const [ReceiptModifierView(name: 'Oat milk', priceMinor: 1500)],
      optionals: const [],
    ),
  ],
  paymentLabel: 'Cash',
  subtotalMinor: 15000 - covered,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 15000 - covered,
  tipMinor: 0,
  amountTenderedMinor: 15000,
  changeMinor: covered,
  isCash: true,
  tellerName: 'Sara',
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-09-10T17:45:00Z',
  payments: const [],
  displayNumber: '36B-12',
  serviceChargeWaivedMinor: 0,
  taxInclusive: true,
  taxRate: 0,
);

/// Every word on the paper, in order.
Future<String> _paper(WidgetTester tester, ReceiptView receipt) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [bridgeProvider.overrideWithValue(_Bridge())],
      child: MaterialApp(
        home: SingleChildScrollView(
          child: ReceiptPaper(
            receipt: receipt,
            storeName: 'Cafe',
            currency: 'EGP',
          ),
        ),
      ),
    ),
  );
  return tester
      .widgetList<RichText>(find.byType(RichText))
      .map((t) => t.text.toPlainText())
      .join(' | ');
}

void main() {
  testWidgets('control: two paid lattes print at 60.00 each', (tester) async {
    final paper = await _paper(tester, _receipt(covered: 0));
    expect(paper, contains('60.00'));
    expect(paper, contains('150.00'));
  });

  testWidgets('one of them free: no latte is printed at a price nobody set', (
    tester,
  ) async {
    final paper = await _paper(tester, _receipt(covered: 7500));
    expect(paper, contains('75.00'), reason: 'what the line costs');
    expect(paper, contains('1 free'));
    expect(
      paper,
      isNot(contains('22.50')),
      reason: 'a latte is 60.00 or free, never 22.50: $paper',
    );
  });
}
