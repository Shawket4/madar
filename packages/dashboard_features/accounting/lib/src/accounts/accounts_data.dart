/// Reads and the refresh for the chart of accounts.
library;

import 'package:dashboard_api/dashboard_api.dart' show Account;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'value_cell.dart';

/// Every accounting read lives under this path family.
const List<String> accountingPathFamilies = ['/accounting'];

/// `GET /accounting/orgs/{org_id}/accounts` (listAccounts).
final accountsListProvider = FutureProvider.autoDispose
    .family<List<Account>, ({String orgId, bool archived})>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/${k.orgId}/accounts'));
      return ref
          .watch(apiProvider)
          .accounting
          .listAccounts(orgId: k.orgId, includeArchived: k.archived);
    });

/// Whether the chart shows archived accounts too.
final showArchivedProvider =
    NotifierProvider.autoDispose<ValueCell<bool>, bool>(
      () => ValueCell(() => false),
    );
