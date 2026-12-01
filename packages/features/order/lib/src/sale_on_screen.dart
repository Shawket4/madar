import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The sale the person is looking at: an open bill, or one context's cart.
///
/// Something that arrives from outside the screen (a customer's tap at the
/// stand) lands on THIS sale. The screens say which it is by wrapping
/// themselves in a [SaleOnScreenMarker]; with none in front it is the
/// counter's takeaway cart, where the next sale starts.
@immutable
sealed class SaleOnScreen {
  const SaleOnScreen();

  /// One open bill, full screen.
  const factory SaleOnScreen.bill(String ticketId) = BillOnScreen;

  /// One context's cart (null = takeaway, else that table's).
  const factory SaleOnScreen.cart(String? tableId) = CartOnScreen;
}

/// See [SaleOnScreen.bill].
final class BillOnScreen extends SaleOnScreen {
  const BillOnScreen(this.ticketId);

  final String ticketId;

  @override
  bool operator ==(Object other) =>
      other is BillOnScreen && other.ticketId == ticketId;

  @override
  int get hashCode => Object.hash(BillOnScreen, ticketId);

  @override
  String toString() => 'SaleOnScreen.bill($ticketId)';
}

/// See [SaleOnScreen.cart].
final class CartOnScreen extends SaleOnScreen {
  const CartOnScreen(this.tableId);

  final String? tableId;

  @override
  bool operator ==(Object other) =>
      other is CartOnScreen && other.tableId == tableId;

  @override
  int get hashCode => Object.hash(CartOnScreen, tableId);

  @override
  String toString() => 'SaleOnScreen.cart($tableId)';
}

/// Keeps the marked screens in the order they came to the front; the last
/// one is the sale on screen.
class SaleOnScreenNotifier extends Notifier<SaleOnScreen> {
  final _marked = <(Object, SaleOnScreen)>[];

  @override
  SaleOnScreen build() => const SaleOnScreen.cart(null);

  void _enter(Object token, SaleOnScreen sale) {
    if (!ref.mounted) return;
    _marked
      ..removeWhere((m) => identical(m.$1, token))
      ..add((token, sale));
    state = sale;
  }

  void _leave(Object token) {
    if (!ref.mounted) return;
    _marked.removeWhere((m) => identical(m.$1, token));
    state = _marked.lastOrNull?.$2 ?? const SaleOnScreen.cart(null);
  }
}

/// The sale in front of the person right now. See [SaleOnScreen].
final saleOnScreenProvider =
    NotifierProvider<SaleOnScreenNotifier, SaleOnScreen>(
      SaleOnScreenNotifier.new,
    );

/// Says "[sale] is on screen" while [child] is in front. A page pushed over
/// another marks itself after it, so the one in front wins, and leaving hands
/// the mark back to the one underneath.
///
/// "In front" is the framework's own answer: a page kept mounted on a hidden
/// tab (`Visibility.of`, which the shell's `IndexedStack` answers) or under
/// another page (`TickerMode`) is not on screen, and a sale parked there must
/// not take what arrives for the one being looked at.
class SaleOnScreenMarker extends ConsumerStatefulWidget {
  const SaleOnScreenMarker({
    required this.sale,
    required this.child,
    super.key,
  });

  final SaleOnScreen sale;
  final Widget child;

  @override
  ConsumerState<SaleOnScreenMarker> createState() => _SaleOnScreenMarkerState();
}

class _SaleOnScreenMarkerState extends ConsumerState<SaleOnScreenMarker> {
  /// This mount's own mark, so leaving takes off exactly it.
  final _token = Object();

  /// Captured while mounted: `ref` is not there to ask in [dispose].
  late final SaleOnScreenNotifier _sales;

  bool _marked = false;

  @override
  void initState() {
    super.initState();
    _sales = ref.read(saleOnScreenProvider.notifier);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mark(
      front: Visibility.of(context) && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void dispose() {
    _mark(front: false);
    super.dispose();
  }

  void _mark({required bool front}) {
    if (front == _marked) return;
    _marked = front;
    final sales = _sales;
    final sale = widget.sale;
    // Not during the build in hand: a provider is never changed while the
    // tree is building.
    scheduleMicrotask(
      () => front ? sales._enter(_token, sale) : sales._leave(_token),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
