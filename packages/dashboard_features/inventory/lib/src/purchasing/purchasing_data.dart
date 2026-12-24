/// Purchasing's own reads (INV-PUR-003, -022, -043, -048) as providers keyed
/// like the web's React Query keys, and the helpers the page and its dialogs
/// share: the order reference and the web's number parsing. The load state,
/// `jsNumberString` and the export live in `shared/`.
///
/// The shared reads (suppliers, catalog) live in `shared/inventory_data.dart`
/// so Today, Ingredients and these dialogs read one cache.
library;

import 'dart:math' as math;

import 'package:dashboard_api/dashboard_api.dart'
    show
        GoodsReceipt,
        LastPrice,
        PurchaseOrder,
        PurchaseOrderFull,
        PurchaseOrderLine,
        ReorderSuggestion;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashTone, dashParseNumber;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_labels.dart' show poStatusTone;
import '../shared/inventory_lib.dart' show inventoryUnits;

/// `listPurchaseOrders(scopeBranchId, {status})`: a branch, or the
/// all-branches sentinel; [status] null = every status.
typedef PurchaseOrdersKey = ({String branchId, String? status});

/// `GET /purchasing/branches/{branch_id}/orders?status=` (newest first).
final purchaseOrdersProvider = FutureProvider.autoDispose
    .family<List<PurchaseOrder>, PurchaseOrdersKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/purchasing/branches/${k.branchId}/orders'),
      );
      return ref
          .watch(apiProvider)
          .purchasing
          .listPurchaseOrders(branchId: k.branchId, status: k.status);
    });

/// `GET /purchasing/branches/{branch_id}/reorder-suggestions`: one group
/// per (place, default supplier), in the server's order; [branchId] may be
/// the all-branches sentinel. Asks for the covered rows too (they say
/// "Nothing to order").
final reorderSuggestionsProvider = FutureProvider.autoDispose
    .family<List<ReorderSuggestion>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/purchasing/branches/$branchId/reorder-suggestions',
        ),
      );
      return ref
          .watch(apiProvider)
          .purchasing
          .reorderSuggestions(branchId: branchId, includeCovered: true);
    });

/// `GET /purchasing/orders/{id}`: the order and its lines (the receive
/// dialog, while it is open).
final purchaseOrderProvider = FutureProvider.autoDispose
    .family<PurchaseOrderFull, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orders/$id'));
      return ref.watch(apiProvider).purchasing.getPurchaseOrder(id: id);
    });

/// `GET /purchasing/orders/{id}/receipts`: the order's deliveries, newest
/// first. The dialog refreshes it every time its history tab opens.
final poReceiptsProvider = FutureProvider.autoDispose
    .family<List<GoodsReceipt>, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orders/$id/receipts'));
      return ref.watch(apiProvider).purchasing.listPoReceipts(id: id);
    });

/// `listPurchaseLastPrices(orgId, {supplier_id})`: [supplierId] null = no
/// supplier chosen (any supplier's last price).
typedef LastPricesKey = ({String orgId, String? supplierId});

/// `GET /purchasing/orgs/{org_id}/last-prices?supplier_id=`: the last price
/// paid per ingredient (the supplier's, else any supplier's), the New
/// purchase order dialog's default for a line.
final lastPricesProvider = FutureProvider.autoDispose
    .family<List<LastPrice>, LastPricesKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/purchasing/orgs/${k.orgId}/last-prices'),
      );
      return ref
          .watch(apiProvider)
          .purchasing
          .listPurchaseLastPrices(orgId: k.orgId, supplierId: k.supplierId);
    });

/// An order's name in a table, a title or a sheet: its reference, else `#`
/// and the first 8 characters of its id.
String poReference({required String id, String? reference}) =>
    (reference != null && reference.isNotEmpty)
    ? reference
    : '#${id.length > 8 ? id.substring(0, 8) : id}';

/// `parseFloat` of an `<input type="number">`'s text: blank or unreadable
/// is NaN; Arabic digits and the Arabic decimal sign are read too.
double parseInputNumber(String raw) => dashParseNumber(raw) ?? double.nan;

/// `piastres / 100` at exactly two decimals (`toFixed(2)`), for an input.
String piastresToEgpFixed(num piastres) => (piastres / 100).toStringAsFixed(2);

// ── Release D2: approval, alternatives, price lists ───────────────────────

/// The org has the payables module: every D2 purchasing screen (approval,
/// price lists, returns, send, close short, delivery notes) shows only then;
/// without it the page is today's.
final poPayablesProvider = Provider<bool>(
  (ref) =>
      ref.watch(orgModulesProvider.select((m) => m.has(OrgModule.payables))),
);

/// May this person approve orders over the approval line.
final poCanApproveProvider = Provider<bool>(
  (ref) => ref.watch(
    authzProvider.select((a) => a.can(Cap.purchasingOrdersApprove)),
  ),
);

/// `GET /purchasing/orders/{id}/alternatives`: the order's quote group,
/// itself included, each with its total.
final poAlternativesProvider = FutureProvider.autoDispose
    .family<List<PurchaseOrder>, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orders/$id/alternatives'));
      return ref
          .watch(apiProvider)
          .purchasing
          .listPurchaseOrderAlternatives(id: id);
    });

/// A whole number of days, "1 day" / "5 days" (`days_one`, `days_other`).
String poDays(Translator t, int n) => n == 1
    ? t('inventory.purchasing.days_one')
    : t('inventory.purchasing.days_other', args: {'count': '$n'});

/// A status pill's tone: `to_approve` waits (warning); the rest as before.
DashTone poTone(String status) =>
    status == 'to_approve' ? DashTone.warning : poStatusTone(status);

/// A unit's name: the translated stock unit, or a pack's own name ("sack").
String poUnitWord(Translator t, String unit) =>
    inventoryUnits.contains(unit) ? t('units.$unit', defaultValue: unit) : unit;

/// "Submitted by Mona · 12 Oct": a stamp that reads right with no name or
/// no time known ("Created · " reads "Created").
String stamped(Translator t, String key, {String? name, String? when}) => t(
  key,
  args: {'name': name ?? '', 'when': when ?? ''},
).replaceFirst(RegExp(r'^\s*·\s*'), '').replaceFirst(RegExp(r'\s*·\s*$'), '');

/// What is still to arrive on a line: not yet received of the order, plus
/// what was sent back for replacement (owed even after an over-delivery). Of
/// an order closed short only the replacement is.
double poLineBackorder(PurchaseOrderLine l, {bool closedShort = false}) =>
    (closedShort ? 0.0 : math.max(l.quantityOrdered - l.quantityReceived, 0)) +
    math.max(l.quantityToReplace ?? 0, 0);
