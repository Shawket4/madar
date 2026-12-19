/// The accounting area's mock backend: its handlers on the shared
/// [MockServer] over the seeded [MockDb] (registered after the core's).
library;

import 'package:dashboard_api/mock.dart';

import 'accounting_mock.dart';

void registerAccountingMocks(MockServer server, MockDb db) {
  // The seeded org runs the accounting module, so the module gate lets its
  // pages through (as the real server's org modules would).
  final org = db['orgs'].find(AccountingIds.org);
  if (org != null) {
    final modules = [
      for (final m in (org['modules'] as List? ?? const [])) m as String,
    ];
    if (!modules.contains('accounting')) {
      db['orgs'].update(AccountingIds.org, {
        'modules': [...modules, 'accounting'],
      });
    }
  }
  registerAccountingRoutes(server, db);
}
