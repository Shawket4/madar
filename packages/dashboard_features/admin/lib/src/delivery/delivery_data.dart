/// A branch's delivery settings and zones (the web's
/// `features/delivery/{delivery-form,util}.ts`).
///
/// - one autoDispose read per endpoint, keyed by exactly the params the
///   request sends, each watching `realtimeEpochProvider(<its path>)` so a
///   save here (and `resync`) refetches it;
/// - [invalidateBranchSettings] / [invalidateZones]: the web's predicate
///   invalidations (every key starting `/delivery/settings` or
///   `/delivery/zones`);
/// - [deliveryOf] / [deliveryInput]: the settings as a form, and as a save;
/// - the zone rules: ring numbering, the new-zone defaults, km ↔ m.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BranchDeliverySettings, BranchSettingsInput, DeliveryZone, Discount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/form_draft.dart';

/// The query-key paths (the web's Orval keys start with the path).
abstract final class DeliveryPaths {
  static const String settings = '/delivery/settings';
  static const String zones = '/delivery/zones';
  static const String discounts = '/discounts';
}

/// `GET /delivery/settings?branch_id=` (useGetBranchSettings).
final deliverySettingsProvider = FutureProvider.autoDispose
    .family<BranchDeliverySettings, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(DeliveryPaths.settings));
      return ref
          .watch(apiProvider)
          .delivery
          .getBranchSettings(branchId: branchId);
    });

/// `GET /discounts?org_id=` (useListDiscounts): the channel discount
/// choices; asked only with an org in scope.
final deliveryDiscountsProvider = FutureProvider.autoDispose
    .family<List<Discount>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(DeliveryPaths.discounts));
      return ref.watch(apiProvider).discounts.listDiscounts(orgId: orgId);
    });

/// `GET /delivery/zones?branch_id=` (useListZones).
final deliveryZonesProvider = FutureProvider.autoDispose
    .family<List<DeliveryZone>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(DeliveryPaths.zones));
      return ref.watch(apiProvider).delivery.listZones(branchId: branchId);
    });

/// `invalidateBranchSettings`: every `/delivery/settings*` read. Take the
/// bus before the write's await, so the refetch happens even when the page
/// has gone meanwhile.
void invalidateBranchSettings(RealtimeBus bus) =>
    bus.invalidate(const [DeliveryPaths.settings]);

/// `invalidateZones`: every `/delivery/zones*` read.
void invalidateZones(RealtimeBus bus) =>
    bus.invalidate(const [DeliveryPaths.zones]);

/// `getTranslatedName`: the Arabic name in an Arabic UI when there is one,
/// else the name.
String translatedName(
  String name,
  Map<String, Object?> translations,
  String lang,
) {
  final ar = translations['ar'];
  return lang.startsWith('ar') && ar is String ? ar : name;
}

/// A discount as the channel select lists it: `<name> · 12.5%` for a
/// percentage, `<name> · EGP 25.00` for a fixed amount. The stored value
/// (`rateOf`), never the legacy integer `value`, which read 12.5% as 13%
/// (sweep WEB-U12).
String discountLabel(Discount d, String lang, DashFormat fmt) {
  final rate = rateOf(value: d.value, valueRate: d.valueRate, dtype: d.dtype);
  final value = d.dtype == 'percentage'
      ? fmt.fmtPercent(rate)
      : fmt.fmtMoney(rate);
  return '${translatedName(d.name, d.nameTranslations, lang)} · $value';
}

// ── the settings form ─────────────────────────────────────────────────────

/// The ways a customer can get an order, in the order they are shown; the
/// name is the wire's prefix.
enum DeliveryChannel {
  pickup('shopping-bag', 'delivery.pickup'),
  outside('bike', 'delivery.outside'),
  // The wire's names.
  // ignore: constant_identifier_names
  in_mall('store', 'delivery.inMall'),
  umbrella('umbrella', 'delivery.umbrella');

  const DeliveryChannel(this.icon, this.labelKey);
  final String icon;
  final String labelKey;
  String get hintKey => '${labelKey}Hint';

  /// Outside delivery has no fee of its own: the zone the address falls in
  /// sets it.
  bool get hasFee => this != outside;
}

/// A branch's delivery settings as the form shows them, under the wire's own
/// names. Times are `HH:MM:SS`, or null for any time; fees are piastres; the
/// distance is metres.
Map<String, Object?> deliveryOf(BranchDeliverySettings s) => {
  'pickup_enabled': s.pickupEnabled,
  'outside_enabled': s.outsideEnabled,
  'in_mall_enabled': s.inMallEnabled,
  'umbrella_enabled': s.umbrellaEnabled,
  'pickup_open_time': s.pickupOpenTime,
  'outside_open_time': s.outsideOpenTime,
  'in_mall_open_time': s.inMallOpenTime,
  'umbrella_open_time': s.umbrellaOpenTime,
  'pickup_close_time': s.pickupCloseTime,
  'outside_close_time': s.outsideCloseTime,
  'in_mall_close_time': s.inMallCloseTime,
  'umbrella_close_time': s.umbrellaCloseTime,
  'pickup_fee': s.pickupFee,
  'in_mall_fee': s.inMallFee,
  'umbrella_fee': s.umbrellaFee,
  'pickup_discount_id': s.pickupDiscountId,
  'outside_discount_id': s.outsideDiscountId,
  'in_mall_discount_id': s.inMallDiscountId,
  'umbrella_discount_id': s.umbrellaDiscountId,
  'in_mall_require_location': s.inMallRequireLocation,
  'otp_required': s.otpRequired,
  'phone_orders_enabled': s.phoneOrdersEnabled ?? false,
  'max_road_distance_meters': s.maxRoadDistanceMeters,
  'prep_time_minutes': s.prepTimeMinutes,
};

