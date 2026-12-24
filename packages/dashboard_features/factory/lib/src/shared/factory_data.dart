/// The factory area's reads, one provider per endpoint, each keyed by a
/// record the way the inventory area's are, watching its API path's realtime
/// epoch so [invalidateFactory] (and a realtime `resync`) refetch it.
///
/// Writes call `ref.read(apiProvider).production.<operationId>` and then
/// [invalidateFactory]: the production reads, and the stock families the
/// ledger moves.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The path families a production change makes stale.
const List<String> factoryPathFamilies = [
  '/production',
  '/inventory',
  '/purchasing',
  '/reports',
];

/// After a successful write: every read under [factoryPathFamilies].
void invalidateFactory(WidgetRef ref) =>
    ref.read(realtimeBusProvider).invalidate(factoryPathFamilies);

/// [invalidateFactory] from inside a provider or notifier.
void invalidateFactoryFrom(Ref ref) =>
    ref.read(realtimeBusProvider).invalidate(factoryPathFamilies);

/// A form's state as a hand-written notifier: no `setState`, one value
/// replaced whole. Each dialog and drawer keeps its inputs in one of these,
/// from a provider keyed by what it is about.
class FormCell<T> extends Notifier<T> {
  FormCell(this._init);

  final T Function() _init;

  /// The form's saves: as long as one opening, so Save again after an answer
  /// that never came is the same save, and the next opening is another.
  final AttemptKeys keys = AttemptKeys();

  @override
  T build() => _init();

  void set(T value) => state = value;

  void update(T Function(T current) change) => state = change(state);
}

// ── Locations ───────────────────────────────────────────────────────────────

/// `GET /production/orgs/{org_id}/locations` (listProductionLocations): the
/// org's factories (locations of kind factory).
final productionLocationsProvider = FutureProvider.autoDispose
    .family<List<ProductionLocation>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/orgs/$orgId/locations'));
      return ref
          .watch(apiProvider)
          .production
          .listProductionLocations(orgId: orgId);
    });

/// Where the factory pages are working.
sealed class FactoryPlace {
  const FactoryPlace();
}

/// A platform admin with no organization picked.
class NoOrgPlace extends FactoryPlace {
  const NoOrgPlace();
}

/// The locations are still being read (or failed: [error]).
class LoadingPlace extends FactoryPlace {
  const LoadingPlace({this.error, this.retrying = false});
  final Object? error;
  final bool retrying;
}

/// The org has no factory yet: the page links to Branches to add one of kind
/// Factory.
class NoFactoryPlace extends FactoryPlace {
  const NoFactoryPlace(this.orgId);
  final String orgId;
}

/// The factory the page works on: [branchId] (the scoped branch when it is a
/// factory, else the first one).
class ReadyPlace extends FactoryPlace {
  const ReadyPlace(this.orgId, this.branchId, this.branchName, this.factories);
  final String orgId;
  final String branchId;
  final String branchName;
  final List<ProductionLocation> factories;
}

/// Picks the location of a page: the scoped branch when it is a factory, else
/// the first one. The endpoint lists factories only.
FactoryPlace placeFor(
  String? orgId,
  String? scopedBranchId,
  AsyncValue<List<ProductionLocation>> locations,
) {
  if (orgId == null) return const NoOrgPlace();
  final rows = locations.value;
  if (rows == null) {
    return LoadingPlace(
      error: locations.hasError ? locations.error : null,
      retrying: locations.isLoading,
    );
  }
  if (rows.isEmpty) return NoFactoryPlace(orgId);
  final here = rows.firstWhere(
    (l) => l.branchId == scopedBranchId,
    orElse: () => rows.first,
  );
  return ReadyPlace(orgId, here.branchId, here.name, rows);
}

/// The resolved [FactoryPlace] of the current scope.
final factoryPlaceProvider = Provider.autoDispose<FactoryPlace>((ref) {
  final scope = ref.watch(currentScopeProvider);
  final orgId = scope.orgId;
  if (orgId == null) return const NoOrgPlace();
  return placeFor(
    orgId,
    scope.branchId,
    ref.watch(productionLocationsProvider(orgId)),
  );
});

// ── Orders ──────────────────────────────────────────────────────────────────

/// The orders list's key: the factory, the status asked for (null: every
/// one) and how far the window was widened.
typedef OrdersKey = ({String branchId, String? status, int limit});

/// The list is a window from the newest, widened once (the endpoint answers
/// 100 rows when no limit is sent and caps `limit` at 500).
const int ordersWindow = 200;
const int ordersWindowMax = 500;

