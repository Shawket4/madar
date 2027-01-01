// Money the main device allowed to go back while nobody here heard it: the
// person is asked, and nothing is booked before they say.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

import 'charge_fake.dart';

class _Shop extends ChargeFake {
  List<HubUnfinishedView> left = const [
    HubUnfinishedView(
      key: 'refund:1',
      orderId: 'o-1',
      amountMinor: 10000,
      words: 'Did you give the money back?',
    ),
  ];
  final List<String> said = [];

  /// The bill was charged again before the answer.
  String? tooMuch;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #formatMoney:
        return 'EGP ${a[#minor]}';
      case #hubUnfinished:
        return left;
      case #hubSaleWarning:
        return tooMuch;
      case #hubFinish:
        said.add('${a[#key]} ${a[#gave]}');
        left = const [];
        return null;
    }
    return super.noSuchMethod(invocation);
  }
}

Future<ProviderContainer> _mount(WidgetTester tester, _Shop shop) async {
  final container = await mountCharge(
    tester,
    shop,
    wrap: (child) => HubQuestionHost(child: child),
  );
  await settleCharge(tester);
  return container;
}

void main() {
  const words = 'Did you give the money back?';

  testWidgets('asked at the start, and yes books it', (tester) async {
    final shop = _Shop();
    await _mount(tester, shop);
    expect(find.text(words), findsOneWidget);
    expect(find.text('EGP 10000'), findsOneWidget);
    await tester.tap(find.text(coreWord('hub.gave_it')));
    await settleCharge(tester);
    expect(shop.said, ['refund:1 true']);
    expect(find.text(words), findsNothing);
  });

  testWidgets('no says that nothing was given', (tester) async {
    final shop = _Shop();
    await _mount(tester, shop);
    await tester.tap(find.text(coreWord('hub.gave_nothing')));
    await settleCharge(tester);
    expect(shop.said, ['refund:1 false']);
    expect(find.byKey(const ValueKey('hub.paid_too_much')), findsNothing);
  });

  testWidgets('no, and the bill was paid again meanwhile: the person hears '
      'it there and then', (tester) async {
    final shop = _Shop()..tooMuch = 'The guest paid EGP 100 too much';
    await _mount(tester, shop);
    await tester.tap(find.text(coreWord('hub.gave_nothing')));
    await settleCharge(tester);
    expect(find.text('The guest paid EGP 100 too much'), findsOneWidget);
    await tester.tap(find.text(coreWord('bill.seen')));
    await settleCharge(tester);
    expect(find.byKey(const ValueKey('hub.paid_too_much')), findsNothing);
  });

  testWidgets('turned away from, it says nothing, does not nag, and is asked '
      'again when that sale is refunded', (tester) async {
    final shop = _Shop();
    final container = await _mount(tester, shop);
    Navigator.of(tester.element(find.text(words))).pop();
    await settleCharge(tester);
    expect(shop.said, isEmpty);
    container.read(ticketTickProvider.notifier).bump();
    await settleCharge(tester);
    expect(find.text(words), findsNothing);
    container
        .read(hubAskNowProvider.notifier)
        .on(
          const MadarError.forbidden(resource: 'HUB_FINISH_FIRST', action: ''),
        );
    await settleCharge(tester);
    expect(find.text(words), findsOneWidget);
  });
}
