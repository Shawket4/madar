// P1 review N3: the waiter's own bills are told apart by the waiter's id, and
// only a bill with no id yet (fired here, not back from the server) falls back
// to the name, compared by the key sign-in uses.

import 'package:feature_order/src/bills_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

TicketView _bill({String? waiterId, String? waiterName}) => TicketView(
  id: 'tk',
  status: 'open',
  ready: false,
  subtotalMinor: 0,
  openedAt: '2026-12-12T10:00:00Z',
  queuedOffline: waiterId == null,
  lines: const [],
  waiterId: waiterId,
  waiterName: waiterName,
);

void main() {
  test('by id when the bill carries one: a namesake is someone else', () {
    expect(
      isMyBill(
        _bill(waiterId: 'u-1', waiterName: 'Ali'),
        myId: 'u-1',
        myName: 'Ali',
      ),
      isTrue,
    );
    expect(
      isMyBill(
        _bill(waiterId: 'u-2', waiterName: 'Ali '),
        myId: 'u-1',
        myName: 'Ali',
      ),
      isFalse,
    );
  });

  test('by the name key when the bill has no id yet', () {
    for (final shown in ['Ali', 'Ali ', ' ALI', 'Ali ', '‏Ali']) {
      expect(
        isMyBill(
          _bill(waiterName: shown),
          myId: 'u-1',
          myName: 'ali',
        ),
        isTrue,
        reason: shown,
      );
    }
    expect(
      isMyBill(
        _bill(waiterName: 'Alia'),
        myId: 'u-1',
        myName: 'Ali',
      ),
      isFalse,
    );
    expect(
      isMyBill(
        _bill(waiterName: ''),
        myId: 'u-1',
        myName: '',
      ),
      isFalse,
    );
  });

  test('the key matches the shared rule on its vectors', () {
    const vectors = {
      'Mona  Adel': 'mona adel',
      'Mona Adel': 'mona adel',
      'Mona　Adel': 'mona adel',
      '​ali​': 'ali',
      'محمد  علي ': 'محمد علي',
      '   ': '',
    };
    vectors.forEach((raw, key) => expect(personNameKey(raw), key, reason: raw));
  });
}
