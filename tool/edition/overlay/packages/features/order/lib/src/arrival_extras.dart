import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/order_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Asked while the arrivals list is open, and again when a booking moves.
final _trips = FutureProvider.autoDispose<Map<String, ArrivalTripView>>((
  ref,
) async {
  ref.watch(orderProvider.select((s) => s.arrivals));
  final trips = await ref.watch(bridgeProvider).arrivalTrips();
  return {for (final t in trips) t.bookingId: t};
});

int get arrivalLines => 2;

String? arrivalSource(WidgetRef ref, String bookingId) {
  final by = ref.watch(_trips).value?[bookingId]?.bookedBy ?? '';
  return by.isEmpty ? null : by;
}

Widget? arrivalPill(WidgetRef ref, String bookingId) {
  final trip = ref.watch(_trips).value?[bookingId];
  if (trip == null) return null;
  return MadarStatusPill.of(
    trip.away,
    tone: !trip.located
        ? MadarTone.neutral
        : trip.overdue
        ? MadarTone.danger
        : MadarTone.success,
  );
}
