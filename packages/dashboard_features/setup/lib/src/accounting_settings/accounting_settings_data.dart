/// The reads of Settings › Accounting. This package never imports the
/// accounting area, so it keeps its own.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Account, AccountingSettings, MappingRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a save here changes: every accounting read.
const List<String> accountingPaths = ['/accounting'];

/// `GET /accounting/orgs/{org_id}/settings` (getAccountingSettings).
final accountingSettingsProvider = FutureProvider.autoDispose
    .family<AccountingSettings, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/accounting/orgs/$orgId/settings'));
      return ref
          .watch(apiProvider)
          .accounting
          .getAccountingSettings(orgId: orgId);
    });

/// The mapping's rows and every account, archived ones too (a mapped account
/// may be archived).
typedef AccountMappingRead = ({List<MappingRow> rows, List<Account> accounts});

/// `GET /accounting/orgs/{org_id}/mapping` and `/accounts`.
final accountingMappingProvider = FutureProvider.autoDispose
    .family<AccountMappingRead, String>((ref, orgId) async {
      ref.webCache();
      ref
        ..watch(realtimeEpochProvider('/accounting/orgs/$orgId/mapping'))
        ..watch(realtimeEpochProvider('/accounting/orgs/$orgId/accounts'));
      final api = ref.watch(apiProvider).accounting;
      final (mapping, accounts) = await (
        api.getAccountMapping(orgId: orgId),
        api.listAccounts(orgId: orgId, includeArchived: true),
      ).wait;
      return (rows: mapping.rows, accounts: accounts);
    });

/// The books' settings (the page's first read), for who the page opens to.
void prefetchAccountingSettings(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  if (!warm.read(authzProvider).can(Cap.accountingSettingsEdit)) return;
  warm(accountingSettingsProvider(orgId));
  warm(accountingMappingProvider(orgId));
}
