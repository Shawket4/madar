/// A customer who TAPPED the stand and was accepted earns the sale's points
/// without a second press (owner, 2026-12-04).
///
/// Two places need to know, and neither owns the other: the tap question (the
/// order feature) accepts the tap, and the Done card (here) is where a paid
/// sale's points are added. So what passes between them lives here:
///
///  * [tapQueueProvider]: the customers accepted from a tap, in order. When a
///    sale naming one of them is paid, the Done card adds its points at once, through the same
///    `loyaltyAward` the Add points button calls.
///  * [lastSaleProvider]: the sale just paid. A customer often taps WHILE
///    paying; the tap waits for the payment and is answered after it, when
///    the cart is already empty. Accepted then, it belongs to the sale just
///    paid, not to the next customer's.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// The customers who tapped the stand and were accepted, oldest first: the
/// queue at the counter. Each stays until a sale that names them is paid
/// (their points are then added at once) or the teller takes them out.
final tapQueueProvider = NotifierProvider<TapQueueNotifier, List<CustomerView>>(
  TapQueueNotifier.new,
);

/// The id a tapped customer is known by on a sale: their card's.
String tapMemberId(CustomerView c) => c.loyaltyCustomerId ?? c.id;

class TapQueueNotifier extends Notifier<List<CustomerView>> {
  @override
  List<CustomerView> build() => const [];

  /// [customer] was accepted from a tap. Tapping twice does not queue twice.
  void add(CustomerView customer) {
    final id = tapMemberId(customer);
    if (state.any((c) => tapMemberId(c) == id)) return;
    state = [...state, customer];
  }

  /// Take [memberId] out of the queue (served, or dismissed).
  void remove(String memberId) => state = [
    for (final c in state)
      if (tapMemberId(c) != memberId) c,
  ];

  /// Put [customer] back where they stood (an Undo of a removal). Already
  /// queued again meanwhile: left where they are.
  void restore(int at, CustomerView customer) {
    final id = tapMemberId(customer);
    if (state.any((c) => tapMemberId(c) == id)) return;
    final i = at.clamp(0, state.length);
    state = [...state.take(i), customer, ...state.skip(i)];
  }

  /// True once for a queued member: a sale that names them is being paid.
  bool take(String memberId) {
    if (!state.any((c) => tapMemberId(c) == memberId)) return false;
    remove(memberId);
    return true;
  }
}

/// A sale that was just paid, for a tap answered right after it.
class LastSale {
  const LastSale({
    required this.createdAt,
    required this.paidAt,
    required this.hasMember,
    this.orderId,
    this.orderKey,
  });

  final String? orderId;
  final String? orderKey;

  /// The sale's own timestamp (RFC3339): what its points window runs from.
  final String createdAt;

  /// When this till finished it.
  final DateTime paidAt;

  /// It already names a member: a later tap is someone else's.
  final bool hasMember;

  /// How long after a sale a tap still belongs to it.
  static const Duration window = Duration(minutes: 2);

  /// A tap accepted at [now] is this sale's customer.
  bool takesTapAt(DateTime now) =>
      !hasMember && now.difference(paidAt) <= window;

  /// A tap MADE at [madeAt] and accepted at [now] is this sale's customer
  /// (TILL-2): it was waiting while the sale was being paid. One made after
  /// the payment is the next customer at the counter — crediting them with
  /// the previous, anonymous sale also left their own sale with nobody on it.
  /// A second of slack covers the till and the tap's clocks.
  bool takesTapMadeAt(DateTime madeAt, DateTime now) =>
      takesTapAt(now) &&
      !madeAt.isAfter(paidAt.add(const Duration(seconds: 1)));
}

final lastSaleProvider = NotifierProvider<LastSaleNotifier, LastSale?>(
  LastSaleNotifier.new,
);

class LastSaleNotifier extends Notifier<LastSale?> {
  @override
  LastSale? build() => null;

  // A method, not a setter: callers hold the notifier, not the state.
  // ignore: use_setters_to_change_properties
  void set(LastSale? sale) => state = sale;
}