/// `GET /production/branches/{branch_id}/orders` (listProductionOrders),
/// newest first. The server filters by status: an old order still open is
/// behind any number of newer ones.
final productionOrdersProvider = FutureProvider.autoDispose
    .family<List<ProductionOrder>, OrdersKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/production/branches/${k.branchId}/orders'),
      );
      return ref
          .watch(apiProvider)
          .production
          .listProductionOrders(
            branchId: k.branchId,
            status: k.status,
            limit: k.limit,
            offset: 0,
          );
    });

/// Every order of [k]'s factory and status, walked for a file.
Future<List<ProductionOrder>> fetchAllOrders(
  ApiTransport transport,
  OrdersKey k, {
  ExportRun? run,
}) {
  final api = apiWithHeaders(transport, exportRequestHeaders).production;
  return fetchAllPages(
    idOf: (o) => o.id,
    run: run,
    (offset, limit) async => ExportPage(
      await api.listProductionOrders(
        branchId: k.branchId,
        status: k.status,
        limit: limit,
        offset: offset,
      ),
    ),
  );
}

/// `GET /production/orders/{id}` (getProductionOrder): inputs included, live
/// on-hand and short while the order is open.
final productionOrderProvider = FutureProvider.autoDispose
    .family<ProductionOrder, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/orders/$id'));
      return ref.watch(apiProvider).production.getProductionOrder(id: id);
    });

/// The complete dialog's question, as a key: what would complete post.
typedef PreviewKey = ({
  String orderId,
  double good,
  double scrap,

  /// `id:qty;id:qty`, the typed inputs (empty = the order's own).
  String inputs,
});

/// How long a typed figure settles before the preview asks.
const Duration previewDebounce = Duration(milliseconds: 350);

/// `{org_ingredient_id, actual_qty}` pairs from [PreviewKey.inputs].
List<ProductionInputEdit> parseInputEdits(String sig) => [
  for (final part in sig.split(';'))
    if (part.contains(':'))
      ProductionInputEdit(
        orgIngredientId: part.substring(0, part.indexOf(':')),
        actualQty: double.parse(part.substring(part.indexOf(':') + 1)),
      ),
];

/// The signature of typed inputs (the inverse of [parseInputEdits]).
String inputsSignature(Map<String, double> used) =>
    used.entries.map((e) => '${e.key}:${e.value}').join(';');

/// `POST /production/orders/{id}/preview` (previewProductionOrder), debounced
/// by [previewDebounce]: a newer key disposes this one before it asks (null).
/// Writes nothing on the server.
final completePreviewProvider = FutureProvider.autoDispose
    .family<ProductionPreview?, PreviewKey>((ref, k) async {
      // A cancellable wait: a newer key (or the dialog closing) disposes this
      // one, which cancels the timer, so no timer outlives the dialog.
      var stale = false;
      final waited = Completer<void>();
      final timer = Timer(previewDebounce, waited.complete);
      ref.onDispose(() {
        stale = true;
        timer.cancel();
        if (!waited.isCompleted) waited.complete();
      });
      await waited.future;
      if (stale) return null;
      final edits = parseInputEdits(k.inputs);
      return ref
          .read(apiProvider)
          .production
          .previewProductionOrder(
            id: k.orderId,
            body: CompleteProductionRequest(
              goodQty: k.good,
              scrapQty: k.scrap,
              inputs: edits.isEmpty ? null : edits,
              // The preview shares the complete body, whose key it ignores
              // (it writes nothing); a throwaway key keeps the one keyed-
              // request rule (idempotency_keys_test) without a special case.
              clientRef: AttemptKeys().keyFor(
                'preview:${k.orderId}:${k.good}:${k.scrap}:${k.inputs}',
              ),
            ),
          );
    });

// ── Stock the pickers read ──────────────────────────────────────────────────

/// `GET /inventory/branches/{branch_id}/stock` (listBranchStock): what the
/// factory holds, for the new-order preview.
final factoryStockProvider = FutureProvider.autoDispose
    .family<List<BranchStockRow>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/branches/$branchId/stock'));
      return ref
          .watch(apiProvider)
          .inventory
          .listBranchStock(branchId: branchId);
    });

/// `GET /inventory/orgs/{org_id}/catalog` (listCatalog): the ingredient
/// pickers' items.
final factoryCatalogProvider = FutureProvider.autoDispose
    .family<List<OrgIngredient>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/inventory/orgs/$orgId/catalog'));
      return ref.watch(apiProvider).inventory.listCatalog(orgId: orgId);
    });

// ── Products and recipes ────────────────────────────────────────────────────

