// The Customers tab's provider (review U1): it pages by offset past 200,
// reads only while the tab is in front, waits for typing to pause before it
// searches, drops an answer a newer read overtook, and starts over for the
// next person.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_customers/src/customers_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

CustomerRowView _row(int i) => CustomerRowView(
  customer: CustomerView(
    id: 'c-$i',
    name: 'Customer $i',
    pending: false,
    isMember: false,
  ),
  visits: i,
  spentMinor: 0,
  lastVisitLabel: '',
  tier: '',
  tierLabel: '',
  visitsLabel: '$i',
  historyPending: false,
);

SessionSnapshot _session(String user) => SessionSnapshot(
  userId: user,
  displayName: user,
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0.14,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: false,
  permissionsLoaded: true,
);

class _Fake implements MadarBridge {
  _Fake(this.count);

  final int count;
  final List<(String, int, int)> pages = [];
  String user = 'u-1';

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final can = fakeCanInvocation(invocation, () => 'teller');
    if (can != null) return can;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #customersPage) {
      final q = (a[#query] as String).toLowerCase();
      final offset = a[#offset] as int;
      final limit = a[#limit] as int;
      pages.add((q, offset, limit));
      final hits = [
        for (var i = 0; i < count; i++)
          if (q.isEmpty || 'customer $i'.contains(q)) _row(i),
      ];
      return Future.value(
        CustomerPageView(
          rows: hits.skip(offset).take(limit).toList(),
          total: hits.length,
          hasMore: hits.length > offset + limit,
          spendVisible: false,
        ),
      );
    }
    if (name == #currentSession) return _session(user);
    if (name == #appRoute) return AppRoute.order;
    if (name == #locale) return 'en';
    if (name == #tr) return a[#key];
    return null;
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test(
    'every customer is reachable: the table pages by offset past 200',
    () async {
      final bridge = _Fake(250);
      final c = ProviderContainer(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
      );
      addTearDown(c.dispose);
      final sub = c.listen(customersProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();
      expect(c.read(customersProvider).rows, hasLength(kCustomersPageSize));
      while (c.read(customersProvider).hasMore) {
        c.read(customersProvider.notifier).showMore();
        await _settle();
      }
      final s = c.read(customersProvider);
      expect(s.rows, hasLength(250));
      expect({for (final r in s.rows) r.customer.id}, hasLength(250));
      expect([for (final p in bridge.pages) p.$2], [0, 60, 120, 180, 240]);
      expect(s.spendVisible, isFalse);
      // A re-read keeps every row shown.
      await c.read(customersProvider.notifier).reload();
      expect(bridge.pages.last, ('', 0, 250));
      expect(c.read(customersProvider).rows, hasLength(250));
    },
  );

  test(
    'nothing is read while the tab is hidden; once shown, one read',
    () async {
      final bridge = _Fake(10);
      final c = ProviderContainer(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
      );
      addTearDown(c.dispose);
      final sub = c.listen(customersProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();
      final reads = bridge.pages.length;
      c.read(customersProvider.notifier).setShown(shown: false);
      for (var i = 0; i < 5; i++) {
        c.read(customersTickProvider.notifier).bump();
      }
      await _settle();
      expect(bridge.pages.length, reads, reason: 'a busy day of sales');
      c.read(customersProvider.notifier).setShown(shown: true);
      await _settle();
      expect(bridge.pages.length, reads + 1);
    },
  );

  test('the search waits for typing to pause', () async {
    final bridge = _Fake(30);
    final c = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
    addTearDown(c.dispose);
    final sub = c.listen(customersProvider, (_, _) {});
    addTearDown(sub.close);
    await _settle();
    final reads = bridge.pages.length;
    [
      'c',
      'cu',
      'cus',
      'customer 2',
    ].forEach(c.read(customersProvider.notifier).setSearch);
    await Future<void>.delayed(
      kCustomersSearchDebounce + const Duration(milliseconds: 50),
    );
    await _settle();
    expect(bridge.pages.length, reads + 1, reason: 'one read, not four');
    expect(bridge.pages.last, ('customer 2', 0, kCustomersPageSize));
    expect(c.read(customersProvider).query, 'customer 2');
  });

  test(
    'the next person starts over: no rows, search or customer carried',
    () async {
      final bridge = _Fake(10);
      final c = ProviderContainer(
        overrides: [bridgeProvider.overrideWithValue(bridge)],
      );
      addTearDown(c.dispose);
      final sub = c.listen(customersProvider, (_, _) {});
      addTearDown(sub.close);
      await _settle();
      c.read(customersProvider.notifier)
        ..select('c-3')
        ..setSearch('customer 3');
      await Future<void>.delayed(
        kCustomersSearchDebounce + const Duration(milliseconds: 50),
      );
      await _settle();
      expect(c.read(customersProvider).query, 'customer 3');
      bridge.user = 'u-2';
      c.read(shellProvider.notifier).refresh();
      await _settle();
      final s = c.read(customersProvider);
      expect((s.query, s.selectedId), ('', null));
      expect(bridge.pages.last.$1, '');
    },
  );
}
