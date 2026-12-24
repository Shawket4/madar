// Two cart changes close together (the plus on one line, then another item's
// tile): the screen ends on what the core holds, however late the first
// change's totals are read.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_order/feature_order.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

MenuItemView _item(String id) => MenuItemView(
  kind: 'item',
  id: id,
  name: id,
  basePriceMinor: 4500,
  isActive: true,
  allowedAddonIds: const [],
  sizes: const [],
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

CartLineView _line(String id, {int qty = 1}) => CartLineView(
  dealCutMinor: 0,
  kind: 'item',
  parts: const [],
  key: id,
  itemId: id,
  name: id,
  addons: const [],
  optionals: const [],
  unitPriceMinor: 4500,
  qty: qty,
  lineTotalMinor: 4500 * qty,
);

const _totals = CartTotals(
  subtotalMinor: 0,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  totalMinor: 0,
  itemCount: 0,
);

/// The core's cart: every change is booked at once, in the order it was asked.
class _Core implements MadarBridge {
  _Core({required this.slowFirst});

  final bool slowFirst;
  final gate = Completer<CartTotals>();
  List<CartLineView> cart = [_line('latte')];
  bool pressed = false;

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => currentSession()?.role);
    if (can != null) return can;
    final a = i.namedArguments;
    switch (i.memberName) {
      case #tr || #trChecked:
        return coreWord(a[#key] as String? ?? '');
      case #humanMessage:
        return 'refused';
      case #currentSession:
        return null;
      case #appRoute:
        return AppRoute.order;
      case #cartMeta:
        return Future<CartMeta>.value(const CartMeta(name: ''));
      case #cartSetMeta:
        return Future<void>.value();
      case #cartAdd:
        cart = [...cart, _line(a[#itemId]! as String)];
        return Future<List<CartLineView>>.value(cart);
      case #cartSetQty:
        pressed = true;
        cart = [
          for (final l in cart)
            if (l.key == a[#itemId]) _line(l.key, qty: a[#qty]! as int) else l,
        ];
        return Future<List<CartLineView>>.value(cart);
      case #cartLines:
        return Future<List<CartLineView>>.value(cart);
      case #cartTotals:
        if (slowFirst && pressed) {
          pressed = false;
          return gate.future;
        }
        return Future<CartTotals>.value(_totals);
    }
    return null;
  }
}

Future<void> _plusThenTile({required bool slowFirst}) async {
  final core = _Core(slowFirst: slowFirst);
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(core),
      tillConnectionProvider.overrideWith(
        () => FixedTillConnection(kOnlineConnection),
      ),
    ],
  );
  addTearDown(c.dispose);
  final cart = c.read(cartProvider(null).notifier);
  await cart.load();
  final first = cart.setQty('latte', 2);
  final second = cart.add(_item('tea'));
  await pumpEventQueue();
  if (slowFirst) core.gate.complete(_totals);
  await Future.wait([first, second]);
  String said(CartLineView l) => '${l.qty} ${l.itemId}';
  expect(core.cart.map(said), ['2 latte', '1 tea']);
  expect(c.read(cartProvider(null)).lines.map(said).toList(), [
    '2 latte',
    '1 tea',
  ], reason: 'the screen shows what the core will charge');
}

void main() {
  test(
    'a plus and a tile answered in order both show',
    () => _plusThenTile(slowFirst: false),
  );
  test(
    'a plus and a tile, the plus answered last, both still show',
    () => _plusThenTile(slowFirst: true),
  );
}
