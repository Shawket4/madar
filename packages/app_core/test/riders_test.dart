// The riders' and phone orders' providers: they re-read when the rows they
// ride move, and a core that cannot answer is a shop with none of it.
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

RiderView _rider(String name, {int out = 0}) => RiderView(
  id: name,
  name: name,
  onList: true,
  ordersOut: out,
  cashMinor: 0,
  todayOrders: 0,
  todayFeesMinor: 0,
  unsaved: false,
);

class _Bridge implements MadarBridge {
  List<RiderView> list = [_rider('Ahmed')];
  bool phone = false;

  @override
  List<RiderView> riders() => list;

  @override
  bool phoneOrdersOn() => phone;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Knows nothing of riders, as the test doubles written before them.
class _OldBridge implements MadarBridge {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Future<Never>.error(const MadarError.offline(detail: 'fake'))..ignore();
}

ProviderContainer _with(MadarBridge bridge) {
  final c = ProviderContainer(
    overrides: [bridgeProvider.overrideWithValue(bridge)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('sending an order or a new setting is seen at its own tick', () {
    final bridge = _Bridge();
    final c = _with(bridge);
    expect(c.read(ridersProvider).single.ordersOut, 0);
    expect(c.read(phoneOrdersOnProvider), isFalse);

    bridge
      ..list = [_rider('Ahmed', out: 2), _rider('Omar')]
      ..phone = true;
    c.read(deliveryTickProvider.notifier).bump();
    expect(c.read(ridersProvider).map((r) => (r.name, r.ordersOut)), [
      ('Ahmed', 2),
      ('Omar', 0),
    ]);

    c.read(catalogTickProvider.notifier).bump();
    expect(c.read(phoneOrdersOnProvider), isTrue);
  });

  test('a core that cannot answer shows nothing', () {
    for (final bridge in [_Bridge()..phone = false, _OldBridge()]) {
      final c = _with(bridge);
      // Neither knows these.
      expect(c.read(deliveryZonesProvider), isEmpty);
      expect(c.read(deliveryMethodsProvider), isEmpty);
      expect(c.read(phoneOrdersOnProvider), isFalse);
    }
    final old = _with(_OldBridge());
    expect(old.read(ridersProvider), isEmpty);
  });
}
