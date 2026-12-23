/// What the branch page's Details tab edits: the branch as a form, and the
/// form as a save (the web's `details.ts`). No widget here.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, BranchKind, Org, UpdateBranchRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';

import '../shared/form_draft.dart';
import '../shared/tax_rate.dart';

/// A branch's number: any phone (landlines too), or a five-digit hotline like
/// 19123.
bool isBranchPhone(String raw) {
  final v = raw.trim();
  return v.isEmpty ||
      dashCanonicalPhone(v) != null ||
      RegExp(r'^1\d{4}$').hasMatch(DashTime.latinDigits(v));
}

/// [b] as the form shows it. The server's tax override is per field, so the
/// parts a branch leaves to the business show the business's figures: saving a
/// partly set override keeps them (WEB-U9).
Map<String, Object?> branchDetailsOf(Branch b, Org? org) => {
  'kind': b.kind,
  'name': b.name,
  'phone': b.phone ?? '',
  'address': b.address ?? '',
  // No zone of its own = it follows the business (FDASH-U7).
  'timezone': b.timezoneOwn == null
      ? DashTimezoneSelect.inheritValue
      : b.timezone,
  'is_active': b.isActive,
  'latitude': b.latitude,
  'longitude': b.longitude,
  'geo_radius_meters': (b.geoRadiusMeters ?? 200).toDouble(),
  'tax_override':
      b.taxRate != null ||
      b.taxInclusive != null ||
      b.serviceChargeRate != null ||
      b.serviceChargeTaxable != null,
  'tax_rate': fractionToPercent(b.taxRate ?? org?.taxRate),
  'tax_inclusive': b.taxInclusive ?? org?.taxInclusive ?? false,
  'service_charge_rate': fractionToPercent(
    b.serviceChargeRate ?? org?.serviceChargeRate,
  ),
  'service_charge_taxable':
      b.serviceChargeTaxable ?? org?.serviceChargeTaxable ?? true,
};

/// The save. Tax goes only when the person sees the tax section ([withTax]):
/// absent leaves it as it is, an explicit null returns the branch to the
/// business's. How its tills behave is saved in Settings, Till rules, and is
/// never sent from here.
UpdateBranchRequest branchPatch(
  FormDraft f,
  Branch b, {
  required bool withTax,
}) {
  final nulls = <String>{};
  T? orNull<T>(String field, T? v) {
    if (v == null) nulls.add(field);
    return v;
  }

  // The server keeps a phone or an address sent as null (COALESCE): only an
  // empty string clears one.
  String? text(String field, String? stored) {
    final v = f.get<String>(field).trim();
    if (v.isNotEmpty) return v;
    return stored == null || stored.isEmpty ? null : '';
  }

  // `Branch.timezone` is the EFFECTIVE zone: only a change is sent, a zone of
  // its own or an explicit null to follow the business again. Sent back on
  // every save it pinned the business's zone on a branch that follows it.
  final picked = f.get<String>('timezone');
  final follows = picked == DashTimezoneSelect.inheritValue;
  if (follows && b.timezoneOwn != null) nulls.add('timezone');
  final zone = follows || picked == b.timezoneOwn ? null : picked;

  final kind = f.get<BranchKind>('kind');
  final override = f.get<bool>('tax_override');
  T? tax<T>(String field, T Function() v) =>
      withTax ? orNull(field, override ? v() : null) : null;

  return UpdateBranchRequest(
    name: f.get<String>('name').trim(),
    address: text('address', b.address),
    phone: text('phone', b.phone),
    timezone: zone,
    latitude: orNull('latitude', f.get<double?>('latitude')),
    longitude: orNull('longitude', f.get<double?>('longitude')),
    geoRadiusMeters: orNull(
      'geo_radius_meters',
      f.get<double?>('geo_radius_meters')?.round(),
    ),
    isActive: f.get<bool>('is_active'),
    kind: kind == b.kind ? null : kind,
    taxRate: tax(
      'tax_rate',
      () => percentToFraction(f.get<double?>('tax_rate')),
    ),
    taxInclusive: tax('tax_inclusive', () => f.get<bool>('tax_inclusive')),
    serviceChargeRate: tax(
      'service_charge_rate',
      () => percentToFraction(f.get<double?>('service_charge_rate')),
    ),
    serviceChargeTaxable: tax(
      'service_charge_taxable',
      () => f.get<bool>('service_charge_taxable'),
    ),
    explicitNulls: nulls,
  );
}

/// The one selling branch of a list, when there is just one.
String? onlySellingBranch(List<Branch> all) {
  final open = [
    for (final b in all)
      if (b.isActive && isSelling(b)) b,
  ];
  return open.length == 1 ? open.single.id : null;
}
