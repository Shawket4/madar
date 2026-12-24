// History's pages, on a till that keeps selling while they are read.
import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_history/feature_history.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

OrderSummaryView _sale(int n) => OrderSummaryView(
  id: 'sale-$n',
  orderNumber: n,
  subtotalMinor: 1000,
  taxMinor: 0,
  totalMinor: 1000,
  paymentLabel: 'cash',
  status: 'completed',
  createdAt: DateTime.utc(
    2026,
    9,
    12,
    10,
  ).add(Duration(minutes: n)).toIso8601String(),
  queued: false,
  orderType: 'takeaway',
  priceFlagged: false,
  displayNumber: '',
);

/// The core over a server that holds sales 1..[newest].
class _Shop implements MadarBridge {
  int newest = 80;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => null);
    if (can != null) return can;
    final args = invocation.namedArguments;
    switch (invocation.memberName) {
      case #tr || #trChecked:
        return args[#key] ?? invocation.positionalArguments.first;
      case #appRoute:
        return AppRoute.order;
      case #currentSession || #ownOpenTill:
        return null;
      case #currentTill:
        return Future<TillView?>.value();
      case #loyaltySettings:
        return Future<LoyaltyProgrammeView>.error(
          const MadarError.offline(detail: 'x'),
        );
      case #searchOrders:
        final page = args[#page] as int;
        final all = [for (var n = newest; n >= 1; n--) _sale(n)];
        return Future.value(
          OrderSearchPage(
            orders: all.skip((page - 1) * 50).take(50).toList(),
            page: page,
            total: all.length,
            hasMore: page * 50 < all.length,
          ),
        );
    }
    return fakeConnectionInvocation(invocation);
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Opens History on "All", rings [sold] sales meanwhile, taps "Load more".
Future<List<int>> _twoPages({required int sold}) async {
  final shop = _Shop();
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(shop)],
  );
  addTearDown(c.dispose);
  c.listen(historyProvider, (_, _) {});
  await _settle();
  c.read(historyProvider.notifier).setScope(OrdersScope.all);
  await _settle();
  shop.newest += sold;
  c.read(historyProvider.notifier).showMore();
  await _settle();
  return [for (final o in c.read(historyProvider).rows) o.orderNumber!];
}

void main() {
  test('a quiet shop lists its 80 sales once each', () async {
    final shown = await _twoPages(sold: 0);
    expect(shown, hasLength(80));
    expect(shown.toSet(), hasLength(80));
  });

  test('two sales rung before Load more: no sale is listed twice', () async {
    final shown = await _twoPages(sold: 2);
    final twice = [
      for (final n in shown.toSet())
        if (shown.where((x) => x == n).length > 1) n,
    ];
    expect(twice, isEmpty, reason: 'one sale, one row');
  });
}
