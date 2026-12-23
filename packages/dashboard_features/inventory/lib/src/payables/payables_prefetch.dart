/// The route registry's prefetch for the payables pages (the web's
/// `lib/prefetch/payables.ts`): each warms the providers its page watches on
/// mount, with the very arguments the page builds, so opening it is a cache
/// hit.
library;

import 'package:dashboard_api/dashboard_api.dart' show DocKind;
import 'package:dashboard_core/dashboard_core.dart';

import '../shared/inventory_data.dart';
import 'payables_data.dart';

/// `/inventory/payables`: the suppliers (every tab's picker) and, for someone
/// who reads bills, the Bills tab's first page (the page opens on Bills; the
/// other tabs read when picked).
void prefetchPayables(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(inventorySuppliersProvider(orgId));
  if (!warm.read(authzProvider).can(Cap.purchasingBillsRead)) return;
  warm(
    supplierDocsProvider((
      orgId: orgId,
      kind: DocKind.bill,
      status: null,
      supplierId: null,
      branchId: s.branchId,
      payState: null,
      onHold: null,
      from: null,
      to: null,
      q: null,
      limit: warm.read(pageSizeProvider),
      offset: 0,
    )),
  );
}
