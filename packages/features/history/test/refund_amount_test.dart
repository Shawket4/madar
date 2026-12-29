// TILL-U7: the refund sheet's amount follows the picked items, within what is
// left — and when every line is un-picked it goes back to what is left (the
// figure the sheet opened with), never the last sum, which a money-only
// refund then silently used. A refund of every item gives back the service
// charge too, never the delivery fee.

import 'package:feature_history/src/sale_panel.dart' show refundAmountForPicks;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _latte = RefundableLineView(
  orderItemId: 'l1',
  name: 'Latte',
  soldQty: 2,
  refundableQty: 2,
  unitShareMinor: 6500,
);
const _cake = RefundableLineView(
  orderItemId: 'l2',
  name: 'Cake',
  soldQty: 1,
  refundableQty: 1,
  unitShareMinor: 9000,
);

void main() {
  const lines = [_latte, _cake];

  test('the amount is the picked units, within what is left', () {
    expect(
      refundAmountForPicks(lines: lines, picked: {'l1': 1}, cap: 22000),
      6500,
    );
    expect(
      refundAmountForPicks(
        lines: lines,
        picked: {'l1': 2, 'l2': 1},
        cap: 15000,
      ),
      15000,
      reason: 'capped at what is left',
    );
  });

  test('nothing picked is what is left, not the last sum', () {
    expect(refundAmountForPicks(lines: lines, picked: {}, cap: 22000), 22000);
  });

  test('everything picked gives back the piastres the shares round away', () {
    const cookie = RefundableLineView(
      orderItemId: 'l1',
      name: 'Cookie',
      soldQty: 3,
      refundableQty: 3,
      unitShareMinor: 3333,
    );
    int amount(int qty, int cap) => refundAmountForPicks(
      lines: const [cookie],
      picked: {'l1': qty},
      cap: cap,
    );
    expect(amount(3, 10000), 10000);
    expect(amount(2, 10000), 6666, reason: 'one is still with them');
    expect(amount(3, 11000), 9999, reason: 'an unknown fee is no rounding');
  });

  test('every item back gives back the service charge, not the delivery', () {
    int amount(Map<String, int> picked, int cap, int delivery) =>
        refundAmountForPicks(
          lines: lines,
          picked: picked,
          cap: cap,
          deliveryMinor: delivery,
        );
    // 220.00 of items, 22.00 service, 15.00 delivery.
    expect(amount({'l1': 2, 'l2': 1}, 25700, 1500), 24200);
    expect(amount({'l1': 2, 'l2': 1}, 24200, 0), 24200);
    expect(amount({'l1': 2}, 25700, 1500), 13000, reason: 'one item stays');
  });

  test('lines not loaded still read as what is left', () {
    expect(refundAmountForPicks(lines: null, picked: {}, cap: 4000), 4000);
  });
}
