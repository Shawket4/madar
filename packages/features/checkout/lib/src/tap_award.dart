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

import 'package:flutter/foundation.dart';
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

  /// Take whoever [customerId] names (their own id, or their card's) out of
  /// the queue: they were taken off the order. Returns where they stood, for
  /// an Undo; null when they were not queued.
  ({int at, CustomerView customer})? dropServed(String customerId) {
    final at = state.indexWhere(
      (c) => c.id == customerId || tapMemberId(c) == customerId,
    );
    if (at < 0) return null;
    final customer = state[at];
    state = [...state.take(at), ...state.skip(at + 1)];
    return (at: at, customer: customer);
  }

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

/// What taking the customer off a cart changed, for its Undo.
@immutable
class CartCustomerRemoval {
  const CartCustomerRemoval({
    required this.before,
    required this.after,
    this.tapped,
  });

  /// The cart's meta as it was, and as the core left it.
  final CartMeta before;
  final CartMeta after;

  /// Where they stood in the tap queue, when they came from a tap.
  final ({int at, CustomerView customer})? tapped;

  /// Somebody was on the cart, and nobody is now.
  bool get removed => before.customerId != null && after.customerId == null;
}

/// Take the customer off the cart of [tableId]: the ONE removal every path
/// goes through (the cart's ×, the rename sheet, Charge). The core drops them
/// and the order name their pick gave it (`cartSetCustomer`); a customer who
/// came from a tap leaves the tap queue with them, or the queue's Next (and
/// the Done card's automatic points) would put them straight back. Throws
/// what the core throws, with nothing changed.
Future<CartCustomerRemoval> takeCustomerOffCart(
  MadarBridge bridge,
  TapQueueNotifier queue,
  String? tableId,
) async {
  final before = await bridge.cartMeta(tableId: tableId);
  final after = await bridge.cartSetCustomer(tableId: tableId);
  final id = before.customerId;
  final tapped = id == null || after.customerId != null
      ? null
      : queue.dropServed(id);
  return CartCustomerRemoval(before: before, after: after, tapped: tapped);
}

/// [a] and [b] are the same order in the same cart: an Undo raised for one
/// order never acts on the next (a sale charged, parked or emptied since, or
/// another held order resumed into the cart).
bool sameCartOrder(CartMeta a, CartMeta b) =>
    a.orderEpoch == b.orderEpoch && a.draftId == b.draftId;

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
