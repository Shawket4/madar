/// Payables' reads as providers keyed like the web's React Query keys (the
/// operation and its arguments), each watching the realtime epoch of the
/// path it reads so [invalidatePayables] (and a realtime `resync`) refetches
/// it. The shared reads (suppliers, catalog) live in
/// `shared/inventory_data.dart`.
///
/// Written against the client the integration regenerates from the new
/// OpenAPI (`PayablesApi`, tag `payables`): `ref.watch(apiProvider).payables`.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        AgingReport,
        DocKind,
        DocMatch,
        DocStatus,
        DueSchedule,
        PayState,
        PaymentMethod,
        PaymentStatus,
        PaymentTerm,
        SupplierBalances,
        SupplierDocFull,
        SupplierDocPage,
        SupplierPaymentPage,
        SupplierStatement,
        Till;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The path families a payables change makes stale: everything payables
/// shows, what a cash-from-a-till payment touches (the till's pay-outs), and
/// the reports.
const List<String> payablesPathFamilies = [
  '/purchasing',
  '/tills',
  '/reports',
  '/inventory',
];

/// Every read payables shows refetches. Call it after every successful
/// payables mutation, before the success toast.
void invalidatePayables(WidgetRef ref) =>
    ref.read(realtimeBusProvider).invalidate(payablesPathFamilies);

/// The most rows the server gives in one answer. A read that asks for them
/// wants the whole list, so it goes on until the end; pages on screen are
/// never this long.
const int payablesAll = 500;

/// Every row of a list, [first] in hand; once each, as a row added meanwhile
/// moves the others down a place.
Future<List<T>> _toTheEnd<T>(
  List<T> first,
  int total,
  String Function(T row) idOf,
  Future<List<T>> Function(int offset) next,
) async {
  final rows = {for (final r in first) idOf(r): r};
  for (var offset = first.length; offset < total;) {
    final page = await next(offset);
    if (page.isEmpty) break;
    for (final r in page) {
      rows[idOf(r)] = r;
    }
    offset += page.length;
  }
  return rows.values.toList();
}

// ── Documents ──────────────────────────────────────────────────────────────

/// `listSupplierDocs(orgId, query)`.
typedef DocsKey = ({
  String orgId,
  DocKind? kind,
  DocStatus? status,
  String? supplierId,
  String? branchId,
  PayState? payState,
  bool? onHold,
  String? from,
  String? to,
  String? q,
  int limit,
  int offset,
});

/// `GET /purchasing/orgs/{org_id}/docs`.
final supplierDocsProvider = FutureProvider.autoDispose
    .family<SupplierDocPage, DocsKey>((ref, k) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/docs'));
      final api = ref.watch(apiProvider).payables;
      Future<SupplierDocPage> read(int offset) => api.listSupplierDocs(
        orgId: k.orgId,
        kind: k.kind,
        status: k.status,
        supplierId: k.supplierId,
        branchId: k.branchId,
        payState: k.payState,
        onHold: k.onHold,
        from: k.from,
        to: k.to,
        q: k.q,
        limit: k.limit,
        offset: offset,
      );
      final page = await read(k.offset);
      if (k.limit < payablesAll) return page;
      return SupplierDocPage(
        items: await _toTheEnd(
          page.items,
          page.total,
          (r) => r.id,
          (offset) async => (await read(offset)).items,
        ),
        total: page.total,
      );
    });

/// `GET /purchasing/docs/{id}`: a document with its lines, installments and
/// allocations.
final supplierDocProvider = FutureProvider.autoDispose
    .family<SupplierDocFull, String>((ref, id) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/docs/$id'));
      return ref.watch(apiProvider).payables.getSupplierDoc(id: id);
    });

/// `GET /purchasing/docs/{id}/match`: the three-way match of a bill.
final docMatchProvider = FutureProvider.autoDispose.family<DocMatch, String>((
  ref,
  id,
) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/purchasing/docs/$id/match'));
  return ref.watch(apiProvider).payables.getDocMatch(id: id);
});

// ── Payments ───────────────────────────────────────────────────────────────

/// `listSupplierPayments(orgId, query)`.
typedef PaymentsKey = ({
  String orgId,
  PaymentStatus? status,
  String? supplierId,
  String? branchId,
  PaymentMethod? method,
  String? from,
  String? to,
  int limit,
  int offset,
});

