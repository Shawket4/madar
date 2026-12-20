/// Who has each delivery order: the latest ride by order id, read beside the
/// queue. Every step of a ride touches its order, so the queue's own tick
/// brings it here; an offer nobody answers lapses on the server's clock, so a
/// timer asks again when the next one is due.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

@immutable
class RidesState {
  const RidesState({this.rides = const {}, this.busy = const {}, this.error});

  /// Order id to its latest ride.
  final Map<String, RideView> rides;

  /// Orders with a rider call in flight.
  final Set<String> busy;

  /// Why the last offer or take-back was refused.
  final UiText? error;
}

class RidesNotifier extends Notifier<RidesState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  Timer? _lapse;
  int _gen = 0;

  @override
  RidesState build() {
    ref
      ..onDispose(() => _lapse?.cancel())
      ..listen(deliveryTickProvider, (_, _) => unawaited(load()));
    return const RidesState();
  }

  /// Read them all. Best effort: the queue stands without it.
  Future<void> load() async {
    if (!ref.read(entitlementsProvider).has(PlanFeature.online)) return;
    final gen = ++_gen;
    try {
      final rides = await _bridge.deliveryRides();
      if (!ref.mounted || gen != _gen) return;
      _show({for (final r in rides) r.orderId: r});
    } on MadarError {
      // Offline or not allowed: what was last known stands.
    }
  }

  void _show(Map<String, RideView> rides) {
    state = RidesState(rides: rides, busy: state.busy, error: state.error);
    _lapse?.cancel();
    final due = [
      for (final r in rides.values)
        if (r.status == 'offered') ?DateTime.tryParse(r.expiresAt),
    ]..sort();
    if (due.isEmpty) return;
    final wait = due.first.difference(DateTime.now());
    // A device clock that is off still asks again, never in a tight loop.
    _lapse = Timer(
      Duration(seconds: wait.inSeconds.clamp(5, 120) + 1),
      () => unawaited(load()),
    );
  }

  void clearError() =>
      state = RidesState(rides: state.rides, busy: state.busy);

  /// Offer [orderId] to a rider. True when it was sent.
  Future<bool> assign(String orderId, String riderId) => _act(
    orderId,
    () => _bridge.riderAssign(orderId: orderId, riderId: riderId),
  );

  /// Take [orderId] back from its rider.
  Future<bool> takeBack(String orderId) =>
      _act(orderId, () => _bridge.riderTakeBack(orderId: orderId));

  Future<bool> _act(String orderId, Future<void> Function() call) async {
    if (state.busy.contains(orderId)) return false;
    state = RidesState(rides: state.rides, busy: {...state.busy, orderId});
    UiText? error;
    try {
      await call();
    } on MadarError catch (e) {
      error = UiText.error(e);
    }
    if (!ref.mounted) return error == null;
    state = RidesState(
      rides: state.rides,
      busy: {...state.busy}..remove(orderId),
      error: error,
    );
    // The answer either way: what is true now.
    await load();
    return error == null;
  }
}

final ridesProvider = NotifierProvider<RidesNotifier, RidesState>(
  RidesNotifier.new,
);

/// The branch's riders, read each time the picker opens.
// ignore: specify_nonobvious_property_types
final availableRidersProvider = FutureProvider.autoDispose<List<RiderView>>(
  (ref) => ref.read(bridgeProvider).availableRiders(),
  // The picker shows the refusal and its own Retry.
  retry: (_, _) => null,
);