/// The products list's key: the org and the factory the costs are read at.
typedef ProductsKey = ({String orgId, String branchId});

/// `GET /production/orgs/{org_id}/products` (listProductionProducts).
final productionProductsProvider = FutureProvider.autoDispose
    .family<List<ProductionProduct>, ProductsKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/orgs/${k.orgId}/products'));
      return ref
          .watch(apiProvider)
          .production
          .listProductionProducts(orgId: k.orgId, branchId: k.branchId);
    });

/// The recipes' key: the org, the factory (for costs) and one product or all.
typedef BomsKey = ({
  String orgId,
  String branchId,
  String? outputItemId,
  bool includeInactive,
});

/// `GET /production/orgs/{org_id}/boms` (listProductionBoms).
final productionBomsProvider = FutureProvider.autoDispose
    .family<List<ProductionBom>, BomsKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/orgs/${k.orgId}/boms'));
      return ref
          .watch(apiProvider)
          .production
          .listProductionBoms(
            orgId: k.orgId,
            outputItemId: k.outputItemId,
            includeInactive: k.includeInactive,
            branchId: k.branchId,
          );
    });

// ── Today, plan, reports ────────────────────────────────────────────────────

/// `GET /production/branches/{branch_id}/today` (getFactoryToday).
final factoryTodayProvider = FutureProvider.autoDispose
    .family<FactoryToday, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/branches/$branchId/today'));
      return ref
          .watch(apiProvider)
          .production
          .getFactoryToday(branchId: branchId);
    });

/// `GET /production/branches/{branch_id}/plan` (getProductionPlan): a list
/// only, never creates anything.
final productionPlanProvider = FutureProvider.autoDispose
    .family<List<ProductionPlanRow>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/production/branches/$branchId/plan'));
      return ref
          .watch(apiProvider)
          .production
          .getProductionPlan(branchId: branchId);
    });

/// A report's key: the org, the factory (null = every one) and the period.
typedef ReportKey = ({String orgId, String? branchId, String from, String to});

extension FactoryReportKeys on Scope {
  /// The org, the picked factory when it produces, and the scope's period;
  /// null without an org.
  ReportKey? reportKey(String? factoryBranchId) => orgId == null
      ? null
      : (orgId: orgId!, branchId: factoryBranchId, from: from, to: to);
}

DateTime _at(String iso) => DateTime.parse(iso);

/// `GET /production/orgs/{org_id}/reports/yield` (productionReportYield).
final yieldReportProvider = FutureProvider.autoDispose
    .family<List<YieldReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/production/orgs/${k.orgId}/reports/yield'),
      );
      return ref
          .watch(apiProvider)
          .production
          .productionReportYield(
            orgId: k.orgId,
            from: _at(k.from),
            to: _at(k.to),
            branchId: k.branchId,
          );
    });

/// `GET /production/orgs/{org_id}/reports/variance`.
final varianceReportProvider = FutureProvider.autoDispose
    .family<List<VarianceReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/production/orgs/${k.orgId}/reports/variance'),
      );
      return ref
          .watch(apiProvider)
          .production
          .productionReportVariance(
            orgId: k.orgId,
            from: _at(k.from),
            to: _at(k.to),
            branchId: k.branchId,
          );
    });

/// `GET /production/orgs/{org_id}/reports/cost-trend`.
final costTrendReportProvider = FutureProvider.autoDispose
    .family<List<CostTrendReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/production/orgs/${k.orgId}/reports/cost-trend'),
      );
      return ref
          .watch(apiProvider)
          .production
          .productionReportCostTrend(
            orgId: k.orgId,
            from: _at(k.from),
            to: _at(k.to),
            branchId: k.branchId,
          );
    });

/// `GET /production/orgs/{org_id}/reports/consumption`.
final consumptionReportProvider = FutureProvider.autoDispose
    .family<List<ConsumptionReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/production/orgs/${k.orgId}/reports/consumption',
        ),
      );
      return ref
          .watch(apiProvider)
          .production
          .productionReportConsumption(
            orgId: k.orgId,
            from: _at(k.from),
            to: _at(k.to),
            branchId: k.branchId,
          );
    });

/// `GET /production/orgs/{org_id}/reports/output`.
final outputReportProvider = FutureProvider.autoDispose
    .family<List<OutputReportRow>, ReportKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/production/orgs/${k.orgId}/reports/output'),
      );
      return ref
          .watch(apiProvider)
          .production
          .productionReportOutput(
            orgId: k.orgId,
            from: _at(k.from),
            to: _at(k.to),
            branchId: k.branchId,
          );
    });
