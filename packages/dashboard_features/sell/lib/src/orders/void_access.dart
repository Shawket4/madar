/// May the signed-in person void THIS sale from the dashboard? (the web's
/// `features/orders/void-access.ts`, sweep WEB-11 / FDASH-W2-6)
///
/// The server (MadarRust `orders/handlers.rs` void_order) asks for
/// `orders.void`, then judges the sale against that capability's limits:
/// `own` (only a sale they rang up themselves: the ORDER's teller, never the
/// till's opener) and `max_age_minutes` (whole minutes from the sale to now).
/// Over a limit it wants a manager's live approval, which only the till
/// collects. So:
/// - [VoidAccess.none]: not held. The action is not shown.
/// - [VoidAccess.overLimit]: held, but not for this sale. Shown disabled,
///   saying why.
/// - [VoidAccess.allowed]: the press goes through.
/// Same rule as madar-authz `acts::void_facts` + `decide`.
library;

import 'package:dashboard_core/dashboard_core.dart' show Authz, Cap;

enum VoidAccess { allowed, overLimit, none }

VoidAccess voidAccess(
  Authz authz, {
  required String? tellerId,
  required DateTime createdAt,
  required String? meId,
  required DateTime now,
}) {
  if (!authz.can(Cap.ordersVoid)) return VoidAccess.none;
  final limits = authz.limitsOf(Cap.ordersVoid);
  if ((limits?.own ?? false) && (meId == null || tellerId != meId)) {
    return VoidAccess.overLimit;
  }
  final maxAge = limits?.maxAgeMinutes;
  if (maxAge != null) {
    final ms = now.difference(createdAt).inMilliseconds;
    final age = ms <= 0 ? 0 : ms ~/ 60000;
    if (age > maxAge) return VoidAccess.overLimit;
  }
  return VoidAccess.allowed;
}