/// EVERY field of the input: the PUT upserts every column and reads an absent
/// one as cleared, so a field this form does not show is sent back as it was
/// read (sweep CUST-D6: `auto_reject_minutes`, unsent, switched the branch's
/// auto-reject off on every save).
///
/// Untouched here, the phone-order switch goes as null, which leaves it as the
/// branch has it now: somebody may have turned it since this tab was opened.
BranchSettingsInput deliveryInput(FormDraft f, BranchDeliverySettings read) {
  final phoneSet = f.touched('phone_orders_enabled');
  const nullable = [
    'pickup_open_time',
    'outside_open_time',
    'in_mall_open_time',
    'umbrella_open_time',
    'pickup_close_time',
    'outside_close_time',
    'in_mall_close_time',
    'umbrella_close_time',
    'pickup_discount_id',
    'outside_discount_id',
    'in_mall_discount_id',
    'umbrella_discount_id',
    'max_road_distance_meters',
  ];
  return BranchSettingsInput(
    branchId: read.branchId,
    pickupEnabled: f.get('pickup_enabled'),
    outsideEnabled: f.get('outside_enabled'),
    inMallEnabled: f.get('in_mall_enabled'),
    umbrellaEnabled: f.get('umbrella_enabled'),
    pickupOpenTime: f.get('pickup_open_time'),
    outsideOpenTime: f.get('outside_open_time'),
    inMallOpenTime: f.get('in_mall_open_time'),
    umbrellaOpenTime: f.get('umbrella_open_time'),
    pickupCloseTime: f.get('pickup_close_time'),
    outsideCloseTime: f.get('outside_close_time'),
    inMallCloseTime: f.get('in_mall_close_time'),
    umbrellaCloseTime: f.get('umbrella_close_time'),
    pickupFee: f.get('pickup_fee'),
    inMallFee: f.get('in_mall_fee'),
    umbrellaFee: f.get('umbrella_fee'),
    pickupDiscountId: f.get('pickup_discount_id'),
    outsideDiscountId: f.get('outside_discount_id'),
    inMallDiscountId: f.get('in_mall_discount_id'),
    umbrellaDiscountId: f.get('umbrella_discount_id'),
    inMallRequireLocation: f.get('in_mall_require_location'),
    otpRequired: f.get('otp_required'),
    phoneOrdersEnabled: phoneSet ? f.get('phone_orders_enabled') : null,
    maxRoadDistanceMeters: f.get('max_road_distance_meters'),
    prepTimeMinutes: f.get('prep_time_minutes'),
    autoRejectMinutes: read.autoRejectMinutes,
    explicitNulls: {
      for (final k in nullable)
        if (f.get<Object?>(k) == null) k,
      if (read.autoRejectMinutes == null) 'auto_reject_minutes',
      if (!phoneSet) 'phone_orders_enabled',
    },
  );
}

/// The time field's answer as the form keeps it: `HH:MM` as `HH:MM:00`,
/// cleared as null.
String? timeFromField(String v) =>
    v.isEmpty ? null : (v.length == 5 ? '$v:00' : v);

// ── zones ─────────────────────────────────────────────────────────────────

/// A zone with its display-only ring number.
typedef NumberedZone = ({DeliveryZone zone, int number});

/// Closest ring first, numbered 1, 2, 3… (never stored).
List<NumberedZone> numberZones(List<DeliveryZone> zones) {
  final sorted = [...zones]
    ..sort((a, b) => a.maxRoadDistanceMeters - b.maxRoadDistanceMeters);
  return [
    for (var i = 0; i < sorted.length; i++) (zone: sorted[i], number: i + 1),
  ];
}

/// "Zone 3".
String zoneLabel(Translator t, int number) =>
    '${t('delivery.zoneWord')} $number';

/// A new zone's distance: the farthest ring's km + 1, or 1 with none.
double defaultZoneKm(List<DeliveryZone> zones) => zones.isEmpty
    ? 1
    : zones
                  .map((z) => z.maxRoadDistanceMeters)
                  .reduce((a, b) => a > b ? a : b) /
              1000 +
          1;

/// The form's km on the wire (metres, rounded).
int kmToMeters(double km) => (km * 1000).round();
