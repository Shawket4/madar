/// A customer who TAPPED the stand and was accepted earns the sale's points
/// without a second press (owner, 2026-12-04).
///
/// Two places need to know, and neither owns the other: the tap question (the
/// order feature) accepts the tap, and the Done card (here) is where a paid
/// sale's points are added. So what passes between them lives here:
///
///  * [tappedMembersProvider]: the members a tap put on a sale. When such a
///    sale is paid, the Done card adds its points at once, through the same
///    `loyaltyAward` the Add points button calls.
///  * [lastSaleProvider]: the sale just paid. A customer often taps WHILE
///    paying; the tap waits for the payment and is answered after it, when
///    the cart is already empty. Accepted then, it belongs to the sale just
///    paid, not to the next customer's.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The members (loyalty customer ids) a tap put on a sale not yet paid.
final tappedMembersProvider =
    NotifierProvider<TappedMembersNotifier, Set<String>>(
      TappedMembersNotifier.new,
    );

class TappedMembersNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// [memberId] was accepted from a tap and is on the sale on screen.
  void add(String memberId) => state = {...state, memberId};

  /// True once for a member a tap put on a sale: the sale is being paid.
  bool take(String memberId) {
    if (!state.contains(memberId)) return false;
    state = {
      for (final id in state)
        if (id != memberId) id,
    };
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