/// `GET /purchasing/orgs/{org_id}/payments`.
final supplierPaymentsProvider = FutureProvider.autoDispose
    .family<SupplierPaymentPage, PaymentsKey>((ref, k) async {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/payments'));
      final api = ref.watch(apiProvider).payables;
      Future<SupplierPaymentPage> read(int offset) => api.listSupplierPayments(
        orgId: k.orgId,
        status: k.status,
        supplierId: k.supplierId,
        branchId: k.branchId,
        method: k.method,
        from: k.from,
        to: k.to,
        limit: k.limit,
        offset: offset,
      );
      final page = await read(k.offset);
      if (k.limit < payablesAll) return page;
      return SupplierPaymentPage(
        items: await _toTheEnd(
          page.items,
          page.total,
          (r) => r.id,
          (offset) async => (await read(offset)).items,
        ),
        total: page.total,
      );
    });

// ── Money owed ─────────────────────────────────────────────────────────────

/// `getSupplierStatement(id, {from, to, branch_id})`.
typedef StatementKey = ({
  String supplierId,
  String from,
  String to,
  String? branchId,
});

/// `GET /purchasing/suppliers/{id}/statement`.
final supplierStatementProvider = FutureProvider.autoDispose
    .family<SupplierStatement, StatementKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider(
          '/purchasing/suppliers/${k.supplierId}/statement',
        ),
      );
      return ref
          .watch(apiProvider)
          .payables
          .getSupplierStatement(
            id: k.supplierId,
            from: k.from,
            to: k.to,
            branchId: k.branchId,
          );
    });

/// `listSupplierBalances(orgId, {as_of, branch_id})`.
typedef BalancesKey = ({String orgId, String? asOf, String? branchId});

/// `GET /purchasing/orgs/{org_id}/supplier-balances`.
final supplierBalancesProvider = FutureProvider.autoDispose
    .family<SupplierBalances, BalancesKey>((ref, k) {
      ref.webCache();
      ref.watch(
        realtimeEpochProvider('/purchasing/orgs/${k.orgId}/supplier-balances'),
      );
      return ref
          .watch(apiProvider)
          .payables
          .listSupplierBalances(
            orgId: k.orgId,
            asOf: k.asOf,
            branchId: k.branchId,
          );
    });

/// `getPayablesAging(orgId, {as_of, supplier_id, branch_id})`.
typedef AgingKey = ({
  String orgId,
  String? asOf,
  String? supplierId,
  String? branchId,
});

/// `GET /purchasing/orgs/{org_id}/aging`.
final payablesAgingProvider = FutureProvider.autoDispose
    .family<AgingReport, AgingKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/aging'));
      return ref
          .watch(apiProvider)
          .payables
          .getPayablesAging(
            orgId: k.orgId,
            asOf: k.asOf,
            supplierId: k.supplierId,
            branchId: k.branchId,
          );
    });

/// `getPayablesDue(orgId, {until, supplier_id, branch_id})`.
typedef DueKey = ({
  String orgId,
  String? until,
  String? supplierId,
  String? branchId,
});

/// `GET /purchasing/orgs/{org_id}/due`: the open installments in four
/// groups (the schedule, and the payment dialog's open bills).
final payablesDueProvider = FutureProvider.autoDispose
    .family<DueSchedule, DueKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/due'));
      return ref
          .watch(apiProvider)
          .payables
          .getPayablesDue(
            orgId: k.orgId,
            until: k.until,
            supplierId: k.supplierId,
            branchId: k.branchId,
          );
    });

// ── Terms ──────────────────────────────────────────────────────────────────

/// `GET /purchasing/orgs/{org_id}/payment-terms` (active and inactive).
final paymentTermsProvider = FutureProvider.autoDispose
    .family<List<PaymentTerm>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/payment-terms'));
      return ref.watch(apiProvider).payables.listPaymentTerms(orgId: orgId);
    });

/// The page size of the documents and payments tables.
const int payablesPageSize = 50;

/// `GET /tills/branches/{branch_id}/open`: the tills a cash payment can come
/// from at a branch.
final payablesOpenTillsProvider = FutureProvider.autoDispose
    .family<List<Till>, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/tills/branches/$branchId/open'));
      return ref.watch(apiProvider).tills.listOpenTills(branchId: branchId);
    });
