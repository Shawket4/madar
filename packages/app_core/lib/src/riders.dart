/// The shop's own riders and its phone orders: what the screens read.
///
/// Every figure is the core's, from local rows; these re-read it when its
/// tables move. A core that cannot answer (signed out, an older test double)
/// is a shop with no riders and phone orders off: nothing shows.
library;

import 'package:app_core/src/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

T _orElse<T>(T Function() read, T none) {
  try {
    return read();
    // A core that cannot answer throws an Error as readily as an Exception.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return none;
  }
}

/// The branch's riders, longest out first, then by name. The list rides the
/// branch settings row, what each one has is their orders' rows.
final ridersProvider = Provider<List<RiderView>>((ref) {
  if (kEdition) return const [];
  ref
    ..watch(catalogTickProvider)
    ..watch(deliveryTickProvider)
    ..watch(syncTickProvider);
  final bridge = ref.watch(bridgeProvider);
  return _orElse(bridge.riders, const []);
});

/// May this till take a phone order (the branch's switch, the plan and the
/// person, as the core judges them)?
final phoneOrdersOnProvider = Provider<bool>((ref) {
  if (kEdition) return false;
  ref
    ..watch(catalogTickProvider)
    ..watch(syncTickProvider);
  final bridge = ref.watch(bridgeProvider);
  return _orElse(bridge.phoneOrdersOn, false);
});

/// What a delivery may be paid with at this till, cash first: the name the
/// server knows each by, and its word in the till's language.
final deliveryMethodsProvider = Provider<List<CountMethod>>((ref) {
  ref
    ..watch(catalogTickProvider)
    ..watch(syncTickProvider);
  final bridge = ref.localizedBridge;
  return _orElse(bridge.deliveryMethods, const []);
});

/// The branch's delivery zones, cheapest first: quick picks for the fee.
final deliveryZonesProvider = Provider<List<DeliveryZoneView>>((ref) {
  ref
    ..watch(catalogTickProvider)
    ..watch(syncTickProvider);
  final bridge = ref.localizedBridge;
  return _orElse(bridge.deliveryZones, const []);
});
