// Past tills: sales that arrive after a till was opened show up, and a tap
// whose read fails says why (a sale's receipt, Cash spot).
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_till/feature_till.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _sale = OrderSummaryView(
  id: 'o-1',
  orderNumber: 7,
  subtotalMinor: 10000,
  taxMinor: 0,
  totalMinor: 10000,
  paymentLabel: 'Cash',
  status: 'completed',
  createdAt: '2026-12-14T09:00:00Z',
  queued: false,
  tellerName: 'Mona',
  orderType: 'takeaway',
  priceFlagged: false,
  displayNumber: '#7',
);

const _past = TillSummaryView(
  id: 'past',
  tellerName: 'Hany',
  openedAt: '2026-12-14T08:00:00Z',
  closedAt: '2026-12-14T16:00:00Z',
  openingCashMinor: 20000,
  closingDeclaredMinor: 30000,
  closingSystemMinor: 32500,
  discrepancyMinor: -2500,
  status: 'closed',
  isOpen: false,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

class _Bridge implements MadarBridge {
  /// The branch's close report rule.
  String closeReport = 'show';

  final List<Symbol> asked = [];

  /// What the device holds of the past till.
  List<OrderSummaryView> held = const [_sale];

  @override
  dynamic noSuchMethod(Invocation i) {
    final name = i.memberName;
    asked.add(name);
    if (name == #cashSpotAccess) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    final can = fakeCanInvocation(i, () => null);
    if (can != null) return can;
    if (name == #tr) return i.namedArguments[#key];
    if (name == #locale) return 'en';
    if (name == #tillCloseReport) return closeReport;
    if (name == #paymentMethodLabel) return 'Cash';
    if (name == #isRtl) return false;
    if (name == #clockSkewMinutes) return 0;
    if (name == #appRoute) return AppRoute.order;
    if (name == #currentSession || name == #ownOpenTill) return null;
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #formatMoney) return '${i.namedArguments[#minor]}';
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value();
    }
    if (name == #listTills) {
      return Future<List<TillSummaryView>>.value(const [_past]);
    }
    if (name == #listOrdersForTill) {
      return Future<List<OrderSummaryView>>.value(held);
    }
    if (name == #orderReceiptView) {
      return Future<ReceiptView>.error(
        const MadarError.offline(
          detail: 'this sale is not on this device yet — open it once online',
        ),
      );
    }
    if (name == #renderOrderReceipt) {
      return Future<Never>.error(const MadarError.offline(detail: 'x'));
    }
    if (name == #cashSpotView) {
      return Future<CashSpotView>.error(
        const MadarError.forbidden(resource: 'till', action: 'cash_spot_check'),
      );
    }
    if (name.toString().contains('format')) return 'when';
    return null;
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _Bridge bridge,
  Widget home,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 834);
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(theme: MadarTheme.light(), home: home),
    ),
  );
  await _frames(tester);
  return c;
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Past tills with Hany's row open on its one sale.
Future<ProviderContainer> _pastTill(WidgetTester tester, _Bridge b) async {
  final c = await _pump(tester, b, const TillHistoryScreen());
  await tester.tap(find.text('Hany'));
  await _frames(tester);
  expect(find.text('Cash'), findsWidgets);
  return c;
}

void main() {
  for (final (rule, shown) in [('show', true), ('hide', false)]) {
    testWidgets('a branch whose close report says $rule '
        '${shown ? 'lists' : 'never lists'} the difference', (tester) async {
      await _pump(
        tester,
        _Bridge()..closeReport = rule,
        const TillHistoryScreen(),
      );
      expect(find.text('Hany'), findsOneWidget);
      expect(find.textContaining('30000'), findsOneWidget);
      final n = shown ? findsOneWidget : findsNothing;
      expect(find.text('till.difference'), n);
      expect(find.textContaining('2500'), n);
    });
  }

  testWidgets('sales that arrive after the till was opened are shown', (
    tester,
  ) async {
    final b = _Bridge()..held = const [];
    final c = await _pump(tester, b, const TillHistoryScreen());
    await tester.tap(find.text('Hany'));
    await _frames(tester);
    expect(find.text('tills.no_orders'), findsOneWidget);
    b.held = const [_sale];
    for (final tick in ticksForTables(const ['orders'])) {
      c.read(tick.notifier).bump();
    }
    await _frames(tester);
    expect(find.text('tills.no_orders'), findsNothing);
    expect(find.text('Cash'), findsWidgets);
  });

  testWidgets('tapping a sale whose receipt cannot be read says so', (
    tester,
  ) async {
    final b = _Bridge();
    final c = await _pastTill(tester, b);
    await tester.tap(find.text('Cash').first);
    await _frames(tester);
    expect(b.asked, contains(#orderReceiptView), reason: 'the tap landed');
    expect(c.read(appToastProvider)?.text, 'staff.needs_connection');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Cash spot that is refused says the figures stay hidden', (
    tester,
  ) async {
    final b = _Bridge();
    final c = await _pump(
      tester,
      b,
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => openCashSpot(context, ref),
          child: const Text('spot'),
        ),
      ),
    );
    await tester.tap(find.text('spot'));
    await _frames(tester);
    expect(b.asked, contains(#cashSpotView), reason: 'the tap landed');
    expect(c.read(appToastProvider)?.text, 'spot.blind');
    await tester.pump(const Duration(seconds: 5));
  });
}
