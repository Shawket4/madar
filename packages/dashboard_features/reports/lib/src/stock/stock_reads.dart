/// Stock & purchasing's reads, one per endpoint, keyed by exactly the params
/// the request sends: the top bar's branch, or the whole business.
///
/// Purchases and supplier performance: the full reports belong to Suppliers
/// and payables; a shop without that module reads the older supplier spend and
/// lead time, and the full ones are never asked for (the server refuses them).
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

import '../shared/report_dates.dart';

// ── what left the shelf ─────────────────────────────────────────────────────

/// A report read from the branch endpoint (`org: false`, [id] the branch) or
/// the org one, over the period.
typedef StockKey = ({bool org, String id, String from, String to});

/// The purchasing reports' request: branch-local days.
typedef PurchasingKey = ({
  String orgId,
  String from,
  String to,
  String? branchId,
  String? supplierId,
});

extension StockKeys on Scope {
  /// Null without an org.
  StockKey? get stockKey => switch ((branchId, orgId)) {
    (final branch?, _) => (org: false, id: branch, from: from, to: to),
    (_, final org?) => (org: true, id: org, from: from, to: to),
    _ => null,
  };

  PurchasingKey? purchasingKey(DashFormat f, {String? supplierId}) =>
      switch (orgId) {
        null => null,
        final org => (
          orgId: org,
          from: localDateParam(f, from),
          to: localDateParam(f, to),
          branchId: branchId,
          supplierId: supplierId,
        ),
      };
}

/// The request path of [report] (the realtime prefix it answers to).
String stockPath(StockKey k, String report) => k.org
    ? '/reports/orgs/${k.id}/$report'
    : '/reports/branches/${k.id}/$report';

FutureProviderFamily<T, StockKey> _stock<T>(
  String report, {
  required Future<T> Function(ReportsApi api, String id, DateTime a, DateTime b)
  branch,
  required Future<T> Function(ReportsApi api, String id, DateTime a, DateTime b)
  org,
}) => FutureProvider.autoDispose.family<T, StockKey>((ref, k) {
  ref.webCache();
  ref.watch(realtimeEpochProvider(stockPath(k, report)));
  final api = ref.watch(apiProvider).reports;
  final (from, to) = (DateTime.parse(k.from), DateTime.parse(k.to));
  return (k.org ? org : branch)(api, k.id, from, to);
});

final consumptionProvider = _stock<List<ConsumptionRow>>(
  'consumption',
  branch: (api, id, a, b) =>
      api.branchConsumption(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgConsumption(orgId: id, from: a, to: b),
);

final shrinkageProvider = _stock<List<ShrinkageRow>>(
  'shrinkage',
  branch: (api, id, a, b) => api.branchShrinkage(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgShrinkage(orgId: id, from: a, to: b),
);

final wasteProvider = _stock<List<WasteReportRow>>(
  'waste-report',
  branch: (api, id, a, b) =>
      api.branchWasteReport(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgWasteReport(orgId: id, from: a, to: b),
);

/// Ingredients whose supplier keeps raising the price.
final costTrendProvider = _stock<List<MaterialCostTrendRow>>(
  'material-cost-trend',
  branch: (api, id, a, b) =>
      api.branchMaterialCostTrend(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgMaterialCostTrend(orgId: id, from: a, to: b),
);

/// The older purchases: what each supplier was paid for.
final supplierSpendProvider = _stock<List<SupplierSpendRow>>(
  'supplier-spend',
  branch: (api, id, a, b) =>
      api.branchSupplierSpend(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgSupplierSpend(orgId: id, from: a, to: b),
);

/// The older supplier performance: days from order to delivery.
final leadTimeProvider = _stock<PoLeadTimeReport>(
  'po-lead-time',
  branch: (api, id, a, b) => api.branchPoLeadTime(branchId: id, from: a, to: b),
  org: (api, id, a, b) => api.orgPoLeadTime(orgId: id, from: a, to: b),
);

// ── what was bought (Suppliers and payables) ────────────────────────────────

FutureProviderFamily<T, PurchasingKey> _purchasing<T>(
  Future<T> Function(PayablesApi api, PurchasingKey k) read,
) => FutureProvider.autoDispose.family<T, PurchasingKey>((ref, k) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/purchasing/orgs/${k.orgId}/reports'));
  return read(ref.watch(apiProvider).payables, k);
});

final purchasesProvider = _purchasing<List<PurchaseReportRow>>(
  (api, k) => api.reportPurchases(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

final supplierPerformanceProvider = _purchasing<List<SupplierPerformanceRow>>(
  (api, k) => api.reportSupplierPerformance(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

final openOrdersProvider = _purchasing<List<OpenPoRow>>(
  (api, k) => api.reportOpenPos(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

final differencesProvider = _purchasing<List<PpvRow>>(
  (api, k) => api.reportPpv(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

final exceptionsProvider = _purchasing<MatchExceptions>(
  (api, k) => api.reportMatchExceptions(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

final inputVatProvider = _purchasing<List<InputVatRow>>(
  (api, k) => api.reportInputVat(
    orgId: k.orgId,
    from: k.from,
    to: k.to,
    branchId: k.branchId,
    supplierId: k.supplierId,
  ),
);

/// Whether the shop has Suppliers and payables.
final payablesOnProvider = Provider<bool>(
  (ref) =>
      ref.watch(orgModulesProvider.select((m) => m.has(OrgModule.payables))),
);

// ── one shape for the new and the older reports ─────────────────────────────

/// What a supplier was paid for. [received] and [returned] are null where
/// only the older report answers.
typedef SupplierTotal = ({
  String id,
  String? supplier,
  int? received,
  int? returned,
  int net,
});

/// Each supplier's purchases, highest first.
List<SupplierTotal> supplierTotals(List<PurchaseReportRow> rows) {
  final by = <String, SupplierTotal>{};
  for (final r in rows) {
    final id = r.supplierId ?? 'none';
    final s = by[id];
    by[id] = (
      id: id,
      supplier: s?.supplier ?? r.supplierName,
      received: (s?.received ?? 0) + r.valueReceived,
      returned: (s?.returned ?? 0) + r.valueReturned,
      net: (s?.net ?? 0) + r.valueNet,
    );
  }
  return by.values.toList()..sort((a, b) => b.net.compareTo(a.net));
}

/// The older report's rows in the same shape.
List<SupplierTotal> olderTotals(List<SupplierSpendRow> rows) => [
  for (final r in rows)
    (
      id: r.supplierId ?? 'none',
      supplier: r.supplierId == null ? null : r.supplierName,
      received: null,
      returned: null,
      net: r.totalSpend,
    ),
];

/// How well a supplier delivers; the rates are the full report's alone.
typedef SupplierLine = ({
  String id,
  String name,
  int orders,
  int? onTimeBp,
  int? fillBp,
  double? leadDays,
});

List<SupplierLine> supplierLines(List<SupplierPerformanceRow> rows) => [
  for (final r in rows)
    (
      id: r.supplierId,
      name: r.supplierName,
      orders: r.orders,
      onTimeBp: r.onTimeBp,
      fillBp: r.fillBp,
      leadDays: r.avgLeadDays,
    ),
];

List<SupplierLine> olderLines(PoLeadTimeReport report) => [
  for (final r in report.bySupplier)
    (
      id: r.supplierId ?? r.supplierName,
      name: r.supplierName,
      orders: r.ordersReceived,
      onTimeBp: null,
      fillBp: null,
      leadDays: r.avgLeadTimeDays,
    ),
];
