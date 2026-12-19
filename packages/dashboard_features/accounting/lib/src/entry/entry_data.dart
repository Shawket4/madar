/// Reads the entry dialog needs besides the chart: the org's suppliers.
library;

import 'package:dashboard_api/dashboard_api.dart' show Supplier;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `GET /purchasing/orgs/{org_id}/suppliers` (listSuppliers), for the line's
/// optional supplier. Kept here so this area never imports another.
final entrySuppliersProvider = FutureProvider.autoDispose
    .family<List<Supplier>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/purchasing/orgs/$orgId/suppliers'));
      return ref.watch(apiProvider).purchasing.listSuppliers(orgId: orgId);
    });
