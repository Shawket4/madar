/// Purchasing's D2 reads and the small rules its price-list and returns
/// screens share: the price lines, the returns list and the payment terms as
/// providers (keyed like the web's React Query keys), plus the pure helpers
/// the dialogs and their tests use (the units a price may be quoted in, the
/// quantity still returnable from a delivery line, a return's value).
///
/// Everything here is behind the `payables` module: [payablesOnProvider].
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        ApiException,
        GoodsReceipt,
        GoodsReceiptLine,
        OrgIngredient,
        PaymentTerm,
        SupplierPriceLine;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge_dashboard/rules.dart' as rules;

/// Whether the org has the payables module on (every D2 purchasing screen
/// and field shows only then).
final payablesOnProvider = Provider<bool>(
  (ref) => ref.watch(
    orgModulesProvider.select((m) => m.has(OrgModule.payables)),
  ),
);

/// `GET /purchasing/orgs/{org}/price-lines?include_inactive=true`: every
/// price line of the org, switched-off ones too (the tab filters locally).
final priceLinesProvider = FutureProvider.autoDispose
    .family<List<SupplierPriceLine>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/price-lines'));
      return ref
          .watch(apiProvider)
          .purchasing
          .listPriceLines(
            orgId: orgId,
            supplierId: null,
            orgIngredientId: null,
            includeInactive: true,
          );
    });

/// `GET /purchasing/branches/{branch_id}/returns`: the returns of a branch,
/// or of every place the person may read (the all-branches sentinel),
/// newest first.
final purchaseReturnsProvider = FutureProvider.autoDispose
    .family<List<GoodsReceipt>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/purchasing/branches/$branchId/returns'),
      );
      return ref
          .watch(apiProvider)
          .purchasing
          .listPurchaseReturns(branchId: branchId, supplierId: null);
    });

/// `GET /purchasing/orgs/{org}/payment-terms`: the org's payment terms (the
/// supplier dialog offers the active ones).
final paymentTermsProvider = FutureProvider.autoDispose
    .family<List<PaymentTerm>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/purchasing/orgs/$orgId/payment-terms'),
      );
      return ref.watch(apiProvider).payables.listPaymentTerms(orgId: orgId);
    });

// ── Prices ─────────────────────────────────────────────────────────────────

/// The units a price may be quoted in for [ing]: its unit family plus its
/// named pack.
List<String> purchaseUnitsFor(OrgIngredient? ing) {
  if (ing == null) return const [];
  final family = rules.unitsOf(base: ing.unit);
  final pack = ing.packUnit;
  return pack != null && pack.isNotEmpty && !family.contains(pack)
      ? [...family, pack]
      : List.of(family);
}

/// Whether the dialog must ask "units per purchase unit": only for a unit the
/// item does not know (not in its family, not its pack). For any other the
/// server derives the factor.
bool needsUnitsPer(OrgIngredient? ing, String unit) =>
    ing != null &&
    unit.trim().isNotEmpty &&
    !purchaseUnitsFor(ing).contains(unit.trim());

/// A typed whole number of days 0..365, or null when blank or invalid.
int? parseDays(String text) {
  final s = text.trim();
  if (!RegExp(r'^\d+$').hasMatch(s)) return null;
  final n = int.parse(s);
  return n <= 365 ? n : null;
}

/// EGP typed (a price per purchase unit) as piastres at up to 8 decimals,
/// exactly as the server stores `price_exact`: 1,500.00 → 150000, never
/// rounded to whole piastres. NaN when [egp] is not a non-negative number.
double exactPiastres(double egp) => egp.isFinite && egp >= 0
    ? double.parse((egp * 100).toStringAsFixed(8))
    : double.nan;

/// Piastres (up to 8 dp) as EGP text for an input: two decimals when whole
/// piastres, else every decimal the price carries.
String exactPiastresToEgp(double piastres) {
  final whole = piastres == piastres.roundToDouble();
  final egp = double.parse((piastres / 100).toStringAsFixed(8));
  if (whole) return egp.toStringAsFixed(2);
  var s = egp.toStringAsFixed(8);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  return s.endsWith('.') ? '${s}00' : s;
}

/// `YYYY-MM-DD` of a picked date (the wire's date-only strings).
String dateOnlyIso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The date of a `YYYY-MM-DD` string; null when blank or unreadable.
DateTime? parseDateOnly(String? iso) {
  if (iso == null || iso.length < 10) return null;
  final d = DateTime.tryParse(iso.substring(0, 10));
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

// ── Returns ────────────────────────────────────────────────────────────────

/// Quantity returnable from one receipt line (base units): received minus
/// what earlier returns took, never below 0, at the column's 3 decimals.
double returnableQty(GoodsReceiptLine line) {
  final left = line.quantity - (line.returnedQty ?? 0);
  return left > 0 ? (left * 1000).round() / 1000 : 0;
}

/// Piastres per base unit of a receipt line at full precision; null when the
/// delivery's cost is unknown.
double? lineUnitCost(GoodsReceiptLine line) {
  if (line.unitCostExact != null) return line.unitCostExact;
  if (line.unitCost != null) return line.unitCost!.toDouble();
  final cost = line.lineCost;
  if (cost != null && line.quantity != 0) return (cost / line.quantity).abs();
  return null;
}

/// Whole piastres a returned [qty] is worth at that delivery's cost.
int returnValueOf(GoodsReceiptLine line, double qty) {
  final c = lineUnitCost(line);
  return c == null || !qty.isFinite ? 0 : (c * qty).round();
}

/// A return's value: the sum of |line cost| in piastres.
int returnTotal(GoodsReceipt r) =>
    r.lines.fold(0, (sum, l) => sum + (l.lineCost ?? 0).abs());

/// The deliveries a return can come from: real receipts, not earlier
/// returns, newest first.
List<GoodsReceipt> deliveriesOf(List<GoodsReceipt>? receipts) =>
    [
      for (final r in receipts ?? const <GoodsReceipt>[])
        if (!r.isReturn) r,
    ]..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));

/// The order statuses a return can be filed against.
const List<String> returnablePoStatuses = ['received', 'partially_received'];

// ── Words ──────────────────────────────────────────────────────────────────

/// What a person reads for [error]: a coded refusal whose
/// `errors.codes.<code>` exists reads that translation with the envelope's
/// `vars` (`RETURN_OVER_RECEIVED` → "Only {{max}} can be returned…"), else
/// the usual [errorMessage].
String codedErrorText(Object? error, Translator t) {
  if (error is ApiException) {
    final code = error.code;
    if (code != null && t.exists('errors.codes.$code')) {
      final details = error.details;
      final vars = details is Map ? details['vars'] : null;
      return t(
        'errors.codes.$code',
        args: vars is Map ? vars.cast<String, Object?>() : null,
      );
    }
  }
  return errorMessage(error, t);
}
